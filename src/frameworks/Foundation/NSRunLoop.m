/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#import "FoundationPrivate.h"
#import "MineRunLoop.h"
#include <Block.h>
#include <CoreFoundation/CFRunLoop.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSTimer.h>
#import <Foundation/NSPort.h>
#import <objc/message.h>
#import <objc/runtime.h>
#define MINE_DISPATCH_BACKEND_IMPL
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <mine/dispatch_linux.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>

NSRunLoopMode const NSDefaultRunLoopMode = @"kCFRunLoopDefaultMode";
NSRunLoopMode const NSRunLoopCommonModes = @"kCFRunLoopCommonModes";

static pthread_mutex_t scheduleLock = PTHREAD_MUTEX_INITIALIZER;
static double monotonicNow(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return time.tv_sec + time.tv_nsec * 1e-9;
}
typedef struct RunItem RunItem;
struct RunItem {
    RunItem *next;
    NSMutableArray *modes;
    NSTimer *timer;
    void (^block)(void);
    id target, argument;
    SEL selector;
    NSUInteger order;
    double due;
    BOOL delayed, timerCommon;
};
typedef struct RunFrame {
    struct RunFrame *parent;
    BOOL stopped;
} RunFrame;

@interface MineLoopRegistration : NSObject {
  @public
    __weak NSRunLoop *loop;
    NSString *mode;
    MineRunLoopParticipant *item;
}
@end
@implementation MineLoopRegistration
- (void)dealloc {
    [mode release];
    [item release];
    [super dealloc];
}
@end

@interface NSRunLoop () {
  @package
    RunItem *_items;
    NSUInteger _pendingBlockCount;
    NSMutableArray *_participants;
    RunFrame *_frame;
    BOOL _waiting, _preferExternal;
    NSString *_mode;
    NSMutableArray *_commonModes;
    int _wakeFD, _basicWait, _commonWait, _dispatchFD, _displayFD;
    void (^_readDisplay)(void);
    NSUInteger _generation;
}
@end
extern int _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *);
static int watchFD(int wait, int fd, uint32_t flags, int op) {
    struct epoll_event event = {.events = flags, .data.fd = fd};
    return mine_dispatch_epoll_ctl(wait, op, fd, &event);
}
static void consumeMainQueueWake(NSRunLoop *loop) {
    eventfd_t signals;
    int result;
    do {
        result = mine_dispatch_eventfd_read(loop->_dispatchFD, &signals);
    } while (result < 0 && errno == EINTR);
    if (result < 0 && errno != EAGAIN)
        mineRaise(NSInternalInconsistencyException, @"Cannot consume dispatch main queue wakeup");
}
static void wakeLoop(NSRunLoop *loop) {
    if (loop) {
        int rc;
        do {
            rc = mine_dispatch_eventfd_write(loop->_wakeFD, 1);
        } while (rc < 0 && errno == EINTR);
    }
}
static MineLoopRegistration *registration(NSRunLoop *loop, MineRunLoopParticipant *item,
                                          NSString *mode) {
    for (MineLoopRegistration *r in loop->_participants)
        if (r->item == item && [r->mode isEqual:mode])
            return r;
    return nil;
}
static BOOL matchesMode(MineLoopRegistration *r, NSString *mode, BOOL common) {
    return [r->mode isEqual:mode] || (common && [r->mode isEqual:NSRunLoopCommonModes]);
}
static void unlinkRegistration(NSRunLoop *loop, MineLoopRegistration *r) {
    [r->item->registrations removeObjectIdenticalTo:r];
    if (loop) {
        [loop->_participants removeObjectIdenticalTo:r];
        wakeLoop(loop);
    }
}
@implementation MineRunLoopParticipant
- (instancetype)init {
    if ((self = [super init])) {
        valid = YES;
        registrations = [NSMutableArray new];
    }
    return self;
}
- (void)signalSource {
    pthread_mutex_lock(&scheduleLock);
    pending = valid;
    pthread_mutex_unlock(&scheduleLock);
}
- (void)signalSourceAndWakeLoops {
    pthread_mutex_lock(&scheduleLock);
    pending = valid;
    for (MineLoopRegistration *registration in registrations) {
        NSRunLoop *owner = registration->loop;
        if (owner) wakeLoop(owner);
    }
    pthread_mutex_unlock(&scheduleLock);
}
- (BOOL)isValid {
    pthread_mutex_lock(&scheduleLock);
    BOOL result = valid;
    pthread_mutex_unlock(&scheduleLock);
    return result;
}
- (void)invalidate {
    // Removing the last registration can drop the last external reference.
    [self retain];
    pthread_mutex_lock(&scheduleLock);
    @try {
        valid = pending = NO;
        while (registrations.count) {
            MineLoopRegistration *r = [[registrations lastObject] retain];
            NSRunLoop *owner = [r->loop retain];
            unlinkRegistration(owner, r);
            pthread_mutex_unlock(&scheduleLock);
            @try {
                if (owner)
                    [self scheduled:NO onLoop:owner mode:r->mode];
            } @finally {
                [owner release];
                [r release];
                pthread_mutex_lock(&scheduleLock);
            }
        }
    } @finally {
        pthread_mutex_unlock(&scheduleLock);
        [self release];
    }
}
- (void)performActivity:(NSUInteger)activity {
}
- (void)scheduled:(BOOL)added onLoop:(NSRunLoop *)loop mode:(NSString *)mode {
}
- (void)dealloc {
    [registrations release];
    [super dealloc];
}
@end

/* Enter and leave with scheduleLock held. Snapshot before invoking clients:
 * callbacks may remove registrations, stop this activation or enter a nested loop. */
static void notifyObservers(NSRunLoop *loop, NSString *mode, NSUInteger activity) {
    NSUInteger registrations = loop->_participants.count;
    if (!registrations)
        return;
    MineRunLoopParticipant *local[8];
    MineRunLoopParticipant **snapshot = local;
    NSUInteger count = 0;
    BOOL common = [loop->_commonModes containsObject:mode];
    @try {
        for (MineLoopRegistration *r in loop->_participants) {
            MineRunLoopParticipant *p = r->item;
            if (!p->observer || !(p->activities & activity) || !matchesMode(r, mode, common))
                continue;
            // One observer may be registered both in this mode and in common modes.
            NSUInteger i = 0;
            while (i < count && snapshot[i] != p)
                ++i;
            if (i != count)
                continue;
            if (snapshot == local && count == sizeof(local) / sizeof(*local)) {
                snapshot = mineAlloc(registrations, sizeof(*snapshot));
                memcpy(snapshot, local, sizeof(local));
            }
            snapshot[count++] = [p retain];
        }
        for (NSUInteger i = 0; i < count; ++i) {
            MineRunLoopParticipant *p = snapshot[i];
            if (!p->valid || p->firing ||
                !(registration(loop, p, mode) ||
                  (common && registration(loop, p, NSRunLoopCommonModes))))
                continue;
            p->firing = YES;
            pthread_mutex_unlock(&scheduleLock);
            @try {
                [p performActivity:activity];
            } @finally {
                if (!p->repeats)
                    [p invalidate];
                pthread_mutex_lock(&scheduleLock);
                p->firing = NO;
            }
        }
    } @finally {
        // Releasing the last observer can invoke its client's context release hook.
        if (count) {
            pthread_mutex_unlock(&scheduleLock);
            for (NSUInteger i = 0; i < count; ++i)
                [snapshot[i] release];
            if (snapshot != local)
                free(snapshot);
            pthread_mutex_lock(&scheduleLock);
        }
    }
}
@interface NSTimer () {
  @package
    NSRunLoop *_loop;
    double _due, _interval, _tolerance;
    BOOL _valid, _repeats, _firing;
    SEL _selector;
    id _target, _info;
    void (^_action)(NSTimer *);
}
@end

/* Removing a registration may destroy user objects. Unlink under the scheduler
 * mutex, then release only after unlocking so dealloc may reenter the loop. */
static void disposeItems(RunItem *item) {
    while (item) {
        RunItem *next = item->next;
        [item->modes release];
        [item->timer release];
        [item->target release];
        [item->argument release];
        if (item->block)
            Block_release(item->block);
        free(item);
        item = next;
    }
}
static NSMutableArray *ownedModes(NSArray *modes) {
    if (!modes.count)
        mineRaise(NSInvalidArgumentException, @"A run loop source requires at least one mode");
    NSMutableArray *names = [[NSMutableArray alloc] initWithCapacity:modes.count];
    for (NSString *name in modes)
        [names addObject:[NSString stringWithString:name]];
    return names;
}
static RunItem *newItem(NSArray *modes) {
    NSMutableArray *names = ownedModes(modes);
    RunItem *item = calloc(1, sizeof(*item));
    if (!item) {
        [names release];
        mineRaise(NSMallocException, @"Cannot allocate run loop source");
    }
    item->modes = names;
    return item;
}
static void enqueueLocked(NSRunLoop *loop, RunItem *item) {
    if (item->block)
        ++loop->_pendingBlockCount;
    RunItem **tail = &loop->_items;
    while (*tail && (*tail)->order <= item->order)
        tail = &(*tail)->next;
    item->next = *tail;
    *tail = item;
    wakeLoop(loop);
}
static BOOL activeInMode(NSRunLoop *loop, RunItem *item, NSString *mode) {
    return [item->modes containsObject:mode] ||
           (!item->timer && [item->modes containsObject:NSRunLoopCommonModes] &&
            [loop->_commonModes containsObject:mode]);
}
/* CF blocks are a run-loop phase, not sources competing with source0 callbacks.
 * Detach only the current batch: callbacks may enqueue more work or reenter.
 * Enter and leave with scheduleLock held, including the exceptional path. */
static BOOL performBlockBatchLocked(NSRunLoop *loop, NSString *mode,
                                    const NSUInteger *eventGeneration) {
    if (!loop->_pendingBlockCount)
        return NO;
    RunItem *batch = NULL, **tail = &batch;
    for (RunItem **slot = &loop->_items; *slot;) {
        RunItem *item = *slot;
        if (item->block && activeInMode(loop, item, mode)) {
            --loop->_pendingBlockCount;
            *slot = item->next;
            item->next = NULL;
            *tail = item;
            tail = &item->next;
        } else
            slot = &item->next;
    }
    if (!batch)
        return NO;
    pthread_mutex_unlock(&scheduleLock);
    @try {
        while (batch) {
            RunItem *item = batch;
            batch = item->next;
            item->next = NULL;
            @try {
                item->block();
            } @finally {
                disposeItems(item);
            }
            if (batch && eventGeneration) {
                pthread_mutex_lock(&scheduleLock);
                BOOL eventWokeCaller = *eventGeneration != loop->_generation;
                pthread_mutex_unlock(&scheduleLock);
                if (eventWokeCaller) break;
            }
        }
    } @finally {
        pthread_mutex_lock(&scheduleLock);
        if (batch) {
            /* All blocks have order zero. Keep unexecuted old blocks before
             * newly enqueued work without reordering timers or selectors. */
            RunItem *last = batch;
            ++loop->_pendingBlockCount;
            while (last->next) {
                last = last->next;
                ++loop->_pendingBlockCount;
            }
            last->next = loop->_items;
            loop->_items = batch;
            wakeLoop(loop);
        }
    }
    return YES;
}
static RunItem **timerSlotLocked(NSRunLoop *loop, NSTimer *timer) {
    RunItem **slot = &loop->_items;
    while (*slot && (*slot)->timer != timer)
        slot = &(*slot)->next;
    return slot;
}
static RunItem *detachItem(RunItem **slot) {
    RunItem *item = *slot;
    if (item) {
        *slot = item->next;
        item->next = NULL;
    }
    return item;
}
static BOOL addTimerMode(RunItem *item, NSString *mode) {
    if ([item->modes containsObject:mode])
        return NO;
    [item->modes addObject:mode];
    return YES;
}
static double intervalFromNow(NSDate *date) {
    return date ? date.timeIntervalSinceNow : 0;
}

@implementation NSTimer
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)interval
                          target:(id)target
                        selector:(SEL)selector
                        userInfo:(id)info
                         repeats:(BOOL)repeats {
    if (!date || !target || !selector) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Timer needs a date, target and selector");
    }
    if ((self = [super init])) {
        _due = monotonicNow() + intervalFromNow(date);
        _interval = interval > 0 ? interval : .0001;
        _target = [target retain];
        _info = [info retain];
        _selector = selector;
        _valid = YES;
        _repeats = repeats;
    }
    return self;
}
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)interval
                         repeats:(BOOL)repeats
                           block:(void (^)(NSTimer *))block {
    if (!date || !block) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Timer needs a date and block");
    }
    if ((self = [super init])) {
        _due = monotonicNow() + intervalFromNow(date);
        _interval = interval > 0 ? interval : .0001;
        _action = Block_copy(block);
        _valid = YES;
        _repeats = repeats;
    }
    return self;
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)i
                            target:(id)t
                          selector:(SEL)s
                          userInfo:(id)o
                           repeats:(BOOL)r {
    return [[[self alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:i]
                                  interval:i
                                    target:t
                                  selector:s
                                  userInfo:o
                                   repeats:r] autorelease];
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)i
                                     target:(id)t
                                   selector:(SEL)s
                                   userInfo:(id)o
                                    repeats:(BOOL)r {
    NSTimer *timer = [self timerWithTimeInterval:i target:t selector:s userInfo:o repeats:r];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    return timer;
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)i
                           repeats:(BOOL)r
                             block:(void (^)(NSTimer *))block {
    return [[[self alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:i]
                                  interval:i
                                   repeats:r
                                     block:block] autorelease];
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)i
                                    repeats:(BOOL)r
                                      block:(void (^)(NSTimer *))block {
    NSTimer *timer = [self timerWithTimeInterval:i repeats:r block:block];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSDefaultRunLoopMode];
    return timer;
}
- (NSTimeInterval)timeInterval {
    return _repeats ? _interval : 0;
}
- (BOOL)isValid {
    pthread_mutex_lock(&scheduleLock);
    BOOL valid = _valid;
    pthread_mutex_unlock(&scheduleLock);
    return valid;
}
- (id)userInfo {
    pthread_mutex_lock(&scheduleLock);
    id info = [_info retain];
    pthread_mutex_unlock(&scheduleLock);
    return [info autorelease];
}
- (NSDate *)fireDate {
    pthread_mutex_lock(&scheduleLock);
    double due = _due;
    pthread_mutex_unlock(&scheduleLock);
    return [NSDate dateWithTimeIntervalSinceNow:due - monotonicNow()];
}
- (void)setFireDate:(NSDate *)date {
    if (!date)
        mineRaise(NSInvalidArgumentException, @"Missing timer date");
    double due = monotonicNow() + intervalFromNow(date);
    pthread_mutex_lock(&scheduleLock);
    _due = due;
    wakeLoop(_loop);
    pthread_mutex_unlock(&scheduleLock);
}
- (NSTimeInterval)tolerance {
    pthread_mutex_lock(&scheduleLock);
    NSTimeInterval tolerance = _tolerance;
    pthread_mutex_unlock(&scheduleLock);
    return tolerance;
}
- (void)setTolerance:(NSTimeInterval)tolerance {
    if (!isfinite(tolerance) || tolerance < 0)
        tolerance = 0;
    pthread_mutex_lock(&scheduleLock);
    if (_repeats && tolerance > _interval / 2)
        tolerance = _interval / 2;
    if (_tolerance != tolerance) {
        _tolerance = tolerance;
        wakeLoop(_loop);
    }
    pthread_mutex_unlock(&scheduleLock);
}
- (void)invalidate {
    pthread_mutex_lock(&scheduleLock);
    RunItem *removed = NULL;
    if (_loop) {
        removed = detachItem(timerSlotLocked(_loop, self));
        wakeLoop(_loop);
        _loop = nil;
    }
    _valid = NO;
    id target = _target, info = _info;
    void (^action)(NSTimer *) = _action;
    _target = nil;
    _info = nil;
    _action = NULL;
    pthread_mutex_unlock(&scheduleLock);
    [target release];
    [info release];
    if (action)
        Block_release(action);
    disposeItems(removed);
}
- (void)fire {
    pthread_mutex_lock(&scheduleLock);
    if (!_valid || _firing) {
        pthread_mutex_unlock(&scheduleLock);
        return;
    }
    _firing = YES;
    [self retain];
    id target = [_target retain];
    SEL selector = _selector;
    void (^action)(NSTimer *) = _action ? Block_copy(_action) : NULL;
    BOOL once = !_repeats;
    pthread_mutex_unlock(&scheduleLock);
    @try {
        if (action)
            action(self);
        else
            ((void (*)(id, SEL, id))objc_msgSend)(target, selector, self);
    } @finally {
        if (once)
            [self invalidate];
        pthread_mutex_lock(&scheduleLock);
        _firing = NO;
        wakeLoop(_loop);
        pthread_mutex_unlock(&scheduleLock);
        if (action)
            Block_release(action);
        [target release];
        [self release];
    }
}
- (void)dealloc {
    [_target release];
    [_info release];
    if (_action)
        Block_release(_action);
    [super dealloc];
}
@end

static NSRunLoop *loopForThread(NSThread *thread) {
    if (!thread)
        mineRaise(NSInvalidArgumentException, @"Missing run loop thread");
    static char key;
    @synchronized(thread) {
        NSRunLoop *loop = objc_getAssociatedObject(thread, &key);
        if (!loop) {
            loop = [NSRunLoop new];
            if (thread == [NSThread mainThread]) {
                loop->_dispatchFD = _dispatch_get_main_queue_handle_4CF();
                if (watchFD(loop->_commonWait, loop->_dispatchFD, EPOLLIN | EPOLLONESHOT,
                            EPOLL_CTL_ADD)) {
                    [loop release];
                    mineRaise(NSInternalInconsistencyException,
                              @"Cannot attach the dispatch main queue");
                }
            }
            objc_setAssociatedObject(thread, &key, loop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [loop release];
        }
        return loop;
    }
}
static int timeoutMilliseconds(double seconds) {
    if (!(seconds > 0))
        return 0;
    if (seconds >= INT_MAX / 1000.0)
        return INT_MAX;
    double ms = seconds * 1000;
    return (int)ms + (ms > (int)ms);
}
@implementation NSRunLoop
+ (NSRunLoop *)currentRunLoop {
    return loopForThread([NSThread currentThread]);
}
+ (NSRunLoop *)mainRunLoop {
    return loopForThread([NSThread mainThread]);
}
- (instancetype)init {
    if ((self = [super init])) {
        _dispatchFD = _displayFD = -1;
        _wakeFD = mine_dispatch_eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
        _basicWait = mine_dispatch_epoll_create1(EPOLL_CLOEXEC);
        _commonWait = mine_dispatch_epoll_create1(EPOLL_CLOEXEC);
        if (_wakeFD < 0 || _basicWait < 0 || _commonWait < 0 ||
            watchFD(_basicWait, _wakeFD, EPOLLIN, EPOLL_CTL_ADD) ||
            watchFD(_commonWait, _wakeFD, EPOLLIN, EPOLL_CTL_ADD)) {
            [self release];
            mineRaise(NSInternalInconsistencyException, @"Cannot create run loop wait handles");
        }
        _commonModes = [@[ NSDefaultRunLoopMode ] mutableCopy];
    }
    return self;
}
- (void)mineAddCommonMode:(NSString *)mode {
    NSString *name = [NSString stringWithString:mode];
    pthread_mutex_lock(&scheduleLock);
    @try {
        if (![_commonModes containsObject:name]) {
            [_commonModes addObject:name];
            for (RunItem *item = _items; item; item = item->next)
                if (item->timerCommon)
                    addTimerMode(item, name);
        }
        wakeLoop(self);
    } @finally {
        pthread_mutex_unlock(&scheduleLock);
    }
}
- (NSString *)currentMode {
    pthread_mutex_lock(&scheduleLock);
    NSString *result = [_mode retain];
    pthread_mutex_unlock(&scheduleLock);
    return [result autorelease];
}
- (void)addPort:(NSPort *)port forMode:(NSRunLoopMode)mode {
    [port scheduleInRunLoop:self forMode:mode];
}
- (void)removePort:(NSPort *)port forMode:(NSRunLoopMode)mode {
    [port removeFromRunLoop:self forMode:mode];
}
- (void)addTimer:(NSTimer *)timer forMode:(NSString *)mode {
    if (!timer || !mode)
        mineRaise(NSInvalidArgumentException, @"Missing timer or run loop mode");
    RunItem *candidate = newItem(@[ mode ]);
    NSString *name = [candidate->modes objectAtIndex:0];
    BOOL common = [name isEqual:NSRunLoopCommonModes];
    if (common)
        [candidate->modes removeAllObjects];
    candidate->timer = [timer retain];
    pthread_mutex_lock(&scheduleLock);
    if (timer->_valid && (!timer->_loop || timer->_loop == self)) {
        RunItem *item = *timerSlotLocked(self, timer);
        BOOL inserted = !item, changed = NO;
        if (inserted) {
            timer->_loop = self;
            item = candidate;
            candidate = NULL;
        }
        if (common) {
            item->timerCommon = YES;
            for (NSString *member in _commonModes)
                changed |= addTimerMode(item, member);
        } else if (!inserted)
            changed = addTimerMode(item, name);
        if (inserted)
            enqueueLocked(self, item);
        else if (changed)
            wakeLoop(self);
    }
    pthread_mutex_unlock(&scheduleLock);
    disposeItems(candidate);
}
- (void)mineRemoveTimer:(NSTimer *)timer mode:(NSString *)mode {
    if (!timer || !mode)
        return;
    BOOL common = [mode isEqual:NSRunLoopCommonModes];
    RunItem *removed = NULL;
    pthread_mutex_lock(&scheduleLock);
    RunItem **slot = timerSlotLocked(self, timer);
    RunItem *item = *slot;
    if (item && (common ? item->timerCommon : [item->modes containsObject:mode])) {
        if (common) {
            item->timerCommon = NO;
            for (NSString *member in _commonModes)
                [item->modes removeObject:member];
        } else
            [item->modes removeObject:mode];
        if (!item->timerCommon && !item->modes.count) {
            removed = detachItem(slot);
            timer->_loop = nil;
        }
        wakeLoop(self);
    }
    pthread_mutex_unlock(&scheduleLock);
    disposeItems(removed);
}
- (BOOL)mineContainsTimer:(NSTimer *)timer mode:(NSString *)mode {
    if (!timer || !mode)
        return NO;
    BOOL common = [mode isEqual:NSRunLoopCommonModes];
    pthread_mutex_lock(&scheduleLock);
    RunItem *item = *timerSlotLocked(self, timer);
    BOOL contains = item && (common ? item->timerCommon : [item->modes containsObject:mode]);
    pthread_mutex_unlock(&scheduleLock);
    return contains;
}
- (void)performInModes:(NSArray *)modes block:(void (^)(void))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing run loop callback");
    RunItem *item = newItem(modes);
    item->block = Block_copy(block);
    pthread_mutex_lock(&scheduleLock);
    enqueueLocked(self, item);
    pthread_mutex_unlock(&scheduleLock);
}
- (void)performBlock:(void (^)(void))block {
    [self performInModes:@[ NSDefaultRunLoopMode ] block:block];
}
- (void)minePerform:(SEL)selector
             target:(id)target
           argument:(id)argument
              order:(NSUInteger)order
              modes:(NSArray *)modes
              delay:(NSTimeInterval)delay
            delayed:(BOOL)delayed {
    if (!selector || !target)
        mineRaise(NSInvalidArgumentException, @"Missing run loop target or selector");
    RunItem *item = newItem(modes);
    item->target = [target retain];
    item->argument = [argument retain];
    item->selector = selector;
    item->order = order;
    item->due = monotonicNow() + delay;
    item->delayed = delayed;
    pthread_mutex_lock(&scheduleLock);
    enqueueLocked(self, item);
    pthread_mutex_unlock(&scheduleLock);
}
- (void)performSelector:(SEL)s
                 target:(id)t
               argument:(id)arg
                  order:(NSUInteger)o
                  modes:(NSArray *)modes {
    [self minePerform:s target:t argument:arg order:o modes:modes delay:0 delayed:NO];
}
- (void)mineCancel:(SEL)selector target:(id)target argument:(id)argument delayed:(BOOL)delayed {
    RunItem *removed = NULL;
    pthread_mutex_lock(&scheduleLock);
    for (RunItem **slot = &_items; *slot;) {
        RunItem *p = *slot;
        if (p->selector && p->target == target && p->delayed == delayed &&
            (!selector || (p->selector == selector && p->argument == argument))) {
            *slot = p->next;
            p->next = removed;
            removed = p;
        } else
            slot = &p->next;
    }
    wakeLoop(self);
    pthread_mutex_unlock(&scheduleLock);
    disposeItems(removed);
}
- (void)cancelPerformSelector:(SEL)s target:(id)t argument:(id)arg {
    [self mineCancel:s target:t argument:arg delayed:NO];
}
- (void)cancelPerformSelectorsWithTarget:(id)t {
    [self mineCancel:NULL target:t argument:nil delayed:NO];
}
- (NSUInteger)mineWakeGeneration {
    pthread_mutex_lock(&scheduleLock);
    NSUInteger value = _generation;
    pthread_mutex_unlock(&scheduleLock);
    return value;
}
- (void)mineWake {
    pthread_mutex_lock(&scheduleLock);
    ++_generation;
    wakeLoop(self);
    pthread_mutex_unlock(&scheduleLock);
}
- (void)mineRegister:(MineRunLoopParticipant *)item mode:(NSString *)mode {
    if (!item || !mode)
        return;
    MineLoopRegistration *r = [MineLoopRegistration new];
    r->loop = self;
    r->mode = [mode copy];
    r->item = [item retain];
    pthread_mutex_lock(&scheduleLock);
    BOOL add = item->valid && !registration(self, item, mode);
    if (add && item->observer && item->registrations.count) {
        MineLoopRegistration *first = [item->registrations objectAtIndex:0];
        add = first->loop == self;
    }
    if (add) {
        if (!_participants)
            _participants = [NSMutableArray new];
        NSUInteger i = 0;
        for (MineLoopRegistration *other in _participants) {
            if (other->item->order > item->order)
                break;
            ++i;
        }
        [_participants insertObject:r atIndex:i];
        [item->registrations addObject:r];
        wakeLoop(self);
    }
    pthread_mutex_unlock(&scheduleLock);
    if (add)
        [item scheduled:YES onLoop:self mode:mode];
    [r release];
}
- (void)mineRemove:(MineRunLoopParticipant *)item mode:(NSString *)mode {
    pthread_mutex_lock(&scheduleLock);
    MineLoopRegistration *r = [registration(self, item, mode) retain];
    if (r)
        unlinkRegistration(self, r);
    pthread_mutex_unlock(&scheduleLock);
    if (r)
        [item scheduled:NO onLoop:self mode:mode];
    [r release];
}
- (BOOL)mineContains:(MineRunLoopParticipant *)item mode:(NSString *)mode {
    pthread_mutex_lock(&scheduleLock);
    BOOL result = registration(self, item, mode) != nil;
    pthread_mutex_unlock(&scheduleLock);
    return result;
}
- (BOOL)mineIsWaiting {
    pthread_mutex_lock(&scheduleLock);
    BOOL result = _waiting;
    pthread_mutex_unlock(&scheduleLock);
    return result;
}
- (void)mineStop {
    pthread_mutex_lock(&scheduleLock);
    if (_frame) {
        _frame->stopped = YES;
        wakeLoop(self);
    }
    pthread_mutex_unlock(&scheduleLock);
}
- (void)mineWatchDisplayFD:(int)fd perform:(void (^)(void))handler {
    void (^copy)(void) = handler ? Block_copy(handler) : NULL;
    pthread_mutex_lock(&scheduleLock);
    int rc = 0;
    if (fd >= 0 && fd != _displayFD)
        rc = watchFD(_commonWait, fd, EPOLLIN, EPOLL_CTL_ADD);
    if (rc) {
        pthread_mutex_unlock(&scheduleLock);
        if (copy)
            Block_release(copy);
        mineRaise(NSInternalInconsistencyException, @"Cannot watch display input");
    }
    if (_displayFD >= 0 && _displayFD != fd)
        watchFD(_commonWait, _displayFD, 0, EPOLL_CTL_DEL);
    void (^old)(void) = _readDisplay;
    _displayFD = fd;
    _readDisplay = copy;
    wakeLoop(self);
    pthread_mutex_unlock(&scheduleLock);
    if (old)
        Block_release(old);
}
- (NSDate *)limitDateForMode:(NSString *)mode {
    double first = INFINITY;
    NSString *name = [NSString stringWithString:mode];
    pthread_mutex_lock(&scheduleLock);
    for (RunItem *item = _items; item; item = item->next)
        if (activeInMode(self, item, name)) {
            double due = item->timer ? item->timer->_due : item->due;
            if (due < first)
                first = due;
        }
    pthread_mutex_unlock(&scheduleLock);
    return isfinite(first) ? [NSDate dateWithTimeIntervalSinceNow:first - monotonicNow()] : nil;
}
- (int)driveMode:(NSString *)mode
              limit:(double)limit
         singleStep:(BOOL)single
    stopAfterSource:(BOOL)one
           external:(BOOL)external
         generation:(NSUInteger)generation {
    if (self != [NSRunLoop currentRunLoop])
        mineRaise(NSInvalidArgumentException, @"Run loops execute on their owning thread");
    NSString *active = [mode copy];
    pthread_mutex_lock(&scheduleLock);
    NSString *saved = _mode;
    RunFrame frame = {.parent = _frame};
    _frame = &frame;
    _mode = active;
    int result = kCFRunLoopRunFinished;
    @try {
        BOOL entering = YES;
        for (;;) {
            RunItem *ready = NULL;
            NSTimer *timer = nil;
            BOOL dispatchReady = NO;
            void (^display)(void) = NULL;
            MineRunLoopParticipant *source = nil;
            BOOL common = [_commonModes containsObject:active];
            /* A queued performBlock is run-loop input: without this a
             * blocks-only turn returned kCFRunLoopRunFinished before the
             * blocks phase ever ran. */
            BOOL hasInput = external || _pendingBlockCount > 0 ||
                            (common && (_dispatchFD >= 0 || _displayFD >= 0));
            for (MineLoopRegistration *r in _participants)
                if (!r->item->observer && matchesMode(r, active, common)) {
                    hasInput = YES;
                    break;
                }
            if (!hasInput) {
                for (RunItem *p = _items; p; p = p->next)
                    if (activeInMode(self, p, active) && !(p->timer && p->timer->_firing)) {
                        hasInput = YES;
                        break;
                    }
            }
            if (frame.stopped) {
                result = kCFRunLoopRunStopped;
                break;
            }
            if (!hasInput) {
                result = kCFRunLoopRunFinished;
                break;
            }
            if (entering) {
                entering = NO;
                notifyObservers(self, active, kCFRunLoopEntry);
            }
            notifyObservers(self, active, kCFRunLoopBeforeTimers);
            notifyObservers(self, active, kCFRunLoopBeforeSources);
            if (frame.stopped) {
                result = kCFRunLoopRunStopped;
                break;
            }
            if (external && generation != _generation)
                break;
            // nextEventMatchingMask owns its own queue. Once the application
            // wakes that caller, let it dequeue before starting unrelated work.
            const NSUInteger *eventGeneration = external ? &generation : NULL;
            BOOL blocksPerformed = performBlockBatchLocked(self, active, eventGeneration);
            if (frame.stopped) {
                result = kCFRunLoopRunStopped;
                break;
            }
            if (external && generation != _generation)
                break;
            double now = monotonicNow(), next = limit;
            // A ready callback must not indefinitely hide the dispatch/display
            // descriptors. Keep this priority across single-step invocations;
            // after an external callback local work gets the next turn.
            if (common && _preferExternal && (_dispatchFD >= 0 || _displayFD >= 0)) {
                struct epoll_event event;
                pthread_mutex_unlock(&scheduleLock);
                int n = mine_dispatch_epoll_wait(_commonWait, &event, 1, 0);
                int savedError = errno;
                if (n > 0 && event.data.fd == _wakeFD) {
                    eventfd_t signals;
                    mine_dispatch_eventfd_read(_wakeFD, &signals);
                }
                pthread_mutex_lock(&scheduleLock);
                if (n < 0 && savedError != EINTR)
                    mineRaise(NSInternalInconsistencyException, @"Run loop poll failed");
                if (frame.stopped) {
                    if (n > 0 && event.data.fd == _dispatchFD)
                        watchFD(_commonWait, _dispatchFD, EPOLLIN | EPOLLONESHOT, EPOLL_CTL_MOD);
                    result = kCFRunLoopRunStopped;
                    break;
                }
                if (n > 0 && event.data.fd == _dispatchFD)
                    dispatchReady = YES;
                else if (n > 0 && event.data.fd == _displayFD && _readDisplay)
                    display = Block_copy(_readDisplay);
            }
            if (!dispatchReady && !display) {
                for (MineLoopRegistration *r in _participants) {
                    if (!r->item->observer && r->item->pending && matchesMode(r, active, common)) {
                        source = [r->item retain];
                        source->pending = NO;
                        break;
                    }
                }
                if (!source)
                    for (RunItem **slot = &_items; *slot; slot = &(*slot)->next) {
                        RunItem *item = *slot;
                        if (!activeInMode(self, item, active) || item->block)
                            continue;
                        NSTimer *candidate = item->timer;
                        if (candidate && candidate->_firing)
                            continue;
                        double due = candidate ? candidate->_due : item->due;
                        if (due > now) {
                            double latest = due + (candidate ? candidate->_tolerance : 0);
                            if (latest < next)
                                next = latest;
                            continue;
                        }
                        if (candidate) {
                            timer = [candidate retain];
                            if (candidate->_repeats)
                                candidate->_due += (floor((now - due) / candidate->_interval) + 1) *
                                                   candidate->_interval;
                        } else {
                            *slot = item->next;
                            item->next = NULL;
                            ready = item;
                        }
                        break;
                    }
            }
            if (!source && !ready && !timer && !dispatchReady && !display) {
                if (blocksPerformed) {
                    /* Recheck mode liveness before waiting. A blocks-only
                     * mode may now be empty, or a block may have queued the
                     * next batch; neither needs an extra wait to the limit. */
                    if (single) {
                        /* Give a ready dispatch/display descriptor the next
                         * single-step turn: a self-requeueing block chain
                         * would otherwise own every invocation. */
                        _preferExternal = YES;
                        result = kCFRunLoopRunHandledSource;
                        break;
                    }
                    if (monotonicNow() >= limit) {
                        /* A ready block chain must not hide a dispatch or
                         * display descriptor whose deadline already passed:
                         * fall through to the zero-timeout poll below, which
                         * returns immediately when nothing is registered. */
                    } else {
                        continue;
                    }
                }
                int wait = common ? _commonWait : _basicWait;
                struct epoll_event events[4];
                BOOL sleeping = next > now;
                if (sleeping)
                    notifyObservers(self, active, kCFRunLoopBeforeWaiting);
                if (frame.stopped) {
                    result = kCFRunLoopRunStopped;
                    break;
                }
                _waiting = sleeping;
                pthread_mutex_unlock(&scheduleLock);
                int n = mine_dispatch_epoll_wait(wait, events, 4,
                                                 timeoutMilliseconds(next - monotonicNow()));
                int savedError = errno;
                BOOL sawDispatch = NO, sawDisplay = NO;
                for (int i = 0; i < n; ++i) {
                    if (events[i].data.fd == _wakeFD) {
                        eventfd_t signals;
                        mine_dispatch_eventfd_read(_wakeFD, &signals);
                    } else if (events[i].data.fd == _dispatchFD) {
                        sawDispatch = YES;
                    } else if (events[i].data.fd == _displayFD) {
                        sawDisplay = YES;
                    }
                }
                pthread_mutex_lock(&scheduleLock);
                _waiting = NO;
                if (sleeping)
                    notifyObservers(self, active, kCFRunLoopAfterWaiting);
                if (frame.stopped) {
                    if (sawDispatch)
                        watchFD(_commonWait, _dispatchFD, EPOLLIN | EPOLLONESHOT, EPOLL_CTL_MOD);
                    result = kCFRunLoopRunStopped;
                    break;
                }
                if (n < 0 && savedError != EINTR)
                    mineRaise(NSInternalInconsistencyException, @"Run loop wait failed");
                if (n == 0 && next == limit && monotonicNow() >= limit) {
                    result = kCFRunLoopRunTimedOut;
                    break;
                }
                if (sawDisplay && _readDisplay) {
                    // Prioritize interactive display/input events when both fire together;
                    // re-arm dispatch oneshot so main queue work runs right after.
                    display = Block_copy(_readDisplay);
                    if (sawDispatch)
                        watchFD(_commonWait, _dispatchFD, EPOLLIN | EPOLLONESHOT, EPOLL_CTL_MOD);
                } else if (sawDispatch) {
                    dispatchReady = YES;
                } else {
                    continue;
                }
            }
            pthread_mutex_unlock(&scheduleLock);
            @try {
                if (source)
                    [source performActivity:0];
                else if (dispatchReady) {
                    // Consume the observed token before executing client code.
                    // A callback may enqueue another snapshot and create a new
                    // wakeup; reading afterward would steal that wakeup.
                    consumeMainQueueWake(self);
                    _dispatch_main_queue_callback_4CF(NULL);
                }
                else if (display)
                    display();
                else if (timer)
                    [timer fire];
                else if (ready->block)
                    ready->block();
                else
                    ((void (*)(id, SEL, id))objc_msgSend)(ready->target, ready->selector,
                                                          ready->argument);
            } @finally {
                if (display)
                    Block_release(display);
                [source release];
                disposeItems(ready);
                [timer release];
                pthread_mutex_lock(&scheduleLock);
                _preferExternal = !(dispatchReady || display);
                if (dispatchReady)
                    watchFD(_commonWait, _dispatchFD, EPOLLIN | EPOLLONESHOT, EPOLL_CTL_MOD);
            }
            if (!external || generation == _generation)
                performBlockBatchLocked(self, active, eventGeneration);
            if (single || (one && (source || dispatchReady || display))) {
                result = kCFRunLoopRunHandledSource;
                break;
            }
            if (frame.stopped) {
                result = kCFRunLoopRunStopped;
                break;
            }
            if (monotonicNow() >= limit) {
                result = kCFRunLoopRunTimedOut;
                break;
            }
        }
        if (!entering)
            notifyObservers(self, active, kCFRunLoopExit);
    } @finally {
        _frame = frame.parent;
        _mode = saved;
        pthread_mutex_unlock(&scheduleLock);
        [active release];
    }
    return result;
}
- (CFRunLoopRef)getCFRunLoop {
    return (CFRunLoopRef)self;
}
- (int)mineRunMode:(NSString *)mode seconds:(double)seconds returnAfterSource:(BOOL)one {
    return [self driveMode:mode
                     limit:monotonicNow() + seconds
                singleStep:NO
           stopAfterSource:one
                  external:NO
                generation:0];
}
- (void)mineWaitInMode:(NSString *)mode
            beforeDate:(NSDate *)date
       afterGeneration:(NSUInteger)generation {
    [self driveMode:mode
                  limit:monotonicNow() + intervalFromNow(date)
             singleStep:YES
        stopAfterSource:NO
               external:YES
             generation:generation];
}
- (BOOL)runMode:(NSString *)mode beforeDate:(NSDate *)date {
    return [self driveMode:mode
                         limit:monotonicNow() + intervalFromNow(date)
                    singleStep:YES
               stopAfterSource:NO
                      external:NO
                    generation:0] != kCFRunLoopRunFinished;
}
- (void)acceptInputForMode:(NSString *)mode beforeDate:(NSDate *)date {
    [self runMode:mode beforeDate:date];
}
- (void)runUntilDate:(NSDate *)date {
    do {
        if (![self runMode:NSDefaultRunLoopMode beforeDate:date])
            break;
    } while (date.timeIntervalSinceNow > 0);
}
- (void)run {
    [self runUntilDate:[NSDate distantFuture]];
}
- (void)dealloc {
    pthread_mutex_lock(&scheduleLock);
    NSArray *records = [_participants copy];
    for (MineLoopRegistration *r in records)
        unlinkRegistration(self, r);
    RunItem *items = _items;
    _items = NULL;
    _pendingBlockCount = 0;
    for (RunItem *p = items; p; p = p->next)
        if (p->timer)
            p->timer->_loop = nil;
    pthread_mutex_unlock(&scheduleLock);
    for (MineLoopRegistration *r in records)
        [r->item scheduled:NO onLoop:self mode:r->mode];
    [records release];
    [_participants release];
    disposeItems(items);
    [_mode release];
    [_commonModes release];
    if (_wakeFD >= 0)
        close(_wakeFD);
    if (_basicWait >= 0)
        close(_basicWait);
    if (_commonWait >= 0)
        close(_commonWait);
    if (_readDisplay)
        Block_release(_readDisplay);
    [super dealloc];
}
@end

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t cond;
    BOOL done;
    id error;
} WaitForPerform;
@implementation NSObject (NSDelayedPerforming)
- (void)performSelector:(SEL)s withObject:(id)arg afterDelay:(NSTimeInterval)delay {
    [self performSelector:s withObject:arg afterDelay:delay inModes:@[ NSDefaultRunLoopMode ]];
}
- (void)performSelector:(SEL)s
             withObject:(id)arg
             afterDelay:(NSTimeInterval)delay
                inModes:(NSArray *)modes {
    [[NSRunLoop currentRunLoop] minePerform:s
                                     target:self
                                   argument:arg
                                      order:0
                                      modes:modes
                                      delay:delay
                                    delayed:YES];
}
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target {
    [[NSRunLoop currentRunLoop] mineCancel:NULL target:target argument:nil delayed:YES];
}
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target selector:(SEL)s object:(id)arg {
    [[NSRunLoop currentRunLoop] mineCancel:s target:target argument:arg delayed:YES];
}
- (void)performSelector:(SEL)s
               onThread:(NSThread *)thread
             withObject:(id)arg
          waitUntilDone:(BOOL)wait
                  modes:(NSArray *)modes {
    if (!s || !thread)
        mineRaise(NSInvalidArgumentException, @"Missing destination thread or selector");
    if (wait && thread == [NSThread currentThread]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, s, arg);
        return;
    }
    NSRunLoop *loop = loopForThread(thread);
    if (!wait) {
        [loop performSelector:s target:self argument:arg order:0 modes:modes];
        return;
    }
    WaitForPerform state = {PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, NO, nil};
    WaitForPerform *handoff = &state;
    [loop performInModes:modes
                   block:^{
                     @try {
                         ((void (*)(id, SEL, id))objc_msgSend)(self, s, arg);
                     } @catch (id error) {
                         handoff->error = [error retain];
                     } @finally {
                         pthread_mutex_lock(&handoff->mutex);
                         handoff->done = YES;
                         pthread_cond_signal(&handoff->cond);
                         pthread_mutex_unlock(&handoff->mutex);
                     }
                   }];
    pthread_mutex_lock(&state.mutex);
    while (!state.done)
        pthread_cond_wait(&state.cond, &state.mutex);
    pthread_mutex_unlock(&state.mutex);
    pthread_cond_destroy(&state.cond);
    pthread_mutex_destroy(&state.mutex);
    if (state.error)
        @throw [state.error autorelease];
}
- (void)performSelector:(SEL)s onThread:(NSThread *)t withObject:(id)arg waitUntilDone:(BOOL)wait {
    [self performSelector:s
                 onThread:t
               withObject:arg
            waitUntilDone:wait
                    modes:@[ NSRunLoopCommonModes ]];
}
- (void)performSelectorOnMainThread:(SEL)s
                         withObject:(id)arg
                      waitUntilDone:(BOOL)wait
                              modes:(NSArray *)modes {
    [self performSelector:s
                 onThread:[NSThread mainThread]
               withObject:arg
            waitUntilDone:wait
                    modes:modes];
}
- (void)performSelectorOnMainThread:(SEL)s withObject:(id)arg waitUntilDone:(BOOL)wait {
    [self performSelector:s onThread:[NSThread mainThread] withObject:arg waitUntilDone:wait];
}
- (void)performSelectorInBackground:(SEL)s withObject:(id)arg {
    [NSThread detachNewThreadSelector:s toTarget:self withObject:arg];
}
@end
