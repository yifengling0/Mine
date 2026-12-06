/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSBundle.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSUserDefaults.h>
#import <Foundation/NSURL.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
NSString *const NSGlobalDomain = @"NSGlobalDomain", *const NSArgumentDomain = @"NSArgumentDomain",
                *const NSRegistrationDomain = @"NSRegistrationDomain";
NSNotificationName const NSUserDefaultsDidChangeNotification =
    @"NSUserDefaultsDidChangeNotification";
static NSUserDefaults *standard;
static NSMutableDictionary *pending;
@interface MinePreferenceFile : NSObject {
@public
    struct stat metadata;
    NSDictionary *values;
}
@end
@implementation MinePreferenceFile
- (void)dealloc { [values release]; [super dealloc]; }
@end
static NSMutableDictionary *preferenceFiles;
static BOOL samePreferenceFile(const struct stat *a,const struct stat *b) {
    return a->st_dev==b->st_dev && a->st_ino==b->st_ino && a->st_size==b->st_size &&
        a->st_mtimespec.tv_sec==b->st_mtimespec.tv_sec && a->st_mtimespec.tv_nsec==b->st_mtimespec.tv_nsec &&
        a->st_ctimespec.tv_sec==b->st_ctimespec.tv_sec && a->st_ctimespec.tv_nsec==b->st_ctimespec.tv_nsec;
}
static NSString *domainDirectory(void) {
    NSString *root =
        NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)
            .firstObject;
    return [root stringByAppendingPathComponent:@"preferences"];
}
static NSString *encodedComponent(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || !name.length)
        return nil;
    static NSCharacterSet *safe;
    @synchronized([NSUserDefaults class]) {
        if (!safe)
            safe = [[NSCharacterSet
                characterSetWithCharactersInString:
                    @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."] retain];
    }
    return [name stringByAddingPercentEncodingWithAllowedCharacters:safe];
}
static NSString *domainPath(NSString *name) {
    NSString *component=encodedComponent(name);
    return component ? [domainDirectory() stringByAppendingPathComponent:[component stringByAppendingString:@".plist"]] : nil;
}
static NSArray *pathsForRoot(NSString *root, NSString *suffix, NSString *domain, BOOL shared, NSString *host) {
    NSString *component=encodedComponent(domain);
    if (!component) return @[];
    NSString *file=[component stringByAppendingString:@".plist"];
    if (host) {
        NSString *machine=encodedComponent(host);
        if (!machine) return @[];
        file=[@"ByHost" stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@.plist",component,machine]];
    }
    if (!shared) return @[[[root stringByAppendingPathComponent:suffix] stringByAppendingPathComponent:file]];
    NSMutableArray *result=[NSMutableArray array];
    for (NSString *path in [root componentsSeparatedByString:@":"]) {
        if (path.isAbsolutePath) [result addObject:[[path stringByAppendingPathComponent:@"mine/preferences"] stringByAppendingPathComponent:file]];
    }
    return result;
}
static NSArray *exactPaths(NSString *domain, NSString *user, BOOL shared, NSString *host) {
    NSString *root=nil, *suffix=nil;
    if (shared) {
        const char *dirs=getenv("XDG_CONFIG_DIRS");
        root=dirs && *dirs ? [NSString stringWithUTF8String:dirs] : @"/etc/xdg";
    } else if (user && ![user isEqual:NSUserName()]) {
        root=NSHomeDirectoryForUser(user);
        if (!root.length) return @[];
        suffix=@".local/share/mine/preferences";
    } else {
        BOOL usesXDG=NO;
        root=mineUserXDGBase(NO,YES,&usesXDG);
        suffix=usesXDG ? @"mine/preferences" : @".local/share/mine/preferences";
    }
    if (!root) return @[];
    // A current-user lookup may switch roots at runtime. Compare the resolved
    // base, while keeping the file contents and metadata on their usual path.
    typedef struct { NSString *domain, *root, *host, *suffix; NSArray *paths; } ResolvedPaths;
    static ResolvedPaths recent[2][2][4];
    static unsigned nextSlot[2][2];
    unsigned who=shared!=NO, where=host!=nil;
    @synchronized(NSUserDefaults.class) {
        for (unsigned i=0;i<4;i++) {
            ResolvedPaths *entry=&recent[who][where][i];
            if (entry->suffix==suffix && [domain isEqual:entry->domain] && [root isEqual:entry->root] &&
                (host==entry->host || [host isEqual:entry->host]))
                return [[entry->paths retain] autorelease];
        }
        NSArray *paths=pathsForRoot(root,suffix,domain,shared,host);
        if (paths.count) {
            ResolvedPaths *entry=&recent[who][where][nextSlot[who][where]++ % 4];
            ResolvedPaths next={[domain copy],[root copy],[host copy],suffix,[paths copy]};
            [entry->domain release]; [entry->root release]; [entry->host release]; [entry->paths release];
            *entry=next;
        }
        return paths;
    }
}
static id frozen(id obj) {
    NSError *e = nil;
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:obj
                                                           format:NSPropertyListBinaryFormat_v1_0
                                                          options:0
                                                            error:&e];
    if (!d)
        mineRaise(NSInvalidArgumentException,
                  e.localizedDescription ?: @"Invalid preference value");
    return [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL];
}
static NSDictionary *disk(NSString *path, BOOL *ok) {
    const char *file=path.fileSystemRepresentation;
    struct stat before,after;
    if (!file || stat(file,&before)<0) {
        if (ok) *ok=file && errno==ENOENT;
        if (path) [preferenceFiles removeObjectForKey:path];
        return nil;
    }
    MinePreferenceFile *cached=preferenceFiles[path];
    if (cached && samePreferenceFile(&before,&cached->metadata)) {
        if (ok) *ok=YES;
        return [[cached->values retain] autorelease];
    }
    NSError *error = nil;
    NSData *d = [NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!d) {
        if (ok)
            *ok = [error.userInfo[NSUnderlyingErrorKey] code] == ENOENT;
        return nil;
    }
    id obj = [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL];
    BOOL valid = [obj isKindOfClass:[NSDictionary class]];
    // A writer may atomically replace the file between stat() and read().
    // Publish a snapshot only when both observations identify the same version.
    if (valid && !stat(file,&after) && samePreferenceFile(&before,&after)) {
        MinePreferenceFile *entry=[MinePreferenceFile new];
        entry->metadata=after;
        entry->values=[obj retain];
        if (!preferenceFiles) preferenceFiles=[NSMutableDictionary new];
        preferenceFiles[path]=entry;
        [entry release];
    } else if (cached) {
        [preferenceFiles removeObjectForKey:path];
    }
    if (ok)
        *ok = valid;
    return valid ? obj : nil;
}
// Changes are reapplied after taking the inter-process lock. Two writers updating
// different keys never replace each other's changes with stale snapshots.
static NSDictionary *apply(NSDictionary *existing, NSArray *ops) {
    if (!ops.count) return existing;
    NSMutableDictionary *view = [[existing mutableCopy] autorelease];
    for (NSDictionary *op in ops) {
        id set = op[@"domain"];
        if (set) {
            view = set == [NSNull null] ? nil : [[set mutableCopy] autorelease];
            continue;
        }
        if (!view)
            view = [NSMutableDictionary dictionary];
        id value = op[@"value"];
        NSString *key = op[@"key"];
        if (value == [NSNull null])
            [view removeObjectForKey:key];
        else
            [view setObject:value forKey:key];
    }
    return [[view copy] autorelease];
}
static BOOL flush(NSString *path) {
    NSArray *ops = [pending objectForKey:path];
    if (!ops.count)
        return YES;
    NSString *dir = path.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:NULL])
        return NO;
    NSString *lock = [path stringByAppendingString:@".lock"];
    int fd = open(lock.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXLOCK | O_CLOEXEC, 0600);
    if (fd < 0)
        return NO;
    BOOL ok = NO;
    @try {
        NSDictionary *base = disk(path, &ok);
        if (ok) {
            NSDictionary *value = apply(base, ops);
            if (!value) {
                ok = unlink(path.fileSystemRepresentation) == 0 || errno == ENOENT;
            } else {
                NSData *data = [NSPropertyListSerialization
                    dataWithPropertyList:value
                                  format:NSPropertyListBinaryFormat_v1_0
                                 options:0
                                   error:NULL];
                ok = data && [data writeToFile:path options:NSDataWritingAtomic error:NULL];
            }
        }
        if (ok)
            [pending removeObjectForKey:path];
    } @finally {
        close(fd);
    }
    return ok;
}
static void changeAtPath(NSString *p, NSArray *operations) {
    if (!p)
        mineRaise(NSInvalidArgumentException, @"Missing preference domain");
    @synchronized([NSUserDefaults class]) {
        if (!pending)
            pending = [NSMutableDictionary new];
        NSMutableArray *ops = pending[p];
        if (!ops) {
            ops = [NSMutableArray array];
            [pending setObject:ops forKey:p];
        }
        [ops addObjectsFromArray:operations];
        flush(p);
    }
}
static void change(NSString *name, NSDictionary *operation) {
    changeAtPath(domainPath(name),@[operation]);
}
static NSDictionary *exactValues(NSString *domain,NSString *user,BOOL shared,NSString *host) {
    NSArray *paths=exactPaths(domain,user,shared,host);
    if (!paths.count) return nil;
    @synchronized(NSUserDefaults.class) {
        if (paths.count==1) {
            NSString *path=paths.firstObject;
            return apply(disk(path,NULL),pending[path]) ?: @{};
        }
        NSMutableDictionary *values=[NSMutableDictionary dictionary];
        for (NSString *path in [paths reverseObjectEnumerator]) {
            NSDictionary *view=apply(disk(path,NULL),pending[path]);
            if (view) [values addEntriesFromDictionary:view];
        }
        return [[values copy] autorelease];
    }
}
@implementation NSUserDefaults {
    NSString *_domain;
    NSMutableArray *_suites;
    NSMutableDictionary *_volatile;
}
+ (NSUserDefaults *)standardUserDefaults {
    @synchronized([NSUserDefaults class]) {
        if (!standard)
            standard = [NSUserDefaults new];
        return standard;
    }
}
+ (void)resetStandardUserDefaults {
    @synchronized([NSUserDefaults class]) {
        [standard synchronize];
        [standard autorelease];
        standard = nil;
    }
}
- (instancetype)init {
    return [self initWithSuiteName:nil];
}
- (instancetype)initWithSuiteName:(NSString *)name {
    if (name && !name.length) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        if (!name) {
            NSBundle *main=[NSBundle mainBundle];
            name=main.bundleIdentifier ?: main.executablePath.lastPathComponent ?: @"Mine";
        }
        _domain=[name copy];
        _suites = [NSMutableArray new];
        _volatile = [NSMutableDictionary new];
    }
    return self;
}
- (NSDictionary *)persistentDomainForName:(NSString *)name {
    NSString *p = domainPath(name);
    if (!p)
        return nil;
    @synchronized([NSUserDefaults class]) {
        return apply(disk(p, NULL), [pending objectForKey:p]);
    }
}
- (void)mineNotify {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification
                                                        object:self];
}
- (void)setPersistentDomain:(NSDictionary *)d forName:(NSString *)name {
    if (![d isKindOfClass:[NSDictionary class]])
        mineRaise(NSInvalidArgumentException, @"Preference domain must be a dictionary");
    change(name, @{@"domain" : frozen(d)});
    [self mineNotify];
}
- (void)removePersistentDomainForName:(NSString *)name {
    change(name, @{@"domain" : [NSNull null]});
    [self mineNotify];
}
- (NSArray *)persistentDomainNames {
    NSString *dir = domainDirectory();
    NSMutableArray *names = [NSMutableArray array];
    @synchronized([NSUserDefaults class]) {
        NSMutableArray *paths = [NSMutableArray
            arrayWithArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]
                               ?: @[]];
        for (NSString *p in pending)
            if ([p.stringByDeletingLastPathComponent isEqual:dir] &&
                ![paths containsObject:p.lastPathComponent])
                [paths addObject:p.lastPathComponent];
        for (NSString *p in paths)
            if ([p.pathExtension isEqual:@"plist"]) {
                NSString *name = p.stringByDeletingPathExtension.stringByRemovingPercentEncoding;
                if (name && [self persistentDomainForName:name])
                    [names addObject:name];
            }
    }
    return [[names copy] autorelease];
}
- (NSDictionary *)volatileDomainForName:(NSString *)name {
    @synchronized(self) {
        return [[[_volatile objectForKey:name] retain] autorelease] ?: @{};
    }
}
- (NSArray *)volatileDomainNames {
    @synchronized(self) {
        return _volatile.allKeys;
    }
}
- (void)setVolatileDomain:(NSDictionary *)d forName:(NSString *)name {
    if (![d isKindOfClass:[NSDictionary class]] || !name)
        mineRaise(NSInvalidArgumentException, @"Invalid volatile preference domain");
    @synchronized(self) {
        [_volatile setObject:frozen(d) forKey:name];
    }
}
- (void)removeVolatileDomainForName:(NSString *)name {
    @synchronized(self) {
        [_volatile removeObjectForKey:name];
    }
}
- (void)registerDefaults:(NSDictionary *)d {
    if (!d)
        return;
    @synchronized(self) {
        NSMutableDictionary *values = [NSMutableDictionary
            dictionaryWithDictionary:[self volatileDomainForName:NSRegistrationDomain]];
        [values addEntriesFromDictionary:frozen(d)];
        [_volatile setObject:[[values copy] autorelease] forKey:NSRegistrationDomain];
    }
}
- (void)addSuiteNamed:(NSString *)name {
    if (name.length)
        @synchronized(self) {
            [_suites removeObject:name];
            [_suites insertObject:name atIndex:0];
        }
}
- (void)removeSuiteNamed:(NSString *)name {
    @synchronized(self) {
        [_suites removeObject:name];
    }
}
- (NSArray *)mineSearch {
    @synchronized(self) {
        NSMutableArray *names = [NSMutableArray arrayWithObjects:NSArgumentDomain, _domain, nil];
        [names addObjectsFromArray:_suites];
        [names addObject:NSGlobalDomain];
        [names addObject:NSRegistrationDomain];
        return [[names copy] autorelease];
    }
}
- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *name in [[self mineSearch] reverseObjectEnumerator]) {
        NSDictionary *p = ([name isEqual:NSArgumentDomain] || [name isEqual:NSRegistrationDomain])
                              ? nil
                              : [self persistentDomainForName:name];
        if (p)
            [values addEntriesFromDictionary:p];
        [values addEntriesFromDictionary:[self volatileDomainForName:name]];
    }
    return [[values copy] autorelease];
}
- (NSDictionary *)mineValuesForUser:(NSString *)user shared:(BOOL)shared host:(NSString *)host {
    return exactValues(_domain,user,shared,host);
}
- (void)mineSetValues:(NSDictionary *)values remove:(NSArray *)remove user:(NSString *)user shared:(BOOL)shared host:(NSString *)host {
    NSMutableArray *operations=[NSMutableArray array];
    for (NSString *key in values) {
        if (![key isKindOfClass:NSString.class]) mineRaise(NSInvalidArgumentException,@"Expected a preference key");
        [operations addObject:@{@"key":key,@"value":frozen(values[key])}];
    }
    for (NSString *key in remove) {
        if (![key isKindOfClass:NSString.class]) mineRaise(NSInvalidArgumentException,@"Expected a preference key");
        [operations addObject:@{@"key":key,@"value":NSNull.null}];
    }
    NSString *path=exactPaths(_domain,user,shared,host).firstObject;
    if (path && operations.count) { changeAtPath(path,operations);[self mineNotify]; }
}
- (BOOL)mineSynchronizeUser:(NSString *)user shared:(BOOL)shared host:(NSString *)host {
    NSString *path=exactPaths(_domain,user,shared,host).firstObject;
    @synchronized(NSUserDefaults.class) { return path && flush(path); }
}
- (BOOL)mineSynchronizeAppPreferences {
    NSArray *names=[self mineSearch];
    NSString *host=NSProcessInfo.processInfo.hostName;
    @synchronized(NSUserDefaults.class) {
        if (!pending.count) return YES;
        BOOL success=YES;
        for (NSString *name in names) {
            if ([name isEqual:NSArgumentDomain] || [name isEqual:NSRegistrationDomain]) continue;
            for (unsigned shared=0;shared<2;++shared) {
                NSString *path=exactPaths(name,nil,shared,nil).firstObject;
                if (path && !flush(path)) success=NO;
                if (host.length) {
                    path=exactPaths(name,nil,shared,host).firstObject;
                    if (path && !flush(path)) success=NO;
                }
            }
        }
        return success;
    }
}
- (id)mineCopyAppValueForKey:(NSString *)key {
    NSArray *names=[self mineSearch];
    NSString *host=NSProcessInfo.processInfo.hostName;
    for (unsigned shared=0;shared<2;++shared) {
        for (NSString *name in names) {
            if ([name isEqual:NSArgumentDomain] || [name isEqual:NSRegistrationDomain]) continue;
            id value=host.length ? exactValues(name,nil,shared,host)[key] : nil;
            if (!value) value=exactValues(name,nil,shared,nil)[key];
            if (value) return [value retain];
        }
    }
    return nil;
}
- (id)mineObjectForKey:(NSString *)key ignoringApplicationValue:(BOOL)skip {
    if (!key)
        return nil;
    for (NSString *name in [self mineSearch]) {
        id v = [self volatileDomainForName:name][key];
        if (v)
            return v;
        if (![name isEqual:NSArgumentDomain] && ![name isEqual:NSRegistrationDomain]) {
            v = skip && [name isEqual:_domain] ? nil : [self persistentDomainForName:name][key];
            if (v)
                return v;
        }
    }
    return nil;
}
- (id)objectForKey:(NSString *)key { return [self mineObjectForKey:key ignoringApplicationValue:NO]; }
- (BOOL)objectIsForcedForKey:(NSString *)key {
    return [self objectIsForcedForKey:key inDomain:NSBundle.mainBundle.bundleIdentifier];
}
- (BOOL)objectIsForcedForKey:(NSString *)key inDomain:(NSString *)domain {
    // Mine preference stores have no configuration-profile managed domains.
    (void)key;
    (void)domain;
    return NO;
}
/* The controller can stage a removal without temporarily mutating the store. */
- (id)mineValueAfterRemovingKey:(NSString *)key {
    return [self mineObjectForKey:key ignoringApplicationValue:YES];
}
- (id)mineFrozenPreferenceValue:(id)value { return frozen(value); }
- (id)valueForKey:(NSString *)key {
    return [self objectForKey:key];
}
- (void)setValue:(id)v forKey:(NSString *)key {
    [self setObject:v forKey:key];
}
- (void)setObject:(id)v forKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]])
        mineRaise(NSInvalidArgumentException, @"Expected a preference key");
    change(_domain, @{@"key" : key, @"value" : v ? frozen(v) : [NSNull null]});
    [self mineNotify];
}
- (void)removeObjectForKey:(NSString *)key {
    [self setObject:nil forKey:key];
}
- (NSString *)stringForKey:(NSString *)key {
    id v = [self objectForKey:key];
    if ([v isKindOfClass:[NSString class]])
        return v;
    return [v isKindOfClass:[NSNumber class]] ? [v stringValue] : nil;
}
- (NSArray *)arrayForKey:(NSString *)key {
    id v = [self objectForKey:key];
    return [v isKindOfClass:[NSArray class]] ? v : nil;
}
- (NSArray *)stringArrayForKey:(NSString *)key {
    NSArray *a = [self arrayForKey:key];
    for (id v in a)
        if (![v isKindOfClass:[NSString class]])
            return nil;
    return a;
}
- (NSDictionary *)dictionaryForKey:(NSString *)key {
    id v = [self objectForKey:key];
    return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}
- (NSData *)dataForKey:(NSString *)key {
    id v = [self objectForKey:key];
    return [v isKindOfClass:[NSData class]] ? v : nil;
}
- (NSURL *)URLForKey:(NSString *)key {
    id value = [self objectForKey:key];
    if ([value isKindOfClass:NSString.class])
        return [value length] ? [NSURL fileURLWithPath:value] : nil;
    if (![value isKindOfClass:NSData.class]) return nil;
    return [NSURL URLByResolvingBookmarkData:value
                                    options:NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting
                              relativeToURL:nil bookmarkDataIsStale:NULL error:NULL];
}
- (void)setURL:(NSURL *)value forKey:(NSString *)key {
    if (!value) {
        [self removeObjectForKey:key];
    } else if (value.isFileURL) {
        NSString *path = value.filePathURL.path;
        if (path) [self setObject:path forKey:key];
    } else {
        NSData *bookmark = [value bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark
                       includingResourceValuesForKeys:nil relativeToURL:nil error:NULL];
        if (bookmark) [self setObject:bookmark forKey:key];
    }
}
#define SCALAR(Name, prop, T)                                                                      \
    -(T)prop##ForKey : (NSString *)key {                                                           \
        id v = [self objectForKey:key];                                                            \
        return [v respondsToSelector:@selector(prop##Value)] ? [v prop##Value] : 0;                \
    }                                                                                              \
    -(void)set##Name : (T)v forKey : (NSString *)key {                                             \
        [self setObject:@(v) forKey:key];                                                          \
    }
SCALAR(Bool, bool, BOOL)
    SCALAR(Integer, integer, NSInteger) SCALAR(Float, float, float) SCALAR(Double, double, double)
#undef SCALAR
    - (BOOL)synchronize {
    @synchronized([NSUserDefaults class]) {
        BOOL ok = YES;
        for (NSString *path in pending.allKeys) {
            if (!flush(path))
                ok = NO;
        }
        return ok;
    }
}
- (void)dealloc {
    [_domain release];
    [_suites release];
    [_volatile release];
    [super dealloc];
}
@end
