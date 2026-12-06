/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import "CFPrivate.h"
#import <Foundation/NSDictionary.h>
#import <Foundation/NSException.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSStream.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSUUID.h>
#import <Foundation/NSUserDefaults.h>
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>
#include <errno.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/xattr.h>
#include <sys/stat.h>
#include <unistd.h>
#include <mine/file_abi.h>
#include <mine/guest_identity.h>

// Initialize the selected target before any dependent image initializer.
double kCFCoreFoundationVersionNumber = 0;
__attribute__((constructor)) static void mineInitializeCFVersion(void) {
    kCFCoreFoundationVersionNumber=mine_guest_identity_profile()->cf_version;
}



CFPropertyListRef CFPropertyListCreateWithData(CFAllocatorRef allocator, CFDataRef data,
                                              CFOptionFlags options, CFPropertyListFormat *format,
                                              CFErrorRef *error) {
    @autoreleasepool {
        NSError *failure = nil;
        id result = nil;
        NSPropertyListFormat detected = 0;
        if (!mineCFSystemAllocator(allocator) || ![(id)data isKindOfClass:NSData.class] ||
            options > kCFPropertyListMutableContainersAndLeaves) {
            failure = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil];
        } else {
            result = [NSPropertyListSerialization propertyListWithData:(NSData *)data options:options
                                                               format:&detected error:&failure];
        }
        if (result && format)
            *format = (CFPropertyListFormat)detected;
        if (error)
            *error = (CFErrorRef)[failure retain];
        return (CFPropertyListRef)[result retain];
    }
}
CFPropertyListRef CFPropertyListCreateFromXMLData(CFAllocatorRef allocator, CFDataRef data,
                                                CFOptionFlags options, CFStringRef *errorString) {
    CFErrorRef error = NULL;
    CFPropertyListRef result = CFPropertyListCreateWithData(allocator, data, options, NULL, &error);
    if (errorString) *errorString = error ? CFErrorCopyDescription(error) : NULL;
    if (error) CFRelease(error);
    return result;
}
CFDataRef CFPropertyListCreateData(CFAllocatorRef allocator, CFPropertyListRef propertyList,
                                   CFPropertyListFormat format, CFOptionFlags options, CFErrorRef *error) {
    (void)options;
    @autoreleasepool {
        NSError *failure = nil;
        NSData *data = nil;
        if (!mineCFSystemAllocator(allocator) || !propertyList) {
            failure = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil];
        } else {
            data = [NSPropertyListSerialization dataWithPropertyList:(id)propertyList
                                                              format:(NSPropertyListFormat)format
                                                             options:0 error:&failure];
        }
        if (error)
            *error = (CFErrorRef)[failure retain];
        return (CFDataRef)[data retain];
    }
}

static CFErrorRef propertyStreamError(NSStream *stream, BOOL writing) {
    NSDictionary *details = stream.streamError ? @{NSUnderlyingErrorKey: stream.streamError} : nil;
    return (CFErrorRef)[[NSError alloc] initWithDomain:NSCocoaErrorDomain code:writing ? 3851 : 3842 userInfo:details];
}

CFPropertyListRef CFPropertyListCreateWithStream(CFAllocatorRef allocator, CFReadStreamRef stream,
                                                CFIndex length, CFOptionFlags options,
                                                CFPropertyListFormat *format, CFErrorRef *error) {
    @autoreleasepool {
        if (error) *error = NULL;
        if (!mineCFSystemAllocator(allocator) || length < 0 || ![(id)stream isKindOfClass:NSInputStream.class] ||
            options > kCFPropertyListMutableContainersAndLeaves) {
            if (error) *error = propertyStreamError(nil, NO);
            return NULL;
        }
        NSMutableData *data = [NSMutableData data];
        UInt8 bytes[8192];
        CFIndex remaining = length ? length : LONG_MAX;
        while (remaining > 0) {
            CFIndex requested = remaining < (CFIndex)sizeof(bytes) ? remaining : sizeof(bytes);
            CFIndex read = CFReadStreamRead(stream, bytes, requested);
            if (read < 0) {
                if (error) *error = propertyStreamError((id)stream, NO);
                return NULL;
            }
            if (!read) break;
            [data appendBytes:bytes length:read];
            remaining -= read;
        }
        return CFPropertyListCreateWithData(allocator, (CFDataRef)data, options, format, error);
    }
}

CFIndex CFPropertyListWrite(CFPropertyListRef list, CFWriteStreamRef stream,
                            CFPropertyListFormat format, CFOptionFlags options, CFErrorRef *error) {
    @autoreleasepool {
        if (error) *error = NULL;
        if (![(id)stream isKindOfClass:NSOutputStream.class]) {
            if (error) *error = propertyStreamError(nil, YES);
            return 0;
        }
        CFDataRef data = CFPropertyListCreateData(NULL, list, format, options, error);
        if (!data) return 0;
        CFIndex length = CFDataGetLength(data);
        const UInt8 *bytes = CFDataGetBytePtr(data);
        CFIndex written = 0;
        while (written < length) {
            CFIndex count = CFWriteStreamWrite(stream, bytes + written, length - written);
            if (count <= 0) {
                if (error) *error = propertyStreamError((id)stream, YES);
                written = 0;
                break;
            }
            written += count;
        }
        CFRelease(data);
        return written;
    }
}

CFUUIDRef CFUUIDCreate(CFAllocatorRef allocator) {
    return !mineCFSystemAllocator(allocator) ? NULL : (CFUUIDRef)[[NSUUID alloc] init];
}

CFUUIDRef CFUUIDCreateFromString(CFAllocatorRef allocator, CFStringRef string) {
    if (!mineCFSystemAllocator(allocator) || ![(id)string isKindOfClass:[NSString class]])
        return NULL;
    return (CFUUIDRef)[[NSUUID alloc] initWithUUIDString:(NSString *)string];
}

CFStringRef CFUUIDCreateString(CFAllocatorRef allocator, CFUUIDRef uuid) {
    if (!mineCFSystemAllocator(allocator) || !uuid)
        return NULL;
    @autoreleasepool {
        return (CFStringRef)[[(NSUUID *)uuid UUIDString] retain];
    }
}

CFIndex CFStringGetLength(CFStringRef string) {
    return (CFIndex)[(NSString *)string length];
}

Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex capacity,
                           CFStringEncoding encoding) {
    if (!string || !buffer || capacity <= 0 || CFStringGetMaximumSizeForEncoding(0,encoding)<0) return false;
    if (encoding == kCFStringEncodingUTF8)
        return [(NSString *)string getCString:buffer maxLength:(NSUInteger)capacity encoding:NSUTF8StringEncoding];
    CFIndex terminator = encoding == kCFStringEncodingUTF16 || encoding == kCFStringEncodingUTF16BE ||
                         encoding == kCFStringEncodingUTF16LE ? 2 :
                         encoding == kCFStringEncodingUTF32 || encoding == kCFStringEncodingUTF32BE ||
                         encoding == kCFStringEncodingUTF32LE ? 4 : 1;
    if (capacity < terminator) return false;
    CFIndex used = 0, length = CFStringGetLength(string);
    if (CFStringGetBytes(string, CFRangeMake(0,length), encoding, 0, false,
                         (UInt8 *)buffer, capacity-terminator, &used) != length) return false;
    memset(buffer+used, 0, (size_t)terminator);
    return true;
}

@interface NSString (MineDirectString)
- (const char *)mineDirectUTF8Bytes;
- (NSUInteger)mineEncodeUTF8:(NSRange)range
                    lossByte:(uint8_t)lossByte
                      buffer:(uint8_t *)buffer
                    capacity:(NSUInteger)capacity
                        used:(NSUInteger *)used;
@end
@interface NSUserDefaults (MineAppPreferences)
- (id)mineCopyAppValueForKey:(NSString *)key;
- (BOOL)mineSynchronizeAppPreferences;
- (NSDictionary *)mineValuesForUser:(NSString *)user shared:(BOOL)shared host:(NSString *)host;
- (void)mineSetValues:(NSDictionary *)values remove:(NSArray *)remove user:(NSString *)user shared:(BOOL)shared host:(NSString *)host;
- (BOOL)mineSynchronizeUser:(NSString *)user shared:(BOOL)shared host:(NSString *)host;
@end

static Boolean mineSupportedCFEncoding(CFStringEncoding encoding) {
    switch (encoding) {
    case kCFStringEncodingMacRoman: case kCFStringEncodingASCII: case kCFStringEncodingISOLatin1:
    case kCFStringEncodingUTF8: case kCFStringEncodingUTF16: case kCFStringEncodingUTF16BE:
    case kCFStringEncodingUTF16LE: case kCFStringEncodingUTF32: case kCFStringEncodingUTF32BE:
    case kCFStringEncodingUTF32LE: return true;
    default: return false;
    }
}

const CFStringEncoding *CFStringGetListOfAvailableEncodings(void) {
    static const CFStringEncoding encodings[] = {
        kCFStringEncodingMacRoman, kCFStringEncodingASCII, kCFStringEncodingISOLatin1,
        kCFStringEncodingUTF8, kCFStringEncodingUTF16, kCFStringEncodingUTF16BE,
        kCFStringEncodingUTF16LE, kCFStringEncodingUTF32, kCFStringEncodingUTF32BE,
        kCFStringEncodingUTF32LE, kCFStringEncodingInvalidId
    };
    return encodings;
}

static CFIndex mineCFEncodeNonUTF8(NSString *string, CFRange range, CFStringEncoding encoding,
                                  UInt8 lossByte, Boolean external, UInt8 *buffer,
                                  CFIndex capacity, CFIndex *used) {
    if (!mineSupportedCFEncoding(encoding)) return 0;
    Boolean utf16 = encoding == kCFStringEncodingUTF16 || encoding == kCFStringEncodingUTF16BE ||
                    encoding == kCFStringEncodingUTF16LE;
    Boolean utf32 = encoding == kCFStringEncodingUTF32 || encoding == kCFStringEncodingUTF32BE ||
                    encoding == kCFStringEncodingUTF32LE;
#if __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
    Boolean little = encoding == kCFStringEncodingUTF16LE || encoding == kCFStringEncodingUTF32LE;
#else
    Boolean little = encoding != kCFStringEncodingUTF16BE && encoding != kCFStringEncodingUTF32BE;
#endif
    CFIndex limit = buffer ? capacity : LONG_MAX;
    CFIndex bytes = external ? (encoding == kCFStringEncodingUTF16 ? 2 :
                               encoding == kCFStringEncodingUTF32 ? 4 : 0) : 0;
    if (bytes > limit) return 0;
    if (buffer && bytes) {
        if (little) { buffer[0]=0xff; buffer[1]=0xfe; }
        else { buffer[bytes-2]=0xfe; buffer[bytes-1]=0xff; }
        if (bytes==4) { buffer[little?2:0]=0; buffer[little?3:1]=0; }
    }
    UConverter *roman = NULL;
    if (encoding == kCFStringEncodingMacRoman) {
        UErrorCode status = U_ZERO_ERROR;
        roman = ucnv_open("macintosh", &status);
        if (!roman) return 0;
        ucnv_setFromUCallBack(roman, UCNV_FROM_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        if (U_FAILURE(status)) { ucnv_close(roman); return 0; }
    }
    CFIndex units = 0;
    while (units < range.length) {
        UniChar chars[2] = { [string characterAtIndex:range.location + units], 0 };
        uint32_t scalar = chars[0];
        CFIndex step = 1;
        if (!utf16 && scalar >= 0xd800 && scalar <= 0xdbff && units + 1 < range.length) {
            chars[1] = [string characterAtIndex:range.location + units + 1];
            if (chars[1] >= 0xdc00 && chars[1] <= 0xdfff) {
                scalar = 0x10000 + ((scalar - 0xd800) << 10) + chars[1] - 0xdc00;
                step = 2;
            }
        }
        UInt8 encoded[8];
        CFIndex count = 0;
        Boolean valid = true;
        if (utf16) {
            count = 2;
            encoded[0] = little ? scalar : scalar >> 8;
            encoded[1] = little ? scalar >> 8 : scalar;
        } else if (utf32) {
            if (scalar >= 0xd800 && scalar <= 0xdfff) {
                if (!lossByte) break;
                scalar = lossByte;
            }
            count = 4;
            for (unsigned i=0; i<4; ++i) encoded[i] = (UInt8)(scalar >> (8*(little?i:3-i)));
        } else if (roman) {
            UErrorCode status = U_ZERO_ERROR;
            count = ucnv_fromUChars(roman, (char *)encoded, sizeof(encoded), (const UChar *)chars,
                                   (int32_t)step, &status);
            valid = U_SUCCESS(status) && count == 1;
        } else {
            valid = scalar <= (encoding == kCFStringEncodingASCII ? 127 : 255);
            encoded[0] = (UInt8)scalar;
            count = 1;
        }
        if (!valid) {
            if (!lossByte) break;
            encoded[0] = lossByte;
            count = 1;
        }
        if (count > limit - bytes) break;
        if (buffer) memcpy(buffer + bytes, encoded, (size_t)count);
        bytes += count;
        units += step;
    }
    if (roman) ucnv_close(roman);
    if (used) *used = bytes;
    return units;
}

CFIndex CFStringGetBytes(CFStringRef string, CFRange range, CFStringEncoding encoding,
                         UInt8 lossByte, Boolean external, UInt8 *buffer, CFIndex capacity,
                         CFIndex *used) {
    if (used)
        *used = 0;
    CFIndex length = CFStringGetLength(string);
    if (!string || !mineSupportedCFEncoding(encoding) || range.location < 0 || range.length < 0 ||
        range.length > length || range.location > length - range.length || (buffer && capacity < 0))
        return 0;
    if (encoding != kCFStringEncodingUTF8)
        return mineCFEncodeNonUTF8((NSString *)string, range, encoding, lossByte, external, buffer, capacity, used);
    NSUInteger prefix = external ? 3 : 0;
    if (buffer && (NSUInteger)capacity < prefix)
        return 0;
    if (buffer && prefix) {
        buffer[0] = 0xef;
        buffer[1] = 0xbb;
        buffer[2] = 0xbf;
    }
    NSUInteger bytes = 0;
    NSUInteger units = [(NSString *)string
        mineEncodeUTF8:NSMakeRange(range.location, range.length)
              lossByte:lossByte
                buffer:buffer ? buffer + prefix : NULL
              capacity:buffer ? (NSUInteger)capacity - prefix : (NSUInteger)LONG_MAX - prefix
                  used:&bytes];
    if (used)
        *used = (CFIndex)(bytes + prefix);
    return (CFIndex)units;
}

const char *CFStringGetCStringPtr(CFStringRef string, CFStringEncoding encoding) {
    return encoding == kCFStringEncodingUTF8 ? [(NSString *)string mineDirectUTF8Bytes] : NULL;
}

CFIndex CFStringGetMaximumSizeForEncoding(CFIndex length, CFStringEncoding encoding) {
    CFIndex multiplier;
    switch (encoding) {
    case kCFStringEncodingUTF8: multiplier=3; break;
    case kCFStringEncodingUTF16: case kCFStringEncodingUTF16BE: case kCFStringEncodingUTF16LE: multiplier=2; break;
    case kCFStringEncodingUTF32: case kCFStringEncodingUTF32BE: case kCFStringEncodingUTF32LE: multiplier=4; break;
    case kCFStringEncodingMacRoman: case kCFStringEncodingASCII: case kCFStringEncodingISOLatin1: multiplier=1; break;
    default: return -1;
    }
    return length < 0 || length > LONG_MAX / multiplier ? -1 : length * multiplier;
}

Boolean CFStringGetFileSystemRepresentation(CFStringRef string, char *buffer, CFIndex capacity) {
    return capacity > 0 && [(NSString *)string getFileSystemRepresentation:buffer maxLength:capacity];
}

CFIndex CFStringGetMaximumSizeOfFileSystemRepresentation(CFStringRef string) {
    if (!string) return -1;
    CFIndex length = CFStringGetMaximumSizeForEncoding(CFStringGetLength(string), kCFStringEncodingUTF8);
    return length < 0 || length == LONG_MAX ? -1 : length + 1;
}

CFStringRef const kCFPreferencesCurrentApplication =
    (CFStringRef) @"kCFPreferencesCurrentApplication";
CFStringRef const kCFPreferencesCurrentUser=(CFStringRef)@"kCFPreferencesCurrentUser",
    kCFPreferencesAnyHost=(CFStringRef)@"kCFPreferencesAnyHost",
    kCFBundleIdentifierKey=(CFStringRef)@"CFBundleIdentifier",
    kCFBundleNameKey=(CFStringRef)@"CFBundleName",kCFBundleVersionKey=(CFStringRef)@"CFBundleVersion";
static NSUserDefaults *preferences(CFStringRef app) {
    if (![(id)app isKindOfClass:NSString.class] || ![(NSString *)app length]) return nil;
    if ([(id)app isEqual:(id)kCFPreferencesCurrentApplication]) return NSUserDefaults.standardUserDefaults;
    NSString *domain=[(id)app isEqual:(id)kCFPreferencesAnyApplication] ? NSGlobalDomain : (NSString *)app;
    return [[[NSUserDefaults alloc] initWithSuiteName:domain] autorelease];
}
typedef struct { NSString *user,*host; BOOL shared; } PreferenceScope;
static BOOL preferenceScope(CFStringRef user,CFStringRef host,PreferenceScope *scope) {
    if (![(id)user isKindOfClass:NSString.class] || ![(NSString *)user length] ||
        ![(id)host isKindOfClass:NSString.class] || ![(NSString *)host length]) return NO;
    scope->shared=[(id)user isEqual:(id)kCFPreferencesAnyUser];
    scope->user=(scope->shared || [(id)user isEqual:(id)kCFPreferencesCurrentUser]) ? nil : (NSString *)user;
    if ([(id)host isEqual:(id)kCFPreferencesAnyHost]) scope->host=nil;
    else if ([(id)host isEqual:(id)kCFPreferencesCurrentHost]) {
        scope->host=NSProcessInfo.processInfo.hostName;
        if (!scope->host.length) return NO;
    } else scope->host=(NSString *)host;
    return YES;
}
CFDictionaryRef CFPreferencesCopyMultiple(CFArrayRef keys,CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        PreferenceScope scope;
        if ((keys && ![(id)keys isKindOfClass:NSArray.class]) || !preferenceScope(user,host,&scope)) return NULL;
        NSDictionary *all=[preferences(app) mineValuesForUser:scope.user shared:scope.shared host:scope.host];
        if (!all || !keys) return (CFDictionaryRef)[all retain];
        NSMutableDictionary *selected=[NSMutableDictionary dictionary];
        for (NSString *key in (NSArray *)keys) if (all[key]) selected[key]=all[key];
        return (CFDictionaryRef)[selected copy];
    }
}
CFPropertyListRef CFPreferencesCopyValue(CFStringRef key,CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        PreferenceScope scope;
        if (![(id)key isKindOfClass:NSString.class] || !preferenceScope(user,host,&scope)) return NULL;
        NSDictionary *all=[preferences(app) mineValuesForUser:scope.user shared:scope.shared host:scope.host];
        return (CFPropertyListRef)[all[(NSString *)key] retain];
    }
}
CFArrayRef CFPreferencesCopyKeyList(CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        CFDictionaryRef values=CFPreferencesCopyMultiple(NULL,app,user,host);
        NSArray *keys=[[(NSDictionary *)values allKeys] copy];
        if (values) CFRelease(values);
        return (CFArrayRef)keys;
    }
}
void CFPreferencesSetMultiple(CFDictionaryRef values,CFArrayRef remove,CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        NSUserDefaults *store=preferences(app);
        PreferenceScope scope;
        if (!store || !preferenceScope(user,host,&scope) || (values && ![(id)values isKindOfClass:NSDictionary.class]) ||
            (remove && ![(id)remove isKindOfClass:NSArray.class]))
            [NSException raise:NSInvalidArgumentException format:@"Invalid CF preference domain or values"];
        [store mineSetValues:(NSDictionary *)values remove:(NSArray *)remove user:scope.user shared:scope.shared host:scope.host];
    }
}
void CFPreferencesSetValue(CFStringRef key,CFPropertyListRef value,CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        if (![(id)key isKindOfClass:NSString.class]) [NSException raise:NSInvalidArgumentException format:@"Invalid CF preference key"];
        CFPreferencesSetMultiple(value ? (CFDictionaryRef)@{(id)key:(id)value} : NULL,
                                 value ? NULL : (CFArrayRef)@[(id)key],app,user,host);
    }
}
Boolean CFPreferencesSynchronize(CFStringRef app,CFStringRef user,CFStringRef host) {
    @autoreleasepool {
        PreferenceScope scope;
        return preferenceScope(user,host,&scope) && [preferences(app) mineSynchronizeUser:scope.user shared:scope.shared host:scope.host];
    }
}
CFPropertyListRef CFPreferencesCopyAppValue(CFStringRef key,CFStringRef app) {
    @autoreleasepool { return [(id)key isKindOfClass:NSString.class] ? (CFPropertyListRef)[preferences(app) mineCopyAppValueForKey:(NSString *)key] : NULL; }
}
void CFPreferencesSetAppValue(CFStringRef key,CFPropertyListRef value,CFStringRef app) {
    CFPreferencesSetValue(key,value,app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
}
Boolean CFPreferencesAppSynchronize(CFStringRef app) {
    @autoreleasepool { return [preferences(app) mineSynchronizeAppPreferences]; }
}
Boolean CFPreferencesGetAppBooleanValue(CFStringRef key,CFStringRef applicationID,Boolean *valid) {
    CFPropertyListRef value=CFPreferencesCopyAppValue(key,applicationID);
    Boolean accepted=0,result=0;
    CFTypeID kind=value?CFGetTypeID(value):0;
    if(kind==CFBooleanGetTypeID()) {
        accepted=1;result=CFBooleanGetValue((CFBooleanRef)value);
    } else if(kind==CFNumberGetTypeID()&&!CFNumberIsFloatType((CFNumberRef)value)) {
        int number=0;CFNumberGetValue((CFNumberRef)value,kCFNumberIntType,&number);
        accepted=1;result=number!=0;
    } else if(kind==CFStringGetTypeID()) {
        NSString *string=(NSString *)value;
        if([string caseInsensitiveCompare:@"true"]==NSOrderedSame||[string caseInsensitiveCompare:@"yes"]==NSOrderedSame) {
            accepted=1;result=1;
        } else if([string caseInsensitiveCompare:@"false"]==NSOrderedSame||[string caseInsensitiveCompare:@"no"]==NSOrderedSame)accepted=1;
    }
    if(valid)*valid=accepted;
    if(value)CFRelease(value);
    return result;
}
CFIndex CFPreferencesGetAppIntegerValue(CFStringRef key,CFStringRef applicationID,Boolean *valid) {
    CFPropertyListRef value=CFPreferencesCopyAppValue(key,applicationID);
    Boolean accepted=0;CFIndex result=0;
    CFTypeID kind=value?CFGetTypeID(value):0;
    if(kind==CFNumberGetTypeID()) {
        long long number=0;
        if(CFNumberGetValue((CFNumberRef)value,kCFNumberLongLongType,&number)) {
            accepted=1;result=(CFIndex)number;
        }
    } else if(kind==CFBooleanGetTypeID()) {
        accepted=1;result=CFBooleanGetValue((CFBooleanRef)value);
    } else if(kind==CFStringGetTypeID()) {
        const char *text=[(NSString *)value UTF8String];
        if(text) {
            char *end=NULL;long number=strtol(text,&end,10);
            if(end && end!=text && !*end) { accepted=1;result=(CFIndex)number; }
        }
    }
    if(valid)*valid=accepted;
    if(value)CFRelease(value);
    return result;
}

CFURLRef CFURLCreateWithFileSystemPath(CFAllocatorRef allocator, CFStringRef path,
                                       CFURLPathStyle style, Boolean directory) {
    if (!mineCFSystemAllocator(allocator) || !path || style != kCFURLPOSIXPathStyle)
        return NULL;
    @autoreleasepool {
        return (CFURLRef)[[NSURL alloc] initFileURLWithPath:(NSString *)path isDirectory:directory];
    }
}

CFStringRef const kCFStreamPropertyFileCurrentOffset = CFSTR("kCFStreamPropertyFileCurrentOffset");
CFStringRef const kCFStreamPropertyAppendToFile = CFSTR("kCFStreamPropertyAppendToFile");
CFStringRef const kCFStreamPropertyDataWritten = CFSTR("kCFStreamPropertyDataWritten");

static NSString *streamPropertyName(CFStringRef name) {
    if ([(id)name isEqual:(id)kCFStreamPropertyFileCurrentOffset]) return NSStreamFileCurrentOffsetKey;
    if ([(id)name isEqual:(id)kCFStreamPropertyDataWritten]) return NSStreamDataWrittenToMemoryStreamKey;
    return (NSString *)name;
}
static CFStreamError fileStreamError(NSStream *stream) {
    NSError *error=stream.streamError;
    if (!error) return (CFStreamError){0,0};
    return (CFStreamError){[error.domain isEqual:NSPOSIXErrorDomain] ? kCFStreamErrorDomainPOSIX :
        [error.domain isEqual:NSOSStatusErrorDomain] ? kCFStreamErrorDomainMacOSStatus : kCFStreamErrorDomainCustom,
        (SInt32)error.code};
}
Boolean CFReadStreamSetProperty(CFReadStreamRef stream,CFStringRef key,CFTypeRef value) {
    return [(NSInputStream *)stream setProperty:(id)value forKey:streamPropertyName(key)];
}
CFTypeRef CFReadStreamCopyProperty(CFReadStreamRef stream,CFStringRef key) {
    return (CFTypeRef)[[(NSInputStream *)stream propertyForKey:streamPropertyName(key)] retain];
}
CFStreamStatus CFReadStreamGetStatus(CFReadStreamRef stream) { return [(NSInputStream *)stream streamStatus]; }
CFStreamError CFReadStreamGetError(CFReadStreamRef stream) { return fileStreamError((NSStream *)stream); }
CFErrorRef CFReadStreamCopyError(CFReadStreamRef stream) { return (CFErrorRef)[[(NSStream *)stream streamError] retain]; }
CFWriteStreamRef CFWriteStreamCreateWithAllocatedBuffers(CFAllocatorRef allocator, CFAllocatorRef bufferAllocator) {
    if (!mineCFSystemAllocator(allocator) || !mineCFSystemAllocator(bufferAllocator)) return NULL;
    return (CFWriteStreamRef)[[NSOutputStream alloc] initToMemory];
}
CFWriteStreamRef CFWriteStreamCreateWithFile(CFAllocatorRef allocator, CFURLRef url) {
    if (!mineCFSystemAllocator(allocator) || ![(NSURL *)url isFileURL]) return NULL;
    return (CFWriteStreamRef)[[NSOutputStream alloc] initWithURL:(NSURL *)url append:NO];
}
Boolean CFWriteStreamOpen(CFWriteStreamRef reference) {
    NSOutputStream *stream=(NSOutputStream *)reference;
    if (!stream || stream.streamStatus != NSStreamStatusNotOpen) return 0;
    [stream open];
    return stream.streamStatus == NSStreamStatusOpen || stream.streamStatus == NSStreamStatusOpening;
}
void CFWriteStreamClose(CFWriteStreamRef stream) { [(NSOutputStream *)stream close]; }
CFIndex CFWriteStreamWrite(CFWriteStreamRef stream,const UInt8 *bytes,CFIndex length) {
    if (!stream || length < 0 || (!bytes && length)) return -1;
    return [(NSOutputStream *)stream write:bytes maxLength:(NSUInteger)length];
}
Boolean CFWriteStreamCanAcceptBytes(CFWriteStreamRef stream) { return [(NSOutputStream *)stream hasSpaceAvailable]; }
Boolean CFWriteStreamSetProperty(CFWriteStreamRef stream,CFStringRef key,CFTypeRef value) {
    return [(NSOutputStream *)stream setProperty:(id)value forKey:streamPropertyName(key)];
}
CFTypeRef CFWriteStreamCopyProperty(CFWriteStreamRef stream,CFStringRef key) {
    return (CFTypeRef)[[(NSOutputStream *)stream propertyForKey:streamPropertyName(key)] retain];
}
CFStreamStatus CFWriteStreamGetStatus(CFWriteStreamRef stream) { return [(NSOutputStream *)stream streamStatus]; }
CFStreamError CFWriteStreamGetError(CFWriteStreamRef stream) { return fileStreamError((NSStream *)stream); }
CFErrorRef CFWriteStreamCopyError(CFWriteStreamRef stream) { return (CFErrorRef)[[(NSStream *)stream streamError] retain]; }

CFReadStreamRef CFReadStreamCreateWithFile(CFAllocatorRef allocator, CFURLRef url) {
    if (!mineCFSystemAllocator(allocator) || !url || ![(NSURL *)url isFileURL])
        return NULL;
    @autoreleasepool {
        return (CFReadStreamRef)[[NSInputStream alloc] initWithURL:(NSURL *)url];
    }
}

Boolean CFReadStreamOpen(CFReadStreamRef stream) {
    @autoreleasepool {
        NSInputStream *input = (NSInputStream *)stream;
        if (!input || input.streamStatus != NSStreamStatusNotOpen)
            return 0;
        [input open];
        return input.streamStatus == NSStreamStatusOpen || input.streamStatus == NSStreamStatusOpening ||
               input.streamStatus == NSStreamStatusAtEnd;
    }
}

CFIndex CFReadStreamRead(CFReadStreamRef stream, UInt8 *bytes, CFIndex length) {
    if (!stream || length < 0 || (!bytes && length))
        return -1;
    @autoreleasepool {
        return [(NSInputStream *)stream read:bytes maxLength:(NSUInteger)length];
    }
}

void CFReadStreamClose(CFReadStreamRef stream) {
    @autoreleasepool {
        [(NSInputStream *)stream close];
    }
}

#import <Foundation/NSBundle.h>
#import <Foundation/NSFileManager.h>
#include <dlfcn.h>
#include <CoreServices/Files.h>
#include <dispatch/dispatch.h>

CFUUIDRef CFUUIDCreateFromUUIDBytes(CFAllocatorRef allocator, CFUUIDBytes bytes) {
    _Static_assert(sizeof(CFUUIDBytes) == 16, "CFUUIDBytes ABI");
    return mineCFSystemAllocator(allocator) ? (CFUUIDRef)[[NSUUID alloc] initWithUUIDBytes:(const UInt8 *)&bytes] : NULL;
}
CFUUIDBytes CFUUIDGetUUIDBytes(CFUUIDRef uuid) {
    CFUUIDBytes result = {0};
    [(NSUUID *)uuid getUUIDBytes:(UInt8 *)&result];
    return result;
}
CFURLRef CFURLCreateWithString(CFAllocatorRef allocator, CFStringRef string, CFURLRef base) {
    return mineCFSystemAllocator(allocator) && string ?
        (CFURLRef)[[NSURL alloc] initWithString:(NSString *)string relativeToURL:(NSURL *)base] : NULL;
}

static void fileURLError(CFErrorRef *error,NSURL *url,int status) {
    if (!error) return;
    NSDictionary *info = url ? @{NSURLErrorKey: url} : nil;
    *error = (CFErrorRef)[[NSError alloc] initWithDomain:NSPOSIXErrorDomain code:status userInfo:info];
}

CFURLRef CFURLCreateFilePathURL(CFAllocatorRef allocator,CFURLRef url,CFErrorRef *error) {
    if (error) *error = NULL;
    NSURL *input = (NSURL *)url, *path = input.filePathURL;
    if (!mineCFSystemAllocator(allocator) || !path.fileSystemRepresentation) {
        int status = input.isFileURL && !path ? ENOENT : EINVAL;
        fileURLError(error,input,status);
        return NULL;
    }
    return (CFURLRef)[path retain];
}
CFStringRef CFURLGetString(CFURLRef url) { return (CFStringRef)[(NSURL *)url relativeString]; }
CFURLRef CFURLGetBaseURL(CFURLRef url) { return (CFURLRef)[(NSURL *)url baseURL]; }
CFURLRef CFURLCopyAbsoluteURL(CFURLRef url) { return (CFURLRef)[[(NSURL *)url absoluteURL] retain]; }
CFStringRef CFURLCopyHostName(CFURLRef url) {
    NSString *host = [(NSURL *)url host];
    if ([host hasPrefix:@"["] && [host hasSuffix:@"]"])
        host = [host substringWithRange:NSMakeRange(1, host.length - 2)];
    return (CFStringRef)[host copy];
}
static NSString *escapedURLPath(CFURLRef url) {
    if (!url) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:NO];
    NSString *path = parts.percentEncodedPath;
    if (parts.scheme && !parts.percentEncodedHost && ![path hasPrefix:@"/"]) return nil;
    return path.length || parts.percentEncodedHost ? path : nil;
}
CFStringRef CFURLCopyPath(CFURLRef url) { return (CFStringRef)[escapedURLPath(url) copy]; }
CFStringRef CFURLCopyFragment(CFURLRef url, CFStringRef charactersToLeaveEscaped) {
    (void)charactersToLeaveEscaped;
    if (!url) return NULL;
    NSString *frag = [(NSURL *)url fragment];
    return frag ? (CFStringRef)[frag copy] : NULL;
}
Boolean CFURLHasDirectoryPath(CFURLRef url) { return [(NSURL *)url hasDirectoryPath]; }
CFStringRef CFURLCopyStrictPath(CFURLRef url, Boolean *isAbsolute) {
    NSString *path = escapedURLPath(url);
    Boolean absolute = [path hasPrefix:@"/"];
    if (isAbsolute) *isAbsolute = absolute;
    if (!path.length) return NULL;
    return (CFStringRef)[(absolute ? [path substringFromIndex:1] : path) copy];
}
Boolean CFURLIsFileReferenceURL(CFURLRef url) {
    NSURL *value = (NSURL *)url;
    if (value.baseURL) return CFURLIsFileReferenceURL((CFURLRef)value.baseURL);
    return value.isFileURL && [value.path hasPrefix:@"/.file/id="];
}

CFStringRef const kCFURLFileExists = CFSTR("kCFURLFileExists");
CFStringRef const kCFURLFilePOSIXMode = CFSTR("kCFURLFilePOSIXMode");
CFStringRef const kCFURLFileDirectoryContents = CFSTR("kCFURLFileDirectoryContents");
CFStringRef const kCFURLFileLength = CFSTR("kCFURLFileLength");
CFStringRef const kCFURLFileLastModificationTime = CFSTR("kCFURLFileLastModificationTime");
CFStringRef const kCFURLFileOwnerID = CFSTR("kCFURLFileOwnerID");

static SInt32 urlAccessError(int status) {
    switch (status) {
    case ENOENT: case ENOTDIR: return kCFURLResourceNotFoundError;
    case EACCES: case EPERM: case EROFS: return kCFURLResourceAccessViolationError;
    case EINVAL: case EFAULT: case ENAMETOOLONG: return kCFURLImproperArgumentsError;
    case ETIMEDOUT: return kCFURLTimeoutError;
    default: return kCFURLUnknownError;
    }
}
static NSURL *urlAccessFile(CFURLRef reference, SInt32 *error) {
    NSURL *url = (NSURL *)reference;
    if (!url.scheme.length) { *error = kCFURLImproperArgumentsError; return nil; }
    if (!url.isFileURL) { *error = kCFURLUnknownSchemeError; return nil; }
    NSURL *file = url.filePathURL;
    if (!file) { *error = kCFURLResourceNotFoundError; return nil; }
    if (!file.fileSystemRepresentation) { *error = kCFURLImproperArgumentsError; return nil; }
    return file;
}
Boolean CFURLCreateDataAndPropertiesFromResource(CFAllocatorRef allocator, CFURLRef reference,
                                                CFDataRef *resourceData, CFDictionaryRef *properties,
                                                CFArrayRef desiredProperties, SInt32 *errorCode) {
    if (resourceData) *resourceData = NULL;
    if (properties) *properties = NULL;
    SInt32 error = 0;
    if (errorCode) *errorCode = 0;
    if (!mineCFSystemAllocator(allocator)) {
        if (errorCode) *errorCode = kCFURLImproperArgumentsError;
        return false;
    }
    @autoreleasepool {
        NSURL *file = urlAccessFile(reference, &error);
        if (!file) { if (errorCode) *errorCode = error; return false; }
        if (resourceData) {
            NSError *failure = nil;
            NSData *data = [NSData dataWithContentsOfURL:file options:0 error:&failure];
            if (data) *resourceData = (CFDataRef)[data retain];
            else error = [failure.domain isEqual:NSPOSIXErrorDomain] ? urlAccessError((int)failure.code) : kCFURLUnknownError;
        }
        if (properties) {
            NSArray *keys = desiredProperties ? (NSArray *)desiredProperties :
                @[(id)kCFURLFileExists, (id)kCFURLFilePOSIXMode, (id)kCFURLFileDirectoryContents,
                  (id)kCFURLFileLength, (id)kCFURLFileLastModificationTime, (id)kCFURLFileOwnerID];
            NSMutableDictionary *values = [NSMutableDictionary dictionaryWithCapacity:keys.count];
            struct stat status;
            int result = keys.count ? stat(file.fileSystemRepresentation, &status) : -1;
            int statusError = result ? errno : 0;
            BOOL absent = statusError == ENOENT || statusError == ENOTDIR;
            for (NSString *key in keys) {
                id value = nil;
                SInt32 propertyError = 0;
                if ([key isEqual:(id)kCFURLFileExists]) {
                    value = result ? (id)kCFBooleanFalse : (id)kCFBooleanTrue;
                    if (result && !absent) propertyError = urlAccessError(statusError);
                } else if ([key isEqual:(id)kCFURLFilePOSIXMode] || [key isEqual:(id)kCFURLFileLength] ||
                           [key isEqual:(id)kCFURLFileLastModificationTime] || [key isEqual:(id)kCFURLFileOwnerID] ||
                           [key isEqual:(id)kCFURLFileDirectoryContents]) {
                    if (result) propertyError = urlAccessError(statusError);
                    else if ([key isEqual:(id)kCFURLFilePOSIXMode]) value = @(status.st_mode);
                    else if ([key isEqual:(id)kCFURLFileLength]) value = @(status.st_size);
                    else if ([key isEqual:(id)kCFURLFileOwnerID]) value = @(status.st_uid);
                    else if ([key isEqual:(id)kCFURLFileLastModificationTime])
                        value = [NSDate dateWithTimeIntervalSince1970:(double)status.st_mtimespec.tv_sec + status.st_mtimespec.tv_nsec / 1e9];
                    else if (S_ISDIR(status.st_mode)) {
                        NSError *failure = nil;
                        value = [NSFileManager.defaultManager contentsOfDirectoryAtURL:file includingPropertiesForKeys:nil
                                                                              options:0 error:&failure];
                        if (!value) propertyError = [failure.domain isEqual:NSPOSIXErrorDomain] ?
                            urlAccessError((int)failure.code) : kCFURLUnknownError;
                    } else propertyError = kCFURLPropertyKeyUnavailableError;
                } else propertyError = kCFURLUnknownPropertyKeyError;
                if (value) values[key] = value;
                if (!error) error = propertyError;
            }
            *properties = (CFDictionaryRef)[values copy];
        }
    }
    if (errorCode) *errorCode = error;
    return error == 0;
}
Boolean CFURLWriteDataAndPropertiesToResource(CFURLRef reference, CFDataRef data,
                                             CFDictionaryRef properties, SInt32 *errorCode) {
    SInt32 error = 0;
    if (errorCode) *errorCode = 0;
    @autoreleasepool {
        NSURL *file = urlAccessFile(reference, &error);
        if (!file) { if (errorCode) *errorCode = error; return false; }
        const char *path = file.fileSystemRepresentation;
        if (data) {
            if (CFURLHasDirectoryPath(reference)) {
                if (mkdir(path, 0777)) error = urlAccessError(errno);
            } else {
                NSError *failure = nil;
                if (![(NSData *)data writeToURL:file options:0 error:&failure])
                    error = [failure.domain isEqual:NSPOSIXErrorDomain] ? urlAccessError((int)failure.code) : kCFURLUnknownError;
            }
        }
        for (NSString *key in (NSDictionary *)properties) {
            id value = [(NSDictionary *)properties objectForKey:key];
            SInt32 propertyError = 0;
            if ([key isEqual:(id)kCFURLFilePOSIXMode]) {
                mode_t mode;
                if ([value isKindOfClass:NSNumber.class]) mode = (mode_t)[value unsignedIntValue];
                else if ([value isKindOfClass:NSData.class] && [(NSData *)value length] >= sizeof(mode))
                    memcpy(&mode, [(NSData *)value bytes], sizeof(mode));
                else { if (!error) error = kCFURLImproperArgumentsError; continue; }
                if (chmod(path, mode)) propertyError = urlAccessError(errno);
            } else propertyError = kCFURLUnknownPropertyKeyError;
            if (!error) error = propertyError;
        }
    }
    if (errorCode) *errorCode = error;
    return error == 0;
}
CFStringRef CFURLCopyLastPathComponent(CFURLRef url) {
    NSString *path = escapedURLPath(url);
    return (CFStringRef)[[path.lastPathComponent stringByRemovingPercentEncoding] copy];
}
CFStringRef CFURLCopyPathExtension(CFURLRef url) {
    CFStringRef leaf = CFURLCopyLastPathComponent(url);
    NSString *suffix = [(NSString *)leaf pathExtension];
    CFStringRef result = suffix.length ? (CFStringRef)[suffix copy] : NULL;
    if (leaf) CFRelease(leaf);
    return result;
}
CFURLRef CFURLCreateCopyAppendingPathComponent(CFAllocatorRef allocator, CFURLRef url, CFStringRef component, Boolean directory) {
    if (!mineCFSystemAllocator(allocator) || !url || !component) return NULL;
    return (CFURLRef)[[(NSURL *)url URLByAppendingPathComponent:(NSString *)component isDirectory:directory] retain];
}
CFURLRef CFURLCreateCopyDeletingLastPathComponent(CFAllocatorRef allocator, CFURLRef url) {
    return mineCFSystemAllocator(allocator) ? (CFURLRef)[[(NSURL *)url URLByDeletingLastPathComponent] retain] : NULL;
}
CFURLRef CFURLCreateCopyAppendingPathExtension(CFAllocatorRef allocator, CFURLRef url, CFStringRef extension) {
    if (!mineCFSystemAllocator(allocator) || !url || !extension) return NULL;
    return (CFURLRef)[[(NSURL *)url URLByAppendingPathExtension:(NSString *)extension] retain];
}
CFURLRef CFURLCreateCopyDeletingPathExtension(CFAllocatorRef allocator, CFURLRef url) {
    return mineCFSystemAllocator(allocator) ? (CFURLRef)[[(NSURL *)url URLByDeletingPathExtension] retain] : NULL;
}
Boolean CFURLCopyResourcePropertyForKey(CFURLRef url, CFStringRef key, void *propertyValueTypeRefPtr, CFErrorRef *error) {
    if (propertyValueTypeRefPtr)
        *(CFTypeRef *)propertyValueTypeRefPtr = NULL;
    if (error)
        *error = NULL;
    if (!url || !key)
        return 0;
    id value = nil;
    NSError *nserr = nil;
    if (![(NSURL *)url getResourceValue:&value forKey:(NSString *)key error:&nserr]) {
        if (error)
            *error = (CFErrorRef)[nserr retain];
        return 0;
    }
    if (propertyValueTypeRefPtr && value)
        *(CFTypeRef *)propertyValueTypeRefPtr = CFRetain((CFTypeRef)value);
    return 1;
}
CFDictionaryRef CFURLCopyResourcePropertiesForKeys(CFURLRef url, CFArrayRef keys, CFErrorRef *error) {
    if (error)
        *error = NULL;
    if (!url || !keys)
        return NULL;
    NSError *nserr = nil;
    NSDictionary *values = [(NSURL *)url resourceValuesForKeys:(NSArray *)keys error:&nserr];
    if (!values) {
        if (error)
            *error = (CFErrorRef)[nserr retain];
        return NULL;
    }
    return (CFDictionaryRef)[values copy];
}
@interface NSURL (MineFileBookmark)
+ (BOOL)mineIsFileBookmarkData:(NSData *)bookmark;
@end

CFDataRef CFURLCreateBookmarkData(CFAllocatorRef allocator, CFURLRef url, CFURLBookmarkCreationOptions options,
                                  CFArrayRef keys, CFURLRef relative, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!mineCFSystemAllocator(allocator) || !url) return NULL;
    NSError *failure = nil;
    NSData *data = [(NSURL *)url bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options includingResourceValuesForKeys:(NSArray *)keys
                                           relativeToURL:(NSURL *)relative error:&failure];
    if (error) *error = (CFErrorRef)[failure retain];
    return (CFDataRef)[data retain];
}
CFDataRef CFURLCreateBookmarkDataFromFile(CFAllocatorRef allocator, CFURLRef fileURL, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!mineCFSystemAllocator(allocator)) {
        fileURLError(error,(NSURL *)fileURL,EINVAL);
        return NULL;
    }
    NSError *failure = nil;
    NSData *stored = [NSURL bookmarkDataWithContentsOfURL:(NSURL *)fileURL error:&failure];
    if (error) *error = (CFErrorRef)[failure retain];
    return (CFDataRef)[stored retain];
}

Boolean CFURLWriteBookmarkDataToFile(CFDataRef bookmark,CFURLRef fileURL,
                                    CFURLBookmarkFileCreationOptions options,CFErrorRef *error) {
    if (error) *error = NULL;
    NSURL *url = (NSURL *)fileURL;
    const char *path = url.filePathURL.fileSystemRepresentation;
    if (options || !path || ![NSURL mineIsFileBookmarkData:(NSData *)bookmark]) {
        fileURLError(error,url,options ? ENOTSUP : EINVAL);
        return 0;
    }
    NSString *name = [url.path.stringByDeletingLastPathComponent
        stringByAppendingPathComponent:@".mine-alias-XXXXXX"];
    char *temporary = strdup(name.fileSystemRepresentation);
    if (!temporary) {
        fileURLError(error,url,ENOMEM);
        return 0;
    }
    int fd = mkstemp(temporary);
    if (fd < 0) {
        int status = errno;
        free(temporary);
        fileURLError(error,url,status);
        return 0;
    }
    const UInt8 *bytes = [(NSData *)bookmark bytes];
    NSUInteger length = [(NSData *)bookmark length], offset = 0;
    int status = 0;
    while (offset < length) {
        ssize_t written = write(fd,bytes+offset,length-offset);
        if (written > 0) offset += written;
        else if (written == 0 || errno != EINTR) { status = written == 0 ? EIO : errno; break; }
    }
    // FinderInfo marks this regular file as an alias for URL and FSRef clients.
    const UInt8 finderInfo[32] = {'a','l','i','s','M','A','C','S',0x80};
    if (!status && fsetxattr(fd,"com.apple.FinderInfo",finderInfo,sizeof(finderInfo),0,0))
        status = errno;
    if (close(fd) && !status) status = errno;
    if (!status && rename(temporary,path)) status = errno;
    if (status) {
        unlink(temporary);
        fileURLError(error,url,status);
    }
    free(temporary);
    return status == 0;
}

CFURLRef CFURLCreateByResolvingBookmarkData(CFAllocatorRef allocator, CFDataRef bookmark, CFURLBookmarkResolutionOptions options,
                                            CFURLRef relativeToURL, CFArrayRef resourcePropertiesToInclude,
                                            Boolean *isStale, CFErrorRef *error) {
    (void)resourcePropertiesToInclude;
    if (error)
        *error = NULL;
    if (isStale)
        *isStale = 0;
    if (!mineCFSystemAllocator(allocator)) return NULL;
    NSError *failure = nil;
    BOOL stale = NO;
    NSURL *url = [[NSURL alloc] initByResolvingBookmarkData:(NSData *)bookmark options:(NSURLBookmarkResolutionOptions)options
        relativeToURL:(NSURL *)relativeToURL bookmarkDataIsStale:&stale error:&failure];
    if (error) *error = (CFErrorRef)[failure retain];
    if (isStale) *isStale = stale;
    return (CFURLRef)url;
}

@interface MineCFURLEnumerator : NSObject {
 @public
    NSArray *urls;
    NSUInteger index;
}
@end
@implementation MineCFURLEnumerator
- (void)dealloc { [urls release]; [super dealloc]; }
@end
CFURLEnumeratorRef CFURLEnumeratorCreateForMountedVolumes(CFAllocatorRef allocator, CFURLEnumeratorOptions options, CFArrayRef propertyKeys) {
    if (!mineCFSystemAllocator(allocator)) return NULL;
    NSVolumeEnumerationOptions native = (options & kCFURLEnumeratorSkipInvisibles) ? NSVolumeEnumerationSkipHiddenVolumes : 0;
    NSArray *volumes = [[NSFileManager defaultManager] mountedVolumeURLsIncludingResourceValuesForKeys:(NSArray *)propertyKeys options:native];
    MineCFURLEnumerator *enumerator = [MineCFURLEnumerator new];
    enumerator->urls = [volumes copy];
    return (CFURLEnumeratorRef)enumerator;
}
CFURLEnumeratorResult CFURLEnumeratorGetNextURL(CFURLEnumeratorRef enumerator, CFURLRef *url, CFErrorRef *error) {
    if (error)
        *error = NULL;
    MineCFURLEnumerator *value = [(id)enumerator isKindOfClass:MineCFURLEnumerator.class] ? (MineCFURLEnumerator *)enumerator : nil;
    if (!value) return kCFURLEnumeratorError;
    if (value->index >= value->urls.count) {
        if (url) *url = NULL;
        return kCFURLEnumeratorEnd;
    }
    NSURL *next = value->urls[value->index++];
    if (url) *url = (CFURLRef)[next retain];
    return kCFURLEnumeratorSuccess;
}
Boolean CFURLGetFSRef(CFURLRef url, struct FSRef *reference) {
    const char *path = [(NSURL *)url fileSystemRepresentation];
    if (!path || !reference) return 0;
    /* The Carbon and CoreFoundation APIs share a registry of file identities. */
    static OSStatus (*makeRef)(const UInt8 *, FSRef *, Boolean *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *files = dlopen("/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices", RTLD_LAZY | RTLD_LOCAL);
        if (files) makeRef = (OSStatus (*)(const UInt8 *, FSRef *, Boolean *))dlsym(files, "FSPathMakeRef");
    });
    return makeRef && makeRef((const UInt8 *)path, reference, NULL) == 0;
}
CFBundleRef CFBundleGetBundleWithIdentifier(CFStringRef identifier) {
    return identifier ? (CFBundleRef)[NSBundle bundleWithIdentifier:(NSString *)identifier] : NULL;
}
CFDictionaryRef CFBundleGetInfoDictionary(CFBundleRef bundle) {
    return (CFDictionaryRef)[(NSBundle *)bundle infoDictionary];
}
CFURLRef CFBundleCopyBundleURL(CFBundleRef bundle) {
    return (CFURLRef)[[(NSBundle *)bundle bundleURL] copy];
}
CFBundleRef CFBundleCreate(CFAllocatorRef allocator, CFURLRef url) {
    if (!mineCFSystemAllocator(allocator) || !url) return NULL;
    NSBundle *bundle = [NSBundle bundleWithURL:(NSURL *)url];
    return bundle ? (CFBundleRef)[bundle retain] : NULL;
}
CFArrayRef CFBundleGetAllBundles(void) {
    return (CFArrayRef)[[NSBundle allBundles] copy];
}
CFURLRef CFBundleCopyResourceURL(CFBundleRef bundle, CFStringRef name, CFStringRef ext, CFStringRef subdir) {
    NSBundle *ns = (NSBundle *)bundle;
    if (!ns || !name) return NULL;
    NSURL *url = subdir ? [ns URLForResource:(NSString *)name withExtension:(NSString *)ext
                                subdirectory:(NSString *)subdir]
                        : [ns URLForResource:(NSString *)name withExtension:(NSString *)ext];
    return (CFURLRef)[url copy];
}
CFArrayRef CFBundleCopyResourceURLsOfType(CFBundleRef bundle, CFStringRef extension, CFStringRef subdirectory) {
    if (!bundle) return NULL;
    NSArray *paths = [(NSBundle *)bundle pathsForResourcesOfType:(NSString *)extension
                                                   inDirectory:(NSString *)subdirectory];
    NSMutableArray *urls = [NSMutableArray arrayWithCapacity:paths.count];
    for (NSString *path in paths) {
        NSURL *url = [NSURL fileURLWithPath:path];
        if (url) [urls addObject:url];
    }
    return (CFArrayRef)[urls copy];
}
static void *bundleResourcesSymbol(const char *name) {
    // The same resource manager must own the map used by Carbon Get1Resource.
    static void *manager;
    @synchronized(NSBundle.class) {
        if (!manager) manager=dlopen("/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",RTLD_LAZY|RTLD_LOCAL);
    }
    return manager ? dlsym(manager,name) : NULL;
}
CFBundleRefNum CFBundleOpenBundleResourceMap(CFBundleRef bundle) {
    typedef int (*Open)(NSBundle *,int *,int *,BOOL);
    Open openResources=(Open)bundleResourcesSymbol("mine_open_bundle_resource_files");
    int result=-1,localized=-1;
    if (openResources) openResources((id)bundle,&result,&localized,YES);
    return result;
}
SInt32 CFBundleOpenBundleResourceFiles(CFBundleRef bundle,CFBundleRefNum *common,CFBundleRefNum *localized) {
    typedef int (*Open)(NSBundle *,int *,int *,BOOL);
    if (common) *common=-1;
    if (localized) *localized=-1;
    Open openResources=(Open)bundleResourcesSymbol("mine_open_bundle_resource_files");
    return openResources ? openResources((id)bundle,common,localized,NO) : -193;
}
void CFBundleCloseBundleResourceMap(CFBundleRef bundle,CFBundleRefNum reference) {
    (void)bundle;
    void (*closeResources)(int)=bundleResourcesSymbol("CloseResFile");
    if (closeResources && reference>=0) closeResources(reference);
}
CFURLRef CFBundleCopyResourcesDirectoryURL(CFBundleRef bundle) {
    NSBundle *ns = (NSBundle *)bundle;
    NSString *path = ns.resourcePath;
    return path ? (CFURLRef)[[NSURL fileURLWithPath:path isDirectory:YES] copy] : NULL;
}
CFURLRef CFBundleCopyExecutableURL(CFBundleRef bundle) {
    return (CFURLRef)[[(NSBundle *)bundle executableURL] copy];
}
CFURLRef CFBundleCopyBuiltInPlugInsURL(CFBundleRef bundle) {
    NSBundle *ns = (NSBundle *)bundle;
    NSString *path = ns.builtInPlugInsPath;
    return path ? (CFURLRef)[[NSURL fileURLWithPath:path isDirectory:YES] copy] : NULL;
}
CFArrayRef CFBundleCopyBundleLocalizations(CFBundleRef bundle) {
    NSBundle *ns = (NSBundle *)bundle;
    if (!ns) return NULL;
    NSMutableArray *languages = [NSMutableArray arrayWithArray:ns.localizations];
    NSString *development = ns.developmentLocalization;
    if (development.length && ![languages containsObject:development])
        [languages addObject:development];
    return (CFArrayRef)[languages copy];
}
CFArrayRef CFBundleCopyLocalizationsForPreferences(CFArrayRef localizations, CFArrayRef preferences) {
    NSArray *available = (NSArray *)localizations;
    if (!available.count) return (CFArrayRef)[@[@"en"] copy];
    NSArray *result = preferences ? [NSBundle preferredLocalizationsFromArray:available
                                                                forPreferences:(NSArray *)preferences]
                                  : [NSBundle preferredLocalizationsFromArray:available];
    return (CFArrayRef)[result copy];
}
CFArrayRef CFBundleCopyPreferredLocalizationsFromArray(CFArrayRef localizations) {
    NSArray *available = (NSArray *)localizations;
    if (!available.count) return CFBundleCopyLocalizationsForPreferences(localizations, NULL);
    NSBundle *main = NSBundle.mainBundle;
    id mixed = main.infoDictionary[@"CFBundleAllowMixedLocalizations"];
    if (![mixed respondsToSelector:@selector(boolValue)] || ![mixed boolValue]) {
        NSMutableArray *preferred = [NSMutableArray arrayWithArray:main.preferredLocalizations ?: @[]];
        [preferred addObjectsFromArray:[NSLocale preferredLanguages]];
        return CFBundleCopyLocalizationsForPreferences(localizations, (CFArrayRef)preferred);
    }
    return CFBundleCopyLocalizationsForPreferences(localizations, NULL);
}
CFDictionaryRef CFBundleCopyInfoDictionaryForURL(CFURLRef url) {
    if (!url) return NULL;
    NSBundle *bundle = [NSBundle bundleWithURL:(NSURL *)url];
    NSDictionary *info = bundle.infoDictionary;
    return info ? (CFDictionaryRef)[info copy] : NULL;
}
CFDictionaryRef CFBundleCopyInfoDictionaryInDirectory(CFURLRef url) {
    return CFBundleCopyInfoDictionaryForURL(url);
}
Boolean CFBundleGetPackageInfoInDirectory(CFURLRef url, uint32_t *type, uint32_t *creator) {
    if (type) *type = 0;
    if (creator) *creator = 0;
    return url != NULL;
}
CFStringRef CFBundleCopyLocalizedString(CFBundleRef bundle, CFStringRef key, CFStringRef value, CFStringRef table) {
    return (CFStringRef)[[(NSBundle *)bundle localizedStringForKey:(NSString *)key value:(NSString *)value
                                                             table:(NSString *)table] copy];
}
CFStringRef CFBundleCopyLocalizedStringForLocalizations(CFBundleRef bundle, CFStringRef key, CFStringRef value,
                                                       CFStringRef table, CFArrayRef localizations) {
    return (CFStringRef)[[(NSBundle *)bundle localizedStringForKey:(NSString *)key value:(NSString *)value
        table:(NSString *)table localizations:(NSArray *)localizations] copy];
}
CFArrayRef CFBundleCreateBundlesFromDirectory(CFAllocatorRef allocator, CFURLRef directory, CFStringRef bundleType) {
    if (!mineCFSystemAllocator(allocator) || ![(NSURL *)directory isFileURL]) return NULL;
    NSArray *urls = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:(NSURL *)directory
        includingPropertiesForKeys:nil options:0 error:NULL];
    if (!urls) return NULL;
    NSMutableArray *bundles = [NSMutableArray array];
    for (NSURL *url in urls) {
        if (bundleType && ![url.pathExtension isEqual:(NSString *)bundleType]) continue;
        NSBundle *bundle = [NSBundle bundleWithURL:url];
        if (bundle && bundle.infoDictionary.count) [bundles addObject:bundle];
    }
    return (CFArrayRef)[bundles copy];
}
void *CFBundleGetFunctionPointerForName(CFBundleRef reference, CFStringRef name) {
    NSBundle *bundle = (NSBundle *)reference;
    const char *symbol = [(NSString *)name UTF8String];
    BOOL trace = getenv("MINE_TRACE_BUNDLE_LOOKUP") != NULL;
    if (!bundle || !symbol || !symbol[0]) {
        if (trace) fprintf(stderr, "mine: bundle lookup %s has no bundle\n", symbol ?: "(empty)");
        return NULL;
    }
    NSError *error = nil;
    if (![bundle loadAndReturnError:trace ? &error : NULL]) {
        if (trace) fprintf(stderr, "mine: bundle lookup %s %s load: %s\n", symbol,
                           bundle.bundlePath.fileSystemRepresentation, error.localizedDescription.UTF8String);
        return NULL;
    }
    const char *path=bundle.executablePath.fileSystemRepresentation;
    void *image = bundle == NSBundle.mainBundle ? dlopen(NULL, RTLD_LAZY) :
                  path ? dlopen(path,RTLD_NOLOAD | RTLD_LAZY) : NULL;
    if (!image) {
        if (trace) fprintf(stderr, "mine: bundle lookup %s image %s: %s\n", symbol,
                           path ?: "(none)", dlerror() ?: "(unknown)");
        return NULL;
    }
    void *function=dlsym(image,symbol);
    if (trace && !function) fprintf(stderr, "mine: bundle lookup %s symbol: %s\n",
                                    symbol, dlerror() ?: "(unknown)");
    dlclose(image);
    return function;
}
CFBundleRef CFBundleGetMainBundle(void) {
    @autoreleasepool {
        return (CFBundleRef)[NSBundle mainBundle];
    }
}
CFStringRef CFBundleGetIdentifier(CFBundleRef bundle) {
    return (CFStringRef)[(NSBundle *)bundle bundleIdentifier];
}
CFTypeRef CFBundleGetValueForInfoDictionaryKey(CFBundleRef bundle,CFStringRef key) {
    return bundle&&key?(CFTypeRef)[(NSBundle *)bundle objectForInfoDictionaryKey:(NSString *)key]:NULL;
}
static BOOL versionDigit(char c) { return c>='0' && c<='9'; }
uint32_t CFBundleGetVersionNumber(CFBundleRef bundle) {
    @autoreleasepool {
        id value=[(NSBundle *)bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
        if([value isKindOfClass:NSNumber.class]) {
            double number=[value doubleValue];
            return number>=0 && number<=UINT32_MAX ? [value unsignedIntValue] : 0;
        }
        if(![value isKindOfClass:NSString.class])return 0;
        const char *p=[value UTF8String];
        if(!versionDigit(*p))return 0;
        unsigned major=*p++-'0',minor=0,patch=0,stage=0x80,build=0;
        if(versionDigit(*p))major=major*10+(*p++-'0');
        if(*p=='.') { ++p;if(!versionDigit(*p))return 0;minor=*p++-'0';
            if(*p=='.') { ++p;if(!versionDigit(*p))return 0;patch=*p++-'0'; }
        }
        if(*p) {
            if(*p=='d')stage=0x20;
            else if(*p=='a')stage=0x40;
            else if(*p=='b')stage=0x60;
            else if(p[0]=='f' && p[1]=='c'){stage=0x80;++p;}
            else return 0;
            ++p;if(!versionDigit(*p))return 0;
            do { build=build*10+(*p++-'0');if(build>255)return 0; }while(versionDigit(*p));
            if(!build)return 0;
        }
        if(*p)return 0;
        return ((major/10*16+major%10)<<24)|(minor<<20)|(patch<<16)|(stage<<8)|build;
    }
}

/* Swift NSString hash SPI. Enumerating UTF-16 avoids recursing through
 * Swift native NSString.hash, which calls this entry point itself.
 * The C-string entry point receives ASCII bytes from the Swift ABI. */
CFHashCode CFStringHashNSString(id object) {
    if(![object isKindOfClass:NSString.class])
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"String hash requires NSString" userInfo:nil] raise];
    NSUInteger count=[object length];
    CFHashCode result=count;
    for(NSUInteger i=0;i<count;++i)result=result*31+[object characterAtIndex:i];
    return result;
}
CFHashCode CFStringHashCString(const uint8_t *bytes, CFIndex count) {
    if(count<0 || (count && !bytes))
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid ASCII string hash input" userInfo:nil] raise];
    CFHashCode result=(CFHashCode)count;
    for(CFIndex i=0;i<count;++i)result=result*31+bytes[i];
    return result;
}


CFStringRef const kCFStreamSocketSecurityLevelNegotiatedSSL=CFSTR("kCFStreamSocketSecurityLevelNegotiatedSSL");
CFStringRef const kCFStreamSocketSecurityLevelSSLv2=CFSTR("kCFStreamSocketSecurityLevelSSLv2");
CFStringRef const kCFStreamSocketSecurityLevelSSLv3=CFSTR("kCFStreamSocketSecurityLevelSSLv3");
CFStringRef const kCFStreamSocketSecurityLevelTLSv1=CFSTR("kCFStreamSocketSecurityLevelTLSv1");

Boolean CFURLSetResourcePropertyForKey(CFURLRef url, CFStringRef key, CFTypeRef value, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!url || !key) {
        if (error) *error = (CFErrorRef)[[NSError alloc] initWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil];
        return false;
    }
    @autoreleasepool {
        NSError *failure = nil;
        BOOL ok = [(NSURL *)url setResourceValue:(id)value forKey:(NSString *)key error:&failure];
        if (!ok && error)
            *error = (CFErrorRef)[(failure ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:nil]) retain];
        return ok;
    }
}
