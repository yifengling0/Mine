/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "FileSecurityPrivate.h"
#import "MineURI.hpp"
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSError.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSURL.h>
#include <errno.h>
#include <dlfcn.h>
#include <dispatch/dispatch.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSBundle.h>
#import <CoreServices/UTType.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <fcntl.h>
#include <mine/file_abi.h>
#include <mine/workspace_abi.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>
#include <charconv>
using namespace mine::uri;
namespace {
NSString *text(View s) {
    return [[[NSString alloc] initWithBytes:s.data() length:s.size()
                                   encoding:NSUTF8StringEncoding] autorelease];
}
NSString *text(const Part &s) {
    return s ? text(View(*s)) : nil;
}
NSString *raw(const std::string &s) {
    return text(View(s));
}
std::string utf8(NSString *s) {
    NSData *bytes = [s dataUsingEncoding:NSUTF8StringEncoding];
    return bytes.length ? std::string((const char *)bytes.bytes, bytes.length) : std::string{};
}
NSString *decoded(const Part &s) {
    return [text(s) stringByRemovingPercentEncoding];
}
void assign(Part &slot, NSString *s, View extra, bool encoded) {
    if (!s) {
        slot.reset();
        return;
    }
    std::string value = utf8(s);
    if (encoded && !isEncoded(value, extra))
        mineRaise(NSInvalidArgumentException, @"Invalid percent-encoded URL component");
    slot = encoded ? std::move(value) : encode(value, extra);
}
NSString *directoryPath(NSString *path) {
    return path.length > 1 && [path hasSuffix:@"/"] ? [path substringToIndex:path.length - 1]
                                                    : path;
}
constexpr View referencePrefix = "/.file/id=";
bool referenceComponents(View path, mine_file_reference &reference, View &suffix) {
    if (!path.starts_with(referencePrefix)) return false;
    path.remove_prefix(referencePrefix.size());
    const auto dot = path.find('.'), slash = path.find('/');
    const auto limit = slash == View::npos ? path.size() : slash;
    if (dot == View::npos || !dot || dot+1>=limit) return false;
    const auto volume = path.substr(0,dot), link = path.substr(dot+1,limit-dot-1);
    // Numeric tokens are opaque directory-entry identities supplied by the
    // host resolver. They must not be treated as paths or Linux inode numbers.
    reference = {sizeof(reference),MINE_FILE_REFERENCE_VERSION,0,0,0,0};
    auto first=std::from_chars(volume.data(),volume.data()+volume.size(),reference.volume);
    auto second=std::from_chars(link.data(),link.data()+link.size(),reference.link);
    if (first.ec!=std::errc{} || first.ptr!=volume.data()+volume.size() ||
        second.ec!=std::errc{} || second.ptr!=link.data()+link.size() || !reference.link) return false;
    suffix=path.substr(limit);
    return true;
}
NSString *referencePath(const URI &uri) {
    if (uri.host && !uri.host->empty() &&
        [text(uri.host) caseInsensitiveCompare:@"localhost"]!=NSOrderedSame) return nil;
    mine_file_reference reference{};View suffix;
    if (!referenceComponents(uri.path,reference,suffix)) return nil;
    char path[MINE_FILE_REFERENCE_PATH_CAPACITY];
    const long bytes=mine_file_reference_path(&reference,path,sizeof(path));
    if (bytes<=0 || bytes>sizeof(path) || path[bytes-1]) return nil;
    NSString *base=[NSString stringWithUTF8String:path];
    if (!base) return nil;
    if (suffix.empty() || suffix=="/") return directoryPath(base);
    NSString *tail=raw(std::string(suffix)).stringByRemovingPercentEncoding;
    if (!tail) return nil;
    if ([base isEqual:@"/"]) tail=[tail substringFromIndex:1];
    return [[base stringByAppendingString:tail] stringByStandardizingPath];
}
NSDictionary *bookmarkRecord(NSData *data) {
    if (![data isKindOfClass:NSData.class]) return nil;
    NSDictionary *record = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:nullptr error:nullptr];
    if (![record isKindOfClass:NSDictionary.class] ||
        ![record[@"MineURLBookmark"] isEqual:@1] ||
        ![record[@"url"] isKindOfClass:NSString.class]) return nil;
    return record;
}

enum class BookmarkAccess : uint8_t { none, readOnly, readWrite };

BOOL hasLocalBookmarkAccess(NSURL *url, BookmarkAccess scope) {
    const char *path = url.fileSystemRepresentation;
    if (!path || scope == BookmarkAccess::none) return NO;
    NSString *home = NSHomeDirectory().stringByResolvingSymlinksInPath;
    NSString *resolved = url.path.stringByResolvingSymlinksInPath;
    if (home.length <= 1 || (![resolved isEqual:home] &&
        ![resolved hasPrefix:[home stringByAppendingString:@"/"]])) return NO;
    struct stat file;
    if (stat(path, &file) || (!S_ISREG(file.st_mode) && !S_ISDIR(file.st_mode))) return NO;
    int mode = R_OK | (scope == BookmarkAccess::readWrite ? W_OK : 0);
    if (S_ISDIR(file.st_mode)) mode |= X_OK;
    // A guest bookmark remembers an accessible file. The host still checks each filesystem operation.
    return access(path, mode) == 0;
}
struct VolumeIdentity {
    uint32_t device;
    int32_t filesystem[2];
};
int readVolume(const char *path, struct statfs &volume, VolumeIdentity &identity) {
    int fd = open(path, O_EVTONLY | O_CLOEXEC);
    if (fd < 0)
        return errno;
    struct stat file;
    int error = fstatfs(fd, &volume) || fstat(fd, &file) ? errno : 0;
    close(fd);
    if (!error)
        identity = {static_cast<uint32_t>(file.st_dev), {volume.f_fsid.val[0], volume.f_fsid.val[1]}};
    return error;
}
} // namespace
#define URL_KEY(name) NSURLResourceKey const name = @ #name
URL_KEY(NSURLNameKey);
URL_KEY(NSURLLocalizedNameKey);
URL_KEY(NSURLIsDirectoryKey);
URL_KEY(NSURLIsRegularFileKey);
URL_KEY(NSURLIsSymbolicLinkKey);
URL_KEY(NSURLIsAliasFileKey);
URL_KEY(NSURLIsHiddenKey);
URL_KEY(NSURLFileSizeKey);
URL_KEY(NSURLFileSecurityKey);
URL_KEY(NSURLContentModificationDateKey);
URL_KEY(NSURLCreationDateKey);
URL_KEY(NSURLIsReadableKey);
URL_KEY(NSURLIsWritableKey);
URL_KEY(NSURLIsExecutableKey);
URL_KEY(NSURLParentDirectoryURLKey);
URL_KEY(NSURLVolumeAvailableCapacityKey);
URL_KEY(NSURLVolumeAvailableCapacityForImportantUsageKey);
URL_KEY(NSURLVolumeAvailableCapacityForOpportunisticUsageKey);
URL_KEY(NSURLVolumeTotalCapacityKey);
URL_KEY(NSURLVolumeIdentifierKey);
URL_KEY(NSURLVolumeNameKey);
URL_KEY(NSURLVolumeIsRemovableKey);
URL_KEY(NSURLVolumeIsEjectableKey);
URL_KEY(NSURLHasHiddenExtensionKey);
URL_KEY(NSURLTagNamesKey);
URL_KEY(NSURLCustomIconKey);
URL_KEY(NSURLEffectiveIconKey);
URL_KEY(NSURLLabelColorKey);
URL_KEY(NSURLThumbnailKey);
URL_KEY(NSURLThumbnailDictionaryKey);
NSString *const NSThumbnail1024x1024SizeKey = @"NSThumbnail1024x1024SizeKey";
URL_KEY(NSURLAttributeModificationDateKey);
URL_KEY(NSURLContentAccessDateKey);
URL_KEY(NSURLFileAllocatedSizeKey);
URL_KEY(NSURLFileResourceIdentifierKey);
URL_KEY(NSURLDocumentIdentifierKey);
URL_KEY(NSURLFileIdentifierKey);
URL_KEY(NSURLFileResourceTypeKey);
URL_KEY(NSURLIsExcludedFromBackupKey);
URL_KEY(NSURLIsMountTriggerKey);
URL_KEY(NSURLIsPackageKey);
URL_KEY(NSURLIsApplicationKey);
URL_KEY(NSURLIsSystemImmutableKey);
URL_KEY(NSURLIsUbiquitousItemKey);
URL_KEY(NSURLIsUserImmutableKey);
URL_KEY(NSURLIsVolumeKey);
URL_KEY(NSURLLabelNumberKey);
URL_KEY(NSURLLinkCountKey);
URL_KEY(NSURLLocalizedLabelKey);
URL_KEY(NSURLLocalizedTypeDescriptionKey);
URL_KEY(NSURLPathKey);
URL_KEY(NSURLPreferredIOBlockSizeKey);
URL_KEY(NSURLTotalFileAllocatedSizeKey);
URL_KEY(NSURLTotalFileSizeKey);
URL_KEY(NSURLTypeIdentifierKey);
URL_KEY(NSURLContentTypeKey);
URL_KEY(NSURLQuarantinePropertiesKey);
URL_KEY(NSURLUbiquitousItemDownloadingErrorKey);
URL_KEY(NSURLUbiquitousItemDownloadingStatusKey);
URL_KEY(NSURLUbiquitousItemIsDownloadedKey);
URL_KEY(NSURLUbiquitousItemHasUnresolvedConflictsKey);
URL_KEY(NSURLUbiquitousItemIsDownloadingKey);
URL_KEY(NSURLUbiquitousItemIsUploadedKey);
URL_KEY(NSURLUbiquitousItemIsUploadingKey);
URL_KEY(NSURLUbiquitousItemUploadingErrorKey);
URL_KEY(NSURLVolumeCreationDateKey);
URL_KEY(NSURLVolumeIsAutomountedKey);
URL_KEY(NSURLVolumeIsBrowsableKey);
URL_KEY(NSURLVolumeIsInternalKey);
URL_KEY(NSURLVolumeIsJournalingKey);
URL_KEY(NSURLVolumeIsLocalKey);
URL_KEY(NSURLVolumeIsReadOnlyKey);
URL_KEY(NSURLVolumeLocalizedFormatDescriptionKey);
URL_KEY(NSURLVolumeLocalizedNameKey);
URL_KEY(NSURLVolumeMaximumFileSizeKey);
URL_KEY(NSURLVolumeResourceCountKey);
URL_KEY(NSURLVolumeSupportsAdvisoryFileLockingKey);
URL_KEY(NSURLVolumeSupportsCasePreservedNamesKey);
URL_KEY(NSURLVolumeSupportsCaseSensitiveNamesKey);
URL_KEY(NSURLVolumeSupportsExtendedSecurityKey);
URL_KEY(NSURLVolumeSupportsFileCloningKey);
URL_KEY(NSURLVolumeSupportsHardLinksKey);
URL_KEY(NSURLVolumeSupportsJournalingKey);
URL_KEY(NSURLVolumeSupportsPersistentIDsKey);
URL_KEY(NSURLVolumeSupportsRenamingKey);
URL_KEY(NSURLVolumeSupportsRootDirectoryDatesKey);
URL_KEY(NSURLVolumeSupportsSparseFilesKey);
URL_KEY(NSURLVolumeSupportsSymbolicLinksKey);
URL_KEY(NSURLVolumeSupportsVolumeSizesKey);
URL_KEY(NSURLVolumeSupportsZeroRunsKey);
URL_KEY(NSURLVolumeURLForRemountingKey);
URL_KEY(NSURLVolumeURLKey);
URL_KEY(NSURLVolumeUUIDStringKey);
#undef URL_KEY
NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusCurrent = @"NSURLUbiquitousItemDownloadingStatusCurrent";
NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusDownloaded = @"NSURLUbiquitousItemDownloadingStatusDownloaded";
NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusNotDownloaded = @"NSURLUbiquitousItemDownloadingStatusNotDownloaded";
NSString *const NSURLFileResourceTypeNamedPipe = @"NSURLFileResourceTypeNamedPipe";
NSString *const NSURLFileResourceTypeCharacterSpecial = @"NSURLFileResourceTypeCharacterSpecial";
NSString *const NSURLFileResourceTypeDirectory = @"NSURLFileResourceTypeDirectory";
NSString *const NSURLFileResourceTypeBlockSpecial = @"NSURLFileResourceTypeBlockSpecial";
NSString *const NSURLFileResourceTypeRegular = @"NSURLFileResourceTypeRegular";
NSString *const NSURLFileResourceTypeSymbolicLink = @"NSURLFileResourceTypeSymbolicLink";
NSString *const NSURLFileResourceTypeSocket = @"NSURLFileResourceTypeSocket";
NSString *const NSURLFileResourceTypeUnknown = @"NSURLFileResourceTypeUnknown";

enum class MetadataState { unread, missing, present, unavailable, failed };
static MetadataState readAttribute(NSURL *url,const char *name,NSData **data,NSError **error) {
    const char *path=url.fileSystemRepresentation;
    if(!path){mineFileError(error,url.path,EINVAL,NO);return MetadataState::failed;}
    long size=mine_file_read_attribute(path,name,nullptr,0,1);
    if(size<0) {
        if(errno==ENOATTR)return MetadataState::missing;
        if(errno==ENOTSUP||errno==EOPNOTSUPP)return MetadataState::unavailable;
        mineFileError(error,url.path,errno,NO);return MetadataState::failed;
    }
    NSMutableData *bytes=[NSMutableData dataWithLength:(NSUInteger)size];
    long actual=mine_file_read_attribute(path,name,bytes.mutableBytes,(uint64_t)size,1);
    if(actual<0){mineFileError(error,url.path,errno,NO);return MetadataState::failed;}
    if(actual>size){mineFileError(error,url.path,ERANGE,NO);return MetadataState::failed;}
    bytes.length=(NSUInteger)actual;
    if(data)*data=bytes;
    return MetadataState::present;
}
static MetadataState finderInfo(NSURL *url,NSData **data,NSError **error) {
    MetadataState state=readAttribute(url,"com.apple.FinderInfo",data,error);
    if(state==MetadataState::present&&(*data).length!=32) {
        mineFileError(error,url.path,EFTYPE,NO);return MetadataState::failed;
    }
    return state;
}
static uint16_t finderFlags(NSData *data) {
    const uint8_t *bytes=(const uint8_t *)data.bytes;
    return bytes?(uint16_t(bytes[8])<<8)|bytes[9]:0;
}
// Finder stores a custom icon family as the 'icns' resource with ID -16455.
static NSData *customIconResource(NSData *fork) {
    const auto *bytes = (const uint8_t *)fork.bytes;
    size_t size = fork.length;
    auto fits = [](size_t pos, size_t length, size_t limit) { return pos <= limit && length <= limit - pos; };
    auto u16 = [bytes](size_t i) -> uint32_t { return (uint32_t(bytes[i]) << 8) | bytes[i+1]; };
    auto u32 = [&u16](size_t i) -> uint32_t { return (u16(i) << 16) | u16(i+2); };
    if (!fits(0,16,size)) return nil;
    size_t data=u32(0), map=u32(4), dataSize=u32(8), mapSize=u32(12);
    if (!fits(map,mapSize,size) || mapSize<28 || !fits(data,dataSize,size)) return nil;
    size_t types=map+u16(map+24), mapEnd=map+mapSize;
    if (!fits(types,2,mapEnd)) return nil;
    size_t lastType=u16(types);
    if (lastType==0xffff || !fits(types+2,8*(lastType+1),mapEnd)) return nil;
    for (size_t i=0;i<=lastType;i++) {
        size_t type=types+2+8*i;
        if (u32(type)!=0x69636e73) continue;
        size_t lastRef=u16(type+4), refs=types+u16(type+6);
        if (lastRef==0xffff || !fits(refs,12*(lastRef+1),mapEnd)) return nil;
        for (size_t j=0;j<=lastRef;j++) {
            size_t ref=refs+12*j;
            if ((int16_t)u16(ref)!=-16455) continue;
            size_t record=data+(u32(ref+4)&0x00ffffff);
            if (!fits(record,4,data+dataSize)) return nil;
            size_t length=u32(record);
            if (!fits(record+4,length,data+dataSize) || length<8 || u32(record+4)!=0x69636e73) return nil;
            return [fork subdataWithRange:NSMakeRange(record+4,length)];
        }
        return nil;
    }
    return nil;
}
static NSArray *tagNames(NSData *data,NSURL *url,NSError **error) {
    id plist=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nullptr error:nullptr];
    if(![plist isKindOfClass:NSArray.class]){mineFileError(error,url.path,EFTYPE,NO);return nil;}
    NSMutableArray *names=[NSMutableArray array];
    for(id item in plist) {
        if(![item isKindOfClass:NSString.class]){mineFileError(error,url.path,EFTYPE,NO);return nil;}
        NSString *name=item;NSUInteger length=name.length;
        // Finder stores an optional trailing newline and label-color digit;
        // NSURLTagNamesKey exposes the name, rather than that presentation data.
        if(length>=2&&[name characterAtIndex:length-2]=='\n'&&
           [name characterAtIndex:length-1]>='0'&&[name characterAtIndex:length-1]<='7')
            name=[name substringToIndex:length-2];
        if(![names containsObject:name])[names addObject:name];
    }
    return [[names copy] autorelease];
}

static bool isVolumePresentationKey(NSString *key) {
    return [key isEqual:NSURLVolumeNameKey] || [key isEqual:NSURLVolumeLocalizedNameKey] || [key isEqual:NSURLVolumeIsBrowsableKey] || [key isEqual:NSURLVolumeIsRemovableKey] ||
           [key isEqual:NSURLVolumeIsEjectableKey];
}

static id volumePresentationValue(NSString *key, NSString *name, unsigned flags) {
    if ([key isEqual:NSURLVolumeNameKey] || [key isEqual:NSURLVolumeLocalizedNameKey]) return name;
    if ([key isEqual:NSURLVolumeIsBrowsableKey]) return @((BOOL)!(flags & MINE_VOLUME_HIDDEN));
    if ([key isEqual:NSURLVolumeIsRemovableKey] && (flags & MINE_VOLUME_MEDIA_REMOVABLE_KNOWN))
        return @((BOOL)!!(flags & MINE_VOLUME_MEDIA_REMOVABLE));
    if ([key isEqual:NSURLVolumeIsEjectableKey] && (flags & MINE_VOLUME_EJECTABLE_KNOWN))
        return @((BOOL)!!(flags & MINE_VOLUME_EJECTABLE));
    return nil;
}
#include "NSURLQuarantine.inc"
#include "NSURLAdditionalResources.inc"

@implementation NSURLQueryItem
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value {
    return [[[self alloc] initWithName:name value:value] autorelease];
}
- (instancetype)initWithName:(NSString *)name value:(NSString *)value {
    if (!name) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Query items require a name");
    }
    if ((self = [super init])) {
        _name = [name copy];
        _value = [value copy];
    }
    return self;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSURLQueryItem class]] && [_name isEqual:[o name]] &&
           (_value == [o value] || [_value isEqual:[o value]]);
}
- (NSUInteger)hash {
    return _name.hash ^ (_value.hash << 1);
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_name release];
    [_value release];
    [super dealloc];
}
@end
@implementation NSURLComponents {
    URI _parts;
}
+ (instancetype)componentsWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
    return [[[self alloc] initWithURL:url resolvingAgainstBaseURL:resolve] autorelease];
}
- (instancetype)initWithString:(NSString *)s {
    if (!(self = [super init]))
        return nil;
    auto parsed = s ? parse(utf8(s)) : std::nullopt;
    if (!parsed) {
        [self release];
        return nil;
    }
    _parts = std::move(*parsed);
    return self;
}
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
    return [self initWithString:resolve ? url.absoluteString : url.relativeString];
}
- (NSString *)scheme {
    return text(_parts.scheme);
}
- (void)setScheme:(NSString *)s {
    if (s && !validScheme(utf8(s)))
        mineRaise(NSInvalidArgumentException, @"Invalid URL scheme");
    _parts.scheme = s ? Part(utf8(s)) : Part{};
}
#define COMPONENT(name, Name, extra)                                                               \
    -(NSString *)name {                                                                            \
        return decoded(_parts.name);                                                               \
    }                                                                                              \
    -(NSString *)percentEncoded##Name {                                                            \
        return text(_parts.name);                                                                  \
    }                                                                                              \
    -(void)set##Name : (NSString *)s {                                                             \
        assign(_parts.name, s, extra, false);                                                      \
    }                                                                                              \
    -(void)setPercentEncoded##Name : (NSString *)s {                                               \
        assign(_parts.name, s, extra, true);                                                       \
    }
COMPONENT(user, User, userExtra)
    COMPONENT(password, Password, passwordExtra) COMPONENT(host, Host, hostExtra)
        COMPONENT(query, Query, queryExtra) COMPONENT(fragment, Fragment, queryExtra)
#undef COMPONENT
    - (NSString *)percentEncodedPath {
    return raw(_parts.path);
}
- (NSString *)path {
    return self.percentEncodedPath.stringByRemovingPercentEncoding;
}
- (void)setPath:(NSString *)s {
    _parts.path = encode(utf8(s), pathExtra);
}
- (void)setPercentEncodedPath:(NSString *)s {
    auto p = utf8(s);
    if (!isEncoded(p, pathExtra))
        mineRaise(NSInvalidArgumentException, @"Invalid percent-encoded path");
    _parts.path = std::move(p);
}
- (NSNumber *)port {
    return _parts.port && !_parts.port->empty() ? @([text(_parts.port) longLongValue]) : nil;
}
- (void)setPort:(NSNumber *)p {
    if (p && p.longLongValue < 0)
        mineRaise(NSInvalidArgumentException, @"Negative URL port");
    _parts.port = p ? Part(utf8(p.stringValue)) : Part{};
}
- (NSArray *)mineQueryItemsDecodingPercentEscapes:(BOOL)decode {
    if (!_parts.query)
        return nil;
    NSMutableArray *items = [NSMutableArray array];
    if (!_parts.query->empty())
        for (NSString *pair in [self.percentEncodedQuery componentsSeparatedByString:@"&"]) {
            NSRange sep = [pair rangeOfString:@"=" options:NSLiteralSearch];
            NSString *name =
                sep.location == NSNotFound ? pair : [pair substringToIndex:sep.location];
            NSString *value =
                sep.location == NSNotFound ? nil : [pair substringFromIndex:sep.location + 1];
            NSString *decodedName = decode ? name.stringByRemovingPercentEncoding : name;
            NSString *decodedValue = decode ? value.stringByRemovingPercentEncoding : value;
            if (!decodedName || (value && !decodedValue))
                return nil;
            [items addObject:[NSURLQueryItem queryItemWithName:decodedName value:decodedValue]];
        }
    return [[items copy] autorelease];
}
- (NSArray *)queryItems { return [self mineQueryItemsDecodingPercentEscapes:YES]; }
- (NSArray *)percentEncodedQueryItems { return [self mineQueryItemsDecodingPercentEscapes:NO]; }
- (void)mineSetQueryItems:(NSArray *)items alreadyEncoded:(BOOL)encoded {
    if (!items) {
        _parts.query.reset();
        return;
    }
    std::string result;
    bool first = true;
    for (NSURLQueryItem *item in items) {
        std::string name = utf8(item.name);
        std::string value = utf8(item.value);
        if (encoded && (!isEncoded(name, itemExtra) || !isEncoded(value, "!$'()*+,;=:@/?")))
            mineRaise(NSInvalidArgumentException, @"Invalid percent-encoded query item");
        if (!first)
            result += '&';
        first = false;
        result += encoded ? name : encode(name, itemExtra);
        if (item.value)
            result += "=" + (encoded ? value : encode(value, itemExtra));
    }
    _parts.query = std::move(result);
}
- (void)setQueryItems:(NSArray *)items { [self mineSetQueryItems:items alreadyEncoded:NO]; }
- (void)setPercentEncodedQueryItems:(NSArray *)items { [self mineSetQueryItems:items alreadyEncoded:YES]; }
- (NSString *)string {
    return text(_parts.string());
}
- (NSURL *)URL {
    return [self URLRelativeToURL:nil];
}
- (NSURL *)URLRelativeToURL:(NSURL *)base {
    NSString *s = self.string;
    return s ? [NSURL URLWithString:s relativeToURL:base] : nil;
}
- (id)copyWithZone:(NSZone *)zone {
    NSURLComponents *copy = [NSURLComponents new];
    copy->_parts = _parts;
    return copy;
}
@end
@interface NSURL (MineFilePresentation)
- (id)mineResourceImageForKey:(NSString *)key finderLabel:(NSUInteger)label customIconData:(NSData *)data;
@end

@implementation NSURL {
    URI _relative, _absolute;
    NSURL *_baseURL;
    NSString *_relativeString, *_absoluteString;
    NSMutableDictionary *_resourceValueCache;
    BookmarkAccess _bookmarkAccess;
}
+ (instancetype)URLWithString:(NSString *)s {
    return [[[self alloc] initWithString:s] autorelease];
}
+ (instancetype)URLWithString:(NSString *)s relativeToURL:(NSURL *)b {
    return [[[self alloc] initWithString:s relativeToURL:b] autorelease];
}
+ (instancetype)URLWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base {
    return [[[self alloc] initWithDataRepresentation:data relativeToURL:base] autorelease];
}
- (instancetype)initWithDataRepresentation:(NSData *)data relativeToURL:(NSURL *)base {
    NSString *string = data ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease] : nil;
    return [self initWithString:string relativeToURL:base];
}
- (NSData *)dataRepresentation {
    return [self.relativeString dataUsingEncoding:NSUTF8StringEncoding];
}
- (instancetype)initWithString:(NSString *)s {
    return [self initWithString:s relativeToURL:nil];
}
- (instancetype)initWithString:(NSString *)s relativeToURL:(NSURL *)b {
    if (!(self = [super init]))
        return nil;
    std::string rep = utf8(s);
    auto parsed = s ? parse(rep) : std::nullopt;
    if (!parsed) {
        [self release];
        return nil;
    }
    _relative = std::move(*parsed);
    _relativeString = [s copy];
    _baseURL = _relative.scheme ? nil : [b.absoluteURL retain];
    _absolute = _baseURL ? resolve(_relative, _baseURL->_absolute) : _relative;
    _absoluteString = [text(_absolute.string()) copy];
    return self;
}
+ (instancetype)fileURLWithPath:(NSString *)p {
    return [[[self alloc] initFileURLWithPath:p] autorelease];
}
+ (instancetype)fileURLWithPath:(NSString *)p isDirectory:(BOOL)d {
    return [[[self alloc] initFileURLWithPath:p isDirectory:d] autorelease];
}
+ (instancetype)fileURLWithPath:(NSString *)p relativeToURL:(NSURL *)b {
    return [[[self alloc] initFileURLWithPath:p relativeToURL:b] autorelease];
}
+ (instancetype)fileURLWithPath:(NSString *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
    return [[[self alloc] initFileURLWithPath:p isDirectory:d relativeToURL:b] autorelease];
}
- (instancetype)initFileURLWithPath:(NSString *)p {
    return [self initFileURLWithPath:p relativeToURL:nil];
}
- (instancetype)initFileURLWithPath:(NSString *)p isDirectory:(BOOL)d {
    return [self initFileURLWithPath:p isDirectory:d relativeToURL:nil];
}
- (instancetype)initFileURLWithPath:(NSString *)p relativeToURL:(NSURL *)b {
    NSURL *candidate = [self initFileURLWithPath:p isDirectory:[p hasSuffix:@"/"] relativeToURL:b];
    if (!candidate || candidate.hasDirectoryPath)
        return candidate;
    struct stat st;
    const char *fs = candidate.fileSystemRepresentation;
    if (fs && !stat(fs, &st) && S_ISDIR(st.st_mode)) {
        Class cls = [candidate class];
        [candidate release];
        return [[cls alloc] initFileURLWithPath:p isDirectory:YES relativeToURL:b];
    }
    return candidate;
}
- (instancetype)initFileURLWithPath:(NSString *)p isDirectory:(BOOL)d relativeToURL:(NSURL *)b {
    if (!p || !p.fileSystemRepresentation) {
        [self release];
        return nil;
    }
    NSString *path = p.stringByExpandingTildeInPath;
    BOOL full = [path hasPrefix:@"/"];
    if (!full && !b) {
        char *cwd = getcwd(NULL, 0);
        if (!cwd) {
            [self release];
            return nil;
        }
        NSString *base = [NSString stringWithUTF8String:cwd];
        free(cwd);
        path = [base stringByAppendingPathComponent:path];
        full = YES;
    }
    std::string escaped = encode(utf8(path), pathExtra);
    if (d && (escaped.empty() || escaped.back() != '/'))
        escaped += '/';
    if (!d)
        while (escaped.size() > 1 && escaped.back() == '/')
            escaped.pop_back();
    if (full)
        escaped = "file://" + escaped;
    else if (escaped.substr(0, escaped.find('/')).find(':') != View::npos)
        escaped = "./" + escaped;
    return [self initWithString:raw(escaped) relativeToURL:full ? nil : b];
}
@synthesize relativeString = _relativeString, absoluteString = _absoluteString, baseURL = _baseURL;
- (NSURL *)absoluteURL {
    return _baseURL ? [NSURL URLWithString:_absoluteString] : self;
}
- (NSString *)description {
    return _absoluteString;
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[NSURL class]] && [_absoluteString isEqual:[o absoluteString]];
}
- (NSUInteger)hash {
    return _absoluteString.hash;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (NSString *)relativePath {
    if (self.isFileReferenceURL) return self.path;
    return directoryPath(raw(_relative.path).stringByRemovingPercentEncoding);
}
- (NSString *)path {
    if (self.isFileReferenceURL) return referencePath(_absolute);
    return directoryPath(raw(_absolute.path).stringByRemovingPercentEncoding);
}
- (NSString *)scheme {
    return text(_absolute.scheme);
}
- (NSString *)host {
    return decoded(_absolute.host);
}
- (NSString *)user {
    return decoded(_absolute.user);
}
- (NSString *)password {
    return decoded(_absolute.password);
}
- (NSNumber *)port {
    return _absolute.port && !_absolute.port->empty() ? @([text(_absolute.port) longLongValue])
                                                      : nil;
}
- (NSString *)query {
    return text(_absolute.query);
}
- (NSString *)fragment {
    return text(_absolute.fragment);
}
- (NSString *)resourceSpecifier {
    NSRange r = [_absoluteString rangeOfString:@":" options:NSLiteralSearch];
    return _absolute.scheme ? [_absoluteString substringFromIndex:r.location + 1] : _absoluteString;
}
- (BOOL)isFileURL {
    return [self.scheme.lowercaseString isEqual:@"file"];
}
- (BOOL)isFileReferenceURL {
    return self.fileURL && _absolute.path.starts_with(referencePrefix);
}
- (NSURL *)fileReferenceURL {
    if (self.isFileReferenceURL) return self;
    const char *path=self.fileSystemRepresentation;
    if (!path) return nil;
    mine_file_reference reference={sizeof(reference),MINE_FILE_REFERENCE_VERSION,0,0,0,0};
    if (mine_file_reference_create(path,&reference)) return nil;
    NSString *value=[NSString stringWithFormat:@"file:///.file/id=%llu.%llu%@",
        (unsigned long long)reference.volume,(unsigned long long)reference.link,
        reference.flags&MINE_FILE_REFERENCE_DIRECTORY ? @"/" : @""];
    return [NSURL URLWithString:value];
}
- (BOOL)hasDirectoryPath {
    return !_absolute.path.empty() && _absolute.path.back() == '/';
}
- (NSArray *)pathComponents {
    return self.path.pathComponents;
}
- (NSString *)lastPathComponent {
    return self.path.lastPathComponent;
}
- (NSString *)pathExtension {
    return self.path.pathExtension;
}
- (NSURL *)standardizedURL {
    URI result = _absolute;
    result.path = removeDots(result.path);
    return [NSURL URLWithString:text(result.string())];
}
- (NSURL *)URLByStandardizingPath {
    return self.standardizedURL;
}
- (NSURL *)URLByResolvingSymlinksInPath {
    // An unresolved file identity must not flow through the nil-path file URL
    // initializer, which would substitute the current working directory.
    if (self.isFileReferenceURL) return self.filePathURL.URLByResolvingSymlinksInPath;
    return self.fileURL ? [NSURL fileURLWithPath:self.path.stringByResolvingSymlinksInPath
                                     isDirectory:self.hasDirectoryPath]
                        : self;
}
- (NSURL *)filePathURL {
    if (!self.fileURL) return nil;
    if (!self.isFileReferenceURL) return self;
    NSString *path=self.path;
    return path ? [NSURL fileURLWithPath:path isDirectory:self.hasDirectoryPath] : nil;
}
- (const char *)fileSystemRepresentation {
    if (!self.fileURL)
        return NULL;
    NSString *host = self.host;
    return !host.length || [host caseInsensitiveCompare:@"localhost"] == NSOrderedSame
               ? self.path.fileSystemRepresentation
               : NULL;
}
- (BOOL)getFileSystemRepresentation:(char *)out maxLength:(NSUInteger)n {
    // This also preserves rejection of remote hosts and unresolved file IDs.
    const char *path=self.fileSystemRepresentation;
    if (!path || !out || strlen(path)>=n) return NO;
    memcpy(out,path,strlen(path)+1);
    return YES;
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)part {
    NSURL *candidate = [self URLByAppendingPathComponent:part isDirectory:[part hasSuffix:@"/"]];
    if (!candidate || candidate.hasDirectoryPath || !candidate.fileURL)
        return candidate;
    struct stat st;
    const char *fs = candidate.fileSystemRepresentation;
    if (fs && !stat(fs, &st) && S_ISDIR(st.st_mode))
        return [self URLByAppendingPathComponent:part isDirectory:YES];
    return candidate;
}
- (NSURL *)URLByAppendingPathComponent:(NSString *)part isDirectory:(BOOL)dir {
    if (!part)
        return nil;
    if (self.isFileReferenceURL) return [self.filePathURL URLByAppendingPathComponent:part isDirectory:dir];
    URI next = _relative;
    std::string tail = encode(utf8(part), pathExtra);
    size_t i = 0;
    while (i < tail.size() && tail[i] == '/')
        i++;
    if ((next.authority() || !next.path.empty()) && !next.path.ends_with("/"))
        next.path += '/';
    next.path += tail.substr(i);
    if (dir && !next.path.ends_with("/"))
        next.path += '/';
    return [NSURL URLWithString:text(next.string()) relativeToURL:_baseURL];
}
- (NSURL *)URLByDeletingLastPathComponent {
    if (self.isFileReferenceURL) return self.filePathURL.URLByDeletingLastPathComponent;
    URI next = _relative;
    while (next.path.size() > 1 && next.path.back() == '/')
        next.path.pop_back();
    size_t slash = next.path.rfind('/');
    View last = View(next.path).substr(slash == View::npos ? 0 : slash + 1);
    if (last == "." || last == "..")
        next.path += "/../";
    else if (slash == View::npos)
        next.path = "./";
    else
        next.path.resize(slash + 1);
    return [NSURL URLWithString:text(next.string()) relativeToURL:_baseURL];
}
- (NSURL *)URLByAppendingPathExtension:(NSString *)ext {
    if (!ext || [ext hasPrefix:@"/"])
        return nil;
    if (self.isFileReferenceURL) return [self.filePathURL URLByAppendingPathExtension:ext];
    if (!ext.length)
        return self;
    URI next = _relative;
    bool dir = self.hasDirectoryPath;
    if (dir && next.path.size() > 1)
        next.path.pop_back();
    if (next.path.empty() || next.path == "/")
        return nil;
    next.path += "." + encode(utf8(ext), passwordExtra);
    if (dir)
        next.path += '/';
    return [NSURL URLWithString:text(next.string()) relativeToURL:_baseURL];
}
- (NSURL *)URLByDeletingPathExtension {
    if (self.isFileReferenceURL) return self.filePathURL.URLByDeletingPathExtension;
    URI next = _relative;
    bool dir = self.hasDirectoryPath;
    if (dir && next.path.size() > 1)
        next.path.pop_back();
    auto slash = next.path.rfind('/'), dot = next.path.rfind('.');
    auto start = slash == View::npos ? 0 : slash + 1;
    if (dot == View::npos || dot <= start || next.path.substr(start) == "..")
        return self;
    next.path.resize(dot);
    if (dir)
        next.path += '/';
    return [NSURL URLWithString:text(next.string()) relativeToURL:_baseURL];
}
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error {
    const char *fs = self.fileSystemRepresentation;
    if (fs && !access(fs, F_OK))
        return YES;
    mineFileError(error, self.path, fs ? errno : EINVAL, NO);
    return NO;
}
- (NSData *)bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options
      includingResourceValuesForKeys:(NSArray *)keys
                       relativeToURL:(NSURL *)relativeURL error:(NSError **)error {
    if (self.isFileReferenceURL) {
        NSURL *path=self.filePathURL;
        if (!path) { mineFileError(error,nil,ENOENT,NO);return nil; }
        return [path bookmarkDataWithOptions:options includingResourceValuesForKeys:keys
                              relativeToURL:relativeURL.filePathURL ?: relativeURL error:error];
    }
    if (error) *error = nil;
    constexpr NSUInteger supported = NSURLBookmarkCreationMinimalBookmark |
                                      NSURLBookmarkCreationSuitableForBookmarkFile |
                                      NSURLBookmarkCreationWithSecurityScope |
                                      NSURLBookmarkCreationSecurityScopeAllowOnlyReadAccess;
    BOOL suitableForFile = (options & NSURLBookmarkCreationSuitableForBookmarkFile) != 0;
    BOOL scoped = (options & NSURLBookmarkCreationWithSecurityScope) != 0;
    BOOL readOnly = (options & NSURLBookmarkCreationSecurityScopeAllowOnlyReadAccess) != 0;
    if (!self.absoluteString.length || (options & ~supported) || (readOnly && !scoped)) {
        mineFileError(error, self.path, options & ~supported ? ENOTSUP : EINVAL, NO);
        return nil;
    }
    if (suitableForFile && !self.filePathURL.fileSystemRepresentation) {
        mineFileError(error, self.path, EINVAL, NO);
        return nil;
    }
    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:
        @{@"MineURLBookmark": @1, @"url": self.absoluteString}];
    if (scoped) {
        const auto scope = readOnly ? BookmarkAccess::readOnly : BookmarkAccess::readWrite;
        if (!hasLocalBookmarkAccess(self, scope)) {
            mineFileError(error, self.path, EACCES, NO);
            return nil;
        }
        record[@"access"] = @(static_cast<unsigned>(scope));
    }
    if (suitableForFile) record[@"file"] = @YES;
    if (self.isFileURL) {
        struct stat file;
        const char *path = self.fileSystemRepresentation;
        if (!path || stat(path, &file)) {
            mineFileError(error, self.path, path ? errno : EINVAL, NO);
            return nil;
        }
        record[@"device"] = @(uint64_t(file.st_dev));
        record[@"inode"] = @(uint64_t(file.st_ino));
        if (relativeURL.isFileURL) {
            NSURL *base = relativeURL.hasDirectoryPath ? relativeURL : relativeURL.URLByDeletingLastPathComponent;
            NSString *prefix = [directoryPath(base.path) stringByAppendingString:@"/"];
            if ([prefix isEqual:@"//"]) prefix = @"/";
            if (self.path.length > prefix.length && [self.path hasPrefix:prefix]) {
                record[@"relative"] = [self.path substringFromIndex:prefix.length];
                record[@"directory"] = @(self.hasDirectoryPath);
            }
        }
        if (keys.count) {
            NSDictionary *values = [self resourceValuesForKeys:keys error:error];
            if (!values) return nil;
            NSMutableDictionary *stored = [NSMutableDictionary dictionary];
            for (NSString *key in values) {
                id value = values[key];
                if ([NSPropertyListSerialization propertyList:@[value] isValidForFormat:NSPropertyListBinaryFormat_v1_0])
                    stored[key] = value;
            }
            if (stored.count) record[@"resources"] = stored;
        }
    }
    return [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0
                                                     options:0 error:error];
}
+ (BOOL)mineIsFileBookmarkData:(NSData *)bookmark {
    NSDictionary *record = bookmarkRecord(bookmark);
    return [record[@"file"] isEqual:@YES] &&
           [NSURL URLWithString:record[@"url"]].filePathURL.fileSystemRepresentation != NULL;
}
+ (NSData *)bookmarkDataWithContentsOfURL:(NSURL *)url error:(NSError **)error {
    if (error) *error = nil;
    const char *path = url.filePathURL.fileSystemRepresentation;
    if (path) {
        NSData *stored = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
        if (!stored || [self mineIsFileBookmarkData:stored])
            return stored;
        if (stored.length && ((const char *)stored.bytes)[0] == '/' && mine_file_is_alias(path) > 0) {
            NSString *target = [[[NSString alloc] initWithData:stored encoding:NSUTF8StringEncoding] autorelease];
            if (target.fileSystemRepresentation)
                return stored;
        }
    }
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:path ? EFTYPE : EINVAL
                                        userInfo:url ? @{NSURLErrorKey: url} : nil];
    return nil;
}
+ (instancetype)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSURLBookmarkResolutionOptions)options
                                       error:(NSError **)error {
    if (error) *error = nil;
    constexpr NSUInteger supported = NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting;
    if (options & ~supported) {
        mineFileError(error, url.path, ENOTSUP, NO);
        return nil;
    }
    NSMutableSet *visited = [NSMutableSet set];
    while (url) {
        if (![url checkResourceIsReachableAndReturnError:error]) return nil;
        id alias = nil;
        if (![url getResourceValue:&alias forKey:NSURLIsAliasFileKey error:error]) return nil;
        if (![alias boolValue]) return url;
        NSString *path = url.filePathURL.URLByResolvingSymlinksInPath.path ?: url.path;
        if ([visited containsObject:path]) {
            mineFileError(error, path, ELOOP, NO);
            return nil;
        }
        [visited addObject:path];
        NSData *bookmark = [self bookmarkDataWithContentsOfURL:url error:error];
        if (!bookmark) return nil;
        url = [self URLByResolvingBookmarkData:bookmark options:options relativeToURL:url
                           bookmarkDataIsStale:nullptr error:error];
        if (!url) return nil;
    }
    mineFileError(error, nil, EINVAL, NO);
    return nil;
}
- (BOOL)startAccessingSecurityScopedResource {
    return hasLocalBookmarkAccess(self, _bookmarkAccess);
}
- (void)stopAccessingSecurityScopedResource {}
- (instancetype)initByResolvingBookmarkData:(NSData *)bookmark options:(NSURLBookmarkResolutionOptions)options
                              relativeToURL:(NSURL *)relativeURL bookmarkDataIsStale:(BOOL *)stale
                                      error:(NSError **)error {
    if (error) *error = nil;
    if (stale) *stale = NO;
    constexpr NSUInteger supported = NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting |
                                     NSURLBookmarkResolutionWithSecurityScope;
    if (options & ~supported) {
        mineFileError(error, nil, ENOTSUP, NO);
        [self release];
        return nil;
    }
    NSDictionary *record = bookmarkRecord(bookmark);
    NSString *stored = record[@"url"];
    NSURL *target = [NSURL URLWithString:stored];
    if (!record && [bookmark isKindOfClass:NSData.class]) {
        /* Keep existing CoreFoundation bookmarks written as an absolute UTF-8 path readable. */
        NSString *path = [[[NSString alloc] initWithData:bookmark encoding:NSUTF8StringEncoding] autorelease];
        if ([path hasPrefix:@"/"] && utf8(path).find('\0') == std::string::npos)
            target = [NSURL fileURLWithPath:path];
    }
    if (!target.scheme) {
        mineFileError(error, nil, EINVAL, NO);
        [self release];
        return nil;
    }
    BookmarkAccess scope = BookmarkAccess::none;
    if (options & NSURLBookmarkResolutionWithSecurityScope) {
        id storedAccess = record[@"access"];
        if ([storedAccess isEqual:@(static_cast<unsigned>(BookmarkAccess::readOnly))]) scope = BookmarkAccess::readOnly;
        if ([storedAccess isEqual:@(static_cast<unsigned>(BookmarkAccess::readWrite))]) scope = BookmarkAccess::readWrite;
    }
    if (target.isFileURL) {
        NSString *relative = record[@"relative"];
        if ([relative isKindOfClass:NSString.class] && relativeURL.isFileURL) {
            NSURL *base = relativeURL.hasDirectoryPath ? relativeURL : relativeURL.URLByDeletingLastPathComponent;
            NSURL *candidate = [NSURL fileURLWithPath:relative isDirectory:[record[@"directory"] boolValue]
                                        relativeToURL:base];
            NSNumber *device = record[@"device"], *inode = record[@"inode"];
            const char *candidatePath = candidate.fileSystemRepresentation;
            struct stat file;
            if (candidatePath && !stat(candidatePath, &file) &&
                [device isKindOfClass:NSNumber.class] && [inode isKindOfClass:NSNumber.class] &&
                device.unsignedLongLongValue == uint64_t(file.st_dev) &&
                inode.unsignedLongLongValue == uint64_t(file.st_ino)) target = candidate;
        }
        struct stat file;
        const char *path = target.fileSystemRepresentation;
        if (!path || stat(path, &file)) {
            mineFileError(error, target.path, path ? errno : EINVAL, NO);
            if (stale) *stale = YES;
            [self release];
            return nil;
        }
        NSNumber *device = record[@"device"], *inode = record[@"inode"];
        if (stale && [device isKindOfClass:NSNumber.class] && [inode isKindOfClass:NSNumber.class])
            *stale = device.unsignedLongLongValue != uint64_t(file.st_dev) ||
                     inode.unsignedLongLongValue != uint64_t(file.st_ino);
        if (scope != BookmarkAccess::none && (![device isKindOfClass:NSNumber.class] ||
            ![inode isKindOfClass:NSNumber.class] || device.unsignedLongLongValue != uint64_t(file.st_dev) ||
            inode.unsignedLongLongValue != uint64_t(file.st_ino))) scope = BookmarkAccess::none;
    }
    if ((options & NSURLBookmarkResolutionWithSecurityScope) && !hasLocalBookmarkAccess(target, scope)) {
        mineFileError(error, target.path, EACCES, NO);
        [self release];
        return nil;
    }
    if ((self = [self initWithString:target.absoluteString])) _bookmarkAccess = scope;
    return self;
}
+ (instancetype)URLByResolvingBookmarkData:(NSData *)bookmark options:(NSURLBookmarkResolutionOptions)options
                             relativeToURL:(NSURL *)relativeURL bookmarkDataIsStale:(BOOL *)stale
                                     error:(NSError **)error {
    return [[[self alloc] initByResolvingBookmarkData:bookmark options:options relativeToURL:relativeURL
                                 bookmarkDataIsStale:stale error:error] autorelease];
}
+ (NSDictionary *)resourceValuesForKeys:(NSArray *)keys fromBookmarkData:(NSData *)bookmark {
    NSDictionary *record = bookmarkRecord(bookmark);
    if (!record) return nil;
    NSDictionary *values = record[@"resources"];
    if (![values isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *selected = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = values[key];
        if (value) selected[key] = value;
    }
    return [[selected copy] autorelease];
}
- (void)mineCacheResourceValue:(id)value forKey:(NSString *)key {
    @synchronized(self) {
        if (!_resourceValueCache) _resourceValueCache = [NSMutableDictionary new];
        [_resourceValueCache setObject:value ?: [NSNull null] forKey:key];
    }
}
- (void)minePrefetchMountedVolumeWithName:(const char *)name flags:(unsigned)flags keys:(NSArray *)keys {
    if (!keys.count) return;
    NSString *volumeName = name ? [NSString stringWithUTF8String:name] : nil;
    NSMutableArray *other = [NSMutableArray array];
    for (NSString *key in keys) {
        if (isVolumePresentationKey(key))
            [self mineCacheResourceValue:volumePresentationValue(key, volumeName, flags) forKey:key];
        else
            [other addObject:key];
    }
    if (other.count) {
        NSDictionary *values = [self resourceValuesForKeys:other error:NULL];
        if (values) {
            for (NSString *key in other)
                [self mineCacheResourceValue:[values objectForKey:key] forKey:key];
        }
    }
}
- (void)removeCachedResourceValueForKey:(NSString *)key {
    @synchronized(self) { [_resourceValueCache removeObjectForKey:key]; }
}
- (void)removeAllCachedResourceValues {
    @synchronized(self) { [_resourceValueCache removeAllObjects]; }
}
- (NSDictionary *)resourceValuesForKeys:(NSArray *)keys error:(NSError **)error {
    const char *fs = nullptr;
    struct stat st;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    struct statfs volume;
    VolumeIdentity volumeIdentity;
    bool haveVolume = false;
    bool havePresentation = false;
    NSString *volumeName = nil;
    unsigned volumeFlags = 0;
    MetadataState infoState=MetadataState::unread;
    NSData *info=nil;
    for (NSString *key in keys) {
        id cached;
        @synchronized(self) {
            cached = [[[_resourceValueCache objectForKey:key] retain] autorelease];
        }
        if (cached) {
            if (cached != [NSNull null]) [out setObject:cached forKey:key];
            continue;
        }
        if (!fs) {
            fs = self.fileSystemRepresentation;
            if (!fs || lstat(fs, &st)) {
                mineFileError(error, self.path, fs ? errno : EINVAL, NO);
                return nil;
            }
        }
        id val = nil;
        if (isVolumePresentationKey(key)) {
            if (!havePresentation) {
                struct mine_workspace_info info{};
                int status = mine_workspace_file(fs, &info);
                if (status) {
                    mineFileError(error, self.path, status, NO);
                    return nil;
                }
                if (info.volume) volumeName = [NSString stringWithUTF8String:info.volume];
                volumeFlags = info.flags;
                free(info.name);
                free(info.mime);
                free(info.filesystem);
                free(info.volume);
                havePresentation = true;
            }
            val = volumePresentationValue(key, volumeName, volumeFlags);
            [self mineCacheResourceValue:val forKey:key];
        }
        else if ([key isEqual:NSURLNameKey])
            val = self.lastPathComponent;
        else if ([key isEqual:NSURLHasHiddenExtensionKey]||[key isEqual:NSURLLocalizedNameKey]||[key isEqual:NSURLIsHiddenKey]) {
            if(infoState==MetadataState::unread)infoState=finderInfo(self,&info,error);
            if(infoState==MetadataState::failed)return nil;
            uint16_t flags=finderFlags(info);
            if([key isEqual:NSURLLocalizedNameKey]) {
                NSString *name=self.lastPathComponent;
                val=(flags&0x0010)&&name.pathExtension.length?name.stringByDeletingPathExtension:name;
            } else if([key isEqual:NSURLIsHiddenKey]) {
                if([self.lastPathComponent hasPrefix:@"."]||infoState!=MetadataState::unavailable)
                    val=@((BOOL)([self.lastPathComponent hasPrefix:@"."]||(flags&0x4000)));
            } else if(infoState!=MetadataState::unavailable)val=@((BOOL)!!(flags&0x0010));
        }
        else if ([key isEqual:NSURLCustomIconKey] || [key isEqual:NSURLEffectiveIconKey] ||
                 [key isEqual:NSURLLabelColorKey] || [key isEqual:NSURLThumbnailKey] ||
                 [key isEqual:NSURLThumbnailDictionaryKey]) {
            if ([self respondsToSelector:@selector(mineResourceImageForKey:finderLabel:customIconData:)]) {
                NSData *icon = nil;
                bool usesFinderInfo = [key isEqual:NSURLLabelColorKey] || [key isEqual:NSURLCustomIconKey] ||
                                      [key isEqual:NSURLEffectiveIconKey];
                if (usesFinderInfo && infoState == MetadataState::unread) infoState = finderInfo(self, &info, error);
                if (infoState == MetadataState::failed) return nil;
                uint16_t flags = finderFlags(info);
                if ((flags & 0x0400) && ([key isEqual:NSURLCustomIconKey] || [key isEqual:NSURLEffectiveIconKey])) {
                    NSURL *source = S_ISDIR(st.st_mode) ? [self URLByAppendingPathComponent:@"Icon\r" isDirectory:NO] : self;
                    if (source == self || [source checkResourceIsReachableAndReturnError:nullptr]) {
                        NSData *fork = nil;
                        MetadataState state = readAttribute(source, "com.apple.ResourceFork", &fork, error);
                        if (state == MetadataState::failed) return nil;
                        if (state == MetadataState::present) icon = customIconResource(fork);
                    }
                }
                val = [self mineResourceImageForKey:key finderLabel:(flags >> 1) & 7 customIconData:icon];
            }
        }
        else if ([key isEqual:NSURLTagNamesKey]) {
            NSData *data=nil;MetadataState state=readAttribute(self,"com.apple.metadata:_kMDItemUserTags",&data,error);
            if(state==MetadataState::failed)return nil;
            if(state==MetadataState::missing)val=@[];
            else if(state==MetadataState::present) {
                val=tagNames(data,self,error);if(!val)return nil;
            }
        }
        else if ([key isEqual:NSURLQuarantinePropertiesKey]) {
            NSDictionary *metadata = nil;
            if (!quarantineProperties(self, &metadata, error)) return nil;
            val = metadata;
        }
        else if ([key isEqual:NSURLIsDirectoryKey])
            val = @((BOOL)S_ISDIR(st.st_mode));
        else if ([key isEqual:NSURLIsRegularFileKey])
            val = @((BOOL)S_ISREG(st.st_mode));
        else if ([key isEqual:NSURLIsSymbolicLinkKey])
            val = @((BOOL)S_ISLNK(st.st_mode));
        else if ([key isEqual:NSURLIsAliasFileKey]) {
            int alias=S_ISREG(st.st_mode) ? mine_file_is_alias(fs) : 0;
            if(alias<0){mineFileError(error,self.path,errno,NO);return nil;}
            val=@((BOOL)alias);
        }
        else if ([key isEqual:NSURLFileSecurityKey]) {
            val=[NSFileSecurity mineSecurityAtPath:fs];
            if(!val){mineFileError(error,self.path,errno,NO);return nil;}
        }
        else if ([key isEqual:NSURLFileSizeKey])
            val = @(st.st_size);
        else if ([key isEqual:NSURLContentModificationDateKey])
            val =
                [NSDate dateWithTimeIntervalSince1970:st.st_mtime + st.st_mtimespec.tv_nsec * 1e-9];
        else if ([key isEqual:NSURLCreationDateKey])
            val = [NSDate
                dateWithTimeIntervalSince1970:st.st_birthtime + st.st_birthtimespec.tv_nsec * 1e-9];
        else if ([key isEqual:NSURLIsReadableKey])
            val = @((BOOL)(access(fs, R_OK) == 0));
        else if ([key isEqual:NSURLIsWritableKey])
            val = @((BOOL)(access(fs, W_OK) == 0));
        else if ([key isEqual:NSURLIsExecutableKey])
            val = @((BOOL)(access(fs, X_OK) == 0));
        else if ([key isEqual:NSURLParentDirectoryURLKey])
            val = self.URLByDeletingLastPathComponent;
        else if ([key isEqual:NSURLVolumeAvailableCapacityKey] ||
                 [key isEqual:NSURLVolumeAvailableCapacityForImportantUsageKey] ||
                 [key isEqual:NSURLVolumeAvailableCapacityForOpportunisticUsageKey] ||
                 [key isEqual:NSURLVolumeTotalCapacityKey] || [key isEqual:NSURLVolumeIdentifierKey]) {
            if (!haveVolume) {
                int status = readVolume(fs, volume, volumeIdentity);
                if (status) {
                    mineFileError(error, self.path, status, NO);
                    return nil;
                }
                haveVolume = true;
            }
            if ([key isEqual:NSURLVolumeIdentifierKey]) {
                val = [NSData dataWithBytes:&volumeIdentity length:sizeof(volumeIdentity)];
            } else {
                // The Linux mount reports blocks usable by this user. There is no APFS purgeable-space estimate.
                uint64_t blocks = [key isEqual:NSURLVolumeTotalCapacityKey] ? volume.f_blocks : volume.f_bavail;
                int64_t bytes;
                if (__builtin_mul_overflow(blocks, volume.f_bsize, &bytes)) {
                    mineFileError(error, self.path, EOVERFLOW, NO);
                    return nil;
                }
                val = @(bytes);
            }
        }
        else if (additionalFileResource(self,key,st,volume,volumeIdentity,haveVolume,&val,error) < 0) {
            return nil;
        }
        if (val)
            [out setObject:val forKey:key];
    }
    return [[out copy] autorelease];
}
- (BOOL)getResourceValue:(id *)value forKey:(NSString *)key error:(NSError **)error {
    NSDictionary *attrs = [self resourceValuesForKeys:@[ key ] error:error];
    if (value)
        *value = [attrs objectForKey:key];
    return attrs != nil;
}
- (BOOL)setResourceValue:(id)value forKey:(NSURLResourceKey)key error:(NSError **)error {
    const char *path=self.fileSystemRepresentation;struct stat st;
    if(!path||lstat(path,&st)){mineFileError(error,self.path,path?errno:EINVAL,YES);return NO;}
    if ([key isEqual:NSURLQuarantinePropertiesKey]) {
        if (!setQuarantineProperties(self, value, error)) return NO;
        [self removeCachedResourceValueForKey:key];
        return YES;
    }
    if([key isEqual:NSURLFileSecurityKey]){
        if(![value isKindOfClass:NSFileSecurity.class]){mineFileError(error,self.path,EINVAL,YES);return NO;}
        if(![(NSFileSecurity *)value mineApplyAtPath:path]){mineFileError(error,self.path,errno,YES);return NO;}
        for(NSURLResourceKey affected in @[NSURLFileSecurityKey,NSURLIsReadableKey,NSURLIsWritableKey,
            NSURLIsExecutableKey,NSURLAttributeModificationDateKey])[self removeCachedResourceValueForKey:affected];
        return YES;
    }
    NSString *fileAttribute = nil;
    Class valueClass = NSDate.class;
    if ([key isEqual:NSURLCreationDateKey]) fileAttribute = NSFileCreationDate;
    else if ([key isEqual:NSURLContentModificationDateKey]) fileAttribute = NSFileModificationDate;
    else if ([key isEqual:NSURLIsUserImmutableKey]) {
        fileAttribute = NSFileImmutable;
        valueClass = NSNumber.class;
    }
    if (fileAttribute) {
        if (![value isKindOfClass:valueClass]) { mineFileError(error,self.path,EINVAL,YES); return NO; }
        if (![NSFileManager.defaultManager setAttributes:@{fileAttribute: value} ofItemAtPath:self.path error:error])
            return NO;
        [self removeCachedResourceValueForKey:key];
        [self removeCachedResourceValueForKey:NSURLAttributeModificationDateKey];
        return YES;
    }
    const char *attribute=nullptr;NSData *data=nil;BOOL remove=NO;
    if([key isEqual:NSURLHasHiddenExtensionKey] || [key isEqual:NSURLIsHiddenKey]) {
        if(value&&![value isKindOfClass:NSNumber.class]){mineFileError(error,self.path,EINVAL,YES);return NO;}
        NSData *existing=nil;MetadataState state=finderInfo(self,&existing,error);
        if(state==MetadataState::failed)return NO;
        if(state==MetadataState::unavailable){mineFileError(error,self.path,ENOTSUP,YES);return NO;}
        BOOL hidden=[value boolValue];
        if(state==MetadataState::missing&&!hidden)return YES;
        NSMutableData *updated=existing?[[existing mutableCopy] autorelease]:[NSMutableData dataWithLength:32];
        uint8_t *bytes=(uint8_t *)updated.mutableBytes;
        uint16_t flags=finderFlags(updated);
        uint16_t mask = [key isEqual:NSURLIsHiddenKey] ? 0x4000 : 0x0010;
        flags = hidden ? flags | mask : flags & ~mask;
        bytes[8]=(uint8_t)(flags>>8);bytes[9]=(uint8_t)flags;
        attribute="com.apple.FinderInfo";data=updated;
    } else if([key isEqual:NSURLTagNamesKey]) {
        if(value&&![value isKindOfClass:NSArray.class]){mineFileError(error,self.path,EINVAL,YES);return NO;}
        NSMutableArray *names=[NSMutableArray array];
        for(id name in value) {
            if(![name isKindOfClass:NSString.class]){mineFileError(error,self.path,EINVAL,YES);return NO;}
            if(![names containsObject:name])[names addObject:name];
        }
        attribute="com.apple.metadata:_kMDItemUserTags";remove=!names.count;
        if(!remove) {
            NSMutableArray *stored=[NSMutableArray array];
            for(NSString *name in names)[stored addObject:[name stringByAppendingString:@"\n0"]];
            data=[NSPropertyListSerialization dataWithPropertyList:stored format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
            if(!data)return NO;
        }
    } else if ([key isEqual:NSURLLabelNumberKey]) {
        if (value && (![value isKindOfClass:NSNumber.class] || [value integerValue]<0 || [value integerValue]>7)) {
            mineFileError(error,self.path,EINVAL,YES);return NO;
        }
        NSData *existing=nil;
        MetadataState state=finderInfo(self,&existing,error);
        if(state==MetadataState::failed)return NO;
        if(state==MetadataState::unavailable){mineFileError(error,self.path,ENOTSUP,YES);return NO;}
        NSInteger label=[value integerValue];
        if (!label && state==MetadataState::missing) return YES;
        NSMutableData *updated=existing?[[existing mutableCopy] autorelease]:[NSMutableData dataWithLength:32];
        uint8_t *bytes=(uint8_t *)updated.mutableBytes;
        uint16_t flags=(finderFlags(updated)&~0x000E) | (uint16_t)(label<<1);
        bytes[8]=(uint8_t)(flags>>8);bytes[9]=(uint8_t)flags;
        attribute="com.apple.FinderInfo";data=updated;
    } else if ([key isEqual:NSURLIsExcludedFromBackupKey]) {
        if (value&&![value isKindOfClass:NSNumber.class]) {mineFileError(error,self.path,EINVAL,YES);return NO;}
        attribute="com.apple.metadata:com_apple_backup_excludeItem";remove=![value boolValue];
        if (!remove) {
            data=[NSPropertyListSerialization dataWithPropertyList:@"com.apple.backupd" format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
            if (!data) return NO;
        }
    } else {mineFileError(error,self.path,ENOTSUP,YES);return NO;}
    int result=remove?mine_file_remove_attribute(path,attribute,1):mine_file_write_attribute(path,attribute,data.bytes,data.length,1);
    if(result<0&&!(remove&&errno==ENOATTR)){mineFileError(error,self.path,errno,YES);return NO;}
    [self removeCachedResourceValueForKey:key];
    if([key isEqual:NSURLHasHiddenExtensionKey])[self removeCachedResourceValueForKey:NSURLLocalizedNameKey];
    if([key isEqual:NSURLLabelNumberKey]) {
        [self removeCachedResourceValueForKey:NSURLLocalizedLabelKey];
        [self removeCachedResourceValueForKey:NSURLLabelColorKey];
    }
    return YES;
}
- (BOOL)setResourceValues:(NSDictionary<NSURLResourceKey,id> *)values error:(NSError **)error {
    for(NSURLResourceKey key in values)if(![self setResourceValue:[values objectForKey:key] forKey:key error:error])return NO;
    return YES;
}
- (void)dealloc {
    [_relativeString release];
    [_absoluteString release];
    [_baseURL release];
    [_resourceValueCache release];
    [super dealloc];
}
@end
