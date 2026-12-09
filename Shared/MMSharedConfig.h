#ifndef MMSharedConfig_h
#define MMSharedConfig_h

#import <Foundation/Foundation.h>

// tweak 注入目标 App 后，目标 App 没有宿主 App 的 App Group 权限，
// 因此不用 App Group，改用越狱环境全局可读写的 Preferences 目录 plist。
static NSString * const MMPrefsPath = @"/var/mobile/Library/Preferences/com.micmask.ios.plist";

// Darwin 通知名：宿主 App 写完 plist 后广播，tweak 收到后重载配置。
static NSString * const MMConfigChangedName = @"com.micmask.configchanged";

// 配置 key
static NSString * const MMKeyEnabled      = @"enabled";       // BOOL
static NSString * const MMKeyPitch        = @"pitch";         // NSNumber 半音，男->女 +12
static NSString * const MMKeyIndexRate    = @"indexRate";     // NSNumber 0~1
static NSString * const MMKeySilenceGate  = @"silenceGate";   // NSNumber dBFS，低于此值直通
static NSString * const MMKeyTargetBundle = @"targetBundle";  // NSString 目标 App bundle id
static NSString * const MMKeyModelDir     = @"modelDir";      // NSString 模型目录（含 .onnx/.index）
static NSString * const MMKeyModelName    = @"modelName";     // NSString 当前音色名
static NSString * const MMKeyUseRVC       = @"useRVC";        // BOOL，NO 时走 DSP 变调降级

// 默认目标：微信
static NSString * const MMDefaultTargetBundle = @"com.tencent.xin";

static inline NSDictionary *MMReadConfig(void) {
    return [NSDictionary dictionaryWithContentsOfFile:MMPrefsPath] ?: @{};
}

#endif /* MMSharedConfig_h */
