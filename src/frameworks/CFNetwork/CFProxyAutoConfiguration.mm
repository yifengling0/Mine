/* SPDX-License-Identifier: MIT */
#import <CFNetwork/CFProxySupport.h>
#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScript.h>
#import "../Foundation/MineRunLoop.h"
#include <arpa/inet.h>
#include <dispatch/dispatch.h>
#include <netdb.h>
#include <unistd.h>

namespace {
const char pacHelpers[] =
#include "PACUtils.inc"
;

JSValueRef stringValue(JSContextRef context, NSString *string) {
    JSStringRef text = JSStringCreateWithCFString((CFStringRef)string);
    if (!text) return JSValueMakeNull(context);
    JSValueRef result = JSValueMakeString(context, text);
    JSStringRelease(text);
    return result;
}

NSString *resolveIPv4(const char *host) {
    addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    addrinfo *addresses = nullptr;
    if (!host || !*host || getaddrinfo(host, nullptr, &hints, &addresses)) return nil;
    char address[INET_ADDRSTRLEN];
    NSString *result = nil;
    if (addresses && addresses->ai_addrlen >= sizeof(sockaddr_in)) {
        const auto *internet = reinterpret_cast<const sockaddr_in *>(addresses->ai_addr);
        if (inet_ntop(AF_INET, &internet->sin_addr, address, sizeof(address)))
            result = [NSString stringWithUTF8String:address];
    }
    freeaddrinfo(addresses);
    return result;
}

JSValueRef dnsResolve(JSContextRef context, JSObjectRef, JSObjectRef, size_t count,
                      const JSValueRef arguments[], JSValueRef *exception) {
    if (!count) return JSValueMakeNull(context);
    JSStringRef host = JSValueToStringCopy(context, arguments[0], exception);
    if (!host) return JSValueMakeNull(context);
    NSString *domain = [[[NSString alloc] initWithCharacters:JSStringGetCharactersPtr(host)
                                                     length:JSStringGetLength(host)] autorelease];
    JSStringRelease(host);
    return stringValue(context, resolveIPv4(domain.UTF8String));
}

JSValueRef myIpAddress(JSContextRef context, JSObjectRef, JSObjectRef, size_t,
                       const JSValueRef[], JSValueRef *) {
    char hostname[256] = {};
    NSString *address = gethostname(hostname, sizeof(hostname) - 1) ? nil : resolveIPv4(hostname);
    return stringValue(context, address ?: @"127.0.0.1");
}

bool bindFunction(JSGlobalContextRef context, const char *name, JSObjectCallAsFunctionCallback callback) {
    JSStringRef string = JSStringCreateWithCFString((CFStringRef)[NSString stringWithUTF8String:name]);
    if (!string) return false;
    JSObjectRef function = JSObjectMakeFunctionWithCallback(context, string, callback);
    JSValueRef key = JSValueMakeString(context, string);
    JSStringRelease(string);
    if (!function || !key) return false;
    JSValueRef exception = nullptr;
    JSObjectSetPropertyForKey(context, JSContextGetGlobalObject(context), key, function, 0, &exception);
    return !exception;
}

NSArray *parseDirectives(NSString *directives) {
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSMutableArray *proxies = [NSMutableArray array];
    for (NSString *raw in [directives componentsSeparatedByString:@";"]) {
        NSString *entry = [raw stringByTrimmingCharactersInSet:spaces];
        if ([entry.uppercaseString isEqual:@"DIRECT"]) {
            [proxies addObject:@{(id)kCFProxyTypeKey:(id)kCFProxyTypeNone}];
            continue;
        }
        NSRange separator = [entry rangeOfCharacterFromSet:spaces];
        if (separator.location == NSNotFound) continue;
        NSString *directive = [entry substringToIndex:separator.location].uppercaseString;
        NSString *authority = [[entry substringFromIndex:separator.location] stringByTrimmingCharactersInSet:spaces];
        NSDictionary *types = @{@"PROXY":(id)kCFProxyTypeHTTP, @"HTTP":(id)kCFProxyTypeHTTP,
                                @"HTTPS":(id)kCFProxyTypeHTTPS, @"SOCKS":(id)kCFProxyTypeSOCKS,
                                @"SOCKS4":(id)kCFProxyTypeSOCKS, @"SOCKS5":(id)kCFProxyTypeSOCKS};
        id type = types[directive];
        if (!type || !authority.length ||
            [authority rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/#?@ \t\r\n"]].location
                != NSNotFound) continue;
        NSURL *endpoint = [NSURL URLWithString:[@"http://" stringByAppendingString:authority]];
        NSNumber *port = endpoint.port;
        if (!endpoint.host.length || port.integerValue < 1 || port.integerValue > 65535) continue;
        [proxies addObject:@{(id)kCFProxyTypeKey:type, (id)kCFProxyHostNameKey:endpoint.host,
                             (id)kCFProxyPortNumberKey:port}];
    }
    return proxies.count ? proxies : nil;
}

NSError *configurationError(NSString *message) {
    return [NSError errorWithDomain:@"kCFErrorDomainCFNetwork" code:308
                            userInfo:@{NSLocalizedDescriptionKey:message}];
}

NSArray *evaluate(NSString *script, NSURL *target, NSError **error) {
    if (![script isKindOfClass:NSString.class] || !script.length || script.length > 1024 * 1024 ||
        ![target isKindOfClass:NSURL.class] || !target.host.length) {
        if (error) *error = configurationError(@"Invalid proxy configuration script or target URL");
        return nil;
    }
    JSContext *context = [[[JSContext alloc] init] autorelease];
    JSGlobalContextRef global = context.JSGlobalContextRef;
    if (!global || !bindFunction(global, "dnsResolve", dnsResolve) ||
        !bindFunction(global, "myIpAddress", myIpAddress)) {
        if (error) *error = configurationError(@"Could not initialize proxy configuration JavaScript");
        return nil;
    }
    [context evaluateScript:[NSString stringWithUTF8String:pacHelpers]];
    if (!context.exception) [context evaluateScript:script];
    JSValue *result = context.exception ? nil :
        [context.globalObject invokeMethod:@"FindProxyForURL" withArguments:@[target.absoluteString, target.host]];
    NSArray *proxies = (result && result.isString) ? parseDirectives(result.toString) : nil;
    if (!proxies && error) {
        NSString *reason = context.exception.toString;
        *error = configurationError(reason ?: @"Proxy configuration returned no supported proxy directives");
    }
    return proxies;
}
} // namespace

@interface MineProxyConfiguration : NSObject {
@public
    CFStreamClientContext client;
    CFProxyAutoConfigurationResultCallback callback;
    CFRunLoopSourceRef source;
    NSArray *result;
    NSError *error;
    BOOL delivered;
}
@end

@implementation MineProxyConfiguration
- (void)dealloc {
    if (client.release) client.release(client.info);
    [result release];
    [error release];
    [super dealloc];
}
@end

namespace {
const void *retainConfiguration(const void *object) { return [(id)object retain]; }
void releaseConfiguration(const void *object) { [(id)object release]; }

void deliverConfiguration(void *opaque) {
    MineProxyConfiguration *state = (MineProxyConfiguration *)opaque;
    @synchronized (state) {
        if (state->delivered) return;
        state->delivered = YES;
    }
    state->callback(state->client.info, (CFArrayRef)state->result, (CFErrorRef)state->error);
    CFRunLoopSourceInvalidate(state->source);
}

CFRunLoopSourceRef startConfiguration(NSString *script, NSURL *sourceURL, NSURL *target,
    CFProxyAutoConfigurationResultCallback callback, CFStreamClientContext *client) {
    if ((!script && !sourceURL) || !target || !callback || (client && client->version)) return nullptr;
    MineProxyConfiguration *state = [[MineProxyConfiguration alloc] init];
    state->callback = callback;
    if (client) {
        state->client = *client;
        if (client->retain) state->client.info = const_cast<void *>(client->retain(client->info));
    }
    CFRunLoopSourceContext context = {};
    context.info = state;
    context.retain = retainConfiguration;
    context.release = releaseConfiguration;
    context.perform = deliverConfiguration;
    CFRunLoopSourceRef source = CFRunLoopSourceCreate(nullptr, 0, &context);
    state->source = source;
    if (source) {
        CFRetain(source);
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool {
                NSError *error = nil;
                NSString *body = script;
                if (sourceURL) {
                    NSData *data = [NSData dataWithContentsOfURL:sourceURL options:NSDataReadingOptions(0)
                                                            error:&error];
                    if (data && data.length <= 1024 * 1024)
                        body = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
                    if (!body && !error) error = configurationError(@"Could not decode proxy configuration");
                }
                NSArray *result = body ? evaluate(body, target, &error) : nil;
                @synchronized (state) {
                    state->result = [result copy];
                    state->error = [error retain];
                }
                [(MineRunLoopParticipant *)source signalSourceAndWakeLoops];
                CFRelease(source);
            }
        });
    }
    [state release];
    return source;
}
} // namespace

CFArrayRef CFNetworkCopyProxiesForAutoConfigurationScript(CFStringRef script, CFURLRef target,
                                                        CFErrorRef *error) {
    @autoreleasepool {
        if (error) *error = nullptr;
        NSError *failure = nil;
        NSArray *result = evaluate((NSString *)script, (NSURL *)target, &failure);
        if (!result && error) *error = (CFErrorRef)[failure retain];
        return (CFArrayRef)[result copy];
    }
}
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationScript(CFStringRef script, CFURLRef target,
    CFProxyAutoConfigurationResultCallback callback, CFStreamClientContext *client) {
    return startConfiguration((NSString *)script, nil, (NSURL *)target, callback, client);
}
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationURL(CFURLRef source, CFURLRef target,
    CFProxyAutoConfigurationResultCallback callback, CFStreamClientContext *client) {
    return startConfiguration(nil, (NSURL *)source, (NSURL *)target, callback, client);
}
