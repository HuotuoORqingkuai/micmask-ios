#import "MMConfig.h"
#import "../Shared/MMSharedConfig.h"
#import <CoreFoundation/CoreFoundation.h>

@implementation MMConfig

+ (NSDictionary *)read {
    return MMReadConfig();
}

+ (BOOL)enabled {
    NSDictionary *d = [self read];
    return [d[MMKeyEnabled] boolValue];
}

+ (BOOL)isTargetApp:(NSString *)bundleID {
    NSDictionary *d = [self read];
    NSString *target = d[MMKeyTargetBundle] ?: MMDefaultTargetBundle;
    return [bundleID isEqualToString:target];
}

+ (float)pitch {
    return [[self read][MMKeyPitch] floatValue];
}

+ (float)indexRate {
    return [[self read][MMKeyIndexRate] floatValue];
}

+ (float)silenceGate {
    id v = [self read][MMKeySilenceGate];
    return v ? [v floatValue] : -50.0f;
}

+ (BOOL)useRVC {
    id v = [self read][MMKeyUseRVC];
    return v ? [v boolValue] : YES;
}

+ (NSString *)modelDir {
    return [self read][MMKeyModelDir] ?: @"";
}

+ (void)registerConfigChangeObserver:(CFNotificationCallback)callback observer:(void *)observer {
    CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        observer,
        callback,
        (__bridge CFStringRef)MMConfigChangedName,
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately
    );
}

@end
