/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSFileHandle.h>
#import <Foundation/NSPathUtilities.h>
#include <errno.h>
#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/stat.h>
#include <unistd.h>
NSExceptionName const NSFileHandleOperationException = @"NSFileHandleOperationException";
NSNotificationName const NSFileHandleReadCompletionNotification = @"NSFileHandleReadCompletionNotification";
NSNotificationName const NSFileHandleReadToEndOfFileCompletionNotification = @"NSFileHandleReadToEndOfFileCompletionNotification";
NSNotificationName const NSFileHandleDataAvailableNotification = @"NSFileHandleDataAvailableNotification";
NSString *const NSFileHandleNotificationDataItem = @"NSFileHandleNotificationDataItem";
typedef enum { MineReadOnce, MineReadToEnd, MineWaitForData } MineFileReadOperation;
typedef void (^MineFileReadinessHandler)(NSFileHandle *);
typedef struct {
    dispatch_source_t source;
    MineFileReadinessHandler handler;
    uint64_t generation;
} MineFileWatch;

static void cancelWatch(MineFileWatch *watch) {
    ++watch->generation;
    [watch->handler release];
    watch->handler = nil;
    if (!watch->source) return;
    dispatch_source_cancel(watch->source);
    dispatch_release(watch->source);
    watch->source = NULL;
}

static void fileException(int status) {
    NSError *e = nil;
    mineFileError(&e, nil, status, NO);
    @throw [NSException exceptionWithName:NSFileHandleOperationException
                                   reason:e.localizedDescription
                                 userInfo:@{NSUnderlyingErrorKey : e}];
}
@implementation NSFileHandle {
    int _descriptor;
    BOOL _closed, _owns;
    BOOL _readPending;
    dispatch_source_t _readSource;
    MineFileWatch _readability, _writeability;
}
+ (instancetype)mineOpen:(NSString *)path mode:(int)flags error:(NSError **)error {
    const char *p = path.fileSystemRepresentation;
    int fd = p ? open(p, flags | O_CLOEXEC) : -1;
    if (fd < 0) {
        mineFileError(error, path, p ? errno : EINVAL, flags != O_RDONLY);
        return nil;
    }
    return [[[self alloc] initWithFileDescriptor:fd closeOnDealloc:YES] autorelease];
}
+ (instancetype)fileHandleForReadingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_RDONLY error:NULL];
}
+ (instancetype)fileHandleForWritingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_WRONLY error:NULL];
}
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_RDWR error:NULL];
}
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_RDONLY error:error];
}
+ (instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_WRONLY error:error];
}
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_RDWR error:error];
}
+ (NSFileHandle *)mineStandard:(int)which {
    static NSFileHandle *handles[4];
    @synchronized([NSFileHandle class]) {
        if (!handles[which]) {
            int fd = which == 3 ? open("/dev/null", O_RDWR | O_CLOEXEC) : which;
            if (fd < 0)
                return nil;
            handles[which] = [[NSFileHandle alloc] initWithFileDescriptor:fd
                                                           closeOnDealloc:which == 3];
        }
        return handles[which];
    }
}
+ (NSFileHandle *)fileHandleWithStandardInput {
    return [self mineStandard:0];
}
+ (NSFileHandle *)fileHandleWithStandardOutput {
    return [self mineStandard:1];
}
+ (NSFileHandle *)fileHandleWithStandardError {
    return [self mineStandard:2];
}
+ (NSFileHandle *)fileHandleWithNullDevice {
    return [self mineStandard:3];
}
- (instancetype)initWithFileDescriptor:(int)fd {
    return [self initWithFileDescriptor:fd closeOnDealloc:NO];
}
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)owns {
    if (fd < 0) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _descriptor = fd;
        _owns = owns;
    }
    return self;
}
- (int)fileDescriptor {
    if (_closed)
        fileException(EBADF);
    return _descriptor;
}
- (NSData *)mineRead:(NSUInteger)limit once:(BOOL)once {
    int fd = self.fileDescriptor;
    NSMutableData *result = [NSMutableData data];
    uint8_t buf[16384];
    while (result.length < limit) {
        NSUInteger n = limit - result.length;
        if (n > sizeof(buf))
            n = sizeof(buf);
        ssize_t got = read(fd, buf, n);
        if (got < 0) {
            if (errno == EINTR)
                continue;
            fileException(errno);
        }
        if (!got)
            break;
        [result appendBytes:buf length:got];
        if (once)
            break;
    }
    return [[result copy] autorelease];
}
- (NSData *)readDataOfLength:(NSUInteger)n {
    return [self mineRead:n once:NO];
}
- (NSData *)readDataToEndOfFile {
    return [self mineRead:NSUIntegerMax once:NO];
}
- (void)mineCancelReadSource {
    if (_readSource) {
        dispatch_source_cancel(_readSource);
        dispatch_release(_readSource);
        _readSource = NULL;
    }
}
- (MineFileReadinessHandler)readabilityHandler {
    @synchronized(self) { return [[_readability.handler copy] autorelease]; }
}
- (MineFileReadinessHandler)writeabilityHandler {
    @synchronized(self) { return [[_writeability.handler copy] autorelease]; }
}
- (void)setReadabilityHandler:(MineFileReadinessHandler)handler {
    [self mineSetReadinessHandler:handler writing:NO];
}
- (void)setWriteabilityHandler:(MineFileReadinessHandler)handler {
    [self mineSetReadinessHandler:handler writing:YES];
}
- (void)mineSetReadinessHandler:(MineFileReadinessHandler)handler writing:(BOOL)writing {
    @synchronized(self) {
        MineFileWatch *watch = writing ? &_writeability : &_readability;
        if (!handler) {
            cancelWatch(watch);
            return;
        }

        int fd = self.fileDescriptor;
        struct stat info;
        if (fstat(fd, &info)) fileException(errno);
        int watched = fcntl(fd, F_DUPFD_CLOEXEC, 0);
        if (watched < 0) fileException(errno);
        // Linux descriptor readiness cannot register regular files. Use a
        // paced source for them, checking the unread range before a callback.
        BOOL regular = S_ISREG(info.st_mode);
        dispatch_source_type_t type = regular ? DISPATCH_SOURCE_TYPE_TIMER :
            writing ? DISPATCH_SOURCE_TYPE_WRITE : DISPATCH_SOURCE_TYPE_READ;
        dispatch_source_t source = dispatch_source_create(type, regular ? 0 : (uintptr_t)watched,
            0, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
        if (!source) {
            close(watched);
            fileException(ENOMEM);
        }

        cancelWatch(watch);
        watch->source = source;
        watch->handler = [handler copy];
        uint64_t generation = watch->generation;
        __weak NSFileHandle *owner = self;
        dispatch_source_set_cancel_handler(source, ^{ close(watched); });
        dispatch_source_set_event_handler(source, ^{
            @autoreleasepool {
                NSFileHandle *handle = [[owner retain] autorelease];
                if (!handle) return;
                if (regular && !writing) {
                    struct stat current;
                    off_t offset = lseek(watched, 0, SEEK_CUR);
                    if (offset < 0 || fstat(watched, &current) || offset >= current.st_size)
                        return;
                }
                MineFileReadinessHandler callback;
                @synchronized(handle) {
                    MineFileWatch *active = writing ? &handle->_writeability : &handle->_readability;
                    if (handle->_closed || active->generation != generation) return;
                    callback = [[active->handler copy] autorelease];
                }
                if (callback) callback(handle);
            }
        });
        if (regular)
            dispatch_source_set_timer(source, DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC, NSEC_PER_MSEC);
        dispatch_resume(source);
    }
}
- (void)mineScheduleRead:(MineFileReadOperation)operation modes:(NSArray *)requestedModes {
    NSRunLoop *loop = [NSRunLoop currentRunLoop];
    NSArray *modes = requestedModes.count ? [[requestedModes copy] autorelease] : @[NSDefaultRunLoopMode];
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    BOOL toEnd = operation == MineReadToEnd, waitOnly = operation == MineWaitForData;
    NSNotificationName name = waitOnly ? NSFileHandleDataAvailableNotification :
        toEnd ? NSFileHandleReadToEndOfFileCompletionNotification : NSFileHandleReadCompletionNotification;
    @synchronized(self) {
        if (_readPending) fileException(EBUSY);
        struct stat st;
        int fd = self.fileDescriptor;
        if (fstat(fd,&st)) fileException(errno);
        int copy = fcntl(fd,F_DUPFD_CLOEXEC,0);
        if (copy < 0) fileException(errno);
        NSFileHandle *reader = [[[NSFileHandle alloc] initWithFileDescriptor:copy closeOnDealloc:YES] autorelease];
        BOOL regular = S_ISREG(st.st_mode);
        NSMutableData *collected = toEnd && !regular ? [NSMutableData data] : nil;
        __weak NSFileHandle *owner = self;
        void (^readReady)(void) = ^{
            @autoreleasepool {
                NSFileHandle *handle = [[owner retain] autorelease];
                if (!handle) return;
                NSError *error = nil;
                NSData *data = nil;
                while (!waitOnly) {
                    data = [reader readDataUpToLength:regular && toEnd ? NSUIntegerMax : 16384 error:&error];
                    if (!collected || !data.length) break;
                    [collected appendData:data];
                    // Data and EOF can arrive in the same dispatch event. Consume
                    // everything currently readable before waiting for another edge.
                    struct pollfd descriptor = {copy, POLLIN, 0};
                    int ready;
                    do ready = poll(&descriptor, 1, 0); while (ready < 0 && errno == EINTR);
                    if (!ready) return;
                    if (ready < 0) {
                        mineFileError(&error, nil, errno, NO);
                        break;
                    }
                }
                NSError *cause = error.userInfo[NSUnderlyingErrorKey] ?: error;
                if (cause.code == EAGAIN && !regular) return;
                NSDictionary *info = nil;
                if (error) info = @{@"NSFileHandleError": @(cause.code)};
                else if (!waitOnly)
                    info = @{NSFileHandleNotificationDataItem: collected ? [[collected copy] autorelease] : data};
                @synchronized(handle) {
                    if (handle->_closed) return;
                    [handle mineCancelReadSource];
                }
                [loop performInModes:modes block:^{
                    @synchronized(handle) {
                        handle->_readPending = NO;
                        if (handle->_closed) return;
                    }
                    [[NSNotificationCenter defaultCenter] postNotificationName:name object:handle userInfo:info];
                }];
            }
        };
        if (!regular) {
            _readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,(uintptr_t)copy,0,queue);
            if (!_readSource) fileException(ENOMEM);
            dispatch_source_set_event_handler(_readSource,readReady);
        }
        _readPending = YES;
        if (regular) dispatch_async(queue,readReady);
        else dispatch_resume(_readSource);
    }
}
- (void)readInBackgroundAndNotify { [self readInBackgroundAndNotifyForModes:nil]; }
- (void)readInBackgroundAndNotifyForModes:(NSArray *)modes { [self mineScheduleRead:MineReadOnce modes:modes]; }
- (void)readToEndOfFileInBackgroundAndNotify { [self readToEndOfFileInBackgroundAndNotifyForModes:nil]; }
- (void)readToEndOfFileInBackgroundAndNotifyForModes:(NSArray *)modes { [self mineScheduleRead:MineReadToEnd modes:modes]; }
- (void)waitForDataInBackgroundAndNotify { [self waitForDataInBackgroundAndNotifyForModes:nil]; }
- (void)waitForDataInBackgroundAndNotifyForModes:(NSArray *)modes { [self mineScheduleRead:MineWaitForData modes:modes]; }
- (NSData *)availableData {
    struct stat st;
    if (fstat(self.fileDescriptor, &st))
        fileException(errno);
    return [self mineRead:NSUIntegerMax once:!S_ISREG(st.st_mode)];
}
static void fileHandleError(NSException *exception,NSError **error) {
    if (![exception.name isEqual:NSFileHandleOperationException]) @throw exception;
    if (error) *error=exception.userInfo[NSUnderlyingErrorKey];
}
- (NSData *)readDataUpToLength:(NSUInteger)length error:(NSError **)error {
    @try {
        struct stat st;
        if (fstat(self.fileDescriptor,&st)) fileException(errno);
        return [self mineRead:length once:!S_ISREG(st.st_mode)];
    } @catch (NSException *e) {
        fileHandleError(e,error);
        return nil;
    }
}
- (BOOL)seekToOffset:(unsigned long long)offset error:(NSError **)error {
    @try {
        [self seekToFileOffset:offset];
        return YES;
    } @catch (NSException *e) {
        fileHandleError(e,error);
        return NO;
    }
}
- (NSData *)readToEndReturningError:(NSError **)error {
    @try { NSData *data=[self readDataToEndOfFile];return data.length ? data : nil; }
    @catch (NSException *e) { fileHandleError(e,error);return nil; }
}
- (BOOL)writeData:(NSData *)data error:(NSError **)error {
    @try { [self writeData:data];return YES; } @catch (NSException *e) { fileHandleError(e,error);return NO; }
}
- (BOOL)seekToEndReturningOffset:(unsigned long long *)offset error:(NSError **)error {
    @try { unsigned long long end=[self seekToEndOfFile];if(offset)*offset=end;return YES; }
    @catch (NSException *e) { fileHandleError(e,error);return NO; }
}
static void writeFileBytes(int fd,const void *bytes,NSUInteger left) {
    const uint8_t *p=bytes;
    while (left) {
        ssize_t n=write(fd,p,left>SSIZE_MAX ? SSIZE_MAX : left);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) fileException(n ? errno : EIO);
        p+=n;
        left-=n;
    }
}
- (void)writeData:(NSData *)data {
    writeFileBytes(self.fileDescriptor,data.bytes,data.length);
}
- (BOOL)mineWriteBytes:(const void *)bytes length:(NSUInteger)length error:(NSError **)error {
    @try { writeFileBytes(self.fileDescriptor,bytes,length); return YES; }
    @catch (NSException *exception) { fileHandleError(exception,error); return NO; }
}
- (unsigned long long)offsetInFile {
    off_t n = lseek(self.fileDescriptor, 0, SEEK_CUR);
    if (n < 0)
        fileException(errno);
    return n;
}
- (unsigned long long)seekToEndOfFile {
    off_t n = lseek(self.fileDescriptor, 0, SEEK_END);
    if (n < 0)
        fileException(errno);
    return n;
}
- (void)seekToFileOffset:(unsigned long long)n {
    if (n > INT64_MAX)
        fileException(EINVAL);
    if (lseek(self.fileDescriptor, n, SEEK_SET) < 0)
        fileException(errno);
}
- (void)truncateFileAtOffset:(unsigned long long)n {
    if (n > INT64_MAX)
        fileException(EINVAL);
    if (ftruncate(self.fileDescriptor, n))
        fileException(errno);
}
- (void)synchronizeFile {
    if (fsync(self.fileDescriptor))
        fileException(errno);
}
- (void)closeFile {
    @synchronized(self) {
        [self mineCancelReadSource];
        cancelWatch(&_readability);
        cancelWatch(&_writeability);
        if (!_closed) {
            _closed = YES;
            if (close(_descriptor)) fileException(errno);
        }
    }
}
- (BOOL)closeAndReturnError:(NSError **)error {
    @try { [self closeFile]; return YES; }
    @catch (NSException *exception) { fileHandleError(exception, error); return NO; }
}
- (void)dealloc {
    [self mineCancelReadSource];
    cancelWatch(&_readability);
    cancelWatch(&_writeability);
    if (_owns && !_closed)
        close(_descriptor);
    [super dealloc];
}
@end
@implementation NSPipe
+ (instancetype)pipe {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        int pair[2];
        if (pipe(pair)) {
            [self release];
            return nil;
        }
        fcntl(pair[0], F_SETFD, FD_CLOEXEC);
        fcntl(pair[1], F_SETFD, FD_CLOEXEC);
        _fileHandleForReading = [[NSFileHandle alloc] initWithFileDescriptor:pair[0]
                                                              closeOnDealloc:YES];
        _fileHandleForWriting = [[NSFileHandle alloc] initWithFileDescriptor:pair[1]
                                                              closeOnDealloc:YES];
    }
    return self;
}
- (void)dealloc {
    [_fileHandleForReading release];
    [_fileHandleForWriting release];
    [super dealloc];
}
@end
