/* SPDX-License-Identifier: MIT -- IOKit notification port, power source & child iterator compat. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <IOKit/IOKitLib.h>

void *IONotificationPortCreate(mach_port_t mainPort) {
    (void)mainPort;
    return calloc(1, 32);
}
int IORegistryEntryGetChildIterator(uint32_t entry, const char *plane, uint32_t *iterator) {
    (void)entry; (void)plane;
    if (iterator) *iterator = 0;
    return 0;
}
int IORegistryEntryGetChildEntry(uint32_t entry, const char *plane, uint32_t *child) {
    (void)entry; (void)plane;
    if (child) *child = 0;
    return -536870212; /* kIOReturnNoDevice */
}
int IOServiceAddMatchingNotification(void *notifyPort, const char *notificationType,
                                     CFDictionaryRef matching, void *callback, void *refCon,
                                     uint32_t *notification) {
    (void)notifyPort; (void)notificationType; (void)callback; (void)refCon;
    if (matching) CFRelease(matching); /* Apple convention: consumes one reference */
    if (notification) *notification = 0;
    return 0;
}
