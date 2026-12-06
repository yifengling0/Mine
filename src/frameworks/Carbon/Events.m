/* SPDX-License-Identifier: MIT */
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSApplication.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

@interface NSEvent (MineCarbonKeyboardModifiers)
+ (uint32_t)mineCarbonKeyModifiers:(NSEventModifierFlags)flags;
@end

uint32_t GetCurrentKeyModifiers(void) {
    return [NSEvent mineCarbonKeyModifiers:NSEvent.modifierFlags];
}
uint32_t GetCurrentEventKeyModifiers(void) {
    NSEvent *event = NSApp.currentEvent;
    return event ? [NSEvent mineCarbonKeyModifiers:event.modifierFlags] : GetCurrentKeyModifiers();
}

typedef struct CarbonParameter {
    struct CarbonParameter *next;
    EventParamName name;
    EventParamType type;
    ByteCount size;
    unsigned char data[];
} CarbonParameter;

struct OpaqueEventRef {
    CFAllocatorRef allocator;
    atomic_uint references;
    OSType eventClass;
    uint32_t kind;
    EventTime time;
    EventAttributes attributes;
    CarbonParameter *parameters;
};

OSStatus CreateEvent(CFAllocatorRef allocator, OSType eventClass, uint32_t kind,
                     EventTime time, EventAttributes attributes, EventRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!allocator) allocator = CFAllocatorGetDefault();
    EventRef event = CFAllocatorAllocate(allocator, sizeof(*event), 0);
    if (!event) return -108;
    event->allocator = (CFAllocatorRef)CFRetain(allocator);
    atomic_init(&event->references, 1);
    event->eventClass = eventClass;
    event->kind = kind;
    event->time = time;
    event->attributes = attributes;
    event->parameters = NULL;
    *out = event;
    return 0;
}

EventRef RetainEvent(EventRef event) {
    if (event) atomic_fetch_add_explicit(&event->references, 1, memory_order_relaxed);
    return event;
}

void ReleaseEvent(EventRef event) {
    if (!event || atomic_fetch_sub_explicit(&event->references, 1, memory_order_acq_rel) != 1)
        return;
    CFAllocatorRef allocator = event->allocator;
    CarbonParameter *parameter = event->parameters;
    while (parameter) {
        CarbonParameter *next = parameter->next;
        CFAllocatorDeallocate(allocator, parameter);
        parameter = next;
    }
    CFAllocatorDeallocate(allocator, event);
    CFRelease(allocator);
}

OSType GetEventClass(EventRef event) { return event ? event->eventClass : 0; }
uint32_t GetEventKind(EventRef event) { return event ? event->kind : 0; }
EventTime GetEventTime(EventRef event) { return event ? event->time : 0; }

static CarbonParameter **findParameter(EventRef event, EventParamName name) {
    CarbonParameter **entry = &event->parameters;
    while (*entry && (*entry)->name != name) entry = &(*entry)->next;
    return entry;
}

OSStatus SetEventParameter(EventRef event, EventParamName name, EventParamType type,
                           ByteCount size, const void *bytes) {
    if (!event || (size && !bytes) || size > LONG_MAX - sizeof(CarbonParameter)) return -50;
    CarbonParameter **entry = findParameter(event, name);
    CarbonParameter *previous = *entry;
    if (previous && previous->size == size) {
        if (size) memmove(previous->data, bytes, size);
        previous->type = type;
        return 0;
    }
    CarbonParameter *value = CFAllocatorAllocate(event->allocator, sizeof(*value) + size, 0);
    if (!value) return -108;
    value->next = previous ? previous->next : NULL;
    value->name = name;
    value->type = type;
    value->size = size;
    if (size) memcpy(value->data, bytes, size);
    *entry = value;
    if (previous) CFAllocatorDeallocate(event->allocator, previous);
    return 0;
}

static OSStatus copyParameter(EventParamType type, const void *bytes, ByteCount size,
                              EventParamType *actualType, ByteCount capacity, ByteCount *actualSize,
                              void *output) {
    if (actualType) *actualType = type;
    if (actualSize) *actualSize = size;
    if (output && capacity < size) return -1741; // errAEBufferTooSmall
    if (output && size) memcpy(output, bytes, size);
    return 0;
}

OSStatus GetEventParameter(EventRef event, EventParamName name, EventParamType desiredType,
                           EventParamType *actualType, ByteCount capacity, ByteCount *actualSize,
                           void *output) {
    if (actualType) *actualType = 0;
    if (actualSize) *actualSize = 0;
    if (!event || (!output && capacity)) return -50;
    CarbonParameter *parameter = *findParameter(event, name);
    if (!parameter) return eventParameterNotFoundErr;
    if (desiredType == typeWildCard || desiredType == parameter->type)
        return copyParameter(parameter->type, parameter->data, parameter->size,
                             actualType, capacity, actualSize, output);
    @autoreleasepool {
        NSAppleEventDescriptor *source = [NSAppleEventDescriptor descriptorWithDescriptorType:parameter->type
                                                              bytes:parameter->data length:parameter->size];
        NSData *data = [source coerceToDescriptorType:desiredType].data;
        if (!data) return -1700; // errAECoercionFail
        return copyParameter(desiredType, data.bytes, data.length, actualType, capacity, actualSize, output);
    }
}

OSStatus RemoveEventParameter(EventRef event, EventParamName name) {
    if (!event) return -50;
    CarbonParameter **entry = findParameter(event, name);
    CarbonParameter *previous = *entry;
    if (!previous) return eventParameterNotFoundErr;
    *entry = previous->next;
    CFAllocatorDeallocate(event->allocator, previous);
    return 0;
}

struct OpaqueEventTargetRef { int kind; };
static struct OpaqueEventTargetRef dispatcherTarget, applicationTarget = {1};
EventTargetRef GetEventDispatcherTarget(void) { return &dispatcherTarget; }
EventTargetRef GetApplicationEventTarget(void) { return &applicationTarget; }
static BOOL supportedTarget(EventTargetRef target) {
    return target == &dispatcherTarget || target == &applicationTarget;
}

@interface MineCarbonHandler : NSObject {
@public
    EventHandlerUPP callback;
    EventTargetRef target;
    void *userData;
    NSData *types;
}
@end
@implementation MineCarbonHandler
- (void)dealloc { [types release]; [super dealloc]; }
@end
static NSMutableArray *eventHandlers;
struct OpaqueEventHandlerCallRef { NSArray *handlers; NSUInteger next; };

OSStatus InstallEventHandler(EventTargetRef target, EventHandlerUPP callback, uint32_t count,
                             const EventTypeSpec *types, void *context, EventHandlerRef *out) {
    if (out) *out = NULL;
    if (!supportedTarget(target) || !callback || (count && !types)) return -50;
    MineCarbonHandler *handler = [MineCarbonHandler new];
    handler->callback = callback;
    handler->target = target;
    handler->userData = context;
    handler->types = [[NSData alloc] initWithBytes:types length:(size_t)count * sizeof(*types)];
    @synchronized(MineCarbonHandler.class) {
        if (!eventHandlers) eventHandlers = [NSMutableArray new];
        [eventHandlers insertObject:handler atIndex:0];
        if (out) *out = (EventHandlerRef)handler;
    }
    [handler release];
    return 0;
}
OSStatus RemoveEventHandler(EventHandlerRef ref) {
    @synchronized(MineCarbonHandler.class) {
        if (!ref || !eventHandlers || [eventHandlers indexOfObjectIdenticalTo:(id)ref] == NSNotFound) return -50;
        [eventHandlers removeObjectIdenticalTo:(id)ref];
    }
    return 0;
}
OSStatus CallNextEventHandler(EventHandlerCallRef call, EventRef event) {
    if (!call || !event) return -50;
    while (call->next < call->handlers.count) {
        MineCarbonHandler *handler = [call->handlers objectAtIndex:call->next++];
        OSStatus result = handler->callback(call, event, handler->userData);
        if (result != eventNotHandledErr) return result;
    }
    return eventNotHandledErr;
}
OSStatus SendEventToEventTarget(EventRef event, EventTargetRef target) {
    if (!event || !supportedTarget(target)) return -50;
    NSMutableArray *matching = [NSMutableArray array];
    @synchronized(MineCarbonHandler.class) {
        for (MineCarbonHandler *handler in eventHandlers) {
            if (handler->target != target) continue;
            const EventTypeSpec *types = handler->types.bytes;
            for (NSUInteger i = 0; i < handler->types.length / sizeof(*types); ++i) {
                if (types[i].eventClass == event->eventClass && types[i].eventKind == event->kind) {
                    [matching addObject:handler];
                    break;
                }
            }
        }
    }
    struct OpaqueEventHandlerCallRef call = { matching, 0 };
    return CallNextEventHandler(&call, event);
}

@interface MineCarbonHotKey : NSObject {
@public
    EventHotKeyID identifier;
    EventTargetRef target;
    uint32_t code, modifiers;
    BOOL pressed;
}
@end
@implementation MineCarbonHotKey
@end
static NSMutableArray *hotKeys;
static id keyMonitor;

static NSEvent *handleHotKey(NSEvent *key) {
    BOOL down = key.type == NSEventTypeKeyDown;
    EventTargetRef target = NULL;
    EventHotKeyID identifier = {0};
    uint32_t flags = 0;
    EventRef raw = (EventRef)key.eventRef;
    if (GetEventParameter(raw, kEventParamKeyModifiers, typeUInt32, NULL, sizeof(flags), NULL, &flags))
        return key;
    @synchronized(MineCarbonHotKey.class) {
        for (MineCarbonHotKey *binding in hotKeys) {
            if (binding->code != key.keyCode) continue;
            if (down ? binding->modifiers != (flags & ~(1u << 10)) : !binding->pressed) continue;
            binding->pressed = down;
            target = binding->target;
            identifier = binding->identifier;
            break;
        }
    }
    if (!target) return key;
    EventRef event = NULL;
    if (CreateEvent(NULL, kEventClassKeyboard, down ? kEventHotKeyPressed : kEventHotKeyReleased,
                    key.timestamp, kEventAttributeUserEvent, &event)) return key;
    OSStatus status = SetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, sizeof(identifier), &identifier);
    @try {
        if (!status) status = SendEventToEventTarget(event, target);
    } @finally {
        ReleaseEvent(event);
    }
    return status == 0 ? nil : key;
}

OSStatus RegisterEventHotKey(uint32_t code, uint32_t modifiers, EventHotKeyID identifier,
                             EventTargetRef target, OptionBits options, EventHotKeyRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!supportedTarget(target) || code > UINT16_MAX || (options & ~1u)) return -50;
    @synchronized(MineCarbonHotKey.class) {
        for (MineCarbonHotKey *binding in hotKeys)
            if (binding->code == code && binding->modifiers == modifiers) return -9878;
        if (!hotKeys) hotKeys = [NSMutableArray new];
        if (!keyMonitor) {
            keyMonitor = [[NSEvent addLocalMonitorForEventsMatchingMask:
                NSEventMaskFromType(NSEventTypeKeyDown) | NSEventMaskFromType(NSEventTypeKeyUp)
                handler:^NSEvent *(NSEvent *event) { return handleHotKey(event); }] retain];
            if (!keyMonitor) return eventNotHandledErr;
        }
        MineCarbonHotKey *binding = [MineCarbonHotKey new];
        binding->code = code;
        binding->modifiers = modifiers;
        binding->identifier = identifier;
        binding->target = target;
        [hotKeys addObject:binding];
        *out = (EventHotKeyRef)binding;
        [binding release];
    }
    return 0;
}
OSStatus UnregisterEventHotKey(EventHotKeyRef ref) {
    @synchronized(MineCarbonHotKey.class) {
        if (!ref || !hotKeys || [hotKeys indexOfObjectIdenticalTo:(id)ref] == NSNotFound) return -50;
        [hotKeys removeObjectIdenticalTo:(id)ref];
        if (!hotKeys.count) {
            [NSEvent removeMonitor:keyMonitor];
            [keyMonitor release];
            keyMonitor = nil;
        }
    }
    return 0;
}

typedef struct SymbolicHotKeyMode {
    struct SymbolicHotKeyMode *previous;
    uintptr_t token;
    OptionBits options;
} SymbolicHotKeyMode;

static pthread_mutex_t symbolicModeLock = PTHREAD_MUTEX_INITIALIZER;
static SymbolicHotKeyMode *symbolicMode;
static uintptr_t nextSymbolicModeToken;

void *PushSymbolicHotKeyMode(OptionBits options) {
    SymbolicHotKeyMode *request = malloc(sizeof(*request));
    if (!request) return NULL;
    pthread_mutex_lock(&symbolicModeLock);
    if (nextSymbolicModeToken == UINTPTR_MAX) {
        pthread_mutex_unlock(&symbolicModeLock);
        free(request);
        return NULL;
    }
    uintptr_t token = ++nextSymbolicModeToken;
    *request = (SymbolicHotKeyMode){symbolicMode, token, options};
    // Mine has no permission to disable the host session's symbolic hotkeys.
    symbolicMode = request;
    pthread_mutex_unlock(&symbolicModeLock);
    return (void *)token;
}

void PopSymbolicHotKeyMode(void *token) {
    if (!token) return;
    pthread_mutex_lock(&symbolicModeLock);
    SymbolicHotKeyMode **entry = &symbolicMode;
    while (*entry && (*entry)->token != (uintptr_t)token) entry = &(*entry)->previous;
    SymbolicHotKeyMode *removed = *entry;
    if (removed) *entry = removed->previous;
    pthread_mutex_unlock(&symbolicModeLock);
    free(removed);
}

OptionBits GetSymbolicHotKeyMode(void) {
    pthread_mutex_lock(&symbolicModeLock);
    OptionBits options = symbolicMode ? symbolicMode->options : kHIHotKeyModeAllEnabled;
    pthread_mutex_unlock(&symbolicModeLock);
    return options;
}

OSStatus CopySymbolicHotKeys(CFArrayRef *out) {
    if (!out) return -50;
    *out = NULL;
    @autoreleasepool {
        CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("AppleSymbolicHotKeys"),
                                                            CFSTR("com.apple.symbolichotkeys"));
        NSDictionary *settings = [(id)value isKindOfClass:NSDictionary.class] ? (id)value : nil;
        NSMutableArray *result = [NSMutableArray array];
        for (id key in settings) {
            NSDictionary *item = settings[key];
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *binding = item[@"value"];
            if (![binding isKindOfClass:NSDictionary.class] || ![binding[@"type"] isEqual:@"standard"])
                continue;
            NSArray *parameters = binding[@"parameters"];
            if (![parameters isKindOfClass:NSArray.class] || parameters.count < 3) continue;
            NSNumber *code = parameters[1], *modifiers = parameters[2], *enabled = item[@"enabled"];
            if (![code isKindOfClass:NSNumber.class] || ![modifiers isKindOfClass:NSNumber.class] ||
                ![enabled isKindOfClass:NSNumber.class] || code.unsignedLongLongValue > UINT16_MAX)
                continue;
            [result addObject:@{ (id)kHISymbolicHotKeyCode: code,
                (id)kHISymbolicHotKeyModifiers: @((modifiers.unsignedIntValue & 0x200000U ? 1U << 16 : 0) |
                    (modifiers.unsignedIntValue & 0x800000U ? 1U << 17 : 0) |
                    (modifiers.unsignedIntValue & 0x100000U ? 1U << 8 : 0) |
                    (modifiers.unsignedIntValue & 0x020000U ? 1U << 9 : 0) |
                    (modifiers.unsignedIntValue & 0x010000U ? 1U << 10 : 0) |
                    (modifiers.unsignedIntValue & 0x080000U ? 1U << 11 : 0) |
                    (modifiers.unsignedIntValue & 0x040000U ? 1U << 12 : 0)),
                (id)kHISymbolicHotKeyEnabled: enabled.boolValue ? (id)kCFBooleanTrue : (id)kCFBooleanFalse }];
        }
        if (value) CFRelease(value);
        *out = (CFArrayRef)[result copy];
        return *out ? 0 : -108;
    }
}
