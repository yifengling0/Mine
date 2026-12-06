/* SPDX-License-Identifier: MIT -- process-local opaque type IDs for actual bridged object families. */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdlib.h>
extern char mineCFCustomAllocatorClass __asm__("_OBJC_CLASS_$_MineCFCustomAllocator");
extern CFAllocatorRef mineCFBagGetAllocator(CFBagRef);
@interface NSNumber (MineBooleanKind)
- (BOOL)mineIsBoolean;
@end
static CFTypeID booleanType(void) { return (CFTypeID)object_getClass((id)kCFBooleanTrue); }
CFTypeID CFBooleanGetTypeID(void) { return booleanType(); }
CFTypeID CFArrayGetTypeID(void) { return (CFTypeID)NSArray.class; }
CFTypeID CFStringGetTypeID(void) { return (CFTypeID)NSString.class; }
CFTypeID CFNumberGetTypeID(void) { return (CFTypeID)NSNumber.class; }
CFTypeID CFDataGetTypeID(void) { return (CFTypeID)NSData.class; }
CFTypeID CFDictionaryGetTypeID(void) { return (CFTypeID)NSDictionary.class; }
CFTypeID CFSetGetTypeID(void) { return (CFTypeID)NSSet.class; }
CFTypeID CFErrorGetTypeID(void) { return (CFTypeID)NSError.class; }
CFTypeID CFNullGetTypeID(void) { return (CFTypeID)NSNull.class; }
CFTypeID CFURLGetTypeID(void) { return (CFTypeID)NSURL.class; }
CFTypeID CFUUIDGetTypeID(void) { return (CFTypeID)NSUUID.class; }
CFTypeID CFGetTypeID(CFTypeRef value) {
    if(!value)return 0;
    id object=(id)value;
    if(value==(CFTypeRef)kCFBooleanTrue || value==(CFTypeRef)kCFBooleanFalse ||
       ([object respondsToSelector:@selector(mineIsBoolean)] && [object mineIsBoolean]))return booleanType();
    Class cls = object_getClass(object);
    if (cls == (Class)&mineCFCustomAllocatorClass) return CFAllocatorGetTypeID();
    // A CF/NS family has one ID even for mutable variants and private storage subclasses.
    Class types[]={NSString.class,NSArray.class,NSDictionary.class,NSData.class,NSNumber.class,
                   NSDate.class,NSLocale.class,NSTimeZone.class,NSCalendar.class,NSSet.class,
                   NSCharacterSet.class,NSFileSecurity.class,NSError.class,NSNull.class,NSURL.class,NSUUID.class,
                   NSTimer.class,NSAttributedString.class};
    for(unsigned i=0;i<sizeof(types)/sizeof(types[0]);++i)
        if([object isKindOfClass:types[i]])return (CFTypeID)types[i];
    Class surface = objc_lookUpClass("IOSurface");
    if (surface && [object isKindOfClass:surface]) return (CFTypeID)surface;
    return (CFTypeID)cls;
}
CFAllocatorRef CFGetAllocator(CFTypeRef value) {
    if (value && (CFTypeID)object_getClass((id)value) == CFBagGetTypeID())
        return mineCFBagGetAllocator((CFBagRef)value);
    return value ? CFAllocatorGetDefault() : NULL;
}
CFStringRef CFCopyTypeIDDescription(CFTypeID type) {
    if (!type) return NULL;
    struct { CFTypeID type; NSString *name; } names[] = {
        {CFArrayGetTypeID(),@"CFArray"},{CFBagGetTypeID(),@"CFBag"},{CFBooleanGetTypeID(),@"CFBoolean"},
        {CFStringGetTypeID(),@"CFString"},{CFNumberGetTypeID(),@"CFNumber"},{CFDataGetTypeID(),@"CFData"},
        {CFDictionaryGetTypeID(),@"CFDictionary"},{CFSetGetTypeID(),@"CFSet"},{CFErrorGetTypeID(),@"CFError"},
        {CFNullGetTypeID(),@"CFNull"},{CFURLGetTypeID(),@"CFURL"},{CFUUIDGetTypeID(),@"CFUUID"},
        {CFAllocatorGetTypeID(),@"CFAllocator"},{CFDateGetTypeID(),@"CFDate"},{CFLocaleGetTypeID(),@"CFLocale"},
        {CFTimeZoneGetTypeID(),@"CFTimeZone"},{CFCalendarGetTypeID(),@"CFCalendar"},
        {CFCharacterSetGetTypeID(),@"CFCharacterSet"},{CFRunLoopTimerGetTypeID(),@"CFRunLoopTimer"},
        {CFAttributedStringGetTypeID(),@"CFAttributedString"},{CFFileSecurityGetTypeID(),@"CFFileSecurity"},
        {CFMachPortGetTypeID(),@"CFMachPort"},{CFFileDescriptorGetTypeID(),@"CFFileDescriptor"},
        {CFMessagePortGetTypeID(),@"CFMessagePort"}
    };
    for (unsigned index=0; index<sizeof(names)/sizeof(names[0]); ++index)
        if (names[index].type == type) return (CFStringRef)[names[index].name copy];
    unsigned count = 0;
    Class *classes = objc_copyClassList(&count);
    NSString *name = nil;
    for (unsigned index=0; index<count; ++index) if ((CFTypeID)classes[index] == type) {
        name = [NSStringFromClass(classes[index]) copy]; break;
    }
    free(classes);
    return (CFStringRef)name;
}
