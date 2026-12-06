/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSURLResponse.h>
#include <string.h>
static NSString *headerKey(NSDictionary *d, NSString *name) {
    for (NSString *k in d)
        if ([k caseInsensitiveCompare:name] == NSOrderedSame)
            return k;
    return nil;
}
static BOOL validToken(NSString *s) {
    if (![s isKindOfClass:NSString.class] || !s.length)
        return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c <= 32 || c >= 127 || strchr("()<>@,;:\\\"/[]?={}", c))
            return NO;
    }
    return YES;
}
static void storeHeader(NSMutableDictionary *fields, NSString *field, NSString *value,
                        BOOL append) {
    if (!validToken(field))
        mineRaise(NSInvalidArgumentException, @"Invalid HTTP field name");
    if (value) {
        if (![value isKindOfClass:NSString.class])
            mineRaise(NSInvalidArgumentException, @"Invalid HTTP field value");
        for (NSUInteger i = 0; i < value.length; i++) {
            unichar c = [value characterAtIndex:i];
            if ((c < 32 && c != '\t') || c == 127)
                mineRaise(NSInvalidArgumentException, @"Control character in HTTP header");
        }
    }
    NSString *key = headerKey(fields, field) ?: field, *prior = fields[key];
    if (!value)
        [fields removeObjectForKey:key];
    else
        [fields setObject:append && prior ? [prior stringByAppendingFormat:@", %@", value]
                                          : [[value copy] autorelease]
                   forKey:key];
}
@interface NSURLRequest () {
  @protected
    NSURL *_URL, *_mainDocumentURL;
    NSString *_HTTPMethod;
    NSData *_HTTPBody;
    NSMutableDictionary *_headers;
    NSTimeInterval _timeoutInterval;
    NSURLRequestCachePolicy _cachePolicy;
    NSURLRequestNetworkServiceType _networkServiceType;
    BOOL _HTTPShouldHandleCookies;
    BOOL _HTTPShouldUsePipelining, _allowsCellularAccess;
}
@end
@implementation NSURLRequest
@synthesize URL = _URL, mainDocumentURL = _mainDocumentURL, HTTPMethod = _HTTPMethod,
            HTTPBody = _HTTPBody, timeoutInterval = _timeoutInterval, cachePolicy = _cachePolicy,
            networkServiceType = _networkServiceType,
            HTTPShouldHandleCookies = _HTTPShouldHandleCookies,
            HTTPShouldUsePipelining = _HTTPShouldUsePipelining, allowsCellularAccess = _allowsCellularAccess;
+ (instancetype)requestWithURL:(NSURL *)u {
    return [[[self alloc] initWithURL:u] autorelease];
}
+ (instancetype)requestWithURL:(NSURL *)u
                   cachePolicy:(NSURLRequestCachePolicy)p
               timeoutInterval:(NSTimeInterval)t {
    return [[[self alloc] initWithURL:u cachePolicy:p timeoutInterval:t] autorelease];
}
- (instancetype)initWithURL:(NSURL *)u {
    return [self initWithURL:u cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:60];
}
- (instancetype)initWithURL:(NSURL *)u cachePolicy:(NSURLRequestCachePolicy)p timeoutInterval:(NSTimeInterval)t {
    if ((self = [super init])) {
        _URL = [u copy];
        _HTTPMethod = [@"GET" copy];
        _cachePolicy = p;
        _timeoutInterval = t;
        _HTTPShouldHandleCookies = YES;
        _allowsCellularAccess = YES;
        _headers = [NSMutableDictionary new];
    }
    return self;
}
- (NSDictionary *)allHTTPHeaderFields {
    return [[_headers copy] autorelease];
}
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    NSString *key = headerKey(_headers, field);
    return key ? _headers[key] : nil;
}
- (BOOL)isEqual:(id)object {
    if (object == self)
        return YES;
    if (![object isKindOfClass:NSURLRequest.class])
        return NO;
    NSURLRequest *other = object;
    return (_URL == other.URL || [_URL isEqual:other.URL]) &&
           (_mainDocumentURL == other.mainDocumentURL || [_mainDocumentURL isEqual:other.mainDocumentURL]) &&
           (_HTTPMethod == other.HTTPMethod || [_HTTPMethod isEqual:other.HTTPMethod]) &&
           _cachePolicy == other.cachePolicy && _HTTPShouldHandleCookies == other.HTTPShouldHandleCookies;
}
- (NSUInteger)hash {
    NSUInteger hash = _URL.hash;
    hash = hash * 31 + _mainDocumentURL.hash;
    hash = hash * 31 + _HTTPMethod.hash;
    hash = hash * 31 + _cachePolicy;
    return hash * 31 + _HTTPShouldHandleCookies;
}
- (id)mineCopy:(Class)cls {
    NSURLRequest *copy = [[cls alloc] initWithURL:_URL
                                      cachePolicy:_cachePolicy
                                  timeoutInterval:_timeoutInterval];
    [copy->_HTTPMethod release];
    copy->_HTTPMethod = [_HTTPMethod copy];
    copy->_HTTPBody = [_HTTPBody copy];
    copy->_mainDocumentURL = [_mainDocumentURL copy];
    copy->_HTTPShouldHandleCookies = _HTTPShouldHandleCookies;
    copy->_HTTPShouldUsePipelining = _HTTPShouldUsePipelining;
    copy->_allowsCellularAccess = _allowsCellularAccess;
    copy->_networkServiceType = _networkServiceType;
    [copy->_headers setDictionary:_headers];
    return copy;
}
- (id)copyWithZone:(NSZone *)z {
    return [self retain];
}
- (id)mutableCopyWithZone:(NSZone *)z {
    return [self mineCopy:NSMutableURLRequest.class];
}
- (void)dealloc {
    [_URL release];
    [_mainDocumentURL release];
    [_HTTPMethod release];
    [_HTTPBody release];
    [_headers release];
    [super dealloc];
}
@end
@implementation NSMutableURLRequest
@dynamic URL, mainDocumentURL, HTTPMethod, HTTPBody, allHTTPHeaderFields, timeoutInterval,
    cachePolicy, networkServiceType, HTTPShouldHandleCookies, HTTPShouldUsePipelining, allowsCellularAccess;
- (void)setURL:(NSURL *)u {
    NSURL *old = _URL;
    _URL = [u copy];
    [old release];
}
- (void)setMainDocumentURL:(NSURL *)u {
    NSURL *old = _mainDocumentURL;
    _mainDocumentURL = [u copy];
    [old release];
}
- (void)setHTTPMethod:(NSString *)m {
    if (!validToken(m))
        mineRaise(NSInvalidArgumentException, @"Invalid HTTP method");
    NSString *old = _HTTPMethod;
    _HTTPMethod = [m copy];
    [old release];
}
- (void)setHTTPBody:(NSData *)data {
    NSData *old = _HTTPBody;
    _HTTPBody = [data copy];
    [old release];
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)d {
    NSMutableDictionary *tmp = [NSMutableDictionary dictionary];
    for (NSString *k in d)
        storeHeader(tmp, k, d[k], NO);
    [_headers setDictionary:tmp];
}
- (void)setValue:(NSString *)s forHTTPHeaderField:(NSString *)f {
    storeHeader(_headers, f, s, NO);
}
- (void)addValue:(NSString *)s forHTTPHeaderField:(NSString *)f {
    storeHeader(_headers, f, s, YES);
}
- (void)setCachePolicy:(NSURLRequestCachePolicy)p {
    _cachePolicy = p;
}
- (void)setTimeoutInterval:(NSTimeInterval)t {
    _timeoutInterval = t;
}
- (void)setNetworkServiceType:(NSURLRequestNetworkServiceType)t {
    _networkServiceType = t;
}
- (void)setHTTPShouldHandleCookies:(BOOL)b {
    _HTTPShouldHandleCookies = b;
}
- (void)setHTTPShouldUsePipelining:(BOOL)enabled {
    _HTTPShouldUsePipelining = enabled;
}
- (void)setAllowsCellularAccess:(BOOL)allowed {
    _allowsCellularAccess = allowed;
}
- (id)copyWithZone:(NSZone *)z {
    return [self mineCopy:NSURLRequest.class];
}
@end
@implementation NSURLResponse
- (instancetype)initWithURL:(NSURL *)u
                   MIMEType:(NSString *)type
      expectedContentLength:(NSInteger)n
           textEncodingName:(NSString *)enc {
    if ((self = [super init])) {
        _URL = [u copy];
        _MIMEType = [type copy];
        _expectedContentLength = n;
        _textEncodingName = [enc copy];
    }
    return self;
}
- (NSString *)suggestedFilename {
    return self.URL.lastPathComponent.length ? self.URL.lastPathComponent
                                             : (self.URL.host.length ? self.URL.host : @"Unknown");
}
- (id)copyWithZone:(NSZone *)z {
    return [self retain];
}
- (void)dealloc {
    [_URL release];
    [_MIMEType release];
    [_textEncodingName release];
    [super dealloc];
}
@end
static NSString *trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static NSString *parameter(NSString *s, NSString *name) {
    NSArray *parts = [s componentsSeparatedByString:@";"];
    for (NSUInteger i = 1; i < parts.count; i++) {
        NSString *piece = trim(parts[i]);
        NSRange eq = [piece rangeOfString:@"=" options:NSLiteralSearch];
        if (eq.location == NSNotFound || [trim([piece substringToIndex:eq.location])
                                             caseInsensitiveCompare:name] != NSOrderedSame)
            continue;
        NSString *v = trim([piece substringFromIndex:eq.location + 1]);
        if (v.length >= 2 && [v hasPrefix:@"\""] && [v hasSuffix:@"\""])
            v = [v substringWithRange:NSMakeRange(1, v.length - 2)];
        return v;
    }
    return nil;
}
@implementation NSHTTPURLResponse
- (instancetype)initWithURL:(NSURL *)u
                 statusCode:(NSInteger)status
                HTTPVersion:(NSString *)v
               headerFields:(NSDictionary *)headers {
    NSString *typeKey = headerKey(headers, @"Content-Type"),
             *lengthKey = headerKey(headers, @"Content-Length"),
             *raw = typeKey ? headers[typeKey] : nil;
    NSString *mime =
        raw ? trim([[raw componentsSeparatedByString:@";"] firstObject]).lowercaseString : nil;
    if ((self = [super initWithURL:u
                          MIMEType:mime
             expectedContentLength:lengthKey ? [headers[lengthKey] longLongValue] : -1
                  textEncodingName:parameter(raw, @"charset")])) {
        _statusCode = status;
        _allHeaderFields = [(headers ?: @{}) copy];
    }
    return self;
}
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    NSString *key = headerKey(_allHeaderFields, field);
    return key ? _allHeaderFields[key] : nil;
}
- (NSString *)suggestedFilename {
    NSString *file = parameter([self valueForHTTPHeaderField:@"Content-Disposition"], @"filename")
                         .lastPathComponent;
    return file.length && ![file isEqual:@"."] && ![file isEqual:@".."] ? file
                                                                        : [super suggestedFilename];
}
+ (NSString *)localizedStringForStatusCode:(NSInteger)code {
    switch (code) {
    case 200:
        return @"no error";
    case 201:
        return @"created";
    case 204:
        return @"no content";
    case 301:
        return @"moved permanently";
    case 302:
        return @"found";
    case 304:
        return @"not modified";
    case 400:
        return @"bad request";
    case 401:
        return @"unauthorized";
    case 403:
        return @"forbidden";
    case 404:
        return @"not found";
    case 500:
        return @"internal server error";
    default:
        return [NSString stringWithFormat:@"HTTP %ld", (long)code];
    }
}
- (void)dealloc {
    [_allHeaderFields release];
    [super dealloc];
}
@end
