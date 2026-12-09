#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

@interface MMConfig : NSObject
+ (NSDictionary *)read;
+ (BOOL)enabled;
+ (BOOL)isTargetApp:(NSString *)bundleID;
+ (float)pitch;
+ (float)indexRate;
+ (float)silenceGate;
+ (BOOL)useRVC;
+ (NSString *)modelDir;
+ (void)registerConfigChangeObserver:(CFNotificationCallback)callback observer:(void *)observer;
@end
