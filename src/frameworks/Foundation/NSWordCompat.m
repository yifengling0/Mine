/* SPDX-License-Identifier: MIT -- Foundation compatibility additions for Office 16.55. */
#import <Foundation/Foundation.h>
#include <errno.h>

NSString *const NSFailedAuthenticationException = @"NSFailedAuthenticationException";
NSString *const NSObjectInaccessibleException = @"NSObjectInaccessibleException";
NSString *const NSPortReceiveException = @"NSPortReceiveException";
NSString *const NSPortSendException = @"NSPortSendException";
NSString *const NSStringEncodingDetectionSuggestedEncodingsKey = @"NSStringEncodingDetectionSuggestedEncodingsKey";
NSString *const NSThreadWillExitNotification = @"NSThreadWillExitNotification";

NSString *const NSURLAuthenticationMethodDefault = @"NSURLAuthenticationMethodDefault";
NSString *const NSURLAuthenticationMethodHTTPBasic = @"NSURLAuthenticationMethodHTTPBasic";
NSString *const NSURLAuthenticationMethodHTTPDigest = @"NSURLAuthenticationMethodHTTPDigest";
NSString *const NSURLAuthenticationMethodHTMLForm = @"NSURLAuthenticationMethodHTMLForm";
NSString *const NSURLAuthenticationMethodNTLM = @"NSURLAuthenticationMethodNTLM";
NSString *const NSURLAuthenticationMethodNegotiate = @"NSURLAuthenticationMethodNegotiate";
NSString *const NSURLAuthenticationMethodClientCertificate = @"NSURLAuthenticationMethodClientCertificate";
NSString *const NSURLAuthenticationMethodServerTrust = @"NSURLAuthenticationMethodServerTrust";
NSString *const NSURLFileScheme = @"file";

@interface NSPointerFunctions : NSObject <NSCopying> {
    NSUInteger _options;
}
+ (instancetype)pointerFunctionsWithOptions:(NSUInteger)options;
- (instancetype)initWithOptions:(NSUInteger)options;
@end

@implementation NSPointerFunctions
+ (instancetype)pointerFunctionsWithOptions:(NSUInteger)options {
    return [[[self alloc] initWithOptions:options] autorelease];
}
- (instancetype)initWithOptions:(NSUInteger)options {
    if ((self = [super init])) _options = options;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithOptions:_options];
}
@end

@interface NSURLProtectionSpace : NSObject <NSCopying> {
    NSString *_host;
    NSInteger _port;
    NSString *_protocol;
    NSString *_realm;
    NSString *_authenticationMethod;
    BOOL _isProxy;
    NSString *_proxyType;
}
- (instancetype)initWithHost:(NSString *)host port:(NSInteger)port protocol:(NSString *)protocol realm:(NSString *)realm authenticationMethod:(NSString *)authenticationMethod;
- (instancetype)initWithProxyHost:(NSString *)host port:(NSInteger)port type:(NSString *)type realm:(NSString *)realm authenticationMethod:(NSString *)authenticationMethod;
- (NSString *)host;
- (NSInteger)port;
- (NSString *)protocol;
- (NSString *)realm;
- (NSString *)authenticationMethod;
- (BOOL)isProxy;
- (NSString *)proxyType;
- (BOOL)receivesCredentialSecurely;
- (void *)serverTrust;
@end

@implementation NSURLProtectionSpace
- (instancetype)initWithHost:(NSString *)host port:(NSInteger)port protocol:(NSString *)protocol realm:(NSString *)realm authenticationMethod:(NSString *)authenticationMethod {
    if ((self = [super init])) {
        _host = [host copy]; _port = port; _protocol = [protocol copy];
        _realm = [realm copy];
        _authenticationMethod = [authenticationMethod ?: NSURLAuthenticationMethodDefault copy];
    }
    return self;
}
- (instancetype)initWithProxyHost:(NSString *)host port:(NSInteger)port type:(NSString *)type realm:(NSString *)realm authenticationMethod:(NSString *)authenticationMethod {
    if ((self = [self initWithHost:host port:port protocol:type realm:realm authenticationMethod:authenticationMethod])) {
        _isProxy = YES; _proxyType = [type copy];
    }
    return self;
}
- (void)dealloc {
    [_host release]; [_protocol release]; [_realm release];
    [_authenticationMethod release]; [_proxyType release];
    [super dealloc];
}
- (NSString *)host { return _host; }
- (NSInteger)port { return _port; }
- (NSString *)protocol { return _protocol; }
- (NSString *)realm { return _realm; }
- (NSString *)authenticationMethod { return _authenticationMethod; }
- (BOOL)isProxy { return _isProxy; }
- (NSString *)proxyType { return _proxyType; }
- (BOOL)receivesCredentialSecurely { return [_protocol isEqualToString:@"https"]; }
- (void *)serverTrust { return NULL; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@interface NSURLCredential : NSObject <NSCopying> {
    NSString *_user;
    NSString *_password;
    NSUInteger _persistence;
    void *_identity;
    NSArray *_certificates;
}
+ (NSURLCredential *)credentialWithUser:(NSString *)user password:(NSString *)password persistence:(NSUInteger)persistence;
+ (NSURLCredential *)credentialForTrust:(void *)trust;
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password persistence:(NSUInteger)persistence;
- (NSString *)user;
- (NSString *)password;
- (BOOL)hasPassword;
- (NSUInteger)persistence;
- (NSArray *)certificates;
@end

@implementation NSURLCredential
+ (NSURLCredential *)credentialWithUser:(NSString *)user password:(NSString *)password persistence:(NSUInteger)persistence {
    return [[[self alloc] initWithUser:user password:password persistence:persistence] autorelease];
}
+ (NSURLCredential *)credentialForTrust:(void *)trust {
    (void)trust;
    return [[[self alloc] init] autorelease];
}
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password persistence:(NSUInteger)persistence {
    if ((self = [super init])) {
        _user = [user copy]; _password = [password copy]; _persistence = persistence;
    }
    return self;
}
- (void)dealloc { [_user release]; [_password release]; [_certificates release]; [super dealloc]; }
- (NSString *)user { return _user; }
- (NSString *)password { return _password; }
- (BOOL)hasPassword { return _password != nil; }
- (NSUInteger)persistence { return _persistence; }
- (NSArray *)certificates { return _certificates; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@interface NSURLCredentialStorage : NSObject {
    NSMutableDictionary *_store;
}
+ (NSURLCredentialStorage *)sharedCredentialStorage;
- (NSDictionary *)allCredentials;
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space;
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space;
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
@end

@implementation NSURLCredentialStorage
+ (NSURLCredentialStorage *)sharedCredentialStorage {
    static NSURLCredentialStorage *shared = nil;
    @synchronized(self) { if (!shared) shared = [[self alloc] init]; }
    return shared;
}
- (instancetype)init {
    if ((self = [super init])) _store = [[NSMutableDictionary alloc] init];
    return self;
}
- (void)dealloc { [_store release]; [super dealloc]; }
- (NSDictionary *)allCredentials { @synchronized(self) { return [[_store copy] autorelease]; } }
- (NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space {
    if (!space) return @{};
    @synchronized(self) { return _store[space] ?: @{}; }
}
- (NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space {
    NSDictionary *d = [self credentialsForProtectionSpace:space];
    return [[d allValues] firstObject];
}
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space {
    if (!credential || !space) return;
    @synchronized(self) {
        NSMutableDictionary *d = _store[space];
        if (!d) { d = [NSMutableDictionary dictionary]; _store[space] = d; }
        d[credential.user ?: @""] = credential;
    }
}
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space {
    [self setCredential:credential forProtectionSpace:space];
}
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space {
    if (!credential || !space) return;
    @synchronized(self) { [_store[space] removeObjectForKey:credential.user ?: @""]; }
}
@end

@interface NSURLAuthenticationChallenge : NSObject {
    NSURLProtectionSpace *_space;
    NSURLCredential *_proposedCredential;
    NSInteger _previousFailureCount;
    NSURLResponse *_failureResponse;
    NSError *_error;
    id _sender;
}
- (NSURLProtectionSpace *)protectionSpace;
- (NSURLCredential *)proposedCredential;
- (NSInteger)previousFailureCount;
- (NSURLResponse *)failureResponse;
- (NSError *)error;
- (id)sender;
@end

@implementation NSURLAuthenticationChallenge
- (void)dealloc {
    [_space release]; [_proposedCredential release]; [_failureResponse release];
    [_error release]; [_sender release]; [super dealloc];
}
- (NSURLProtectionSpace *)protectionSpace { return _space; }
- (NSURLCredential *)proposedCredential { return _proposedCredential; }
- (NSInteger)previousFailureCount { return _previousFailureCount; }
- (NSURLResponse *)failureResponse { return _failureResponse; }
- (NSError *)error { return _error; }
- (id)sender { return _sender; }
@end

@interface NSCachedURLResponse : NSObject <NSCopying> {
    NSURLResponse *_response;
    NSData *_data;
    NSDictionary *_userInfo;
    NSUInteger _storagePolicy;
}
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data;
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data userInfo:(NSDictionary *)userInfo storagePolicy:(NSUInteger)storagePolicy;
- (NSURLResponse *)response;
- (NSData *)data;
- (NSDictionary *)userInfo;
- (NSUInteger)storagePolicy;
@end

@implementation NSCachedURLResponse
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data {
    return [self initWithResponse:response data:data userInfo:nil storagePolicy:0];
}
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data userInfo:(NSDictionary *)userInfo storagePolicy:(NSUInteger)storagePolicy {
    if ((self = [super init])) {
        _response = [response retain]; _data = [data copy]; _userInfo = [userInfo copy]; _storagePolicy = storagePolicy;
    }
    return self;
}
- (void)dealloc { [_response release]; [_data release]; [_userInfo release]; [super dealloc]; }
- (NSURLResponse *)response { return _response; }
- (NSData *)data { return _data; }
- (NSDictionary *)userInfo { return _userInfo; }
- (NSUInteger)storagePolicy { return _storagePolicy; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@interface NSURLCache : NSObject {
    NSUInteger _memoryCapacity;
    NSUInteger _diskCapacity;
    NSMutableDictionary *_cache;
}
+ (NSURLCache *)sharedURLCache;
+ (void)setSharedURLCache:(NSURLCache *)cache;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memoryCapacity diskCapacity:(NSUInteger)diskCapacity diskPath:(NSString *)path;
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request;
- (void)storeCachedResponse:(NSCachedURLResponse *)cachedResponse forRequest:(NSURLRequest *)request;
- (void)removeCachedResponseForRequest:(NSURLRequest *)request;
- (void)removeAllCachedResponses;
- (NSUInteger)memoryCapacity;
- (NSUInteger)diskCapacity;
- (void)setMemoryCapacity:(NSUInteger)memoryCapacity;
- (void)setDiskCapacity:(NSUInteger)diskCapacity;
- (NSUInteger)currentMemoryUsage;
- (NSUInteger)currentDiskUsage;
@end

static NSURLCache *gSharedURLCache = nil;

@implementation NSURLCache
+ (NSURLCache *)sharedURLCache {
    @synchronized(self) {
        if (!gSharedURLCache) gSharedURLCache = [[NSURLCache alloc] initWithMemoryCapacity:4*1024*1024 diskCapacity:20*1024*1024 diskPath:nil];
        return gSharedURLCache;
    }
}
+ (void)setSharedURLCache:(NSURLCache *)cache {
    @synchronized(self) {
        if (gSharedURLCache != cache) { [gSharedURLCache release]; gSharedURLCache = [cache retain]; }
    }
}
- (instancetype)initWithMemoryCapacity:(NSUInteger)memoryCapacity diskCapacity:(NSUInteger)diskCapacity diskPath:(NSString *)path {
    (void)path;
    if ((self = [super init])) {
        _memoryCapacity = memoryCapacity; _diskCapacity = diskCapacity;
        _cache = [[NSMutableDictionary alloc] init];
    }
    return self;
}
- (void)dealloc { [_cache release]; [super dealloc]; }
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request {
    NSString *k = request.URL.absoluteString;
    if (!k) return nil;
    @synchronized(self) { return [[_cache[k] retain] autorelease]; }
}
- (void)storeCachedResponse:(NSCachedURLResponse *)cachedResponse forRequest:(NSURLRequest *)request {
    NSString *k = request.URL.absoluteString;
    if (!k || !cachedResponse || !_memoryCapacity) return;
    @synchronized(self) { _cache[k] = cachedResponse; }
}
- (void)removeCachedResponseForRequest:(NSURLRequest *)request {
    NSString *k = request.URL.absoluteString;
    if (!k) return;
    @synchronized(self) { [_cache removeObjectForKey:k]; }
}
- (void)removeAllCachedResponses { @synchronized(self) { [_cache removeAllObjects]; } }
- (NSUInteger)memoryCapacity { return _memoryCapacity; }
- (NSUInteger)diskCapacity { return _diskCapacity; }
- (void)setMemoryCapacity:(NSUInteger)memoryCapacity { _memoryCapacity = memoryCapacity; }
- (void)setDiskCapacity:(NSUInteger)diskCapacity { _diskCapacity = diskCapacity; }
- (NSUInteger)currentMemoryUsage { return 0; }
- (NSUInteger)currentDiskUsage { return 0; }
@end

@interface NSURLProtocol : NSObject {
    NSURLRequest *_request;
    NSCachedURLResponse *_cachedResponse;
    id _client;
}
+ (BOOL)registerClass:(Class)protocolClass;
+ (void)unregisterClass:(Class)protocolClass;
+ (BOOL)canInitWithRequest:(NSURLRequest *)request;
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request;
+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request;
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request;
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request;
- (instancetype)initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)cachedResponse client:(id)client;
- (void)startLoading;
- (void)stopLoading;
@end

@implementation NSURLProtocol
+ (BOOL)registerClass:(Class)protocolClass { (void)protocolClass; return YES; }
+ (void)unregisterClass:(Class)protocolClass { (void)protocolClass; }
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { (void)request; return NO; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request { (void)key; (void)request; return nil; }
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request { (void)value; (void)key; (void)request; }
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request { (void)key; (void)request; }
- (instancetype)initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)cachedResponse client:(id)client {
    if ((self = [super init])) {
        _request = [request retain]; _cachedResponse = [cachedResponse retain]; _client = [client retain];
    }
    return self;
}
- (void)dealloc { [_request release]; [_cachedResponse release]; [_client release]; [super dealloc]; }
- (void)startLoading {}
- (void)stopLoading {}
@end

@interface NSUserAppleScriptTask : NSObject {
    NSURL *_url;
}
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (void)executeWithAppleEvent:(NSAppleEventDescriptor *)event completionHandler:(void (^)(NSAppleEventDescriptor *result, NSError *error))handler;
@end

@implementation NSUserAppleScriptTask
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
    if ((self = [super init])) {
        _url = [url copy];
        (void)error;
    }
    return self;
}
- (void)dealloc { [_url release]; [super dealloc]; }
- (void)executeWithAppleEvent:(NSAppleEventDescriptor *)event completionHandler:(void (^)(NSAppleEventDescriptor *, NSError *))handler {
    (void)event;
    if (handler) handler(nil, [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOTSUP userInfo:nil]);
}
@end

@interface NSDateComponentsFormatter : NSFormatter {
    NSInteger _unitsStyle;
    NSCalendarUnit _allowedUnits;
    NSUInteger _zeroFormattingBehavior;
    NSCalendar *_calendar;
    BOOL _allowsFractionalUnits;
    NSInteger _maximumUnitCount;
    BOOL _collapsesLargestUnit;
    BOOL _includesApproximationPhrase;
    BOOL _includesTimeRemainingPhrase;
    NSInteger _formattingContext;
    NSDate *_referenceDate;
}
@property NSInteger unitsStyle;
@property NSCalendarUnit allowedUnits;
@property NSUInteger zeroFormattingBehavior;
@property (copy) NSCalendar *calendar;
@property BOOL allowsFractionalUnits;
@property NSInteger maximumUnitCount;
@property BOOL collapsesLargestUnit;
@property BOOL includesApproximationPhrase;
@property BOOL includesTimeRemainingPhrase;
@property NSInteger formattingContext;
@property (copy) NSDate *referenceDate;
- (NSString *)stringFromTimeInterval:(NSTimeInterval)ti;
- (NSString *)stringFromDateComponents:(NSDateComponents *)components;
- (NSString *)stringFromDate:(NSDate *)startDate toDate:(NSDate *)endDate;
+ (NSString *)localizedStringFromDateComponents:(NSDateComponents *)components unitsStyle:(NSInteger)unitsStyle;
@end

@implementation NSDateComponentsFormatter
@synthesize unitsStyle = _unitsStyle, allowedUnits = _allowedUnits,
            zeroFormattingBehavior = _zeroFormattingBehavior, calendar = _calendar,
            allowsFractionalUnits = _allowsFractionalUnits, maximumUnitCount = _maximumUnitCount,
            collapsesLargestUnit = _collapsesLargestUnit,
            includesApproximationPhrase = _includesApproximationPhrase,
            includesTimeRemainingPhrase = _includesTimeRemainingPhrase,
            formattingContext = _formattingContext, referenceDate = _referenceDate;
- (NSString *)stringFromTimeInterval:(NSTimeInterval)ti {
    long long total = (long long)(ti < 0 ? -ti : ti);
    long long hrs = total / 3600;
    long long mins = (total % 3600) / 60;
    long long secs = total % 60;
    if (hrs > 0) return [NSString stringWithFormat:@"%lld:%02lld:%02lld", hrs, mins, secs];
    return [NSString stringWithFormat:@"%lld:%02lld", mins, secs];
}
- (NSString *)stringFromDateComponents:(NSDateComponents *)c {
    if (!c) return @"0:00";
    NSTimeInterval ti = 0;
    if (c.hour != NSDateComponentUndefined) ti += c.hour * 3600.0;
    if (c.minute != NSDateComponentUndefined) ti += c.minute * 60.0;
    if (c.second != NSDateComponentUndefined) ti += c.second;
    return [self stringFromTimeInterval:ti];
}
- (NSString *)stringFromDate:(NSDate *)startDate toDate:(NSDate *)endDate {
    if (!startDate || !endDate) return nil;
    return [self stringFromTimeInterval:[endDate timeIntervalSinceDate:startDate]];
}
+ (NSString *)localizedStringFromDateComponents:(NSDateComponents *)components unitsStyle:(NSInteger)unitsStyle {
    NSDateComponentsFormatter *f = [[[self alloc] init] autorelease];
    f.unitsStyle = unitsStyle;
    return [f stringFromDateComponents:components];
}
- (NSString *)stringForObjectValue:(id)obj {
    if ([obj isKindOfClass:NSDateComponents.class]) return [self stringFromDateComponents:obj];
    if ([obj isKindOfClass:NSNumber.class]) return [self stringFromTimeInterval:[obj doubleValue]];
    return nil;
}
- (void)dealloc { [_calendar release]; [_referenceDate release]; [super dealloc]; }
@end
