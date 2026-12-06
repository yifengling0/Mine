/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <sys/types.h>

CF_EXTERN_C_BEGIN
typedef struct __CSIdentity *CSIdentityRef;
typedef struct __CSIdentityAuthority *CSIdentityAuthorityRef;
typedef struct __CSIdentityQuery *CSIdentityQueryRef;
typedef CFIndex CSIdentityClass;
typedef CFIndex CSIdentityQueryStringComparisonMethod;
typedef CFOptionFlags CSIdentityQueryFlags;

enum { kCSIdentityClassUser = 1, kCSIdentityClassGroup = 2 };
enum { kCSIdentityQueryStringEquals = 1, kCSIdentityQueryStringBeginsWith = 2 };
enum { kCSIdentityQueryGenerateUpdateEvents = 1, kCSIdentityQueryIncludeHiddenIdentities = 2 };

CSIdentityAuthorityRef CSGetDefaultIdentityAuthority(void);
CSIdentityAuthorityRef CSGetLocalIdentityAuthority(void);
CSIdentityAuthorityRef CSIdentityGetAuthority(CSIdentityRef identity);
CSIdentityClass CSIdentityGetClass(CSIdentityRef identity);
CFUUIDRef CSIdentityGetUUID(CSIdentityRef identity);
CFStringRef CSIdentityGetFullName(CSIdentityRef identity);
CFStringRef CSIdentityGetPosixName(CSIdentityRef identity);
id_t CSIdentityGetPosixID(CSIdentityRef identity);
Boolean CSIdentityIsHidden(CSIdentityRef identity);
Boolean CSIdentityIsMemberOfGroup(CSIdentityRef identity, CSIdentityRef group);

CSIdentityQueryRef CSIdentityQueryCreate(CFAllocatorRef allocator, CSIdentityClass identityClass,
                                         CSIdentityAuthorityRef authority);
CSIdentityQueryRef CSIdentityQueryCreateForName(CFAllocatorRef allocator, CFStringRef name,
    CSIdentityQueryStringComparisonMethod comparison, CSIdentityClass identityClass, CSIdentityAuthorityRef authority);
CSIdentityQueryRef CSIdentityQueryCreateForPosixID(CFAllocatorRef allocator, id_t posixID,
    CSIdentityClass identityClass, CSIdentityAuthorityRef authority);
CSIdentityQueryRef CSIdentityQueryCreateForUUID(CFAllocatorRef allocator, CFUUIDRef uuid,
                                                CSIdentityAuthorityRef authority);
CSIdentityQueryRef CSIdentityQueryCreateForCurrentUser(CFAllocatorRef allocator);
Boolean CSIdentityQueryExecute(CSIdentityQueryRef query, CSIdentityQueryFlags flags, CFErrorRef *error);
CFArrayRef CSIdentityQueryCopyResults(CSIdentityQueryRef query);
CF_EXTERN_C_END
