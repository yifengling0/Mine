/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSProgress.h>
#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSValue.h>
#include <Block.h>
#include <math.h>

#define PROGRESS_KEY(name) NSString *const name = @#name
PROGRESS_KEY(NSProgressKindFile);
PROGRESS_KEY(NSProgressEstimatedTimeRemainingKey);
PROGRESS_KEY(NSProgressThroughputKey);
PROGRESS_KEY(NSProgressFileOperationKindKey);
PROGRESS_KEY(NSProgressFileURLKey);
PROGRESS_KEY(NSProgressFileTotalCountKey);
PROGRESS_KEY(NSProgressFileCompletedCountKey);
PROGRESS_KEY(NSProgressFileAnimationImageKey);
PROGRESS_KEY(NSProgressFileAnimationImageOriginalRectKey);
PROGRESS_KEY(NSProgressFileOperationKindDownloading);
PROGRESS_KEY(NSProgressFileOperationKindDecompressing);
PROGRESS_KEY(NSProgressFileOperationKindReceiving);
PROGRESS_KEY(NSProgressFileOperationKindCopying);
#undef PROGRESS_KEY

typedef void (^ProgressHandler)(void);
typedef enum { ProgressCancel, ProgressPause, ProgressResume } ProgressAction;

@interface MineProgressChild : NSObject {
@public
    NSProgress *progress;
    int64_t units;
    double fraction;
    BOOL transferred;
}
@end
@implementation MineProgressChild
- (void)dealloc { [progress release]; [super dealloc]; }
@end

@interface MineProgressSubscription : NSObject {
@public
    NSString *path;
    NSProgressPublishingHandler begin;
    NSMutableDictionary<NSValue *, id> *endHandlers;
}
@end
@implementation MineProgressSubscription
- (void)dealloc {
    [path release];
    if (begin) Block_release(begin);
    [endHandlers release];
    [super dealloc];
}
@end

@interface MineProgressPublication : NSObject {
@public
    NSString *path;
    __weak NSProgress *progress;
}
@end
@implementation MineProgressPublication
- (void)dealloc { [path release]; [super dealloc]; }
@end

static NSMutableArray<MineProgressSubscription *> *subscribers;
static NSMutableArray<MineProgressPublication *> *publications;

static NSString *progressPath(NSURL *url) {
    return [url isKindOfClass:NSURL.class] && url.isFileURL ? url.URLByStandardizingPath.path : nil;
}

static void notifySubscriber(MineProgressSubscription *subscriber, MineProgressPublication *publication) {
    NSString *prefix = [subscriber->path hasSuffix:@"/"] ? subscriber->path :
        [subscriber->path stringByAppendingString:@"/"];
    if (![publication->path isEqualToString:subscriber->path] && ![publication->path hasPrefix:prefix]) return;
    NSProgress *progress;
    @synchronized (NSProgress.class) {
        if (![subscribers containsObject:subscriber] || ![publications containsObject:publication]) return;
        progress = [[publication->progress retain] autorelease];
    }
    if (!progress) return;
    NSProgressUnpublishingHandler end = subscriber->begin(progress);
    if (!end) return;
    @synchronized (NSProgress.class) {
        if ([subscribers containsObject:subscriber] && [publications containsObject:publication]) {
            id copy = Block_copy(end);
            subscriber->endHandlers[[NSValue valueWithPointer:publication]] = copy;
            Block_release(copy);
            return;
        }
    }
    end();
}

@interface NSProgress () {
    __weak NSProgress *_parent;
    NSMutableArray<MineProgressChild *> *_children;
    NSMutableDictionary *_userInfo;
    NSString *_localizedDescription, *_localizedAdditionalDescription;
    int64_t _total, _completed;
    BOOL _cancelled, _paused;
    ProgressHandler _handlers[3];
    MineProgressPublication *_publication;
}
@end

static NSString *const progressStackKey = @"Mine.NSProgress.Current";
static NSMutableArray *currentStack(BOOL create) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    NSMutableArray *stack = thread[progressStackKey];
    if (!stack && create) {
        stack = [NSMutableArray array];
        thread[progressStackKey] = stack;
    }
    return stack;
}

@implementation NSProgress
+ (id)addSubscriberForFileURL:(NSURL *)url withPublishingHandler:(NSProgressPublishingHandler)handler {
    NSString *path = progressPath(url);
    if (!path.length || !handler) mineRaise(NSInvalidArgumentException, @"Progress subscription requires a file URL and handler");
    MineProgressSubscription *subscriber = [[[MineProgressSubscription alloc] init] autorelease];
    subscriber->path = [path copy];
    subscriber->begin = Block_copy(handler);
    subscriber->endHandlers = [NSMutableDictionary new];
    NSArray *existing;
    @synchronized (NSProgress.class) {
        if (!subscribers) subscribers = [NSMutableArray new];
        [subscribers addObject:subscriber];
        existing = [[publications copy] autorelease];
    }
    for (MineProgressPublication *publication in existing) notifySubscriber(subscriber, publication);
    return subscriber;
}
+ (void)removeSubscriber:(id)token {
    NSArray *handlers;
    @synchronized (NSProgress.class) {
        if (![subscribers containsObject:token]) return;
        MineProgressSubscription *subscriber = [[token retain] autorelease];
        [subscribers removeObjectIdenticalTo:subscriber];
        handlers = subscriber->endHandlers.allValues;
        [subscriber->endHandlers removeAllObjects];
    }
    for (NSProgressUnpublishingHandler handler in handlers) handler();
}
- (void)publish {
    MineProgressPublication *publication;
    NSArray *existing;
    @synchronized (NSProgress.class) {
        if (_publication) return;
        NSString *path = progressPath(_userInfo[NSProgressFileURLKey]);
        if (!path.length) return;
        publication = [[[MineProgressPublication alloc] init] autorelease];
        publication->path = [path copy];
        publication->progress = self;
        _publication = [publication retain];
        if (!publications) publications = [NSMutableArray new];
        [publications addObject:publication];
        existing = [[subscribers copy] autorelease];
    }
    for (MineProgressSubscription *subscriber in existing) notifySubscriber(subscriber, publication);
}
- (void)unpublish {
    NSMutableArray *handlers = [NSMutableArray array];
    @synchronized (NSProgress.class) {
        if (!_publication) return;
        NSValue *key = [NSValue valueWithPointer:_publication];
        [publications removeObjectIdenticalTo:_publication];
        [_publication release];
        _publication = nil;
        for (MineProgressSubscription *subscriber in subscribers) {
            id handler = subscriber->endHandlers[key];
            if (handler) [handlers addObject:handler];
            [subscriber->endHandlers removeObjectForKey:key];
        }
    }
    for (NSProgressUnpublishingHandler handler in handlers) handler();
}
+ (NSProgress *)currentProgress {
    MineProgressChild *frame = currentStack(NO).lastObject;
    return frame ? frame->progress : nil;
}
+ (NSProgress *)discreteProgressWithTotalUnitCount:(int64_t)count {
    NSProgress *progress = [[[self alloc] initWithParent:nil userInfo:nil] autorelease];
    progress.totalUnitCount = count;
    return progress;
}
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)count {
    MineProgressChild *frame = currentStack(NO).lastObject;
    return [self progressWithTotalUnitCount:count parent:frame ? frame->progress : nil
                         pendingUnitCount:frame ? frame->units : 0];
}
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)count parent:(NSProgress *)parent
                         pendingUnitCount:(int64_t)units {
    NSProgress *progress = [self discreteProgressWithTotalUnitCount:count];
    [parent addChild:progress withPendingUnitCount:units];
    return progress;
}
- (instancetype)init {
    return [self initWithParent:nil userInfo:nil];
}
- (instancetype)initWithParent:(NSProgress *)parent userInfo:(NSDictionary *)userInfo {
    if ((self = [super init])) {
        _children = [NSMutableArray new];
        _userInfo = userInfo ? [userInfo mutableCopy] : [NSMutableDictionary new];
        _cancellable = _pausable = YES;
        MineProgressChild *frame = currentStack(NO).lastObject;
        if (parent && frame && frame->progress == parent)
            [parent addChild:self withPendingUnitCount:frame->units];
        else if (parent) {
            [self release];
            mineRaise(NSInvalidArgumentException, @"A progress parent must be current");
        }
    }
    return self;
}
- (void)becomeCurrentWithPendingUnitCount:(int64_t)units {
    if (units < 0) mineRaise(NSInvalidArgumentException, @"Pending units must be nonnegative");
    MineProgressChild *frame = [MineProgressChild new];
    frame->progress = [self retain];
    frame->units = units;
    [currentStack(YES) addObject:frame];
    [frame release];
}
- (void)resignCurrent {
    NSMutableArray *stack = currentStack(NO);
    MineProgressChild *frame = stack.lastObject;
    if (!frame || frame->progress != self)
        mineRaise(NSInvalidArgumentException, @"Only the current progress can resign");
    [[self retain] autorelease];
    int64_t remaining = frame->units;
    [stack removeLastObject];
    if (remaining > 0) {
        @synchronized (NSProgress.class) {
            self.completedUnitCount = _completed > INT64_MAX-remaining ? INT64_MAX : _completed+remaining;
        }
    }
}
- (void)performAsCurrentWithPendingUnitCount:(int64_t)units usingBlock:(void (^)(void))block {
    if (!block) return;
    [self becomeCurrentWithPendingUnitCount:units];
    @try { block(); } @finally { [self resignCurrent]; }
}
- (void)addChild:(NSProgress *)child withPendingUnitCount:(int64_t)units {
    if (![child isKindOfClass:NSProgress.class] || units < 0)
        mineRaise(NSInvalidArgumentException, @"A progress child and nonnegative units are required");
    @synchronized (NSProgress.class) {
        for (NSProgress *ancestor = self; ancestor; ancestor = ancestor->_parent)
            if (child == ancestor) mineRaise(NSInvalidArgumentException, @"Progress cannot contain itself");
        if (child->_parent) mineRaise(NSInvalidArgumentException, @"Progress already has a parent");
        MineProgressChild *link = [MineProgressChild new];
        link->progress = [child retain];
        link->units = units;
        [_children addObject:link];
        [link release];
        child->_parent = self;
        MineProgressChild *frame = currentStack(NO).lastObject;
        if (frame && frame->progress == self) frame->units = 0;
    }
    [self mineChildChanged:child];
    if (self.cancelled) [child cancel];
    if (self.paused) [child pause];
}
- (double)mineFractionLocked {
    if (_total <= 0 || _completed < 0) return 0;
    double complete = _completed;
    for (MineProgressChild *child in _children)
        if (!child->transferred) complete += child->units * child->fraction;
    return fmax(0,fmin(1,complete/_total));
}
- (void)mineWillChangeProgress {
    [self willChangeValueForKey:@"fractionCompleted"];
    [self willChangeValueForKey:@"finished"];
    [self willChangeValueForKey:@"indeterminate"];
}
- (void)mineDidChangeProgress {
    [self didChangeValueForKey:@"indeterminate"];
    [self didChangeValueForKey:@"finished"];
    [self didChangeValueForKey:@"fractionCompleted"];
    NSProgress *parent = _parent;
    [parent mineChildChanged:self];
}
- (void)mineChildChanged:(NSProgress *)child {
    @synchronized (NSProgress.class) {
        for (NSUInteger index = 0; index < _children.count; ++index) {
            MineProgressChild *link = _children[index];
            if (link->progress != child || link->transferred) continue;
            double fraction = [child mineFractionLocked];
            if (link->fraction == fraction) return;
            [self mineWillChangeProgress];
            link->fraction = fraction;
            if (fraction == 1) {
                [self willChangeValueForKey:@"completedUnitCount"];
                link->transferred = YES;
                _completed = _completed > INT64_MAX-link->units ? INT64_MAX : _completed+link->units;
                [self didChangeValueForKey:@"completedUnitCount"];
                [_children removeObjectAtIndex:index];
            }
            [self mineDidChangeProgress];
            return;
        }
    }
}
- (int64_t)totalUnitCount { @synchronized (NSProgress.class) { return _total; } }
- (int64_t)completedUnitCount { @synchronized (NSProgress.class) { return _completed; } }
- (void)setTotalUnitCount:(int64_t)value {
    @synchronized (NSProgress.class) {
        if (_total == value) return;
        [self mineWillChangeProgress];
        _total = value;
        [self mineDidChangeProgress];
    }
}
- (void)setCompletedUnitCount:(int64_t)value {
    @synchronized (NSProgress.class) {
        if (_completed == value) return;
        [self mineWillChangeProgress];
        _completed = value;
        [self mineDidChangeProgress];
    }
}
- (double)fractionCompleted { @synchronized (NSProgress.class) { return [self mineFractionLocked]; } }
- (BOOL)isFinished { return self.fractionCompleted == 1; }
- (BOOL)isIndeterminate {
    @synchronized (NSProgress.class) { return _total < 0 || _completed < 0 || (!_total && !_completed); }
}
- (BOOL)isCancelled { @synchronized (NSProgress.class) { return _cancelled; } }
- (BOOL)isPaused { @synchronized (NSProgress.class) { return _paused; } }
- (NSDictionary *)userInfo {
    @synchronized (NSProgress.class) { return [[_userInfo copy] autorelease]; }
}
- (void)setUserInfoObject:(id)value forKey:(NSProgressUserInfoKey)key {
    if (!key) return;
    @synchronized (NSProgress.class) {
        if (value) _userInfo[key] = value;
        else [_userInfo removeObjectForKey:key];
    }
}
- (NSString *)localizedDescription {
    @synchronized (NSProgress.class) {
        return [[_localizedDescription retain] autorelease] ?:
            [NSString stringWithFormat:@"%.0f%% completed",[self mineFractionLocked]*100];
    }
}
- (void)setLocalizedDescription:(NSString *)description {
    @synchronized (NSProgress.class) {
        NSString *previous = _localizedDescription;
        _localizedDescription = [description copy];
        [previous release];
    }
}
- (NSString *)localizedAdditionalDescription {
    @synchronized (NSProgress.class) {
        return [[_localizedAdditionalDescription retain] autorelease] ?:
            [NSString stringWithFormat:@"%lld of %lld",(long long)_completed,(long long)_total];
    }
}
- (void)setLocalizedAdditionalDescription:(NSString *)description {
    @synchronized (NSProgress.class) {
        NSString *previous = _localizedAdditionalDescription;
        _localizedAdditionalDescription = [description copy];
        [previous release];
    }
}
- (ProgressHandler)mineHandler:(ProgressAction)action {
    @synchronized (NSProgress.class) {
        return _handlers[action] ? [(id)Block_copy(_handlers[action]) autorelease] : nil;
    }
}
- (void)mineSetHandler:(ProgressHandler)handler action:(ProgressAction)action {
    @synchronized (NSProgress.class) {
        ProgressHandler old = _handlers[action];
        _handlers[action] = handler ? Block_copy(handler) : nil;
        if (old) Block_release(old);
    }
}
- (ProgressHandler)cancellationHandler { return [self mineHandler:ProgressCancel]; }
- (ProgressHandler)pausingHandler { return [self mineHandler:ProgressPause]; }
- (ProgressHandler)resumingHandler { return [self mineHandler:ProgressResume]; }
- (void)setCancellationHandler:(ProgressHandler)handler { [self mineSetHandler:handler action:ProgressCancel]; }
- (void)setPausingHandler:(ProgressHandler)handler { [self mineSetHandler:handler action:ProgressPause]; }
- (void)setResumingHandler:(ProgressHandler)handler { [self mineSetHandler:handler action:ProgressResume]; }
- (void)mineApplyAction:(ProgressAction)action {
    NSArray *children;
    ProgressHandler handler;
    @synchronized (NSProgress.class) {
        BOOL *flag = action == ProgressCancel ? &_cancelled : &_paused;
        BOOL next = action != ProgressResume;
        if (*flag == next) return;
        NSString *key = action == ProgressCancel ? @"cancelled" : @"paused";
        [self willChangeValueForKey:key];
        *flag = next;
        [self didChangeValueForKey:key];
        handler = [self mineHandler:action];
        children = [[_children copy] autorelease];
    }
    if (handler) handler();
    for (MineProgressChild *child in children) [child->progress mineApplyAction:action];
}
- (void)cancel { [self mineApplyAction:ProgressCancel]; }
- (void)pause { [self mineApplyAction:ProgressPause]; }
- (void)resume { [self mineApplyAction:ProgressResume]; }
- (void)dealloc {
    [self unpublish];
    [_children release];
    [_userInfo release];
    [_kind release];
    [_localizedDescription release];
    [_localizedAdditionalDescription release];
    for (unsigned index = 0; index < 3; ++index)
        if (_handlers[index]) Block_release(_handlers[index]);
    [super dealloc];
}
@end
