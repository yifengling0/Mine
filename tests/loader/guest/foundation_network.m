/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <string.h>
static NSString *utf8(NSData *d) {
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}
static NSURL *location(NSString *base, NSString *p) {
    return [NSURL URLWithString:[base stringByAppendingString:p]];
}
static NSData *syncGet(NSURL *u, NSError **error) {
    return [NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:u]
                                 returningResponse:NULL
                                             error:error];
}
static void wait(dispatch_semaphore_t s) {
    CHECK(!dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 4000000000)));
}
static void checkSessionCookiePolicy(NSString *base, NSHTTPCookieAcceptPolicy policy,
                                     NSURL *main, BOOL accepted) {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    CHECK(config.HTTPCookieAcceptPolicy == NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain);
    config.HTTPCookieStorage.cookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.HTTPCookieAcceptPolicy = policy;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
    CHECK(session.configuration.HTTPCookieAcceptPolicy == policy);
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:location(base, @"/start")];
    request.mainDocumentURL = main;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        CHECK(!error && [(NSHTTPURLResponse *)response statusCode] == (accepted ? 200 : 403));
        dispatch_semaphore_signal(done);
    }] resume];
    wait(done);
    CHECK(config.HTTPCookieStorage.cookieAcceptPolicy == NSHTTPCookieAcceptPolicyNever);
    [session finishTasksAndInvalidate];
}
@interface NetDelegate : NSObject <NSURLSessionDelegate>
@property dispatch_semaphore_t done;
@property BOOL invalid;
@end
@implementation NetDelegate
- (void)URLSession:(NSURLSession *)s didBecomeInvalidWithError:(NSError *)error {
    CHECK(!error);
    self.invalid = YES;
    dispatch_semaphore_signal(self.done);
}
@end
@interface ConnectionDelegate : NSObject <NSURLConnectionDataDelegate>
@property NSUInteger callbacks;
@property BOOL cancelOnResponse;
@end
@implementation ConnectionDelegate
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    CHECK(++_callbacks == 1 && response.URL.fileURL);
    if (_cancelOnResponse) [connection cancel];
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data {
    CHECK(++_callbacks == 2 && [utf8(data) isEqual:@"file-data"]);
}
- (void)connectionDidFinishLoading:(NSURLConnection *)connection {
    CHECK(++_callbacks == 3);
}
@end
static void checkLegacyConnection(NSURL *url, BOOL cancelOnResponse) {
    ConnectionDelegate *delegate = [ConnectionDelegate new];
    delegate.cancelOnResponse = cancelOnResponse;
    NSRunLoop *loop = NSRunLoop.currentRunLoop;
    NSURLRequest *request = [NSURLRequest requestWithURL:url];
    NSURLConnection *connection = [[NSURLConnection alloc] initWithRequest:request delegate:delegate startImmediately:NO];
    CHECK(connection && [connection.originalRequest.URL isEqual:url]);
    [connection scheduleInRunLoop:loop forMode:@"UnusedMode"];
    [connection unscheduleFromRunLoop:loop forMode:@"UnusedMode"];
    [connection scheduleInRunLoop:loop forMode:@"ConnectionMode"];
    [loop runMode:@"ConnectionMode" beforeDate:[NSDate date]];
    CHECK(!delegate.callbacks);
    [connection start];
    [connection start];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!delegate.callbacks && deadline.timeIntervalSinceNow > 0)
        [loop runMode:@"ConnectionMode" beforeDate:deadline];
    CHECK(delegate.callbacks == (cancelOnResponse ? 1u : 3u));
}
static void local(void) {
    char temp[] = "/tmp/mine-cookie-XXXXXX";
    CHECK(mkdtemp(temp));
    CHECK(!setenv("XDG_DATA_HOME", temp, 1));
    NSString *dir = [NSString stringWithUTF8String:temp];
    NSURL *u = [NSURL URLWithString:@"https://reader.example.co.uk/books/ch1"];
    NSMutableURLRequest *policy = [NSMutableURLRequest requestWithURL:u];
    CHECK(!policy.HTTPShouldUsePipelining && policy.allowsCellularAccess);
    policy.HTTPShouldUsePipelining = YES;
    policy.allowsCellularAccess = NO;
    NSURLRequest *snapshot = [policy copy];
    policy.HTTPShouldUsePipelining = NO;
    policy.allowsCellularAccess = YES;
    CHECK(snapshot.HTTPShouldUsePipelining && !snapshot.allowsCellularAccess);
    NSArray *cookies = [NSHTTPCookie cookiesWithResponseHeaderFields:@{
        @"Set-Cookie" : @[
            @"a=1; Path=/books; Secure; HttpOnly", @"b=2; Domain=example.co.uk; Path=/",
            @"c=3; Domain=co.uk", @"__Host-bad=1; Secure; Domain=example.co.uk; Path=/"
        ]
    }
                                                              forURL:u];
    CHECK(cookies.count == 2 && [cookies[0] isHTTPOnly] && [cookies[0] isSecure]);
    NSHTTPCookieStorage *jar = [NSHTTPCookieStorage new];
    [jar setCookies:cookies forURL:u mainDocumentURL:u];
    CHECK([jar cookiesForURL:u].count == 2);
    CHECK([jar cookiesForURL:[NSURL URLWithString:@"http://reader.example.co.uk/books"]].count ==
          1);
    CHECK([jar cookiesForURL:[NSURL URLWithString:@"https://sibling.example.co.uk/books"]].count ==
          1);
    CHECK(
        [jar cookiesForURL:[NSURL URLWithString:@"https://reader.example.co.uk/bookstore"]].count ==
        1);
    NSURL *plain = [NSURL URLWithString:@"http://reader.example.co.uk/books/ch1"];
    [jar setCookies:[NSHTTPCookie cookiesWithResponseHeaderFields:@{
             @"Set-Cookie" : @"a=overwrite; Path=/books"
         }
                                                           forURL:plain]
                 forURL:plain
        mainDocumentURL:plain];
    CHECK([[[NSHTTPCookie requestHeaderFieldsWithCookies:[jar cookiesForURL:u]]
        objectForKey:@"Cookie"] isEqual:@"a=1; b=2"]);
    NSHTTPCookie *forever =
        [NSHTTPCookie
            cookiesWithResponseHeaderFields:@{@"Set-Cookie" : @"keep=x; Path=/; Max-Age=120"}
                                     forURL:u]
            .firstObject;
    NSHTTPCookieStorage *saved = NSHTTPCookieStorage.sharedHTTPCookieStorage;
    [saved setCookie:forever];
    CHECK([saved cookiesForURL:u].count == 1);
    NSArray *expired = [NSHTTPCookie
        cookiesWithResponseHeaderFields:@{@"Set-Cookie" : @"keep=gone; Path=/; Max-Age=0"}
                                 forURL:u];
    [saved setCookies:expired forURL:u mainDocumentURL:u];
    CHECK(![saved cookiesForURL:u].count);
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    [req setValue:@"v" forHTTPHeaderField:@"X-Test"];
    NSURLRequest *before = [req copy];
    [req addValue:@"w" forHTTPHeaderField:@"x-test"];
    CHECK([[req valueForHTTPHeaderField:@"X-TEST"] isEqual:@"v, w"] &&
          [[before valueForHTTPHeaderField:@"x-test"] isEqual:@"v"]);
    @try {
        [req setValue:@"one\r\nInjected: yes" forHTTPHeaderField:@"X-Test"];
        CHECK(0);
    } @catch (NSException *e) {
        CHECK([e.name isEqual:NSInvalidArgumentException]);
    }
    NSURL *url = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"file"]];
    CHECK([@"file-data" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    CHECK([utf8(syncGet(url, NULL)) isEqual:@"file-data"]);
    checkLegacyConnection(url, NO);
    checkLegacyConnection(url, YES);
    CHECK([NSFileManager.defaultManager removeItemAtPath:dir error:NULL]);
}
static void online(NSString *base, NSString *tls, const char *ca, const char *tmp) {
    NSURL *otherSite = [NSURL URLWithString:@"https://unrelated.example/"];
    checkSessionCookiePolicy(base, NSHTTPCookieAcceptPolicyAlways, otherSite, YES);
    checkSessionCookiePolicy(base, NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain, otherSite, NO);
    checkSessionCookiePolicy(base, NSHTTPCookieAcceptPolicyNever, location(base, @"/"), NO);
    NSError *contentsError = nil;
    CHECK([NSData dataWithContentsOfURL:location(base, @"/file") options:0 error:&contentsError]
                  .length == 32768 &&
          !contentsError);
    CHECK(([[NSArray arrayWithContentsOfURL:location(base, @"/array.plist")
                                      error:&contentsError] isEqual:@[ @"loopback", @41 ]]));
    CHECK(![NSDictionary dictionaryWithContentsOfURL:location(base, @"/array.plist")
                                               error:&contentsError] &&
          [contentsError.domain isEqual:NSCocoaErrorDomain]);
    contentsError = nil;
    CHECK(![NSData dataWithContentsOfURL:location(base, @"/missing-resource")
                                 options:0
                                   error:&contentsError] &&
          [contentsError.domain isEqual:NSURLErrorDomain]);
    CHECK(!setenv("XDG_DATA_HOME", tmp, 1));
    NSError *error = nil;
    NSURLResponse *reply = nil;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:location(base, @"/preserve")];
    r.HTTPMethod = @"POST";
    uint8_t sample[] = {0, 3, 255, 7};
    r.HTTPBody = [NSData dataWithBytes:sample length:sizeof(sample)];
    [r setValue:@"one" forHTTPHeaderField:@"X-Choice"];
    [r addValue:@"two" forHTTPHeaderField:@"x-choice"];
    NSData *d = [NSURLConnection sendSynchronousRequest:r returningResponse:&reply error:&error];
    CHECK([d isEqual:r.HTTPBody] && !error && [(NSHTTPURLResponse *)reply statusCode] == 201);
    CHECK([reply.suggestedFilename isEqual:@"echo.bin"] &&
          [reply.MIMEType isEqual:@"application/octet-stream"] &&
          reply.expectedContentLength == 4 && [reply.textEncodingName isEqual:@"utf-8"]);
    r.URL = location(base, @"/cross");
    [r setValue:@"Bearer fixture-only" forHTTPHeaderField:@"Authorization"];
    [r setValue:@"private=fixture-only" forHTTPHeaderField:@"Cookie"];
    CHECK([utf8([NSURLConnection sendSynchronousRequest:r returningResponse:&reply
                                                  error:&error]) isEqual:@"clean"] &&
          [(NSHTTPURLResponse *)reply statusCode] == 200);
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    NetDelegate *delegate = [NetDelegate new];
    dispatch_semaphore_t invalid = dispatch_semaphore_create(0);
    delegate.done = invalid;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config
                                                          delegate:delegate
                                                     delegateQueue:queue];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL ok = NO;
    NSURLSessionDataTask *task =
        [session dataTaskWithURL:location(base, @"/start")
               completionHandler:^(NSData *bytes, NSURLResponse *resp, NSError *e) {
                 ok = !e && [utf8(bytes) isEqual:@"done"] &&
                      [(NSHTTPURLResponse *)resp statusCode] == 200 &&
                      NSOperationQueue.currentQueue == queue;
                 dispatch_semaphore_signal(sem);
               }];
    CHECK(task.state == NSURLSessionTaskStateSuspended);
    [task resume];
    wait(sem);
    CHECK(ok && task.state == NSURLSessionTaskStateCompleted && task.countOfBytesReceived == 4);
    CHECK([task.currentRequest.URL.path isEqual:@"/nested/final"] &&
          [task.originalRequest.URL.path isEqual:@"/start"]);
    __block NSString *temporary = nil;
    NSURLSessionDownloadTask *download =
        [session downloadTaskWithURL:location(base, @"/file")
                   completionHandler:^(NSURL *file, NSURLResponse *resp, NSError *e) {
                     temporary = file.path;
                     NSData *data = [NSData dataWithContentsOfURL:file];
                     const uint8_t *p = data.bytes;
                     ok = !e && data.length == 32768 && p[0] == 0 && p[255] == 255 && p[16385] == 1;
                     dispatch_semaphore_signal(sem);
                   }];
    [download resume];
    wait(sem);
    [queue waitUntilAllOperationsAreFinished];
    CHECK(ok && download.countOfBytesReceived == 32768 &&
          ![NSFileManager.defaultManager fileExistsAtPath:temporary]);
    NSURLSessionDataTask *slow =
        [session dataTaskWithURL:location(base, @"/slow")
               completionHandler:^(NSData *bytes, NSURLResponse *resp, NSError *e) {
                 ok = !bytes && e.code == NSURLErrorCancelled;
                 dispatch_semaphore_signal(sem);
               }];
    [slow resume];
    CHECK([utf8(syncGet(location(base, @"/seen"), NULL)) isEqual:@"yes"]);
    [slow cancel];
    wait(sem);
    CHECK(ok && slow.error.code == NSURLErrorCancelled);
    NSMutableURLRequest *timeout = [NSMutableURLRequest requestWithURL:location(base, @"/timeout")];
    timeout.timeoutInterval = .05;
    error = nil;
    CHECK(![NSURLConnection sendSynchronousRequest:timeout returningResponse:NULL error:&error] &&
          error.code == NSURLErrorTimedOut);
    unsetenv("SSL_CERT_FILE");
    error = nil;
    CHECK(!syncGet(location(tls, @"/secure"), &error) && error.code <= -1200 &&
          error.code >= -1206);
    CHECK(!setenv("SSL_CERT_FILE", ca, 1));
    error = nil;
    CHECK([utf8(syncGet(location(tls, @"/secure"), &error)) isEqual:@"authenticated"] && !error);
    [session finishTasksAndInvalidate];
    wait(invalid);
    CHECK(delegate.invalid);
}
int main(int argc, char **argv) {
    @try {
        @autoreleasepool {
            if (argc == 5) {
                online([NSString stringWithUTF8String:argv[1]],
                       [NSString stringWithUTF8String:argv[2]], argv[3], argv[4]);
                puts("foundation-network:HTTP HTTPS trust redirects cookies download cancellation "
                     "timeout");
                return 0;
            }
            local();
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("foundation-network:request snapshots headers cookies public suffixes file transport");
    return 0;
}
