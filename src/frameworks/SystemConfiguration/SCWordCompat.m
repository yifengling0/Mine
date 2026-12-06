/* SPDX-License-Identifier: MIT -- SystemConfiguration keys & dispatch queue compat. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>

const CFStringRef kSCDynamicStorePropNetPrimaryInterface = CFSTR("PrimaryInterface");
const CFStringRef kSCEntNetLink = CFSTR("Link");

CFStringRef SCDynamicStoreKeyCreate(CFAllocatorRef alloc, CFStringRef fmt, ...) {
    (void)alloc;
    if (!fmt) return NULL;
    va_list args;
    va_start(args, fmt);
    NSString *res = [[NSString alloc] initWithFormat:(NSString *)fmt arguments:args];
    va_end(args);
    return (CFStringRef)res;
}

CFStringRef SCDynamicStoreKeyCreateNetworkInterfaceEntity(CFAllocatorRef alloc, CFStringRef domain,
                                                          CFStringRef ifname, CFStringRef entity) {
    (void)alloc;
    NSString *d = domain ? (NSString *)domain : @"State:";
    NSString *i = ifname ? (NSString *)ifname : @"en0";
    if (entity) {
        return (CFStringRef)[[NSString alloc] initWithFormat:@"%@/Network/Interface/%@/%@", d, i, (NSString *)entity];
    }
    return (CFStringRef)[[NSString alloc] initWithFormat:@"%@/Network/Interface/%@", d, i];
}

Boolean SCDynamicStoreSetDispatchQueue(void *store, dispatch_queue_t queue) {
    (void)store; (void)queue;
    return 1;
}
