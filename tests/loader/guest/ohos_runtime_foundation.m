/* SPDX-License-Identifier: MIT */
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSTimer.h>

@interface MineRunLoopProbe : NSObject
@property(nonatomic) BOOL fired;
@end

@implementation MineRunLoopProbe
- (void)tick:(NSTimer *)timer {
    (void)timer;
    self.fired = YES;
}
@end

int main(void) {
    @autoreleasepool {
        MineRunLoopProbe *probe = [[MineRunLoopProbe alloc] init];
        [NSTimer scheduledTimerWithTimeInterval:0.01 target:probe selector:@selector(tick:)
                                      userInfo:nil repeats:NO];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        if (!probe.fired) return 1;
        NSString *path = @"/Applications/.mine-foundation-probe";
        NSData *data = [NSData dataWithBytes:"Mine" length:4];
        if (![data writeToFile:path atomically:NO]) return 2;
        NSData *readback = [NSData dataWithContentsOfFile:path];
        BOOL removed = [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
        return removed && [readback isEqualToData:data] ? 0 : 3;
    }
}
