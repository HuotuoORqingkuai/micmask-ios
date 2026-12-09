#import "MMRVCEngine.h"
#import "MMIndexStore.h"
#import <Accelerate/Accelerate.h>

#if MM_HAS_ORT
#import <onnxruntime/onnxruntime_c_api.h>
#endif

// RVC 链路：HuBERT 提内容特征 -> 自相关提 F0 并变调 -> Generator 合成波形。
// 各家 ONNX 导出的输入名不一致，动态查询并按语义匹配；ORT 关闭时走 DSP 降级。
static const NSUInteger kRvcSampleRate = 16000;   // RVC 模型统一 16k
static const NSUInteger kHubertHop     __attribute__((unused)) = 320;     // 20ms @16k
static const NSUInteger kF0MinHz       = 50;
static const NSUInteger kF0MaxHz       = 1100;

// 线性插值重采样
void MMLinearResample(const float *in, NSUInteger inCount, float *out, NSUInteger outCount) {
    if (inCount == 0 || outCount == 0) return;
    double step = (double)inCount / (double)outCount;
    for (NSUInteger i = 0; i < outCount; i++) {
        double pos = i * step;
        NSUInteger i0 = (NSUInteger)pos;
        if (i0 >= inCount - 1) { out[i] = in[inCount - 1]; continue; }
        float frac = (float)(pos - i0);
        out[i] = in[i0] * (1.0f - frac) + in[i0 + 1] * frac;
    }
}

// 自相关基频估计，逐帧输出 F0(Hz)。静音帧返回 0。
static void extractF0(const float *pcm, NSUInteger count, NSUInteger hop, float *f0, NSUInteger *frameCount) __attribute__((unused));
static void extractF0(const float *pcm, NSUInteger count, NSUInteger hop, float *f0, NSUInteger *frameCount) {
    NSUInteger frames = count / hop;
    if (frames == 0) frames = 1;
    *frameCount = frames;
    NSUInteger minLag = kRvcSampleRate / kF0MaxHz;
    NSUInteger maxLag = kRvcSampleRate / kF0MinHz;

    for (NSUInteger f = 0; f < frames; f++) {
        NSUInteger start = f * hop;
        NSUInteger len = MIN(hop, count - start);
        const float *frame = pcm + start;
        float rms = 0;
        vDSP_rmsqv(frame, 1, &rms, len);
        if (rms < 0.01f) { f0[f] = 0.0f; continue; }

        float best = 0; NSUInteger bestLag = 0;
        for (NSUInteger lag = minLag; lag <= maxLag && lag + 1 < len; lag++) {
            float corr = 0;
            vDSP_dotpr(frame, 1, frame + lag, 1, &corr, len - lag);
            // 归一化抑制长 lag 偏好
            corr /= (float)(len - lag);
            if (corr > best) { best = corr; bestLag = lag; }
        }
        f0[f] = bestLag ? (float)kRvcSampleRate / (float)bestLag : 0.0f;
    }
}

@implementation MMRVCEngine {
#if MM_HAS_ORT
    const OrtApi *_ort;
    OrtEnv *_env;
    OrtSession *_hubert;
    OrtSession *_generator;
    OrtMemoryInfo *_memInfo;
#endif
    BOOL _loaded;
    NSString *_modelDir;
    // 说话人 embedding（spk.bin，通常 256 维 float），无则填零
    float *_spk;
    NSUInteger _spkDim;
    NSString *_indexLoadedPath;  // index 检索按 (路径,维度) 缓存，避免每帧重载
    NSUInteger _indexLoadedDim;
}

+ (instancetype)sharedEngine {
    static MMRVCEngine *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[self alloc] init]; });
    return s;
}

+ (void)resample:(const float *)in count:(NSUInteger)inCount to:(float *)out count:(NSUInteger)outCount {
    MMLinearResample(in, inCount, out, outCount);
}

- (instancetype)init {
    if (self = [super init]) {
        _loaded = NO;
        _spk = NULL;
        _spkDim = 0;
        _indexLoadedPath = nil;
        _indexLoadedDim = 0;
#if MM_HAS_ORT
        _ort = OrtGetApiBase()->GetApi(ORT_API_VERSION);
        _ort->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "micmask", &_env);
        _ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &_memInfo);
#endif
    }
    return self;
}

- (BOOL)isLoaded { return _loaded; }

- (BOOL)loadModelAtDirectory:(NSString *)dir {
#if MM_HAS_ORT
    if (_loaded && [dir isEqualToString:_modelDir]) return YES;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *hubert = [dir stringByAppendingPathComponent:@"hubert.onnx"];
    NSString *gen = [dir stringByAppendingPathComponent:@"generator.onnx"];
    if (![fm fileExistsAtPath:hubert] || ![fm fileExistsAtPath:gen]) {
        NSLog(@"[MicMask] model missing in %@ (need hubert.onnx + generator.onnx)", dir);
        return NO;
    }
    if (_hubert) _ort->ReleaseSession(_hubert);
    if (_generator) _ort->ReleaseSession(_generator);

    OrtSessionOptions *opts = NULL;
    _ort->CreateSessionOptions(&opts);
    _ort->SetIntraOpNumThreads(opts, 2);
    _ort->SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL);

    _ort->CreateSession(_env, hubert.fileSystemRepresentation, opts, &_hubert);
    _ort->CreateSession(_env, gen.fileSystemRepresentation, opts, &_generator);
    _ort->ReleaseSessionOptions(opts);

    // 说话人 embedding：spk.bin 为裸 float（256 或 512 维），无则用零向量
    free(_spk); _spk = NULL; _spkDim = 0;
    NSString *spkPath = [dir stringByAppendingPathComponent:@"spk.bin"];
    if ([fm fileExistsAtPath:spkPath]) {
        NSData *spkData = [NSData dataWithContentsOfFile:spkPath];
        NSUInteger dim = spkData.length / sizeof(float);
        if (dim == 256 || dim == 512) {
            _spkDim = dim;
            _spk = (float *)malloc(spkData.length);
            memcpy(_spk, spkData.bytes, spkData.length);
            NSLog(@"[MicMask] spk embedding loaded: %lu dim", (unsigned long)dim);
        }
    }
    [[MMIndexStore shared] clear];  // 换模型时清空旧索引，维度确定后重载
    _indexLoadedPath = nil;
    _indexLoadedDim = 0;

    _modelDir = dir;
    _loaded = (_hubert && _generator);
    NSLog(@"[MicMask] ORT models loaded=%d dir=%@", _loaded, dir);
    return _loaded;
#else
    NSLog(@"[MicMask] ORT disabled (MM_HAS_ORT=0), DSP fallback");
    return NO;
#endif
}

#if MM_HAS_ORT
// 取模型输入/输出名（ORT C API），调用方负责释放返回的 C 字符串
static char **ORTNames(const OrtApi *api, OrtSession *s, BOOL isInput, int *count) {
    size_t n = 0;
    if (isInput) api->SessionGetInputCount(s, &n); else api->SessionGetOutputCount(s, &n);
    *count = (int)n;
    OrtAllocator *alloc = NULL;
    api->GetAllocatorWithDefaultOptions(&alloc);
    char **names = (char **)calloc(n, sizeof(char *));
    for (size_t i = 0; i < n; i++) {
        if (isInput) api->SessionGetInputName(s, i, alloc, &names[i]);
        else api->SessionGetOutputName(s, i, alloc, &names[i]);
    }
    return names;
}

static void ORTFreeNames(const OrtApi *api, char **names, int count) {
    OrtAllocator *alloc = NULL;
    api->GetAllocatorWithDefaultOptions(&alloc);
    for (int i = 0; i < count; i++) if (names[i]) api->AllocatorFree(alloc, names[i]);
    free(names);
}

// 按关键字在名字列表里找下标，找不到返回 -1
static int ORTFindName(char **names, int count, const char * keywords[], int kwCount) {
    for (int k = 0; k < kwCount; k++) {
        for (int i = 0; i < count; i++) {
            if (names[i] && strstr(names[i], keywords[k])) return i;
        }
    }
    return -1;
}
#endif

- (void)processSamples:(const float *)in count:(NSUInteger)count pitch:(float)semitones indexRate:(float)indexRate output:(float *)out {
#if MM_HAS_ORT
    if (!_loaded) {
        [self dspPitchShift:in count:count semitones:semitones output:out];
        return;
    }

    // ---- 1) HuBERT 提内容特征 ----
    // 输入 [1, N] 16k 波形，输出 [1, T, 768] 或 [768, T]（动态适配）
    int hInCount = 0, hOutCount = 0;
    char **hIn = ORTNames(_ort, _hubert, YES, &hInCount);
    char **hOut = ORTNames(_ort, _hubert, NO, &hOutCount);
    if (hInCount < 1 || hOutCount < 1) {
        ORTFreeNames(_ort, hIn, hInCount); ORTFreeNames(_ort, hOut, hOutCount);
        [self dspPitchShift:in count:count semitones:semitones output:out];
        return;
    }
    int64_t hInShape[2] = {1, (int64_t)count};
    OrtValue *hInput = NULL;
    _ort->CreateTensorWithDataAsOrtValue(_memInfo, (void *)in, count * sizeof(float),
                                         hInShape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &hInput);
    OrtValue *hOutput = NULL;
    _ort->Run(_hubert, NULL, (const char * const *)hIn, (OrtValue const * const *)&hInput, 1,
              (const char * const *)hOut, 1, &hOutput);

    float *feat = NULL;
    _ort->GetTensorMutableData(hOutput, (void **)&feat);
    OrtTensorTypeAndShapeInfo *finfo = NULL;
    _ort->GetTensorTypeAndShape(hOutput, &finfo);
    size_t fdims = 0;
    _ort->GetDimensionsCount(finfo, &fdims);
    int64_t fshape[8] = {1, 768, 1, 1, 0, 0, 0, 0};
    if (fdims > 0 && fdims <= 8) _ort->GetDimensions(finfo, fshape, fdims);
    else fdims = 0;
    _ort->ReleaseTensorTypeAndShapeInfo(finfo);
    if (fdims == 0) {
        _ort->ReleaseValue(hInput); _ort->ReleaseValue(hOutput);
        ORTFreeNames(_ort, hIn, hInCount); ORTFreeNames(_ort, hOut, hOutCount);
        [self dspPitchShift:in count:count semitones:semitones output:out];
        return;
    }

    // 按常见特征维度反查，判定 [1,768,T] 还是 [1,T,768]。
    // 不能用 T>1024 判断——短窗口帧数很小，那样会误判。
    NSUInteger candidates[] = {768, 256, 1024, 512, 128, 80};
    NSUInteger featDim = 0;
    for (NSUInteger c = 0; c < sizeof(candidates)/sizeof(candidates[0]); c++)
        for (size_t d = 0; d < fdims; d++)
            if (fshape[d] == (int64_t)candidates[c]) { featDim = candidates[c]; break; }
    if (fdims < 2 || featDim == 0) {
        _ort->ReleaseValue(hInput); _ort->ReleaseValue(hOutput);
        ORTFreeNames(_ort, hIn, hInCount); ORTFreeNames(_ort, hOut, hOutCount);
        [self dspPitchShift:in count:count semitones:semitones output:out];
        return;
    }
    size_t total = 1;
    for (size_t d = 0; d < fdims; d++) total *= (size_t)fshape[d];
    NSUInteger featFrames = (NSUInteger)(total / featDim);
    // 最后一维是特征维度 -> [1,T,768]；否则 -> [1,768,T]
    BOOL channelFirst = (fshape[fdims-1] != (int64_t)featDim);
    if (featDim == 0 || featDim > 4096 || featFrames == 0) {
        _ort->ReleaseValue(hInput); _ort->ReleaseValue(hOutput);
        ORTFreeNames(_ort, hIn, hInCount); ORTFreeNames(_ort, hOut, hOutCount);
        [self dspPitchShift:in count:count semitones:semitones output:out];
        return;
    }

    // ---- 2) F0 提取 + 变调 ----
    NSUInteger f0Frames = 0;
    float *f0 = (float *)calloc(featFrames, sizeof(float));
    float *f0Raw = (float *)calloc(count, sizeof(float));
    extractF0(in, count, kHubertHop, f0Raw, &f0Frames);
    // 重采样 F0 到特征帧数
    float ratio = powf(2.0f, semitones / 12.0f);
    if (f0Frames != featFrames) {
        MMLinearResample(f0Raw, f0Frames, f0, featFrames);
    } else {
        memcpy(f0, f0Raw, featFrames * sizeof(float));
    }
    for (NSUInteger i = 0; i < featFrames; i++) f0[i] *= ratio;
    free(f0Raw);

    // ---- 3) Index 检索增强（可选） ----
    // index.bin 放模型目录，按 (路径,特征维度) 缓存，避免每帧重载。
    MMIndexStore *index = [MMIndexStore shared];
    NSString *indexPath = [_modelDir stringByAppendingPathComponent:@"index.bin"];
    if (indexRate > 0 && [[NSFileManager defaultManager] fileExistsAtPath:indexPath]) {
        if (![index isLoaded] || ![_indexLoadedPath isEqualToString:indexPath] || _indexLoadedDim != featDim) {
            if ([index loadIndexAtPath:indexPath dim:0]) {
                _indexLoadedPath = indexPath;
                _indexLoadedDim = featDim;
            }
        }
    }

    // ---- 4) Generator 合成 ----
    int gInCount = 0, gOutCount = 0;
    char **gIn = ORTNames(_ort, _generator, YES, &gInCount);
    char **gOut = ORTNames(_ort, _generator, NO, &gOutCount);

    // 按语义匹配输入：hubert/content -> 特征, f0/pitch -> f0, spk/speaker -> 说话人
    const char *featKw[] = {"hubert", "content", "feature"};
    const char *f0Kw[]    = {"f0", "pitch"};
    const char *spkKw[]   = {"spk", "speaker", "sid"};
    const char *volKw[]   = {"volume", "vol"};
    int featIdx = ORTFindName(gIn, gInCount, featKw, 3);
    int f0Idx   = ORTFindName(gIn, gInCount, f0Kw, 2);
    int spkIdx  = ORTFindName(gIn, gInCount, spkKw, 3);
    int volIdx  = ORTFindName(gIn, gInCount, volKw, 2);

    // 重排特征为 generator 期望的 [1, dim, T]（若 channelFirst）
    float *featForGen = (float *)calloc(featDim * featFrames, sizeof(float));
    if (channelFirst) {
        memcpy(featForGen, feat, featDim * featFrames * sizeof(float));
    } else {
        for (NSUInteger t = 0; t < featFrames; t++)
            for (NSUInteger d = 0; d < featDim; d++)
                featForGen[d * featFrames + t] = feat[t * featDim + d];
    }

    // Index 检索：逐帧在 featForGen 上做混合（列向量 [d*T+t]），结果写回同列
    if (indexRate > 0 && index.isLoaded) {
        float q[featDim], r[featDim];
        for (NSUInteger t = 0; t < featFrames; t++) {
            for (NSUInteger d = 0; d < featDim; d++) q[d] = featForGen[d * featFrames + t];
            [index retrieveFeature:q dim:featDim blend:indexRate output:r];
            for (NSUInteger d = 0; d < featDim; d++) featForGen[d * featFrames + t] = r[d];
        }
    }

    OrtValue **gVals = (OrtValue **)calloc(gInCount, sizeof(OrtValue *));
    const char **gNames = (const char **)calloc(gInCount, sizeof(const char *));
    float **gOneBufs = (float **)calloc(gInCount, sizeof(float *));  // 需释放的临时输入缓冲
    int64_t featShape[3] = {1, (int64_t)featDim, (int64_t)featFrames};
    int64_t f0Shape[2]   = {1, (int64_t)featFrames};

    // spk 维度来自模型输入 shape；有 spk.bin 用真实 embedding，否则零向量
    NSUInteger spkDim = 256;
    if (spkIdx >= 0) {
        OrtTensorTypeAndShapeInfo *si = NULL;
        if (_ort->SessionGetInputTypeInfo(_generator, spkIdx, &si) == NULL && si) {
            size_t nd = 0; _ort->GetDimensionsCount(si, &nd);
            int64_t sd[8] = {0};
            if (nd > 0 && nd <= 8) {
                _ort->GetDimensions(si, sd, nd);
                if (nd >= 2 && sd[nd-1] > 0 && sd[nd-1] <= 4096) spkDim = (NSUInteger)sd[nd-1];
            }
            _ort->ReleaseTensorTypeAndShapeInfo(si);
        }
    }
    int64_t spkShape[2] = {1, (int64_t)spkDim};
    float *spkVec = (float *)calloc(spkDim, sizeof(float));
    if (_spk && _spkDim == spkDim) {
        memcpy(spkVec, _spk, spkDim * sizeof(float));
    }

    for (int i = 0; i < gInCount; i++) {
        gNames[i] = gIn[i];
        if (i == featIdx || (featIdx < 0 && i == 0)) {
            _ort->CreateTensorWithDataAsOrtValue(_memInfo, featForGen, featDim * featFrames * sizeof(float),
                                                 featShape, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &gVals[i]);
        } else if (i == f0Idx || (f0Idx < 0 && i == 1)) {
            _ort->CreateTensorWithDataAsOrtValue(_memInfo, f0, featFrames * sizeof(float),
                                                 f0Shape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &gVals[i]);
        } else if (i == spkIdx) {
            _ort->CreateTensorWithDataAsOrtValue(_memInfo, spkVec, spkDim * sizeof(float),
                                                 spkShape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &gVals[i]);
        } else {
            // 其余输入（volume 等）给全 1
            float *one = (float *)calloc(featFrames, sizeof(float));
            for (NSUInteger k = 0; k < featFrames; k++) one[k] = 1.0f;
            gOneBufs[i] = one;
            _ort->CreateTensorWithDataAsOrtValue(_memInfo, one, featFrames * sizeof(float),
                                                 f0Shape, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &gVals[i]);
        }
    }

    OrtValue *gOutput = NULL;
    if (gInCount > 0 && gOutCount > 0) {
        _ort->Run(_generator, NULL, gNames, (OrtValue const * const *)gVals, gInCount,
                  (const char * const *)gOut, 1, &gOutput);
    }

    if (gOutput) {
        float *wave = NULL;
        _ort->GetTensorMutableData(gOutput, (void **)&wave);
        OrtTensorTypeAndShapeInfo *winfo = NULL;
        _ort->GetTensorTypeAndShape(gOutput, &winfo);
        size_t wdims = 0;
        _ort->GetDimensionsCount(winfo, &wdims);
        int64_t wshape[4] = {1, 1, 1, 1};
        _ort->GetDimensions(winfo, wshape, wdims);
        _ort->ReleaseTensorTypeAndShapeInfo(winfo);
        size_t wlen = 1;
        for (size_t d = 0; d < wdims; d++) wlen *= (size_t)wshape[d];

        // generator 输出常为 16k，重采样回输入长度后写出
        float *tmp = (float *)calloc(wlen, sizeof(float));
        memcpy(tmp, wave, wlen * sizeof(float));
        MMLinearResample(tmp, wlen, out, count);
        free(tmp);
        _ort->ReleaseValue(gOutput);
    } else {
        [self dspPitchShift:in count:count semitones:semitones output:out];
    }

    for (int i = 0; i < gInCount; i++) if (gVals[i]) _ort->ReleaseValue(gVals[i]);  // 先释放 ORT value
    for (int i = 0; i < gInCount; i++) free(gOneBufs[i]);                            // 再释放临时缓冲
    free(gOneBufs); free(gVals); free(gNames); free(f0); free(featForGen); free(spkVec);
    _ort->ReleaseValue(hInput); _ort->ReleaseValue(hOutput);
    ORTFreeNames(_ort, hIn, hInCount); ORTFreeNames(_ort, hOut, hOutCount);
    ORTFreeNames(_ort, gIn, gInCount); ORTFreeNames(_ort, gOut, gOutCount);
#else
    [self dspPitchShift:in count:count semitones:semitones output:out];
#endif
}

- (void)dspPitchShift:(const float *)in count:(NSUInteger)count semitones:(float)semitones output:(float *)out {
    if (count == 0) return;
    if (fabsf(semitones) < 0.01f) { memcpy(out, in, count * sizeof(float)); return; }
    float ratio = powf(2.0f, semitones / 12.0f);
    float step = 1.0f / ratio;
    for (NSUInteger i = 0; i < count; i++) {
        float src = i * step;
        NSUInteger i0 = (NSUInteger)src;
        if (i0 + 1 >= count) { out[i] = in[count - 1]; continue; }
        float frac = src - i0;
        out[i] = in[i0] * (1.0f - frac) + in[i0 + 1] * frac;
    }
}

- (void)dealloc {
    free(_spk);
#if MM_HAS_ORT
    if (_hubert) _ort->ReleaseSession(_hubert);
    if (_generator) _ort->ReleaseSession(_generator);
    if (_memInfo) _ort->ReleaseMemoryInfo(_memInfo);
    if (_env) _ort->ReleaseEnv(_env);
#endif
}

@end
