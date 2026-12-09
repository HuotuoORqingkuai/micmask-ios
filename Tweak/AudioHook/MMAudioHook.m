#import "MMAudioHook.h"
#import "MMConfig.h"
#import "../RVCBridge/MMRVCEngine.h"
#import <Accelerate/Accelerate.h>
#import <pthread.h>

// RVC 统一 16kHz；设备采样率由 hook 从 AudioUnit 动态读取，_ratio = device/16000。
// render 回调是实时线程：只做采集、降采样、取输出回写；推理放独立队列，绝不阻塞回调。
#define kRvcRate         16000
#define kRvcWindow       512                    // 16k 下 32ms/块
#define kInSlots         8
#define kOutSlots        16
#define kOutTargetDepth  3                      // 输出缓冲目标深度，控制端到端延迟 ~96ms
#define kMaxRatio        6                      // 48k/16k=3，留余量支持到 96k
#define kOut48Cap        (kRvcWindow * kMaxRatio * 2)

typedef struct { float d[kRvcWindow]; } MMBlock;

@implementation MMAudioHook {
    MMRVCEngine *_engine;
    float _pitch, _indexRate, _gateDB;
    BOOL _useRVC, _ready;
    NSUInteger _ratio;                          // 设备采样率 / 16k，默认 3，由 hook 修正

    float _inAccum[kRvcWindow];
    int   _inCount;

    MMBlock _inQ[kInSlots];
    int _inHead, _inTail, _inLen;

    MMBlock _outQ[kOutSlots];
    int _outHead, _outTail, _outLen;

    float _out48[kOut48Cap];
    int _o48Head, _o48Len;

    pthread_mutex_t _lock;
    dispatch_semaphore_t _inSem;
    dispatch_queue_t _inferQ;
    BOOL _stop;
}

+ (instancetype)sharedHook {
    static MMAudioHook *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[self alloc] init]; });
    return s;
}

- (instancetype)init {
    if (self = [super init]) {
        _engine = [MMRVCEngine sharedEngine];
        _gateDB = -50;
        _ratio = 3;  // 默认 48k，hook 读到真实采样率后修正
        pthread_mutex_init(&_lock, NULL);
        _inSem = dispatch_semaphore_create(0);
        _inferQ = dispatch_queue_create("com.micmask.infer", DISPATCH_QUEUE_SERIAL);
        _stop = NO;
        [self applyConfig];
        // 推理线程：由信号量驱动，空闲时睡眠，不空转烧 CPU
        dispatch_async(_inferQ, ^{ [self inferLoop]; });
    }
    return self;
}

- (void)applyConfig {
    float pitch = [MMConfig pitch];
    float index = [MMConfig indexRate];
    float gate = [MMConfig silenceGate];
    BOOL useRVC = [MMConfig useRVC];
    NSString *dir = [MMConfig modelDir];

    BOOL ready = NO;
    if (useRVC && dir.length) ready = [_engine loadModelAtDirectory:dir];

    pthread_mutex_lock(&_lock);
    _pitch = pitch; _indexRate = index; _gateDB = gate;
    _useRVC = useRVC; _ready = ready;
    pthread_mutex_unlock(&_lock);

    NSLog(@"[MicMask] config pitch=%.1f index=%.2f gate=%.1f rvc=%d ready=%d",
          pitch, index, gate, useRVC, ready);
}

- (void)setDeviceRate:(double)rate {
    if (rate < 8000 || rate > 192000) return;
    NSUInteger r = (NSUInteger)llround(rate / kRvcRate);
    if (r < 1) r = 1;
    if (r > kMaxRatio) r = kMaxRatio;
    if (r != _ratio) {
        _ratio = r;
        _inCount = 0; _o48Len = 0;  // 比率变了，丢弃半截缓冲
        NSLog(@"[MicMask] device rate=%.0f ratio=%lu", rate, (unsigned long)r);
    }
}

// ---------- 推理线程 ----------
- (void)inferLoop {
    while (!_stop) {
        dispatch_semaphore_wait(_inSem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)));
        if (_stop) break;

        MMBlock in;
        float pitch, index, gate;
        BOOL ready, useRVC;
        BOOL hasBlock = NO;

        pthread_mutex_lock(&_lock);
        if (_inLen > 0) {
            in = _inQ[_inHead];
            _inHead = (_inHead + 1) % kInSlots; _inLen--;
            pitch = _pitch; index = _indexRate; gate = _gateDB;
            ready = _ready; useRVC = _useRVC;
            hasBlock = YES;
        }
        pthread_mutex_unlock(&_lock);

        if (!hasBlock) continue;

        // 静音门限：静音块直通，不送推理，省算力、避免底噪放大
        float rms = 0;
        vDSP_rmsqv(in.d, 1, &rms, kRvcWindow);
        float gateLin = powf(10.0f, gate / 20.0f);
        MMBlock out;
        if (rms < gateLin) {
            out = in;
        } else if (ready && useRVC) {
            [_engine processSamples:in.d count:kRvcWindow pitch:pitch indexRate:index output:out.d];
        } else {
            [_engine dspPitchShift:in.d count:kRvcWindow semitones:pitch output:out.d];
        }

        pthread_mutex_lock(&_lock);
        // 输出积压超过目标深度就丢最老的，压低延迟
        while (_outLen >= kOutTargetDepth) {
            _outHead = (_outHead + 1) % kOutSlots; _outLen--;
        }
        if (_outLen < kOutSlots) {
            _outQ[_outTail] = out;
            _outTail = (_outTail + 1) % kOutSlots; _outLen++;
        }
        pthread_mutex_unlock(&_lock);
    }
}

// ---------- render 实时线程 ----------
- (void)processBufferList:(AudioBufferList *)ioData frames:(UInt32)frames {
    if (!ioData || frames == 0) return;
    AudioBuffer *buf = &ioData->mBuffers[0];
    UInt32 bps = buf->mDataByteSize / frames;

    float scratch[frames];
    BOOL isFloat = (bps == sizeof(float));
    if (isFloat) {
        memcpy(scratch, buf->mData, frames * sizeof(float));
    } else if (bps == sizeof(SInt16)) {
        vDSP_vflt16((SInt16 *)buf->mData, 1, scratch, 1, frames);
        for (UInt32 i = 0; i < frames; i++) scratch[i] /= 32768.0f;
    } else {
        return;  // 未知格式透传
    }

    // 48k -> 16k 降采样后累积成窗口，投进推理队列
    UInt32 dsN = MAX(1, (UInt32)(frames / _ratio));
    float ds16[dsN];
    [MMRVCEngine resample:scratch count:frames to:ds16 count:dsN];

    BOOL signal = NO;
    pthread_mutex_lock(&_lock);
    for (UInt32 i = 0; i < dsN; i++) {
        _inAccum[_inCount++] = ds16[i];
        if (_inCount >= kRvcWindow) {
            if (_inLen < kInSlots) {
                memcpy(_inQ[_inTail].d, _inAccum, sizeof(_inAccum));
                _inTail = (_inTail + 1) % kInSlots; _inLen++;
                signal = YES;
            }
            _inCount = 0;  // 队列满则丢窗口，保证实时不阻塞
        }
    }
    pthread_mutex_unlock(&_lock);
    if (signal) dispatch_semaphore_signal(_inSem);

    // 从推理结果队列补 16k 块 -> 升采样到 48k 塞进输出环
    pthread_mutex_lock(&_lock);
    int upN = kRvcWindow * (int)_ratio;
    while (_outLen > 0 && _o48Len + upN <= kOut48Cap) {
        float up[upN];
        [MMRVCEngine resample:_outQ[_outHead].d count:kRvcWindow to:up count:upN];
        for (int i = 0; i < upN; i++) {
            _out48[(_o48Head + _o48Len) % kOut48Cap] = up[i];
            _o48Len++;
        }
        _outHead = (_outHead + 1) % kOutSlots; _outLen--;
    }

    // 回写：输出环有数据取变声，underrun 时透传原声，绝不静音
    for (UInt32 i = 0; i < frames; i++) {
        float v;
        if (_o48Len > 0) {
            v = _out48[_o48Head];
            _o48Head = (_o48Head + 1) % kOut48Cap; _o48Len--;
        } else {
            v = scratch[i];
        }
        if (isFloat) {
            ((float *)buf->mData)[i] = v;
        } else {
            v = fmaxf(-1.0f, fminf(1.0f, v));
            ((SInt16 *)buf->mData)[i] = (SInt16)(v * 32767.0f);
        }
    }
    pthread_mutex_unlock(&_lock);
}

- (void)dealloc {
    _stop = YES;
    dispatch_semaphore_signal(_inSem);
    pthread_mutex_destroy(&_lock);
}

@end
