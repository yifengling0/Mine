/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>

SInt32 CFUserNotificationDisplayAlert(CFTimeInterval timeout, CFOptionFlags flags,
    CFURLRef icon, CFURLRef sound, CFURLRef localization, CFStringRef header, CFStringRef message,
    CFStringRef defaultTitle, CFStringRef alternateTitle, CFStringRef otherTitle, CFOptionFlags *response) {
    (void)sound; // Reserved by the public API.
    if (response) *response = kCFUserNotificationCancelResponse;
    if (!isfinite(timeout) || timeout < 0 || !header || CFGetTypeID(header) != CFStringGetTypeID() ||
        (icon && (CFGetTypeID(icon) != CFURLGetTypeID() || ![(NSURL *)icon isFileURL])) ||
        (localization && (CFGetTypeID(localization) != CFURLGetTypeID() || ![(NSURL *)localization isFileURL])))
        return -50;
    CFStringRef strings[] = {message, defaultTitle, alternateTitle, otherTitle};
    for (size_t i = 0; i < sizeof(strings) / sizeof(strings[0]); ++i)
        if (strings[i] && CFGetTypeID(strings[i]) != CFStringGetTypeID()) return -50;
    typedef SInt32 (*Alert)(CFTimeInterval, CFOptionFlags, NSURL *, NSURL *, NSString *, NSString *,
                            NSString *, NSString *, NSString *, CFOptionFlags *);
    Alert display = (Alert)dlsym(RTLD_DEFAULT, "mine_appkit_display_user_alert");
    if (!display) {
        void *appKit = dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
                              RTLD_LAZY | RTLD_LOCAL);
        if (appKit) display = (Alert)dlsym(appKit, "mine_appkit_display_user_alert");
    }
    return display ? display(timeout, flags, (id)icon, (id)localization, (id)header, (id)message,
                             (id)defaultTitle, (id)alternateTitle, (id)otherTitle, response) : -4;
}
CFStringRef const kCFUserNotificationAlertHeaderKey = CFSTR("AlertHeader");
CFStringRef const kCFUserNotificationAlertMessageKey = CFSTR("AlertMessage");
CFStringRef const kCFUserNotificationOtherButtonTitleKey = CFSTR("OtherButtonTitle");
CFStringRef const kCFUserNotificationTextFieldTitlesKey = CFSTR("TextFieldTitles");
CFStringRef const kCFUserNotificationTextFieldValuesKey = CFSTR("TextFieldValues");

@interface MineCFUserNotification : NSObject {
@public NSDictionary *dict; CFOptionFlags flags; CFTimeInterval timeout; CFOptionFlags response;
}
@end
@implementation MineCFUserNotification
- (void)dealloc { [dict release]; [super dealloc]; }
@end

void *CFUserNotificationCreate(CFAllocatorRef allocator, CFTimeInterval timeout, CFOptionFlags flags,
                               SInt32 *error, CFDictionaryRef dictionary) {
    (void)allocator;
    if (error) *error = 0;
    MineCFUserNotification *n = [MineCFUserNotification new];
    n->dict = [(NSDictionary *)dictionary copy];
    n->flags = flags;
    n->timeout = timeout;
    n->response = kCFUserNotificationCancelResponse;
    return (void *)n;
}
SInt32 CFUserNotificationReceiveResponse(void *userNotification, CFTimeInterval timeout, CFOptionFlags *responseFlags) {
    MineCFUserNotification *n = (MineCFUserNotification *)userNotification;
    if (!n) return -50;
    CFOptionFlags resp = kCFUserNotificationCancelResponse;
    SInt32 rc = CFUserNotificationDisplayAlert(timeout > 0 ? timeout : n->timeout, n->flags, NULL, NULL, NULL,
        (CFStringRef)n->dict[(id)kCFUserNotificationAlertHeaderKey] ?: CFSTR("Notice"),
        (CFStringRef)n->dict[(id)kCFUserNotificationAlertMessageKey],
        (CFStringRef)n->dict[@"DefaultButtonTitle"],
        (CFStringRef)n->dict[@"AlternateButtonTitle"],
        (CFStringRef)n->dict[(id)kCFUserNotificationOtherButtonTitleKey],
        &resp);
    n->response = resp;
    if (responseFlags) *responseFlags = resp;
    return rc;
}
CFStringRef CFUserNotificationGetResponseValue(void *userNotification, CFStringRef key, CFIndex idx) {
    (void)userNotification; (void)key; (void)idx;
    return NULL;
}
