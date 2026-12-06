/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineURLTransfer.h"
#import "MineSuffixRules.hpp"
#import <Foundation/Foundation.h>
#import <Foundation/MineValueShims.h>
#import <Foundation/NSHTTPCookieStorage.h>
#include <algorithm>
#include <charconv>
#include <iterator>
#include <string>
#include <unicode/uidna.h>
#include <vector>
#define COOKIE_KEY(k, v) NSHTTPCookiePropertyKey const NSHTTPCookie##k = @v
COOKIE_KEY(Name, "Name");
COOKIE_KEY(Value, "Value");
COOKIE_KEY(OriginURL, "OriginURL");
COOKIE_KEY(Version, "Version");
COOKIE_KEY(Domain, "Domain");
COOKIE_KEY(Path, "Path");
COOKIE_KEY(Secure, "Secure");
COOKIE_KEY(Expires, "Expires");
COOKIE_KEY(Comment, "Comment");
COOKIE_KEY(CommentURL, "CommentURL");
COOKIE_KEY(Discard, "Discard");
COOKIE_KEY(MaximumAge, "Max-Age");
COOKIE_KEY(Port, "Port");
#undef COOKIE_KEY
NSNotificationName const NSHTTPCookieManagerCookiesChangedNotification =
                             @"NSHTTPCookieManagerCookiesChangedNotification",
                         NSHTTPCookieManagerAcceptPolicyChangedNotification =
                             @"NSHTTPCookieManagerAcceptPolicyChangedNotification";
namespace {
NSString *trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
bool token(NSString *s) {
    if (!s.length)
        return false;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c <= 32 || c >= 127 || strchr("()<>@,;:\\\"/[]?={}", c))
            return false;
    }
    return true;
}
bool clean(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 32 || c == 127 || c == ';')
            return false;
    }
    return true;
}
NSString *convertHost(NSString *s, bool ascii) {
    s = s.lowercaseString;
    if (!s.length)
        return nil;
    if ([s hasPrefix:@"["] && [s hasSuffix:@"]"])
        return s;
    const char *p = s.UTF8String;
    if (!p)
        return nil;
    UErrorCode e = U_ZERO_ERROR;
    UIDNA *id = uidna_openUTS46(ascii ? UIDNA_NONTRANSITIONAL_TO_ASCII : UIDNA_NONTRANSITIONAL_TO_UNICODE, &e);
    if (!id)
        return nil;
    UIDNAInfo info = UIDNA_INFO_INITIALIZER;
    std::vector<char> out(strlen(p) * 4 + 32);
    auto convert = ascii ? uidna_nameToASCII_UTF8 : uidna_nameToUnicodeUTF8;
    int n = convert(id, p, -1, out.data(), out.size(), &info, &e);
    uidna_close(id);
    return U_SUCCESS(e) && !info.errors
               ? [[[NSString alloc] initWithBytes:out.data() length:n
                                         encoding:NSUTF8StringEncoding] autorelease]
               : nil;
}
NSString *canonical(NSString *host) {
    return convertHost(host, false);
}
bool rule(std::string_view s) {
    return std::binary_search(std::begin(mine::cookies::suffixRules),
                              std::end(mine::cookies::suffixRules), s);
}
NSUInteger suffixLength(NSArray *labels) {
    NSUInteger best = 1;
    std::string suffix;
    for (NSUInteger i = labels.count; i > 0; i--) {
        std::string label = [(NSString *)labels[i - 1] UTF8String];
        suffix = label + (suffix.empty() ? "" : "." + suffix);
        NSUInteger n = labels.count - i + 1;
        if (rule("!" + suffix))
            return n - 1;
        if (rule(suffix))
            best = std::max(best, n);
        if (i > 1 && rule("*." + suffix))
            best = std::max(best, n + 1);
    }
    return best;
}
bool ip(NSString *host) {
    const char *p = host.UTF8String;
    if (!p)
        return false;
    if (strchr(p, ':'))
        return true;
    return strspn(p, "0123456789.") == strlen(p);
}
NSString *site(NSString *host) {
    if (!host || ip(host))
        return host;
    NSArray *labels = [host componentsSeparatedByString:@"."];
    NSUInteger suffix = suffixLength(labels);
    return labels.count <= suffix
               ? host
               : [[labels subarrayWithRange:NSMakeRange(labels.count - suffix - 1, suffix + 1)]
                     componentsJoinedByString:@"."];
}
bool domainMatch(NSString *host, NSString *domain, bool hostOnly) {
    return [host isEqual:domain] ||
           (!hostOnly && !ip(host) && [host hasSuffix:[@"." stringByAppendingString:domain]]);
}
NSString *requestPath(NSURL *u) {
    NSString *p =
        [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:YES].percentEncodedPath;
    return p.length ? p : @"/";
}
NSString *defaultPath(NSURL *u) {
    NSString *p = requestPath(u);
    NSRange slash = [p rangeOfString:@"/" options:(NSStringCompareOptions)(NSLiteralSearch | NSBackwardsSearch)];
    return ![p hasPrefix:@"/"] || slash.location == 0 || slash.location == NSNotFound
               ? @"/"
               : [p substringToIndex:slash.location];
}
bool pathMatch(NSString *path, NSString *match) {
    return [path isEqual:match] ||
           ([path hasPrefix:match] &&
            ([match hasSuffix:@"/"] ||
             (path.length > match.length && [path characterAtIndex:match.length] == '/')));
}
NSDate *cookieDate(NSString *s) {
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    for (NSString *pattern in @[
             @"EEE, dd MMM yyyy HH:mm:ss zzz", @"EEEE, dd-MMM-yy HH:mm:ss zzz",
             @"EEE MMM d HH:mm:ss yyyy"
         ]) {
        f.dateFormat = pattern;
        NSDate *d = [f dateFromString:s];
        if (d)
            return d;
    }
    return nil;
}
NSArray *headerCookies(NSString *s) {
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        if ([s characterAtIndex:i] != ',')
            continue;
        NSUInteger j = i + 1;
        while (j < s.length && [s characterAtIndex:j] == ' ')
            j++;
        NSUInteger begin = j;
        while (j < s.length) {
            unichar c = [s characterAtIndex:j];
            if (c == '=' || c == ',' || c == ';' || c == ' ')
                break;
            j++;
        }
        if (j > begin && j < s.length && [s characterAtIndex:j] == '=') {
            [parts addObject:[s substringWithRange:NSMakeRange(start, i - start)]];
            start = i + 1;
        }
    }
    [parts addObject:[s substringFromIndex:start]];
    return parts;
}
} // namespace

NSUInteger MineURLPublicSuffixLabelCount(NSString *host) {
    NSString *domain = canonical(host);
    if (!domain || ip(domain)) return 0;
    if ([domain hasSuffix:@"."]) domain = [domain substringToIndex:domain.length - 1];
    return domain.length ? suffixLength([domain componentsSeparatedByString:@"."]) : 0;
}

NSString *MineURLASCIIDisplayHost(NSString *host) {
    return convertHost(host, true);
}

@interface NSHTTPCookie ()
@property(readonly) NSString *mineHost;
@property(readonly) BOOL mineHostOnly;
@end
@implementation NSHTTPCookie
+ (instancetype)cookieWithProperties:(NSDictionary *)d {
    return [[[self alloc] initWithProperties:d] autorelease];
}
- (instancetype)initWithProperties:(NSDictionary *)p {
    if (!(self = [super init]))
        return nil;
    NSString *name = p[NSHTTPCookieName], *v = p[NSHTTPCookieValue],
             *domain = p[NSHTTPCookieDomain];
    NSURL *origin = p[NSHTTPCookieOriginURL];
    if ([origin isKindOfClass:NSString.class])
        origin = [NSURL URLWithString:(id)origin];
    if (![origin isKindOfClass:NSURL.class])
        origin = nil;
    if (![name isKindOfClass:NSString.class] || ![v isKindOfClass:NSString.class] || !token(name) ||
        !clean(v)) {
        [self release];
        return nil;
    }
    _mineHostOnly = ![domain hasPrefix:@"."];
    NSString *host =
        canonical(domain ? (_mineHostOnly ? domain : [domain substringFromIndex:1]) : origin.host);
    if (!host.length || [host hasSuffix:@"."]) {
        [self release];
        return nil;
    }
    _mineHost = [host copy];
    _domain = [(_mineHostOnly ? host : [@"." stringByAppendingString:host]) copy];
    NSString *path = p[NSHTTPCookiePath];
    if (![path hasPrefix:@"/"])
        path = defaultPath(origin);
    if (!clean(path)) {
        [self release];
        return nil;
    }
    _path = [path copy];
    _name = [name copy];
    _value = [v copy];
    _secure = [p[NSHTTPCookieSecure] boolValue];
    _HTTPOnly = [p[@"HttpOnly"] boolValue];
    _version = [p[NSHTTPCookieVersion] integerValue];
    NSDate *expiry = p[NSHTTPCookieExpires];
    if ([expiry isKindOfClass:NSString.class])
        expiry = cookieDate((id)expiry);
    if (![expiry isKindOfClass:NSDate.class])
        expiry = nil;
    id age = p[NSHTTPCookieMaximumAge];
    if (age) {
        NSString *val = [age isKindOfClass:NSString.class] ? age : [age description];
        const char *p = val.UTF8String;
        long long seconds = 0;
        if (p) {
            auto end = p + strlen(p);
            auto n = std::from_chars(p, end, seconds);
            if (n.ptr == end && n.ec == std::errc{})
                expiry = [NSDate dateWithTimeIntervalSinceNow:(double)seconds];
            else if (n.ptr == end && n.ec == std::errc::result_out_of_range)
                expiry = *p == '-' ? [NSDate distantPast] : [NSDate distantFuture];
        }
    }
    _expiresDate = [expiry copy];
    _sessionOnly = !expiry || [p[NSHTTPCookieDiscard] boolValue];
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:p];
    d[NSHTTPCookieDomain] = _domain;
    d[NSHTTPCookiePath] = _path;
    d[NSHTTPCookieName] = _name;
    d[NSHTTPCookieValue] = _value;
    if (_expiresDate)
        d[NSHTTPCookieExpires] = _expiresDate;
    _properties = [d copy];
    return self;
}
- (NSArray *)portList {
    id ports = _properties[NSHTTPCookiePort];
    if ([ports isKindOfClass:NSArray.class])
        return ports;
    if (![ports isKindOfClass:NSString.class])
        return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *s in [ports componentsSeparatedByString:@","])
        [out addObject:@(trim(s).integerValue)];
    return [[out copy] autorelease];
}
+ (NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)headers forURL:(NSURL *)url {
    NSString *host = canonical(url.host);
    if (!host)
        return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *key in headers) {
        if ([key caseInsensitiveCompare:@"Set-Cookie"] != NSOrderedSame)
            continue;
        id obj = headers[key];
        NSArray *values = [obj isKindOfClass:NSArray.class] ? obj : @[ obj ];
        for (NSString *full in values) {
            if (![full isKindOfClass:NSString.class])
                continue;
            for (NSString *line in headerCookies(full)) {
                NSArray *pairs = [line componentsSeparatedByString:@";"];
                NSString *first = pairs.firstObject;
                NSRange eq = [first rangeOfString:@"=" options:NSLiteralSearch];
                if (eq.location == NSNotFound)
                    continue;
                NSString *name = trim([first substringToIndex:eq.location]),
                         *value = trim([first substringFromIndex:eq.location + 1]);
                if (value.length >= 2 && [value hasPrefix:@"\""] && [value hasSuffix:@"\""])
                    value = [value substringWithRange:NSMakeRange(1, value.length - 2)];
                NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:@{
                    NSHTTPCookieName : name,
                    NSHTTPCookieValue : value,
                    NSHTTPCookieOriginURL : url
                }];
                BOOL valid = YES, explicitDomain = NO, rootPath = NO;
                for (NSUInteger i = 1; i < pairs.count; i++) {
                    NSString *part = trim(pairs[i]);
                    NSRange eq = [part rangeOfString:@"=" options:NSLiteralSearch];
                    NSString *field =
                        (eq.location == NSNotFound ? part : [part substringToIndex:eq.location])
                            .lowercaseString;
                    NSString *val = eq.location == NSNotFound
                                        ? @""
                                        : trim([part substringFromIndex:eq.location + 1]);
                    if ([field isEqual:@"domain"]) {
                        NSString *d =
                            canonical([val hasPrefix:@"."] ? [val substringFromIndex:1] : val);
                        if (!d || !domainMatch(host, d, false)) {
                            valid = NO;
                            break;
                        }
                        NSArray *labels = [d componentsSeparatedByString:@"."];
                        if (!ip(d) && labels.count <= suffixLength(labels)) {
                            if (![d isEqual:host]) {
                                valid = NO;
                                break;
                            }
                        } else
                            p[NSHTTPCookieDomain] = [@"." stringByAppendingString:d];
                        explicitDomain = YES;
                    } else if ([field isEqual:@"path"]) {
                        p[NSHTTPCookiePath] = val;
                        rootPath = [val isEqual:@"/"];
                    } else if ([field isEqual:@"secure"])
                        p[NSHTTPCookieSecure] = @"TRUE";
                    else if ([field isEqual:@"httponly"])
                        p[@"HttpOnly"] = @"TRUE";
                    else if ([field isEqual:@"max-age"])
                        p[NSHTTPCookieMaximumAge] = val;
                    else if ([field isEqual:@"expires"]) {
                        NSDate *d = cookieDate(val);
                        if (d)
                            p[NSHTTPCookieExpires] = d;
                    } else if ([field isEqual:@"samesite"])
                        p[@"SameSite"] = val;
                }
                BOOL secure = [p[NSHTTPCookieSecure] boolValue],
                     tls = [url.scheme.lowercaseString isEqual:@"https"];
                if (!valid || (secure && !tls) || ([name hasPrefix:@"__Secure-"] && !secure) ||
                    ([name hasPrefix:@"__Host-"] && (!secure || explicitDomain || !rootPath)))
                    continue;
                NSHTTPCookie *cookie = [self cookieWithProperties:p];
                if (cookie)
                    [out addObject:cookie];
            }
        }
    }
    return [[out copy] autorelease];
}
+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies {
    if (!cookies.count)
        return @{};
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSHTTPCookie *c in cookies)
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", c.name, c.value]];
    return @{@"Cookie" : [pairs componentsJoinedByString:@"; "]};
}
- (void)dealloc {
    [_properties release];
    [_name release];
    [_value release];
    [_domain release];
    [_path release];
    [_mineHost release];
    [_expiresDate release];
    [super dealloc];
}
@end
static NSString *cookieKey(NSHTTPCookie *c) {
    return [NSString stringWithFormat:@"%lu/%@%lu/%@%@", c.mineHost.length, c.mineHost,
                                      c.path.length, c.path, c.name];
}
@implementation NSHTTPCookieStorage {
    NSMutableDictionary *_memory;
    NSUserDefaults *_prefs;
    NSString *_domain;
    NSHTTPCookieAcceptPolicy _cookieAcceptPolicy;
}
+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage {
    static NSHTTPCookieStorage *jar;
    @synchronized(NSHTTPCookieStorage.class) {
        if (!jar) {
            jar = [NSHTTPCookieStorage new];
            NSString *app=NSBundle.mainBundle.bundleIdentifier?:NSBundle.mainBundle.executablePath.lastPathComponent?:@"Mine";
            jar->_domain = [[app stringByAppendingString:@".http-cookies"] copy];
            jar->_prefs = [[NSUserDefaults alloc] initWithSuiteName:jar->_domain];
        }
        return jar;
    }
}
- (instancetype)init {
    if ((self = [super init])) {
        _memory = [NSMutableDictionary new];
        _cookieAcceptPolicy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
    }
    return self;
}
- (void)setCookieAcceptPolicy:(NSUInteger)p {
    @synchronized(self) {
        _cookieAcceptPolicy = p;
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:NSHTTPCookieManagerAcceptPolicyChangedNotification
                      object:self];
}
- (NSHTTPCookieAcceptPolicy)cookieAcceptPolicy {
    @synchronized(self) {
        return _cookieAcceptPolicy;
    }
}
- (void)mineErase:(NSString *)key {
    [_memory removeObjectForKey:key];
    if ([_prefs objectForKey:key])
        [_prefs removeObjectForKey:key];
}
- (void)mineStore:(NSHTTPCookie *)c {
    NSString *key = cookieKey(c);
    if (c.expiresDate && c.expiresDate.timeIntervalSinceNow <= 0) {
        [self mineErase:key];
        return;
    }
    if (![c isSessionOnly] && _prefs) {
        NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:c.properties];
        [p removeObjectForKey:NSHTTPCookieOriginURL];
        [p removeObjectForKey:NSHTTPCookieMaximumAge];
        if ([p[NSHTTPCookieCommentURL] isKindOfClass:NSURL.class])
            p[NSHTTPCookieCommentURL] = [p[NSHTTPCookieCommentURL] absoluteString];
        [_prefs setObject:p forKey:key];
        [_memory removeObjectForKey:key];
    } else {
        [_memory setObject:c forKey:key];
        if ([_prefs objectForKey:key])
            [_prefs removeObjectForKey:key];
    }
}
- (NSArray *)cookies {
    @synchronized(self) {
        NSMutableDictionary *all = [NSMutableDictionary dictionary];
        NSDictionary *saved = [_prefs persistentDomainForName:_domain];
        for (NSString *key in saved) {
            NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:saved[key]];
            if (c)
                all[key] = c;
        }
        [all addEntriesFromDictionary:_memory];
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *key in all) {
            NSHTTPCookie *c = all[key];
            if (c.expiresDate && c.expiresDate.timeIntervalSinceNow <= 0)
                [self mineErase:key];
            else
                [out addObject:c];
        }
        return [[out copy] autorelease];
    }
}
- (NSArray *)cookiesForURL:(NSURL *)url {
    NSString *host = canonical(url.host);
    if (!host)
        return @[];
    NSMutableArray *out = [NSMutableArray array];
    NSString *path = requestPath(url);
    BOOL secure = [url.scheme.lowercaseString isEqual:@"https"];
    NSNumber *port = url.port ?: @(secure ? 443 : 80);
    for (NSHTTPCookie *c in self.cookies)
        if (domainMatch(host, c.mineHost, c.mineHostOnly) && pathMatch(path, c.path) &&
            (!c.isSecure || secure) && (!c.portList || [c.portList containsObject:port]))
            [out addObject:c];
    return [out sortedArrayUsingComparator:^NSComparisonResult(NSHTTPCookie *a, NSHTTPCookie *b) {
      if (a.path.length != b.path.length)
          return a.path.length > b.path.length ? NSOrderedAscending : NSOrderedDescending;
      return [a.name compare:b.name];
    }];
}
- (void)setCookie:(NSHTTPCookie *)c {
    if (!c)
        return;
    @synchronized(self) {
        if (_cookieAcceptPolicy == NSHTTPCookieAcceptPolicyNever)
            return;
        [self mineStore:c];
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                      object:self];
}
- (void)deleteCookie:(NSHTTPCookie *)c {
    if (!c)
        return;
    @synchronized(self) {
        [self mineErase:cookieKey(c)];
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                      object:self];
}
- (void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main {
    [self mineSetCookies:cookies forURL:url mainDocumentURL:main configuration:nil];
}
- (void)mineSetCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main
         configuration:(NSURLSessionConfiguration *)configuration {
    NSString *host = canonical(url.host);
    if (!host)
        return;
    BOOL changed = NO;
    @synchronized(self) {
        NSHTTPCookieAcceptPolicy policy = configuration ? configuration.HTTPCookieAcceptPolicy : _cookieAcceptPolicy;
        if (policy == NSHTTPCookieAcceptPolicyNever ||
            (policy == NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain && main &&
             ![site(host) isEqual:site(canonical(main.host))]))
            return;
        BOOL secure = [url.scheme.lowercaseString isEqual:@"https"];
        NSArray *existing = secure ? nil : self.cookies;
        for (NSHTTPCookie *c in cookies) {
            if (!domainMatch(host, c.mineHost, c.mineHostOnly) || (c.isSecure && !secure))
                continue;
            NSArray *labels = [c.mineHost componentsSeparatedByString:@"."];
            if (!c.mineHostOnly && !ip(c.mineHost) && labels.count <= suffixLength(labels) &&
                ![host isEqual:c.mineHost])
                continue;
            BOOL shadows = NO;
            for (NSHTTPCookie *old in existing) {
                if (old.isSecure && [old.name isEqual:c.name] &&
                    (domainMatch(c.mineHost, old.mineHost, false) ||
                     domainMatch(old.mineHost, c.mineHost, false)) &&
                    pathMatch(c.path, old.path)) {
                    shadows = YES;
                    break;
                }
            }
            if (!shadows) {
                [self mineStore:c];
                changed = YES;
            }
        }
    }
    if (changed)
        [NSNotificationCenter.defaultCenter
            postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                          object:self];
}
- (void)dealloc {
    [_memory release];
    [_prefs release];
    [_domain release];
    [super dealloc];
}
@end
