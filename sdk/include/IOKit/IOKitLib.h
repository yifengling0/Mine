/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <mach/clock_types.h>
#include <IOKit/IOReturn.h>
typedef mach_port_t io_object_t,io_service_t,io_iterator_t,io_registry_entry_t,io_connect_t;
typedef char io_name_t[128];
typedef char io_string_t[512];
typedef uint32_t IOOptionBits;
typedef struct IONotificationPort *IONotificationPortRef;
typedef void (*IOServiceInterestCallback)(void *, io_service_t, uint32_t, void *);
#define IO_OBJECT_NULL MACH_PORT_NULL
enum { kIORegistryIterateRecursively=0x00000001, kIORegistryIterateParents=0x00000002 };
#ifdef __cplusplus
extern "C" {
#endif
extern const mach_port_t kIOMasterPortDefault;
extern const mach_port_t kIOMainPortDefault;
kern_return_t IOMainPort(mach_port_t, mach_port_t *);
kern_return_t IOMasterPort(mach_port_t, mach_port_t *);
CFMutableDictionaryRef IOServiceMatching(const char *className);
CFMutableDictionaryRef IOBSDNameMatching(mach_port_t port, uint32_t options, const char *name);
CFMutableDictionaryRef IORegistryEntryIDMatching(uint64_t entryID);
io_service_t IOServiceGetMatchingService(mach_port_t,CFDictionaryRef matching);
kern_return_t IOServiceGetMatchingServices(mach_port_t,CFDictionaryRef matching,io_iterator_t *);
io_object_t IOIteratorNext(io_iterator_t);
boolean_t IOIteratorIsValid(io_iterator_t);
kern_return_t IOObjectRetain(io_object_t);
kern_return_t IOObjectRelease(io_object_t);
boolean_t IOObjectConformsTo(io_object_t,const char *className);
kern_return_t IOObjectGetClass(io_object_t,io_name_t);
CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t,CFStringRef,CFAllocatorRef,uint32_t options);
kern_return_t IORegistryEntryCreateCFProperties(io_registry_entry_t,CFMutableDictionaryRef *,CFAllocatorRef,IOOptionBits options);
CFTypeRef IORegistryEntrySearchCFProperty(io_registry_entry_t,const io_name_t plane,CFStringRef,CFAllocatorRef,IOOptionBits options);
kern_return_t IORegistryEntryGetParentEntry(io_registry_entry_t, const io_name_t plane, io_registry_entry_t *);
kern_return_t IORegistryEntryGetName(io_registry_entry_t, io_name_t);
kern_return_t IORegistryEntryGetNameInPlane(io_registry_entry_t, const io_name_t plane, io_name_t);
kern_return_t IORegistryEntryGetRegistryEntryID(io_registry_entry_t, uint64_t *entryID);
io_registry_entry_t IORegistryGetRootEntry(mach_port_t);
kern_return_t IORegistryEntryGetPath(io_registry_entry_t, const io_name_t plane, io_string_t);
kern_return_t IORegistryCreateIterator(mach_port_t, const io_name_t plane, IOOptionBits options, io_iterator_t *);
kern_return_t IOServiceOpen(io_service_t,task_t,uint32_t type,io_connect_t *);
kern_return_t IOServiceClose(io_connect_t);
enum { kIOServiceInteractionAllowed = 1 };
kern_return_t IOServiceAuthorize(io_service_t, uint32_t options);
kern_return_t IOServiceGetBusyState(io_service_t, uint32_t *);
kern_return_t IOServiceWaitQuiet(io_service_t, mach_timespec_t *);
kern_return_t IOKitGetBusyState(mach_port_t, uint32_t *);
kern_return_t IOKitWaitQuiet(mach_port_t, mach_timespec_t *);
io_registry_entry_t IORegistryEntryFromPath(mach_port_t, const io_string_t);
kern_return_t IOConnectCallMethod(mach_port_t, uint32_t, const uint64_t *, uint32_t, const void *, size_t, uint64_t *, uint32_t *, void *, size_t *);
kern_return_t IOConnectCallStructMethod(mach_port_t, uint32_t, const void *, size_t, void *, size_t *);
CFRunLoopSourceRef IONotificationPortGetRunLoopSource(IONotificationPortRef);
void IONotificationPortDestroy(IONotificationPortRef);
#ifdef __cplusplus
}
#endif
