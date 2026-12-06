/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <Accelerate/vImage.h>
#include <CommonCrypto/CommonCryptor.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/fileport.h>
#include <sys/fsgetpath.h>
#include <sys/guarded.h>
#include <unistd.h>
#include <xlocale.h>

extern int __vsnprintf_chk(char *, size_t, int, size_t, const char *, va_list);
static int checkedFormat(char *dst, size_t size, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = __vsnprintf_chk(dst, size, 0, size, format, args);
    va_end(args);
    return result;
}

static int imageChannels(void) {
    for (size_t element = 1; element <= 4; element += 3) {
        uint8_t plane[20], result[20] = {0}, packed[64];
        for (size_t i = 0; i < sizeof(plane); ++i) plane[i] = (uint8_t)(i + 1);
        memset(packed, 0x7e, sizeof(packed));
        const vImage_Buffer source = {plane, 2, 2, 10}, dest = {result, 2, 2, 10};
        const vImage_Buffer *sources[] = {&source}, *dests[] = {&dest};
        void *outputs[] = {packed + 1};
        const void *inputs[] = {packed + 1};
        const size_t stride = element * 2;
        vImage_Error err = element == 1 ? vImageConvert_PlanarToChunky8(sources, outputs, 1, stride, 2, 2, 23, 0)
                                        : vImageConvert_PlanarToChunkyF(sources, outputs, 1, stride, 2, 2, 23, 0);
        if (err) return 1;
        err = element == 1 ? vImageConvert_ChunkyToPlanar8(inputs, dests, 1, stride, 2, 2, 23, 0)
                           : vImageConvert_ChunkyToPlanarF(inputs, dests, 1, stride, 2, 2, 23, 0);
        for (size_t row = 0; row < 2; row++) {
            if (err || memcmp(plane + row * 10, result + row * 10, element * 2) ||
                packed[row * 23] != 0x7e || packed[row * 23 + 1 + element] != 0x7e) return 2;
        }
    }
    return 0;
}

static int cipherStream(void) {
    uint8_t key[16] = {0}, plain[16] = {0}, output[16];
    const uint8_t expected[] = {0x66,0xe9,0x4b,0xd4,0xef,0x8a,0x2c,0x3b,0x88,0x4c,0xfa,0x59,0xca,0x34,0x2b,0x2e};
    CCCryptorRef cipher;
    if (CCCryptorCreateWithMode(kCCEncrypt, kCCModeCBC, kCCAlgorithmAES, ccPKCS7Padding,
                                NULL,key,sizeof(key),NULL,0,0,0,&cipher)) return 1;
    size_t moved;
    int failed = CCCryptorUpdate(cipher,plain,1,NULL,0,&moved) || moved ||
                 CCCryptorUpdate(cipher,plain+1,15,output,sizeof(output),&moved) ||
                 moved != 16 || memcmp(output,expected,16) ||
                 CCCryptorFinal(cipher,output,15,&moved) != kCCBufferTooSmall || moved ||
                 CCCryptorFinal(cipher,output,16,&moved) || moved != 16 ||
                 CCCryptorReset(cipher,NULL) || CCCryptorUpdate(cipher,plain,16,output,16,&moved) ||
                 moved != 16 || memcmp(output,expected,16);
    CCCryptorRelease(cipher);
    return failed;
}

static BOOL readNotification(BOOL toEnd) {
    NSPipe *pipe = [NSPipe pipe];
    NSFileHandle *reader = pipe.fileHandleForReading;
    NSData *bytes = [NSData dataWithBytes:"notify" length:6];
    __block BOOL received = NO, matches = NO, onCallingThread = NO;
    NSThread *thread = [NSThread currentThread];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSNotificationName name = toEnd ? NSFileHandleReadToEndOfFileCompletionNotification : NSFileHandleReadCompletionNotification;
    id observer = [center addObserverForName:name object:reader queue:nil usingBlock:^(NSNotification *note) {
        received = YES;
        matches = [note.userInfo[NSFileHandleNotificationDataItem] isEqual:bytes];
        onCallingThread = [NSThread currentThread] == thread;
    }];
    NSString *mode = @"ProbeReadMode";
    if (toEnd) [reader readToEndOfFileInBackgroundAndNotifyForModes:@[mode]];
    else [reader readInBackgroundAndNotifyForModes:@[mode]];
    [pipe.fileHandleForWriting writeData:bytes];
    if (toEnd) [pipe.fileHandleForWriting closeFile];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!received && deadline.timeIntervalSinceNow > 0)
        [[NSRunLoop currentRunLoop] runMode:mode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    [center removeObserver:observer];
    [reader closeFile];
    printf("file read toEnd=%d received=%d data=%d thread=%d\n", toEnd, received, matches, onCallingThread);
    return received && matches && onCallingThread;
}

static BOOL checkFileAttributes(void) {
    NSString *template = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mine-attributes-XXXXXX"];
    char path[PATH_MAX];
    if (![template getFileSystemRepresentation:path maxLength:sizeof(path)] || !mkdtemp(path)) return NO;
    NSString *directory = [NSString stringWithUTF8String:path];
    NSString *file = [directory stringByAppendingPathComponent:@"payload.txt"];
    int parent = -1, descriptor = -1;
    BOOL passed = NO;
    @try {
        parent = open(path, O_RDONLY | O_DIRECTORY);
        if (parent < 0) return NO;
        descriptor = openat(parent, "payload.txt", O_WRONLY | O_CREAT | O_EXCL, 0600);
        if (descriptor < 0) return NO;

        struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_FSID | ATTR_CMN_FILEID};
        unsigned char attributes[sizeof(uint32_t) + sizeof(fsid_t) + sizeof(uint64_t)];
        unsigned char byName[sizeof(attributes)];
        if (fgetattrlist(descriptor, &request, attributes, sizeof(attributes), 0) ||
            getattrlistat(parent, "payload.txt", &request, byName, sizeof(byName), 0) ||
            memcmp(attributes, byName, sizeof(attributes)) ||
            getattrlist(file.fileSystemRepresentation, &request, byName, sizeof(byName), 0) ||
            memcmp(attributes, byName, sizeof(attributes))) return NO;
        fsid_t volume;
        uint64_t inode;
        memcpy(&volume, attributes + sizeof(uint32_t), sizeof(volume));
        memcpy(&inode, attributes + sizeof(uint32_t) + sizeof(volume), sizeof(inode));
        char resolved[PATH_MAX];
        if (fsgetpath(resolved, sizeof(resolved), &volume, inode) <= 0 ||
            strcmp(resolved, file.fileSystemRepresentation)) return NO;

        request.commonattr = ATTR_CMN_NAME | ATTR_CMN_RETURNED_ATTRS;
        unsigned char batch[256];
        if (getattrlistbulk(parent, &request, batch, 1, 0) != -1 || errno != ERANGE ||
            getattrlistbulk(parent, &request, batch, sizeof(batch), 0) != 1) return NO;
        const size_t nameField = sizeof(uint32_t) + sizeof(attribute_set_t);
        attrreference_t name;
        memcpy(&name, batch + nameField, sizeof(name));
        passed = name.attr_dataoffset >= (int32_t)sizeof(name) &&
            name.attr_length == sizeof("payload.txt") &&
            (size_t)name.attr_dataoffset <= sizeof(batch) - nameField - name.attr_length &&
            !memcmp(batch + nameField + name.attr_dataoffset, "payload.txt", name.attr_length);
    } @finally {
        if (descriptor >= 0) close(descriptor);
        if (parent >= 0) close(parent);
        [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
    }
    return passed;
}

static BOOL checkProgressPublication(void) {
    NSURL *directory = [NSURL fileURLWithPath:@"/tmp/mine-progress"];
    NSProgress *progress = [NSProgress discreteProgressWithTotalUnitCount:4];
    [progress setUserInfoObject:[directory URLByAppendingPathComponent:@"report.txt"] forKey:NSProgressFileURLKey];
    __block NSUInteger published = 0, withdrawn = 0;
    NSProgressPublishingHandler begin = ^NSProgressUnpublishingHandler(NSProgress *value) {
        if (value == progress) ++published;
        return [[^{ ++withdrawn; } copy] autorelease];
    };
    id early = [NSProgress addSubscriberForFileURL:directory withPublishingHandler:begin];
    id unrelated = [NSProgress addSubscriberForFileURL:[NSURL fileURLWithPath:@"/tmp/mine-progres"]
                                withPublishingHandler:begin];
    [progress publish];
    [progress publish];
    id late = [NSProgress addSubscriberForFileURL:directory withPublishingHandler:begin];
    [NSProgress removeSubscriber:early];
    BOOL passed = published == 2 && withdrawn == 1;
    [progress unpublish];
    [progress unpublish];
    [NSProgress removeSubscriber:late];
    [NSProgress removeSubscriber:unrelated];
    return passed && published == 2 && withdrawn == 2;
}

static BOOL checkLocalBookmarks(void) {
    NSURL *directory = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    BOOL stale = YES;
    NSData *bookmark = [directory bookmarkDataWithOptions:NSURLBookmarkCreationWithSecurityScope
                         includingResourceValuesForKeys:nil relativeToURL:nil error:NULL];
    NSURL *scoped = bookmark ? [NSURL URLByResolvingBookmarkData:bookmark
        options:NSURLBookmarkResolutionWithSecurityScope relativeToURL:nil bookmarkDataIsStale:&stale error:NULL] : nil;
    if (stale || ![scoped startAccessingSecurityScopedResource]) return NO;
    [scoped stopAccessingSecurityScopedResource];
    NSURL *ordinary = [NSURL URLByResolvingBookmarkData:bookmark options:0
                      relativeToURL:nil bookmarkDataIsStale:NULL error:NULL];
    NSURL *outside = [NSURL fileURLWithPath:@"/" isDirectory:YES];
    return [ordinary.path isEqual:directory.path] && ![ordinary startAccessingSecurityScopedResource] &&
        ![outside bookmarkDataWithOptions:NSURLBookmarkCreationWithSecurityScope
            includingResourceValuesForKeys:nil relativeToURL:nil error:NULL];
}

static BOOL checkFilePortAndThreadDirectory(void) {
    int descriptors[2];
    if (pipe(descriptors)) return NO;
    fileport_t port = FILEPORT_NULL;
    BOOL passed = !fileport_makeport(descriptors[0], &port) && write(descriptors[1], "q", 1) == 1;
    close(descriptors[0]);
    close(descriptors[1]);
    int received = port == FILEPORT_NULL ? -1 : fileport_makefd(port);
    if (port != FILEPORT_NULL) mach_port_deallocate(mach_task_self(), port);
    char byte = 0;
    if (received < 0) return NO;
    passed = passed && read(received, &byte, 1) == 1 && byte == 'q';
    close(received);

    char process[PATH_MAX], local[PATH_MAX];
    if (!getcwd(process, sizeof(process)) || pthread_chdir_np("/")) return NO;
    BOOL root = getcwd(local, sizeof(local)) && !strcmp(local, "/");
    return !pthread_fchdir_np(-1) && passed && root &&
        getcwd(local, sizeof(local)) && !strcmp(process, local);
}

static BOOL checkVecLib(void) {
    const char *prefix = "/System/Library/Frameworks/Accelerate.framework/Versions/A/"
                         "Frameworks/vecLib.framework/Versions/A/";
    char path[256];
    snprintf(path, sizeof(path), "%slibBLAS.dylib", prefix);
    void *blas = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    snprintf(path, sizeof(path), "%slibLAPACK.dylib", prefix);
    void *lapack = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    typedef void (*Gemm)(int, int, int, int, int, int, double, const double *, int,
                         const double *, int, double, double *, int);
    typedef void (*Solve)(const int *, const int *, double *, const int *, int *,
                          double *, const int *, int *);
    Gemm gemm = blas ? (Gemm)dlsym(blas, "cblas_dgemm") : NULL;
    Solve solve = lapack ? (Solve)dlsym(lapack, "dgesv_") : NULL;
    BOOL passed = NO;
    if (gemm && solve) {
        const double a[] = {1, 3, 2, 4}, b[] = {5, 7, 6, 8};
        double product[4] = {0};
        gemm(102, 111, 111, 2, 2, 2, 1, a, 2, b, 2, 0, product, 2);
        double coefficients[] = {2, 1, 1, 3}, rhs[] = {5, 7};
        int order = 2, count = 1, pivots[2], info = -1;
        solve(&order, &count, coefficients, &order, pivots, rhs, &order, &info);
        passed = !info && product[0] == 19 && product[1] == 43 &&
            product[2] == 22 && product[3] == 50 &&
            rhs[0] > 1.599 && rhs[0] < 1.601 && rhs[1] > 1.799 && rhs[1] < 1.801;
    }
    if (lapack) dlclose(lapack);
    if (blas) dlclose(blas);
    return passed;
}

static BOOL checkGuardedDescriptors(void) {
    int descriptors[2];
    if (pipe(descriptors)) return NO;
    const guardid_t key = 31, wrong = 46, replacement = 77;
    const unsigned flags = GUARD_CLOSE | GUARD_DUP | GUARD_SOCKET_IPC | GUARD_FILEPORT;
    const int fd = descriptors[0];
    int originalFlags = 0;
    BOOL installed = !change_fdguard_np(fd, NULL, 0, &key, flags, &originalFlags);
    BOOL valid = installed && (fcntl(fd, F_GETFD) & FD_CLOEXEC) &&
        dup(fd) == -1 && errno == EPERM &&
        close(fd) == -1 && errno == EPERM &&
        guarded_close_np(fd, &wrong) == -1 && errno == EPERM;
    fileport_t port = FILEPORT_NULL;
    valid = valid && fileport_makeport(fd, &port) == -1 && errno == EPERM;
    if (port) mach_port_deallocate(mach_task_self(), port);
    if (installed && !change_fdguard_np(fd, &key, flags, &replacement, flags, NULL)) {
        valid = valid && guarded_close_np(fd, &key) == -1 && errno == EPERM;
        if (guarded_close_np(fd, &replacement)) valid = NO;
    } else {
        if (installed) guarded_close_np(fd, &key);
        else close(fd);
        valid = NO;
    }
    close(descriptors[1]);
    return valid;
}

int main(void) {
    @autoreleasepool {
        struct lconv *conventions = localeconv();
        if (!conventions || !conventions->decimal_point || !*conventions->decimal_point) return 12;
        conventions = localeconv_l(LC_C_LOCALE);
        if (!conventions || strcmp(conventions->decimal_point,".")) return 13;
        CFIndex first, end, contents;
        CFStringGetLineBounds(CFSTR("🚀\r\nZ"),CFRangeMake(3,0),&first,&end,&contents);
        if (first != 0 || end != 4 || contents != 2) return 11;
        char text[4];
        if (checkedFormat(text,sizeof(text),"%d",12345) != 5 || strcmp(text,"123") ||
            __maskrune_l('A',_CTYPE_U | _CTYPE_D,LC_C_LOCALE) != _CTYPE_U) return 10;
        if (imageChannels()) return 20;
        if (cipherStream()) return 30;
        if (!checkFileAttributes()) return 33;
        if (!checkProgressPublication()) return 34;
        if (!checkLocalBookmarks()) return 35;
        if (!checkFilePortAndThreadDirectory()) return 36;
        if (!checkVecLib()) return 37;
        if (!checkGuardedDescriptors()) return 38;
        puts("file attributes: path, descriptor, directory batch and file ID");
        BOOL once = readNotification(NO);
        BOOL toEnd = readNotification(YES);
        CFTypeRef snapshot = IOPSCopyPowerSourcesInfo();
        if (!snapshot) return 40;
        NSArray *list = [(id)IOPSCopyPowerSourcesList(snapshot) autorelease];
        NSString *provider = (id)IOPSGetProvidingPowerSourceType(snapshot);
        int failed = !list || !provider;
        for (id handle in list) {
            NSDictionary *entry = (id)IOPSGetPowerSourceDescription(snapshot,(CFTypeRef)handle);
            NSNumber *capacity = entry[@kIOPSCurrentCapacityKey];
            if (!entry || (capacity && (capacity.intValue < 0 || capacity.intValue > 100))) failed = 1;
            printf("power=%s capacity=%d\n",provider.UTF8String,capacity ? capacity.intValue : -1);
        }
        printf("sources=%lu estimate=%.0f\n",(unsigned long)list.count,IOPSGetTimeRemainingEstimate());
        CFRelease(snapshot);
        return failed ? 41 : !once ? 31 : !toEnd ? 32 : 0;
    }
}
