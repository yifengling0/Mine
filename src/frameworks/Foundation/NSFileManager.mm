/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSDate.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSUUID.h>
#include <Block.h>
#import <Security/SecTask.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <algorithm>
#include <cmath>
#include <copyfile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/workspace_abi.h>
#include <mine/file_abi.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <grp.h>
#include <pwd.h>
#include <removefile.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>
#include <unicode/ucnv.h>
#include <vector>

@interface NSURL (MineMountedVolumePrefetch)
- (void)minePrefetchMountedVolumeWithName:(const char *)name flags:(unsigned)flags keys:(NSArray *)keys;
@end

NSString *NSFileTypeForHFSTypeCode(uint32_t code) {
    char bytes[4];
    for (unsigned i = 0; i < 4; ++i)
        bytes[i] = (char)(code >> (24 - i * 8));
    UChar units[6] = {'\''};
    UErrorCode status = U_ZERO_ERROR;
    UConverter *converter = ucnv_open("macintosh", &status);
    if (!converter) return nil;
    int32_t length = ucnv_toUChars(converter, units + 1, 4, bytes, 4, &status);
    ucnv_close(converter);
    if (U_FAILURE(status) || length != 4) return nil;
    units[5] = '\'';
    return [NSString stringWithCharacters:(const unichar *)units length:6];
}
#define FILE_KEY(name) NSString *const name = @ #name
FILE_KEY(NSUbiquityIdentityDidChangeNotification);
FILE_KEY(NSFileType);
FILE_KEY(NSFileSize);
FILE_KEY(NSFileModificationDate);
FILE_KEY(NSFileCreationDate);
FILE_KEY(NSFilePosixPermissions);
FILE_KEY(NSFileOwnerAccountID);
FILE_KEY(NSFileGroupOwnerAccountID);
FILE_KEY(NSFileOwnerAccountName);
FILE_KEY(NSFileGroupOwnerAccountName);
FILE_KEY(NSFileHFSCreatorCode);
FILE_KEY(NSFileHFSTypeCode);
FILE_KEY(NSFileExtensionHidden);
FILE_KEY(NSFileImmutable);
FILE_KEY(NSFileBusy);
FILE_KEY(NSFileReferenceCount);
FILE_KEY(NSFileSystemFileNumber);
FILE_KEY(NSFileSystemNumber);
FILE_KEY(NSFileSystemSize);
FILE_KEY(NSFileSystemFreeSize);
FILE_KEY(NSFileSystemNodes);
FILE_KEY(NSFileSystemFreeNodes);
FILE_KEY(NSFileTypeDirectory);
FILE_KEY(NSFileTypeRegular);
FILE_KEY(NSFileTypeSymbolicLink);
FILE_KEY(NSFileTypeCharacterSpecial);
FILE_KEY(NSFileTypeBlockSpecial);
FILE_KEY(NSFileTypeSocket);
FILE_KEY(NSFileTypeUnknown);
#undef FILE_KEY
namespace {
constexpr char fileBusyAttribute[] = "org.mine.file-busy.v1";
// Security uses Foundation; resolve its public task APIs only for group lookup.
// The process's signed entitlements are immutable for its lifetime.
BOOL authorizedApplicationGroup(NSString *identifier) {
    static NSArray *groups;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *image=dlopen("/System/Library/Frameworks/Security.framework/Security",RTLD_NOW|RTLD_LOCAL);
        if(!image)return;
        auto createTask=(__typeof__(&SecTaskCreateFromSelf))dlsym(image,"SecTaskCreateFromSelf");
        auto copyEntitlement=(__typeof__(&SecTaskCopyValueForEntitlement))dlsym(image,"SecTaskCopyValueForEntitlement");
        auto releaseValue=(__typeof__(&CFRelease))dlsym(image,"CFRelease");
        if(!createTask||!copyEntitlement||!releaseValue)return;
        SecTaskRef task=createTask(NULL);
        if(!task)return;
        CFTypeRef value=copyEntitlement(task,(CFStringRef)@"com.apple.security.application-groups",NULL);
        if([(id)value isKindOfClass:NSArray.class])groups=[(NSArray *)value copy];
        if(value)releaseValue(value);
        releaseValue(task);
    });
    return [groups containsObject:identifier];
}
BOOL singleApplicationGroupComponent(NSString *identifier) {
    const char *name=identifier.fileSystemRepresentation;
    return name && *name && !strchr(name,'/') && strcmp(name,".") && strcmp(name,"..") &&
        strlen(name)==[identifier lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
BOOL provisionApplicationGroupDirectory(NSFileManager *manager,NSString *path) {
    BOOL directory=NO;
    if([manager fileExistsAtPath:path isDirectory:&directory])return directory;
    NSError *error=nil;
    return [manager createDirectoryAtPath:path withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:&error];
}
enum { FinderInfoLength = 32 };
uint32_t finderCode(const uint8_t *bytes) {
    return (uint32_t(bytes[0]) << 24) | (uint32_t(bytes[1]) << 16) | (uint32_t(bytes[2]) << 8) | bytes[3];
}
int setFinderCode(const char *path, unsigned offset, uint32_t code) {
    uint8_t bytes[FinderInfoLength]{};
    long size = mine_file_read_attribute(path, "com.apple.FinderInfo", bytes, sizeof(bytes), 1);
    if (size < 0 && errno != ENOATTR) return -1;
    if (size >= 0 && size != sizeof(bytes)) { errno = EFTYPE; return -1; }
    for (unsigned i = 0; i < 4; ++i) bytes[offset + i] = uint8_t(code >> ((3-i)*8));
    return mine_file_write_attribute(path, "com.apple.FinderInfo", bytes, sizeof(bytes), 1);
}
BOOL result(int status, NSString *p, NSError **error, bool write) {
    if (status)
        mineFileError(error, p, status, write);
    return status == 0;
}
NSString *local(NSURL *u) {
    return u.fileSystemRepresentation ? u.path : nil;
}
NSURL *replacementDirectory(NSURL *item, BOOL create, NSError **error) {
    NSString *target = local(item);
    NSString *parent = target.stringByDeletingLastPathComponent;
    struct stat destination = {};
    const char *parentPath = parent.fileSystemRepresentation;
    int status = EINVAL;
    if (parent.length && parentPath)
        status = stat(parentPath, &destination) < 0 ? errno : (S_ISDIR(destination.st_mode) ? 0 : ENOTDIR);
    if (status) {
        result(status, target, error, true);
        return nil;
    }

    NSString *temporary = NSTemporaryDirectory();
    struct stat temporaryStat = {};
    BOOL sameVolume = temporary.length && stat(temporary.fileSystemRepresentation, &temporaryStat) == 0
        && S_ISDIR(temporaryStat.st_mode) && temporaryStat.st_dev == destination.st_dev;
    NSString *base = sameVolume ? temporary : parent;
    if (!create) {
        NSString *name = [@".mine-replacement-" stringByAppendingString:NSUUID.UUID.UUIDString];
        return [NSURL fileURLWithPath:[base stringByAppendingPathComponent:name] isDirectory:YES];
    }
    for (NSString *candidate in sameVolume ? @[base, parent] : @[parent]) {
        NSString *pattern = [candidate stringByAppendingPathComponent:@".mine-replacement-XXXXXX"];
        const char *bytes = pattern.fileSystemRepresentation;
        if (!bytes) {
            status = EINVAL;
            continue;
        }
        std::vector<char> storage(bytes, bytes + strlen(bytes) + 1);
        if (mkdtemp(storage.data())) {
            NSString *path = [NSString stringWithUTF8String:storage.data()];
            if (path) return [NSURL fileURLWithPath:path isDirectory:YES];
            rmdir(storage.data());
            status = EILSEQ;
            continue;
        }
        status = errno;
    }
    result(status, target, error, true);
    return nil;
}
NSString *type(mode_t m) {
    switch (m & S_IFMT) {
    case S_IFREG:
        return NSFileTypeRegular;
    case S_IFDIR:
        return NSFileTypeDirectory;
    case S_IFLNK:
        return NSFileTypeSymbolicLink;
    case S_IFCHR:
        return NSFileTypeCharacterSpecial;
    case S_IFBLK:
        return NSFileTypeBlockSpecial;
    case S_IFSOCK:
        return NSFileTypeSocket;
    default:
        return NSFileTypeUnknown;
    }
}
NSDate *date(struct timespec t) {
    return [NSDate dateWithTimeIntervalSince1970:t.tv_sec + t.tv_nsec * 1e-9];
}
bool fileTime(NSDate *date, mine_file_time &out) {
    double value=date.timeIntervalSince1970;
    double seconds=std::floor(value);
    if (!std::isfinite(value) || seconds < -9223372036854775808. ||
        seconds >= 9223372036854775808.) {
        errno=EINVAL;
        return false;
    }
    out={int64_t(seconds), int64_t((value-seconds)*1e9)};
    return true;
}
int makeDirectory(NSString *p, bool parents, mode_t mode) {
    const char *path = p.fileSystemRepresentation;
    if (!path || !*path)
        return EINVAL;
    if (mkdir(path, mode) == 0)
        return 0;
    int status = errno;
    if (!parents)
        return status;
    if (status == ENOENT) {
        NSString *parent = p.stringByDeletingLastPathComponent;
        if (!parent.length || [parent isEqual:p])
            return status;
        status = makeDirectory(parent, true, 0777);
        if (status)
            return status;
        if (mkdir(path, mode) == 0)
            return 0;
        status = errno;
    }
    struct stat st;
    return status == EEXIST && !stat(path, &st) && S_ISDIR(st.st_mode) ? 0 : status;
}
bool special(const char *name) {
    return !strcmp(name, ".") || !strcmp(name, "..");
}
int removeTree(NSString *path, removefile_state_t state = nullptr) {
    NSString *leaf = path.lastPathComponent, *parent = path.stringByDeletingLastPathComponent;
    const char *name = leaf.fileSystemRepresentation;
    if (!path.fileSystemRepresentation || !name || !*name || special(name) || strchr(name, '/'))
        return EINVAL;
    const char *dir = parent.length ? parent.fileSystemRepresentation : ".";
    int fd = dir ? open(dir, O_RDONLY | O_DIRECTORY | O_CLOEXEC) : -1;
    if (fd < 0)
        return dir ? errno : EINVAL;
    int err = removefileat(fd,name,state,REMOVEFILE_RECURSIVE|REMOVEFILE_CROSS_MOUNT) ? errno : 0;
    close(fd);
    return err;
}
NSArray *children(NSString *path, int *status) {
    const char *p = path.fileSystemRepresentation;
    DIR *dir = p ? opendir(p) : NULL;
    if (!dir) {
        *status = p ? errno : EINVAL;
        return nil;
    }
    NSMutableArray *names = [NSMutableArray array];
    *status = 0;
    for (;;) {
        errno = 0;
        auto *entry = readdir(dir);
        if (!entry) {
            *status = errno;
            break;
        }
        if (special(entry->d_name))
            continue;
        NSString *name = [NSString stringWithUTF8String:entry->d_name];
        if (!name) {
            *status = EILSEQ;
            break;
        }
        [names addObject:name];
    }
    closedir(dir);
    return *status ? nil : [[names copy] autorelease];
}
NSString *linkTarget(NSString *path, int *status) {
    const char *p = path.fileSystemRepresentation;
    if (!p) {
        *status = EINVAL;
        return nil;
    }
    for (size_t cap = 128;; cap *= 2) {
        std::vector<char> target(cap);
        ssize_t n = readlink(p, target.data(), cap);
        if (n < 0) {
            *status = errno;
            return nil;
        }
        if ((size_t)n == cap)
            continue;
        NSString *s = [[[NSString alloc] initWithBytes:target.data()
                                                length:n
                                              encoding:NSUTF8StringEncoding] autorelease];
        *status = s ? 0 : EILSEQ;
        return s;
    }
}
int subpaths(NSString *root, NSString *relative, NSMutableArray *list) {
    NSString *path = relative.length ? [root stringByAppendingPathComponent:relative] : root;
    int status = 0;
    for (NSString *name in children(path, &status)) {
        NSString *child = [relative stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat([[root stringByAppendingPathComponent:child] fileSystemRepresentation], &st))
            return errno;
        [list addObject:child];
        if (S_ISDIR(st.st_mode)) {
            int rc = subpaths(root, child, list);
            if (rc)
                return rc;
        }
    }
    return status;
}
enum class TransferKind { Copy, Move, Link };

struct FileTransferDelegate {
    NSFileManager *manager;
    id<NSFileManagerDelegate> delegate;
    bool useURLs;
    SEL filter;
    SEL recover;
    NSError *failure = nil;

    FileTransferDelegate(NSFileManager *owner, TransferKind kind, bool urls)
        : manager(owner), delegate(owner.delegate), useURLs(urls) {
        switch (kind) {
        case TransferKind::Copy:
            filter = urls ? @selector(fileManager:shouldCopyItemAtURL:toURL:)
                          : @selector(fileManager:shouldCopyItemAtPath:toPath:);
            recover = urls ? @selector(fileManager:shouldProceedAfterError:copyingItemAtURL:toURL:)
                           : @selector(fileManager:shouldProceedAfterError:copyingItemAtPath:toPath:);
            break;
        case TransferKind::Move:
            filter = urls ? @selector(fileManager:shouldMoveItemAtURL:toURL:)
                          : @selector(fileManager:shouldMoveItemAtPath:toPath:);
            recover = urls ? @selector(fileManager:shouldProceedAfterError:movingItemAtURL:toURL:)
                           : @selector(fileManager:shouldProceedAfterError:movingItemAtPath:toPath:);
            break;
        case TransferKind::Link:
            filter = urls ? @selector(fileManager:shouldLinkItemAtURL:toURL:)
                          : @selector(fileManager:shouldLinkItemAtPath:toPath:);
            recover = urls ? @selector(fileManager:shouldProceedAfterError:linkingItemAtURL:toURL:)
                           : @selector(fileManager:shouldProceedAfterError:linkingItemAtPath:toPath:);
            break;
        }
    }

    id argument(NSString *path) const {
        return useURLs ? (path ? [NSURL fileURLWithPath:path] : nil) : (id)path;
    }

    bool allows(NSString *source, NSString *dest) const {
        if (![delegate respondsToSelector:filter]) return true;
        return ((BOOL (*)(id, SEL, NSFileManager *, id, id))objc_msgSend)(
            delegate, filter, manager, argument(source), argument(dest));
    }

    int handle(int status, NSString *source, NSString *dest) {
        if (!status || failure) return status;
        NSError *error = nil;
        mineFileError(&error, dest, status, true);
        if ([delegate respondsToSelector:recover] &&
            ((BOOL (*)(id, SEL, NSFileManager *, NSError *, id, id))objc_msgSend)(
                delegate, recover, manager, error, argument(source), argument(dest)))
            return 0;
        failure = error;
        return status;
    }
};

int copyTree(NSString *, NSString *, const struct stat *, FileTransferDelegate *, bool);

int copyTreeItem(NSString *source, NSString *dest, const struct stat *copyRoot,
                 FileTransferDelegate *operation, bool linkFiles) {
    const char *from = source.fileSystemRepresentation, *to = dest.fileSystemRepresentation;
    if (!from || !to)
        return EINVAL;
    struct stat st;
    if (lstat(from, &st))
        return errno;
    if (copyRoot && st.st_dev == copyRoot->st_dev && st.st_ino == copyRoot->st_ino)
        return EINVAL;
    if (linkFiles && !S_ISDIR(st.st_mode))
        return link(from, to) ? errno : 0;
    int status = 0;
    if (S_ISLNK(st.st_mode)) {
        NSString *target = linkTarget(source, &status);
        if (!status && symlink(target.fileSystemRepresentation, to))
            status = errno;
        return status;
    }
    if (S_ISREG(st.st_mode)) {
        int input = open(from, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
        if (input < 0)
            return errno;
        int out = open(to, O_WRONLY | O_EXCL | O_CREAT | O_CLOEXEC, 0600);
        if (out < 0) {
            status = errno;
            close(input);
            return status;
        }
        if (fcopyfile(input, out, NULL, COPYFILE_DATA) || fchmod(out, st.st_mode & 0777))
            status = errno;
        close(input);
        if (close(out) && !status)
            status = errno;
        if (status)
            unlink(to);
        return status;
    }
    if (!S_ISDIR(st.st_mode))
        return ENOTSUP;
    if (mkdir(to, 0700))
        return errno;
    struct stat destInfo;
    if (!copyRoot) {
        if (lstat(to, &destInfo))
            status = errno;
        copyRoot = &destInfo;
    }
    if (!status)
        for (NSString *name in children(source, &status)) {
            status = copyTree([source stringByAppendingPathComponent:name],
                              [dest stringByAppendingPathComponent:name], copyRoot, operation, linkFiles);
            if (status)
                break;
        }
    if (!status && chmod(to, st.st_mode & 0777))
        status = errno;
    if (status)
        removeTree(dest);
    return status;
}

int copyTree(NSString *source, NSString *dest, const struct stat *copyRoot,
             FileTransferDelegate *operation, bool linkFiles) {
    if (operation && !operation->allows(source, dest)) return 0;
    int status = copyTreeItem(source, dest, copyRoot, operation, linkFiles);
    return operation ? operation->handle(status, source, dest) : status;
}

struct FileRemovalDelegate {
    NSFileManager *manager;
    id<NSFileManagerDelegate> delegate;
    NSString *parent;
    NSMutableSet *skippedAncestors;
    bool useURLs;
    NSError *failure = nil;
    id exception = nil;

    NSString *absolutePath(const char *name) const {
        NSString *relative = [NSString stringWithUTF8String:name];
        return parent.length ? [parent stringByAppendingPathComponent:relative] : relative;
    }

    int confirmPath(NSString *path) {
        BOOL skip = useURLs
            ? [delegate respondsToSelector:@selector(fileManager:shouldRemoveItemAtURL:)] &&
              ![delegate fileManager:manager shouldRemoveItemAtURL:[NSURL fileURLWithPath:path]]
            : [delegate respondsToSelector:@selector(fileManager:shouldRemoveItemAtPath:)] &&
              ![delegate fileManager:manager shouldRemoveItemAtPath:path];
        if (!skip) return REMOVEFILE_PROCEED;
        for (NSString *ancestor = path.stringByDeletingLastPathComponent;
             ancestor.length && ![ancestor isEqual:parent];) {
            [skippedAncestors addObject:ancestor];
            NSString *next = ancestor.stringByDeletingLastPathComponent;
            if ([next isEqual:ancestor]) break;
            ancestor = next;
        }
        return REMOVEFILE_SKIP;
    }

    static int confirm(removefile_state_t, const char *name, void *context) {
        auto &request = *static_cast<FileRemovalDelegate *>(context);
        @try {
            return request.confirmPath(request.absolutePath(name));
        } @catch (id exception) {
            request.exception = [[exception retain] autorelease];
            return REMOVEFILE_STOP;
        }
    }

    bool recovered(int status, NSString *path) {
        if (status == ENOTEMPTY && [skippedAncestors containsObject:path]) return true;
        NSError *error = nil;
        mineFileError(&error, path, status, true);
        BOOL proceed = useURLs
            ? [delegate respondsToSelector:@selector(fileManager:shouldProceedAfterError:removingItemAtURL:)] &&
              [delegate fileManager:manager shouldProceedAfterError:error removingItemAtURL:[NSURL fileURLWithPath:path]]
            : [delegate respondsToSelector:@selector(fileManager:shouldProceedAfterError:removingItemAtPath:)] &&
              [delegate fileManager:manager shouldProceedAfterError:error removingItemAtPath:path];
        if (!proceed) failure = error;
        return proceed;
    }

    static int error(removefile_state_t state, const char *name, void *context) {
        auto &request = *static_cast<FileRemovalDelegate *>(context);
        int status;
        removefile_state_get(state, REMOVEFILE_STATE_ERRNO, &status);
        @try {
            return request.recovered(status, request.absolutePath(name)) ? REMOVEFILE_PROCEED : REMOVEFILE_STOP;
        } @catch (id exception) {
            request.exception = [[exception retain] autorelease];
            return REMOVEFILE_STOP;
        }
    }
};
bool sameFile(const char *a, const char *b) {
    int lhs = open(a, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (lhs < 0)
        return false;
    int rhs = open(b, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (rhs < 0) {
        close(lhs);
        return false;
    }
    char l[8192], r[8192];
    bool equal = true;
    for (off_t pos = 0;;) {
        ssize_t na = pread(lhs, l, sizeof(l), pos);
        if (na < 0 && errno == EINTR)
            continue;
        ssize_t nb;
        do {
            nb = pread(rhs, r, sizeof(r), pos);
        } while (nb < 0 && errno == EINTR);
        if (na < 0 || nb != na || memcmp(l, r, na)) {
            equal = false;
            break;
        }
        if (!na)
            break;
        pos += na;
    }
    close(rhs);
    close(lhs);
    return equal;
}
bool packagePath(NSString *path) {
    NSString *ext = path.pathExtension.lowercaseString;
    if ([ext isEqual:@"app"] || [ext isEqual:@"framework"] || [ext isEqual:@"bundle"] ||
        [ext isEqual:@"appex"] || [ext isEqual:@"plugin"] || [ext isEqual:@"kext"])
        return true;
    return !access([[path stringByAppendingPathComponent:@"Contents/Info.plist"] fileSystemRepresentation],
                   F_OK);
}
struct DirFrame {
    NSString *path, *relative;
    NSArray *names;
    NSUInteger index;
};
} // namespace
@interface NSDirectoryEnumerator ()
- (instancetype)mineInit:(NSFileManager *)manager
                    path:(NSString *)path
                     url:(NSURL *)url
                    keys:(NSArray *)keys
                 options:(NSDirectoryEnumerationOptions)options
                 handler:(BOOL (^)(NSURL *, NSError *))handler
                    urls:(BOOL)urls;
@end
@implementation NSFileManager {
    id _delegate;
}
- (id<NSFileManagerDelegate>)delegate { return objc_loadWeak(&_delegate); }
- (void)setDelegate:(id<NSFileManagerDelegate>)delegate { objc_storeWeak(&_delegate, delegate); }
- (void)dealloc {
    objc_storeWeak(&_delegate, nil);
    [super dealloc];
}
- (NSArray *)mountedVolumeURLsIncludingResourceValuesForKeys:(NSArray *)keys
                                                    options:(NSVolumeEnumerationOptions)options {
    if (options & ~NSVolumeEnumerationSkipHiddenVolumes) {
        errno = ENOTSUP;
        return nil;
    }
    struct mine_workspace_volume *rows = NULL;
    size_t count = 0;
    int status = mine_workspace_volumes(&rows, &count);
    if (status) {
        errno = status;
        return nil;
    }
    NSMutableArray *urls = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        const auto &row = rows[i];
        bool hidden = (options & NSVolumeEnumerationSkipHiddenVolumes) && (row.flags & MINE_VOLUME_HIDDEN);
        if (!hidden && row.path) {
            NSString *path = [self stringWithFileSystemRepresentation:row.path length:strlen(row.path)];
            NSURL *url = path ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
            if (url) {
                [url minePrefetchMountedVolumeWithName:row.name flags:row.flags keys:keys];
                [urls addObject:url];
            }
        }
        free(row.path);
        free(row.name);
    }
    free(rows);
    return [[urls copy] autorelease];
}
// The guest's local file service has no signed-in iCloud Documents account.
- (id)ubiquityIdentityToken { return nil; }
- (NSURL *)URLForUbiquityContainerIdentifier:(NSString *)identifier { return nil; }
- (BOOL)isUbiquitousItemAtURL:(NSURL *)url {
    id ubiquitous=nil;
    return [url getResourceValue:&ubiquitous forKey:NSURLIsUbiquitousItemKey error:NULL] && [ubiquitous boolValue];
}
+ (NSFileManager *)defaultManager {
    static NSFileManager *manager;
    @synchronized([NSFileManager class]) {
        if (!manager)
            manager = [NSFileManager new];
        return manager;
    }
}
- (NSString *)currentDirectoryPath {
    char *p = getcwd(NULL, 0);
    if (!p)
        return nil;
    NSString *s = [NSString stringWithUTF8String:p];
    free(p);
    return s;
}
- (BOOL)changeCurrentDirectoryPath:(NSString *)p {
    const char *path = p.fileSystemRepresentation;
    return path && !chdir(path);
}
- (BOOL)fileExistsAtPath:(NSString *)p {
    return [self fileExistsAtPath:p isDirectory:NULL];
}
- (BOOL)fileExistsAtPath:(NSString *)p isDirectory:(BOOL *)d {
    const char *path = p.fileSystemRepresentation;
    struct stat st;
    BOOL ok = path && !stat(path, &st);
    if (d)
        *d = ok && S_ISDIR(st.st_mode);
    return ok;
}
- (BOOL)isReadableFileAtPath:(NSString *)p {
    const char *path = p.fileSystemRepresentation;
    return path && !access(path, R_OK);
}
- (BOOL)isWritableFileAtPath:(NSString *)p {
    const char *path = p.fileSystemRepresentation;
    return path && !access(path, W_OK);
}
- (BOOL)isExecutableFileAtPath:(NSString *)p {
    const char *path = p.fileSystemRepresentation;
    return path && !access(path, X_OK);
}
- (BOOL)isDeletableFileAtPath:(NSString *)p {
    const char *name = p.fileSystemRepresentation;
    struct stat st;
    if (!name || lstat(name, &st))
        return NO;
    NSString *parent = p.stringByDeletingLastPathComponent;
    const char *dir = parent.length ? parent.fileSystemRepresentation : ".";
    if (!dir || access(dir, W_OK | X_OK))
        return NO;
    struct stat ds;
    if (stat(dir, &ds))
        return NO;
    return !(ds.st_mode & S_ISVTX) || !geteuid() || ds.st_uid == geteuid() ||
           st.st_uid == geteuid();
}
- (BOOL)setAttributes:(NSDictionary *)attrs ofItemAtPath:(NSString *)p error:(NSError **)error {
    const char *path = p.fileSystemRepresentation;
    if (!path)
        return result(EINVAL, p, error, true);
    id immutable=attrs[NSFileImmutable];
    if (immutable && ![immutable boolValue] && mine_file_set_immutable(path,0,0))
        return result(errno,p,error,true);
    for (NSString *key in attrs) {
        id value = [attrs objectForKey:key];
        int rc = 0;
        if ([key isEqual:NSFileImmutable])
            continue;
        else if ([key isEqual:NSFilePosixPermissions])
            rc = chmod(path, [value unsignedIntValue] & 07777);
        else if ([key isEqual:NSFileOwnerAccountID] || [key isEqual:NSFileGroupOwnerAccountID])
            rc = chown(
                path, [key isEqual:NSFileOwnerAccountID] ? [value unsignedIntValue] : (uid_t)-1,
                [key isEqual:NSFileGroupOwnerAccountID] ? [value unsignedIntValue] : (gid_t)-1);
        else if ([key isEqual:NSFileOwnerAccountName]) {
            struct passwd *account = [value isKindOfClass:NSString.class] ? getpwnam([value UTF8String]) : nullptr;
            if (!account) return result(EINVAL, p, error, true);
            rc = chown(path, account->pw_uid, (gid_t)-1);
        } else if ([key isEqual:NSFileGroupOwnerAccountName]) {
            struct group *account = [value isKindOfClass:NSString.class] ? getgrnam([value UTF8String]) : nullptr;
            if (!account) return result(EINVAL, p, error, true);
            rc = chown(path, (uid_t)-1, account->gr_gid);
        } else if ([key isEqual:NSFileExtensionHidden]) {
            NSURL *url = [NSURL fileURLWithPath:p];
            if (![url setResourceValue:value forKey:NSURLHasHiddenExtensionKey error:error]) return NO;
        } else if ([key isEqual:NSFileBusy]) {
            if (![value isKindOfClass:NSNumber.class]) return result(EINVAL, p, error, true);
            if ([value boolValue]) {
                const uint8_t busy = 1;
                rc = mine_file_write_attribute(path, fileBusyAttribute, &busy, sizeof(busy), 1);
            } else {
                rc = mine_file_remove_attribute(path, fileBusyAttribute, 1);
                if (rc && errno == ENOATTR) rc = 0;
            }
        } else if ([key isEqual:NSFileHFSCreatorCode] || [key isEqual:NSFileHFSTypeCode]) {
            struct stat current;
            if (lstat(path, &current)) return result(errno, p, error, true);
            if (!S_ISREG(current.st_mode) || ![value isKindOfClass:NSNumber.class])
                return result(EINVAL, p, error, true);
            rc = setFinderCode(path, [key isEqual:NSFileHFSCreatorCode] ? 4 : 0, [value unsignedIntValue]);
        } else if ([key isEqual:NSFileCreationDate]) {
            struct stat current;
            if (stat(path,&current)) return result(errno,p,error,true);
            if ([value timeIntervalSince1970] == date(current.st_birthtimespec).timeIntervalSince1970)
                continue;
            mine_file_time requested;
            if (!fileTime(value,requested)) return result(errno,p,error,true);
            rc=mine_file_set_birth_time(path,&requested,0);
        } else if ([key isEqual:NSFileModificationDate]) {
            mine_file_time requested;
            if (!fileTime(value,requested)) return result(errno,p,error,true);
            struct timespec times[2] = {{0, UTIME_OMIT}, {requested.seconds, requested.nanoseconds}};
            rc = utimensat(AT_FDCWD, path, times, 0);
        } else {
            // Native FileManager ignores getter-only and unknown attributes.
            continue;
        }
        if (rc)
            return result(errno, p, error, true);
    }
    if (immutable && [immutable boolValue] && mine_file_set_immutable(path,1,0))
        return result(errno,p,error,true);
    return YES;
}
- (BOOL)createFileAtPath:(NSString *)p contents:(NSData *)data attributes:(NSDictionary *)attrs {
    return [(data ?: [NSData data]) writeToFile:p atomically:NO] &&
           (!attrs.count || [self setAttributes:attrs ofItemAtPath:p error:NULL]);
}
- (BOOL)createDirectoryAtPath:(NSString *)p
    withIntermediateDirectories:(BOOL)parents
                     attributes:(NSDictionary *)attrs
                          error:(NSError **)e {
    NSNumber *mode = [attrs objectForKey:NSFilePosixPermissions];
    int err = makeDirectory(p, parents, mode ? mode.unsignedIntValue : 0777);
    return result(err, p, e, true) && (!attrs.count || [self setAttributes:attrs
                                                              ofItemAtPath:p
                                                                     error:e]);
}
- (BOOL)mineRemoveItem:(NSString *)path useURLs:(BOOL)useURLs error:(NSError **)error {
    id<NSFileManagerDelegate> delegate = self.delegate;
    if (!delegate) return result(removeTree(path), path, error, true);
    FileRemovalDelegate operation{self, delegate, path.stringByDeletingLastPathComponent,
                                  [NSMutableSet set], bool(useURLs)};
    removefile_state_t state = removefile_state_alloc();
    if (!state) return result(ENOMEM, path, error, true);
    int status;
    @try {
        removefile_state_set(state, REMOVEFILE_STATE_CONFIRM_CALLBACK,
                             reinterpret_cast<const void *>(&FileRemovalDelegate::confirm));
        removefile_state_set(state, REMOVEFILE_STATE_CONFIRM_CONTEXT, &operation);
        removefile_state_set(state, REMOVEFILE_STATE_ERROR_CALLBACK,
                             reinterpret_cast<const void *>(&FileRemovalDelegate::error));
        removefile_state_set(state, REMOVEFILE_STATE_ERROR_CONTEXT, &operation);
        status = removeTree(path, state);
    } @finally {
        removefile_state_free(state);
    }
    if (operation.exception) @throw operation.exception;
    if (!status || (!operation.failure && operation.recovered(status, path))) return YES;
    if (error) *error = operation.failure;
    return NO;
}
- (BOOL)mineTransferItem:(NSString *)source to:(NSString *)destination kind:(TransferKind)kind
                  useURLs:(BOOL)useURLs error:(NSError **)error {
    FileTransferDelegate operation(self, kind, useURLs);
    int status = 0;
    if (kind == TransferKind::Move) {
        if (!operation.allows(source, destination)) return YES;
        const char *from = source.fileSystemRepresentation, *to = destination.fileSystemRepresentation;
        status = !from || !to ? EINVAL : renamex_np(from, to, RENAME_EXCL) ? errno : 0;
        if (status == EXDEV) {
            if (!operation.delegate)
                return [self copyItemAtPath:source toPath:destination error:error] &&
                       [self removeItemAtPath:source error:error];
            status = copyTree(source, destination, nullptr, nullptr, false);
            if (!status) status = removeTree(source);
        }
        status = operation.handle(status, source, destination);
    } else {
        status = copyTree(source, destination, nullptr, operation.delegate ? &operation : nullptr,
                          kind == TransferKind::Link);
    }
    if (status && operation.failure) {
        if (error) *error = operation.failure;
        return NO;
    }
    return result(status, destination, error, true);
}
- (BOOL)removeItemAtPath:(NSString *)p error:(NSError **)e {
    return [self mineRemoveItem:p useURLs:NO error:e];
}
- (BOOL)copyItemAtPath:(NSString *)a toPath:(NSString *)b error:(NSError **)e {
    return [self mineTransferItem:a to:b kind:TransferKind::Copy useURLs:NO error:e];
}
- (BOOL)moveItemAtPath:(NSString *)a toPath:(NSString *)b error:(NSError **)e {
    return [self mineTransferItem:a to:b kind:TransferKind::Move useURLs:NO error:e];
}
- (BOOL)linkItemAtPath:(NSString *)a toPath:(NSString *)b error:(NSError **)e {
    return [self mineTransferItem:a to:b kind:TransferKind::Link useURLs:NO error:e];
}
- (NSString *)destinationOfSymbolicLinkAtPath:(NSString *)p error:(NSError **)e {
    int status = 0;
    NSString *target = linkTarget(p, &status);
    result(status, p, e, false);
    return target;
}
- (BOOL)createSymbolicLinkAtPath:(NSString *)p
             withDestinationPath:(NSString *)d
                           error:(NSError **)e {
    const char *dest = d.fileSystemRepresentation, *path = p.fileSystemRepresentation;
    return result(!dest || !path ? EINVAL : symlink(dest, path) ? errno : 0, p, e, true);
}
- (BOOL)createSymbolicLinkAtURL:(NSURL *)url
           withDestinationURL:(NSURL *)destination
                        error:(NSError **)error {
    NSString *path=[url isKindOfClass:NSURL.class] ? local(url) : nil;
    NSString *target=nil;
    if ([destination isKindOfClass:NSURL.class] &&
        (destination.fileURL || (!destination.scheme.length && !destination.host.length)))
        target=destination.path;
    if(!path || !target)return result(EINVAL,path,error,true);
    /* A relative destination URL without a base (for example ".") remains a
     * relative link target. File URLs with a base use their resolved path;
     * neither form resolves the destination's symlinks. */
    return [self createSymbolicLinkAtPath:path withDestinationPath:target error:error];
}
- (NSData *)contentsAtPath:(NSString *)p {
    return [NSData dataWithContentsOfFile:p];
}
- (BOOL)contentsEqualAtPath:(NSString *)a andPath:(NSString *)b {
    const char *p = a.fileSystemRepresentation, *q = b.fileSystemRepresentation;
    struct stat u, v;
    if (!p || !q || lstat(p, &u) || lstat(q, &v))
        return NO;
    if ((u.st_mode & S_IFMT) != (v.st_mode & S_IFMT))
        return NO;
    if (u.st_dev == v.st_dev && u.st_ino == v.st_ino)
        return YES;
    if (S_ISLNK(u.st_mode)) {
        int status;
        NSString *first = linkTarget(a, &status);
        return first && [first isEqual:linkTarget(b, &status)];
    }
    if (S_ISDIR(u.st_mode)) {
        int status;
        NSArray *aa = children(a, &status), *bb = children(b, &status);
        if (!aa || !bb || aa.count != bb.count)
            return NO;
        for (NSString *name in aa)
            if (![self contentsEqualAtPath:[a stringByAppendingPathComponent:name]
                                   andPath:[b stringByAppendingPathComponent:name]])
                return NO;
        return YES;
    }
    return S_ISREG(u.st_mode) && u.st_size == v.st_size && sameFile(p, q);
}
- (NSArray *)contentsOfDirectoryAtPath:(NSString *)p error:(NSError **)e {
    int status = 0;
    NSArray *r = children(p, &status);
    result(status, p, e, false);
    return r;
}
- (NSArray *)subpathsOfDirectoryAtPath:(NSString *)p error:(NSError **)e {
    NSMutableArray *list = [NSMutableArray array];
    return result(subpaths(p, @"", list), p, e, false) ? [[list copy] autorelease] : nil;
}
- (NSArray *)subpathsAtPath:(NSString *)p {
    return [self subpathsOfDirectoryAtPath:p error:NULL];
}
- (NSString *)displayNameAtPath:(NSString *)p {
    return p.lastPathComponent;
}
- (NSArray<NSString *> *)componentsToDisplayForPath:(NSString *)path {
    if (![self fileExistsAtPath:path])
        return nil;
    NSArray<NSString *> *components = path.pathComponents;
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:components.count];
    NSString *prefix = nil;
    for (NSString *component in components) {
        prefix = prefix ? [prefix stringByAppendingPathComponent:component] : component;
        [names addObject:[self displayNameAtPath:prefix] ?: component];
    }
    return [[names copy] autorelease];
}
- (NSString *)stringWithFileSystemRepresentation:(const char *)s length:(NSUInteger)n {
    return [[[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding] autorelease];
}
- (NSDictionary *)attributesOfItemAtPath:(NSString *)p error:(NSError **)e {
    struct stat st;
    const char *path = p.fileSystemRepresentation;
    if (!path || lstat(path, &st)) {
        result(path ? errno : EINVAL, p, e, false);
        return nil;
    }
    NSMutableDictionary *attributes = [@{
        NSFileType : type(st.st_mode),
        NSFileSize : @(st.st_size),
        NSFileModificationDate : date(st.st_mtimespec),
        NSFileCreationDate : date(st.st_birthtimespec),
        NSFilePosixPermissions : @(st.st_mode & 07777),
        NSFileReferenceCount : @(st.st_nlink),
        NSFileOwnerAccountID : @(st.st_uid),
        NSFileGroupOwnerAccountID : @(st.st_gid),
        NSFileSystemFileNumber : @(st.st_ino),
        NSFileSystemNumber : @(st.st_dev),
        NSFileImmutable : @((BOOL)((st.st_flags & (2u | 0x20000u)) != 0))
    } mutableCopy];
    struct passwd *account = getpwuid(st.st_uid);
    if (account && account->pw_name) {
        NSString *name = [NSString stringWithUTF8String:account->pw_name];
        if (name) attributes[NSFileOwnerAccountName] = name;
    }
    struct group *group = getgrgid(st.st_gid);
    if (group && group->gr_name) {
        NSString *name = [NSString stringWithUTF8String:group->gr_name];
        if (name) attributes[NSFileGroupOwnerAccountName] = name;
    }
    uint8_t finder[FinderInfoLength];
    if (mine_file_read_attribute(path, "com.apple.FinderInfo", finder, sizeof(finder), 1) == sizeof(finder)) {
        if (S_ISREG(st.st_mode)) {
            attributes[NSFileHFSTypeCode] = @(finderCode(finder));
            attributes[NSFileHFSCreatorCode] = @(finderCode(finder + 4));
        }
        attributes[NSFileExtensionHidden] = @((BOOL)((finder[9] & 0x10) != 0));
    } else {
        attributes[NSFileExtensionHidden] = @NO;
    }
    uint8_t busy = 0;
    long size = mine_file_read_attribute(path, fileBusyAttribute, &busy, sizeof(busy), 1);
    if (size == sizeof(busy) || (size < 0 && (errno == ENOATTR || errno == ENOTSUP)))
        attributes[NSFileBusy] = @((BOOL)(size == sizeof(busy) && busy == 1));
    return [attributes autorelease];
}
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)p error:(NSError **)e {
    struct statvfs fs;
    const char *path = p.fileSystemRepresentation;
    if (!path || statvfs(path, &fs)) {
        result(path ? errno : EINVAL, p, e, false);
        return nil;
    }
    return @{
        NSFileSystemSize : @((uint64_t)fs.f_frsize * fs.f_blocks),
        NSFileSystemFreeSize : @((uint64_t)fs.f_frsize * fs.f_bavail),
        NSFileSystemNumber : @(fs.f_fsid),
        NSFileSystemNodes : @(fs.f_files),
        NSFileSystemFreeNodes : @(fs.f_ffree)
    };
}
- (NSArray *)contentsOfDirectoryAtURL:(NSURL *)u
           includingPropertiesForKeys:(NSArray *)keys
                              options:(NSDirectoryEnumerationOptions)opts
                                error:(NSError **)e {
    NSArray *names = [self contentsOfDirectoryAtPath:local(u) error:e];
    if (!names)
        return nil;
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *name in names) {
        if ((opts & NSDirectoryEnumerationSkipsHiddenFiles) && [name hasPrefix:@"."])
            continue;
        NSString *p = [u.path stringByAppendingPathComponent:name];
        BOOL dir = NO;
        [self fileExistsAtPath:p isDirectory:&dir];
        NSURL *url = (opts & NSDirectoryEnumerationProducesRelativePathURLs)
                         ? [NSURL fileURLWithPath:name
                                      isDirectory:dir
                                    relativeToURL:[NSURL fileURLWithPath:u.path isDirectory:YES]]
                         : [NSURL fileURLWithPath:p isDirectory:dir];
        [urls addObject:url];
    }
    return [[urls copy] autorelease];
}
- (BOOL)createDirectoryAtURL:(NSURL *)u
    withIntermediateDirectories:(BOOL)parents
                     attributes:(NSDictionary *)attrs
                          error:(NSError **)e {
    return [self createDirectoryAtPath:local(u)
           withIntermediateDirectories:parents
                            attributes:attrs
                                 error:e];
}
- (BOOL)removeItemAtURL:(NSURL *)u error:(NSError **)e {
    if (!self.delegate) return [self removeItemAtPath:local(u) error:e];
    return [self mineRemoveItem:local(u) useURLs:YES error:e];
}
- (BOOL)trashItemAtURL:(NSURL *)url resultingItemURL:(NSURL **)resultingURL error:(NSError **)error {
    if (resultingURL) *resultingURL=nil;
    if (error) *error=nil;
    NSString *path=[url isKindOfClass:NSURL.class] ? local(url) : nil;
    const char *name=path.fileSystemRepresentation;
    if (!name) return result(EINVAL,path,error,true);
    char *moved=nullptr;
    int status=mine_workspace_trash_item(name,resultingURL?&moved:nullptr);
    if (!status && moved) {
        NSString *destination=[self stringWithFileSystemRepresentation:moved length:strlen(moved)];
        struct stat info{};
        BOOL directory=lstat(moved,&info)==0 && S_ISDIR(info.st_mode);
        *resultingURL=[NSURL fileURLWithPath:destination isDirectory:directory];
        free(moved);
    }
    return result(status,path,error,true);
}
- (BOOL)copyItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
    if (!self.delegate) return [self copyItemAtPath:local(a) toPath:local(b) error:e];
    return [self mineTransferItem:local(a) to:local(b) kind:TransferKind::Copy useURLs:YES error:e];
}
- (BOOL)moveItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
    if (!self.delegate) return [self moveItemAtPath:local(a) toPath:local(b) error:e];
    return [self mineTransferItem:local(a) to:local(b) kind:TransferKind::Move useURLs:YES error:e];
}
- (BOOL)linkItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e {
    if (!self.delegate) return [self linkItemAtPath:local(a) toPath:local(b) error:e];
    return [self mineTransferItem:local(a) to:local(b) kind:TransferKind::Link useURLs:YES error:e];
}
- (NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)identifier {
    NSString *root=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Group Containers"];
    NSString *path=[root stringByAppendingPathComponent:identifier];
    NSURL *url=[NSURL fileURLWithPath:path isDirectory:YES];
    // macOS returns the expected location even without the group entitlement.
    // A URL is not a claim that its directory exists or is accessible.
    if(!singleApplicationGroupComponent(identifier)||!authorizedApplicationGroup(identifier))return url;
    if(!provisionApplicationGroupDirectory(self,path))return url;
    for(NSString *subdirectory in @[@"Library/Application Support",@"Library/Caches",@"Library/Preferences"])
        if(!provisionApplicationGroupDirectory(self,[path stringByAppendingPathComponent:subdirectory]))return url;
    return url;
}
- (NSArray *)URLsForDirectory:(NSSearchPathDirectory)dir inDomains:(NSSearchPathDomainMask)domains {
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *p in NSSearchPathForDirectoriesInDomains(dir, domains, YES))
        [urls addObject:[NSURL fileURLWithPath:p isDirectory:YES]];
    return [[urls copy] autorelease];
}
- (NSURL *)URLForDirectory:(NSSearchPathDirectory)dir
                  inDomain:(NSSearchPathDomainMask)domain
         appropriateForURL:(NSURL *)u
                    create:(BOOL)create
                     error:(NSError **)e {
    if (domain != NSUserDomainMask && domain != NSLocalDomainMask &&
        domain != NSNetworkDomainMask && domain != NSSystemDomainMask) {
        result(EINVAL, local(u), e, true);
        return nil;
    }
    if (dir == NSItemReplacementDirectory) {
        if (domain == NSUserDomainMask) return replacementDirectory(u, create, e);
        result(EINVAL, local(u), e, true);
        return nil;
    }
    NSURL *dest = [[self URLsForDirectory:dir inDomains:domain] firstObject];
    if (!dest) {
        result(ENOTSUP, nil, e, true);
        return nil;
    }
    return (!create || [self createDirectoryAtURL:dest
                           withIntermediateDirectories:YES
                                            attributes:nil
                                                 error:e])
               ? dest
               : nil;
}
- (BOOL)getRelationship:(NSURLRelationship *)out
       ofDirectoryAtURL:(NSURL *)dir
            toItemAtURL:(NSURL *)item
                  error:(NSError **)e {
    BOOL isDir = NO;
    if (![self fileExistsAtPath:local(dir) isDirectory:&isDir])
        return result(ENOENT, local(dir), e, false);
    if (!isDir)
        return result(ENOTDIR, local(dir), e, false);
    if (![item checkResourceIsReachableAndReturnError:e])
        return NO;
    NSString *base = dir.path.stringByResolvingSymlinksInPath,
             *p = item.path.stringByResolvingSymlinksInPath;
    NSString *prefix = [base hasSuffix:@"/"] ? base : [base stringByAppendingString:@"/"];
    if (out)
        *out = [p isEqual:base]       ? NSURLRelationshipSame
               : [p hasPrefix:prefix] ? NSURLRelationshipContains
                                      : NSURLRelationshipOther;
    return YES;
}
- (NSDirectoryEnumerator *)enumeratorAtPath:(NSString *)p {
    return p.fileSystemRepresentation
               ? [[[NSDirectoryEnumerator alloc] mineInit:self
                                                     path:p
                                                      url:nil
                                                     keys:nil
                                                  options:(NSDirectoryEnumerationOptions)0
                                                  handler:nil
                                                     urls:NO] autorelease]
               : nil;
}
- (NSDirectoryEnumerator *)enumeratorAtURL:(NSURL *)u
               includingPropertiesForKeys:(NSArray *)keys
                                  options:(NSDirectoryEnumerationOptions)opts
                             errorHandler:(BOOL (^)(NSURL *, NSError *))handler {
    NSString *p = local(u);
    return p ? [[[NSDirectoryEnumerator alloc] mineInit:self
                                                   path:p
                                                    url:u
                                                   keys:keys
                                                options:opts
                                                handler:handler
                                                   urls:YES] autorelease]
             : nil;
}
@end
@implementation NSDirectoryEnumerator {
    NSFileManager *_manager;
    NSString *_root, *_current, *_pending, *_pendingRelative;
    NSURL *_base;
    NSArray *_keys;
    NSDirectoryEnumerationOptions _options;
    BOOL (^_handler)(NSURL *, NSError *);
    std::vector<DirFrame> _stack;
    BOOL _urls, _skip;
    NSUInteger _level;
    NSDictionary *_directoryAttributes;
}
- (instancetype)mineInit:(NSFileManager *)manager
                    path:(NSString *)path
                     url:(NSURL *)url
                    keys:(NSArray *)keys
                 options:(NSDirectoryEnumerationOptions)options
                 handler:(BOOL (^)(NSURL *, NSError *))handler
                    urls:(BOOL)urls {
    if ((self = [super init])) {
        _manager = [manager retain];
        _root = [path copy];
        _base = url ? [url retain] : [[NSURL fileURLWithPath:path isDirectory:YES] retain];
        _keys = [keys copy];
        _options = options;
        if (handler)
            _handler = Block_copy(handler);
        _urls = urls;
        _directoryAttributes = [[manager attributesOfItemAtPath:path error:NULL] copy];
        int status = 0;
        NSArray *names = children(path, &status);
        if (!status && names)
            _stack.push_back(
                {[path retain], [@"" retain], [names retain], (NSUInteger)0});
    }
    return self;
}
- (void)dealloc {
    while (!_stack.empty()) {
        [_stack.back().path release];
        [_stack.back().relative release];
        [_stack.back().names release];
        _stack.pop_back();
    }
    [_manager release];
    [_root release];
    [_current release];
    [_pending release];
    [_pendingRelative release];
    [_base release];
    [_keys release];
    if (_handler)
        Block_release(_handler);
    [_directoryAttributes release];
    [super dealloc];
}
- (BOOL)mineReport:(NSString *)path status:(int)status {
    if (!_handler)
        return YES;
    NSError *error = nil;
    mineFileError(&error, path, status, NO);
    return _handler([NSURL fileURLWithPath:path], error);
}
- (id)mineYield:(NSString *)path relative:(NSString *)rel directory:(BOOL)isDir {
    [_current release];
    _current = [path copy];
    _level = _stack.empty() ? 0 : _stack.size() - 1;
    if (!_urls)
        return rel;
    NSURL *url = (_options & NSDirectoryEnumerationProducesRelativePathURLs)
                     ? [NSURL fileURLWithPath:rel isDirectory:isDir relativeToURL:_base]
                     : [NSURL fileURLWithPath:path isDirectory:isDir];
    if (_keys.count)
        [url resourceValuesForKeys:_keys error:NULL];
    return url;
}
- (id)nextObject {
    if (_pending && !_skip) {
        int status = 0;
        NSArray *names = children(_pending, &status);
        if (status) {
            if (![self mineReport:_pending status:status]) {
                [_pending release];
                _pending = nil;
                [_pendingRelative release];
                _pendingRelative = nil;
                return nil;
            }
        } else if (names.count)
            _stack.push_back(
                {[_pending retain], [_pendingRelative retain], [names retain], (NSUInteger)0});
    }
    [_pending release];
    _pending = nil;
    [_pendingRelative release];
    _pendingRelative = nil;
    _skip = NO;
    while (!_stack.empty()) {
        auto &frame = _stack.back();
        if (frame.index >= frame.names.count) {
            BOOL post = (_options & NSDirectoryEnumerationIncludesDirectoriesPostOrder) &&
                        frame.relative.length;
            NSString *path = post ? [frame.path retain] : nil;
            NSString *rel = post ? [frame.relative retain] : nil;
            [frame.path release];
            [frame.relative release];
            [frame.names release];
            _stack.pop_back();
            if (post) {
                id item = [self mineYield:path relative:rel directory:YES];
                [path release];
                [rel release];
                return item;
            }
            continue;
        }
        NSString *name = frame.names[frame.index++];
        if ((_options & NSDirectoryEnumerationSkipsHiddenFiles) && [name hasPrefix:@"."])
            continue;
        NSString *path = [frame.path stringByAppendingPathComponent:name];
        NSString *rel =
            frame.relative.length ? [frame.relative stringByAppendingPathComponent:name] : name;
        const char *cpath = path.fileSystemRepresentation;
        struct stat st;
        if (!cpath || lstat(cpath, &st)) {
            if (![self mineReport:path status:cpath ? errno : EINVAL])
                return nil;
            continue;
        }
        BOOL isDir = S_ISDIR(st.st_mode);
        BOOL descend = isDir && !(_options & NSDirectoryEnumerationSkipsSubdirectoryDescendants) &&
                       !((_options & NSDirectoryEnumerationSkipsPackageDescendants) &&
                         packagePath(path));
        if (descend && (_options & NSDirectoryEnumerationIncludesDirectoriesPostOrder)) {
            int status = 0;
            NSArray *names = children(path, &status);
            if (status) {
                if (![self mineReport:path status:status])
                    return nil;
            } else
                _stack.push_back({[path retain], [rel retain], [names retain], (NSUInteger)0});
            continue;
        }
        if (descend) {
            _pending = [path copy];
            _pendingRelative = [rel copy];
        }
        return [self mineYield:path relative:rel directory:isDir];
    }
    return nil;
}
- (NSDictionary *)fileAttributes {
    return _current ? [_manager attributesOfItemAtPath:_current error:NULL] : nil;
}
- (NSDictionary *)directoryAttributes {
    return _directoryAttributes;
}
- (NSUInteger)level {
    return _level;
}
- (void)skipDescendents {
    [self skipDescendants];
}
- (void)skipDescendants {
    _skip = YES;
}
@end
@implementation NSDictionary (NSFileAttributes)
- (unsigned long long)fileSize {
    return [[self objectForKey:NSFileSize] unsignedLongLongValue];
}
- (NSString *)fileType {
    return [self objectForKey:NSFileType];
}
- (NSDate *)fileCreationDate {
    return [self objectForKey:NSFileCreationDate];
}
- (NSDate *)fileModificationDate {
    return [self objectForKey:NSFileModificationDate];
}
- (NSUInteger)filePosixPermissions {
    return [[self objectForKey:NSFilePosixPermissions] unsignedIntegerValue];
}
@end
