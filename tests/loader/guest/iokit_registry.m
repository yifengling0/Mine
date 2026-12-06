/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOCFPlugIn.h>
#include <string.h>
int main(void) {
    @autoreleasepool {
        io_iterator_t iterator=17;
        CHECK(IOServiceGetMatchingServices(kIOMasterPortDefault,NULL,&iterator)==kIOReturnBadArgument && !iterator);
        __weak id weak=nil;
        @autoreleasepool {
            id dictionary=(id)IOServiceMatching("MineNotRegistered");weak=dictionary;
            CHECK(IOServiceGetMatchingServices(kIOMasterPortDefault,(CFDictionaryRef)dictionary,&iterator)==KERN_SUCCESS && iterator);
        }
        CHECK(!weak && !IOIteratorNext(iterator));
        mach_port_type_t type=0;mach_port_urefs_t refs=0;
        CHECK(mach_port_type(mach_task_self(),iterator,&type)==0 && type==MACH_PORT_TYPE_SEND);
        CHECK(IOObjectRetain(iterator)==0 && mach_port_get_refs(mach_task_self(),iterator,MACH_PORT_RIGHT_SEND,&refs)==0 && refs==2);
        CHECK(mach_port_get_refs(mach_task_self(),iterator,MACH_PORT_RIGHT_RECEIVE,&refs)==0 && !refs);
        io_name_t name;CHECK(IOObjectGetClass(iterator,name)==0 && !strcmp(name,"IOUserIterator"));
        CHECK(IOObjectRelease(iterator)==0 && IOObjectRelease(iterator)==0);
        CHECK(mach_port_type(mach_task_self(),iterator,&type)==KERN_INVALID_NAME && !IOIteratorNext(iterator));
        io_registry_entry_t root = IORegistryGetRootEntry(kIOMainPortDefault);
        uint32_t busy = 1;
        mach_timespec_t invalidTimeout = {0, 1000000000};
        CHECK(!IOKitGetBusyState(kIOMainPortDefault, &busy) && !busy);
        CHECK(!IOKitWaitQuiet(kIOMainPortDefault, NULL));
        CHECK(IOKitWaitQuiet(kIOMainPortDefault, &invalidTimeout) == kIOReturnBadArgument);
        CHECK(IOServiceAuthorize(IO_OBJECT_NULL, 0) == kIOReturnNoDevice);
        if ([NSFileManager.defaultManager fileExistsAtPath:@"/sys/devices"]) {
            CHECK(root && IOObjectConformsTo(root, "IORegistryEntry"));
            CHECK(!IOServiceGetBusyState(root, &busy) && !busy && !IOServiceWaitQuiet(root, NULL));
            CHECK(IOServiceAuthorize(root, kIOServiceInteractionAllowed) == kIOReturnNotPrivileged);
            CFUUIDRef uuid = CFUUIDCreate(kCFAllocatorDefault);
            CHECK(uuid);
            IOCFPlugInInterface **plugin = (IOCFPlugInInterface **)&busy;
            SInt32 score = 1;
            CHECK(IOCreatePlugInInterfaceForService(root, uuid, uuid, &plugin, &score) ==
                kIOReturnUnsupported && !plugin && !score);
            CFRelease(uuid);
            io_string_t path;
            CHECK(!IORegistryEntryGetPath(root, "IOService", path) && !strcmp(path, "IOService:/"));
            io_registry_entry_t roundtrip = IORegistryEntryFromPath(kIOMainPortDefault, path);
            uint64_t before, after;
            CHECK(roundtrip && !IORegistryEntryGetRegistryEntryID(root, &before));
            CHECK(!IORegistryEntryGetRegistryEntryID(roundtrip, &after) && before == after);
            CHECK(IORegistryEntryGetPath(root, "Unsupported", path) == kIOReturnUnsupported && !path[0]);
            CHECK(!IOObjectRelease(roundtrip) && !IOObjectRelease(root));
        }
        CFDictionaryRef unsupported=(CFDictionaryRef)[[NSDictionary alloc] initWithObjectsAndKeys:@1,@"unsupported",nil];
        CHECK(IOServiceGetMatchingServices(kIOMasterPortDefault,unsupported,&iterator)==kIOReturnUnsupported && !iterator);
        CHECK(!IOServiceGetMatchingService(kIOMasterPortDefault,IOServiceMatching("MineNotRegistered")));
        CHECK(IOServiceGetMatchingServices(kIOMasterPortDefault,IOServiceMatching("IOMedia"),&iterator)==0);
        NSUInteger count=0;io_service_t first=IO_OBJECT_NULL;
        for(io_service_t service;(service=IOIteratorNext(iterator));){
            ++count;CHECK(IOObjectConformsTo(service,"IOMedia") && IOObjectConformsTo(service,"IOService") && !IOObjectConformsTo(service,"Unrelated"));
            CHECK(IOObjectGetClass(service,name)==0 && (!strcmp(name,"IOMedia") || !strcmp(name,"IOCDMedia")));
            if(!first)first=service;else CHECK(IOObjectRelease(service)==0);
        }
        CHECK(IOObjectRelease(iterator)==0);
        NSUInteger sysfs=[NSFileManager.defaultManager contentsOfDirectoryAtPath:@"/sys/class/block" error:NULL].count;
        CHECK((!sysfs || count) && count<=sysfs);
        if(first){
            io_string_t path;
            CHECK(!IORegistryEntryGetPath(first, "IOService", path));
            io_registry_entry_t fromPath = IORegistryEntryFromPath(kIOMainPortDefault, path);
            uint64_t registryID, resolvedID;
            CHECK(fromPath && !IORegistryEntryGetRegistryEntryID(first, &registryID));
            CHECK(!IORegistryEntryGetRegistryEntryID(fromPath, &resolvedID) && registryID == resolvedID);
            CHECK(!IOObjectRelease(fromPath));
            NSString *bsd=(id)IORegistryEntryCreateCFProperty(first,(CFStringRef)@"BSD Name",NULL,0);CHECK(bsd.length);
            NSNumber *size=(id)IORegistryEntryCreateCFProperty(first,(CFStringRef)@"Size",NULL,0);
            NSString *source=[@"/sys/class/block" stringByAppendingPathComponent:bsd];
            NSString *sectors=[NSString stringWithContentsOfFile:[source stringByAppendingPathComponent:@"size"] encoding:NSUTF8StringEncoding error:NULL];
            CHECK(size && size.unsignedLongLongValue==sectors.longLongValue*512ULL);
            NSNumber *whole=(id)IORegistryEntryCreateCFProperty(first,(CFStringRef)@"Whole",kCFAllocatorSystemDefault,0);
            CHECK(whole.boolValue==![NSFileManager.defaultManager fileExistsAtPath:[source stringByAppendingPathComponent:@"partition"]]);
            CHECK(!IORegistryEntryCreateCFProperty(first,(CFStringRef)@"Missing",NULL,0));
            io_service_t again=IOServiceGetMatchingService(kIOMasterPortDefault,IOBSDNameMatching(kIOMasterPortDefault,0,bsd.UTF8String));CHECK(again);
            CHECK(IOObjectRelease(again)==0);
            io_connect_t connection=17;CHECK(IOServiceOpen(first,mach_task_self(),0,&connection)==kIOReturnUnsupported && !connection);
            [size release];[whole release];[bsd release];CHECK(IOObjectRelease(first)==0);
            CHECK(IOObjectGetClass(first,name)==KERN_INVALID_NAME);
        }
    }
    puts("iokit-registry:live sysfs matches properties iterator ownership Mach rights and unsupported clients");return 0;
}
