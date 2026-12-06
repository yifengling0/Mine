/* SPDX-License-Identifier: MIT */
#import <CoreServices/CSIdentity.h>
#import <Foundation/Foundation.h>
#include <pwd.h>
#include <stdio.h>
#include <unistd.h>

#define CHECK(expression) do { \
    if (!(expression)) { \
        fprintf(stderr, "CSIdentity line %d: %s\n", __LINE__, #expression); \
        return 1; \
    } \
} while (0)

int main(void) {
    @autoreleasepool {
        const struct passwd *pw = getpwuid(getuid());
        CHECK(pw != NULL);
        gid_t gid = pw->pw_gid;
        NSString *login = [NSString stringWithUTF8String:pw->pw_name];
        CSIdentityAuthorityRef authority = CSGetLocalIdentityAuthority();
        CHECK(authority && authority == CSGetDefaultIdentityAuthority());
        CSIdentityQueryRef current = CSIdentityQueryCreateForCurrentUser(NULL);
        CHECK(current && CSIdentityQueryExecute(current, 0, NULL));
        CFArrayRef users = CSIdentityQueryCopyResults(current);
        CHECK(CFArrayGetCount(users) == 1);
        CSIdentityRef user = (CSIdentityRef)CFArrayGetValueAtIndex(users, 0);
        CHECK(CSIdentityGetPosixID(user) == getuid() && CSIdentityGetClass(user) == kCSIdentityClassUser);
        CHECK(CSIdentityGetAuthority(user) == authority);
        CHECK([login isEqual:(NSString *)CSIdentityGetPosixName(user)] && CSIdentityGetFullName(user));

        CFUUIDRef uuid = CSIdentityGetUUID(user);
        CHECK(uuid && CFGetTypeID(uuid) == CFUUIDGetTypeID());
        CSIdentityQueryRef byUUID = CSIdentityQueryCreateForUUID(NULL, uuid, authority);
        CHECK(byUUID && CSIdentityQueryExecute(byUUID, kCSIdentityQueryIncludeHiddenIdentities, NULL));
        CFArrayRef match = CSIdentityQueryCopyResults(byUUID);
        CHECK(CFArrayGetCount(match) == 1);
        CHECK(CFEqual(uuid, CSIdentityGetUUID((CSIdentityRef)CFArrayGetValueAtIndex(match, 0))));

        CSIdentityQueryRef byName = CSIdentityQueryCreateForName(NULL, (CFStringRef)login,
            kCSIdentityQueryStringEquals, kCSIdentityClassUser, authority);
        CHECK(byName && CSIdentityQueryExecute(byName, kCSIdentityQueryIncludeHiddenIdentities, NULL));
        NSArray *named = (NSArray *)CSIdentityQueryCopyResults(byName);
        CHECK([named containsObject:(id)user]);

        CSIdentityQueryRef byGroup = CSIdentityQueryCreateForPosixID(NULL, gid, kCSIdentityClassGroup, authority);
        CHECK(byGroup && CSIdentityQueryExecute(byGroup, kCSIdentityQueryIncludeHiddenIdentities, NULL));
        CFArrayRef groups = CSIdentityQueryCopyResults(byGroup);
        CHECK(CFArrayGetCount(groups) == 1);
        CSIdentityRef group = (CSIdentityRef)CFArrayGetValueAtIndex(groups, 0);
        CHECK(CSIdentityIsMemberOfGroup(user, group) && !CSIdentityIsMemberOfGroup(group, user));

        CFRelease(groups);
        CFRelease(byGroup);
        [named release];
        CFRelease(byName);
        CFRelease(match);
        CFRelease(byUUID);
        CFRelease(users);
        CFRelease(current);
        puts("CSIdentity local users, group membership and UUID lookups passed");
    }
    return 0;
}
