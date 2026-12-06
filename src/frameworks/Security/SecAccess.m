/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Security/SecAccess.h>
#include <string.h>

#define AUTHORIZATION(name) const CFStringRef kSecACLAuthorization##name = CFSTR("ACLAuthorization" #name)
AUTHORIZATION(Any);
AUTHORIZATION(ChangeACL);
AUTHORIZATION(Encrypt);
AUTHORIZATION(Decrypt);
AUTHORIZATION(Sign);
AUTHORIZATION(MAC);
AUTHORIZATION(Derive);
AUTHORIZATION(ExportClear);
AUTHORIZATION(ExportWrapped);
#undef AUTHORIZATION

@interface MineTrustedApplication : NSObject {
@public
    NSString *label;
    SecRequirementRef requirement;
}
@end

@implementation MineTrustedApplication
- (void)dealloc {
    [label release];
    if (requirement) CFRelease(requirement);
    [super dealloc];
}
@end

@interface MineACL : NSObject {
@public
    NSArray *applications;
    NSString *descriptionText;
    NSArray *authorizations;
    SecKeychainPromptSelector prompt;
}
@end

@implementation MineACL
- (void)dealloc {
    [applications release];
    [descriptionText release];
    [authorizations release];
    [super dealloc];
}
@end

@interface MineAccess : NSObject {
@public
    NSArray *entries;
}
@end

@implementation MineAccess
- (void)dealloc {
    [entries release];
    [super dealloc];
}
@end

CFTypeID SecTrustedApplicationGetTypeID(void) { return (CFTypeID)MineTrustedApplication.class; }
CFTypeID SecACLGetTypeID(void) { return (CFTypeID)MineACL.class; }
CFTypeID SecAccessGetTypeID(void) { return (CFTypeID)MineAccess.class; }

static NSString *fileString(const char *path) {
    return [NSFileManager.defaultManager stringWithFileSystemRepresentation:path length:strlen(path)];
}

static OSStatus makeApplication(NSString *name, SecRequirementRef requirement, SecTrustedApplicationRef *result) {
    if (!name) return errSecParam;
    MineTrustedApplication *application = [MineTrustedApplication new];
    if (!application) return errSecAllocate;
    application->label = [name copy];
    application->requirement = requirement ? (SecRequirementRef)CFRetain(requirement) : NULL;
    *result = (SecTrustedApplicationRef)application;
    return errSecSuccess;
}

OSStatus SecTrustedApplicationCreateFromPath(const char *path, SecTrustedApplicationRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    @autoreleasepool {
        NSString *name = path ? fileString(path) : NSBundle.mainBundle.executablePath;
        if (!name.length) return errSecParam;
        SecStaticCodeRef code = NULL;
        OSStatus status = SecStaticCodeCreateWithPath((CFURLRef)[NSURL fileURLWithPath:name], 0, &code);
        if (status) return status;
        SecRequirementRef requirement = NULL;
        status = SecCodeCopyDesignatedRequirement((SecCodeRef)code, 0, &requirement);
        CFRelease(code);
        if (!status || status == errSecCSUnsigned)
            status = makeApplication(name, requirement, result);
        if (requirement) CFRelease(requirement);
        return status;
    }
}

OSStatus SecTrustedApplicationCreateFromRequirement(const char *description, SecRequirementRef requirement,
                                                     SecTrustedApplicationRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (!requirement || CFGetTypeID(requirement) != SecRequirementGetTypeID()) return errSecParam;
    @autoreleasepool {
        return makeApplication(description ? fileString(description) : @"csreq://", requirement, result);
    }
}

OSStatus SecTrustedApplicationCopyData(SecTrustedApplicationRef reference, CFDataRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (![(id)reference isKindOfClass:MineTrustedApplication.class]) return errSecParam;
    const char *path = ((MineTrustedApplication *)reference)->label.fileSystemRepresentation;
    if (!path) return errSecParam;
    *result = CFDataCreate(NULL, (const uint8_t *)path, (CFIndex)strlen(path) + 1);
    return *result ? errSecSuccess : errSecAllocate;
}

OSStatus SecTrustedApplicationCopyRequirement(SecTrustedApplicationRef reference, SecRequirementRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (![(id)reference isKindOfClass:MineTrustedApplication.class]) return errSecParam;
    SecRequirementRef requirement = ((MineTrustedApplication *)reference)->requirement;
    if (requirement) *result = (SecRequirementRef)CFRetain(requirement);
    return errSecSuccess;
}

static BOOL validApplications(CFArrayRef list) {
    if (!list) return YES;
    if (![(id)list isKindOfClass:NSArray.class]) return NO;
    for (id value in (NSArray *)list)
        if (![value isKindOfClass:MineTrustedApplication.class]) return NO;
    return YES;
}

static MineACL *accessEntry(NSString *description, NSArray *applications, NSArray *authorizations) {
    MineACL *entry = [[[MineACL alloc] init] autorelease];
    entry->descriptionText = [description copy];
    entry->applications = [applications copy];
    entry->authorizations = [authorizations copy];
    return entry;
}

OSStatus SecAccessCreate(CFStringRef description, CFArrayRef trusted, SecAccessRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (![(id)description isKindOfClass:NSString.class] || !validApplications(trusted)) return errSecParam;
    @autoreleasepool {
        NSArray *applications = (NSArray *)trusted;
        if (!applications) {
            SecTrustedApplicationRef current = NULL;
            OSStatus status = SecTrustedApplicationCreateFromPath(NULL, &current);
            if (status) return status;
            applications = @[(id)current];
            CFRelease(current);
        }
        MineAccess *access = [MineAccess new];
        if (!access) return errSecAllocate;
        access->entries = [@[
            accessEntry((NSString *)description, @[], @[(id)kSecACLAuthorizationChangeACL]),
            accessEntry((NSString *)description, nil, @[(id)kSecACLAuthorizationEncrypt]),
            accessEntry((NSString *)description, applications, @[
                (id)kSecACLAuthorizationDecrypt, (id)kSecACLAuthorizationSign,
                (id)kSecACLAuthorizationMAC, (id)kSecACLAuthorizationDerive,
                (id)kSecACLAuthorizationExportClear, (id)kSecACLAuthorizationExportWrapped
            ])
        ] retain];
        *result = (SecAccessRef)access;
        return errSecSuccess;
    }
}

OSStatus SecAccessCopyACLList(SecAccessRef reference, CFArrayRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (![(id)reference isKindOfClass:MineAccess.class]) return errSecParam;
    *result = (CFArrayRef)[((MineAccess *)reference)->entries retain];
    return errSecSuccess;
}

CFArrayRef SecAccessCopyMatchingACLList(SecAccessRef reference, CFTypeRef authorization) {
    if (![(id)reference isKindOfClass:MineAccess.class] ||
        ![(id)authorization isKindOfClass:NSString.class]) return NULL;
    @autoreleasepool {
        NSMutableArray *matches = [NSMutableArray array];
        for (MineACL *entry in ((MineAccess *)reference)->entries) {
            if ([entry->authorizations containsObject:(id)authorization] ||
                [entry->authorizations containsObject:(id)kSecACLAuthorizationAny])
                [matches addObject:entry];
        }
        return (CFArrayRef)[matches copy];
    }
}

CFArrayRef SecACLCopyAuthorizations(SecACLRef reference) {
    if (![(id)reference isKindOfClass:MineACL.class]) return NULL;
    return (CFArrayRef)[((MineACL *)reference)->authorizations retain];
}

OSStatus SecACLCopyContents(SecACLRef reference, CFArrayRef *applications, CFStringRef *description,
                            SecKeychainPromptSelector *prompt) {
    if (![(id)reference isKindOfClass:MineACL.class] || !applications || !description || !prompt)
        return errSecParam;
    MineACL *entry = (MineACL *)reference;
    @synchronized(entry) {
        *applications = (CFArrayRef)[entry->applications retain];
        *description = (CFStringRef)[entry->descriptionText retain];
        *prompt = entry->prompt;
    }
    return errSecSuccess;
}

OSStatus SecACLSetContents(SecACLRef reference, CFArrayRef applications, CFStringRef description,
                           SecKeychainPromptSelector prompt) {
    if (![(id)reference isKindOfClass:MineACL.class] || !validApplications(applications) ||
        (description && ![(id)description isKindOfClass:NSString.class])) return errSecParam;
    NSArray *newApplications = [(NSArray *)applications copy];
    NSString *newDescription = [(NSString *)description copy];
    MineACL *entry = (MineACL *)reference;
    @synchronized(entry) {
        [entry->applications release];
        [entry->descriptionText release];
        entry->applications = newApplications;
        entry->descriptionText = newDescription;
        entry->prompt = prompt;
    }
    return errSecSuccess;
}
