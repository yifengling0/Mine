/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kCFNetworkProxiesHTTPEnable;
extern const CFStringRef kCFNetworkProxiesHTTPProxy;
extern const CFStringRef kCFNetworkProxiesHTTPPort;
extern const CFStringRef kCFNetworkProxiesHTTPSEnable;
extern const CFStringRef kCFNetworkProxiesHTTPSPort;
extern const CFStringRef kCFNetworkProxiesHTTPSProxy;
extern const CFStringRef kCFNetworkProxiesProxyAutoConfigEnable;
extern const CFStringRef kCFNetworkProxiesProxyAutoConfigURLString;
extern const CFStringRef kCFNetworkProxiesProxyAutoDiscoveryEnable;
extern const CFStringRef kCFNetworkProxiesSOCKSEnable;
extern const CFStringRef kCFNetworkProxiesSOCKSPort;
extern const CFStringRef kCFNetworkProxiesSOCKSProxy;
extern const CFStringRef kCFProxyHostNameKey;
extern const CFStringRef kCFProxyPasswordKey;
extern const CFStringRef kCFProxyPortNumberKey;
extern const CFStringRef kCFProxyTypeFTP;
extern const CFStringRef kCFProxyTypeHTTP;
extern const CFStringRef kCFProxyTypeHTTPS;
extern const CFStringRef kCFProxyTypeKey;
extern const CFStringRef kCFProxyTypeNone;
extern const CFStringRef kCFProxyTypeSOCKS;
extern const CFStringRef kCFProxyTypeAutoConfigurationURL;
extern const CFStringRef kCFProxyTypeAutoConfigurationJavaScript;
extern const CFStringRef kCFProxyAutoConfigurationURLKey;
extern const CFStringRef kCFProxyAutoConfigurationJavaScriptKey;
extern const CFStringRef kCFProxyUsernameKey;
CFDictionaryRef CFNetworkCopySystemProxySettings(void);
CFArrayRef CFNetworkCopyProxiesForURL(CFURLRef,CFDictionaryRef);
typedef void (*CFProxyAutoConfigurationResultCallback)(void *, CFArrayRef, CFErrorRef);
CFArrayRef CFNetworkCopyProxiesForAutoConfigurationScript(CFStringRef, CFURLRef, CFErrorRef *);
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationScript(CFStringRef, CFURLRef,
    CFProxyAutoConfigurationResultCallback, CFStreamClientContext *);
CFRunLoopSourceRef CFNetworkExecuteProxyAutoConfigurationURL(CFURLRef, CFURLRef,
    CFProxyAutoConfigurationResultCallback, CFStreamClientContext *);
#ifdef __cplusplus
}
#endif
