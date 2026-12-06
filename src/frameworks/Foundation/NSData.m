/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSPathUtilities.h>
#include <Block.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static BOOL writeAll(int fd, const uint8_t *bytes, NSUInteger n) {
    while (n) {
        ssize_t count = write(fd, bytes, n > SSIZE_MAX ? SSIZE_MAX : n);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0) {
            if (count == 0)
                errno = EIO;
            return NO;
        }
        bytes += count;
        n -= count;
    }
    return YES;
}
@interface NSData () {
  @protected
    uint8_t *_storage;
    NSUInteger _length, _capacity;
    BOOL _owns;
    void (^_deallocator)(void *, NSUInteger);
}
@end
@implementation NSData
+ (instancetype)data {
    return [[[self alloc] init] autorelease];
}
+ (instancetype)dataWithData:(NSData *)d {
    return [[[self alloc] initWithData:d] autorelease];
}
+ (instancetype)dataWithBytes:(const void *)p length:(NSUInteger)n {
    return [[[self alloc] initWithBytes:p length:n] autorelease];
}
+ (instancetype)dataWithBytesNoCopy:(void *)p length:(NSUInteger)n {
    return [self dataWithBytesNoCopy:p length:n freeWhenDone:YES];
}
+ (instancetype)dataWithBytesNoCopy:(void *)p length:(NSUInteger)n freeWhenDone:(BOOL)owned {
    return [[[self alloc] initWithBytesNoCopy:p length:n freeWhenDone:owned] autorelease];
}
- (instancetype)initWithData:(NSData *)d {
    return [self initWithBytes:d.bytes length:d.length];
}
- (instancetype)initWithBytes:(const void *)p length:(NSUInteger)n {
    if (!p && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing data bytes");
    }
    void *copy = n ? mineAlloc(n, 1) : NULL;
    if (n)
        memcpy(copy, p, n);
    return [self initWithBytesNoCopy:copy length:n freeWhenDone:YES];
}
- (instancetype)initWithBytesNoCopy:(void *)p length:(NSUInteger)n {
    return [self initWithBytesNoCopy:p length:n freeWhenDone:YES];
}
- (instancetype)initWithBytesNoCopy:(void *)p length:(NSUInteger)n freeWhenDone:(BOOL)owned {
    if (!p && n) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing data bytes");
    }
    if ((self = [super init])) {
        _storage = p;
        _length = _capacity = n;
        _owns = owned;
    }
    return self;
}
- (const void *)bytes {
    return _storage;
}
- (instancetype)initWithBytesNoCopy:(void *)p length:(NSUInteger)n
                       deallocator:(void (^)(void *, NSUInteger))deallocator {
    self = [self initWithBytesNoCopy:p length:n freeWhenDone:NO];
    if (self && deallocator) {
        _deallocator = Block_copy(deallocator);
        if (!_deallocator) {
            [self release];
            return nil;
        }
    }
    return self;
}
- (NSUInteger)length {
    return _length;
}
- (void)getBytes:(void *)p {
    [self getBytes:p length:self.length];
}
- (void)getBytes:(void *)p length:(NSUInteger)n {
    [self getBytes:p range:NSMakeRange(0, n)];
}
- (void)getBytes:(void *)p range:(NSRange)r {
    mineCheckRange(r, self.length);
    if (!p && r.length)
        mineRaise(NSInvalidArgumentException, @"Missing data destination");
    if (r.length)
        memmove(p, (const uint8_t *)self.bytes + r.location, r.length);
}
- (NSData *)subdataWithRange:(NSRange)r {
    mineCheckRange(r, self.length);
    return [NSData dataWithBytes:r.length ? (const uint8_t *)self.bytes + r.location : NULL
                          length:r.length];
}
- (NSRange)rangeOfData:(NSData *)needle options:(NSDataSearchOptions)options range:(NSRange)range {
    mineCheckRange(range, self.length);
    if (!needle)
        mineRaise(NSInvalidArgumentException, @"Missing search data");
    NSUInteger length = needle.length;
    if (!length || length > range.length)
        return NSMakeRange(NSNotFound, 0);
    const uint8_t *bytes = self.bytes, *match = needle.bytes;
    NSUInteger first = range.location, last = first + range.length - length;
    if (options & NSDataSearchBackwards) {
        NSUInteger index = last;
        for (;;) {
            if (!memcmp(bytes + index, match, length))
                return NSMakeRange(index, length);
            if ((options & NSDataSearchAnchored) || index == first)
                break;
            --index;
        }
    } else {
        for (NSUInteger index = first; index <= last; ++index) {
            if (!memcmp(bytes + index, match, length))
                return NSMakeRange(index, length);
            if (options & NSDataSearchAnchored)
                break;
        }
    }
    return NSMakeRange(NSNotFound, 0);
}
- (BOOL)isEqualToData:(NSData *)d {
    return d && self.length == d.length &&
           (!self.length || !memcmp(self.bytes, d.bytes, self.length));
}
- (BOOL)isEqual:(id)d {
    return [d isKindOfClass:[NSData class]] && [self isEqualToData:d];
}
- (NSUInteger)hash {
    const uint8_t *p = self.bytes;
    NSUInteger value = self.length;
    for (NSUInteger i = 0; i < self.length && i < 64; i++)
        value = value * 31 + p[i];
    return value;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[NSMutableData alloc] initWithData:self];
}
- (void)enumerateByteRangesUsingBlock:(void (__attribute__((noescape)) ^)(const void *, NSRange, BOOL *))block {
    if (block && self.length) {
        BOOL stop = NO;
        block(self.bytes, NSMakeRange(0, self.length), &stop);
    }
}
+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    return [self dataWithContentsOfFile:path options:0 error:NULL];
}
+ (instancetype)dataWithContentsOfFile:(NSString *)path
                               options:(NSDataReadingOptions)options
                                 error:(NSError **)error {
    return [[[self alloc] initWithContentsOfFile:path options:options error:error] autorelease];
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    return [self initWithContentsOfFile:path options:0 error:NULL];
}
- (instancetype)initWithContentsOfFile:(NSString *)path
                               options:(NSDataReadingOptions)options
                                 error:(NSError **)error {
    const char *file = path.fileSystemRepresentation;
    int fd = file ? open(file, O_RDONLY | O_CLOEXEC) : -1;
    if (fd < 0) {
        mineFileError(error, path, file ? errno : EINVAL, NO);
        [self release];
        return nil;
    }
    int failure = 0;
    NSMutableData *buffer = [[NSMutableData alloc] init];
    @try {
        uint8_t chunk[32768];
        for (;;) {
            ssize_t n = read(fd, chunk, sizeof(chunk));
            if (n < 0 && errno == EINTR)
                continue;
            if (n < 0)
                failure = errno;
            if (n <= 0)
                break;
            [buffer appendBytes:chunk length:(NSUInteger)n];
        }
        if (failure) {
            mineFileError(error, path, failure, NO);
            [self release];
            return nil;
        }
        return [self initWithData:buffer];
    } @finally {
        close(fd);
        [buffer release];
    }
}
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atom {
    return [self writeToFile:path options:atom ? NSDataWritingAtomic : 0 error:NULL];
}
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)options error:(NSError **)error {
    const char *file = path.fileSystemRepresentation;
    if (!file) {
        mineFileError(error, path, EINVAL, YES);
        return NO;
    }
    BOOL atomic = (options & NSDataWritingAtomic) != 0,
         exclusive = (options & NSDataWritingWithoutOverwriting) != 0;
    char *tmp = atomic ? strdup([[path stringByAppendingString:@".mine-XXXXXX"] UTF8String]) : NULL;
    int fd =
        atomic ? (tmp ? mkstemp(tmp) : -1)
               : open(file, O_WRONLY | O_CREAT | O_CLOEXEC | (exclusive ? O_EXCL : O_TRUNC), 0666);
    if (fd < 0) {
        int e = errno;
        free(tmp);
        mineFileError(error, path, e, YES);
        return NO;
    }
    int failure = writeAll(fd, self.bytes, self.length) ? 0 : errno;
    if (close(fd) && !failure)
        failure = errno;
    if (atomic) {
        if (!failure && (exclusive ? link(tmp, file) : rename(tmp, file)))
            failure = errno;
        if (exclusive || failure)
            unlink(tmp);
        free(tmp);
    }
    if (failure)
        mineFileError(error, path, failure, YES);
    return !failure;
}
- (instancetype)initWithBase64EncodedData:(NSData *)data options:(NSDataBase64DecodingOptions)options {
    NSString *text = [[[NSString alloc] initWithBytes:data.bytes
                                               length:data.length
                                             encoding:NSISOLatin1StringEncoding] autorelease];
    return [self initWithBase64EncodedString:text options:options];
}
- (instancetype)initWithBase64EncodedString:(NSString *)text options:(NSDataBase64DecodingOptions)options {
    NSUInteger length = text.length, used = 0, quartet = 0, padding = 0;
    unsigned accumulator = 0;
    BOOL ended = NO, valid = YES;
    uint8_t *out = mineAlloc(length / 4 * 3 + 3, 1);
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [text characterAtIndex:i];
        const char *digit = c && c < 128 ? strchr(alphabet, (char)c) : NULL;
        if (!digit && c != '=') {
            if (options & NSDataBase64DecodingIgnoreUnknownCharacters)
                continue;
            valid = NO;
            break;
        }
        if (ended || (c == '=' && quartet < 2) || (digit && padding)) {
            valid = NO;
            break;
        }
        accumulator = (accumulator << 6) | (digit ? (unsigned)(digit - alphabet) : 0);
        if (c == '=')
            padding++;
        if (++quartet == 4) {
            out[used++] = accumulator >> 16;
            if (padding < 2)
                out[used++] = accumulator >> 8;
            if (!padding)
                out[used++] = accumulator;
            ended = padding != 0;
            quartet = padding = accumulator = 0;
        }
    }
    if (!valid || quartet) {
        free(out);
        [self release];
        return nil;
    }
    return [self initWithBytesNoCopy:out length:used freeWhenDone:YES];
}
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)options {
    const uint8_t *p = self.bytes;
    NSUInteger n = self.length;
    if (n > SIZE_MAX / 2)
        mineRaise(NSMallocException, @"Data too large for Base64 encoding");
    NSUInteger limit = (options & 1) ? 64 : (options & 2) ? 76 : 0, chars = ((n + 2) / 3) * 4;
    NSUInteger breaks = limit && chars ? (chars - 1) / limit : 0;
    char *out = mineAlloc(chars + breaks * 2, 1);
    NSUInteger used = 0, column = 0;
    for (NSUInteger i = 0; i < n; i += 3) {
        if (limit && column == limit) {
            unsigned newline = options & 48;
            if (!newline || (newline & 16))
                out[used++] = '\r';
            if (!newline || (newline & 32))
                out[used++] = '\n';
            column = 0;
        }
        NSUInteger remain = n - i;
        unsigned value = (unsigned)p[i] << 16;
        if (remain > 1)
            value |= (unsigned)p[i + 1] << 8;
        if (remain > 2)
            value |= p[i + 2];
        out[used++] = alphabet[value >> 18];
        out[used++] = alphabet[(value >> 12) & 63];
        out[used++] = remain > 1 ? alphabet[(value >> 6) & 63] : '=';
        out[used++] = remain > 2 ? alphabet[value & 63] : '=';
        column += 4;
    }
    return [NSData dataWithBytesNoCopy:out length:used freeWhenDone:YES];
}
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options {
    return [[[NSString alloc] initWithData:[self base64EncodedDataWithOptions:options]
                                  encoding:NSASCIIStringEncoding] autorelease];
}
- (void)dealloc {
    if (_deallocator) {
        @try { _deallocator(_storage, _capacity); }
        @finally { Block_release(_deallocator); [super dealloc]; }
        return;
    }
    if (_owns)
        free(_storage);
    [super dealloc];
}
@end
@implementation NSMutableData {
    BOOL _needsToZero;
}
+ (instancetype)dataWithCapacity:(NSUInteger)n {
    return [[[self alloc] initWithCapacity:n] autorelease];
}
+ (instancetype)dataWithLength:(NSUInteger)n {
    return [[[self alloc] initWithLength:n] autorelease];
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if ((self = [super init])) {
        if (n) {
            _storage = mineAlloc(n, 1);
            memset(_storage, 0, n);
        }
        _capacity = n;
        _owns = YES;
    }
    return self;
}
- (instancetype)initWithLength:(NSUInteger)n {
    if ((self = [self initWithCapacity:n]))
        [self setLength:n];
    return self;
}
- (void *)mutableBytes {
    return _storage;
}
- (NSUInteger)length {
    return _length;
}
- (void)mineReserve:(NSUInteger)n {
    if (n <= _capacity)
        return;
    NSUInteger capacity = _capacity <= SIZE_MAX / 2 ? _capacity * 2 : SIZE_MAX;
    if (capacity < n)
        capacity = n;
    uint8_t *next = mineAlloc(capacity, 1);
    if (_length)
        memcpy(next, _storage, _length);
    if (capacity > _length)
        memset(next + _length, 0, capacity - _length);
    uint8_t *previous = _storage;
    NSUInteger previousCapacity = _capacity;
    void (^deallocator)(void *, NSUInteger) = _deallocator;
    BOOL owned = _owns;
    _storage = next;
    _deallocator = nil;
    _owns = YES;
    _capacity = capacity;
    _needsToZero = NO;
    if (deallocator) {
        @try { deallocator(previous, previousCapacity); }
        @finally { Block_release(deallocator); }
    } else if (owned) {
        free(previous);
    }
}
- (void)setLength:(NSUInteger)n {
    if (n < _length) {
        _needsToZero = YES;
    } else if (n > _length) {
        [self mineReserve:n];
        if (_needsToZero)
            memset(_storage + _length, 0, n - _length);
    }
    _length = n;
}
- (void)increaseLengthBy:(NSUInteger)n {
    if (n > SIZE_MAX - _length)
        mineRaise(NSRangeException, @"Data length overflow");
    [self setLength:_length + n];
}
- (void)appendBytes:(const void *)bytes length:(NSUInteger)n {
    [self replaceBytesInRange:NSMakeRange(_length, 0) withBytes:bytes length:n];
}
- (void)appendData:(NSData *)data {
    [self appendBytes:data.bytes length:data.length];
}
- (void)resetBytesInRange:(NSRange)r {
    mineCheckRange(r, _length);
    if (r.length)
        memset(_storage + r.location, 0, r.length);
}
- (void)replaceBytesInRange:(NSRange)r withBytes:(const void *)bytes {
    [self replaceBytesInRange:r withBytes:bytes length:r.length];
}
- (void)replaceBytesInRange:(NSRange)r withBytes:(const void *)bytes length:(NSUInteger)n {
    mineCheckRange(r, _length);
    NSUInteger kept = _length - r.length;
    if (n > SIZE_MAX - kept)
        mineRaise(NSRangeException, @"Data length overflow");
    void *snapshot = NULL;
    uintptr_t address = (uintptr_t)bytes, base = (uintptr_t)_storage;
    if (n && _storage && address >= base && address - base < _capacity) {
        if (address - base > _length || n > _length - (address - base))
            mineRaise(NSRangeException, @"Invalid range in data buffer");
        snapshot = mineAlloc(n, 1);
        memcpy(snapshot, bytes, n);
        bytes = snapshot;
    }
    @try {
        [self mineReserve:kept + n];
        NSUInteger tail = _length - NSMaxRange(r);
        if (tail)
            memmove(_storage + r.location + n, _storage + NSMaxRange(r), tail);
        if (n) {
            if (bytes)
                memcpy(_storage + r.location, bytes, n);
            else
                memset(_storage + r.location, 0, n);
        }
        if (kept + n < _length)
            _needsToZero = YES;
        _length = kept + n;
    } @finally {
        free(snapshot);
    }
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NSData alloc] initWithData:self];
}
@end
