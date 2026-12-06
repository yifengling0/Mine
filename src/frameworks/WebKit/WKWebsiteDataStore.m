/* SPDX-License-Identifier: MIT */
#import "WKSessionTransport.h"
#import "WKWebsiteDataStoreInternal.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <string.h>

_Static_assert(sizeof(struct mine_web_cookie_record) == 32, "Cookie protocol record size");

static NSString *cookieField(const uint8_t **bytes, uint32_t length) {
    NSString *field = [[[NSString alloc] initWithBytes:*bytes length:length
                                             encoding:NSUTF8StringEncoding] autorelease];
    *bytes += length;
    return field;
}

static NSArray<NSHTTPCookie *> *decodeCookies(NSData *body, uint32_t count) {
    const uint8_t *bytes = body.bytes;
    NSUInteger remaining = body.length;
    if (count > remaining / sizeof(struct mine_web_cookie_record))
        return nil;
    NSMutableArray *cookies = [NSMutableArray arrayWithCapacity:count];
    for (uint32_t i = 0; i < count; ++i) {
        struct mine_web_cookie_record record;
        if (remaining < sizeof(record))
            return nil;
        memcpy(&record, bytes, sizeof(record));
        bytes += sizeof(record);
        remaining -= sizeof(record);
        uint64_t length = (uint64_t)record.name_length + record.value_length +
                          record.domain_length + record.path_length;
        if (length > remaining || record.reserved)
            return nil;
        NSString *name = cookieField(&bytes, record.name_length);
        NSString *value = cookieField(&bytes, record.value_length);
        NSString *domain = cookieField(&bytes, record.domain_length);
        NSString *path = cookieField(&bytes, record.path_length);
        remaining -= length;
        if (!name || !value || !domain || !path)
            continue;
        NSMutableDictionary *properties = [NSMutableDictionary dictionaryWithDictionary:@{
            NSHTTPCookieName: name, NSHTTPCookieValue: value, NSHTTPCookieDomain: domain,
            NSHTTPCookiePath: path, NSHTTPCookieSecure: @((record.flags & MINE_WEB_COOKIE_SECURE) != 0),
            @"HttpOnly": @((record.flags & MINE_WEB_COOKIE_HTTP_ONLY) != 0),
        }];
        if (record.flags & MINE_WEB_COOKIE_HAS_EXPIRY)
            properties[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:(double)record.expires_unix];
        NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:properties];
        if (cookie)
            [cookies addObject:cookie];
    }
    return remaining ? nil : [[cookies copy] autorelease];
}

static NSData *encodeCookieDeletion(NSHTTPCookie *cookie) {
    NSString *name = cookie.name, *value = cookie.value, *domain = cookie.domain, *path = cookie.path;
    const char *fields[] = {name.UTF8String, value.UTF8String, domain.UTF8String, path.UTF8String};
    size_t lengths[sizeof(fields) / sizeof(*fields)];
    size_t size = sizeof(struct mine_web_cookie_record);
    for (NSUInteger i = 0; i < sizeof(fields) / sizeof(*fields); ++i) {
        if (!fields[i])
            return nil;
        lengths[i] = strlen(fields[i]);
        if (lengths[i] > MINE_WEB_SESSION_MAX_BODY - size)
            return nil;
        size += lengths[i];
    }
    struct mine_web_cookie_record record = {
        .flags = (cookie.isSecure ? MINE_WEB_COOKIE_SECURE : 0) |
                 (cookie.isHTTPOnly ? MINE_WEB_COOKIE_HTTP_ONLY : 0),
        .name_length = (uint32_t)lengths[0], .value_length = (uint32_t)lengths[1],
        .domain_length = (uint32_t)lengths[2], .path_length = (uint32_t)lengths[3],
    };
    NSMutableData *body = [NSMutableData dataWithCapacity:size];
    [body appendBytes:&record length:sizeof(record)];
    for (NSUInteger i = 0; i < sizeof(fields) / sizeof(*fields); ++i)
        [body appendBytes:fields[i] length:lengths[i]];
    return body;
}

@interface WKHTTPCookieStore ()
- (void)mineCookiesChanged;
- (instancetype)mineInitWithDataDirectory:(NSString *)directory;
- (void)mineAttachCookieSession:(MineWKSession *)session;
- (void)mineDetachCookieSession:(MineWKSession *)session;
@end

@implementation WKHTTPCookieStore {
    NSString *_directory;
    NSHashTable<MineWKSession *> *_sessions;
    NSHashTable *_observers;
    __weak MineWKSession *_preferredSession;
    MineWKSession *_standaloneSession;
    NSUInteger _standaloneRequests;
}
- (instancetype)mineInitWithDataDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _directory = [directory copy];
        _observers = [[NSHashTable alloc] initWithOptions:NSHashTableWeakMemory | NSHashTableObjectPointerPersonality capacity:1];
        _sessions = [[NSHashTable alloc] initWithOptions:NSHashTableWeakMemory | NSHashTableObjectPointerPersonality
                                                capacity:1];
    }
    return self;
}
- (void)addObserver:(id<WKHTTPCookieStoreObserver>)observer {
    if (!observer) return;
    @synchronized(_observers) { [_observers addObject:observer]; }
}
- (void)removeObserver:(id<WKHTTPCookieStoreObserver>)observer {
    if (!observer) return;
    @synchronized(_observers) { [_observers removeObject:observer]; }
}
- (void)mineCookiesChanged {
    NSArray *observers;
    @synchronized(_observers) { observers = _observers.allObjects; }
    for (id observer in observers)
        if ([observer respondsToSelector:@selector(cookiesDidChangeInCookieStore:)])
            [observer cookiesDidChangeInCookieStore:self];
}
- (void)mineCloseStandaloneSession {
    MineWKSession *session = _standaloneSession;
    _standaloneSession = nil;
    [session invalidate];
    [session release];
}
- (void)mineAttachCookieSession:(MineWKSession *)session {
    [_sessions addObject:session];
    _preferredSession = session;
    if (!_standaloneRequests)
        [self mineCloseStandaloneSession];
}
- (void)mineDetachCookieSession:(MineWKSession *)session {
    if (_preferredSession == session)
        _preferredSession = nil;
    [_sessions removeObject:session];
}
- (MineWKSession *)mineCookieSession {
    MineWKSession *attached = _preferredSession ?: _sessions.anyObject;
    if (attached)
        return attached;
    if (!_standaloneSession) {
        __weak WKHTTPCookieStore *store = self;
        _standaloneSession = [[MineWKSession alloc] initWithWidth:1 height:1 dataDirectory:_directory
            options:MINE_WEB_COOKIE_STORE_ONLY eventHandler:^(struct mine_web_session_packet packet, NSData *body) {
                if (packet.operation == MineWKSessionDisconnected)
                    [store mineCloseStandaloneSession];
                else if (packet.operation == MINE_WEB_COOKIES_CHANGED)
                    [store mineCookiesChanged];
            }];
    }
    return _standaloneSession;
}
- (void)mineRequest:(uint32_t)operation body:(NSData *)body completion:(MineWKSessionReply)completion {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self mineRequest:operation body:body completion:completion]; });
        return;
    }
    MineWKSession *session = operation == MINE_WEB_DELETE_COOKIE && !body ? nil : [self mineCookieSession];
    BOOL standalone = session && session == _standaloneSession;
    uint32_t request = [session sendOperation:operation detail:0 body:body
        completion:^(uint32_t event, uint32_t detail, NSData *payload) {
            if (standalone && !--_standaloneRequests && _sessions.count)
                [self mineCloseStandaloneSession];
            completion(event, detail, payload);
        }];
    if (request) {
        if (standalone)
            ++_standaloneRequests;
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(MINE_WEB_RESULT, MINE_WEB_RESULT_ERROR, nil); });
    }
}
- (void)getAllCookies:(void (^)(NSArray<NSHTTPCookie *> *))completionHandler {
    if (!completionHandler)
        return;
    [self mineRequest:MINE_WEB_GET_ALL_COOKIES body:nil completion:^(uint32_t event, uint32_t count, NSData *body) {
        NSArray *cookies = event == MINE_WEB_COOKIES ? decodeCookies(body, count) : nil;
        completionHandler(cookies ?: @[]);
    }];
}
- (void)deleteCookie:(NSHTTPCookie *)cookie completionHandler:(void (^)(void))completionHandler {
    [self mineRequest:MINE_WEB_DELETE_COOKIE body:encodeCookieDeletion(cookie)
          completion:^(uint32_t event, uint32_t detail, NSData *body) {
              if (completionHandler)
                  completionHandler();
          }];
}
- (void)dealloc {
    [self mineCloseStandaloneSession];
    [_directory release];
    [_sessions release];
    [_observers release];
    [super dealloc];
}
@end

static NSString *defaultDataDirectory(void) {
    NSString *home = NSHomeDirectory();
    if (![home hasPrefix:@"/"])
        home = NSHomeDirectoryForUser(NSUserName());
    if (![home hasPrefix:@"/"])
        return nil;
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *app = bundle.bundleIdentifier ?: bundle.executablePath.lastPathComponent;
    NSString *folder = [@"app-" stringByAppendingString:app.lastPathComponent ?: @"Mine"];
    NSString *base = [home stringByAppendingPathComponent:@"Library/WebKit"];
    return [[base stringByAppendingPathComponent:folder] stringByAppendingPathComponent:@"WebsiteData"];
}

@implementation WKWebsiteDataStore {
    NSString *_dataDirectory;
}
static NSDictionary *websiteDataTypes(void) {
    static NSDictionary *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = [@{
            WKWebsiteDataTypeMemoryCache: @(MINE_WEB_DATA_MEMORY_CACHE),
            WKWebsiteDataTypeDiskCache: @(MINE_WEB_DATA_DISK_CACHE),
            WKWebsiteDataTypeOfflineWebApplicationCache: @(MINE_WEB_DATA_OFFLINE_APPLICATION_CACHE),
            WKWebsiteDataTypeSessionStorage: @(MINE_WEB_DATA_SESSION_STORAGE),
            WKWebsiteDataTypeLocalStorage: @(MINE_WEB_DATA_LOCAL_STORAGE),
            WKWebsiteDataTypeWebSQLDatabases: @(MINE_WEB_DATA_WEBSQL_DATABASES),
            WKWebsiteDataTypeIndexedDBDatabases: @(MINE_WEB_DATA_INDEXEDDB_DATABASES),
            WKWebsiteDataTypeCookies: @(MINE_WEB_DATA_COOKIES),
            WKWebsiteDataTypeServiceWorkerRegistrations: @(MINE_WEB_DATA_SERVICE_WORKER_REGISTRATIONS),
            WKWebsiteDataTypeFetchCache: @(MINE_WEB_DATA_DOM_CACHE),
        } retain];
    });
    return types;
}
+ (NSSet<NSString *> *)allWebsiteDataTypes {
    return [NSSet setWithArray:[websiteDataTypes() allKeys]];
}
- (void)removeDataOfTypes:(NSSet<NSString *> *)types modifiedSince:(NSDate *)date completionHandler:(void (^)(void))handler {
    struct mine_web_clear_data record = { .since_unix = date.timeIntervalSince1970 };
    NSDictionary *mapping = websiteDataTypes();
    for (NSString *type in types)
        record.types |= [[mapping objectForKey:type] unsignedIntValue];
    NSData *body = [NSData dataWithBytes:&record length:sizeof(record)];
    [_httpCookieStore mineRequest:MINE_WEB_CLEAR_DATA body:body completion:^(uint32_t event, uint32_t detail, NSData *reply) {
        if (handler) handler();
    }];
}
+ (WKWebsiteDataStore *)defaultDataStore {
    static WKWebsiteDataStore *store;
    @synchronized([WKWebsiteDataStore class]) {
        if (!store) {
            NSString *directory = defaultDataDirectory();
            if (directory)
                store = [[WKWebsiteDataStore alloc] mineInitWithDataDirectory:directory];
        }
    }
    return store;
}
+ (WKWebsiteDataStore *)nonPersistentDataStore {
    return [[[WKWebsiteDataStore alloc] mineInitWithDataDirectory:nil] autorelease];
}
+ (WKWebsiteDataStore *)dataStoreForIdentifier:(NSUUID *)identifier {
    if (![identifier isKindOfClass:NSUUID.class])
        [NSException raise:NSInvalidArgumentException format:@"A website data store requires a UUID"];
    unsigned char bytes[16];
    [identifier getUUIDBytes:bytes];
    NSUUID *key = [[[NSUUID alloc] initWithUUIDBytes:bytes] autorelease];
    static NSMapTable *stores;
    @synchronized([WKWebsiteDataStore class]) {
        if (!stores) stores = [[NSMapTable strongToWeakObjectsMapTable] retain];
        WKWebsiteDataStore *store = [stores objectForKey:key];
        if (!store) {
            NSString *root = [[defaultDataDirectory() stringByDeletingLastPathComponent]
                              stringByAppendingPathComponent:@"Profiles"];
            if (!root) return nil;
            store = [[[WKWebsiteDataStore alloc] mineInitWithDataDirectory:
                      [root stringByAppendingPathComponent:key.UUIDString]] autorelease];
            store->_identifier = [key copy];
            [stores setObject:store forKey:key];
        }
        return [[store retain] autorelease];
    }
}
- (instancetype)mineInitWithDataDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _dataDirectory = [directory copy];
        _httpCookieStore = [[WKHTTPCookieStore alloc] mineInitWithDataDirectory:directory];
    }
    return self;
}
- (BOOL)isPersistent {
    return _dataDirectory != nil;
}
- (NSString *)mineDataDirectory {
    return _dataDirectory;
}
- (void)mineCookiesChanged { [_httpCookieStore mineCookiesChanged]; }
- (void)mineAttachCookieSession:(MineWKSession *)session {
    [_httpCookieStore mineAttachCookieSession:session];
}
- (void)mineDetachCookieSession:(MineWKSession *)session {
    [_httpCookieStore mineDetachCookieSession:session];
}
- (void)dealloc {
    [_dataDirectory release];
    [_identifier release];
    [_httpCookieStore release];
    [super dealloc];
}
@end
