/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSPathUtilities.h>
#include <errno.h>
#include <pwd.h>
#include <string.h>
#include <unistd.h>
#include <vector>
namespace {
NSUInteger trimmed(NSString *s) {
    NSUInteger n = s.length;
    while (n > 1 && [s characterAtIndex:n - 1] == '/')
        n--;
    return n;
}
NSUInteger slash(NSString *s, NSUInteger n) {
    while (n && [s characterAtIndex:n - 1] != '/')
        --n;
    return n;
}
NSString *env(const char *name) {
    const char *s = getenv(name);
    return s && *s ? [NSString stringWithUTF8String:s] : nil;
}
NSString *account(NSString *user, int field) {
    for (size_t n = 1024;; n *= 2) {
        std::vector<char> buf(n);
        struct passwd entry, *found = NULL;
        int rc = user ? getpwnam_r(user.UTF8String, &entry, buf.data(), n, &found)
                      : getpwuid_r(getuid(), &entry, buf.data(), n, &found);
        if (rc == ERANGE && n < SIZE_MAX / 2)
            continue;
        if (rc || !found)
            return nil;
        const char *s = field == 0 ? entry.pw_dir : field == 1 ? entry.pw_name : entry.pw_gecos;
        return s ? [NSString stringWithUTF8String:s] : nil;
    }
}
} // namespace
NSString *NSHomeDirectory(void) {
    return env("HOME") ?: account(nil, 0);
}
NSString *NSHomeDirectoryForUser(NSString *user) {
    return user ? account(user, 0) : NSHomeDirectory();
}
NSString *NSUserName(void) {
    return account(nil, 1);
}
NSString *NSFullUserName(void) {
    return account(nil, 2) ?: NSUserName();
}
NSString *NSTemporaryDirectory(void) {
    NSString *p = env("TMPDIR") ?: @"/tmp";
    return [p hasSuffix:@"/"] ? p : [p stringByAppendingString:@"/"];
}
NSString *mineUserXDGBase(BOOL cache, BOOL expand, BOOL *usesXDG) {
    NSString *base=env(cache ? "XDG_CACHE_HOME" : "XDG_DATA_HOME");
    *usesXDG=[base hasPrefix:@"/"];
    return *usesXDG ? base : (expand ? NSHomeDirectory() : @"~");
}
NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory dir, NSSearchPathDomainMask domains,
                                                         BOOL expand) {
    NSMutableArray *paths = [NSMutableArray array];
    NSString *leaf = nil;
    switch (dir) {
    case NSUserDirectory:
        if (domains & NSLocalDomainMask) {
            NSString *users = NSHomeDirectory().stringByDeletingLastPathComponent;
            [paths addObject:users.length ? users : @"/Users"];
        }
        if (domains & NSNetworkDomainMask)
            [paths addObject:@"/Network/Users"];
        return [[paths copy] autorelease];
    case NSApplicationDirectory:
        leaf = @"Applications";
        break;
    case NSLibraryDirectory:
        leaf = @"Library";
        break;
    case NSDocumentDirectory:
        leaf = @"Documents";
        break;
    case NSDesktopDirectory:
        leaf = @"Desktop";
        break;
    case NSCachesDirectory:
        leaf = @"Library/Caches";
        break;
    case NSApplicationSupportDirectory:
        leaf = @"Library/Application Support";
        break;
    case NSDownloadsDirectory:
        leaf = @"Downloads";
        break;
    case NSMoviesDirectory:
        leaf = @"Movies";
        break;
    case NSMusicDirectory:
        leaf = @"Music";
        break;
    case NSPicturesDirectory:
        leaf = @"Pictures";
        break;
    case NSSharedPublicDirectory:
        leaf = @"Public";
        break;
    default:
        return @[];
    }
    if (domains & NSUserDomainMask) {
        NSString *userPath = nil;
        if (dir == NSCachesDirectory || dir == NSApplicationSupportDirectory) {
            BOOL cache = dir == NSCachesDirectory;
            BOOL usesXDG=NO;
            NSString *base=mineUserXDGBase(cache,expand,&usesXDG);
            if (!usesXDG)
                base = [base stringByAppendingPathComponent:cache ? @".cache" : @".local/share"];
            userPath = [base stringByAppendingPathComponent:@"mine"];
        } else
            userPath = [(expand ? NSHomeDirectory() : @"~") stringByAppendingPathComponent:leaf];
        if (userPath)
            [paths addObject:userPath];
    }
    if (dir == NSApplicationDirectory || dir == NSLibraryDirectory || dir == NSCachesDirectory ||
        dir == NSApplicationSupportDirectory) {
        if (domains & NSLocalDomainMask)
            [paths addObject:[@"/" stringByAppendingPathComponent:leaf]];
        if (domains & NSNetworkDomainMask)
            [paths addObject:[@"/Network" stringByAppendingPathComponent:leaf]];
        if (domains & NSSystemDomainMask)
            [paths addObject:[@"/System" stringByAppendingPathComponent:leaf]];
    }
    return [[paths copy] autorelease];
}
@implementation NSString (NSStringPathExtensions)
- (BOOL)isAbsolutePath {
    return self.length && ([self characterAtIndex:0] == '/' || [self characterAtIndex:0] == '~');
}
- (NSArray *)pathComponents {
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger n = self.length;
    if (n && [self characterAtIndex:0] == '/')
        [parts addObject:@"/"];
    for (NSString *part in [self componentsSeparatedByString:@"/"])
        if (part.length)
            [parts addObject:part];
    if (n > 1 && [self characterAtIndex:n - 1] == '/')
        [parts addObject:@"/"];
    return [[parts copy] autorelease];
}
+ (NSString *)pathWithComponents:(NSArray *)components {
    NSString *path = @"";
    for (NSString *part in components) {
        if ([part isEqual:@"/"]) {
            if (!path.length)
                path = @"/";
            else if (![path hasSuffix:@"/"])
                path = [path stringByAppendingString:@"/"];
        } else
            path = [path stringByAppendingPathComponent:part];
    }
    return path;
}
- (NSString *)lastPathComponent {
    NSUInteger n = trimmed(self);
    if (n == 1 && [self characterAtIndex:0] == '/')
        return @"/";
    NSUInteger start = slash(self, n);
    return [self substringWithRange:NSMakeRange(start, n - start)];
}
- (NSString *)stringByDeletingLastPathComponent {
    NSUInteger n = trimmed(self), cut = slash(self, n);
    while (cut > 1 && [self characterAtIndex:cut - 1] == '/')
        cut--;
    return [self substringToIndex:cut];
}
- (NSString *)pathExtension {
    NSString *name = self.lastPathComponent;
    NSRange dot = [name rangeOfString:@"." options:(NSStringCompareOptions)(NSBackwardsSearch | NSLiteralSearch)];
    if (dot.location == NSNotFound || !dot.location || [name isEqual:@".."])
        return @"";
    return [name substringFromIndex:dot.location + 1];
}
- (NSString *)stringByDeletingPathExtension {
    NSUInteger n = trimmed(self);
    NSString *last = self.lastPathComponent;
    NSRange dot = [last rangeOfString:@"." options:(NSStringCompareOptions)(NSBackwardsSearch | NSLiteralSearch)];
    if (dot.location == NSNotFound || !dot.location || [last isEqual:@".."])
        return [self substringToIndex:n];
    return [self substringToIndex:n - last.length + dot.location];
}
- (NSString *)stringByAppendingPathComponent:(NSString *)part {
    if (!part)
        mineRaise(NSInvalidArgumentException, @"Missing path component");
    if (!self.length)
        return [[part copy] autorelease];
    if (!part.length)
        return [[self copy] autorelease];
    NSUInteger i = 0;
    while (i < part.length && [part characterAtIndex:i] == '/')
        i++;
    NSString *base = [self substringToIndex:trimmed(self)];
    if (![base hasSuffix:@"/"])
        base = [base stringByAppendingString:@"/"];
    return [base stringByAppendingString:[part substringFromIndex:i]];
}
- (NSString *)stringByAppendingPathExtension:(NSString *)ext {
    if (!self.length || !ext || [ext hasPrefix:@"/"] || [self isEqual:@"/"])
        return nil;
    return [[[self substringToIndex:trimmed(self)] stringByAppendingString:@"."]
        stringByAppendingString:ext];
}
- (NSString *)stringByExpandingTildeInPath {
    if (!self.length || [self characterAtIndex:0] != '~')
        return [[self copy] autorelease];
    NSRange cut = [self rangeOfString:@"/" options:NSLiteralSearch];
    NSUInteger n = cut.location == NSNotFound ? self.length : cut.location;
    NSString *home = n == 1
                         ? NSHomeDirectory()
                         : NSHomeDirectoryForUser([self substringWithRange:NSMakeRange(1, n - 1)]);
    return home ? [home stringByAppendingString:[self substringFromIndex:n]]
                : [[self copy] autorelease];
}
- (NSString *)stringByAbbreviatingWithTildeInPath {
    NSString *home = NSHomeDirectory();
    if (!home.length)
        return [[self copy] autorelease];
    if ([self isEqual:home])
        return @"~";
    if ([self hasPrefix:[home stringByAppendingString:@"/"]])
        return [@"~" stringByAppendingString:[self substringFromIndex:home.length]];
    return [[self copy] autorelease];
}
- (NSString *)stringByStandardizingPath {
    NSString *path = self.stringByExpandingTildeInPath;
    BOOL absolute = path.length && [path characterAtIndex:0] == '/';
    NSMutableArray *stack = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (!part.length || [part isEqual:@"."])
            continue;
        if ([part isEqual:@".."] && absolute) {
            if (stack.count)
                [stack removeLastObject];
            continue;
        }
        [stack addObject:part];
    }
    NSString *result = [stack componentsJoinedByString:@"/"];
    return absolute ? [@"/" stringByAppendingString:result] : result;
}
- (NSString *)stringByResolvingSymlinksInPath {
    NSString *expanded = self.stringByExpandingTildeInPath;
    const char *p = expanded.fileSystemRepresentation;
    char *path = p ? realpath(p, NULL) : NULL;
    if (!path)
        return expanded.stringByStandardizingPath;
    NSString *result = [NSString stringWithUTF8String:path];
    free(path);
    return result;
}
- (NSArray *)stringsByAppendingPaths:(NSArray *)paths {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:paths.count];
    for (NSString *p in paths)
        [out addObject:[self stringByAppendingPathComponent:p]];
    return [[out copy] autorelease];
}
- (const char *)fileSystemRepresentation {
    const char *p = self.UTF8String;
    return p && strlen(p) == [self lengthOfBytesUsingEncoding:NSUTF8StringEncoding] ? p : NULL;
}
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)n {
    const char *p = self.fileSystemRepresentation;
    if (!p || !buffer || strlen(p) >= n)
        return NO;
    memcpy(buffer, p, strlen(p) + 1);
    return YES;
}
@end
