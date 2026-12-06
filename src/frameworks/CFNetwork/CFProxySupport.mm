/* SPDX-License-Identifier: MIT -- Mine's existing URI/env path extended into one owned proxy snapshot. */
#include "../Foundation/MineURI.hpp"
#include "../Foundation/MineProxy.hpp"
#import <CFNetwork/CFProxySupport.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
#include <arpa/inet.h>
#include <charconv>
#include <errno.h>
#include <stdlib.h>
#include <strings.h>
using namespace mine::uri;
const CFStringRef kCFNetworkProxiesHTTPEnable=(CFStringRef)@"HTTPEnable";
const CFStringRef kCFNetworkProxiesHTTPProxy=(CFStringRef)@"HTTPProxy";
const CFStringRef kCFNetworkProxiesHTTPPort=(CFStringRef)@"HTTPPort";
const CFStringRef kCFNetworkProxiesHTTPSEnable = (CFStringRef)@"HTTPSEnable";
const CFStringRef kCFNetworkProxiesHTTPSPort = (CFStringRef)@"HTTPSPort";
const CFStringRef kCFNetworkProxiesHTTPSProxy = (CFStringRef)@"HTTPSProxy";
const CFStringRef kCFNetworkProxiesProxyAutoConfigEnable = (CFStringRef)@"ProxyAutoConfigEnable";
const CFStringRef kCFNetworkProxiesProxyAutoConfigURLString = (CFStringRef)@"ProxyAutoConfigURLString";
const CFStringRef kCFNetworkProxiesProxyAutoDiscoveryEnable = (CFStringRef)@"ProxyAutoDiscoveryEnable";
const CFStringRef kCFNetworkProxiesSOCKSEnable = (CFStringRef)@"SOCKSEnable";
const CFStringRef kCFNetworkProxiesSOCKSPort = (CFStringRef)@"SOCKSPort";
const CFStringRef kCFNetworkProxiesSOCKSProxy = (CFStringRef)@"SOCKSProxy";
namespace {
enum class Kind { HTTP,SOCKS };
struct Endpoint {Kind kind;std::string host;int port;};
const char *environment(const char *lower,const char *upper) {
    const char *value=getenv(lower);return value ? value : upper ? getenv(upper) : nullptr;
}
bool endpoint(const char *value,Endpoint &out) {
    std::string text(value);if(text.find("://")==std::string::npos)text.insert(0,"http://");
    auto uri=parse(text);
    if(!uri || !uri->scheme || !uri->host || uri->host->empty() ||
       (!uri->path.empty() && uri->path!="/") || uri->query || uri->fragment){errno=EINVAL;return false;}
    if(!strcasecmp(uri->scheme->c_str(),"http")){out.kind=Kind::HTTP;out.port=80;}
    else if(!strcasecmp(uri->scheme->c_str(),"socks5") || !strcasecmp(uri->scheme->c_str(),"socks5h")) {out.kind=Kind::SOCKS;out.port=1080;}
    else {errno=ENOTSUP;return false;}
    if(uri->port) {
        const char *start=uri->port->data(),*end=start+uri->port->size();
        auto parsed=std::from_chars(start,end,out.port);
        if(parsed.ec!=std::errc{} || parsed.ptr!=end || out.port<1 || out.port>65535){errno=EINVAL;return false;}
    }
    // Retain the existing Mine URI host representation; never publish URL user/password fields.
    out.host=*uri->host;return true;
}
bool put(NSMutableDictionary *values,NSString *prefix,const Endpoint &endpoint) {
    NSString *host=[NSString stringWithUTF8String:endpoint.host.c_str()];
    if(!host){errno=EINVAL;return false;}
    values[[prefix stringByAppendingString:@"Enable"]]=@1;
    values[[prefix stringByAppendingString:@"Proxy"]]=host;
    values[[prefix stringByAppendingString:@"Port"]]=@(endpoint.port);return true;
}
void addUnique(NSMutableArray *items,NSString *item) {if(![items containsObject:item])[items addObject:item];}
bool exclusions(const char *value,NSMutableDictionary *values) {
    if(!value)return true;
    NSMutableArray *items=[NSMutableArray array];View remaining(value);
    while(!remaining.empty()) {
        size_t comma=remaining.find(',');View token=remaining.substr(0,comma);
        remaining=comma==View::npos ? View{} : remaining.substr(comma+1);
        while(!token.empty() && (token.front()==' '||token.front()=='\t'))token.remove_prefix(1);
        while(!token.empty() && (token.back()==' '||token.back()=='\t'))token.remove_suffix(1);
        if(token.empty())continue;
        if(token=="*"){[items removeAllObjects];[items addObject:@"*"];break;}
        std::string text(token);unsigned char address[16];
        if(text.front()=='[' && text.back()==']')text=text.substr(1,text.size()-2);
        size_t slash=text.find('/');bool literal=false;
        if(slash!=std::string::npos) {
            std::string ip=text.substr(0,slash);int bits=-1;
            const char *start=text.data()+slash+1,*end=text.data()+text.size();auto n=std::from_chars(start,end,bits);
            int maximum=inet_pton(AF_INET,ip.c_str(),address)==1?32:inet_pton(AF_INET6,ip.c_str(),address)==1?128:-1;
            if(n.ec!=std::errc{}||n.ptr!=end||bits<0||bits>maximum){errno=EINVAL;return false;}literal=true;
        } else if(inet_pton(AF_INET,text.c_str(),address)==1||inet_pton(AF_INET6,text.c_str(),address)==1)literal=true;
        if(!literal) {
            // Port-specific bypass cannot be represented by a native hostname-pattern key.
            if(text.find(':')!=std::string::npos || text.find_first_of("/\\?#@ \t\r\n")!=std::string::npos){errno=ENOTSUP;return false;}
            if(text.starts_with("*."))text.erase(0,2);else if(text.starts_with('.'))text.erase(0,1);
            if(text.empty() || text.find('*')!=std::string::npos){errno=EINVAL;return false;}
        }
        NSString *name=[NSString stringWithUTF8String:text.c_str()];if(!name){errno=EINVAL;return false;}
        addUnique(items,name);
        if(!literal)addUnique(items,[@"*." stringByAppendingString:name]);
    }
    values[@"ExceptionsList"]=[[items copy] autorelease];return true;
}
} // namespace
CFDictionaryRef CFNetworkCopySystemProxySettings(void) {
    @autoreleasepool {
        NSMutableDictionary *values=[NSMutableDictionary dictionary];
        const char *all=environment("all_proxy","ALL_PROXY");Endpoint fallback{};bool hasFallback=all&&*all;
        if(hasFallback && !endpoint(all,fallback))return NULL;
        if(hasFallback && fallback.kind==Kind::SOCKS && !put(values,@"SOCKS",fallback))return NULL;
        struct Protocol {const char *lower,*upper;NSString *key;};
        const Protocol protocols[]={{"http_proxy",nullptr,@"HTTP"},{"https_proxy","HTTPS_PROXY",@"HTTPS"},{"ftp_proxy","FTP_PROXY",@"FTP"}};
        for(const auto &protocol:protocols) {
            // HTTP_PROXY remains ignored, preserving Mine's original lower-case HTTP contract.
            const char *value=environment(protocol.lower,protocol.upper);
            if(value) {
                if(!*value){values[[protocol.key stringByAppendingString:@"Enable"]]=@0;continue;}
                Endpoint specific{};if(!endpoint(value,specific))return NULL;
                if(specific.kind!=Kind::HTTP){errno=ENOTSUP;return NULL;}
                if(!put(values,protocol.key,specific))return NULL;
            } else if(hasFallback && fallback.kind==Kind::HTTP) {
                if(!put(values,protocol.key,fallback))return NULL;
            }
        }
        if(!exclusions(environment("no_proxy","NO_PROXY"),values))return NULL;
        return (CFDictionaryRef)[values copy];
    }
}
CFArrayRef CFNetworkCopyProxiesForURL(CFURLRef target,CFDictionaryRef preferences) {
    @autoreleasepool {
        NSURL *url=(NSURL *)target;
        NSDictionary *settings=(NSDictionary *)preferences;
        if (![url isKindOfClass:NSURL.class] || ![settings isKindOfClass:NSDictionary.class]) return NULL;
        NSMutableArray *entries=[NSMutableArray array];
        NSString *host=url.host.lowercaseString;
        if (host.length && !mine::proxy::bypassProxy(settings,host)) {
            if (mine::proxy::proxyFlag(settings,@"ProxyAutoConfigEnable")) {
                NSString *script=settings[@"ProxyAutoConfigJavaScript"];
                NSString *source=settings[(id)kCFNetworkProxiesProxyAutoConfigURLString];
                if ([script isKindOfClass:NSString.class] && script.length)
                    [entries addObject:@{(id)kCFProxyTypeKey:(id)kCFProxyTypeAutoConfigurationJavaScript,
                                         (id)kCFProxyAutoConfigurationJavaScriptKey:script}];
                if ([source isKindOfClass:NSString.class] && source.length) {
                    NSURL *pac=[NSURL URLWithString:source];
                    if (pac.scheme.length) [entries addObject:@{(id)kCFProxyTypeKey:(id)kCFProxyTypeAutoConfigurationURL,
                                                                (id)kCFProxyAutoConfigurationURLKey:pac}];
                }
            }
            NSString *protocol=url.scheme.uppercaseString;
            NSDictionary *types=@{@"HTTP":(id)kCFProxyTypeHTTP,@"HTTPS":(id)kCFProxyTypeHTTPS,
                                  @"FTP":(id)kCFProxyTypeFTP,@"SOCKS":(id)kCFProxyTypeSOCKS};
            NSArray *order=protocol && types[protocol] && ![protocol isEqual:@"SOCKS"] ? @[protocol,@"SOCKS"] : @[@"SOCKS"];
            for (NSString *prefix in order) {
                if (!mine::proxy::proxyFlag(settings,[prefix stringByAppendingString:@"Enable"])) continue;
                NSString *name=settings[[prefix stringByAppendingString:@"Proxy"]];
                id port=settings[[prefix stringByAppendingString:@"Port"]];
                if (![name isKindOfClass:NSString.class] || !name.length) continue;
                if (!port) port=[prefix isEqual:@"SOCKS"] ? @1080 : [prefix isEqual:@"FTP"] ? @21 : @80;
                if (![port isKindOfClass:NSNumber.class] || [port integerValue]<1 || [port integerValue]>65535) continue;
                [entries addObject:@{(id)kCFProxyTypeKey:types[prefix],(id)kCFProxyHostNameKey:name,
                                     (id)kCFProxyPortNumberKey:port}];
            }
        }
        if (!entries.count) [entries addObject:@{(id)kCFProxyTypeKey:(id)kCFProxyTypeNone}];
        return (CFArrayRef)[entries copy];
    }
}
