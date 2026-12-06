/* SPDX-License-Identifier: MIT */
#import <CoreServices/CSIdentity.h>
#import <Foundation/Foundation.h>
#include <errno.h>
#include <grp.h>
#include <membership.h>
#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface MineCSIdentity : NSObject {
@public
    NSString *shortName;
    NSString *fullName;
    CFUUIDRef uuid;
    id_t posixID;
    gid_t primaryGroup;
    CSIdentityClass identityClass;
}
- (instancetype)initWithName:(const char *)name fullName:(const char *)displayName
                      number:(id_t)number group:(gid_t)group kind:(CSIdentityClass)kind;
- (BOOL)isHidden;
@end

@implementation MineCSIdentity
- (instancetype)initWithName:(const char *)name fullName:(const char *)displayName
                      number:(id_t)number group:(gid_t)group kind:(CSIdentityClass)kind {
    if (!(self = [super init])) return nil;
    shortName = name ? [[NSString alloc] initWithUTF8String:name] : nil;
    if (!shortName.length) {
        [self release];
        return nil;
    }
    if (displayName && *displayName)
        fullName = [[NSString alloc] initWithBytes:displayName length:strcspn(displayName, ",")
                                          encoding:NSUTF8StringEncoding];
    if (!fullName.length) {
        [fullName release];
        fullName = [shortName retain];
    }
    posixID = number;
    primaryGroup = group;
    identityClass = kind;
    uuid_t bytes;
    if (kind == kCSIdentityClassUser) mbr_uid_to_uuid(number, bytes);
    else mbr_gid_to_uuid(number, bytes);
    CFUUIDBytes uuidBytes;
    memcpy(&uuidBytes, bytes, sizeof(uuidBytes));
    uuid = CFUUIDCreateFromUUIDBytes(NULL, uuidBytes);
    return self;
}
- (BOOL)isHidden { return posixID < 500 || [shortName hasPrefix:@"_"]; }
- (BOOL)isEqual:(id)other {
    return other == self || ([other isKindOfClass:MineCSIdentity.class] &&
        identityClass == ((MineCSIdentity *)other)->identityClass &&
        posixID == ((MineCSIdentity *)other)->posixID);
}
- (NSUInteger)hash { return ((NSUInteger)posixID << 2) | identityClass; }
- (void)dealloc {
    if (uuid) CFRelease(uuid);
    [fullName release];
    [shortName release];
    [super dealloc];
}
@end

@interface MineCSIdentityQuery : NSObject {
@public
    CSIdentityClass identityClass;
    CSIdentityQueryStringComparisonMethod comparison;
    NSString *name;
    NSNumber *number;
    BOOL current;
    NSArray *results;
}
@end

@implementation MineCSIdentityQuery
- (void)dealloc {
    [name release];
    [number release];
    [results release];
    [super dealloc];
}
@end

CSIdentityAuthorityRef CSGetLocalIdentityAuthority(void) {
    return (CSIdentityAuthorityRef)CFSTR("/Local/Default");
}
CSIdentityAuthorityRef CSGetDefaultIdentityAuthority(void) { return CSGetLocalIdentityAuthority(); }

static MineCSIdentity *identityObject(CSIdentityRef identity) {
    return [(id)identity isKindOfClass:MineCSIdentity.class] ? (MineCSIdentity *)identity : nil;
}

CSIdentityAuthorityRef CSIdentityGetAuthority(CSIdentityRef identity) {
    return identityObject(identity) ? CSGetLocalIdentityAuthority() : NULL;
}
CSIdentityClass CSIdentityGetClass(CSIdentityRef identity) {
    MineCSIdentity *item = identityObject(identity);
    return item ? item->identityClass : 0;
}
CFUUIDRef CSIdentityGetUUID(CSIdentityRef identity) {
    MineCSIdentity *item = identityObject(identity);
    return item ? item->uuid : NULL;
}
CFStringRef CSIdentityGetFullName(CSIdentityRef identity) {
    MineCSIdentity *item = identityObject(identity);
    return item ? (CFStringRef)item->fullName : NULL;
}
CFStringRef CSIdentityGetPosixName(CSIdentityRef identity) {
    MineCSIdentity *item = identityObject(identity);
    return item ? (CFStringRef)item->shortName : NULL;
}
id_t CSIdentityGetPosixID(CSIdentityRef identity) {
    MineCSIdentity *item = identityObject(identity);
    return item ? item->posixID : (id_t)-1;
}
Boolean CSIdentityIsHidden(CSIdentityRef identity) { return [identityObject(identity) isHidden]; }
Boolean CSIdentityIsMemberOfGroup(CSIdentityRef identity, CSIdentityRef group) {
    MineCSIdentity *user = identityObject(identity);
    MineCSIdentity *target = identityObject(group);
    if (!user || user->identityClass != kCSIdentityClassUser ||
        !target || target->identityClass != kCSIdentityClassGroup) return false;
    if (user->primaryGroup == target->posixID) return true;
    int localGroups[16];
    int *groups = localGroups;
    int count = sizeof(localGroups) / sizeof(localGroups[0]);
    int status = getgrouplist(user->shortName.UTF8String, user->primaryGroup, groups, &count);
    if (status < 0 && count > (int)(sizeof(localGroups) / sizeof(localGroups[0]))) {
        groups = calloc(count, sizeof(*groups));
        if (!groups) return false;
        status = getgrouplist(user->shortName.UTF8String, user->primaryGroup, groups, &count);
    }
    BOOL member = NO;
    for (int i = 0; status >= 0 && i < count; ++i) {
        if ((gid_t)groups[i] != target->posixID) continue;
        member = YES;
        break;
    }
    if (groups != localGroups) free(groups);
    return member;
}

static MineCSIdentityQuery *createQuery(CFAllocatorRef allocator, CSIdentityClass kind,
                                       CSIdentityAuthorityRef authority) {
    (void)allocator;
    if (kind != kCSIdentityClassUser && kind != kCSIdentityClassGroup) return nil;
    if (authority && authority != CSGetLocalIdentityAuthority()) return nil;
    MineCSIdentityQuery *query = [MineCSIdentityQuery new];
    query->identityClass = kind;
    return query;
}

CSIdentityQueryRef CSIdentityQueryCreate(CFAllocatorRef allocator, CSIdentityClass kind,
                                         CSIdentityAuthorityRef authority) {
    return (CSIdentityQueryRef)createQuery(allocator, kind, authority);
}
CSIdentityQueryRef CSIdentityQueryCreateForName(CFAllocatorRef allocator, CFStringRef name,
    CSIdentityQueryStringComparisonMethod comparison, CSIdentityClass kind, CSIdentityAuthorityRef authority) {
    if (![(id)name isKindOfClass:NSString.class] || ![(NSString *)name length] ||
        (comparison != kCSIdentityQueryStringEquals && comparison != kCSIdentityQueryStringBeginsWith))
        return NULL;
    MineCSIdentityQuery *query = createQuery(allocator, kind, authority);
    if (query) {
        query->name = [(NSString *)name copy];
        query->comparison = comparison;
    }
    return (CSIdentityQueryRef)query;
}
CSIdentityQueryRef CSIdentityQueryCreateForPosixID(CFAllocatorRef allocator, id_t posixID,
    CSIdentityClass kind, CSIdentityAuthorityRef authority) {
    MineCSIdentityQuery *query = createQuery(allocator, kind, authority);
    if (query) query->number = [@(posixID) retain];
    return (CSIdentityQueryRef)query;
}
CSIdentityQueryRef CSIdentityQueryCreateForUUID(CFAllocatorRef allocator, CFUUIDRef uuid,
                                                CSIdentityAuthorityRef authority) {
    if (!uuid || CFGetTypeID(uuid) != CFUUIDGetTypeID()) return NULL;
    CFUUIDBytes value = CFUUIDGetUUIDBytes(uuid);
    uuid_t bytes;
    memcpy(bytes, &value, sizeof(bytes));
    id_t number;
    int kind;
    if (mbr_uuid_to_id(bytes, &number, &kind)) return NULL;
    return CSIdentityQueryCreateForPosixID(allocator, number,
        kind == ID_TYPE_UID ? kCSIdentityClassUser : kCSIdentityClassGroup, authority);
}
CSIdentityQueryRef CSIdentityQueryCreateForCurrentUser(CFAllocatorRef allocator) {
    MineCSIdentityQuery *query = createQuery(allocator, kCSIdentityClassUser, NULL);
    if (query) {
        query->number = [@(getuid()) retain];
        query->current = YES;
    }
    return (CSIdentityQueryRef)query;
}

static void addMatch(MineCSIdentityQuery *query, NSMutableArray *matches, MineCSIdentity *identity,
                     BOOL includeHidden) {
    if (!identity) return;
    if (includeHidden || !identity.isHidden) {
        NSString *needle = query->name;
        BOOL matchesName = !needle;
        if (needle && query->comparison == kCSIdentityQueryStringEquals) {
            matchesName = [identity->shortName caseInsensitiveCompare:needle] == NSOrderedSame ||
                          [identity->fullName caseInsensitiveCompare:needle] == NSOrderedSame;
        } else if (needle) {
            NSStringCompareOptions options = NSCaseInsensitiveSearch | NSAnchoredSearch;
            matchesName = [identity->shortName rangeOfString:needle options:options].location != NSNotFound ||
                          [identity->fullName rangeOfString:needle options:options].location != NSNotFound;
        }
        if (matchesName && ![matches containsObject:identity]) [matches addObject:identity];
    }
    [identity release];
}

static MineCSIdentity *userIdentity(const struct passwd *user) {
    return user ? [[MineCSIdentity alloc] initWithName:user->pw_name fullName:user->pw_gecos
        number:user->pw_uid group:user->pw_gid kind:kCSIdentityClassUser] : nil;
}
static MineCSIdentity *groupIdentity(const struct group *group) {
    return group ? [[MineCSIdentity alloc] initWithName:group->gr_name fullName:NULL
        number:group->gr_gid group:group->gr_gid kind:kCSIdentityClassGroup] : nil;
}

Boolean CSIdentityQueryExecute(CSIdentityQueryRef reference, CSIdentityQueryFlags flags, CFErrorRef *error) {
    if (error) *error = NULL;
    MineCSIdentityQuery *query = (MineCSIdentityQuery *)reference;
    if (![query isKindOfClass:MineCSIdentityQuery.class] ||
        (flags & ~(kCSIdentityQueryGenerateUpdateEvents | kCSIdentityQueryIncludeHiddenIdentities))) {
        if (error) *error = CFErrorCreate(NULL, (CFStringRef)NSPOSIXErrorDomain, EINVAL, NULL);
        return false;
    }
    BOOL includeHidden = query->current || (flags & kCSIdentityQueryIncludeHiddenIdentities);
    NSMutableArray *matches = [NSMutableArray array];
    @synchronized (MineCSIdentityQuery.class) {
        if (query->identityClass == kCSIdentityClassUser) {
            if (query->number) {
                addMatch(query, matches, userIdentity(getpwuid(query->number.unsignedIntValue)), includeHidden);
            } else {
                setpwent();
                @try {
                    for (struct passwd *entry; (entry = getpwent());)
                        addMatch(query, matches, userIdentity(entry), includeHidden);
                } @finally {
                    endpwent();
                }
            }
        } else if (query->number) {
            addMatch(query, matches, groupIdentity(getgrgid(query->number.unsignedIntValue)), includeHidden);
        } else {
            setgrent();
            @try {
                for (struct group *entry; (entry = getgrent());)
                    addMatch(query, matches, groupIdentity(entry), includeHidden);
            } @finally {
                endgrent();
            }
        }
    }
    @synchronized (query) {
        [query->results release];
        query->results = [matches copy];
    }
    return true;
}
CFArrayRef CSIdentityQueryCopyResults(CSIdentityQueryRef reference) {
    MineCSIdentityQuery *query = (MineCSIdentityQuery *)reference;
    if (![query isKindOfClass:MineCSIdentityQuery.class]) return NULL;
    @synchronized (query) {
        return (CFArrayRef)(query->results ? [query->results retain] : [NSArray new]);
    }
}
