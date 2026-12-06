/* SPDX-License-Identifier: MIT -- NSExceptionHandler compatibility implementation. */
#import <Foundation/Foundation.h>

NSString *const NSUncaughtSystemExceptionException = @"NSUncaughtSystemExceptionException";
NSString *const NSUncaughtRuntimeErrorException = @"NSUncaughtRuntimeErrorException";
NSString *const NSStackTraceKey = @"NSStackTraceKey";

@interface NSExceptionHandler : NSObject {
    id _delegate;
    NSUInteger _exceptionHandlingMask;
    NSUInteger _exceptionHangingMask;
}
+ (NSExceptionHandler *)defaultExceptionHandler;
- (void)setExceptionHandlingMask:(NSUInteger)aMask;
- (NSUInteger)exceptionHandlingMask;
- (void)setExceptionHangingMask:(NSUInteger)aMask;
- (NSUInteger)exceptionHangingMask;
- (void)setDelegate:(id)anObject;
- (id)delegate;
@end

@implementation NSExceptionHandler
+ (NSExceptionHandler *)defaultExceptionHandler {
    static NSExceptionHandler *shared = nil;
    @synchronized(self) {
        if (!shared) shared = [[self alloc] init];
    }
    return shared;
}
- (void)setExceptionHandlingMask:(NSUInteger)aMask { _exceptionHandlingMask = aMask; }
- (NSUInteger)exceptionHandlingMask { return _exceptionHandlingMask; }
- (void)setExceptionHangingMask:(NSUInteger)aMask { _exceptionHangingMask = aMask; }
- (NSUInteger)exceptionHangingMask { return _exceptionHangingMask; }
- (void)setDelegate:(id)anObject { _delegate = anObject; }
- (id)delegate { return _delegate; }
@end
