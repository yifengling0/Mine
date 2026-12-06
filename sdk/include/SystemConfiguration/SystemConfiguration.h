/* SPDX-License-Identifier: MIT -- public dynamic-store snapshot subset. */
#pragma once
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFRunLoop.h>
#include <sys/socket.h>
#include <sys/types.h>
#ifdef __OBJC__
#import <dispatch/dispatch.h>
#else
#include <dispatch/dispatch.h>
#endif
typedef const struct __SCDynamicStore *SCDynamicStoreRef;
typedef void (*SCDynamicStoreCallBack)(SCDynamicStoreRef,CFArrayRef,void *);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} SCDynamicStoreContext;
enum {kSCStatusOK=0,kSCStatusFailed=1001,kSCStatusInvalidArgument=1002,kSCStatusNoKey=1004};
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kSCPropNetProxiesExceptionsList;
extern CFStringRef const kSCPropNetProxiesExcludeSimpleHostnames;
extern CFStringRef const kSCPropNetProxiesFTPEnable;
extern CFStringRef const kSCPropNetProxiesFTPPassive;
extern CFStringRef const kSCPropNetProxiesFTPPort;
extern CFStringRef const kSCPropNetProxiesFTPProxy;
extern CFStringRef const kSCPropNetProxiesFTPUser;
extern CFStringRef const kSCPropNetProxiesGopherEnable, kSCPropNetProxiesGopherPort;
extern CFStringRef const kSCPropNetProxiesGopherProxy, kSCPropNetProxiesGopherUser;
extern CFStringRef const kSCPropNetProxiesHTTPEnable;
extern CFStringRef const kSCPropNetProxiesHTTPPort;
extern CFStringRef const kSCPropNetProxiesHTTPProxy;
extern CFStringRef const kSCPropNetProxiesHTTPUser;
extern CFStringRef const kSCPropNetProxiesHTTPSEnable;
extern CFStringRef const kSCPropNetProxiesHTTPSPort;
extern CFStringRef const kSCPropNetProxiesHTTPSProxy;
extern CFStringRef const kSCPropNetProxiesHTTPSUser;
extern CFStringRef const kSCPropNetProxiesRTSPEnable, kSCPropNetProxiesRTSPPort;
extern CFStringRef const kSCPropNetProxiesRTSPProxy, kSCPropNetProxiesRTSPUser;
extern CFStringRef const kSCPropNetProxiesProxyAutoConfigEnable;
extern CFStringRef const kSCPropNetProxiesProxyAutoConfigJavaScript;
extern CFStringRef const kSCPropNetProxiesProxyAutoConfigURLString;
extern CFStringRef const kSCPropNetProxiesProxyAutoDiscoveryEnable;
extern CFStringRef const kSCDynamicStoreDomainState;
extern CFStringRef const kSCEntNetAirPort, kSCEntNetIPv4, kSCEntNetIPv6, kSCEntNetInterface;
extern CFStringRef const kSCEntNetDNS, kSCPropNetDNSServerAddresses, kSCPropNetDNSSearchDomains, kSCPropNetDNSDomainName;
extern CFStringRef const kSCPropNetProxiesSOCKSEnable;
extern CFStringRef const kSCPropNetProxiesSOCKSPort;
extern CFStringRef const kSCPropNetProxiesSOCKSProxy;
extern CFStringRef const kSCPropNetProxiesSOCKSUser;
CFDictionaryRef SCDynamicStoreCopyProxies(SCDynamicStoreRef);
SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef,CFStringRef,SCDynamicStoreCallBack,SCDynamicStoreContext *);
CFTypeRef SCDynamicStoreCopyValue(SCDynamicStoreRef,CFStringRef);
CFStringRef SCDynamicStoreKeyCreateNetworkGlobalEntity(CFAllocatorRef,CFStringRef,CFStringRef);
CFStringRef SCDynamicStoreKeyCreateProxies(CFAllocatorRef);
Boolean SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef,CFArrayRef,CFArrayRef);
CFRunLoopSourceRef SCDynamicStoreCreateRunLoopSource(CFAllocatorRef,SCDynamicStoreRef,CFIndex);
CFStringRef SCDynamicStoreCopyComputerName(SCDynamicStoreRef,CFStringEncoding *);
CFStringRef SCDynamicStoreCopyConsoleUser(SCDynamicStoreRef, uid_t *, gid_t *);
int SCError(void);
const char *SCErrorString(int);

typedef const struct __SCNetworkInterface *SCNetworkInterfaceRef;
typedef const struct __SCNetworkReachability *SCNetworkReachabilityRef;
typedef uint32_t SCNetworkReachabilityFlags;
typedef void (*SCNetworkReachabilityCallBack)(SCNetworkReachabilityRef,SCNetworkReachabilityFlags,void *);
typedef struct {
    CFIndex version;
    void *info;
    const void *(*retain)(const void *);
    void (*release)(const void *);
    CFStringRef (*copyDescription)(const void *);
} SCNetworkReachabilityContext;
enum {
    kSCNetworkFlagsTransientConnection=1<<0,
    kSCNetworkFlagsReachable=1<<1,
    kSCNetworkFlagsConnectionRequired=1<<2,
    kSCNetworkFlagsConnectionOnTraffic=1<<3,
    kSCNetworkFlagsInterventionRequired=1<<4,
    kSCNetworkFlagsConnectionOnDemand=1<<5,
    kSCNetworkFlagsIsLocalAddress=1<<16,
    kSCNetworkFlagsIsDirect=1<<17,
    kSCNetworkFlagsIsWWAN=1<<18,
    kSCNetworkReachabilityFlagsTransientConnection=kSCNetworkFlagsTransientConnection,
    kSCNetworkReachabilityFlagsReachable=kSCNetworkFlagsReachable,
    kSCNetworkReachabilityFlagsConnectionRequired=kSCNetworkFlagsConnectionRequired,
    kSCNetworkReachabilityFlagsConnectionOnTraffic=kSCNetworkFlagsConnectionOnTraffic,
    kSCNetworkReachabilityFlagsInterventionRequired=kSCNetworkFlagsInterventionRequired,
    kSCNetworkReachabilityFlagsConnectionOnDemand=kSCNetworkFlagsConnectionOnDemand,
    kSCNetworkReachabilityFlagsIsLocalAddress=kSCNetworkFlagsIsLocalAddress,
    kSCNetworkReachabilityFlagsIsDirect=kSCNetworkFlagsIsDirect,
    kSCNetworkReachabilityFlagsIsWWAN=kSCNetworkFlagsIsWWAN
};
extern CFStringRef const kSCNetworkInterfaceTypeEthernet, kSCNetworkInterfaceTypeIEEE80211;
extern CFStringRef const kSCNetworkInterfaceTypeBluetooth, kSCNetworkInterfaceTypeWWAN;
extern CFStringRef const kSCNetworkInterfaceTypeFireWire, kSCNetworkInterfaceTypePPP;
extern CFStringRef const kSCNetworkInterfaceTypeBond, kSCNetworkInterfaceTypeVLAN;
extern CFStringRef const kSCNetworkInterfaceTypeBridge, kSCNetworkInterfaceTypeLoopback;
CFArrayRef SCNetworkInterfaceCopyAll(void);
CFStringRef SCNetworkInterfaceGetBSDName(SCNetworkInterfaceRef);
CFStringRef SCNetworkInterfaceGetInterfaceType(SCNetworkInterfaceRef);
CFStringRef SCNetworkInterfaceGetLocalizedDisplayName(SCNetworkInterfaceRef);
SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddress(CFAllocatorRef,const struct sockaddr *);
SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddressPair(CFAllocatorRef,const struct sockaddr *,const struct sockaddr *);
SCNetworkReachabilityRef SCNetworkReachabilityCreateWithName(CFAllocatorRef,const char *);
Boolean SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef,SCNetworkReachabilityFlags *);
Boolean SCNetworkReachabilitySetCallback(SCNetworkReachabilityRef,SCNetworkReachabilityCallBack,SCNetworkReachabilityContext *);
Boolean SCNetworkReachabilityScheduleWithRunLoop(SCNetworkReachabilityRef,CFRunLoopRef,CFStringRef);
Boolean SCNetworkReachabilityUnscheduleFromRunLoop(SCNetworkReachabilityRef,CFRunLoopRef,CFStringRef);
Boolean SCNetworkReachabilitySetDispatchQueue(SCNetworkReachabilityRef,dispatch_queue_t);
#ifdef __cplusplus
}
#endif
