/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSHTTPCookieStorage.h>
#import <Foundation/NSOperation.h>
#import <Foundation/NSURLResponse.h>
@class NSURLSession, NSURLSessionTask, NSURLSessionDataTask, NSURLSessionDownloadTask;
FOUNDATION_EXPORT const int64_t NSURLSessionTransferSizeUnknown;
typedef NSInteger NSURLSessionTaskState;
enum {
    NSURLSessionTaskStateRunning = 0,
    NSURLSessionTaskStateSuspended = 1,
    NSURLSessionTaskStateCanceling = 2,
    NSURLSessionTaskStateCompleted = 3
};
enum {
    NSURLErrorUnknown = -1,
    NSURLErrorCancelled = -999,
    NSURLErrorBadURL = -1000,
    NSURLErrorTimedOut = -1001,
    NSURLErrorUnsupportedURL = -1002,
    NSURLErrorCannotFindHost = -1003,
    NSURLErrorCannotConnectToHost = -1004,
    NSURLErrorNetworkConnectionLost = -1005,
    NSURLErrorCannotResume = -1006,
    NSURLErrorHTTPTooManyRedirects = -1007,
    NSURLErrorBadServerResponse = -1011,
    NSURLErrorDataNotAllowed = -1020,
    NSURLErrorFileDoesNotExist = -1100,
    NSURLErrorSecureConnectionFailed = -1200,
    NSURLErrorServerCertificateUntrusted = -1202,
    NSURLErrorCannotCreateFile = -3000,
    NSURLErrorCannotWriteToFile = -3003
};
FOUNDATION_EXPORT NSString *const NSURLErrorFailingURLErrorKey,
    *const NSURLErrorFailingURLStringErrorKey, *const NSURLErrorFailingURLPeerTrustErrorKey;
FOUNDATION_EXPORT NSString *const NSURLErrorBackgroundTaskCancelledReasonKey;
enum { NSURLErrorCancelledReasonUserForceQuitApplication, NSURLErrorCancelledReasonBackgroundUpdatesDisabled,
       NSURLErrorCancelledReasonInsufficientSystemResources };
FOUNDATION_EXPORT NSString *const NSURLSessionDownloadTaskResumeData;
@protocol NSURLSessionDelegate <NSObject>
@optional
- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)error;
@end
@protocol NSURLSessionTaskDelegate <NSURLSessionDelegate>
@optional
- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error;
@end
@protocol NSURLSessionDataDelegate <NSURLSessionTaskDelegate>
@optional
- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data;
@end
@protocol NSURLSessionDownloadDelegate <NSURLSessionTaskDelegate>
- (void)URLSession:(NSURLSession *)session
                 downloadTask:(NSURLSessionDownloadTask *)task
    didFinishDownloadingToURL:(NSURL *)location;
@optional
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
        didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten
        totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite;
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
        didResumeAtOffset:(int64_t)fileOffset expectedTotalBytes:(int64_t)expectedTotalBytes;
@end
@interface NSURLSessionConfiguration : NSObject <NSCopying>
+ (NSURLSessionConfiguration *)defaultSessionConfiguration;
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration;
@property NSTimeInterval timeoutIntervalForRequest, timeoutIntervalForResource;
@property BOOL HTTPShouldSetCookies;
@property BOOL HTTPShouldUsePipelining;
@property NSHTTPCookieAcceptPolicy HTTPCookieAcceptPolicy;
@property NSInteger HTTPMaximumConnectionsPerHost;
@property BOOL allowsCellularAccess;
@property(retain) NSHTTPCookieStorage *HTTPCookieStorage;
@property(copy) NSDictionary *HTTPAdditionalHeaders;
@property(copy) NSDictionary *connectionProxyDictionary;
@property(copy) NSArray<Class> *protocolClasses;
@property NSURLRequestCachePolicy requestCachePolicy;
@end
@interface NSURLSession : NSObject
+ (NSURLSession *)sharedSession;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  delegate:(id<NSURLSessionDelegate>)delegate
                             delegateQueue:(NSOperationQueue *)queue;
@property(readonly, copy) NSURLSessionConfiguration *configuration;
@property(copy) NSString *sessionDescription;
@property(readonly, retain) id<NSURLSessionDelegate> delegate;
@property(readonly, retain) NSOperationQueue *delegateQueue;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:
                                (void (^)(NSData *, NSURLResponse *, NSError *))completion;
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:
                            (void (^)(NSData *, NSURLResponse *, NSError *))completion;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url;
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)request
                                    completionHandler:
                                        (void (^)(NSURL *, NSURLResponse *, NSError *))completion;
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)url
                                completionHandler:
                                    (void (^)(NSURL *, NSURLResponse *, NSError *))completion;
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)resumeData;
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)resumeData
                                        completionHandler:(void (^)(NSURL *, NSURLResponse *, NSError *))completion;
- (void)invalidateAndCancel;
- (void)finishTasksAndInvalidate;
@end
FOUNDATION_EXPORT const float NSURLSessionTaskPriorityLow, NSURLSessionTaskPriorityDefault, NSURLSessionTaskPriorityHigh;
@interface NSURLSessionTask : NSObject
@property float priority;
@property(readonly) NSUInteger taskIdentifier;
@property(copy) NSString *taskDescription;
@property(readonly, copy) NSURLRequest *originalRequest, *currentRequest;
@property(readonly, retain) NSURLResponse *response;
@property(readonly, retain) NSError *error;
@property(readonly) NSURLSessionTaskState state;
@property(readonly) int64_t countOfBytesReceived, countOfBytesExpectedToReceive;
- (void)resume;
- (void)cancel;
@end
@interface NSURLSessionDataTask : NSURLSessionTask
@end
@interface NSURLSessionDownloadTask : NSURLSessionTask
- (void)cancelByProducingResumeData:(void (^)(NSData *))completion;
@end
@class NSURLConnection, NSRunLoop;
@protocol NSURLConnectionDelegate <NSObject>
@optional
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error;
@end
@protocol NSURLConnectionDataDelegate <NSURLConnectionDelegate>
@optional
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response;
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data;
- (void)connectionDidFinishLoading:(NSURLConnection *)connection;
@end
@interface NSURLConnection : NSObject
@property(readonly, copy) NSURLRequest *originalRequest, *currentRequest;
+ (BOOL)canHandleRequest:(NSURLRequest *)request;
+ (instancetype)connectionWithRequest:(NSURLRequest *)request delegate:(id)delegate;
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate;
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate startImmediately:(BOOL)start;
- (void)setDelegateQueue:(NSOperationQueue *)queue;
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)unscheduleFromRunLoop:(NSRunLoop *)loop forMode:(NSString *)mode;
- (void)start;
- (void)cancel;
+ (void)sendAsynchronousRequest:(NSURLRequest *)request queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler;
+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request
                 returningResponse:(NSURLResponse **)response
                             error:(NSError **)error;
@end
