/* SPDX-License-Identifier: MIT -- authored namespace routing snapshot, no external implementation. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <CFNetwork/CFProxySupport.h>
#include <mine/network_state_abi.h>
#include <mine/resolver_abi.h>
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <pwd.h>
#include <unistd.h>
static _Thread_local int storeError;
static BOOL systemAllocator(CFAllocatorRef a) {
    return !a || a==kCFAllocatorDefault || a==kCFAllocatorSystemDefault || a==CFAllocatorGetDefault();
}
@interface MineSCDynamicStore : NSObject {
@public NSString *name;SCDynamicStoreCallBack callback;SCDynamicStoreContext context;
    NSRecursiveLock *lock;
    NSArray *keys, *patterns;
    NSDictionary *registrationSnapshot;
    NSUInteger generation;
}
@end
@implementation MineSCDynamicStore
- (instancetype)init {if((self=[super init]))lock=[NSRecursiveLock new];return self;}
- (void)dealloc {
    if(context.release && context.info)context.release(context.info);
    [name release];[lock release];[keys release];[patterns release];[registrationSnapshot release];[super dealloc];
}
@end
int SCError(void) {return storeError;}
const char *SCErrorString(int status) {
    switch(status) {
        case kSCStatusOK:return "Success";
        case kSCStatusFailed:return "Failed";
        case kSCStatusInvalidArgument:return "Invalid argument";
        case kSCStatusNoKey:return "No such key";
        default:return "Unknown SystemConfiguration status";
    }
}
CFStringRef SCDynamicStoreKeyCreateNetworkGlobalEntity(CFAllocatorRef a,CFStringRef d,CFStringRef e) {
    if(!systemAllocator(a)||![(id)d isKindOfClass:NSString.class]||![(id)e isKindOfClass:NSString.class]) {
        storeError=kSCStatusInvalidArgument;return NULL;
    }
    @autoreleasepool {
        NSString *key=[NSString stringWithFormat:@"%@/Network/Global/%@",(id)d,(id)e];
        storeError=kSCStatusOK;return (CFStringRef)[key copy];
    }
}
CFStringRef SCDynamicStoreKeyCreateProxies(CFAllocatorRef a) {
    return SCDynamicStoreKeyCreateNetworkGlobalEntity(a,kSCDynamicStoreDomainState,(CFStringRef)@"Proxies");
}
CFDictionaryRef SCDynamicStoreCopyProxies(SCDynamicStoreRef session) {
    if(session && ![(id)session isKindOfClass:MineSCDynamicStore.class]) {
        storeError=kSCStatusInvalidArgument;return NULL;
    }
    CFDictionaryRef values=CFNetworkCopySystemProxySettings();
    storeError=values?kSCStatusOK:kSCStatusFailed;return values;
}

CFStringRef SCDynamicStoreCopyConsoleUser(SCDynamicStoreRef session, uid_t *uid, gid_t *gid) {
    if (session && ![(id)session isKindOfClass:MineSCDynamicStore.class]) {
        storeError = kSCStatusInvalidArgument;
        return NULL;
    }
    // Each Mine desktop belongs to the runtime's local account.
    struct passwd *account = getpwuid(getuid());
    if (!account) {
        storeError = kSCStatusNoKey;
        return NULL;
    }
    CFStringRef name = CFStringCreateWithCString(NULL, account->pw_name, kCFStringEncodingUTF8);
    storeError = name ? kSCStatusOK : kSCStatusFailed;
    if (name) {
        if (uid) *uid = account->pw_uid;
        if (gid) *gid = account->pw_gid;
    }
    return name;
}
SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef allocator,CFStringRef name,
                                       SCDynamicStoreCallBack callback,SCDynamicStoreContext *context) {
    if(!systemAllocator(allocator) ||
       ![(id)name isKindOfClass:NSString.class] || (context && context->version!=0)) {
        storeError=kSCStatusInvalidArgument;return NULL;
    }
    MineSCDynamicStore *store=[MineSCDynamicStore new];store->name=[(NSString*)name copy];store->callback=callback;
    if(context){store->context=*context;if(context->retain && context->info)store->context.info=(void*)context->retain(context->info);}
    storeError=kSCStatusOK;return (SCDynamicStoreRef)store;
}

// Snapshot real namespace interface/address data; no invented service IDs, routes or IPv6 primary.
static NSDictionary *interfaceSnapshot(void) {
    struct ifaddrs *head=NULL;
    if(getifaddrs(&head))return nil;
    @try {
        NSMutableDictionary *result=[NSMutableDictionary dictionary];
        NSMutableSet *names=[NSMutableSet set];
        for(struct ifaddrs *p=head;p;p=p->ifa_next) {
            if(!p->ifa_name)continue;
            NSString *name=[NSString stringWithUTF8String:p->ifa_name];if(!name)continue;[names addObject:name];
            NSString *base=[NSString stringWithFormat:@"State:/Network/Interface/%@/",name];
            result[[base stringByAppendingString:@"Link"]]=[NSDictionary dictionaryWithObject:
                [NSNumber numberWithBool:!!((p->ifa_flags&IFF_UP)&&(p->ifa_flags&IFF_RUNNING))]forKey:@"Active"];
            if(!p->ifa_addr)continue;
            int family=p->ifa_addr->sa_family;const void *address=NULL,*mask=NULL;NSString *entity=nil;
            if(family==AF_INET) {
                address=&((struct sockaddr_in*)p->ifa_addr)->sin_addr;entity=@"IPv4";
                if(p->ifa_netmask)mask=&((struct sockaddr_in*)p->ifa_netmask)->sin_addr;
            } else if(family==AF_INET6) {
                address=&((struct sockaddr_in6*)p->ifa_addr)->sin6_addr;entity=@"IPv6";
                if(p->ifa_netmask)mask=&((struct sockaddr_in6*)p->ifa_netmask)->sin6_addr;
            } else continue;
            char buffer[INET6_ADDRSTRLEN];if(!inet_ntop(family,address,buffer,sizeof(buffer)))continue;
            NSString *key=[base stringByAppendingString:entity];NSMutableDictionary *value=result[key];
            if(!value) {
                value=[NSMutableDictionary dictionaryWithObject:[NSMutableArray array]forKey:@"Addresses"];
                value[@"SubnetMasks"]=[NSMutableArray array];value[@"PrefixLength"]=[NSMutableArray array];result[key]=value;
            }
            [(NSMutableArray*)value[@"Addresses"]addObject:[NSString stringWithUTF8String:buffer]];
            if(family==AF_INET) {
                if(mask && inet_ntop(family,mask,buffer,sizeof(buffer)))
                    [(NSMutableArray*)value[@"SubnetMasks"]addObject:[NSString stringWithUTF8String:buffer]];
            } else {
                unsigned prefix=0;BOOL zero=NO,valid=YES;
                if(mask)for(unsigned i=0;i<16;++i)for(int bit=7;bit>=0;--bit) {
                    BOOL one=!!(((const unsigned char*)mask)[i]&(1u<<bit));
                    if(one&&zero)valid=NO;if(one)++prefix;else zero=YES;
                }
                if(mask&&valid)[(NSMutableArray*)value[@"PrefixLength"]addObject:[NSNumber numberWithUnsignedInt:prefix]];
            }
        }
        for(NSString *key in [result allKeys]) {
            NSMutableDictionary *v=result[key];if(![v objectForKey:@"Addresses"])continue;
            if([key hasSuffix:@"/IPv4"])[v removeObjectForKey:@"PrefixLength"];
            else [v removeObjectForKey:@"SubnetMasks"];
        }
        result[@"State:/Network/Interface"]=[NSDictionary dictionaryWithObject:[[names allObjects]sortedArrayUsingSelector:@selector(compare:)]forKey:@"Interfaces"];
        return [[result copy]autorelease];
    } @finally {freeifaddrs(head);}
}
static NSDictionary *dnsConfiguration(void) {
    struct mine_resolver_config config;
    if (mine_resolver_snapshot(&config)) return nil;
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    NSMutableArray *servers=[NSMutableArray array], *domains=[NSMutableArray array];
    for (int i=0;i<config.count;i++) {
        struct sockaddr *addr=(struct sockaddr *)config.servers[i];
        const void *ip=addr->sa_family==AF_INET ? (void *)&((struct sockaddr_in *)addr)->sin_addr :
            addr->sa_family==AF_INET6 ? (void *)&((struct sockaddr_in6 *)addr)->sin6_addr : NULL;
        char buffer[INET6_ADDRSTRLEN];
        if (!ip || !inet_ntop(addr->sa_family,ip,buffer,sizeof(buffer))) continue;
        NSString *text=[NSString stringWithUTF8String:buffer];
        uint32_t scope=addr->sa_family==AF_INET6 ? ((struct sockaddr_in6 *)addr)->sin6_scope_id : 0;
        if (scope) text=[text stringByAppendingFormat:@"%%%u",scope];
        [servers addObject:text];
    }
    if (servers.count) result[@"ServerAddresses"]=servers;
    for (size_t i=0;i<sizeof(config.search)/sizeof(*config.search) && config.search[i][0];i++) {
        NSString *name=[NSString stringWithUTF8String:config.search[i]];
        if (name) [domains addObject:name];
    }
    if (domains.count) result[@"SearchDomains"]=domains;
    if (config.domain[0]) {
        NSString *name=[NSString stringWithUTF8String:config.domain];
        if (name) result[@"DomainName"]=name;
    }
    return result;
}
static NSDictionary *snapshot(NSArray *keys,NSArray *patterns) {
    NSMutableDictionary *all=[NSMutableDictionary dictionary];
    BOOL interfaces=patterns.count>0;
    for(NSString *key in keys)if([key hasPrefix:@"State:/Network/Interface"])interfaces=YES;
    if(interfaces) {
        NSDictionary *values=interfaceSnapshot();if(!values){storeError=kSCStatusFailed;return nil;}
        [all addEntriesFromDictionary:values];
    }
    if(patterns.count || [keys containsObject:@"State:/Network/Global/IPv4"]) {
        CFTypeRef v=SCDynamicStoreCopyValue(NULL,(CFStringRef)@"State:/Network/Global/IPv4");
        if(v){all[@"State:/Network/Global/IPv4"]=(id)v;CFRelease(v);}
        else if(storeError!=kSCStatusNoKey)return nil;
    }
    if (patterns.count || [keys containsObject:@"State:/Network/Global/DNS"]) {
        NSDictionary *dns=dnsConfiguration();
        if (dns) all[@"State:/Network/Global/DNS"]=dns;
    }
    if(patterns.count || [keys containsObject:@"State:/Network/Global/Proxies"]) {
        CFTypeRef v=(CFTypeRef)SCDynamicStoreCopyProxies(NULL);
        if(v){all[@"State:/Network/Global/Proxies"]=(id)v;CFRelease(v);}else return nil;
    }
    return [[all copy]autorelease];
}
static NSDictionary *selectedSnapshot(MineSCDynamicStore *s,NSDictionary *all) {
    NSMutableDictionary *out=[NSMutableDictionary dictionary];
    for(NSString *key in all) {
        BOOL selected=[s->keys containsObject:key];
        if(!selected)for(NSRegularExpression *r in s->patterns)
            if([r firstMatchInString:key options:0 range:NSMakeRange(0,key.length)]){selected=YES;break;}
        if(selected)out[key]=all[key];
    }
    return [[out copy]autorelease];
}
Boolean SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef ref,CFArrayRef k,CFArrayRef p) {
    if(![(id)ref isKindOfClass:MineSCDynamicStore.class]||
        (k&&![(id)k isKindOfClass:NSArray.class])||(p&&![(id)p isKindOfClass:NSArray.class])) {
        storeError=kSCStatusInvalidArgument;return 0;
    }
    @autoreleasepool {
        for(id key in (NSArray*)k)if(![key isKindOfClass:NSString.class]){storeError=kSCStatusInvalidArgument;return 0;}
        NSMutableArray *compiled=[NSMutableArray array];
        for(id pattern in (NSArray*)p) {
            if(![pattern isKindOfClass:NSString.class]){storeError=kSCStatusInvalidArgument;return 0;}
            NSRegularExpression *r=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
            if(!r){storeError=kSCStatusInvalidArgument;return 0;}[compiled addObject:r];
        }
        NSDictionary *all=snapshot((NSArray*)k,compiled);
        if(!all){storeError=kSCStatusFailed;return 0;}
        MineSCDynamicStore *s=(id)ref;[s->lock lock];
        @try {
            [s->keys release];s->keys=[(NSArray*)k copy];[s->patterns release];s->patterns=[compiled copy];
            [s->registrationSnapshot release];s->registrationSnapshot=[selectedSnapshot(s,all)copy];++s->generation;
        } @finally {[s->lock unlock];}
        storeError=kSCStatusOK;return 1;
    }
}

@interface MineSCStoreSource : NSObject {
@public MineSCDynamicStore *store;CFRunLoopSourceRef source;
    NSRecursiveLock *lock;NSMutableArray *schedules;NSDictionary *previous;NSUInteger generation;
    NSMutableSet *pending;
}
- (void)poll:(NSTimer*)timer;
- (void)deliver;
@end
@implementation MineSCStoreSource
- (instancetype)init {if((self=[super init])){lock=[NSRecursiveLock new];schedules=[NSMutableArray new];pending=[NSMutableSet new];}return self;}
- (void)dealloc {
    for(NSDictionary *entry in schedules)[entry[@"timer"]invalidate];
    [store release];[lock release];[schedules release];[previous release];[pending release];[super dealloc];
}
- (void)poll:(NSTimer*)timer {
    @autoreleasepool {
        int saved=storeError;[lock lock];[store->lock lock];
        @try {
            if(generation!=store->generation) {
                generation=store->generation;[previous release];previous=[store->registrationSnapshot copy];
            }
            if(!store->keys.count&&!store->patterns.count)return;
            NSDictionary *allValues=snapshot(store->keys,store->patterns);if(!allValues)return;
            NSDictionary *now=selectedSnapshot(store,allValues);
            NSMutableSet *all=[NSMutableSet setWithArray:[previous allKeys]];[all addObjectsFromArray:[now allKeys]];
            for(NSString *key in all)if(![previous[key]isEqual:now[key]])[pending addObject:key];
            [previous release];previous=[now copy];
            if(pending.count && source)CFRunLoopSourceSignal(source);
        } @finally {[store->lock unlock];[lock unlock];storeError=saved;}
    }
}
- (void)deliver {
    [lock lock];NSArray *changed=[[pending allObjects]copy];[pending removeAllObjects];[lock unlock];
    @try {if(changed.count&&store->callback)store->callback((SCDynamicStoreRef)store,(CFArrayRef)changed,store->context.info);}
    @finally {[changed release];}
}
@end
static const void *retainInfo(const void *p){return [(id)p retain];}
static void releaseInfo(const void *p){[(id)p release];}
static void scheduleSource(void *info,CFRunLoopRef loop,CFStringRef mode) {
    MineSCStoreSource *s=info;[s->lock lock];
    @try {
        // One 1Hz timer per scheduled loop/mode. No timer exists until scheduled.
        NSTimer *timer=[NSTimer timerWithTimeInterval:1.0 target:s selector:@selector(poll:) userInfo:nil repeats:YES];
        [s->schedules addObject:[NSDictionary dictionaryWithObjectsAndKeys:(id)loop,@"loop",(id)mode,@"mode",timer,@"timer",nil]];
        [(NSRunLoop*)loop addTimer:timer forMode:(NSString*)mode];
    } @finally {[s->lock unlock];}
}
static void cancelSource(void *info,CFRunLoopRef loop,CFStringRef mode) {
    MineSCStoreSource *s=info;[s->lock lock];
    @try {
        for(NSUInteger i=s->schedules.count;i>0;--i) {
            NSDictionary *e=[s->schedules objectAtIndex:i-1];
            if(e[@"loop"]==(id)loop && [e[@"mode"]isEqual:(id)mode]) {
                [e[@"timer"]invalidate];[s->schedules removeObjectAtIndex:i-1];
            }
        }
    } @finally {[s->lock unlock];}
}
static void performSource(void *p){[(MineSCStoreSource*)p deliver];}
CFRunLoopSourceRef SCDynamicStoreCreateRunLoopSource(CFAllocatorRef a,SCDynamicStoreRef ref,CFIndex order) {
    if(!systemAllocator(a)||![(id)ref isKindOfClass:MineSCDynamicStore.class]){storeError=kSCStatusInvalidArgument;return NULL;}
    MineSCStoreSource *s=[MineSCStoreSource new];s->store=[(id)ref retain];
    CFRunLoopSourceContext c={0,s,retainInfo,releaseInfo,NULL,NULL,NULL,scheduleSource,cancelSource,performSource};
    CFRunLoopSourceRef result=CFRunLoopSourceCreate(a,order,&c);s->source=result;[s release];
    storeError=result?kSCStatusOK:kSCStatusFailed;return result;
}
CFTypeRef SCDynamicStoreCopyValue(SCDynamicStoreRef session,CFStringRef key) {
    // A null session is the public one-shot query form.
    if((session && ![(id)session isKindOfClass:MineSCDynamicStore.class]) || ![(id)key isKindOfClass:NSString.class]) {
        storeError=kSCStatusInvalidArgument;return NULL;
    }
    if([(NSString*)key isEqual:@"State:/Network/Global/Proxies"])return (CFTypeRef)SCDynamicStoreCopyProxies(session);
    if ([(id)key isEqual:@"State:/Network/Global/DNS"]) {
        @autoreleasepool {
            NSDictionary *dns=dnsConfiguration();
            storeError=dns ? kSCStatusOK : kSCStatusNoKey;
            return (CFTypeRef)[dns copy];
        }
    }
    if([(NSString*)key hasPrefix:@"State:/Network/Interface"]) {
        @autoreleasepool {
            NSDictionary *all=interfaceSnapshot();if(!all){storeError=kSCStatusFailed;return NULL;}
            id value=all[(NSString*)key];storeError=value?kSCStatusOK:kSCStatusNoKey;return (CFTypeRef)[value copy];
        }
    }
    if(![(NSString*)key isEqual:@"State:/Network/Global/IPv4"]){storeError=kSCStatusNoKey;return NULL;}
    @autoreleasepool {
        struct mine_primary_ipv4 route;
        if(mine_network_primary_ipv4(&route)){storeError=errno==ENOENT?kSCStatusNoKey:kSCStatusFailed;return NULL;}
        NSString *interface=[NSString stringWithUTF8String:route.interface_name];
        if(!interface){storeError=kSCStatusFailed;return NULL;}
        NSMutableDictionary *values=[NSMutableDictionary dictionaryWithObject:interface forKey:@"PrimaryInterface"];
        if(route.flags&MINE_PRIMARY_HAS_GATEWAY) {
            char text[INET_ADDRSTRLEN];
            if(!inet_ntop(AF_INET,&route.gateway_network_order,text,sizeof(text))){storeError=kSCStatusFailed;return NULL;}
            values[@"Router"]=[NSString stringWithUTF8String:text];
        }
        storeError=kSCStatusOK;return (CFTypeRef)[values copy];
    }
}
CFArrayRef SCDynamicStoreCopyKeyList(SCDynamicStoreRef session, CFStringRef pattern) {
    if ((session && ![(id)session isKindOfClass:MineSCDynamicStore.class]) || ![(id)pattern isKindOfClass:NSString.class]) {
        storeError = kSCStatusInvalidArgument;
        return NULL;
    }
    @autoreleasepool {
        NSMutableArray *keys = [NSMutableArray array];
        NSDictionary *all = interfaceSnapshot();
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:(NSString *)pattern options:0 error:nil];
        NSArray *candidates = @[@"State:/Network/Global/IPv4", @"State:/Network/Global/DNS", @"State:/Network/Global/Proxies"];
        NSMutableSet *pool = [NSMutableSet setWithArray:candidates];
        if (all) [pool addObjectsFromArray:[all allKeys]];
        for (NSString *k in pool) {
            if (!regex || [regex firstMatchInString:k options:0 range:NSMakeRange(0, k.length)])
                [keys addObject:k];
        }
        storeError = kSCStatusOK;
        return (CFArrayRef)[keys copy];
    }
}
