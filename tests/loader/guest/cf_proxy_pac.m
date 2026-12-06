/* SPDX-License-Identifier: MIT */
#import <CFNetwork/CFNetwork.h>
#import <Foundation/Foundation.h>
#include <stdio.h>

static NSString *const script =
    @"function FindProxyForURL(url, host) {"
    @" if (dnsResolve('127.0.0.1') !== '127.0.0.1') throw new Error('DNS');"
    @" if (dnsDomainIs(host, '.example') && shExpMatch(url, 'https:*'))"
    @"   return 'PROXY cache.example:3128; SOCKS5 [::1]:1080; DIRECT';"
    @" return 'DIRECT';"
    @"}";

static BOOL validResult(CFArrayRef proxies) {
    NSArray *entries = (NSArray *)proxies;
    return entries.count == 3 &&
        [entries[0][(id)kCFProxyTypeKey] isEqual:(id)kCFProxyTypeHTTP] &&
        [entries[0][(id)kCFProxyHostNameKey] isEqual:@"cache.example"] &&
        [entries[0][(id)kCFProxyPortNumberKey] isEqual:@3128] &&
        [entries[1][(id)kCFProxyTypeKey] isEqual:(id)kCFProxyTypeSOCKS] &&
        [entries[1][(id)kCFProxyPortNumberKey] isEqual:@1080] &&
        [entries[2][(id)kCFProxyTypeKey] isEqual:(id)kCFProxyTypeNone];
}

struct CallbackState {
    unsigned calls;
    BOOL passed;
    CFRunLoopRef caller;
};
static void complete(void *opaque, CFArrayRef proxies, CFErrorRef error) {
    struct CallbackState *state = opaque;
    ++state->calls;
    state->passed = !error && validResult(proxies) && state->caller == CFRunLoopGetCurrent();
}

static BOOL checkSource(CFRunLoopSourceRef source, struct CallbackState *state) {
    if (!source) return NO;
    CFRunLoopAddSource(state->caller, source, kCFRunLoopDefaultMode);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 5, 1);
    BOOL valid = state->passed && state->calls == 1;
    CFRunLoopSourceInvalidate(source);
    CFRelease(source);
    return valid;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 1;
        NSURL *url = [NSURL URLWithString:@"https://app.example/path"];
        CFErrorRef error = NULL;
        CFArrayRef proxies = CFNetworkCopyProxiesForAutoConfigurationScript((CFStringRef)script,
                                                                           (CFURLRef)url, &error);
        if (!validResult(proxies) || error) {
            NSLog(@"PAC result %@ error %@", (id)proxies, (id)error);
            return 2;
        }
        CFRelease(proxies);
        proxies = CFNetworkCopyProxiesForAutoConfigurationScript(
            CFSTR("function FindProxyForURL() { throw 'failure'; }"), (CFURLRef)url, &error);
        if (proxies || !error || CFErrorGetCode(error) != 308) return 3;
        CFRelease(error);

        struct CallbackState state = {0, NO, CFRunLoopGetCurrent()};
        CFStreamClientContext client = {.info = &state};
        CFRunLoopSourceRef source = CFNetworkExecuteProxyAutoConfigurationScript(
            (CFStringRef)script, (CFURLRef)url, complete, &client);
        if (!checkSource(source, &state)) return 4;
        NSString *path = [NSString stringWithUTF8String:argv[1]];
        NSData *sourceData = [script dataUsingEncoding:NSUTF8StringEncoding];
        if (![sourceData writeToFile:path atomically:YES]) return 5;
        NSURL *file = [NSURL fileURLWithPath:path];
        state.calls = 0;
        state.passed = NO;
        source = CFNetworkExecuteProxyAutoConfigurationURL((CFURLRef)file, (CFURLRef)url, complete, &client);
        if (!checkSource(source, &state)) return 6;
        puts("CFNetwork PAC callback and proxy order passed");
        return 0;
    }
}
