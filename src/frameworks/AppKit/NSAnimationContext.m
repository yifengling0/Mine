/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <Block.h>
#import <QuartzCore/QuartzCore.h>
#import "../QuartzCore/CAAnimationPrivate.h"
#include <math.h>
#import <objc/runtime.h>

/* The seal and each in-flight animation own one count. A new handler
   starts a new group of counts even inside an existing context. */
@interface MineAnimationCompletion : NSObject {
  @public
    NSUInteger pending;
    void (^callback)(void);
}
- (void)finish;
@end
@implementation MineAnimationCompletion
- (void)finish {
    if (--pending == 0 && callback) {
        if (NSThread.isMainThread)
            callback();
        else
            [NSRunLoop.mainRunLoop performBlock:callback];
    }
}
- (void)dealloc {
    if (callback)
        Block_release(callback);
    [super dealloc];
}
@end

@interface NSAnimationContext () {
  @public
    MineAnimationCompletion *_completion;
}
@end
static NSString *const stackKey = @"org.mine.AppKit.animationGroups";
@implementation NSAnimationContext
- (instancetype)init {
    if ((self = [super init]))
        _duration = .25;
    return self;
}
+ (NSMutableArray *)mineStack {
    NSMutableDictionary *dict = NSThread.currentThread.threadDictionary;
    NSMutableArray *stack = dict[stackKey];
    if (!stack) {
        stack = [NSMutableArray array];
        [stack addObject:[[[self alloc] init] autorelease]];
        dict[stackKey] = stack;
    }
    return stack;
}
+ (NSAnimationContext *)currentContext {
    return [self mineStack].lastObject;
}
+ (void)beginGrouping {
    NSMutableArray *stack = [self mineStack];
    NSAnimationContext *group = [[[self alloc] init] autorelease];
    group.duration = self.currentContext.duration;
    group.allowsImplicitAnimation = self.currentContext.allowsImplicitAnimation;
    [CATransaction begin];
    [stack addObject:group];
}
+ (void)endGrouping {
    NSMutableArray *stack = [self mineStack];
    if (stack.count < 2)
        mineRaise(NSInternalInconsistencyException, @"Unbalanced animation grouping");
    NSAnimationContext *group = [[stack.lastObject retain] autorelease];
    [stack removeLastObject];
    [CATransaction commit];
    group.completionHandler = nil;
}
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *))changes
        completionHandler:(void (^)(void))completion {
    [self beginGrouping];
    @try {
        self.currentContext.completionHandler = completion;
        if (changes)
            changes(self.currentContext);
    } @finally {
        [self endGrouping];
    }
}
- (void (^)(void))completionHandler {
    return _completion ? _completion->callback : nil;
}
- (void)setCompletionHandler:(void (^)(void))block {
    if (self.completionHandler == block)
        return;
    MineAnimationCompletion *old = _completion;
    _completion = nil;
    if (block) {
        _completion = [MineAnimationCompletion new];
        _completion->pending = 1;
        _completion->callback = Block_copy(block);
    }
    [old finish];
    [old release];
}
- (void)dealloc {
    [_completion release];
    [super dealloc];
}
@end

@interface MinePropertyAnimation : NSObject {
  @public
    NSTimer *timer;
    id target;
    const void *key;
    NSTimeInterval start, duration;
    CAAnimation *animation;
    void (^apply)(CGFloat fraction);
    NSArray *completions;
}
- (void)tick:(NSTimer *)sender;
- (void)finish;
@end
@implementation MinePropertyAnimation
- (void)tick:(NSTimer *)sender {
    double elapsed=NSProcessInfo.processInfo.systemUptime-start;
    BOOL done=elapsed>=duration, visible=YES;
    CGFloat t=animation ? mineCATimingFraction(animation,elapsed,&visible,&done) : fmin(1,elapsed/duration);
    [self retain];
    @try {
        if (visible || done) apply(done ? 1 : t);
        if (done && timer)
            [self finish];
    } @finally {
        [self release];
    }
}
- (void)finish {
    [self retain];
    [timer invalidate];
    timer = nil;
    objc_setAssociatedObject(target, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (MineAnimationCompletion *group in completions)
        [group finish];
    [self release];
}
- (void)dealloc {
    if (apply)
        Block_release(apply);
    [target release];
    [animation release];
    [completions release];
    [super dealloc];
}
@end
NSTimer *mineAnimationTimer(id target, SEL selector, NSTimeInterval interval,
                            NSRunLoop *loop, NSArray *modes) {
    NSTimer *timer=[NSTimer timerWithTimeInterval:interval target:target selector:selector
                                       userInfo:nil repeats:YES];
    for (NSString *mode in modes) [loop addTimer:timer forMode:mode];
    return timer;
}
static void animate(id target, const void *key, NSString *property, BOOL changed, void (^apply)(CGFloat)) {
    NSAnimationContext *ctx = NSAnimationContext.currentContext;
    MinePropertyAnimation *old = objc_getAssociatedObject(target, key);
    [old finish];
    BOOL specified=[target respondsToSelector:@selector(animationForKey:)];
    CAAnimation *definition=specified ? [target animationForKey:property] : nil;
    NSTimeInterval interval=definition.duration>0 ? definition.duration : ctx.duration;
    if (!changed || (specified && !definition) || !(interval>0) || !isfinite(interval)) {
        apply(1);
        return;
    }
    MinePropertyAnimation *a = [[[MinePropertyAnimation alloc] init] autorelease];
    NSMutableArray *groups = [NSMutableArray array];
    for (NSAnimationContext *group in [NSAnimationContext mineStack]) {
        if (group->_completion) {
            group->_completion->pending++;
            [groups addObject:group->_completion];
        }
    }
    a->completions = [groups copy];
    a->duration=interval;
    a->animation=[definition copy];
    a->animation.duration=interval;
    a->start = NSProcessInfo.processInfo.systemUptime;
    a->target = [target retain];
    a->key = key;
    a->apply = Block_copy(apply);
    a->timer = mineAnimationTimer(a, @selector(tick:),
                                 a->duration < 1.0 / 60 ? a->duration : 1.0 / 60,
                                 NSRunLoop.currentRunLoop, @[NSRunLoopCommonModes]);
    objc_setAssociatedObject(target, key, a, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@interface MineAnimator : NSObject {
  @public
    id target;
}
@end
@implementation MineAnimator
- (id)forwardingTargetForSelector:(SEL)sel {
    return target;
}
- (void)setConstant:(CGFloat)value {
    NSLayoutConstraint *c = target;
    CGFloat from = c.constant;
    animate(c, @selector(setConstant:), @"constant", from != value, ^(CGFloat t) {
      c.constant = from + (value - from) * t;
    });
}
- (void)setAlphaValue:(CGFloat)value {
    NSView *v = target;
    CGFloat from = v.alphaValue;
    animate(v, @selector(setAlphaValue:), @"alphaValue", from != value, ^(CGFloat t) {
      v.alphaValue = from + (value - from) * t;
    });
}
- (void)setFrame:(NSRect)to {
    NSView *v = target;
    NSRect from = v.frame;
    animate(v, @selector(setFrame:), @"frame", !NSEqualRects(from, to), ^(CGFloat t) {
      v.frame = NSMakeRect(from.origin.x + (to.origin.x - from.origin.x) * t,
                           from.origin.y + (to.origin.y - from.origin.y) * t,
                           from.size.width + (to.size.width - from.size.width) * t,
                           from.size.height + (to.size.height - from.size.height) * t);
    });
}
- (void)dealloc {
    [target release];
    [super dealloc];
}
@end
id mineAnimator(id target) {
    MineAnimator *wrapper = [[[MineAnimator alloc] init] autorelease];
    wrapper->target = [target retain];
    return wrapper;
}
