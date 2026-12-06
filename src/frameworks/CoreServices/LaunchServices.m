/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <AppKit/NSWorkspace.h>
#include <CoreServices/LaunchServices.h>
#include <CoreServices/LSQuarantine.h>
#include <CoreServices/UTType.h>
#include <CoreFoundation/CFPreferences.h>
#include <mine/file_abi.h>
#include <mine/workspace_abi.h>
#include <dlfcn.h>
#include <errno.h>
#include <sys/stat.h>

const CFStringRef kLSQuarantineAgentNameKey = CFSTR("LSQuarantineAgentName");
const CFStringRef kLSQuarantineAgentBundleIdentifierKey = CFSTR("LSQuarantineAgentBundleIdentifier");
const CFStringRef kLSQuarantineTimeStampKey = CFSTR("LSQuarantineTimeStamp");
const CFStringRef kLSQuarantineTypeKey = CFSTR("LSQuarantineType");
const CFStringRef kLSQuarantineDataURLKey = CFSTR("LSQuarantineDataURL");
const CFStringRef kLSQuarantineOriginURLKey = CFSTR("LSQuarantineOriginURL");
const CFStringRef kLSQuarantineTypeWebDownload = CFSTR("LSQuarantineTypeWebDownload");
const CFStringRef kLSQuarantineTypeOtherDownload = CFSTR("LSQuarantineTypeOtherDownload");
const CFStringRef kLSQuarantineTypeEmailAttachment = CFSTR("LSQuarantineTypeEmailAttachment");
const CFStringRef kLSQuarantineTypeInstantMessageAttachment = CFSTR("LSQuarantineTypeInstantMessageAttachment");
const CFStringRef kLSQuarantineTypeCalendarEventAttachment = CFSTR("LSQuarantineTypeCalendarEventAttachment");
const CFStringRef kLSQuarantineTypeOtherAttachment = CFSTR("LSQuarantineTypeOtherAttachment");

#if __LP64__
_Static_assert(sizeof(LSItemInfoRecord) == 20 && offsetof(LSItemInfoRecord, extension) == 12,
               "Launch Services item record ABI");
_Static_assert(sizeof(LSLaunchURLSpec) == 36 && offsetof(LSLaunchURLSpec, asyncRefCon) == 28,
               "Launch Services URL specification ABI");
#endif

@interface NSWorkspace (MineLegacyLaunch)
- (NSRunningApplication *)mineOpenApplicationAtURL:(NSURL *)url
                                      configuration:(NSWorkspaceOpenConfiguration *)configuration
                                              error:(NSError **)error;
@end

static OSStatus fileStatus(int error) {
    switch (error) {
    case ENOENT: return -43;
    case ENOTDIR: return -120;
    case EACCES: case EPERM: return -54;
    case EINVAL: return -50;
    default: return -36;
    }
}

static BOOL validExtensionCharacter(UniChar character) {
    return character > ' ' && character != '/' && character != 0x7f && character != 0xa0;
}

OSStatus LSGetExtensionInfo(UniCharCount length, const UniChar *name, UniCharCount *index) {
    if (!index || (!name && length)) return -50;
    *index = kLSInvalidExtensionIndex;
    if (length < 3 || name[length - 1] == '.') return 0;
    for (UniCharCount i = length - 1; i; --i) {
        if (name[i] == '.') {
            *index = i + 1;
            break;
        }
        if (!validExtensionCharacter(name[i])) break;
    }
    return 0;
}

static NSString *fileExtension(NSURL *url) {
    NSString *extension = url.pathExtension;
    for (NSUInteger i = 0; i < extension.length; ++i)
        if (!validExtensionCharacter([extension characterAtIndex:i])) return nil;
    return extension.length ? extension : nil;
}

static NSURL *urlForRef(const FSRef *file, OSStatus *status) {
    UInt8 path[PATH_MAX];
    *status = FSRefMakePath(file, path, sizeof(path));
    if (*status) return nil;
    NSString *name = [NSFileManager.defaultManager stringWithFileSystemRepresentation:(const char *)path
                                                                            length:strlen((const char *)path)];
    if (!name) *status = -37;
    return name ? [NSURL fileURLWithPath:name] : nil;
}

static OSType finderCode(const uint8_t *bytes) {
    return (OSType)bytes[0] << 24 | (OSType)bytes[1] << 16 | (OSType)bytes[2] << 8 | bytes[3];
}

static BOOL propertyFlag(NSURL *url, NSURLResourceKey key) {
    NSNumber *value = nil;
    return [url getResourceValue:&value forKey:key error:NULL] && value.boolValue;
}

static BOOL isApplicationBundle(NSURL *url, NSBundle **outBundle) {
    if (!url.isFileURL || ![url.pathExtension.lowercaseString isEqual:@"app"]) return NO;
    NSBundle *bundle = [NSBundle bundleWithURL:url];
    if (outBundle) *outBundle = bundle;
    return bundle && [[bundle objectForInfoDictionaryKey:@"CFBundlePackageType"] isEqual:@"APPL"];
}

static const CFStringRef registeredApps = CFSTR("org.mine.launchservices.applications");
static const CFStringRef defaultHandlers = CFSTR("org.mine.launchservices.handlers");
static const LSRolesMask documentRoles = kLSRolesViewer | kLSRolesEditor | kLSRolesShell;

static NSString *nonemptyString(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static NSArray *declarationArray(id value) {
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

static NSBundle *handlerBundle(NSString *path) {
    if (!path.isAbsolutePath || ![path.pathExtension.lowercaseString isEqual:@"app"]) return nil;
    NSBundle *bundle = [NSBundle bundleWithPath:path];
    if (!bundle.bundleIdentifier.length || !bundle.executablePath ||
        ![NSFileManager.defaultManager isExecutableFileAtPath:bundle.executablePath]) return nil;
    return bundle;
}

OSStatus LSRegisterURL(CFURLRef reference, Boolean update) {
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        if (![url isKindOfClass:NSURL.class] || !url.isFileURL) return -50;
        NSBundle *bundle = handlerBundle(url.path.stringByStandardizingPath);
        if (!bundle) return kLSNotAnApplicationErr;
        CFStringRef identifier = (CFStringRef)bundle.bundleIdentifier;
        NSString *previous = [(id)CFPreferencesCopyAppValue(identifier, registeredApps) autorelease];
        if (update || !handlerBundle(nonemptyString(previous))) {
            CFPreferencesSetAppValue(identifier, (CFStringRef)bundle.bundlePath, registeredApps);
            if (!CFPreferencesAppSynchronize(registeredApps)) return kLSDataUnavailableErr;
        }
        return 0;
    }
}

static NSDictionary<NSString *, NSBundle *> *availableHandlers(void) {
    NSMutableDictionary *bundles = [NSMutableDictionary dictionary];
    NSArray *keys = [(id)CFPreferencesCopyKeyList(registeredApps, kCFPreferencesCurrentUser,
                                                  kCFPreferencesAnyHost) autorelease];
    for (NSString *identifier in keys) {
        NSString *path = [(id)CFPreferencesCopyAppValue((CFStringRef)identifier, registeredApps) autorelease];
        NSBundle *bundle = handlerBundle(nonemptyString(path));
        if ([bundle.bundleIdentifier isEqual:identifier]) bundles[identifier] = bundle;
    }
    NSMutableOrderedSet *directories = [NSMutableOrderedSet orderedSetWithArray:
        NSSearchPathForDirectoriesInDomains(NSApplicationDirectory, NSAllDomainsMask, YES)];
    NSString *current = NSBundle.mainBundle.bundlePath;
    if ([current.pathExtension.lowercaseString isEqual:@"app"])
        [directories addObject:current.stringByDeletingLastPathComponent];
    for (NSString *directory in directories) {
        NSArray *entries = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:NULL]
            sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *entry in entries) {
            NSBundle *bundle = handlerBundle([directory stringByAppendingPathComponent:entry]);
            if (bundle && !bundles[bundle.bundleIdentifier]) bundles[bundle.bundleIdentifier] = bundle;
        }
    }
    return bundles;
}

static LSRolesMask roleMask(NSString *role) {
    if ([role isEqual:@"Viewer"]) return kLSRolesViewer;
    if ([role isEqual:@"Editor"]) return kLSRolesEditor;
    if ([role isEqual:@"Shell"]) return kLSRolesShell;
    return role ? 0 : documentRoles;
}

static NSUInteger handlerScore(NSBundle *bundle, NSString *name, LSRolesMask roles,
                               NSString *extension, BOOL scheme) {
    NSArray *records = declarationArray(bundle.infoDictionary[scheme ? @"CFBundleURLTypes" : @"CFBundleDocumentTypes"]);
    NSUInteger best = 0;
    for (id item in records) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *record = item;
        if (!scheme && !(roles & roleMask(record[@"CFBundleTypeRole"]))) continue;
        NSString *rank = record[@"LSHandlerRank"];
        if ([rank isEqual:@"None"]) continue;
        NSUInteger match = 0;
        NSArray *names = declarationArray(record[scheme ? @"CFBundleURLSchemes" : @"LSItemContentTypes"]);
        for (id candidate in names) {
            NSString *value = nonemptyString(candidate).lowercaseString;
            if (!value) continue;
            if ([name isEqual:value]) {
                match = 3;
                break;
            }
            if (match < 2 && !scheme && name && UTTypeConformsTo((CFStringRef)name, (CFStringRef)value))
                match = 2;
        }
        if (!scheme && match < 3 && extension.length) {
            for (id candidate in declarationArray(record[@"CFBundleTypeExtensions"])) {
                NSString *value = nonemptyString(candidate).lowercaseString;
                if ([extension isEqual:value]) {
                    match = 3;
                    break;
                }
                if (!match && [value isEqual:@"*"]) match = 1;
            }
        }
        if (match) {
            NSUInteger rankScore = [rank isEqual:@"Owner"] ? 3 : [rank isEqual:@"Alternate"] ? 1 : 2;
            NSUInteger score = 4 * match + rankScore;
            if (score > best) best = score;
        }
    }
    return best;
}

static NSString *handlerKey(NSString *name, LSRolesMask role, BOOL scheme) {
    return scheme ? [@"scheme." stringByAppendingString:name] :
        [NSString stringWithFormat:@"content.%u.%@", (unsigned)role, name];
}

static NSArray *handlerIDs(NSDictionary *bundles, NSString *name, LSRolesMask roles,
                           NSString *extension, BOOL scheme) {
    NSMutableDictionary *scores = [NSMutableDictionary dictionary];
    for (NSString *identifier in bundles) {
        NSUInteger score = handlerScore(bundles[identifier], name, roles, extension, scheme);
        if (score) scores[identifier] = @(score);
    }
    NSArray *ranked = [scores.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
        NSComparisonResult byScore = [scores[right] compare:scores[left]];
        return byScore == NSOrderedSame ? [left compare:right] : byScore;
    }];
    NSMutableOrderedSet *ordered = [NSMutableOrderedSet orderedSet];
    if (name) {
        const LSRolesMask candidates[] = {kLSRolesViewer, kLSRolesEditor, kLSRolesShell};
        for (NSUInteger i = 0; i < (scheme ? 1 : 3); ++i) {
            if (!scheme && !(roles & candidates[i])) continue;
            NSString *key = handlerKey(name, candidates[i], scheme);
            NSString *saved = [(id)CFPreferencesCopyAppValue((CFStringRef)key, defaultHandlers) autorelease];
            if (nonemptyString(saved) && bundles[saved]) [ordered addObject:saved];
        }
    }
    [ordered addObjectsFromArray:ranked];
    return ordered.array;
}

static OSStatus setHandler(NSString *name, LSRolesMask roles, NSString *identifier, BOOL scheme) {
    if (!name.length || !identifier.length || (!scheme && !(roles & documentRoles))) return -50;
    if (!availableHandlers()[identifier]) return kLSApplicationNotFoundErr;
    NSMutableDictionary *changes = [NSMutableDictionary dictionary];
    const LSRolesMask candidates[] = {kLSRolesViewer, kLSRolesEditor, kLSRolesShell};
    for (NSUInteger i = 0; i < (scheme ? 1 : 3); ++i)
        if (scheme || (roles & candidates[i])) changes[handlerKey(name, candidates[i], scheme)] = identifier;
    CFPreferencesSetMultiple((CFDictionaryRef)changes, NULL, defaultHandlers,
                             kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    return CFPreferencesAppSynchronize(defaultHandlers) ? 0 : kLSDataUnavailableErr;
}

CFArrayRef LSCopyAllRoleHandlersForContentType(CFStringRef reference, LSRolesMask roles) {
    @autoreleasepool {
        NSString *type = nonemptyString((id)reference).lowercaseString;
        if (!type || !(roles & documentRoles)) return NULL;
        NSArray *matches = handlerIDs(availableHandlers(), type, roles, nil, NO);
        return (CFArrayRef)[matches copy];
    }
}

CFStringRef LSCopyDefaultRoleHandlerForContentType(CFStringRef type, LSRolesMask roles) {
    @autoreleasepool {
        NSArray *matches = [(id)LSCopyAllRoleHandlersForContentType(type, roles) autorelease];
        return (CFStringRef)[matches.firstObject copy];
    }
}

OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef type, LSRolesMask roles, CFStringRef identifier) {
    @autoreleasepool {
        return setHandler(nonemptyString((id)type).lowercaseString, roles, nonemptyString((id)identifier), NO);
    }
}

CFArrayRef LSCopyAllHandlersForURLScheme(CFStringRef reference) {
    @autoreleasepool {
        NSString *scheme = nonemptyString((id)reference).lowercaseString;
        if (!scheme) return NULL;
        NSArray *matches = handlerIDs(availableHandlers(), scheme, 0, nil, YES);
        return (CFArrayRef)[matches copy];
    }
}

CFStringRef LSCopyDefaultHandlerForURLScheme(CFStringRef scheme) {
    @autoreleasepool {
        NSArray *matches = [(id)LSCopyAllHandlersForURLScheme(scheme) autorelease];
        return (CFStringRef)[matches.firstObject copy];
    }
}

OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef scheme, CFStringRef identifier) {
    @autoreleasepool {
        return setHandler(nonemptyString((id)scheme).lowercaseString, 0, nonemptyString((id)identifier), YES);
    }
}

CFArrayRef LSCopyApplicationURLsForURL(CFURLRef reference, LSRolesMask roles) {
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        if (![url isKindOfClass:NSURL.class] || !url.scheme.length) return NULL;
        if (url.isFileURL && !(roles & documentRoles)) return NULL;
        NSString *extension = url.isFileURL ? url.pathExtension.lowercaseString : nil;
        NSString *type = url.scheme.lowercaseString;
        if (url.isFileURL) {
            type = extension.length ? [(id)UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
                                                    (CFStringRef)extension, NULL) autorelease] : nil;
        }
        NSDictionary *bundles = availableHandlers();
        NSArray *ids = handlerIDs(bundles, type, roles, extension, !url.isFileURL);
        NSMutableArray *urls = [NSMutableArray arrayWithCapacity:ids.count];
        for (NSString *identifier in ids) [urls addObject:[bundles[identifier] bundleURL]];
        return (CFArrayRef)[urls copy];
    }
}

CFURLRef LSCopyDefaultApplicationURLForURL(CFURLRef reference, LSRolesMask roles, CFErrorRef *error) {
    @autoreleasepool {
        NSArray *urls = [(id)LSCopyApplicationURLsForURL(reference, roles) autorelease];
        NSURL *first = urls.firstObject;
        if (error) {
            NSInteger code = urls ? kLSApplicationNotFoundErr : -50;
            *error = first ? NULL : (CFErrorRef)[[NSError alloc] initWithDomain:NSOSStatusErrorDomain
                                                                        code:code userInfo:nil];
        }
        return (CFURLRef)[first copy];
    }
}

OSStatus LSCopyItemInfoForURL(CFURLRef reference, LSRequestedInfo requested, LSItemInfoRecord *result) {
    if (!result) return -50;
    *result = (LSItemInfoRecord){0};
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        const char *path = url.isFileURL ? url.fileSystemRepresentation : NULL;
        if (!path) return -50;
        struct stat info;
        if (lstat(path, &info)) return fileStatus(errno);

        BOOL allFlags = !!(requested & kLSRequestAllFlags);
        BOOL basic = allFlags || (requested & kLSRequestBasicFlagsOnly);
        BOOL appFlags = allFlags || (requested & kLSRequestAppTypeFlags);
        BOOL directory = S_ISDIR(info.st_mode), regular = S_ISREG(info.st_mode);
        if ((requested & kLSRequestTypeCreator) && regular) {
            uint8_t finderInfo[32];
            if (mine_file_read_attribute(path, "com.apple.FinderInfo", finderInfo, sizeof(finderInfo), 1)
                == sizeof(finderInfo)) {
                result->filetype = finderCode(finderInfo);
                result->creator = finderCode(finderInfo + 4);
            }
        }
        if (requested & kLSRequestExtension) result->extension = (CFStringRef)[fileExtension(url) copy];
        if (basic) {
            if (directory) {
                result->flags |= kLSItemInfoIsContainer;
                if (propertyFlag(url, NSURLIsVolumeKey)) result->flags |= kLSItemInfoIsVolume;
                if (propertyFlag(url, NSURLIsPackageKey)) result->flags |= kLSItemInfoIsPackage;
            } else if (S_ISLNK(info.st_mode)) {
                result->flags |= kLSItemInfoIsAliasFile | kLSItemInfoIsSymlink;
            } else if (regular) {
                result->flags |= kLSItemInfoIsPlainFile;
                if (propertyFlag(url, NSURLIsAliasFileKey)) result->flags |= kLSItemInfoIsAliasFile;
            }
            if (propertyFlag(url, NSURLIsHiddenKey)) result->flags |= kLSItemInfoIsInvisible;
        }
        if ((basic || (requested & kLSRequestExtensionFlagsOnly)) && propertyFlag(url, NSURLHasHiddenExtensionKey))
            result->flags |= kLSItemInfoExtensionIsHidden;
        NSBundle *bundle = nil;
        if ((basic || appFlags) && directory && isApplicationBundle(url, &bundle)) {
            if (basic) result->flags |= kLSItemInfoIsApplication;
            if (appFlags) {
                result->flags |= kLSItemInfoIsNativeApp;
                if ([[bundle objectForInfoDictionaryKey:@"NSAppleScriptEnabled"] boolValue])
                    result->flags |= kLSItemInfoAppIsScriptable;
            }
        }
    }
    return 0;
}

OSStatus LSCopyItemInfoForRef(const FSRef *file, LSRequestedInfo requested, LSItemInfoRecord *result) {
    if (!result) return -50;
    *result = (LSItemInfoRecord){0};
    @autoreleasepool {
        OSStatus status;
        NSURL *url = urlForRef(file, &status);
        return status ?: LSCopyItemInfoForURL((CFURLRef)url, requested, result);
    }
}

static NSString *kindForTag(CFStringRef tagClass, CFStringRef tag) {
    if (!tag) return nil;
    CFStringRef identifier = UTTypeCreatePreferredIdentifierForTag(tagClass, tag, NULL);
    if (!identifier) return nil;
    NSString *kind = nil;
    if (![(NSString *)identifier hasPrefix:@"dyn."])
        kind = [(NSString *)UTTypeCopyDescription(identifier) autorelease];
    CFRelease(identifier);
    return kind;
}

OSStatus LSCopyKindStringForTypeInfo(OSType type, OSType creator, CFStringRef extension, CFStringRef *kind) {
    (void)creator;
    if (!kind) return -50;
    *kind = NULL;
    if (extension && CFGetTypeID(extension) != CFStringGetTypeID()) return -50;
    @autoreleasepool {
        NSString *description = kindForTag(kUTTagClassFilenameExtension, extension);
        if (!description && type) {
            CFStringRef code = UTCreateStringForOSType(type);
            description = kindForTag(kUTTagClassOSType, code);
            if (code) CFRelease(code);
        }
        *kind = (CFStringRef)[(description ?: @"Document") copy];
    }
    return 0;
}

OSStatus LSCopyKindStringForMIMEType(CFStringRef type, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    if (!type || CFGetTypeID(type) != CFStringGetTypeID()) return -50;
    @autoreleasepool {
        NSString *description = kindForTag(kUTTagClassMIMEType, type);
        *kind = (CFStringRef)[(description ?: @"Document") copy];
    }
    return 0;
}

OSStatus LSCopyKindStringForURL(CFURLRef reference, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        if (!url.isFileURL) {
            if (!url.scheme.length) return -50;
            *kind = (CFStringRef)[@"URL" copy];
            return 0;
        }
        LSItemInfoRecord record;
        OSStatus status = LSCopyItemInfoForURL(reference, kLSRequestBasicFlagsOnly | kLSRequestTypeCreator |
                                                        kLSRequestExtension, &record);
        if (status) return status;
        NSString *description = nil;
        if (record.flags & kLSItemInfoIsAliasFile) description = @"Alias";
        else if (record.flags & kLSItemInfoIsApplication) description = @"Application";
        else if (record.flags & kLSItemInfoIsVolume) description = @"Volume";
        else if (record.flags & kLSItemInfoIsContainer) {
            if (record.flags & kLSItemInfoIsPackage)
                description = kindForTag(kUTTagClassFilenameExtension, record.extension) ?: @"Package";
            else description = @"Folder";
        }
        if (!description && !record.extension && !record.filetype)
            [url getResourceValue:&description forKey:NSURLLocalizedTypeDescriptionKey error:NULL];
        if (description) *kind = (CFStringRef)[description copy];
        else status = LSCopyKindStringForTypeInfo(record.filetype, record.creator, record.extension, kind);
        if (record.extension) CFRelease(record.extension);
        return status;
    }
}

OSStatus LSCopyKindStringForRef(const FSRef *file, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    @autoreleasepool {
        OSStatus status;
        NSURL *url = urlForRef(file, &status);
        return status ?: LSCopyKindStringForURL((CFURLRef)url, kind);
    }
}

static OSStatus launchApplication(NSURL *url, LSLaunchFlags flags, CFURLRef *launched) {
    NSBundle *bundle = nil;
    if (!isApplicationBundle(url, &bundle)) return kLSNotAnApplicationErr;
    if ((flags & kLSLaunchInhibitBGOnly) && [[bundle objectForInfoDictionaryKey:@"LSBackgroundOnly"] boolValue])
        return kLSNoLaunchPermissionErr;
    if (!bundle.executablePath) return kLSNoExecutableErr;

    Class workspaceClass = NSClassFromString(@"NSWorkspace");
    if (!workspaceClass) {
        dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", RTLD_LAZY | RTLD_LOCAL);
        workspaceClass = NSClassFromString(@"NSWorkspace");
    }
    NSWorkspace *workspace = [workspaceClass sharedWorkspace];
    Class configurationClass = NSClassFromString(@"NSWorkspaceOpenConfiguration");
    NSWorkspaceOpenConfiguration *configuration = [configurationClass configuration];
    if (!configuration || ![workspace respondsToSelector:@selector(mineOpenApplicationAtURL:configuration:error:)])
        return -4;
    configuration.activates = !(flags & (kLSLaunchDontSwitch | kLSLaunchAndHide));
    configuration.addsToRecentItems = !(flags & kLSLaunchDontAddToRecents);
    configuration.createsNewApplicationInstance = !!(flags & kLSLaunchNewInstance);
    configuration.hides = !!(flags & kLSLaunchAndHide);
    NSError *error = nil;
    NSRunningApplication *app = [workspace mineOpenApplicationAtURL:url configuration:configuration error:&error];
    if (!app) {
        if (error.code == EACCES || error.code == EPERM) return kLSNoLaunchPermissionErr;
        if (error.code == ENOEXEC) return kLSNoExecutableErr;
        if (error.code == ENOTSUP) return -4;
        return kLSUnknownErr;
    }
    if (launched) *launched = (CFURLRef)[app.bundleURL retain];
    return 0;
}

OSStatus LSOpenFromURLSpec(const LSLaunchURLSpec *spec, CFURLRef *launched) {
    if (launched) *launched = NULL;
    if (!spec) return -50;
    if ((spec->appURL && CFGetTypeID(spec->appURL) != CFURLGetTypeID()) ||
        (spec->itemURLs && CFGetTypeID(spec->itemURLs) != CFArrayGetTypeID())) return -50;
    LSLaunchFlags flags = spec->launchFlags;
    const LSLaunchFlags workspaceFlags = kLSLaunchDontAddToRecents | kLSLaunchDontSwitch | kLSLaunchNewInstance |
                                        kLSLaunchAndHide | kLSLaunchInhibitBGOnly;
    const LSLaunchFlags supportedFlags = workspaceFlags | kLSLaunchDefaults | kLSLaunchAsync |
                                        kLSLaunchNoParams | kLSLaunchStartClassic;
    if (spec->passThruParams || spec->asyncRefCon || (flags & ~supportedFlags)) return -4;
    @autoreleasepool {
        NSArray *items = (NSArray *)spec->itemURLs;
        if (spec->appURL) {
            if (items.count) return -4;
            return launchApplication((NSURL *)spec->appURL, flags, launched);
        }
        if (!items.count) return -50;
        for (id item in items) {
            if (![item isKindOfClass:NSURL.class] || ![item scheme].length) return -50;
            if ((flags & workspaceFlags) && !isApplicationBundle(item, NULL)) return -4;
        }
        for (NSUInteger i = 0; i < items.count; ++i) {
            NSURL *url = items[i];
            if (isApplicationBundle(url, NULL)) {
                OSStatus status = launchApplication(url, flags, i == 0 ? launched : NULL);
                if (status) return status;
            } else {
                int error = mine_workspace_open(url.absoluteURL.absoluteString.UTF8String);
                if (error) return error == ENOENT ? kLSApplicationNotFoundErr : fileStatus(error);
            }
        }
    }
    return 0;
}

OSStatus LSOpenCFURLRef(CFURLRef url, CFURLRef *launched) {
    if (!url || CFGetTypeID(url) != CFURLGetTypeID()) {
        if (launched) *launched = NULL;
        return -50;
    }
    @autoreleasepool {
        LSLaunchURLSpec spec = {.itemURLs = (CFArrayRef)@[(NSURL *)url], .launchFlags = kLSLaunchDefaults};
        return LSOpenFromURLSpec(&spec, launched);
    }
}
