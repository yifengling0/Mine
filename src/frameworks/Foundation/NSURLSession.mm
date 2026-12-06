/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineRunLoop.h"
#import "MineURLTransfer.h"
#include "MineProxy.hpp"
#include <Block.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSURLSession.h>
#include <algorithm>
#include <arpa/inet.h>
#include <charconv>
#include <copyfile.h>
#include <cstring>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/http_abi.h>
#include <mine/network_state_abi.h>
#include <stdio.h>
#include <string_view>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <vector>
const int64_t NSURLSessionTransferSizeUnknown = -1;
NSString *const NSURLErrorFailingURLErrorKey = @"NSErrorFailingURLKey",
                *const NSURLErrorFailingURLStringErrorKey = @"NSErrorFailingURLStringKey",
                *const NSURLErrorFailingURLPeerTrustErrorKey = @"NSURLErrorFailingURLPeerTrustErrorKey";
NSString *const NSURLErrorBackgroundTaskCancelledReasonKey = @"NSURLErrorBackgroundTaskCancelledReasonKey";
NSString *const NSURLSessionDownloadTaskResumeData = @"NSURLSessionDownloadTaskResumeData";
static constexpr NSUInteger maxDownloadResumeData = 64 * 1024;

@interface NSURLSession (MineConnections)
- (NSInteger)mineAcquireConnectionForHost:(NSString *)host deadline:(double)deadline cancelled:(BOOL (^)(void))cancelled;
- (void)mineReleaseConnectionForHost:(NSString *)host;
@end

namespace {
using DataReply = void (^)(NSData *, NSURLResponse *, NSError *);
using FileReply = void (^)(NSURL *, NSURLResponse *, NSError *);
NSError *networkError(NSInteger code, NSURL *url, NSString *message) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (url) {
        info[NSURLErrorFailingURLErrorKey] = url;
        info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString;
    }
    if (message.length)
        info[NSLocalizedDescriptionKey] = message;
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}
NSString *trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
NSDictionary *parseHeaders(const mine_http_response &reply, NSMutableArray *cookies) {
    NSString *text = [[[NSString alloc] initWithBytes:reply.headers
                                               length:reply.header_length
                                             encoding:NSISOLatin1StringEncoding] autorelease];
    NSMutableDictionary *headers = [NSMutableDictionary dictionary],
                        *names = [NSMutableDictionary dictionary];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSRange colon = [line rangeOfString:@":" options:NSLiteralSearch];
        if (colon.location == NSNotFound || !colon.location)
            continue;
        NSString *key = [line substringToIndex:colon.location], *lower = key.lowercaseString,
                 *value = trim([line substringFromIndex:colon.location + 1]);
        if ([lower isEqual:@"set-cookie"])
            [cookies addObject:value];
        NSString *canonical = names[lower];
        if (!canonical) {
            names[lower] = key;
            headers[key] = value;
        } else
            headers[canonical] = [headers[canonical] stringByAppendingFormat:@", %@", value];
    }
    return headers;
}
bool sameOrigin(NSURL *a, NSURL *b) {
    NSString *lhs = a.scheme.lowercaseString, *rhs = b.scheme.lowercaseString;
    NSInteger p = a.port ? a.port.integerValue : ([lhs isEqual:@"https"] ? 443 : 80),
              q = b.port ? b.port.integerValue : ([rhs isEqual:@"https"] ? 443 : 80);
    return [lhs isEqual:rhs] && [a.host.lowercaseString isEqual:b.host.lowercaseString] && p == q;
}
bool http(NSURL *u) {
    NSString *s = u.scheme.lowercaseString;
    return u.host.length && ([s isEqual:@"http"] || [s isEqual:@"https"]);
}
bool defaultRouteUsesCellular() {
    mine_network_path route = {};
    // The snapshot reports the default-route summary even when the caller
    // provides no interface-list storage.
    mine_network_path_snapshot(&route, nullptr, 0);
    return route.version == MINE_NETWORK_PATH_VERSION &&
           (route.used_types & (1u << MINE_NETWORK_TYPE_CELLULAR));
}
using mine::proxy::bypassProxy;
using mine::proxy::proxyFlag;
bool applyProxy(NSDictionary *settings, NSURL *url, mine_http_request &request) {
    if(!settings)return true;
    request.proxy_kind=MINE_HTTP_PROXY_DIRECT;
    if(bypassProxy(settings,url.host.lowercaseString))return true;
    if(proxyFlag(settings,@"ProxyAutoConfigEnable") || proxyFlag(settings,@"ProxyAutoDiscoveryEnable"))return false;
    bool secure=[url.scheme.lowercaseString isEqual:@"https"];
    NSString *prefix=secure ? @"HTTPS" : @"HTTP";
    request.proxy_kind=MINE_HTTP_PROXY_HTTP;
    if(!proxyFlag(settings,[prefix stringByAppendingString:@"Enable"])) {
        prefix=@"SOCKS";
        request.proxy_kind=MINE_HTTP_PROXY_SOCKS5;
        if(!proxyFlag(settings,@"SOCKSEnable")) {
            request.proxy_kind=MINE_HTTP_PROXY_DIRECT;
            return true;
        }
    }
    NSString *host=settings[[prefix stringByAppendingString:@"Proxy"]];
    if(![host isKindOfClass:NSString.class] || !host.length ||
       [host rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound ||
       [host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/@\\?#"]].location!=NSNotFound)
        return false;
    if([host containsString:@":"]) {
        if([host hasPrefix:@"["] && [host hasSuffix:@"]"])
            host=[host substringWithRange:NSMakeRange(1,host.length-2)];
        unsigned char address[16];
        if(inet_pton(AF_INET6,host.UTF8String,address)!=1)return false;
        host=[NSString stringWithFormat:@"[%@]",host];
    }
    NSNumber *port=settings[[prefix stringByAppendingString:@"Port"]];
    NSInteger number=port && [port isKindOfClass:NSNumber.class] ? port.integerValue : (port ? 0 :
        (request.proxy_kind==MINE_HTTP_PROXY_SOCKS5 ? 1080 : (secure ? 443 : 80)));
    if(number<1 || number>65535)return false;
    request.proxy_host=host.UTF8String;
    request.proxy_port=(int32_t)number;
    return true;
}
double monotonicTime() {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
}
struct TransferClient {
    id<MineURLTransferClient> observer;
    NSURL *url;
    bool discard=false;
    NSError *exception=nil;
};
int streamHeaders(void *context,const mine_http_response *response) {
    auto &client=*static_cast<TransferClient *>(context);
    @try {
        if(response->status<200)return 1;
        NSMutableArray *cookies=[NSMutableArray array];
        NSDictionary *headers=parseHeaders(*response,cookies);
        NSHTTPURLResponse *value=[[[NSHTTPURLResponse alloc] initWithURL:client.url
            statusCode:response->status HTTPVersion:nil headerFields:headers] autorelease];
        client.discard=[value valueForHTTPHeaderField:@"Location"].length &&
            (response->status==301 || response->status==302 || response->status==303 || response->status==307 || response->status==308);
        return client.discard || [client.observer mineReceiveResponse:value];
    } @catch(NSException *error) {
        client.exception=networkError(NSURLErrorUnknown,client.url,error.reason);return 0;
    }
}
int streamBytes(void *context,const void *bytes,size_t length) {
    auto &client=*static_cast<TransferClient *>(context);
    @try { return client.discard || [client.observer mineReceiveBytes:bytes length:length]; }
    @catch(NSException *error) {
        client.exception=networkError(NSURLErrorUnknown,client.url,error.reason);return 0;
    }
}
NSData *transfer(NSURLRequest *initial, NSURLSessionConfiguration *config, uintptr_t handle,
                 int output, void (^progress)(NSURLRequest *), NSURLResponse **response,
                 NSError **err, id<MineURLTransferClient> observer=nil, NSURLSession *session=nil,
                 BOOL (^cancelled)(void)=nil) {
    NSMutableURLRequest *request = [[initial mutableCopy] autorelease];
    auto failure = [&](NSInteger code, NSString *message) -> NSData * {
        if (err)
            *err = networkError(code, request.URL, message);
        return nil;
    };
    if (!request.URL)
        return failure(NSURLErrorBadURL, @"Missing request URL");
    if (!handle)
        return failure(NSURLErrorUnknown, @"Unavailable HTTP transport");
    if(observer){
        NSURLRequest *changed=[observer mineWillSendRequest:request redirectResponse:nil];
        if(!changed)return failure(NSURLErrorCancelled,nil);
        request=[[changed mutableCopy] autorelease];
    }
    for (NSString *k in config.HTTPAdditionalHeaders)
        if (![request valueForHTTPHeaderField:k])
            [request setValue:[config.HTTPAdditionalHeaders[k] description] forHTTPHeaderField:k];
    double deadline = monotonicTime() + config.timeoutIntervalForResource;
    for (unsigned redirects = 0; redirects <= 20; redirects++) {
        if (progress)
            progress(request);
        NSURL *u = request.URL.absoluteURL;
        if (!redirects && u.fileURL) {
            if (u.host.length && ![u.host.lowercaseString isEqual:@"localhost"])
                return failure(NSURLErrorUnsupportedURL, @"Non-local file URL");
            if (![request.HTTPMethod isEqual:@"GET"] && ![request.HTTPMethod isEqual:@"HEAD"])
                return failure(NSURLErrorUnsupportedURL, @"Unsupported file URL method");
            NSError *fileError = nil;
            NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:u.path
                                                                                 error:&fileError];
            if (!attrs)
                return failure(NSURLErrorFileDoesNotExist, fileError.localizedDescription);
            NSURLResponse *value=[[[NSURLResponse alloc] initWithURL:u
                                                       MIMEType:nil
                                          expectedContentLength:attrs.fileSize
                                               textEncodingName:nil] autorelease];
            if (response)*response=value;
            if(observer && ![observer mineReceiveResponse:value])return failure(NSURLErrorCancelled,nil);
            if ([request.HTTPMethod isEqual:@"HEAD"])
                return [NSData data];
            if(observer){
                int fd=open(u.fileSystemRepresentation,O_RDONLY|O_CLOEXEC);
                if(fd<0)return failure(NSURLErrorFileDoesNotExist,@"Unable to open file");
                BOOL ok=YES;ssize_t n=0;char bytes[32768];
                @try {
                    while((n=read(fd,bytes,sizeof(bytes)))!=0){
                        if(n<0){if(errno==EINTR)continue;ok=NO;break;}
                        if(![observer mineReceiveBytes:bytes length:n]){ok=NO;break;}
                    }
                } @finally { close(fd); }
                return ok ? [NSData data] : failure(NSURLErrorCannotWriteToFile,@"File transfer interrupted");
            }
            if (output >= 0) {
                int fd = open(u.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
                if (fd < 0)
                    return failure(NSURLErrorFileDoesNotExist, @"Unable to open file");
                int rc = fcopyfile(fd, output, NULL, COPYFILE_DATA);
                close(fd);
                return rc ? failure(NSURLErrorCannotWriteToFile, @"Unable to copy download")
                          : [NSData data];
            }
            NSData *data = [NSData dataWithContentsOfFile:u.path options:(NSDataReadingOptions)0 error:&fileError];
            return data ?: failure(NSURLErrorFileDoesNotExist, fileError.localizedDescription);
        }
        if (!http(u))
            return failure(NSURLErrorUnsupportedURL,
                           @"Unsupported URL scheme or missing HTTP host");
        if ((!config.allowsCellularAccess || !request.allowsCellularAccess) && defaultRouteUsesCellular())
            return failure(NSURLErrorDataNotAllowed, @"Cellular network access is disabled");
        BOOL useCookies = config.HTTPShouldSetCookies && request.HTTPShouldHandleCookies &&
                          config.HTTPCookieStorage;
        NSMutableURLRequest *wire = [[request mutableCopy] autorelease];
        if (useCookies && ![wire valueForHTTPHeaderField:@"Cookie"]) {
            NSString *s =
                [NSHTTPCookie requestHeaderFieldsWithCookies:[config.HTTPCookieStorage
                                                                 cookiesForURL:u]][@"Cookie"];
            if (s)
                [wire setValue:s forHTTPHeaderField:@"Cookie"];
        }
        NSDictionary *fields = wire.allHTTPHeaderFields;
        std::vector<mine_http_header> headers;
        for (NSString *k in fields)
            headers.push_back({k.UTF8String, [(NSString *)fields[k] UTF8String]});
        double timeout = request.timeoutInterval > 0 ? request.timeoutInterval
                                                     : config.timeoutIntervalForRequest;
        if (config.timeoutIntervalForResource > 0) {
            double remaining = deadline - monotonicTime();
            if (remaining <= 0)
                return failure(NSURLErrorTimedOut, @"Resource timeout expired");
            timeout = timeout > 0 ? std::min(timeout, remaining) : remaining;
        }
        NSData *body = wire.HTTPBody;
        const char *certificateFile = getenv("SSL_CERT_FILE");
        TransferClient client={observer,u};
        mine_http_client callbacks={&client,streamHeaders,streamBytes};
        mine_http_request spec = {u.absoluteString.UTF8String,
                                  wire.HTTPMethod.UTF8String,
                                  headers.data(),
                                  headers.size(),
                                  body.bytes,
                                  body.length,
                                  body != nil,
                                  output,
                                  timeout,
                                  certificateFile};
        if(!applyProxy(config.connectionProxyDictionary,u,spec))
            return failure(NSURLErrorCannotConnectToHost,@"Unsupported or invalid proxy configuration");
        if (output >= 0 && !observer && (ftruncate(output, 0) || lseek(output, 0, SEEK_SET) < 0))
            return failure(NSURLErrorCannotWriteToFile, @"Unable to reset download");
        mine_http_response reply = {};
        NSString *host = [u.host.lowercaseString copy];
        double connectionDeadline = session && spec.timeout > 0 ? monotonicTime() + spec.timeout : 0;
        NSInteger acquire = [session mineAcquireConnectionForHost:host deadline:connectionDeadline cancelled:cancelled];
        if (acquire) {
            [host release];
            return failure(acquire,nil);
        }
        int rc;
        @try {
            if (connectionDeadline > 0) {
                spec.timeout = connectionDeadline - monotonicTime();
                if (spec.timeout <= 0) return failure(NSURLErrorTimedOut,nil);
            }
            rc = observer ? mine_http_perform_stream(handle,&spec,&reply,&callbacks)
                          : mine_http_perform(handle,&spec,&reply);
        } @finally {
            [session mineReleaseConnectionForHost:host];
            [host release];
        }
        if(client.exception){if(err)*err=client.exception;return nil;}
        if (rc)
            return failure(rc, reply.diagnostic ? [NSString stringWithUTF8String:reply.diagnostic]
                                                : nil);
        NSMutableArray *rawCookies = [NSMutableArray array];
        NSDictionary *h = parseHeaders(reply, rawCookies);
        NSHTTPURLResponse *r = [[[NSHTTPURLResponse alloc] initWithURL:u
                                                            statusCode:reply.status
                                                           HTTPVersion:nil
                                                          headerFields:h] autorelease];
        if (useCookies && rawCookies.count) {
            NSArray *cookies =
                [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie" : rawCookies}
                                                       forURL:u];
            NSURL *main = request.mainDocumentURL ?: initial.URL;
            if (session)
                [config.HTTPCookieStorage mineSetCookies:cookies forURL:u mainDocumentURL:main configuration:config];
            else
                [config.HTTPCookieStorage setCookies:cookies forURL:u mainDocumentURL:main];
        }
        NSString *location = [r valueForHTTPHeaderField:@"Location"];
        if (location.length && (reply.status == 301 || reply.status == 302 || reply.status == 303 ||
                                reply.status == 307 || reply.status == 308)) {
            NSURL *dest = [NSURL URLWithString:location relativeToURL:u].absoluteURL;
            if (!http(dest))
                return failure(NSURLErrorBadURL, @"Invalid HTTP redirect");
            if (!sameOrigin(u, dest))
                for (NSString *sensitive in
                     @[ @"Authorization", @"Cookie", @"Proxy-Authorization", @"Host" ])
                    [request setValue:nil forHTTPHeaderField:sensitive];
            if ((reply.status == 303 && ![request.HTTPMethod isEqual:@"HEAD"]) ||
                ((reply.status == 301 || reply.status == 302) &&
                 [request.HTTPMethod isEqual:@"POST"])) {
                request.HTTPMethod = @"GET";
                request.HTTPBody = nil;
                for (NSString *key in @[ @"Content-Length", @"Content-Type", @"Transfer-Encoding" ])
                    [request setValue:nil forHTTPHeaderField:key];
            }
            request.URL = dest;
            if(observer){
                NSURLRequest *changed=[observer mineWillSendRequest:request redirectResponse:r];
                if(!changed)return failure(NSURLErrorCancelled,nil);
                request=[[changed mutableCopy] autorelease];
            }
            continue;
        }
        if (response)
            *response = r;
        return output >= 0 ? [NSData data] : [NSData dataWithBytes:reply.data length:reply.length];
    }
    return failure(NSURLErrorHTTPTooManyRedirects, @"Too many HTTP redirects");
}
} // namespace
NSData *mineURLTransfer(NSURLRequest *request,NSURLSessionConfiguration *configuration,
    uintptr_t handle,id<MineURLTransferClient> client,NSURLResponse **response,NSError **error) {
    return transfer(request,configuration,handle,-1,nil,response,error,client);
}

@interface MineDownloadResume : NSObject {
  @public
    NSURLRequest *request;
    NSURL *resource;
    NSString *identifier, *validator;
    int64_t offset;
}
@end

static NSString *downloadPartialPath(NSString *identifier) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:[@"mine-download-resume-" stringByAppendingString:identifier]];
}

static MineDownloadResume *readDownloadResume(NSData *data) {
    if (![data isKindOfClass:NSData.class] || !data.length || data.length > maxDownloadResumeData) return nil;
    NSDictionary *fields = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    if (![fields isKindOfClass:NSDictionary.class] || ![fields[@"MineDownloadResumeVersion"] isEqual:@1]) return nil;
    for (NSString *key in @[@"requestURL",@"resourceURL",@"file",@"validator"])
        if (![fields[key] isKindOfClass:NSString.class] || ![fields[key] length]) return nil;
    if (![fields[@"offset"] isKindOfClass:NSNumber.class] || [fields[@"offset"] longLongValue] <= 0) return nil;
    NSUUID *uuid = [[[NSUUID alloc] initWithUUIDString:fields[@"file"]] autorelease];
    NSURL *url = [NSURL URLWithString:fields[@"requestURL"]];
    NSURL *resource = [NSURL URLWithString:fields[@"resourceURL"]];
    if (!uuid || !http(url) || !http(resource)) return nil;
    NSDictionary *headers = fields[@"headers"];
    if (headers && ![headers isKindOfClass:NSDictionary.class]) return nil;
    NSMutableURLRequest *request = [[[NSMutableURLRequest alloc] initWithURL:url] autorelease];
    for (NSString *key in headers) {
        NSString *value = headers[key];
        if (![key isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class] ||
            [key rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
            [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return nil;
        [request setValue:value forHTTPHeaderField:key];
    }
    NSString *validator = fields[@"validator"];
    if ([validator rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return nil;
    MineDownloadResume *resume = [[[MineDownloadResume alloc] init] autorelease];
    resume->request = [request copy];
    resume->resource = [resource retain];
    resume->identifier = [uuid.UUIDString copy];
    resume->validator = [validator copy];
    resume->offset = [fields[@"offset"] longLongValue];
    return resume;
}

@implementation MineDownloadResume
- (void)dealloc {
    [request release]; [resource release]; [identifier release]; [validator release];
    [super dealloc];
}
@end

typedef void (^ResumeReply)(NSData *);
@interface NSURLSessionTask (MineDownload)
- (void)mineSetDownloadResume:(MineDownloadResume *)resume;
- (void)mineCancelWithResumeReply:(ResumeReply)reply;
- (void)mineDownloadExpected:(int64_t)total offset:(int64_t)offset resumed:(BOOL)resumed;
- (void)mineDownloadWrote:(int64_t)written total:(int64_t)total;
@end

@interface MineDownloadStream : NSObject <MineURLTransferClient> {
  @public
    NSURLSessionTask *task;
    MineDownloadResume *resume;
    NSURLResponse *response;
    NSString *validator;
    int fd;
    int64_t received, expected, reported;
    double reportTime;
    NSInteger error;
    BOOL canResume, requestedRange;
}
@end

static NSString *downloadValidator(NSHTTPURLResponse *response) {
    NSString *tag = [response valueForHTTPHeaderField:@"ETag"];
    if (tag.length >= 2 && [tag hasPrefix:@"\""] && [tag hasSuffix:@"\""]) return tag;
    return [response valueForHTTPHeaderField:@"Last-Modified"];
}

static bool readContentRange(NSString *header, int64_t expectedStart, int64_t &total) {
    std::string_view range(header.UTF8String ?: "");
    if (!range.starts_with("bytes ")) return false;
    range.remove_prefix(6);
    int64_t start, end;
    const char *limit = range.data() + range.size();
    auto a = std::from_chars(range.data(), limit, start);
    if (a.ec != std::errc{} || a.ptr == limit || *a.ptr != '-' || start != expectedStart) return false;
    auto b = std::from_chars(a.ptr + 1, limit, end);
    if (b.ec != std::errc{} || b.ptr == limit || *b.ptr != '/' || end < start) return false;
    auto c = std::from_chars(b.ptr + 1, limit, total);
    return c.ec == std::errc{} && c.ptr == limit && total > 0 && end == total - 1;
}

@implementation MineDownloadStream
- (NSURLRequest *)mineWillSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)redirect {
    NSMutableURLRequest *wire = [[request mutableCopy] autorelease];
    if (resume && received) {
        requestedRange = [request.URL.absoluteURL isEqual:resume->resource];
        NSString *range = requestedRange ? [NSString stringWithFormat:@"bytes=%lld-", (long long)received] : nil;
        [wire setValue:range forHTTPHeaderField:@"Range"];
        [wire setValue:requestedRange ? resume->validator : nil forHTTPHeaderField:@"If-Range"];
    }
    if (![wire valueForHTTPHeaderField:@"Accept-Encoding"] && http(wire.URL))
        [wire setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    return wire;
}
- (BOOL)mineReceiveResponse:(NSURLResponse *)value {
    [value retain]; [response release]; response = value;
    NSHTTPURLResponse *httpResponse = [value isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)value : nil;
    NSInteger status = httpResponse.statusCode;
    BOOL resumed = requestedRange && received > 0 && status == 206;
    expected = value.expectedContentLength;
    NSString *newValidator = downloadValidator(httpResponse);
    NSString *encoding = [httpResponse valueForHTTPHeaderField:@"Content-Encoding"].lowercaseString;
    BOOL identity = !encoding.length || [encoding isEqual:@"identity"];
    if (resumed) {
        if (!readContentRange([httpResponse valueForHTTPHeaderField:@"Content-Range"],received,expected) ||
            !identity || (newValidator.length && ![newValidator isEqual:resume->validator])) {
            error = NSURLErrorBadServerResponse;
            return NO;
        }
        newValidator = newValidator ?: resume->validator;
    } else if (received) {
        if (requestedRange && status == 416) {
            error = NSURLErrorCannotResume;
            return NO;
        }
        if (ftruncate(fd,0) || lseek(fd,0,SEEK_SET) < 0) {
            error = NSURLErrorCannotWriteToFile;
            return NO;
        }
        received = 0;
    }
    [newValidator retain]; [validator release]; validator = newValidator;
    NSString *range = [httpResponse valueForHTTPHeaderField:@"Accept-Ranges"].lowercaseString;
    canResume = identity && newValidator.length && (resumed || (status == 200 && [range isEqual:@"bytes"]));
    reported = received;
    [task mineDownloadExpected:expected offset:received resumed:resumed];
    return YES;
}
- (BOOL)mineReceiveBytes:(const void *)bytes length:(NSUInteger)length {
    if (length > (uint64_t)(INT64_MAX - received) || (requestedRange && expected >= 0 &&
        (received > expected || length > (uint64_t)(expected - received)))) {
        error = NSURLErrorBadServerResponse;
        return NO;
    }
    const char *cursor = static_cast<const char *>(bytes);
    while (length) {
        ssize_t written = write(fd,cursor,length);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) { error = NSURLErrorCannotWriteToFile; return NO; }
        cursor += written; length -= written; received += written;
    }
    double now = monotonicTime();
    if (received - reported >= 128 * 1024 || now - reportTime >= 0.1 || received == expected) {
        [task mineDownloadWrote:received-reported total:received];
        reported = received; reportTime = now;
    }
    return YES;
}
- (void)dealloc { [response release]; [validator release]; [super dealloc]; }
@end

static NSData *saveDownloadResume(NSURLRequest *request, MineDownloadStream *stream, NSURL *file) {
    if (!stream->canResume || stream->received <= 0 || (stream->expected > 0 && stream->received >= stream->expected) ||
        !http(request.URL) || ![request.HTTPMethod isEqual:@"GET"] || request.HTTPBody ||
        [request valueForHTTPHeaderField:@"Range"] || !stream->response.URL.absoluteString) return nil;
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSDictionary *fields = @{@"MineDownloadResumeVersion":@1, @"file":identifier,
        @"requestURL":request.URL.absoluteString, @"resourceURL":stream->response.URL.absoluteString,
        @"headers":request.allHTTPHeaderFields ?: @{}, @"validator":stream->validator, @"offset":@(stream->received)};
    NSData *token = [NSPropertyListSerialization dataWithPropertyList:fields format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!token || token.length > maxDownloadResumeData ||
        rename(file.fileSystemRepresentation,downloadPartialPath(identifier).fileSystemRepresentation)) return nil;
    return token;
}

static int claimDownloadPartial(MineDownloadResume *resume, NSURL *temporary) {
    const char *source = downloadPartialPath(resume->identifier).fileSystemRepresentation;
    const char *target = temporary.fileSystemRepresentation;
    int fd = open(source,O_RDWR | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    struct stat info;
    struct stat current;
    if (fstat(fd,&info) || !S_ISREG(info.st_mode) || info.st_uid != geteuid() || (info.st_mode & 077) ||
        info.st_nlink != 1 || info.st_size != resume->offset || lseek(fd,resume->offset,SEEK_SET) < 0 ||
        lstat(source,&current) || current.st_dev != info.st_dev || current.st_ino != info.st_ino || rename(source,target)) {
        close(fd);
        return -1;
    }
    return fd;
}

@implementation NSURLSessionConfiguration
- (instancetype)init {
    if ((self = [super init])) {
        _timeoutIntervalForRequest = 60;
        _timeoutIntervalForResource = 7 * 24 * 3600;
        _HTTPShouldSetCookies = YES;
        _HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
        _HTTPMaximumConnectionsPerHost = 6;
        _allowsCellularAccess = YES;
        _HTTPCookieStorage = [NSHTTPCookieStorage.sharedHTTPCookieStorage retain];
    }
    return self;
}
+ (NSURLSessionConfiguration *)defaultSessionConfiguration {
    return [[[self alloc] init] autorelease];
}
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration {
    NSURLSessionConfiguration *c = [self defaultSessionConfiguration];
    c.HTTPCookieStorage = [[[NSHTTPCookieStorage alloc] init] autorelease];
    return c;
}
- (id)copyWithZone:(NSZone *)z {
    NSURLSessionConfiguration *c = [[[self class] alloc] init];
    c.timeoutIntervalForRequest = _timeoutIntervalForRequest;
    c.timeoutIntervalForResource = _timeoutIntervalForResource;
    c.HTTPShouldSetCookies = _HTTPShouldSetCookies;
    c.HTTPShouldUsePipelining = _HTTPShouldUsePipelining;
    c.HTTPCookieAcceptPolicy = _HTTPCookieAcceptPolicy;
    c.HTTPMaximumConnectionsPerHost = _HTTPMaximumConnectionsPerHost;
    c.allowsCellularAccess = _allowsCellularAccess;
    c.HTTPCookieStorage = _HTTPCookieStorage;
    c.HTTPAdditionalHeaders = _HTTPAdditionalHeaders;
    c.connectionProxyDictionary = _connectionProxyDictionary;
    c.protocolClasses = _protocolClasses;
    c.requestCachePolicy = _requestCachePolicy;
    return c;
}
- (void)dealloc {
    [_HTTPCookieStorage release];
    [_HTTPAdditionalHeaders release];
    [_connectionProxyDictionary release];
    [_protocolClasses release];
    [super dealloc];
}
@end
@interface NSURLSessionTask (MineSession)
- (instancetype)mineInit:(NSURLSession *)session
                 request:(NSURLRequest *)request
              identifier:(NSUInteger)number
               dataReply:(DataReply)dataReply
               fileReply:(FileReply)fileReply;
@end
@interface NSURLSession (MineTasks)
- (void)mineFinished:(NSURLSessionTask *)task;
@end
@interface NSURLSessionUploadTask : NSURLSessionDataTask
@end
@implementation NSURLSession {
    NSURLSessionConfiguration *_config;
    NSMutableSet *_tasks;
    NSCondition *_connectionCondition;
    NSMutableDictionary<NSString *, NSNumber *> *_hostConnections;
    NSUInteger _serial;
    BOOL _closed, _notified;
}
static NSURLSession *shared;
+ (NSURLSession *)sharedSession {
    @synchronized(NSURLSession.class) {
        if (!shared)
            shared = [[self
                sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration]
                retain];
        return shared;
    }
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c {
    return [self sessionWithConfiguration:c delegate:nil delegateQueue:nil];
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c
                                  delegate:(id<NSURLSessionDelegate>)d
                             delegateQueue:(NSOperationQueue *)q {
    if (!c)
        mineRaise(NSInvalidArgumentException, @"Missing session configuration");
    NSURLSession *s = [[[self alloc] init] autorelease];
    s->_config = [c copy];
    s->_delegate = [d retain];
    s->_delegateQueue = q ? [q retain] : [NSOperationQueue new];
    if (!q)
        s->_delegateQueue.maxConcurrentOperationCount = 1;
    s->_tasks = [NSMutableSet new];
    s->_connectionCondition = [NSCondition new];
    s->_hostConnections = [NSMutableDictionary new];
    return s;
}
- (NSInteger)mineAcquireConnectionForHost:(NSString *)host deadline:(double)deadline cancelled:(BOOL (^)(void))cancelled {
    [_connectionCondition lock];
    @try {
        NSInteger limit = std::max(1L, (long)_config.HTTPMaximumConnectionsPerHost);
        for (;;) {
            if (cancelled && cancelled()) return NSURLErrorCancelled;
            double remaining = deadline > 0 ? deadline - monotonicTime() : 0.1;
            if (remaining <= 0) return NSURLErrorTimedOut;
            NSInteger active = _hostConnections[host].integerValue;
            if (active < limit) {
                _hostConnections[host] = @(active + 1);
                return 0;
            }
            [_connectionCondition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:std::min(0.1,remaining)]];
        }
    } @finally { [_connectionCondition unlock]; }
}
- (void)mineReleaseConnectionForHost:(NSString *)host {
    [_connectionCondition lock];
    @try {
        NSInteger active = _hostConnections[host].integerValue;
        if (active > 1) _hostConnections[host] = @(active - 1);
        else [_hostConnections removeObjectForKey:host];
        [_connectionCondition broadcast];
    } @finally { [_connectionCondition unlock]; }
}
- (NSURLSessionConfiguration *)configuration {
    return [[_config copy] autorelease];
}
- (id)mineTask:(Class)cls request:(NSURLRequest *)r data:(DataReply)d file:(FileReply)f {
    @synchronized(self) {
        if (_closed || !r)
            mineRaise(NSInvalidArgumentException,
                      @"Cannot create task on invalid session or with missing request");
        NSURLSessionTask *t = [[[cls alloc] mineInit:self
                                             request:r
                                          identifier:++_serial
                                           dataReply:d
                                           fileReply:f] autorelease];
        [_tasks addObject:t];
        return t;
    }
}
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)r completionHandler:(DataReply)b {
    return [self mineTask:NSURLSessionDataTask.class request:r data:b file:nil];
}
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)r {
    return [self dataTaskWithRequest:r completionHandler:nil];
}
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u {
    return [self dataTaskWithURL:u completionHandler:nil];
}
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u completionHandler:(DataReply)b {
    return [self dataTaskWithRequest:[NSURLRequest requestWithURL:u
                                                      cachePolicy:_config.requestCachePolicy
                                                  timeoutInterval:_config.timeoutIntervalForRequest]
                   completionHandler:b];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromData:(NSData *)bodyData completionHandler:(DataReply)b {
    NSMutableURLRequest *req = r ? [[r mutableCopy] autorelease] : nil;
    if (req && bodyData) req.HTTPBody = bodyData;
    return [self mineTask:NSURLSessionUploadTask.class request:req data:b file:nil];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromData:(NSData *)bodyData {
    return [self uploadTaskWithRequest:r fromData:bodyData completionHandler:nil];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromFile:(NSURL *)fileURL completionHandler:(DataReply)b {
    NSData *data = fileURL ? [NSData dataWithContentsOfURL:fileURL] : nil;
    return [self uploadTaskWithRequest:r fromData:data completionHandler:b];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromFile:(NSURL *)fileURL {
    return [self uploadTaskWithRequest:r fromFile:fileURL completionHandler:nil];
}
- (NSURLSessionUploadTask *)uploadTaskWithStreamedRequest:(NSURLRequest *)r {
    return [self mineTask:NSURLSessionUploadTask.class request:r data:nil file:nil];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)r
                                    completionHandler:(FileReply)b {
    return [self mineTask:NSURLSessionDownloadTask.class request:r data:nil file:b];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)r {
    return [self downloadTaskWithRequest:r completionHandler:nil];
}
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u {
    return [self downloadTaskWithURL:u completionHandler:nil];
}
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u completionHandler:(FileReply)b {
    return [self
        downloadTaskWithRequest:[NSURLRequest requestWithURL:u
                                                 cachePolicy:_config.requestCachePolicy
                                             timeoutInterval:_config.timeoutIntervalForRequest]
              completionHandler:b];
}
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)data {
    return [self downloadTaskWithResumeData:data completionHandler:nil];
}
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)data completionHandler:(FileReply)reply {
    MineDownloadResume *resume = readDownloadResume(data);
    NSURLRequest *request = resume ? resume->request : [NSURLRequest requestWithURL:[NSURL URLWithString:@"about:blank"]];
    NSURLSessionDownloadTask *task = [self downloadTaskWithRequest:request completionHandler:reply];
    [task mineSetDownloadResume:resume];
    return task;
}
- (void)mineCheckInvalid {
    if (!_closed || _tasks.count || _notified)
        return;
    _notified = YES;
    [_delegateQueue addOperationWithBlock:^{
      id<NSURLSessionDelegate> d;
      @synchronized(self) {
          d = [[_delegate retain] autorelease];
          [_delegate release];
          _delegate = nil;
      }
      if ([d respondsToSelector:@selector(URLSession:didBecomeInvalidWithError:)])
          [d URLSession:self didBecomeInvalidWithError:nil];
    }];
}
- (void)mineFinished:(NSURLSessionTask *)task {
    @synchronized(self) {
        [_tasks removeObject:task];
        [self mineCheckInvalid];
    }
}
- (void)finishTasksAndInvalidate {
    if (self == shared)
        return;
    @synchronized(self) {
        _closed = YES;
        [self mineCheckInvalid];
    }
}
- (void)invalidateAndCancel {
    if (self == shared)
        return;
    NSArray *tasks;
    @synchronized(self) {
        _closed = YES;
        tasks = _tasks.allObjects;
        [self mineCheckInvalid];
    }
    for (NSURLSessionTask *t in tasks)
        [t cancel];
}
- (void)getAllTasksWithCompletionHandler:(void (^)(NSArray *))completionHandler {
    if (!completionHandler)
        return;
    NSArray *tasks;
    @synchronized(self) {
        tasks = [[_tasks.allObjects copy] autorelease];
    }
    void (^copied)(NSArray *) = Block_copy(completionHandler);
    [_delegateQueue addOperationWithBlock:^{
        copied(tasks);
        Block_release(copied);
    }];
}
- (void)getTasksWithCompletionHandler:(void (^)(NSArray *, NSArray *, NSArray *))completionHandler {
    if (!completionHandler)
        return;
    NSMutableArray *dataTasks = [NSMutableArray array];
    NSMutableArray *uploadTasks = [NSMutableArray array];
    NSMutableArray *downloadTasks = [NSMutableArray array];
    @synchronized(self) {
        for (NSURLSessionTask *t in _tasks) {
            if ([t isKindOfClass:NSURLSessionDownloadTask.class]) [downloadTasks addObject:t];
            else if ([t isKindOfClass:NSURLSessionUploadTask.class]) [uploadTasks addObject:t];
            else [dataTasks addObject:t];
        }
    }
    NSArray *d = [[dataTasks copy] autorelease];
    NSArray *u = [[uploadTasks copy] autorelease];
    NSArray *dl = [[downloadTasks copy] autorelease];
    void (^copied)(NSArray *, NSArray *, NSArray *) = Block_copy(completionHandler);
    [_delegateQueue addOperationWithBlock:^{
        copied(d, u, dl);
        Block_release(copied);
    }];
}
- (void)flushWithCompletionHandler:(void (^)(void))completionHandler {
    if (!completionHandler) return;
    void (^copied)(void) = Block_copy(completionHandler);
    [_delegateQueue addOperationWithBlock:^{
        copied();
        Block_release(copied);
    }];
}
- (void)resetWithCompletionHandler:(void (^)(void))completionHandler {
    if (!completionHandler) return;
    void (^copied)(void) = Block_copy(completionHandler);
    [_delegateQueue addOperationWithBlock:^{
        copied();
        Block_release(copied);
    }];
}
- (void)dealloc {
    [_sessionDescription release];
    [_connectionCondition release];
    [_hostConnections release];
    [_config release];
    [_tasks release];
    [_delegate release];
    [_delegateQueue release];
    [super dealloc];
}
@end
const float NSURLSessionTaskPriorityLow=0.25f, NSURLSessionTaskPriorityDefault=0.5f, NSURLSessionTaskPriorityHigh=0.75f;
@implementation NSURLSessionTask {
    float _priority;
    NSURLSession *_session;
    NSURLRequest *_current;
    NSURLResponse *_result;
    NSError *_failure;
    uintptr_t _transport;
    NSURLSessionTaskState _state;
    BOOL _started, _cancelled;
    DataReply _dataReply;
    FileReply _fileReply;
    ResumeReply _resumeReply;
    MineDownloadResume *_downloadResume;
    BOOL _resumingDownload;
    int64_t _received, _expected;
}
- (instancetype)mineInit:(NSURLSession *)s
                 request:(NSURLRequest *)r
              identifier:(NSUInteger)n
               dataReply:(DataReply)d
               fileReply:(FileReply)f {
    if ((self = [super init])) {
        _session = [s retain];
        _originalRequest = [r copy];
        _current = [_originalRequest retain];
        _taskIdentifier = n;
        _priority = NSURLSessionTaskPriorityDefault;
        _state = NSURLSessionTaskStateSuspended;
        _expected = -1;
        _transport = mine_http_create();
        _dataReply = d ? Block_copy(d) : (DataReply)nil;
        _fileReply = f ? Block_copy(f) : (FileReply)nil;
    }
    return self;
}
- (float)priority { @synchronized(self) { return _priority; } }
- (void)setPriority:(float)value { @synchronized(self) { _priority=std::clamp(value,0.0f,1.0f); } }
- (NSURLRequest *)currentRequest {
    @synchronized(self) {
        return [[_current retain] autorelease];
    }
}
- (NSURLResponse *)response {
    @synchronized(self) {
        return [[_result retain] autorelease];
    }
}
- (NSError *)error {
    @synchronized(self) {
        return [[_failure retain] autorelease];
    }
}
- (NSURLSessionTaskState)state {
    @synchronized(self) {
        return _state;
    }
}
- (int64_t)countOfBytesReceived {
    @synchronized(self) {
        return _received;
    }
}
- (int64_t)countOfBytesExpectedToReceive {
    @synchronized(self) { return _expected; }
}
- (void)mineSetDownloadResume:(MineDownloadResume *)resume {
    @synchronized(self) {
        _resumingDownload = YES;
        _downloadResume = [resume retain];
    }
}
- (void)mineDownloadExpected:(int64_t)total offset:(int64_t)offset resumed:(BOOL)resumed {
    @synchronized(self) { _expected = total; _received = offset; }
    if (resumed && !_fileReply && [_session.delegate respondsToSelector:
        @selector(URLSession:downloadTask:didResumeAtOffset:expectedTotalBytes:)]) {
        [_session.delegateQueue addOperationWithBlock:^{
            [_session.delegate URLSession:_session downloadTask:(NSURLSessionDownloadTask *)self
                        didResumeAtOffset:offset expectedTotalBytes:total];
        }];
    }
}
- (void)mineDownloadWrote:(int64_t)written total:(int64_t)total {
    int64_t expected;
    @synchronized(self) { _received = total; expected = _expected; }
    if (written > 0 && !_fileReply && [_session.delegate respondsToSelector:
        @selector(URLSession:downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:)]) {
        [_session.delegateQueue addOperationWithBlock:^{
            [_session.delegate URLSession:_session downloadTask:(NSURLSessionDownloadTask *)self didWriteData:written
                        totalBytesWritten:total totalBytesExpectedToWrite:expected];
        }];
    }
}
- (void)mineExecute {
    NSURLResponse *response = nil;
    NSError *failure = nil;
    NSData *data = nil;
    NSURL *temp = nil;
    int fd = -1;
    BOOL download = [self isKindOfClass:NSURLSessionDownloadTask.class];
    MineDownloadStream *stream = nil;
    NSURLSessionConfiguration *configuration = _session.configuration;
    @try {
        @synchronized(self) {
            if (_cancelled)
                failure = networkError(NSURLErrorCancelled, _originalRequest.URL, nil);
            else if (_resumingDownload && !_downloadResume)
                failure = networkError(NSURLErrorCannotResume, _originalRequest.URL, @"Invalid download resume data");
        }
        if (download && !failure) {
            NSString *pattern =
                [NSTemporaryDirectory() stringByAppendingPathComponent:@"mine-download-XXXXXX"];
            char *p = strdup(pattern.fileSystemRepresentation);
            if (p) {
                fd = mkstemp(p);
                if (fd >= 0) {
                    fcntl(fd, F_SETFD, FD_CLOEXEC);
                    temp = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p] isDirectory:NO];
                }
                free(p);
            }
            if (fd < 0) {
                failure = networkError(NSURLErrorCannotCreateFile, _originalRequest.URL, nil);
            } else {
                stream = [[[MineDownloadStream alloc] init] autorelease];
                stream->task = self;
                stream->resume = _downloadResume;
                stream->fd = fd;
                stream->expected = -1;
                if (_downloadResume) {
                    int previous = claimDownloadPartial(_downloadResume,temp);
                    if (previous >= 0) {
                        close(fd);
                        stream->fd = fd = previous;
                        stream->received = _downloadResume->offset;
                    }
                }
            }
        }
        if (!failure) {
            if (_downloadResume) {
                NSMutableDictionary *headers = [[configuration.HTTPAdditionalHeaders mutableCopy] autorelease];
                for (NSString *name in configuration.HTTPAdditionalHeaders)
                    if ([name caseInsensitiveCompare:@"Range"] == NSOrderedSame ||
                        [name caseInsensitiveCompare:@"If-Range"] == NSOrderedSame) [headers removeObjectForKey:name];
                configuration.HTTPAdditionalHeaders = headers;
            }
            data = transfer(
                _originalRequest, configuration, _transport, fd,
                ^(NSURLRequest *r) {
                  @synchronized(self) {
                      NSURLRequest *old = _current;
                      _current = [r copy];
                      [old release];
                  }
                },
                &response, &failure, stream, _session, ^BOOL { @synchronized(self) { return _cancelled; } });
        }
        if (stream) {
            response = response ?: stream->response;
            if (stream->error)
                failure = networkError(stream->error, response.URL ?: _originalRequest.URL, nil);
            if (!failure && stream->requestedRange && stream->expected >= 0 && stream->received != stream->expected)
                failure = networkError(NSURLErrorNetworkConnectionLost, response.URL, @"Incomplete resumed download");
            if (stream->received != stream->reported)
                [self mineDownloadWrote:stream->received-stream->reported total:stream->received];
        }
    } @catch (NSException *ex) {
        failure = networkError(NSURLErrorUnknown, _originalRequest.URL, ex.reason);
    } @finally {
        if (fd >= 0 && close(fd) && !failure)
            failure = networkError(NSURLErrorCannotWriteToFile, _originalRequest.URL, nil);
    }
    uintptr_t finishedHandle;
    ResumeReply resumeReply = nil;
    NSData *resumeData = nil;
    @synchronized(self) {
        if (_cancelled)
            failure = networkError(NSURLErrorCancelled, _current.URL, nil);
        resumeReply = _resumeReply;
        _resumeReply = nil;
        if (stream && failure && (resumeReply || failure.code == NSURLErrorTimedOut ||
                                              failure.code == NSURLErrorNetworkConnectionLost)) {
            resumeData = saveDownloadResume(_originalRequest,stream,temp);
            if (resumeData) {
                NSMutableDictionary *info = [[failure.userInfo mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
                info[NSURLSessionDownloadTaskResumeData] = resumeData;
                failure = [NSError errorWithDomain:failure.domain code:failure.code userInfo:info];
            }
        }
        _failure = [failure retain];
        _result = [response retain];
        _state = NSURLSessionTaskStateCompleted;
        finishedHandle = _transport;
        _transport = 0;
        if (!download) {
            _expected = response ? response.expectedContentLength : -1;
            if (!failure) _received = (int64_t)data.length;
        }
    }
    mine_http_destroy(finishedHandle);
    NSURL *location = failure ? nil : temp;
    NSData *bytes = failure ? nil : data;
    [_session.delegateQueue addOperationWithBlock:^{
      @try {
          if (resumeReply) resumeReply(resumeData);
          id delegate = _session.delegate;
          if (_dataReply)
              _dataReply(bytes, response, failure);
          else if (_fileReply)
              _fileReply(location, response, failure);
          else {
              if (!failure && download &&
                  [delegate
                      respondsToSelector:@selector(
                                             URLSession:downloadTask:didFinishDownloadingToURL:)])
                  [delegate URLSession:_session
                                   downloadTask:(NSURLSessionDownloadTask *)self
                      didFinishDownloadingToURL:location];
              if (!failure && !download && bytes.length &&
                  [delegate respondsToSelector:@selector(URLSession:dataTask:didReceiveData:)])
                  [delegate URLSession:_session
                              dataTask:(NSURLSessionDataTask *)self
                        didReceiveData:bytes];
              if ([delegate respondsToSelector:@selector(URLSession:task:didCompleteWithError:)])
                  [delegate URLSession:_session task:self didCompleteWithError:failure];
          }
      } @finally {
          if (temp)
              unlink(temp.fileSystemRepresentation);
          [_session mineFinished:self];
          if (_dataReply) {
              Block_release(_dataReply);
              _dataReply = (DataReply)nil;
          }
          if (_fileReply) {
              Block_release(_fileReply);
              _fileReply = (FileReply)nil;
          }
          [_session release];
          _session = nil;
      }
    }];
    if (resumeReply) Block_release(resumeReply);
}
- (void)mineStart {
    if (_started)
        return;
    _started = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
      @autoreleasepool {
          [self mineExecute];
      }
    });
}
- (void)resume {
    @synchronized(self) {
        if (_state != NSURLSessionTaskStateSuspended)
            return;
        _state = NSURLSessionTaskStateRunning;
        [self mineStart];
    }
}
- (void)cancel {
    @synchronized(self) {
        if (_state == NSURLSessionTaskStateCompleted || _cancelled)
            return;
        _cancelled = YES;
        _state = NSURLSessionTaskStateCanceling;
        mine_http_cancel(_transport);
        [self mineStart];
    }
}
- (void)mineCancelWithResumeReply:(ResumeReply)reply {
    @synchronized(self) {
        if (_state != NSURLSessionTaskStateCompleted && !_cancelled) {
            _resumeReply = reply ? Block_copy(reply) : (ResumeReply)nil;
            [self cancel];
            return;
        }
    }
    if (reply) dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ reply(nil); });
}
- (void)dealloc {
    mine_http_destroy(_transport);
    if (_dataReply)
        Block_release(_dataReply);
    if (_fileReply)
        Block_release(_fileReply);
    if (_resumeReply)
        Block_release(_resumeReply);
    [_downloadResume release];
    [_session release];
    [_originalRequest release];
    [_current release];
    [_result release];
    [_failure release];
    [_taskDescription release];
    [super dealloc];
}
@end
@implementation NSURLSessionDataTask
@end
@implementation NSURLSessionUploadTask
@end
@implementation NSURLSessionDownloadTask
- (void)cancelByProducingResumeData:(ResumeReply)reply { [self mineCancelWithResumeReply:reply]; }
@end
@interface MineConnectionSource : MineRunLoopParticipant
@property(copy) void (^delivery)(void);
@end
@implementation MineConnectionSource
- (void)performActivity:(NSUInteger)activity {
    void (^deliver)(void) = [self.delivery copy];
    if (deliver) {
        @try { deliver(); }
        @finally { Block_release(deliver); }
    }
}
- (void)dealloc { [_delivery release]; [super dealloc]; }
@end

@implementation NSURLConnection {
    id<NSURLConnectionDataDelegate> _delegate;
    NSOperationQueue *_queue;
    MineConnectionSource *_source;
    NSURLSessionDataTask *_task;
    BOOL _scheduled, _started, _finished;
}
+ (BOOL)canHandleRequest:(NSURLRequest *)request {
    return request.URL.fileURL || http(request.URL);
}
+ (instancetype)connectionWithRequest:(NSURLRequest *)request delegate:(id)delegate {
    return [[[self alloc] initWithRequest:request delegate:delegate] autorelease];
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate {
    return [self initWithRequest:request delegate:delegate startImmediately:YES];
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate startImmediately:(BOOL)start {
    if ((self = [super init])) {
        if (!request) { [self release]; return nil; }
        _originalRequest = [request copy];
        _delegate = [delegate retain];
        _source = [MineConnectionSource new];
        if (start) [self start];
    }
    return self;
}
- (NSURLRequest *)currentRequest {
    @synchronized(self) { return _task.currentRequest ?: _originalRequest; }
}
- (void)setDelegateQueue:(NSOperationQueue *)queue {
    @synchronized(self) {
        if (_started || (queue && _scheduled))
            mineRaise(NSInvalidArgumentException, @"Set the delegate queue before scheduling or starting the connection");
        [queue retain]; [_queue release]; _queue = queue;
    }
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {
    @synchronized(self) {
        if (!loop || !mode || _finished) return;
        if (_queue) mineRaise(NSInvalidArgumentException, @"Connection already has a delegate queue");
        _scheduled = YES;
        [loop mineRegister:_source mode:mode];
    }
}
- (void)unscheduleFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode {
    @synchronized(self) { [loop mineRemove:_source mode:mode]; }
}
- (void)mineEndDelivery {
    _finished = YES;
    [_source invalidate];
    _source.delivery = nil;
    [_delegate release];
    _delegate = nil;
}
- (void)mineDeliverData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    id<NSURLConnectionDataDelegate> delegate;
    @synchronized(self) {
        if (_finished || !_delegate) return;
        delegate = [[_delegate retain] autorelease];
    }
    @try {
        if (error) {
            if ([delegate respondsToSelector:@selector(connection:didFailWithError:)])
                [delegate connection:self didFailWithError:error];
            return;
        }
        if (response && [delegate respondsToSelector:@selector(connection:didReceiveResponse:)])
            [delegate connection:self didReceiveResponse:response];
        @synchronized(self) { if (_finished) return; }
        if (data.length && [delegate respondsToSelector:@selector(connection:didReceiveData:)])
            [delegate connection:self didReceiveData:data];
        @synchronized(self) { if (_finished) return; }
        if ([delegate respondsToSelector:@selector(connectionDidFinishLoading:)])
            [delegate connectionDidFinishLoading:self];
    } @finally {
        @synchronized(self) { [self mineEndDelivery]; }
    }
}
- (void)start {
    @synchronized(self) {
        if (_started || _finished) return;
        _started = YES;
        if (!_scheduled && !_queue)
            [self scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
        _task = [[NSURLSession.sharedSession dataTaskWithRequest:_originalRequest
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                @synchronized(self) {
                    if (_finished) return;
                    if (!_delegate) { [self mineEndDelivery]; return; }
                    void (^deliver)(void) = ^{ [self mineDeliverData:data response:response error:error]; };
                    if (_queue) [_queue addOperationWithBlock:deliver];
                    else {
                        _source.delivery = deliver;
                        [_source signalSourceAndWakeLoops];
                    }
                }
            }] retain];
        [_task resume];
    }
}
- (void)cancel {
    @synchronized(self) {
        if (_finished) return;
        [_task cancel];
        [self mineEndDelivery];
    }
}
+ (void)sendAsynchronousRequest:(NSURLRequest *)request queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler {
    if (!queue || !handler) mineRaise(NSInvalidArgumentException, @"An operation queue and completion handler are required");
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [queue addOperationWithBlock:^{ handler(response, data, error); }];
    }] resume];
}
- (void)dealloc {
    [_source invalidate];
    [_source release]; [_task release]; [_originalRequest release]; [_delegate release]; [_queue release];
    [super dealloc];
}
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)r
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)err {
    if (response)
        *response = nil;
    uintptr_t handle = mine_http_create();
    @try {
        return transfer(r, NSURLSessionConfiguration.defaultSessionConfiguration, handle, -1, nil,
                        response, err);
    } @finally {
        mine_http_destroy(handle);
    }
}
@end
