/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <Carbon/Carbon.h>
#include <dlfcn.h>
#import <Block.h>

// Carbon already uses AppKit for legacy resources. Resolve the event bridge
// on demand so an ordinary AppKit input event does not load HIToolbox.
static struct {
    __typeof__(CreateEvent) *create;
    __typeof__(RetainEvent) *retain;
    __typeof__(ReleaseEvent) *release;
    __typeof__(GetEventClass) *eventClass;
    __typeof__(GetEventKind) *kind;
    __typeof__(GetEventTime) *time;
    __typeof__(GetEventParameter) *get;
    __typeof__(SetEventParameter) *set;
    __typeof__(LMGetKbdType) *keyboardType;
    __typeof__(TSMKeyTranslateWithInputSource) *translateKey;
} carbon;

static BOOL carbonEventsAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *image = dlopen("/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
                             RTLD_LAZY | RTLD_LOCAL);
        if (!image) return;
        carbon.create = dlsym(image,"CreateEvent");
        carbon.retain = dlsym(image,"RetainEvent");
        carbon.release = dlsym(image,"ReleaseEvent");
        carbon.eventClass = dlsym(image,"GetEventClass");
        carbon.kind = dlsym(image,"GetEventKind");
        carbon.time = dlsym(image,"GetEventTime");
        carbon.get = dlsym(image,"GetEventParameter");
        carbon.set = dlsym(image,"SetEventParameter");
        carbon.keyboardType = dlsym(image,"LMGetKbdType");
        carbon.translateKey = dlsym(image,"TSMKeyTranslateWithInputSource");
        available = carbon.create && carbon.retain && carbon.release && carbon.eventClass &&
                    carbon.kind && carbon.time && carbon.get && carbon.set && carbon.keyboardType;
    });
    return available;
}

static const struct {
    NSEventModifierFlags cocoa;
    uint32_t carbon;
} keyboardModifiers[] = {
    {NSEventModifierFlagCapsLock, 1U << 10}, {NSEventModifierFlagShift, 1U << 9},
    {NSEventModifierFlagControl, 1U << 12}, {NSEventModifierFlagOption, 1U << 11},
    {NSEventModifierFlagCommand, 1U << 8}, {NSEventModifierFlagNumericPad, 1U << 16},
    {NSEventModifierFlagFunction, 1U << 17},
};
static uint32_t carbonKeyboardModifiers(NSEventModifierFlags flags) {
    uint32_t modifiers=0;
    for (size_t i=0; i<sizeof(keyboardModifiers)/sizeof(*keyboardModifiers); ++i)
        if (flags&keyboardModifiers[i].cocoa) modifiers|=keyboardModifiers[i].carbon;
    return modifiers;
}

static void requireEvent(BOOL condition) {
    if (!condition)
        @throw [NSException exceptionWithName:NSInternalInconsistencyException
                                       reason:@"Event type does not support this operation"
                                     userInfo:nil];
}
static BOOL mouse(NSEventType t) {
    return (t >= NSEventTypeLeftMouseDown && t <= NSEventTypeRightMouseDragged) ||
           (t >= NSEventTypeOtherMouseDown && t <= NSEventTypeOtherMouseDragged);
}
static BOOL tracking(NSEventType t) {
    return t == NSEventTypeMouseEntered || t == NSEventTypeMouseExited ||
           t == NSEventTypeCursorUpdate;
}
static BOOL key(NSEventType t) {
    return t == NSEventTypeKeyDown || t == NSEventTypeKeyUp;
}
static BOOL custom(NSEventType t) {
    return t >= NSEventTypeAppKitDefined && t <= NSEventTypePeriodic;
}
@interface MineLocalEventMonitor : NSObject {
@public
    NSEventMask mask;
    NSEvent *(^handler)(NSEvent *);
}
@end
@implementation MineLocalEventMonitor
- (void)dealloc { if (handler) Block_release(handler); [super dealloc]; }
@end
static NSMutableArray *localMonitors;
static NSEventMask localMonitorMask;
NSEvent *mineMonitorLocalEvent(NSEvent *event) {
    NSEventType type=event.type;
    if (!event || type>=64 || !(__atomic_load_n(&localMonitorMask,__ATOMIC_ACQUIRE) & NSEventMaskFromType(type))) return event;
    NSArray *snapshot;
    @synchronized(MineLocalEventMonitor.class) { snapshot=[localMonitors copy]; }
    @try {
        for (MineLocalEventMonitor *monitor in snapshot) {
            if (event.type<64 && (monitor->mask & NSEventMaskFromType(event.type))) event=monitor->handler(event);
            if (!event) break;
        }
        return event;
    } @finally { [snapshot release]; }
}
static BOOL mouseCoalescing = YES;
static NSUInteger pressedMouseButtons;
static NSEventModifierFlags currentModifiers;
void mineAppKitSetModifierFlags(NSEventModifierFlags flags) {
    __atomic_store_n(&currentModifiers,flags,__ATOMIC_RELAXED);
}
void mineAppKitSetPressedMouseButton(NSUInteger button,BOOL pressed) {
    if(button>=sizeof(pressedMouseButtons)*8)return;
    NSUInteger mask=1UL<<button;
    if(pressed)__atomic_fetch_or(&pressedMouseButtons,mask,__ATOMIC_RELAXED);
    else __atomic_fetch_and(&pressedMouseButtons,~mask,__ATOMIC_RELAXED);
}
@implementation NSEvent {
    uint32_t _mineWaylandSerial;
    BOOL _mineHostInput;
    uint32_t _scrollFlags;
    uint32_t _phase, _momentumPhase;
    uint32_t _stage, _stageTransition;
    NSInteger _number;
    NSInteger _physicalButton;
    BOOL _hasPhysicalButton;
    CGFloat _dx, _dy;
    union {
        struct {
            NSInteger count;
            float pressure;
        } button;
        struct {
            NSInteger number;
            void *data;
        } tracking;
        struct {
            NSInteger first, second;
            short subtype;
        } custom;
        struct {
            unsigned short code;
            BOOL repeat;
        } key;
    } _payload;
    NSString *_modified, *_unmodified;
    EventRef _carbonEvent;
}
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *))handler {
    if (!handler) return nil;
    MineLocalEventMonitor *monitor=[[[MineLocalEventMonitor alloc] init] autorelease];
    monitor->mask=mask;
    monitor->handler=Block_copy(handler);
    @synchronized(MineLocalEventMonitor.class) {
        if (!localMonitors) localMonitors=[NSMutableArray new];
        [localMonitors addObject:monitor];
        __atomic_fetch_or(&localMonitorMask,mask,__ATOMIC_RELEASE);
    }
    return monitor;
}
+ (void)removeMonitor:(id)monitor {
    @synchronized(MineLocalEventMonitor.class) {
        [localMonitors removeObjectIdenticalTo:monitor];
        NSEventMask mask=0;
        for (MineLocalEventMonitor *active in localMonitors) mask|=active->mask;
        __atomic_store_n(&localMonitorMask,mask,__ATOMIC_RELEASE);
    }
}
+ (BOOL)isMouseCoalescingEnabled {
    return __atomic_load_n(&mouseCoalescing, __ATOMIC_RELAXED);
}
+ (NSEventModifierFlags)modifierFlags { return __atomic_load_n(&currentModifiers,__ATOMIC_RELAXED); }
+ (uint32_t)mineCarbonKeyModifiers:(NSEventModifierFlags)flags { return carbonKeyboardModifiers(flags); }
+ (NSUInteger)pressedMouseButtons {return __atomic_load_n(&pressedMouseButtons,__ATOMIC_RELAXED);}
+ (void)setMouseCoalescingEnabled:(BOOL)enabled {
    __atomic_store_n(&mouseCoalescing, enabled, __ATOMIC_RELAXED);
}
+ (NSTimeInterval)doubleClickInterval { return 0.5; }
+ (NSTimeInterval)keyRepeatDelay { return 0.5; }
+ (NSTimeInterval)keyRepeatInterval { return 1.0 / 12.0; }
+ (BOOL)isSwipeTrackingFromScrollEventsEnabled { return NO; }
+ (id)addGlobalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(void (^)(NSEvent *))handler {
    (void)mask;
    if (!handler) return nil;
    return [[[NSObject alloc] init] autorelease];
}
+ (void)startPeriodicEventsAfterDelay:(NSTimeInterval)delay withPeriod:(NSTimeInterval)period {
    (void)delay;
    (void)period;
}
+ (void)stopPeriodicEvents {}
- (CGFloat)magnification { return 0; }
- (float)rotation { return 0; }
- (CGFloat)deltaZ { return 0; }
- (NSUInteger)associatedEventsMask { return 0; }
- (NSUInteger)pointingDeviceID { return 0; }
- (NSUInteger)pointingDeviceType { return 0; }
- (uint32_t)mineWaylandSerial { return _mineWaylandSerial; }
- (void)setMineWaylandSerial:(uint32_t)serial { _mineWaylandSerial=serial; }
- (BOOL)mineHostInput { return _mineHostInput; }
- (void)mineMarkHostInputWithSerial:(uint32_t)serial {
    _mineWaylandSerial = serial;
    _mineHostInput = YES;
}
@synthesize type = _type, locationInWindow = _location, modifierFlags = _flags, timestamp = _time,
            windowNumber = _window;
+ (NSEvent *)mineEvent:(NSEventType)t
                 point:(NSPoint)p
                 flags:(NSEventModifierFlags)flags
                  time:(NSTimeInterval)time
                window:(NSInteger)window {
    NSEvent *e = [[[self alloc] init] autorelease];
    e->_type = t;
    e->_location = p;
    e->_flags = flags;
    e->_time = time;
    e->_window = window;
    return e;
}
+ (NSEvent *)otherEventWithType:(NSEventType)t
                       location:(NSPoint)p
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                        subtype:(short)subtype
                          data1:(NSInteger)a
                          data2:(NSInteger)b {
    requireEvent(custom(t));
    NSEvent *e = [self mineEvent:t point:p flags:flags time:time window:window];
    e->_payload.custom.first = a;
    e->_payload.custom.second = b;
    e->_payload.custom.subtype = subtype;
    return e;
}
+ (NSEvent *)mouseEventWithType:(NSEventType)t
                       location:(NSPoint)p
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                    eventNumber:(NSInteger)number
                     clickCount:(NSInteger)count
                       pressure:(float)pressure {
    requireEvent(mouse(t));
    NSEvent *e = [self mineEvent:t point:p flags:flags time:time window:window];
    e->_number = number;
    e->_payload.button.count = count;
    e->_payload.button.pressure = pressure;
    return e;
}
+ (NSEvent *)enterExitEventWithType:(NSEventType)t
                           location:(NSPoint)p
                      modifierFlags:(NSEventModifierFlags)flags
                          timestamp:(NSTimeInterval)time
                       windowNumber:(NSInteger)window
                            context:(NSGraphicsContext *)unused
                        eventNumber:(NSInteger)number
                     trackingNumber:(NSInteger)track
                           userData:(void *)userData {
    requireEvent(tracking(t));
    NSEvent *e = [self mineEvent:t point:p flags:flags time:time window:window];
    e->_number = number;
    e->_payload.tracking.number = track;
    e->_payload.tracking.data = userData;
    return e;
}
+ (NSEvent *)keyEventWithType:(NSEventType)t
                       location:(NSPoint)p
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                     characters:(NSString *)chars
    charactersIgnoringModifiers:(NSString *)plain
                      isARepeat:(BOOL)repeat
                        keyCode:(unsigned short)code {
    requireEvent(key(t) || t == NSEventTypeFlagsChanged);
    NSEvent *e = [self mineEvent:t point:p flags:flags time:time window:window];
    e->_modified = [chars copy];
    e->_unmodified = [plain copy];
    e->_payload.key.code = code;
    e->_payload.key.repeat = repeat;
    return e;
}
- (const void *)eventRef {
    if (!key(_type) && _type != NSEventTypeFlagsChanged) return NULL;
    if (!carbonEventsAvailable()) return NULL;
    @synchronized (self) {
        if (_carbonEvent) return _carbonEvent;
        uint32_t kind = _type == NSEventTypeFlagsChanged ? kEventRawKeyModifiersChanged :
                        _type == NSEventTypeKeyUp ? kEventRawKeyUp :
                        _payload.key.repeat ? kEventRawKeyRepeat : kEventRawKeyDown;
        EventRef event;
        if (carbon.create(NULL,kEventClassKeyboard,kind,_time,kEventAttributeUserEvent,&event)) return NULL;
        uint32_t code = _payload.key.code, modifiers = carbonKeyboardModifiers(_flags),
            keyboardType = carbon.keyboardType();
        OSStatus result = carbon.set(event,kEventParamKeyCode,typeUInt32,sizeof(code),&code);
        if (!result) result = carbon.set(event,kEventParamKeyModifiers,typeUInt32,sizeof(modifiers),&modifiers);
        if (!result) result = carbon.set(event,kEventParamKeyboardType,typeUInt32,sizeof(keyboardType),&keyboardType);
        if (!result && key(_type)) {
            NSData *text = [_modified dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
            result = carbon.set(event,kEventParamKeyUnicodes,typeUnicodeText,text.length,text.bytes);
        }
        if (result) { carbon.release(event); return NULL; }
        return _carbonEvent = event;
    }
}
+ (NSEvent *)eventWithEventRef:(const void *)reference {
    if (!reference || !carbonEventsAvailable()) return nil;
    EventRef event = (EventRef)reference;
    if (carbon.eventClass(event) != kEventClassKeyboard) return nil;
    uint32_t kind = carbon.kind(event), code = 0, modifiers = 0;
    if (kind < kEventRawKeyDown || kind > kEventRawKeyModifiersChanged) return nil;
    OSStatus status = carbon.get(event,kEventParamKeyCode,typeUInt32,NULL,sizeof(code),NULL,&code);
    if (status && kind != kEventRawKeyModifiersChanged) return nil;
    status = carbon.get(event,kEventParamKeyModifiers,typeUInt32,NULL,sizeof(modifiers),NULL,&modifiers);
    if (status && status != eventParameterNotFoundErr) return nil;
    NSEventModifierFlags flags = 0;
    for (size_t i = 0; i < sizeof(keyboardModifiers)/sizeof(*keyboardModifiers); ++i)
        if (modifiers & keyboardModifiers[i].carbon) flags |= keyboardModifiers[i].cocoa;
    ByteCount bytes = 0;
    NSString *text = @"";
    if (!carbon.get(event,kEventParamKeyUnicodes,typeUnicodeText,NULL,0,&bytes,NULL) && bytes) {
        if (bytes % sizeof(unichar) || bytes > 65536) return nil;
        NSMutableData *data = [NSMutableData dataWithLength:bytes];
        if (!data || carbon.get(event,kEventParamKeyUnicodes,typeUnicodeText,NULL,bytes,NULL,data.mutableBytes))
            return nil;
        text = [[[NSString alloc] initWithBytes:data.bytes length:bytes encoding:NSUTF16LittleEndianStringEncoding] autorelease];
    }
    NSEventType type = kind == kEventRawKeyUp ? NSEventTypeKeyUp :
                       kind == kEventRawKeyModifiersChanged ? NSEventTypeFlagsChanged : NSEventTypeKeyDown;
    NSEvent *value = [self keyEventWithType:type location:NSZeroPoint modifierFlags:flags
        timestamp:carbon.time(event) windowNumber:0 context:nil characters:text charactersIgnoringModifiers:text
        isARepeat:kind == kEventRawKeyRepeat keyCode:(unsigned short)code];
    if (value) value->_carbonEvent = carbon.retain(event);
    return value;
}
- (short)subtype {
    // Scroll events use the ordinary mouse subtype. Their precision and
    // natural direction are independent of the legacy mouse subtype.
    requireEvent(custom(_type) || mouse(_type) || _type == NSEventTypeScrollWheel);
    return custom(_type) ? _payload.custom.subtype : 0;
}
- (NSInteger)deviceID {
    // wl_pointer aggregates the seat's pointing devices without hardware IDs.
    return 0;
}
- (NSInteger)data1 {
    requireEvent(custom(_type));
    return _payload.custom.first;
}
- (NSInteger)data2 {
    requireEvent(custom(_type));
    return _payload.custom.second;
}
- (NSInteger)eventNumber {
    requireEvent(mouse(_type) || tracking(_type));
    return _number;
}
- (NSInteger)clickCount {
    requireEvent(mouse(_type));
    return _payload.button.count;
}
- (float)pressure {
    requireEvent(mouse(_type) && _type != NSEventTypeMouseMoved);
    return _payload.button.pressure;
}
- (NSInteger)buttonNumber {
    requireEvent(mouse(_type));
    if (_hasPhysicalButton)
        return _physicalButton;
    if (_type >= NSEventTypeOtherMouseDown)
        return 2;
    return _type == NSEventTypeRightMouseDown || _type == NSEventTypeRightMouseUp ||
           _type == NSEventTypeRightMouseDragged;
}
- (NSInteger)trackingNumber {
    requireEvent(tracking(_type));
    return _payload.tracking.number;
}
- (NSWindow *)window {
    return [NSApp windowWithWindowNumber:self.windowNumber];
}
- (CGFloat)deltaX {
    return _dx;
}
- (CGFloat)deltaY {
    return _dy;
}
- (CGFloat)scrollingDeltaX {
    requireEvent(_type == NSEventTypeScrollWheel);
    return _dx;
}
- (CGFloat)scrollingDeltaY {
    requireEvent(_type == NSEventTypeScrollWheel);
    return _dy;
}
- (BOOL)isDirectionInvertedFromDevice { return (_scrollFlags & MINE_SCROLL_INVERTED) != 0; }
- (BOOL)hasPreciseScrollingDeltas { return (_scrollFlags & MINE_SCROLL_PRECISE) != 0; }
- (NSEventPhase)phase { return _phase; }
- (NSEventPhase)momentumPhase { return _momentumPhase; }
- (NSUInteger)stage { return _stage; }
- (NSUInteger)stageTransition { return _stageTransition; }
- (void)mineSetClickStage:(NSUInteger)stage transition:(NSUInteger)transition {
    _stage = stage;
    _stageTransition = transition;
}
- (void)mineSetButton:(NSInteger)b deltaX:(CGFloat)x deltaY:(CGFloat)y {
    _hasPhysicalButton = YES;
    _physicalButton = b;
    _dx = x;
    _dy = y;
}
+ (NSEvent *)mineScrollAt:(NSPoint)p
                    flags:(NSEventModifierFlags)flags
                     time:(NSTimeInterval)time
                   window:(NSInteger)w
                   deltaX:(CGFloat)x
                   deltaY:(CGFloat)y
              scrollFlags:(uint32_t)scrollFlags {
    NSEvent *e = [self mineEvent:NSEventTypeScrollWheel point:p flags:flags time:time window:w];
    e->_dx = x;
    e->_dy = y;
    e->_scrollFlags = scrollFlags;
    e->_phase = (scrollFlags & MINE_SCROLL_PHASE_MASK) >> MINE_SCROLL_PHASE_SHIFT;
    e->_momentumPhase = (scrollFlags & MINE_SCROLL_MOMENTUM_MASK) >> MINE_SCROLL_MOMENTUM_SHIFT;
    return e;
}
- (void *)userData {
    requireEvent(tracking(_type));
    return _payload.tracking.data;
}
- (unsigned short)keyCode {
    requireEvent(key(_type) || _type == NSEventTypeFlagsChanged);
    return _payload.key.code;
}
- (BOOL)isARepeat {
    requireEvent(key(_type));
    return _payload.key.repeat;
}
- (NSString *)characters {
    requireEvent(key(_type));
    return _modified;
}
- (NSString *)charactersIgnoringModifiers {
    requireEvent(key(_type));
    return _unmodified;
}
- (NSString *)charactersByApplyingModifiers:(NSEventModifierFlags)modifiers {
    if (!key(_type)) return nil;
    const NSEventModifierFlags layoutFlags=NSEventModifierFlagCapsLock|NSEventModifierFlagShift|
        NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand;
    const NSEventModifierFlags requested=modifiers&layoutFlags;
    const NSEventModifierFlags current=_flags&layoutFlags;
    if (requested==current && _modified) return _modified;
    if (!requested && !(current&NSEventModifierFlagShift) && _unmodified.length) return _unmodified;

    carbonEventsAvailable();
    if (!carbon.translateKey) return nil;
    CFStringRef characters=NULL;
    // Modifier queries must leave the active input method's dead-key state alone.
    const OSStatus status=carbon.translateKey(NULL,_payload.key.code,carbonKeyboardModifiers(requested),
        kUCKeyActionDisplay,kUCKeyTranslateNoDeadKeysMask,NULL,&characters);
    return status ? nil : [(NSString *)characters autorelease];
}
+ (NSPoint)mouseLocation {
    return mineAppKitMouseLocation();
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    if (_carbonEvent) carbon.release(_carbonEvent);
    [_modified release];
    [_unmodified release];
    [super dealloc];
}
@end
