#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

@interface MMAudioHook : NSObject

+ (instancetype)sharedHook;

// 从 plist 重载参数（半音/index/门限/模型路径），Darwin 通知触发
- (void)applyConfig;

// 由 hook 从 AudioUnit 读到的真实设备采样率（48000/44100/16000），动态修正重采样比
- (void)setDeviceRate:(double)rate;

// 拦截到的一帧 PCM（RemoteIO input bus），原地回写变声结果
- (void)processBufferList:(AudioBufferList *)ioData frames:(UInt32)frames;

@end
