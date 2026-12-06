/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineRunLoop.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/dispatch_linux.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

NSStreamPropertyKey const NSStreamDataWrittenToMemoryStreamKey =
    @"NSStreamDataWrittenToMemoryStreamKey";
NSStreamPropertyKey const NSStreamFileCurrentOffsetKey = @"NSStreamFileCurrentOffsetKey";
NSStreamPropertyKey const NSStreamSocketSecurityLevelKey = @"kCFStreamPropertySocketSecurityLevel";
NSStreamPropertyKey const NSStreamSOCKSProxyConfigurationKey = @"kCFStreamPropertySOCKSProxy";
NSStreamPropertyKey const NSStreamNetworkServiceType = @"NSStreamNetworkServiceType";
NSString *const NSStreamSOCKSProxyHostKey = @"SOCKSProxy";
NSString *const NSStreamSOCKSProxyPortKey = @"SOCKSPort";
NSString *const NSStreamSOCKSProxyUserKey = @"SOCKSUser";
NSString *const NSStreamSOCKSProxyPasswordKey = @"SOCKSPassword";
NSString *const NSStreamNetworkServiceTypeBackground = @"NSStreamNetworkServiceTypeBackground";
NSString *const NSStreamNetworkServiceTypeVideo = @"NSStreamNetworkServiceTypeVideo";
NSString *const NSStreamNetworkServiceTypeVoIP = @"NSStreamNetworkServiceTypeVoIP";
NSString *const NSStreamNetworkServiceTypeVoice = @"NSStreamNetworkServiceTypeVoice";

#include "NSStreamSocket.inc"

@interface MineStreamSchedule : NSObject {
  @public
    __weak NSRunLoop *loop;
    NSString *mode;
}
@end

@implementation MineStreamSchedule
- (void)dealloc {
    [mode release];
    [super dealloc];
}
@end

@interface MineStreamSource : MineRunLoopParticipant {
  @public
    __weak NSStream *stream;
}
@end

static const NSStreamEvent socketReadiness = NSStreamEventHasBytesAvailable | NSStreamEventHasSpaceAvailable;
// Linux epoll bits outside the subset used by the main run-loop wake bridge.
enum { socketPollError = 0x008, socketPeerWriteClosed = 0x2000 };

@interface NSStream () {
  @protected
    NSStreamStatus _status;
    NSError *_error;
    NSString *_path;
    int _fd, _flags;
    off_t _initialOffset;
    BOOL _hasInitialOffset;
    BOOL _connectedSocket;
    int _socketDirection;
  @private
    MineStreamConnection *_connection;
    __weak id<NSStreamDelegate> _streamDelegate;
    NSMutableArray<MineStreamSchedule *> *_streamSchedules;
    MineStreamSource *_streamSource;
    NSStreamEvent _streamEvents;
    dispatch_source_t _socketWatch;
    int _watchFD;
    BOOL _watchReadyDisarmed, _deliveringEvent;
}
- (instancetype)mineSocket:(int)fd closeDirection:(int)direction;
- (void)mineOpenConnection;
- (void)mineDeliverStreamEvent:(MineStreamSource *)source;
@end

@implementation MineStreamSource
- (void)performActivity:(NSUInteger)activity {
    (void)activity;
    NSStream *target = [stream retain];
    @try { [target mineDeliverStreamEvent:self]; }
    @finally { [target release]; }
}
@end

@implementation NSStream
+ (void)getStreamsToHostWithName:(NSString *)host port:(NSInteger)port
                    inputStream:(NSInputStream **)input outputStream:(NSOutputStream **)output {
    if (input) *input = nil;
    if (output) *output = nil;
    if ((!input && !output) || ![host isKindOfClass:NSString.class] || !host.length || port < 1 || port > 65535)
        return;
    MineStreamConnection *connection = [[[MineStreamConnection alloc] initWithHost:host port:(uint16_t)port
        directions:(input ? mineReadDirection : 0) | (output ? mineWriteDirection : 0)] autorelease];
    if (input) {
        NSInputStream *stream = [[[NSInputStream alloc] mineSocket:-1 closeDirection:SHUT_RD] autorelease];
        ((NSStream *)stream)->_connection = [connection retain];
        *input = stream;
    }
    if (output) {
        NSOutputStream *stream = [[[NSOutputStream alloc] mineSocket:-1 closeDirection:SHUT_WR] autorelease];
        ((NSStream *)stream)->_connection = [connection retain];
        *output = stream;
    }
}
- (instancetype)init {
    if ((self = [super init]))
        _fd = -1;
    return self;
}
- (instancetype)mineFile:(NSString *)p flags:(int)flags {
    if (!p.fileSystemRepresentation) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _fd = -1;
        _path = [p copy];
        _flags = flags;
    }
    return self;
}
- (instancetype)mineSocket:(int)fd closeDirection:(int)direction {
    if ((self = [self init])) {
        _fd = fd;
        _connectedSocket = YES;
        _socketDirection = direction;
    }
    return self;
}
- (id<NSStreamDelegate>)delegate {
    return _streamDelegate ?: (id<NSStreamDelegate>)self;
}
- (void)setDelegate:(id<NSStreamDelegate>)delegate {
    @synchronized(self) {
        _streamDelegate = delegate == (id)self ? nil : delegate;
        if (![self.delegate respondsToSelector:@selector(stream:handleEvent:)]) {
            _streamEvents &= ~socketReadiness;
            [self mineStopSocketWatch];
        }
        [self mineRefreshStreamEvents];
    }
}
- (BOOL)mineHasStreamSchedule {
    for (MineStreamSchedule *schedule in _streamSchedules)
        if (schedule->loop) return YES;
    return NO;
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
    if (!_connectedSocket || !loop || !mode.length) return;
    @synchronized(self) {
        if (_status == NSStreamStatusClosed) return;
        if (!_streamSource) {
            _streamSource = [MineStreamSource new];
            _streamSource->stream = self;
            _streamSchedules = [NSMutableArray new];
        }
        for (MineStreamSchedule *schedule in _streamSchedules)
            if (schedule->loop == loop && [schedule->mode isEqual:mode]) return;
        MineStreamSchedule *schedule = [MineStreamSchedule new];
        schedule->loop = loop;
        schedule->mode = [mode copy];
        [_streamSchedules addObject:schedule];
        [loop mineRegister:_streamSource mode:schedule->mode];
        [schedule release];
        [self mineRefreshStreamEvents];
    }
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
    if (!_connectedSocket || !loop || !mode) return;
    @synchronized(self) {
        [loop mineRemove:_streamSource mode:mode];
        for (NSUInteger index = 0; index < _streamSchedules.count; index++) {
            MineStreamSchedule *schedule = _streamSchedules[index];
            if (schedule->loop == loop && [schedule->mode isEqual:mode]) {
                [_streamSchedules removeObjectAtIndex:index];
                break;
            }
        }
        if (![self mineHasStreamSchedule]) {
            _streamEvents &= ~socketReadiness;
            [self mineStopSocketWatch];
        }
    }
}
- (void)mineStopSocketWatch {
    if (!_socketWatch) return;
    dispatch_source_cancel(_socketWatch);
    dispatch_release(_socketWatch);
    _socketWatch = NULL;
    _watchReadyDisarmed = NO;
}
- (int)mineArmSocketWatch:(BOOL)readiness operation:(int)operation {
    uint32_t flags = EPOLLONESHOT;
    if (readiness) flags |= _socketDirection == SHUT_RD ? EPOLLIN | socketPeerWriteClosed : EPOLLOUT;
    struct epoll_event event = {.events = flags};
    return mine_dispatch_epoll_ctl(_watchFD, operation, _fd, &event) < 0 ? errno : 0;
}
- (int)mineStartSocketWatch {
    // Watch the poll descriptor so a zero-byte FIN is delivered, and an idle
    // writer can watch for hangups without repeatedly signaling writable.
    _watchFD = mine_dispatch_epoll_create1(EPOLL_CLOEXEC);
    if (_watchFD < 0) return errno;
    int fd = _watchFD;
    int error = [self mineArmSocketWatch:YES operation:EPOLL_CTL_ADD];
    if (error) {
        close(fd);
        return error;
    }
    _socketWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0,
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
    if (!_socketWatch) {
        close(fd);
        return ENOMEM;
    }
    __weak NSStream *owner = self;
    dispatch_source_set_event_handler(_socketWatch, ^{
        @autoreleasepool {
            NSStream *target = [owner retain];
            [target mineSocketWatchFired:fd];
            [target release];
        }
    });
    dispatch_source_set_cancel_handler(_socketWatch, ^{ close(fd); });
    dispatch_resume(_socketWatch);
    return 0;
}
- (void)mineSignalStreamEvents {
    if (!_streamEvents || _deliveringEvent ||
        ![self.delegate respondsToSelector:@selector(stream:handleEvent:)]) return;
    [_streamSource signalSource];
    for (MineStreamSchedule *schedule in _streamSchedules) [schedule->loop mineWake];
}
- (void)mineRefreshStreamEvents {
    if (![self mineHasStreamSchedule] ||
        ![self.delegate respondsToSelector:@selector(stream:handleEvent:)]) return;
    if (_status == NSStreamStatusOpen && !(_streamEvents & NSStreamEventOpenCompleted) && !_socketWatch) {
        int error = [self mineStartSocketWatch];
        if (error) {
            [self mineFail:error];
            return;
        }
    }
    [self mineSignalStreamEvents];
}
- (void)mineSocketWatchFired:(int)fd {
    @synchronized(self) {
        if (!_socketWatch || fd != _watchFD || _status != NSStreamStatusOpen) return;
        if (![self mineHasStreamSchedule] ||
            ![self.delegate respondsToSelector:@selector(stream:handleEvent:)]) {
            [self mineStopSocketWatch];
            return;
        }
        struct epoll_event ready;
        int events;
        do { events = mine_dispatch_epoll_wait(fd, &ready, 1, 0); } while (events < 0 && errno == EINTR);
        if (events < 0) {
            [self mineFail:errno];
            return;
        }
        if (!events) return;
        if (_socketDirection == SHUT_RD) {
            uint8_t byte;
            ssize_t count;
            do { count = recv(_fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT); } while (count < 0 && errno == EINTR);
            if (count < 0) {
                int error = errno;
                if (error == EAGAIN) error = [self mineArmSocketWatch:YES operation:EPOLL_CTL_MOD];
                if (error) [self mineFail:error];
                return;
            }
            if (!count) {
                [self mineReachEnd];
                return;
            }
            _streamEvents |= NSStreamEventHasBytesAvailable;
        } else {
            if (ready.events & (socketPollError | EPOLLHUP)) {
                [self mineFail:EPIPE];
                return;
            }
            _streamEvents |= NSStreamEventHasSpaceAvailable;
            // Keep watching terminal events after consuming writable readiness.
            int error = [self mineArmSocketWatch:NO operation:EPOLL_CTL_MOD];
            if (error) {
                [self mineFail:error];
                return;
            }
        }
        _watchReadyDisarmed = YES;
        [self mineSignalStreamEvents];
    }
}
- (void)mineDeliverStreamEvent:(MineStreamSource *)source {
    id<NSStreamDelegate> delegate;
    NSStreamEvent event;
    @synchronized(self) {
        if (source != _streamSource || _deliveringEvent || ![self mineHasStreamSchedule] || !_streamEvents) return;
        delegate = [self.delegate retain];
        if (![delegate respondsToSelector:@selector(stream:handleEvent:)]) {
            [delegate release];
            return;
        }
        // Event bits are ordered with OpenCompleted before readiness.
        event = _streamEvents & (0UL - _streamEvents);
        _streamEvents &= ~event;
        _deliveringEvent = YES;
    }
    @try { [delegate stream:self handleEvent:event]; }
    @finally {
        [delegate release];
        @synchronized(self) {
            _deliveringEvent = NO;
            [self mineRefreshStreamEvents];
        }
    }
}
- (void)mineSocketTransferredBytes {
    if (!_streamSource) return;
    @synchronized(self) {
        _streamEvents &= ~socketReadiness;
        if (_socketWatch && _watchReadyDisarmed && _status == NSStreamStatusOpen) {
            _watchReadyDisarmed = NO;
            int error = [self mineArmSocketWatch:YES operation:EPOLL_CTL_MOD];
            if (error) [self mineFail:error];
        }
    }
}
- (void)mineTerminalStreamEvent:(NSStreamEvent)event {
    if (!_connectedSocket) return;
    _streamEvents = (_streamEvents & NSStreamEventOpenCompleted) | event;
    [self mineStopSocketWatch];
    [self mineSignalStreamEvents];
}
- (void)mineReachEnd {
    @synchronized(self) {
        _status = NSStreamStatusAtEnd;
        [self mineTerminalStreamEvent:NSStreamEventEndEncountered];
    }
}
- (void)mineReleaseDescriptor {
    if (_fd < 0) return;
    if (_connectedSocket) shutdown(_fd, _socketDirection);
    close(_fd);
    _fd = -1;
}
- (BOOL)mineSocketReady:(short)events {
    struct pollfd descriptor = {_fd, events, 0};
    int count;
    do { count = poll(&descriptor, 1, 0); } while (count < 0 && errno == EINTR);
    return count > 0 && (descriptor.revents & (events | POLLERR | POLLHUP));
}
- (NSInteger)mineFail:(int)code {
    @synchronized(self) {
        if (_connectedSocket && _status == NSStreamStatusError) return -1;
        [_error release];
        _error = [[NSError alloc] initWithDomain:NSPOSIXErrorDomain
                                            code:code
                                        userInfo:_path ? @{NSFilePathErrorKey : _path} : nil];
        _status = NSStreamStatusError;
        [self mineTerminalStreamEvent:NSStreamEventErrorOccurred];
    }
    return -1;
}
- (void)open {
    if (_connection) {
        BOOL scheduled;
        @synchronized(self) {
            if (_status != NSStreamStatusNotOpen) return;
            _status = NSStreamStatusOpening;
            scheduled = [self mineHasStreamSchedule];
        }
        if (scheduled) {
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                @autoreleasepool { [self mineOpenConnection]; }
            });
        } else {
            [self mineOpenConnection];
        }
        return;
    }
    if (_connectedSocket) {
        @synchronized(self) {
            if (_status != NSStreamStatusNotOpen) return;
            _status = NSStreamStatusOpen;
            _streamEvents |= NSStreamEventOpenCompleted;
            [self mineRefreshStreamEvents];
        }
        return;
    }
    if (_status != NSStreamStatusNotOpen)
        return;
    if (_path) {
        do {
            _fd = open(_path.fileSystemRepresentation, _flags | O_CLOEXEC, 0666);
        } while (_fd < 0 && errno == EINTR);
        if (_fd < 0) {
            [self mineFail:errno];
            return;
        }
        if (((_flags & O_APPEND) && lseek(_fd, 0, SEEK_END) < 0) ||
            (!(_flags & O_APPEND) && _hasInitialOffset && lseek(_fd, _initialOffset, SEEK_SET) < 0)) {
            [self mineFail:errno];
            return;
        }
    }
    _status = NSStreamStatusOpen;
}
- (void)mineOpenConnection {
    int error = 0;
    int fd = [_connection takeDirection:_socketDirection error:&error];
    @synchronized(self) {
        if (_status != NSStreamStatusOpening) {
            if (fd >= 0) {
                shutdown(fd, _socketDirection);
                close(fd);
            }
            return;
        }
        if (fd < 0) {
            [self mineFail:error];
            return;
        }
        _fd = fd;
        _status = NSStreamStatusOpen;
        _streamEvents |= NSStreamEventOpenCompleted;
        [self mineRefreshStreamEvents];
    }
}
- (void)close {
    @synchronized(self) {
        [self mineRemoveStreamScheduling];
        [self mineReleaseDescriptor];
        [_connection discardDirection:_socketDirection];
        _status = NSStreamStatusClosed;
    }
}
- (void)mineRemoveStreamScheduling {
    [self mineStopSocketWatch];
    [_streamSource invalidate];
    [_streamSource release];
    _streamSource = nil;
    [_streamSchedules release];
    _streamSchedules = nil;
    _streamEvents = NSStreamEventNone;
}
- (NSStreamStatus)streamStatus {
    return _status;
}
- (NSError *)streamError {
    return _error;
}
- (id)propertyForKey:(NSString *)k {
    if (_connectedSocket && [k isEqual:@"kCFStreamPropertySocketNativeHandle"]) {
        @synchronized(self) {
            return _fd >= 0 ? [NSData dataWithBytes:&_fd length:sizeof(_fd)] : nil;
        }
    }
    if (_connection && [k isEqual:NSStreamSOCKSProxyConfigurationKey]) return [_connection socksProxy];
    if (_connection && [k isEqual:NSStreamNetworkServiceType]) return [_connection serviceType];
    if (_connection && [k isEqual:NSStreamSocketSecurityLevelKey]) return @"kCFStreamSocketSecurityLevelNone";
    if ([k isEqual:@"kCFStreamPropertyAppendToFile"] && _path && (_flags & O_WRONLY)) return @((_flags & O_APPEND) != 0);
    if (_fd < 0 && _status == NSStreamStatusNotOpen && _path && _hasInitialOffset && [k isEqual:NSStreamFileCurrentOffsetKey]) return @(_initialOffset);
    if (_path && _fd >= 0 && [k isEqual:NSStreamFileCurrentOffsetKey]) {
        off_t p = lseek(_fd, 0, SEEK_CUR);
        return p < 0 ? nil : @(p);
    }
    return nil;
}
- (BOOL)setProperty:(id)value forKey:(NSString *)k {
    if (_connection) {
        @synchronized(self) {
            if (_status != NSStreamStatusNotOpen) return NO;
            if ([k isEqual:NSStreamSOCKSProxyConfigurationKey]) return [_connection configureSOCKSProxy:value];
            if ([k isEqual:NSStreamNetworkServiceType]) return [_connection configureServiceType:value];
            if ([k isEqual:NSStreamSocketSecurityLevelKey])
                return !value || [value isEqual:@"kCFStreamSocketSecurityLevelNone"];
        }
    }
    if (!_path || ![value isKindOfClass:NSNumber.class]) return NO;
    if ([k isEqual:@"kCFStreamPropertyAppendToFile"]) {
        if (!(_flags & O_WRONLY) || _status != NSStreamStatusNotOpen) return NO;
        _flags &= ~(O_TRUNC | O_APPEND);
        _flags |= [value boolValue] ? O_APPEND : O_TRUNC;
        return YES;
    }
    if (![k isEqual:NSStreamFileCurrentOffsetKey] || (_flags & O_APPEND)) return NO;
    long long target = [value longLongValue];
    if (target < 0) return NO;
    if (_fd < 0) {
        if (_status != NSStreamStatusNotOpen) return NO;
        _initialOffset = target;
        _hasInitialOffset = YES;
        return YES;
    }
    if (lseek(_fd, target, SEEK_SET) < 0)
        return NO;
    _status = NSStreamStatusOpen;
    return YES;
}
- (void)dealloc {
    [self mineRemoveStreamScheduling];
    [self mineReleaseDescriptor];
    [_connection discardDirection:_socketDirection];
    [_connection release];
    [_path release];
    [_error release];
    [super dealloc];
}
@end
@implementation NSInputStream {
    NSData *_source;
    NSUInteger _position;
}
+ (instancetype)inputStreamWithData:(NSData *)d {
    return [[[self alloc] initWithData:d] autorelease];
}
+ (instancetype)inputStreamWithFileAtPath:(NSString *)p {
    return [[[self alloc] initWithFileAtPath:p] autorelease];
}
+ (instancetype)inputStreamWithURL:(NSURL *)u {
    return [[[self alloc] initWithURL:u] autorelease];
}
- (instancetype)initWithData:(NSData *)d {
    if ((self = [super init]))
        _source = [d copy];
    return self;
}
- (instancetype)initWithFileAtPath:(NSString *)p {
    return [self mineFile:p flags:O_RDONLY];
}
- (instancetype)initWithURL:(NSURL *)u {
    return [self initWithFileAtPath:u.fileSystemRepresentation ? u.path : nil];
}
- (NSInteger)read:(uint8_t *)out maxLength:(NSUInteger)n {
    if (_status == NSStreamStatusAtEnd)
        return 0;
    if (_status != NSStreamStatusOpen || (!out && n))
        return [self mineFail:EINVAL];
    if (!n)
        return 0;
    if (_fd >= 0) {
        ssize_t count;
        do {
            count = read(_fd, out, n > NSIntegerMax ? NSIntegerMax : n);
        } while (count < 0 && errno == EINTR);
        if (count < 0)
            return [self mineFail:errno];
        if (!count) {
            if (_connectedSocket) [self mineReachEnd];
            else _status = NSStreamStatusAtEnd;
        } else if (_connectedSocket) [self mineSocketTransferredBytes];
        return count;
    }
    NSUInteger remaining = _source.length - _position;
    if (n > remaining)
        n = remaining;
    if (n > NSIntegerMax)
        n = NSIntegerMax;
    if (n)
        [_source getBytes:out range:NSMakeRange(_position, n)];
    _position += n;
    if (_position == _source.length)
        _status = NSStreamStatusAtEnd;
    return (NSInteger)n;
}
- (BOOL)getBuffer:(uint8_t **)buffer length:(NSUInteger *)length {
    if (!buffer || !length || !_source || _status != NSStreamStatusOpen)
        return NO;
    *length = _source.length - _position;
    *buffer = *length ? (uint8_t *)_source.bytes + _position : NULL;
    return YES;
}
- (BOOL)hasBytesAvailable {
    if (_connectedSocket)
        return _status == NSStreamStatusOpen && [self mineSocketReady:POLLIN];
    return _status == NSStreamStatusOpen && (_fd >= 0 || _position < _source.length);
}
- (void)dealloc {
    [_source release];
    [super dealloc];
}
@end
@implementation NSOutputStream {
    NSMutableData *_written;
    uint8_t *_buffer;
    NSUInteger _used, _capacity;
}
+ (instancetype)outputStreamToMemory {
    return [[[self alloc] initToMemory] autorelease];
}
+ (instancetype)outputStreamToBuffer:(uint8_t *)b capacity:(NSUInteger)n {
    return [[[self alloc] initToBuffer:b capacity:n] autorelease];
}
+ (instancetype)outputStreamToFileAtPath:(NSString *)p append:(BOOL)a {
    return [[[self alloc] initToFileAtPath:p append:a] autorelease];
}
+ (instancetype)outputStreamWithURL:(NSURL *)u append:(BOOL)a {
    return [[[self alloc] initWithURL:u append:a] autorelease];
}
- (instancetype)initToMemory {
    if ((self = [super init]))
        _written = [NSMutableData new];
    return self;
}
- (instancetype)initToBuffer:(uint8_t *)b capacity:(NSUInteger)n {
    if (!b && n) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _buffer = b;
        _capacity = n;
    }
    return self;
}
- (instancetype)initToFileAtPath:(NSString *)p append:(BOOL)a {
    return [self mineFile:p flags:O_WRONLY | O_CREAT | (a ? O_APPEND : O_TRUNC)];
}
- (instancetype)initWithURL:(NSURL *)u append:(BOOL)a {
    return [self initToFileAtPath:u.fileSystemRepresentation ? u.path : nil append:a];
}
- (NSInteger)write:(const uint8_t *)b maxLength:(NSUInteger)n {
    if (_status == NSStreamStatusAtEnd)
        return 0;
    if (_status != NSStreamStatusOpen || (!b && n))
        return [self mineFail:EINVAL];
    if (!n)
        return 0;
    if (n > NSIntegerMax)
        n = NSIntegerMax;
    if (_fd >= 0) {
        ssize_t count;
        do {
            count = _connectedSocket ? send(_fd, b, n, MSG_NOSIGNAL) : write(_fd, b, n);
        } while (count < 0 && errno == EINTR);
        if (count < 0) return [self mineFail:errno];
        if (count && _connectedSocket) [self mineSocketTransferredBytes];
        return count;
    }
    if (_written) {
        [_written appendBytes:b length:n];
        return n;
    }
    NSUInteger available = _capacity - _used;
    if (n > available)
        n = available;
    if (n)
        memcpy(_buffer + _used, b, n);
    _used += n;
    if (_used == _capacity)
        _status = NSStreamStatusAtEnd;
    return n;
}
- (BOOL)hasSpaceAvailable {
    if (_connectedSocket)
        return _status == NSStreamStatusOpen && [self mineSocketReady:POLLOUT];
    return _status == NSStreamStatusOpen && (_fd >= 0 || _written || _used < _capacity);
}
- (id)propertyForKey:(NSString *)k {
    if ([k isEqual:NSStreamDataWrittenToMemoryStreamKey])
        return [[_written copy] autorelease];
    return [super propertyForKey:k];
}
- (void)dealloc {
    [_written release];
    [super dealloc];
}
@end

BOOL mineStreamsTakeConnectedSocket(int fd, NSInputStream **input, NSOutputStream **output) {
    *input = nil;
    *output = nil;
    int writer = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (writer < 0) {
        close(fd);
        return NO;
    }
    *input = [[[NSInputStream alloc] mineSocket:fd closeDirection:SHUT_RD] autorelease];
    *output = [[[NSOutputStream alloc] mineSocket:writer closeDirection:SHUT_WR] autorelease];
    return YES;
}
