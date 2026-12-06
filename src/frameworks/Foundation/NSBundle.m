/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "NSBundleLocalizationPrivate.h"
#import <Foundation/NSBundle.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSSet.h>
#include <string.h>
#import <Foundation/NSPropertyList.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <errno.h>
#include <sys/stat.h>
#import <objc/runtime.h>
NSNotificationName const NSBundleDidLoadNotification = @"NSBundleDidLoadNotification";
static NSMutableDictionary *bundles, *bundlesByIdentifier;
static unsigned scannedImageCount;
static NSBundle *mainBundle;
static NSString *append(NSString *path, NSString *part) {
    return [path stringByAppendingPathComponent:part];
}
static BOOL directory(NSString *p) {
    BOOL dir = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&dir] && dir;
}
static NSDictionary *plistAt(NSString *p) {
    NSData *data = p ? [NSData dataWithContentsOfFile:p] : nil;
    id obj = data ? [NSPropertyListSerialization propertyListWithData:data
                                                              options:0
                                                               format:NULL
                                                                error:NULL]
                  : nil;
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}
static NSString *bundlePathForImage(NSString *image) {
    NSString *p = image.stringByDeletingLastPathComponent;
    for (NSString *dir = p; dir.length;) {
        NSString *ext = dir.pathExtension.lowercaseString;
        if ([ext isEqual:@"app"] || [ext isEqual:@"framework"] || [ext isEqual:@"bundle"] ||
            [ext isEqual:@"plugin"] || [ext isEqual:@"pluginkit"] || [ext isEqual:@"xpc"] || [ext isEqual:@"appex"])
            return dir;
        NSString *parent = dir.stringByDeletingLastPathComponent;
        if ([parent isEqual:dir])
            break;
        dir = parent;
    }
    return p;
}
static void unique(NSMutableArray *items, id value) {
    if (value && ![items containsObject:value])
        [items addObject:value];
}
static NSString *tag(NSString *language) {
    return [[language stringByReplacingOccurrencesOfString:@"_" withString:@"-"] lowercaseString];
}

static NSArray *matchingLocalizations(NSArray *available, NSArray *preferences) {
    NSMutableArray *matches = [NSMutableArray array];
    for (NSString *preference in preferences) {
        NSString *candidate = tag(preference);
        while (candidate.length) {
            for (NSString *actual in available)
                if ([tag(actual) isEqual:candidate])
                    unique(matches, actual);
            if (matches.count) return matches;
            NSRange dash = [candidate rangeOfString:@"-" options:NSBackwardsSearch | NSLiteralSearch];
            if (dash.location == NSNotFound) {
                NSString *prefix = [candidate stringByAppendingString:@"-"];
                for (NSString *actual in available)
                    if ([tag(actual) hasPrefix:prefix])
                        unique(matches, actual);
                break;
            }
            candidate = [candidate substringToIndex:dash.location];
        }
        if (matches.count) break;
    }
    return matches;
}

@implementation NSBundle {
    NSString *_bundlePath, *_contents, *_resourcePath, *_mainImage;
    NSDictionary *_infoDictionary;
    NSMutableDictionary *_strings;
    NSArray *_localizations, *_preferredLocalizations, *_languagePreferences;
    struct stat _resourceDirectoryState;
    void *_image;
}
+ (instancetype)bundleWithPath:(NSString *)p {
    return [[[self alloc] initWithPath:p] autorelease];
}
+ (instancetype)bundleWithURL:(NSURL *)u {
    return [[[self alloc] initWithURL:u] autorelease];
}
- (instancetype)initWithURL:(NSURL *)u {
    return [self initWithPath:u.fileSystemRepresentation ? u.path : nil];
}
- (instancetype)initWithPath:(NSString *)p {
    if (!(self = [super init]))
        return nil;
    if (!p.length || !directory(p)) {
        [self release];
        return nil;
    }
    NSString *canonical =
        [[NSURL fileURLWithPath:p isDirectory:YES] path].stringByResolvingSymlinksInPath;
    @synchronized([NSBundle class]) {
        NSBundle *cached = [bundles objectForKey:canonical];
        if (cached) {
            [self release];
            return [cached retain];
        }
        _bundlePath = [canonical copy];
        NSString *contents = append(canonical, @"Contents");
        _contents = [(directory(contents) ? contents : canonical) copy];
        NSString *resources = append(_contents, @"Resources");
        _resourcePath = [(directory(resources) ? resources : _contents) copy];
        NSDictionary *info = plistAt(append(_contents, @"Info.plist"))
                                 ?: plistAt(append(_resourcePath, @"Info.plist"));
        _infoDictionary = [(info ?: @{}) copy];
        _strings = [NSMutableDictionary new];
        if (!bundles)
            bundles = [NSMutableDictionary new];
        [bundles setObject:self forKey:canonical];
        NSString *identifier=_infoDictionary[@"CFBundleIdentifier"];
        if ([identifier isKindOfClass:NSString.class] && identifier.length) {
            if (!bundlesByIdentifier) bundlesByIdentifier=[NSMutableDictionary new];
            if (!bundlesByIdentifier[identifier]) bundlesByIdentifier[identifier]=self;
        }
    }
    return self;
}
+ (NSBundle *)mainBundle {
    @synchronized([NSBundle class]) {
        if (!mainBundle) {
            unsigned n = 0;
            _NSGetExecutablePath(NULL, &n);
            if (!n)
                return nil;
            char *buf = mineAlloc(n, 1);
            int rc = _NSGetExecutablePath(buf, &n);
            NSString *image = rc ? nil : [NSString stringWithUTF8String:buf];
            free(buf);
            if (!image)
                return nil;
            image = [NSURL fileURLWithPath:image].path;
            mainBundle = [[NSBundle alloc] initWithPath:bundlePathForImage(image)];
            if (mainBundle)
                mainBundle->_mainImage = [image copy];
        }
        return mainBundle;
    }
}
+ (NSBundle *)bundleForClass:(Class)cls {
    if (!cls)
        return nil;
    Dl_info info;
    if (dladdr((const void *)cls, &info) && info.dli_fname) {
        NSString *image = [NSString stringWithUTF8String:info.dli_fname];
        NSBundle *bundle = [self bundleWithPath:bundlePathForImage(image)];
        if (bundle)
            return bundle;
    }
    return self.mainBundle;
}
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier {
    if (!identifier)
        return nil;
    NSBundle *main=[self mainBundle];
    if ([main.bundleIdentifier isEqual:identifier]) return main;
    @synchronized([NSBundle class]) {
        NSBundle *found=bundlesByIdentifier[identifier];
        if (found) return found;
    }
    [self mineIndexLoadedFrameworks];
    @synchronized([NSBundle class]) { return bundlesByIdentifier[identifier]; }
}
+ (void)mineIndexLoadedFrameworks {
    // A framework can be loaded by dyld before Cocoa ever sees a bundle or
    // a class from it. Index each newly loaded image's bundle on demand.
    unsigned count=_dyld_image_count(), first;
    @synchronized([NSBundle class]) { first=scannedImageCount; }
    for (unsigned i=first;i<count;++i) {
        const char *file=_dyld_get_image_name(i);
        if (!file || !strstr(file,".framework/")) continue;
        NSString *image=[NSString stringWithUTF8String:file];
        [self bundleWithPath:bundlePathForImage(image)];
    }
    @synchronized([NSBundle class]) {
        if (count>scannedImageCount) scannedImageCount=count;
    }
}
+ (NSArray *)mineBundles:(BOOL)frameworks {
    [self mainBundle];
    @synchronized([NSBundle class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSBundle *b in bundles.allValues)
            if ([b.bundlePath.pathExtension isEqual:@"framework"] == frameworks)
                [out addObject:b];
        return [[out copy] autorelease];
    }
}
+ (NSArray *)allBundles {
    return [self mineBundles:NO];
}
+ (NSArray *)allFrameworks {
    [self mineIndexLoadedFrameworks];
    return [self mineBundles:YES];
}
@synthesize bundlePath = _bundlePath, resourcePath = _resourcePath,
            infoDictionary = _infoDictionary;
- (NSURL *)appStoreReceiptURL {
    NSString *receipt = append(_bundlePath, @"Contents/_MASReceipt/receipt");
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:receipt error:NULL];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) return nil;
    return [NSURL fileURLWithPath:receipt isDirectory:NO];
}
- (NSURL *)bundleURL {
    return [NSURL fileURLWithPath:_bundlePath isDirectory:YES];
}
- (NSURL *)resourceURL {
    return [NSURL fileURLWithPath:_resourcePath isDirectory:YES];
}
- (NSString *)bundleIdentifier {
    return [_infoDictionary objectForKey:@"CFBundleIdentifier"];
}
- (NSString *)developmentLocalization {
    return [_infoDictionary objectForKey:@"CFBundleDevelopmentRegion"];
}
- (NSString *)pathForAuxiliaryExecutable:(NSString *)name {
    if (!name.length)
        return nil;
    for (NSString *base in
         @[ append(_contents, @"MacOS"), _contents, append(_bundlePath, @"Versions/Current") ]) {
        NSString *p = append(base, name);
        if ([NSFileManager.defaultManager isExecutableFileAtPath:p] && !directory(p))
            return p;
    }
    return nil;
}
- (NSURL *)URLForAuxiliaryExecutable:(NSString *)name {
    NSString *path=[self pathForAuxiliaryExecutable:name];
    return path ? [NSURL fileURLWithPath:path isDirectory:NO] : nil;
}
- (NSString *)executablePath {
    if (_mainImage)
        return _mainImage;
    NSString *name = [_infoDictionary objectForKey:@"CFBundleExecutable"]
                         ?: _bundlePath.lastPathComponent.stringByDeletingPathExtension;
    // A framework image is mapped by dyld. A readable dylib can be loaded
    // with execute protection even when the file has no execute permission.
    if ([_bundlePath.pathExtension isEqualToString:@"framework"]) {
        for (NSString *base in @[append(_bundlePath, @"Versions/Current"), _contents]) {
            NSString *image = append(base, name);
            BOOL isDirectory = NO;
            if ([NSFileManager.defaultManager fileExistsAtPath:image isDirectory:&isDirectory] && !isDirectory)
                return image;
        }
        if ([_bundlePath hasPrefix:@"/System/Library/"])
            return append(_bundlePath, name);
    }
    return [self pathForAuxiliaryExecutable:name];
}
- (NSURL *)executableURL {
    NSString *p = self.executablePath;
    return p ? [NSURL fileURLWithPath:p isDirectory:NO] : nil;
}
- (NSString *)privateFrameworksPath {
    return append(_contents, @"Frameworks");
}
- (NSString *)builtInPlugInsPath {
    return append(_contents, @"PlugIns");
}
- (NSString *)sharedFrameworksPath { return append(_contents,@"SharedFrameworks"); }
- (NSString *)sharedSupportPath { return append(_contents,@"SharedSupport"); }
- (NSURL *)builtInPlugInsURL { return [NSURL fileURLWithPath:self.builtInPlugInsPath isDirectory:YES]; }
- (NSURL *)privateFrameworksURL { return [NSURL fileURLWithPath:self.privateFrameworksPath isDirectory:YES]; }
- (NSURL *)sharedFrameworksURL { return [NSURL fileURLWithPath:self.sharedFrameworksPath isDirectory:YES]; }
- (NSURL *)sharedSupportURL { return [NSURL fileURLWithPath:self.sharedSupportPath isDirectory:YES]; }
- (NSArray *)localizations {
    @synchronized(_strings) {
        struct stat current;
        BOOL exists = !stat(_resourcePath.fileSystemRepresentation, &current);
        if (_localizations && exists && current.st_dev == _resourceDirectoryState.st_dev &&
            current.st_ino == _resourceDirectoryState.st_ino &&
            current.st_mtimespec.tv_sec == _resourceDirectoryState.st_mtimespec.tv_sec &&
            current.st_mtimespec.tv_nsec == _resourceDirectoryState.st_mtimespec.tv_nsec)
            return [[_localizations retain] autorelease];
        NSMutableArray *out = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        id declared = [_infoDictionary objectForKey:@"CFBundleLocalizations"];
        if ([declared isKindOfClass:[NSArray class]])
            for (id language in declared)
                if (![seen containsObject:language]) { [seen addObject:language]; [out addObject:language]; }
        NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:_resourcePath error:NULL];
        NSMutableArray *discovered = [NSMutableArray array];
        for (NSString *entry in entries) {
            if (![entry hasSuffix:@".lproj"] || !directory(append(_resourcePath, entry))) continue;
            NSString *language = entry.stringByDeletingPathExtension;
            if (![seen containsObject:language]) { [seen addObject:language]; [discovered addObject:language]; }
        }
        [out addObjectsFromArray:[discovered sortedArrayUsingSelector:@selector(compare:)]];
        [_localizations release]; _localizations = [out copy];
        [_preferredLocalizations release]; _preferredLocalizations = nil;
        if (exists) _resourceDirectoryState = current;
        else memset(&_resourceDirectoryState, 0, sizeof(_resourceDirectoryState));
        return [[_localizations retain] autorelease];
    }
}
+ (NSArray *)preferredLocalizationsFromArray:(NSArray *)available {
    return [self preferredLocalizationsFromArray:available
                                  forPreferences:[NSLocale preferredLanguages]];
}
+ (NSArray *)preferredLocalizationsFromArray:(NSArray *)available forPreferences:(NSArray *)prefs {
    NSArray *matches = matchingLocalizations(available, prefs);
    if (!matches.count && available.count) return @[available.firstObject];
    return [[matches copy] autorelease];
}
- (NSArray *)preferredLocalizations {
    NSArray *preferences = [NSLocale preferredLanguages];
    @synchronized(_strings) {
        NSArray *available = self.localizations;
        if (_preferredLocalizations && [_languagePreferences isEqualToArray:preferences])
            return [[_preferredLocalizations retain] autorelease];
        NSMutableArray *prefs = [NSMutableArray arrayWithArray:preferences];
        unique(prefs, self.developmentLocalization);
        unique(prefs, @"Base");
        NSArray *preferred = [[self class] preferredLocalizationsFromArray:available forPreferences:prefs];
        [_languagePreferences release]; _languagePreferences = [preferences copy];
        [_preferredLocalizations release]; _preferredLocalizations = [preferred copy];
        return [[_preferredLocalizations retain] autorelease];
    }
}
- (NSArray *)mineResourceDirs:(NSString *)sub localization:(NSString *)localization {
    NSMutableArray *out = [NSMutableArray array];
    if (!localization)
        unique(out, _resourcePath);
    NSMutableArray *languages = [NSMutableArray array];
    if (localization)
        unique(languages, localization);
    else {
        for (NSString *lang in self.preferredLocalizations)
            unique(languages, lang);
        unique(languages, @"Base");
        unique(languages, self.developmentLocalization);
    }
    for (NSString *language in languages)
        unique(out, append(_resourcePath, [language stringByAppendingPathExtension:@"lproj"]));
    if (sub.length) {
        NSMutableArray *nested = [NSMutableArray array];
        for (NSString *base in out)
            [nested addObject:append(base, sub)];
        return nested;
    }
    return out;
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    return [self pathForResource:name ofType:ext inDirectory:nil];
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)sub {
    return [self pathForResource:name ofType:ext inDirectory:sub forLocalization:nil];
}
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)ext
                  inDirectory:(NSString *)sub
              forLocalization:(NSString *)lang {
    if (!name.length && !ext.length)
        return nil;
    NSString *file = name.length && ext.length ? [name stringByAppendingPathExtension:ext] : name;
    // An unlocalized resource in the bundle root is the first search location.
    // Frameworks commonly request many such files while decoding a single nib.
    NSString *root = nil;
    if (!lang && file.length) {
        root = sub.length ? append(_resourcePath, sub) : _resourcePath;
        NSString *path = append(root, file);
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) return path;
    }
    for (NSString *base in [self mineResourceDirs:sub localization:lang]) {
        if (root && [base isEqual:root]) continue;
        if (!name.length) {
            for (NSString *entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:base
                                                                                      error:NULL])
                if ([entry.pathExtension isEqual:ext])
                    return append(base, entry);
        } else {
            NSString *p = append(base, file);
            if ([NSFileManager.defaultManager fileExistsAtPath:p])
                return p;
        }
    }
    return nil;
}
+ (NSArray *)pathsForResourcesOfType:(NSString *)ext inDirectory:(NSString *)bundlePath {
    return [[self bundleWithPath:bundlePath] pathsForResourcesOfType:ext inDirectory:nil] ?: @[];
}
+ (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)bundlePath {
    return [[self bundleWithPath:bundlePath] pathForResource:name ofType:ext];
}
- (NSArray *)pathsForResourcesOfType:(NSString *)ext inDirectory:(NSString *)dir {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *base in [self mineResourceDirs:dir localization:nil])
        for (NSString *p in [NSFileManager.defaultManager contentsOfDirectoryAtPath:base
                                                                              error:NULL])
            if (!ext.length || [p.pathExtension isEqual:ext])
                [out addObject:append(base, p)];
    return [[out copy] autorelease];
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    return [self URLForResource:name withExtension:ext subdirectory:nil];
}
- (NSURL *)URLForResource:(NSString *)name
            withExtension:(NSString *)ext
             subdirectory:(NSString *)sub {
    NSString *p = [self pathForResource:name ofType:ext inDirectory:sub];
    return p ? [NSURL fileURLWithPath:p] : nil;
}
- (NSDictionary *)mineTableAtPath:(NSString *)path {
    if (!path)
        return nil;
    @synchronized(_strings) {
        NSDictionary *found = [_strings objectForKey:path];
        if (!found) {
            found = plistAt(path);
            if (found)
                [_strings setObject:found forKey:path];
        }
        return found;
    }
}
- (NSDictionary *)mineTable:(NSString *)name {
    return [self mineTableAtPath:[self pathForResource:name ofType:@"strings"]];
}
- (NSDictionary *)localizedInfoDictionary {
    return [self mineTable:@"InfoPlist"];
}
- (id)objectForInfoDictionaryKey:(NSString *)key {
    return [self.localizedInfoDictionary objectForKey:key] ?: [_infoDictionary objectForKey:key];
}
- (NSString *)localizedStringForKey:(NSString *)key
                              value:(NSString *)value
                              table:(NSString *)table {
    return [self mineLocalizedStringForKey:key value:value table:table];
}
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table
                      localizations:(NSArray<NSString *> *)localizations {
    if (!key) return value ?: @"";
    NSString *name = table.length ? table : @"Localizable";
    if (localizations.count) {
        NSArray *available = self.localizations;
        NSString *language = [matchingLocalizations(available, localizations) firstObject];
        if (!language.length) language = self.developmentLocalization;
        if (!language.length && [available containsObject:@"Base"]) language = @"Base";
        if (language.length) {
            NSString *rules = [self pathForResource:name ofType:@"stringsdict" inDirectory:nil forLocalization:language];
            NSString *strings = [self pathForResource:name ofType:@"strings" inDirectory:nil forLocalization:language];
            NSString *localized = [self mineLocalizedStringForKey:key rulesPath:rules stringsPath:strings];
            if (localized) return localized;
        }
    }
    NSString *base = append(_resourcePath, name);
    NSString *localized = [self mineLocalizedStringForKey:key
        rulesPath:[base stringByAppendingPathExtension:@"stringsdict"]
        stringsPath:[base stringByAppendingPathExtension:@"strings"]];
    return localized ?: (value.length ? value : key);
}
- (BOOL)isLoaded {
    if (self == [NSBundle mainBundle])
        return YES;
    @synchronized(self) {
        if (_image)
            return YES;
        const char *path = self.executablePath.fileSystemRepresentation;
        if (!path)
            return NO;
        void *existing = dlopen(path, RTLD_NOLOAD | RTLD_LAZY);
        if (existing) {
            dlclose(existing);
            return YES;
        }
        return NO;
    }
}
- (BOOL)load {
    return [self loadAndReturnError:NULL];
}
- (BOOL)loadAndReturnError:(NSError **)e {
    if (self.loaded)
        return YES;
    @synchronized(self) {
        if (_image)
            return YES;
        NSString *exe = self.executablePath;
        _image = exe ? dlopen(exe.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL) : NULL;
        if (!_image) {
            if (e) {
                const char *diagnostic = exe ? dlerror() : NULL;
                *e = [NSError errorWithDomain:NSCocoaErrorDomain
                                         code:exe ? 3587 : 3584
                                     userInfo:@{
                                         NSFilePathErrorKey : _bundlePath,
                                         NSLocalizedDescriptionKey : diagnostic
                                             ? [NSString stringWithUTF8String:diagnostic]
                                             : @"No bundle executable"
                                     }];
            }
            return NO;
        }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSBundleDidLoadNotification
                                                        object:self];
    return YES;
}
- (Class)classNamed:(NSString *)name {
    if (!name || ![self load])
        return Nil;
    Class cls = NSClassFromString(name);
    return cls && [NSBundle bundleForClass:cls] == self ? cls : Nil;
}
- (Class)principalClass {
    NSString *name = [_infoDictionary objectForKey:@"NSPrincipalClass"];
    return name ? [self classNamed:name] : Nil;
}
- (void)dealloc {
    [_localizations release];
    [_preferredLocalizations release];
    [_languagePreferences release];
    [_strings release];
    [_mainImage release];
    [_bundlePath release];
    [_contents release];
    [_resourcePath release];
    [_infoDictionary release];
    [super dealloc];
}
@end
