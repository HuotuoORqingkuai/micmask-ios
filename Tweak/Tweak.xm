#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import "MMConfig.h"
#import "AudioHook/MMAudioHook.h"

static BOOL gEnabled = NO;
static dispatch_once_t gRateOnce;

// 宿主 App 写完 plist 后发 Darwin 通知，tweak 收到后热更新开关
static void configChangedCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    gEnabled = [MMConfig enabled];
    [[MMAudioHook sharedHook] applyConfig];
}

// AudioUnitRender 是微信麦克风采集的底层出口，input bus = 1。
// 这里在原始采集完成后拦截 ioData，把 PCM 交给音频钩子处理再回写。
%hookf(OSStatus, AudioUnitRender,
       AudioUnit inUnit,
       AudioUnitRenderActionFlags *ioActionFlags,
       const AudioTimeStamp *inTimeStamp,
       UInt32 inBusNumber,
       UInt32 inNumberFrames,
       AudioBufferList *ioData) {
    OSStatus ret = %orig;
    if (ret == noErr && gEnabled && inBusNumber == 1 && ioData && inNumberFrames > 0) {
        // 首次拦截时从 RemoteIO input bus 读真实采样率，修正重采样比（44.1k/48k/16k）
        dispatch_once(&gRateOnce, ^{
            AudioStreamBasicDescription asbd = {0};
            UInt32 size = sizeof(asbd);
            OSStatus s = AudioUnitGetProperty(inUnit, kAudioUnitProperty_StreamFormat,
                                              kAudioUnitScope_Output, 1, &asbd, &size);
            if (s == noErr && asbd.mSampleRate > 0) {
                [[MMAudioHook sharedHook] setDeviceRate:asbd.mSampleRate];
            }
        });
        [[MMAudioHook sharedHook] processBufferList:ioData frames:inNumberFrames];
    }
    return ret;
}

%ctor {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        // 只注入目标 App（微信），其他进程不动，避免全局 hook 拖慢系统
        if (![MMConfig isTargetApp:bundleID]) return;

        gEnabled = [MMConfig enabled];
        [MMConfig registerConfigChangeObserver:configChangedCallback observer:NULL];
        [[MMAudioHook sharedHook] applyConfig];

        NSLog(@"[MicMask] injected into %@, enabled=%d", bundleID, gEnabled);
    }
}
