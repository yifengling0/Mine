/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSURLSession.h>
#import <objc/runtime.h>
#include <string.h>
static NSString *filePath(NSURL *url) {
    return url.fileSystemRepresentation ? url.path : nil;
}
@implementation NSData (NSDataURL)
+ (instancetype)dataWithContentsOfURL:(NSURL *)u {
    return [[[self alloc] initWithContentsOfURL:u] autorelease];
}
+ (instancetype)dataWithContentsOfURL:(NSURL *)u options:(NSDataReadingOptions)opts error:(NSError **)e {
    return [[[self alloc] initWithContentsOfURL:u options:opts error:e] autorelease];
}
- (instancetype)initWithContentsOfURL:(NSURL *)u {
    return [self initWithContentsOfURL:u options:0 error:NULL];
}
- (instancetype)initWithContentsOfURL:(NSURL *)u options:(NSDataReadingOptions)opts error:(NSError **)e {
    NSString *scheme = u.scheme.lowercaseString;
    if ([scheme isEqual:@"http"] || [scheme isEqual:@"https"]) {
        NSURLResponse *response = nil;
        NSData *data = [NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:u]
                                             returningResponse:&response
                                                         error:e];
        if ([response isKindOfClass:NSHTTPURLResponse.class] &&
            [(NSHTTPURLResponse *)response statusCode] >= 400) {
            if (e)
                *e = [NSError errorWithDomain:NSURLErrorDomain
                                         code:-1011
                                     userInfo:@{NSURLErrorKey : u}];
            data = nil;
        }
        if (!data) {
            [self release];
            return nil;
        }
        return [self initWithData:data];
    }
    NSString *p = filePath(u);
    if (!p) {
        [self release];
        if (e)
            *e = [NSError errorWithDomain:NSURLErrorDomain
                                     code:-1002
                                 userInfo:u ? @{NSURLErrorKey : u} : nil];
        return nil;
    }
    return [self initWithContentsOfFile:p options:opts error:e];
}
- (BOOL)writeToURL:(NSURL *)u atomically:(BOOL)b {
    return [self writeToURL:u options:b ? NSDataWritingAtomic : 0 error:NULL];
}
- (BOOL)writeToURL:(NSURL *)u options:(NSDataWritingOptions)opts error:(NSError **)e {
    NSString *p = filePath(u);
    if (!p) {
        if (e)
            *e = [NSError errorWithDomain:NSURLErrorDomain
                                     code:-1002
                                 userInfo:u ? @{NSURLErrorKey : u} : nil];
        return NO;
    }
    return [self writeToFile:p options:opts error:e];
}
@end
static id readList(NSData *d, Class type, NSUInteger options, NSError **error) {
    id obj = d ? [NSPropertyListSerialization propertyListWithData:d
                                                           options:options
                                                            format:NULL
                                                             error:error]
               : nil;
    if (obj && ![obj isKindOfClass:type] && error)
        *error = [NSError
            errorWithDomain:NSCocoaErrorDomain
                       code:3840
                   userInfo:@{
                       NSLocalizedDescriptionKey : @"Unexpected top-level property list class"
                   }];
    return [obj isKindOfClass:type] ? obj : nil;
}
static BOOL writeList(id obj, NSString *p, BOOL atomic) {
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:obj
                                                           format:NSPropertyListXMLFormat_v1_0
                                                          options:0
                                                            error:NULL];
    return p && [d writeToFile:p atomically:atomic];
}
#define COLLECTION_CONTENTS(type, method)                                                          \
    +(instancetype)method##WithContentsOfFile : (NSString *)p {                                    \
        return [[[self alloc] initWithContentsOfFile:p] autorelease];                              \
    }                                                                                              \
    +(instancetype)method##WithContentsOfURL : (NSURL *)u {                                        \
        return [[[self alloc] initWithContentsOfURL:u] autorelease];                               \
    }                                                                                              \
    -(instancetype)initWithContentsOfURL : (NSURL *)u {                                            \
        return [self initWithContentsOfURL:u error:NULL];                                          \
    }                                                                                              \
    +(instancetype)method##WithContentsOfURL : (NSURL *)u error : (NSError **)error {              \
        return [[[self alloc] initWithContentsOfURL:u error:error] autorelease];                   \
    }                                                                                              \
    -(instancetype)initWithContentsOfURL : (NSURL *)u error : (NSError **)error {                  \
        NSUInteger opts=[self isKindOfClass:NSMutable##type.class]                                 \
            ? NSPropertyListMutableContainers : NSPropertyListImmutable;                          \
        id obj = readList([NSData dataWithContentsOfURL:u options:0 error:error], NS##type.class,  \
                          opts, error);                                                            \
        if (!obj) {                                                                                \
            [self release];                                                                        \
            return nil;                                                                            \
        }                                                                                          \
        if (object_getClass(self)==objc_getClass("MineStored" #type) ||                           \
            object_getClass(self)==objc_getClass("MineStoredMutable" #type)) {                    \
            [obj retain]; [self release]; return obj;                                              \
        }                                                                                          \
        return [self initWith##type:obj];                                                          \
    }                                                                                              \
    -(instancetype)initWithContentsOfFile : (NSString *)p {                                        \
        NSUInteger opts=[self isKindOfClass:NSMutable##type.class]                                 \
            ? NSPropertyListMutableContainers : NSPropertyListImmutable;                          \
        id obj = readList(p ? [NSData dataWithContentsOfFile:p] : nil, [NS##type class], opts, NULL); \
        if (!obj) {                                                                                \
            [self release];                                                                        \
            return nil;                                                                            \
        }                                                                                          \
        if (object_getClass(self)==objc_getClass("MineStored" #type) ||                           \
            object_getClass(self)==objc_getClass("MineStoredMutable" #type)) {                    \
            [obj retain]; [self release]; return obj;                                              \
        }                                                                                          \
        return [self initWith##type:obj];                                                          \
    }                                                                                              \
    -(BOOL)writeToFile : (NSString *)p atomically : (BOOL)b {                                      \
        return writeList(self, p, b);                                                              \
    }                                                                                              \
    -(BOOL)writeToURL : (NSURL *)u atomically : (BOOL)b {                                          \
        return writeList(self, filePath(u), b);                                                    \
    }
@implementation NSArray (NSArrayFileContents)
COLLECTION_CONTENTS(Array, array)
@end
@implementation NSDictionary (NSDictionaryFileContents)
COLLECTION_CONTENTS(Dictionary, dictionary)
@end
static void encodingError(NSError **e, NSString *p, BOOL writing) {
    if (e)
        *e = [NSError errorWithDomain:NSCocoaErrorDomain
                                 code:writing ? 517 : 261
                             userInfo:p ? @{NSFilePathErrorKey : p} : nil];
}
@implementation NSString (NSStringFileContents)
+ (instancetype)stringWithContentsOfFile:(NSString *)p
                                encoding:(NSStringEncoding)enc
                                   error:(NSError **)e {
    return [[[self alloc] initWithContentsOfFile:p encoding:enc error:e] autorelease];
}
+ (instancetype)stringWithContentsOfURL:(NSURL *)u
                               encoding:(NSStringEncoding)enc
                                  error:(NSError **)e {
    return [[[self alloc] initWithContentsOfURL:u encoding:enc error:e] autorelease];
}
+ (instancetype)stringWithContentsOfFile:(NSString *)p
                            usedEncoding:(NSStringEncoding *)enc
                                   error:(NSError **)e {
    return [[[self alloc] initWithContentsOfFile:p usedEncoding:enc error:e] autorelease];
}
+ (instancetype)stringWithContentsOfURL:(NSURL *)u
                           usedEncoding:(NSStringEncoding *)enc
                                  error:(NSError **)e {
    return [[[self alloc] initWithContentsOfURL:u usedEncoding:enc error:e] autorelease];
}
- (instancetype)mineInitWithFileData:(NSData *)d
                                path:(NSString *)p
                            encoding:(NSStringEncoding)enc
                               error:(NSError **)e {
    if (!d) {
        [self release];
        return nil;
    }
    const uint8_t *bytes = d.bytes;
    NSUInteger n = d.length;
    if (enc == NSUTF8StringEncoding && n >= 3 && !memcmp(bytes, "\xef\xbb\xbf", 3)) {
        bytes += 3;
        n -= 3;
    }
    self = [self initWithBytes:bytes length:n encoding:enc];
    if (!self)
        encodingError(e, p, NO);
    return self;
}
- (instancetype)initWithContentsOfFile:(NSString *)p
                              encoding:(NSStringEncoding)enc
                                 error:(NSError **)e {
    return [self mineInitWithFileData:[NSData dataWithContentsOfFile:p options:0 error:e]
                                 path:p
                             encoding:enc
                                error:e];
}
- (instancetype)initWithContentsOfURL:(NSURL *)u
                             encoding:(NSStringEncoding)enc
                                error:(NSError **)e {
    return [self mineInitWithFileData:[NSData dataWithContentsOfURL:u options:0 error:e]
                                 path:u.path
                             encoding:enc
                                error:e];
}
- (instancetype)mineInitDetecting:(NSData *)d
                             path:(NSString *)p
                     usedEncoding:(NSStringEncoding *)used
                            error:(NSError **)e {
    const uint8_t *b = d.bytes;
    NSStringEncoding enc = NSUTF8StringEncoding;
    if (d.length >= 4 && (!memcmp(b, "\x00\x00\xfe\xff", 4) || !memcmp(b, "\xff\xfe\x00\x00", 4)))
        enc = 0x8c000100u; // NSUTF32StringEncoding
    else if (d.length >= 2 && (!memcmp(b, "\xfe\xff", 2) || !memcmp(b, "\xff\xfe", 2)))
        enc = NSUTF16StringEncoding;
    self = [self mineInitWithFileData:d path:p encoding:enc error:e];
    if (self && used)
        *used = enc;
    return self;
}
- (instancetype)initWithContentsOfFile:(NSString *)p
                          usedEncoding:(NSStringEncoding *)used
                                 error:(NSError **)e {
    return [self mineInitDetecting:[NSData dataWithContentsOfFile:p options:0 error:e]
                              path:p
                      usedEncoding:used
                             error:e];
}
- (instancetype)initWithContentsOfURL:(NSURL *)u
                         usedEncoding:(NSStringEncoding *)used
                                error:(NSError **)e {
    return [self mineInitDetecting:[NSData dataWithContentsOfURL:u options:0 error:e]
                              path:u.path
                      usedEncoding:used
                             error:e];
}
- (BOOL)writeToFile:(NSString *)p
         atomically:(BOOL)b
           encoding:(NSStringEncoding)enc
              error:(NSError **)e {
    NSData *d = [self dataUsingEncoding:enc];
    if (!d) {
        encodingError(e, p, YES);
        return NO;
    }
    return [d writeToFile:p options:b ? NSDataWritingAtomic : 0 error:e];
}
- (BOOL)writeToURL:(NSURL *)u
        atomically:(BOOL)b
          encoding:(NSStringEncoding)enc
             error:(NSError **)e {
    NSData *d = [self dataUsingEncoding:enc];
    if (!d) {
        encodingError(e, u.path, YES);
        return NO;
    }
    return [d writeToURL:u options:b ? NSDataWritingAtomic : 0 error:e];
}
@end
