/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <ApplicationServices/AXUIElement.h>
#include <CoreFoundation/CFRuntime.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <string.h>
#include <unistd.h>

@interface NSObject (MineAXProvider)
- (NSRect)accessibilityFrame;
- (void)accessibilitySetValue:(id)value forAttribute:(NSString *)attribute;
- (NSArray *)accessibilityParameterizedAttributeNames;
- (id)accessibilityAttributeValue:(NSString *)attribute forParameter:(id)parameter;
- (NSArray *)accessibilityActionNames;
- (void)accessibilityPerformAction:(NSString *)action;
- (BOOL)accessibilityPerformPress;
@end

extern id mineAccessibilityResolvedValue(id element, NSString *attribute);

struct __AXUIElement {
    CFRuntimeBase base;
    pid_t pid;
    id provider;
};

struct __AXValue {
    CFRuntimeBase base;
    AXValueType type;
    uint8_t bytes[sizeof(CGRect)];
};
struct __AXTextMarker {
    CFRuntimeBase base;
    CFIndex length;
    UInt8 bytes[];
};
struct __AXTextMarkerRange {
    CFRuntimeBase base;
    AXTextMarkerRef start, end;
};

static pthread_once_t axTypesOnce = PTHREAD_ONCE_INIT;
static CFTypeID elementType;
static CFTypeID valueType;
static CFTypeID markerType;
static CFTypeID rangeType;

static size_t valueSize(AXValueType type) {
    switch (type) {
        case kAXValueCGPointType: return sizeof(CGPoint);
        case kAXValueCGSizeType: return sizeof(CGSize);
        case kAXValueCGRectType: return sizeof(CGRect);
        case kAXValueCFRangeType: return sizeof(CFRange);
        case kAXValueAXErrorType: return sizeof(AXError);
        default: return 0;
    }
}

static void releaseProvider(CFTypeRef object) { [((AXUIElementRef)object)->provider release]; }

static Boolean equalElement(CFTypeRef left, CFTypeRef right) {
    AXUIElementRef a = (AXUIElementRef)left, b = (AXUIElementRef)right;
    return a->pid == b->pid && a->provider == b->provider;
}

static CFHashCode hashElement(CFTypeRef object) {
    AXUIElementRef element = (AXUIElementRef)object;
    return (uintptr_t)element->provider ^ (uint32_t)element->pid;
}

static Boolean equalValue(CFTypeRef left, CFTypeRef right) {
    AXValueRef a = (AXValueRef)left, b = (AXValueRef)right;
    return a->type == b->type && !memcmp(a->bytes, b->bytes, valueSize(a->type));
}

static CFHashCode hashValue(CFTypeRef object) {
    AXValueRef value = (AXValueRef)object;
    CFHashCode hash = value->type;
    for (size_t i = 0; i < valueSize(value->type); ++i) hash = hash * 31 + value->bytes[i];
    return hash;
}

static Boolean equalMarker(CFTypeRef left, CFTypeRef right) {
    AXTextMarkerRef a = left, b = right;
    return a->length == b->length && !memcmp(a->bytes, b->bytes, a->length);
}

static CFHashCode hashMarker(CFTypeRef object) {
    AXTextMarkerRef marker = object;
    CFHashCode hash = marker->length;
    for (CFIndex i = 0; i < marker->length; ++i) hash = hash * 31 + marker->bytes[i];
    return hash;
}

static void releaseRange(CFTypeRef object) {
    AXTextMarkerRangeRef range = object;
    CFRelease(range->start);
    CFRelease(range->end);
}

static Boolean equalRange(CFTypeRef left, CFTypeRef right) {
    AXTextMarkerRangeRef a = left, b = right;
    return CFEqual(a->start, b->start) && CFEqual(a->end, b->end);
}

static CFHashCode hashRange(CFTypeRef object) {
    AXTextMarkerRangeRef range = object;
    return CFHash(range->start) * 31 + CFHash(range->end);
}

static void registerTypes(void) {
    static const CFRuntimeClass element = {
        .className = "AXUIElement", .finalize = releaseProvider, .equal = equalElement, .hash = hashElement,
    };
    static const CFRuntimeClass value = {
        .className = "AXValue", .equal = equalValue, .hash = hashValue,
    };
    static const CFRuntimeClass marker = {
        .className = "AXTextMarker", .equal = equalMarker, .hash = hashMarker,
    };
    static const CFRuntimeClass range = {
        .className = "AXTextMarkerRange", .finalize = releaseRange, .equal = equalRange, .hash = hashRange,
    };
    elementType = _CFRuntimeRegisterClass(&element);
    valueType = _CFRuntimeRegisterClass(&value);
    markerType = _CFRuntimeRegisterClass(&marker);
    rangeType = _CFRuntimeRegisterClass(&range);
}

CFTypeID AXUIElementGetTypeID(void) { pthread_once(&axTypesOnce, registerTypes); return elementType; }
CFTypeID AXValueGetTypeID(void) { pthread_once(&axTypesOnce, registerTypes); return valueType; }
CFTypeID AXTextMarkerGetTypeID(void) { pthread_once(&axTypesOnce, registerTypes); return markerType; }
CFTypeID AXTextMarkerRangeGetTypeID(void) { pthread_once(&axTypesOnce, registerTypes); return rangeType; }

AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef allocator, const UInt8 *bytes, CFIndex length) {
    const CFIndex header = sizeof(struct __AXTextMarker) - sizeof(CFRuntimeBase);
    if (!bytes || length <= 0 || length > LONG_MAX - header) return NULL;
    struct __AXTextMarker *marker = (void *)_CFRuntimeCreateInstance(allocator, AXTextMarkerGetTypeID(),
                                                                    header + length, NULL);
    if (marker) {
        marker->length = length;
        memcpy(marker->bytes, bytes, length);
    }
    return marker;
}

const UInt8 *AXTextMarkerGetBytePtr(AXTextMarkerRef marker) {
    return marker && CFGetTypeID(marker) == AXTextMarkerGetTypeID() ? marker->bytes : NULL;
}

CFIndex AXTextMarkerGetLength(AXTextMarkerRef marker) {
    return marker && CFGetTypeID(marker) == AXTextMarkerGetTypeID() ? marker->length : 0;
}

AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef allocator, AXTextMarkerRef start, AXTextMarkerRef end) {
    if (!AXTextMarkerGetBytePtr(start) || !AXTextMarkerGetBytePtr(end)) return NULL;
    struct __AXTextMarkerRange *range = (void *)_CFRuntimeCreateInstance(allocator, AXTextMarkerRangeGetTypeID(),
        sizeof(*range) - sizeof(CFRuntimeBase), NULL);
    if (range) {
        range->start = CFRetain(start);
        range->end = CFRetain(end);
    }
    return range;
}

AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef range) {
    return range && CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() ? CFRetain(range->start) : NULL;
}

AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef range) {
    return range && CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() ? CFRetain(range->end) : NULL;
}

// System-wide accessibility permission is independent of the local AppKit provider.
Boolean AXAPIEnabled(void) { return AXIsProcessTrusted(); }
Boolean AXIsProcessTrusted(void) { return false; }

static AXUIElementRef createElement(pid_t pid, id provider) {
    AXUIElementRef result = (AXUIElementRef)_CFRuntimeCreateInstance(NULL, AXUIElementGetTypeID(),
        sizeof(*result) - sizeof(CFRuntimeBase), NULL);
    if (result) {
        result->pid = pid;
        result->provider = [provider retain];
    }
    return result;
}

AXUIElementRef AXUIElementCreateApplication(pid_t pid) { return pid > 0 ? createElement(pid, nil) : NULL; }

AXError AXUIElementGetPid(AXUIElementRef element, pid_t *pid) {
    if (!pid) return kAXErrorIllegalArgument;
    *pid = 0;
    if (!element || CFGetTypeID(element) != AXUIElementGetTypeID()) return kAXErrorInvalidUIElement;
    *pid = element->pid;
    return kAXErrorSuccess;
}

AXValueRef AXValueCreate(AXValueType type, const void *data) {
    size_t size = valueSize(type);
    if (!data || !size) return NULL;
    struct __AXValue *result = (void *)_CFRuntimeCreateInstance(NULL, AXValueGetTypeID(),
        sizeof(*result) - sizeof(CFRuntimeBase), NULL);
    if (result) {
        result->type = type;
        memcpy(result->bytes, data, size);
    }
    return result;
}

AXValueType AXValueGetType(AXValueRef value) {
    return value && CFGetTypeID(value) == AXValueGetTypeID() ? value->type : kAXValueIllegalType;
}

Boolean AXValueGetValue(AXValueRef value, AXValueType type, void *data) {
    size_t size = valueSize(type);
    if (!data || !size || AXValueGetType(value) != type) return false;
    memcpy(data, value->bytes, size);
    return true;
}

static AXError resolveProvider(AXUIElementRef element, id *provider) {
    pid_t pid;
    AXError status = AXUIElementGetPid(element, &pid);
    if (status != kAXErrorSuccess) return status;
    if (pid != getpid() || !NSThread.isMainThread) return kAXErrorCannotComplete;
    *provider = element->provider ?: NSApp;
    return *provider ? kAXErrorSuccess : kAXErrorNoValue;
}

static CGFloat screenTop(void) {
    NSScreen *primary = NSScreen.screens.firstObject;
    return primary ? NSMaxY(primary.frame) : 0;
}

static NSArray *providerAttributeNames(id provider) {
    if ([provider isKindOfClass:NSApplication.class])
        return @[@"AXRole", @"AXTitle", @"AXWindows", @"AXChildren", @"AXFocusedWindow", @"AXMainWindow"];
    NSArray *names = [provider respondsToSelector:@selector(accessibilityAttributeNames)] ?
        [(id<NSAccessibility>)provider accessibilityAttributeNames] : @[];
    if ([provider respondsToSelector:@selector(accessibilityFrame)]) {
        NSMutableArray *attributes = [NSMutableArray arrayWithArray:names ?: @[]];
        for (NSString *name in @[@"AXFrame", @"AXPosition", @"AXSize"]) {
            if (![attributes containsObject:name]) [attributes addObject:name];
        }
        return attributes;
    }
    return names ?: @[];
}

static id providerValue(id provider, NSString *attribute) {
    if ([provider isKindOfClass:NSApplication.class]) {
        NSApplication *app = provider;
        if ([attribute isEqual:@"AXRole"]) return @"AXApplication";
        if ([attribute isEqual:@"AXTitle"]) return NSProcessInfo.processInfo.processName;
        if ([attribute isEqual:@"AXWindows"] || [attribute isEqual:@"AXChildren"]) return app.orderedWindows;
        if ([attribute isEqual:@"AXFocusedWindow"]) return app.keyWindow;
        if ([attribute isEqual:@"AXMainWindow"]) return app.mainWindow;
        return nil;
    }
    if ([provider respondsToSelector:@selector(accessibilityFrame)]) {
        NSRect frame = [provider accessibilityFrame];
        CGPoint position = CGPointMake(frame.origin.x, screenTop() - NSMaxY(frame));
        if ([attribute isEqual:@"AXPosition"])
            return [(id)AXValueCreate(kAXValueCGPointType, &position) autorelease];
        if ([attribute isEqual:@"AXSize"])
            return [(id)AXValueCreate(kAXValueCGSizeType, &frame.size) autorelease];
        if ([attribute isEqual:@"AXFrame"]) {
            CGRect rect = {position, frame.size};
            return [(id)AXValueCreate(kAXValueCGRectType, &rect) autorelease];
        }
    }
    return mineAccessibilityResolvedValue(provider, attribute);
}

static id externalValue(id value, pid_t pid, unsigned depth) {
    if ([value respondsToSelector:@selector(accessibilityAttributeNames)] || value == NSApp)
        return [(id)createElement(pid, value == NSApp ? nil : value) autorelease];
    if ([value isKindOfClass:NSValue.class]) {
        const char *type = [value objCType];
        if (type && !strcmp(type, @encode(NSRange))) {
            NSRange range = [value rangeValue];
            CFRange converted = CFRangeMake(range.location, range.length);
            return [(id)AXValueCreate(kAXValueCFRangeType, &converted) autorelease];
        }
    }
    if ([value isKindOfClass:NSArray.class] && depth < 32) {
        NSMutableArray *converted = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value) [converted addObject:externalValue(item, pid, depth + 1) ?: NSNull.null];
        return [NSArray arrayWithArray:converted];
    }
    return value;
}

AXError AXUIElementCopyAttributeNames(AXUIElementRef element, CFArrayRef *names) {
    if (!names) return kAXErrorIllegalArgument;
    *names = NULL;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status == kAXErrorSuccess) *names = (CFArrayRef)[providerAttributeNames(provider) copy];
    return status;
}

static AXError attributeValue(AXUIElementRef element, CFStringRef attribute, id *value) {
    if (!attribute || CFGetTypeID(attribute) != CFStringGetTypeID()) return kAXErrorIllegalArgument;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    id object = providerValue(provider, (NSString *)attribute);
    if (!object)
        return [providerAttributeNames(provider) containsObject:(id)attribute] ?
            kAXErrorNoValue : kAXErrorAttributeUnsupported;
    *value = object;
    return kAXErrorSuccess;
}

AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value) {
    if (!value) return kAXErrorIllegalArgument;
    *value = NULL;
    id object;
    AXError status = attributeValue(element, attribute, &object);
    if (status != kAXErrorSuccess) return status;
    *value = (CFTypeRef)[externalValue(object, element->pid, 0) retain];
    return *value ? kAXErrorSuccess : kAXErrorFailure;
}

AXError AXUIElementCopyParameterizedAttributeNames(AXUIElementRef element, CFArrayRef *names) {
    if (!names) return kAXErrorIllegalArgument;
    *names = NULL;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    NSArray *attributes = [provider respondsToSelector:@selector(accessibilityParameterizedAttributeNames)] ?
        [provider accessibilityParameterizedAttributeNames] : nil;
    *names = (CFArrayRef)[(attributes ?: @[]) copy];
    return kAXErrorSuccess;
}

AXError AXUIElementCopyParameterizedAttributeValue(AXUIElementRef element, CFStringRef attribute,
                                                   CFTypeRef parameter, CFTypeRef *value) {
    if (!value) return kAXErrorIllegalArgument;
    *value = NULL;
    if (!attribute || CFGetTypeID(attribute) != CFStringGetTypeID() || !parameter)
        return kAXErrorIllegalArgument;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    if (![provider respondsToSelector:@selector(accessibilityAttributeValue:forParameter:)])
        return kAXErrorParameterizedAttributeUnsupported;
    if ([provider respondsToSelector:@selector(accessibilityParameterizedAttributeNames)] &&
        ![[provider accessibilityParameterizedAttributeNames] containsObject:(id)attribute])
        return kAXErrorParameterizedAttributeUnsupported;

    id argument = (id)parameter;
    if (CFGetTypeID(parameter) == AXValueGetTypeID()) {
        CFRange range;
        CGPoint point;
        CGSize size;
        CGRect rect;
        if (AXValueGetValue(parameter, kAXValueCFRangeType, &range)) {
            if (range.location < 0 || range.length < 0) return kAXErrorIllegalArgument;
            argument = [NSValue valueWithRange:NSMakeRange(range.location, range.length)];
        } else if (AXValueGetValue(parameter, kAXValueCGPointType, &point)) {
            argument = [NSValue valueWithPoint:point];
        } else if (AXValueGetValue(parameter, kAXValueCGSizeType, &size)) {
            argument = [NSValue valueWithSize:size];
        } else if (AXValueGetValue(parameter, kAXValueCGRectType, &rect)) {
            argument = [NSValue valueWithRect:rect];
        }
    }
    @try {
        id result = [provider accessibilityAttributeValue:(NSString *)attribute forParameter:argument];
        if (!result) return kAXErrorNoValue;
        *value = (CFTypeRef)[externalValue(result, element->pid, 0) retain];
        return *value ? kAXErrorSuccess : kAXErrorFailure;
    } @catch (NSException *exception) {
        return [exception.name isEqual:NSInvalidArgumentException] ? kAXErrorIllegalArgument : kAXErrorCannotComplete;
    }
}

static NSArray *providerActionNames(id provider) {
    if ([provider respondsToSelector:@selector(accessibilityActionNames)])
        return [provider accessibilityActionNames] ?: @[];
    if ([provider respondsToSelector:@selector(accessibilityPerformPress)] ||
        [provider isKindOfClass:NSButton.class]) return @[NSAccessibilityPressAction];
    return @[];
}

AXError AXUIElementCopyActionNames(AXUIElementRef element, CFArrayRef *names) {
    if (!names) return kAXErrorIllegalArgument;
    *names = NULL;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status == kAXErrorSuccess) *names = (CFArrayRef)[providerActionNames(provider) copy];
    return status;
}

AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action) {
    if (!action || CFGetTypeID(action) != CFStringGetTypeID()) return kAXErrorIllegalArgument;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    if (![providerActionNames(provider) containsObject:(id)action]) return kAXErrorActionUnsupported;
    @try {
        if ([provider respondsToSelector:@selector(accessibilityPerformAction:)]) {
            [provider accessibilityPerformAction:(id)action];
            return kAXErrorSuccess;
        }
        if (CFEqual(action, (CFStringRef)NSAccessibilityPressAction)) {
            if ([provider respondsToSelector:@selector(accessibilityPerformPress)])
                return [provider accessibilityPerformPress] ? kAXErrorSuccess : kAXErrorCannotComplete;
            if ([provider isKindOfClass:NSButton.class] && [(NSButton *)provider isEnabled]) {
                [(NSButton *)provider performClick:nil];
                return kAXErrorSuccess;
            }
        }
        return kAXErrorActionUnsupported;
    } @catch (NSException *exception) {
        return [exception.name isEqual:NSInvalidArgumentException] ? kAXErrorIllegalArgument : kAXErrorCannotComplete;
    }
}

AXError AXUIElementGetAttributeValueCount(AXUIElementRef element, CFStringRef attribute, CFIndex *count) {
    if (!count) return kAXErrorIllegalArgument;
    *count = 0;
    id value;
    AXError status = attributeValue(element, attribute, &value);
    if (status != kAXErrorSuccess) return status;
    if ([value isKindOfClass:NSArray.class]) *count = [value count];
    else status = kAXErrorIllegalArgument;
    return status;
}

AXError AXUIElementCopyAttributeValues(AXUIElementRef element, CFStringRef attribute, CFIndex index,
                                       CFIndex maximum, CFArrayRef *values) {
    if (!values) return kAXErrorIllegalArgument;
    *values = NULL;
    if (index < 0 || maximum < 0) return kAXErrorIllegalArgument;
    id object;
    AXError status = attributeValue(element, attribute, &object);
    if (status != kAXErrorSuccess) return status;
    NSArray *array = object;
    if (![array isKindOfClass:NSArray.class] || (NSUInteger)index > array.count) return kAXErrorIllegalArgument;
    NSRange range = NSMakeRange(index, MIN((NSUInteger)maximum, array.count - index));
    *values = (CFArrayRef)[externalValue([array subarrayWithRange:range], element->pid, 0) retain];
    return *values ? kAXErrorSuccess : kAXErrorFailure;
}

AXError AXUIElementIsAttributeSettable(AXUIElementRef element, CFStringRef attribute, Boolean *settable) {
    if (!settable) return kAXErrorIllegalArgument;
    *settable = false;
    if (!attribute || CFGetTypeID(attribute) != CFStringGetTypeID()) return kAXErrorIllegalArgument;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    if (![providerAttributeNames(provider) containsObject:(id)attribute]) return kAXErrorAttributeUnsupported;
    if ([provider respondsToSelector:@selector(accessibilitySetValue:forAttribute:)] &&
        [provider respondsToSelector:@selector(accessibilityIsAttributeSettable:)])
        *settable = [(id<NSAccessibility>)provider accessibilityIsAttributeSettable:(id)attribute];
    return kAXErrorSuccess;
}

AXError AXUIElementSetAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef value) {
    if (!value) return kAXErrorIllegalArgument;
    Boolean settable;
    AXError status = AXUIElementIsAttributeSettable(element, attribute, &settable);
    if (status != kAXErrorSuccess) return status;
    if (!settable) return kAXErrorAttributeUnsupported;
    @try {
        [element->provider accessibilitySetValue:(id)value forAttribute:(id)attribute];
        return kAXErrorSuccess;
    } @catch (NSException *exception) {
        return [exception.name isEqual:NSInvalidArgumentException] ? kAXErrorIllegalArgument : kAXErrorCannotComplete;
    }
}

static id hitElement(id provider, NSPoint point, unsigned depth) {
    if (depth >= 128) return nil;
    BOOL application = [provider isKindOfClass:NSApplication.class];
    if (!application && (![provider respondsToSelector:@selector(accessibilityFrame)] ||
                         !NSPointInRect(point, [provider accessibilityFrame]))) return nil;
    if ([provider isKindOfClass:NSView.class] && [(NSView *)provider isHiddenOrHasHiddenAncestor]) return nil;
    NSArray *children = application ? [(NSApplication *)provider orderedWindows] :
        providerValue(provider, @"AXChildren");
    if ([children isKindOfClass:NSArray.class]) {
        NSEnumerator *order = application ? children.objectEnumerator : children.reverseObjectEnumerator;
        for (id child in order) {
            if ([child isKindOfClass:NSWindow.class] && ![(NSWindow *)child isVisible]) continue;
            id hit = hitElement(child, point, depth + 1);
            if (hit) return hit;
        }
    }
    if (!application && [provider respondsToSelector:@selector(isAccessibilityElement)] &&
        [(id<NSAccessibility>)provider isAccessibilityElement]) return provider;
    return nil;
}

AXError AXUIElementCopyElementAtPosition(AXUIElementRef element, float x, float y, AXUIElementRef *result) {
    if (!result) return kAXErrorIllegalArgument;
    *result = NULL;
    if (!isfinite(x) || !isfinite(y)) return kAXErrorIllegalArgument;
    id provider;
    AXError status = resolveProvider(element, &provider);
    if (status != kAXErrorSuccess) return status;
    id hit = hitElement(provider, NSMakePoint(x, screenTop() - y), 0);
    if (!hit) return kAXErrorNoValue;
    *result = createElement(element->pid, hit);
    return *result ? kAXErrorSuccess : kAXErrorFailure;
}
