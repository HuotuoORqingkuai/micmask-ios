#import <Foundation/Foundation.h>

@interface MMRVCEngine : NSObject

+ (instancetype)sharedEngine;

// 加载模型目录（hubert.onnx / generator.onnx / 可选 f0 模型），成功返回 YES
- (BOOL)loadModelAtDirectory:(NSString *)dir;
- (BOOL)isLoaded;

// RVC 推理：16kHz 单声道 float，输入/输出同长度
- (void)processSamples:(const float *)in
                 count:(NSUInteger)count
                 pitch:(float)semitones
            indexRate:(float)indexRate
                output:(float *)out;

// 无模型时降级：DSP 变调（重采样法），保证端到端能出声
- (void)dspPitchShift:(const float *)in
                count:(NSUInteger)count
            semitones:(float)semitones
               output:(float *)out;

// 线性插值重采样（hook 层 48k <-> 16k 转换用）
+ (void)resample:(const float *)in count:(NSUInteger)inCount to:(float *)out count:(NSUInteger)outCount;

@end
