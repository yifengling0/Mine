/* SPDX-License-Identifier: MIT -- public per-user launch job entry points. */
#import <ServiceManagement/ServiceManagement.h>
#import <mine/launch_jobs.h>
#include <errno.h>

const CFStringRef kSMDomainUserLaunchd = (CFStringRef)@"kSMDomainUserLaunchd";
const CFStringRef kSMDomainSystemLaunchd = (CFStringRef)@"kSMDomainSystemLaunchd";

static int domainStatus(CFStringRef domain) {
    if ([(id)domain isEqual:(id)kSMDomainUserLaunchd]) return 0;
    return [(id)domain isEqual:(id)kSMDomainSystemLaunchd] ? EACCES : EINVAL;
}

static Boolean complete(BOOL ok, NSError *error, CFErrorRef *output) {
    if (output) *output = ok ? NULL : (CFErrorRef)[error retain];
    return ok;
}

Boolean SMJobSubmit(CFStringRef domain, CFDictionaryRef job, AuthorizationRef auth, CFErrorRef *output) {
    (void)auth;
    @autoreleasepool {
        int status = domainStatus(domain);
        NSError *error = nil;
        BOOL ok = NO;
        if (status) error = [NSError errorWithDomain:NSPOSIXErrorDomain code:status userInfo:nil];
        else ok = mineLaunchJobSubmit((NSDictionary *)job, &error);
        return complete(ok, error, output);
    }
}

Boolean SMJobRemove(CFStringRef domain, CFStringRef label, AuthorizationRef auth, Boolean wait, CFErrorRef *output) {
    (void)auth;
    @autoreleasepool {
        int status = domainStatus(domain);
        NSError *error = nil;
        BOOL ok = NO;
        if (status) error = [NSError errorWithDomain:NSPOSIXErrorDomain code:status userInfo:nil];
        else ok = mineLaunchJobRemove((NSString *)label, wait, &error);
        return complete(ok, error, output);
    }
}

CFDictionaryRef SMJobCopyDictionary(CFStringRef domain, CFStringRef label) {
    @autoreleasepool {
        return domainStatus(domain) ? NULL : mineLaunchJobCopyDictionary((NSString *)label);
    }
}

CFArrayRef SMCopyAllJobDictionaries(CFStringRef domain) {
    @autoreleasepool {
        return domainStatus(domain) ? NULL : mineLaunchJobCopyAllDictionaries();
    }
}
