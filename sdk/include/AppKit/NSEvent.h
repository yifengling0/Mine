/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSGraphicsContext;
@class NSWindow;
typedef NSUInteger NSEventType;
typedef NSUInteger NSEventModifierFlags;
typedef unsigned long long NSEventMask;
#define NSEventMaskAny (~(NSEventMask)0)
typedef short NSEventSubtype;
typedef NSUInteger NSEventPhase;
enum {
    NSEventPhaseNone = 0,
    NSEventPhaseBegan = 1UL << 0,
    NSEventPhaseMoved = 1UL << 1,
    NSEventPhaseEnded = 1UL << 2,
    NSEventPhaseCancelled = 1UL << 3,
    NSEventPhaseMayBegin = 1UL << 4
};
enum {
    NSEventGesturePointingDeviceNone = 0,
    NSEventGesturePointingDeviceTrackpad = 2,
    NSEventGesturePointingDeviceMouse = 3
};
enum {
    NSEventTypeLeftMouseDown = 1,
    NSEventTypeLeftMouseUp = 2,
    NSEventTypeRightMouseDown = 3,
    NSEventTypeRightMouseUp = 4,
    NSEventTypeMouseMoved = 5,
    NSEventTypeLeftMouseDragged = 6,
    NSEventTypeRightMouseDragged = 7,
    NSEventTypeMouseEntered = 8,
    NSEventTypeMouseExited = 9,
    NSEventTypeKeyDown = 10,
    NSEventTypeKeyUp = 11,
    NSEventTypeFlagsChanged = 12,
    NSEventTypeAppKitDefined = 13,
    NSEventTypeSystemDefined = 14,
    NSEventTypeApplicationDefined = 15,
    NSEventTypePeriodic = 16,
    NSEventTypeCursorUpdate = 17,
    NSEventTypeScrollWheel = 22,
    NSEventTypeOtherMouseDown = 25,
    NSEventTypeOtherMouseUp = 26,
    NSEventTypeOtherMouseDragged = 27,
    NSEventTypePressure = 34
};
enum {
    NSEventModifierFlagCapsLock = 1UL << 16,
    NSEventModifierFlagShift = 1UL << 17,
    NSEventModifierFlagControl = 1UL << 18,
    NSEventModifierFlagOption = 1UL << 19,
    NSEventModifierFlagCommand = 1UL << 20,
    NSEventModifierFlagNumericPad = 1UL << 21,
    NSEventModifierFlagHelp = 1UL << 22,
    NSEventModifierFlagFunction = 1UL << 23,
    NSEventModifierFlagDeviceIndependentFlagsMask = 0xffff0000UL
};
static inline NSEventMask NSEventMaskFromType(NSEventType type) {
    return 1ULL << type;
}
@interface NSEvent : NSObject <NSCopying>
@property(class, getter=isMouseCoalescingEnabled) BOOL mouseCoalescingEnabled;
+ (NSTimeInterval)doubleClickInterval;
+ (NSTimeInterval)keyRepeatDelay;
+ (NSTimeInterval)keyRepeatInterval;
+ (BOOL)isSwipeTrackingFromScrollEventsEnabled;
+ (id)addLocalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(NSEvent *(^)(NSEvent *event))handler;
+ (id)addGlobalMonitorForEventsMatchingMask:(NSEventMask)mask handler:(void (^)(NSEvent *event))handler;
+ (void)removeMonitor:(id)monitor;
+ (void)startPeriodicEventsAfterDelay:(NSTimeInterval)delay withPeriod:(NSTimeInterval)period;
+ (void)stopPeriodicEvents;
+ (NSPoint)mouseLocation;
+ (NSUInteger)pressedMouseButtons;
+ (NSEventModifierFlags)modifierFlags;
+ (NSEvent *)eventWithEventRef:(const void *)event;
@property(readonly) const void *eventRef;
+ (NSEvent *)otherEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                        subtype:(short)subtype
                          data1:(NSInteger)data1
                          data2:(NSInteger)data2;
+ (NSEvent *)mouseEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                    eventNumber:(NSInteger)number
                     clickCount:(NSInteger)count
                       pressure:(float)pressure;
+ (NSEvent *)enterExitEventWithType:(NSEventType)type
                           location:(NSPoint)location
                      modifierFlags:(NSEventModifierFlags)flags
                          timestamp:(NSTimeInterval)time
                       windowNumber:(NSInteger)window
                            context:(NSGraphicsContext *)unused
                        eventNumber:(NSInteger)number
                     trackingNumber:(NSInteger)tracking
                           userData:(void *)userData;
+ (NSEvent *)keyEventWithType:(NSEventType)type
                       location:(NSPoint)location
                  modifierFlags:(NSEventModifierFlags)flags
                      timestamp:(NSTimeInterval)time
                   windowNumber:(NSInteger)window
                        context:(NSGraphicsContext *)unused
                     characters:(NSString *)chars
    charactersIgnoringModifiers:(NSString *)plain
                      isARepeat:(BOOL)repeat
                        keyCode:(unsigned short)code;
@property(readonly) NSEventType type;
@property(readonly, assign) NSWindow *window;
@property(readonly) CGFloat deltaX, deltaY, scrollingDeltaX, scrollingDeltaY;
@property(readonly) BOOL isDirectionInvertedFromDevice, hasPreciseScrollingDeltas;
@property(readonly) NSEventPhase phase, momentumPhase;
@property(readonly) NSUInteger stage, stageTransition;
@property(readonly) NSPoint locationInWindow;
@property(readonly) NSEventModifierFlags modifierFlags;
@property(readonly) NSTimeInterval timestamp;
@property(readonly) NSInteger windowNumber, eventNumber, clickCount, trackingNumber, buttonNumber;
@property(readonly) void *userData;
@property(readonly) float pressure;
@property(readonly) NSEventSubtype subtype;
@property(readonly) NSInteger deviceID;
@property(readonly) NSInteger data1, data2;
@property(readonly) NSString *characters, *charactersIgnoringModifiers;
- (NSString *)charactersByApplyingModifiers:(NSEventModifierFlags)modifiers;
@property(readonly) BOOL isARepeat;
@property(readonly) unsigned short keyCode;
@property(readonly) CGFloat magnification, deltaZ;
@property(readonly) float rotation;
@property(readonly) NSUInteger associatedEventsMask, pointingDeviceID, pointingDeviceType;
@end
