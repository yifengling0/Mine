/* SPDX-License-Identifier: MIT -- CFNetwork HTTP message, authentication & host runloop compat. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CFNetwork/CFHost.h>

const CFStringRef kCFErrorDomainCFNetwork = CFSTR("kCFErrorDomainCFNetwork");
const CFStringRef kCFGetAddrInfoFailureKey = CFSTR("kCFGetAddrInfoFailureKey");
const CFStringRef kCFHTTPAuthenticationAccountDomain = CFSTR("kCFHTTPAuthenticationAccountDomain");
const CFStringRef kCFHTTPAuthenticationPassword = CFSTR("kCFHTTPAuthenticationPassword");
const CFStringRef kCFHTTPAuthenticationSchemeBasic = CFSTR("Basic");
const CFStringRef kCFHTTPAuthenticationSchemeDigest = CFSTR("Digest");
const CFStringRef kCFHTTPAuthenticationSchemeNTLM = CFSTR("NTLM");
const CFStringRef kCFHTTPAuthenticationSchemeNegotiate = CFSTR("Negotiate");
const CFStringRef kCFHTTPAuthenticationUsername = CFSTR("kCFHTTPAuthenticationUsername");
const CFStringRef kCFHTTPVersion1_1 = CFSTR("HTTP/1.1");
const SInt32 kCFStreamErrorDomainHTTP = 4;
const CFStringRef kCFStreamPropertyHTTPAttemptPersistentConnection = CFSTR("kCFStreamPropertyHTTPAttemptPersistentConnection");
const CFStringRef kCFStreamPropertyHTTPProxy = CFSTR("kCFStreamPropertyHTTPProxy");
const CFStringRef kCFStreamPropertyHTTPResponseHeader = CFSTR("kCFStreamPropertyHTTPResponseHeader");
const CFStringRef kCFStreamPropertyHTTPShouldAutoredirect = CFSTR("kCFStreamPropertyHTTPShouldAutoredirect");
const CFStringRef kCFStreamPropertySSLContext = CFSTR("kCFStreamPropertySSLContext");
const CFStringRef kCFStreamPropertySSLPeerTrust = CFSTR("kCFStreamPropertySSLPeerTrust");
const CFStringRef kCFStreamPropertySSLSettings = CFSTR("kCFStreamPropertySSLSettings");

@interface MineCFHTTPMessage : NSObject {
@public
    BOOL isRequest;
    NSString *method;
    NSURL *url;
    NSString *version;
    CFIndex statusCode;
    NSString *statusLine;
    NSMutableDictionary *headers;
    NSMutableData *body;
    BOOL headerComplete;
    NSMutableData *rawBuffer;
}
@end

@implementation MineCFHTTPMessage
- (instancetype)init {
    if ((self = [super init])) {
        version = [@"HTTP/1.1" retain];
        headers = [[NSMutableDictionary alloc] init];
        body = [[NSMutableData alloc] init];
        rawBuffer = [[NSMutableData alloc] init];
    }
    return self;
}
- (void)dealloc {
    [method release]; [url release]; [version release];
    [statusLine release]; [headers release]; [body release]; [rawBuffer release];
    [super dealloc];
}
@end

void *CFHTTPMessageCreateEmpty(CFAllocatorRef alloc, Boolean isRequest) {
    (void)alloc;
    MineCFHTTPMessage *m = [[MineCFHTTPMessage alloc] init];
    m->isRequest = isRequest ? YES : NO;
    return m;
}

void *CFHTTPMessageCreateRequest(CFAllocatorRef alloc, CFStringRef requestMethod, CFURLRef url, CFStringRef httpVersion) {
    (void)alloc;
    MineCFHTTPMessage *m = [[MineCFHTTPMessage alloc] init];
    m->isRequest = YES;
    m->method = requestMethod ? [(NSString *)requestMethod copy] : [@"GET" retain];
    m->url = url ? [(NSURL *)url copy] : nil;
    if (httpVersion) { [m->version release]; m->version = [(NSString *)httpVersion copy]; }
    m->headerComplete = YES;
    return m;
}

Boolean CFHTTPMessageAppendBytes(void *raw, const UInt8 *newBytes, CFIndex numBytes) {
    if (!raw || (!newBytes && numBytes > 0) || numBytes < 0) return 0;
    MineCFHTTPMessage *m = (MineCFHTTPMessage *)raw;
    if (numBytes == 0) return 1;
    if (m->headerComplete) {
        [m->body appendBytes:newBytes length:(NSUInteger)numBytes];
        return 1;
    }
    [m->rawBuffer appendBytes:newBytes length:(NSUInteger)numBytes];
    NSData *sep = [NSData dataWithBytes:"\r\n\r\n" length:4];
    NSRange r = [m->rawBuffer rangeOfData:sep options:0 range:NSMakeRange(0, m->rawBuffer.length)];
    if (r.location != NSNotFound) {
        NSString *head = [[[NSString alloc] initWithBytes:m->rawBuffer.bytes length:r.location encoding:NSISOLatin1StringEncoding] autorelease];
        NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
        if (lines.count > 0) {
            [m->statusLine release];
            m->statusLine = [lines[0] copy];
            NSArray *parts = [lines[0] componentsSeparatedByString:@" "];
            if (!m->isRequest && parts.count >= 2) {
                [m->version release]; m->version = [parts[0] copy];
                m->statusCode = [parts[1] integerValue];
            } else if (m->isRequest && parts.count >= 3) {
                [m->method release]; m->method = [parts[0] copy];
                [m->version release]; m->version = [parts[2] copy];
            }
            for (NSUInteger i = 1; i < lines.count; i++) {
                NSRange c = [lines[i] rangeOfString:@":"];
                if (c.location != NSNotFound) {
                    NSString *k = [[lines[i] substringToIndex:c.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    NSString *v = [[lines[i] substringFromIndex:c.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                    if (k.length) m->headers[k] = v ?: @"";
                }
            }
        }
        NSUInteger bodyStart = r.location + 4;
        if (bodyStart < m->rawBuffer.length) {
            [m->body appendBytes:(const uint8_t *)m->rawBuffer.bytes + bodyStart length:m->rawBuffer.length - bodyStart];
        }
        m->headerComplete = YES;
    }
    return 1;
}

Boolean CFHTTPMessageIsHeaderComplete(void *raw) {
    return raw ? (((MineCFHTTPMessage *)raw)->headerComplete ? 1 : 0) : 0;
}
void CFHTTPMessageSetBody(void *raw, CFDataRef bodyData) {
    if (!raw) return;
    MineCFHTTPMessage *m = (MineCFHTTPMessage *)raw;
    [m->body setLength:0];
    if (bodyData) [m->body appendData:(NSData *)bodyData];
}
void CFHTTPMessageSetHeaderFieldValue(void *raw, CFStringRef field, CFStringRef value) {
    if (!raw || !field) return;
    MineCFHTTPMessage *m = (MineCFHTTPMessage *)raw;
    if (value) m->headers[(NSString *)field] = (NSString *)value;
    else [m->headers removeObjectForKey:(NSString *)field];
}
CFStringRef CFHTTPMessageCopyHeaderFieldValue(void *raw, CFStringRef field) {
    if (!raw || !field) return NULL;
    MineCFHTTPMessage *m = (MineCFHTTPMessage *)raw;
    NSString *v = m->headers[(NSString *)field];
    if (!v) {
        for (NSString *k in m->headers) {
            if ([k caseInsensitiveCompare:(NSString *)field] == NSOrderedSame) { v = m->headers[k]; break; }
        }
    }
    return v ? (CFStringRef)[v copy] : NULL;
}
CFDictionaryRef CFHTTPMessageCopyAllHeaderFields(void *raw) {
    if (!raw) return NULL;
    return (CFDictionaryRef)[((MineCFHTTPMessage *)raw)->headers copy];
}
CFStringRef CFHTTPMessageCopyRequestMethod(void *raw) {
    if (!raw) return NULL;
    NSString *v = ((MineCFHTTPMessage *)raw)->method;
    return v ? (CFStringRef)[v copy] : NULL;
}
CFURLRef CFHTTPMessageCopyRequestURL(void *raw) {
    if (!raw) return NULL;
    NSURL *u = ((MineCFHTTPMessage *)raw)->url;
    return u ? (CFURLRef)[u copy] : NULL;
}
CFStringRef CFHTTPMessageCopyVersion(void *raw) {
    if (!raw) return NULL;
    NSString *v = ((MineCFHTTPMessage *)raw)->version;
    return v ? (CFStringRef)[v copy] : NULL;
}
CFIndex CFHTTPMessageGetResponseStatusCode(void *raw) {
    return raw ? ((MineCFHTTPMessage *)raw)->statusCode : 0;
}
CFStringRef CFHTTPMessageCopyResponseStatusLine(void *raw) {
    if (!raw) return NULL;
    NSString *v = ((MineCFHTTPMessage *)raw)->statusLine;
    return v ? (CFStringRef)[v copy] : NULL;
}
CFDataRef CFHTTPMessageCopySerializedMessage(void *raw) {
    if (!raw) return NULL;
    MineCFHTTPMessage *m = (MineCFHTTPMessage *)raw;
    NSMutableString *head = [NSMutableString string];
    if (m->isRequest) {
        NSString *path = m->url.path.length ? m->url.path : @"/";
        if (m->url.query.length) path = [path stringByAppendingFormat:@"?%@", m->url.query];
        [head appendFormat:@"%@ %@ %@\r\n", m->method ?: @"GET", path, m->version ?: @"HTTP/1.1"];
    } else {
        [head appendFormat:@"%@\r\n", m->statusLine ?: @"HTTP/1.1 200 OK"];
    }
    for (NSString *k in m->headers) [head appendFormat:@"%@: %@\r\n", k, m->headers[k]];
    [head appendString:@"\r\n"];
    NSMutableData *out = [[head dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    if (m->body.length) [out appendData:m->body];
    return (CFDataRef)out;
}
Boolean CFHTTPMessageApplyCredentialDictionary(void *msg, void *auth, CFDictionaryRef dict, CFStreamError *err) {
    (void)msg; (void)auth; (void)dict;
    if (err) *err = (CFStreamError){0, 0};
    return 0;
}

@interface MineCFHTTPAuth : NSObject {
@public NSString *method;
}
@end
@implementation MineCFHTTPAuth
- (void)dealloc { [method release]; [super dealloc]; }
@end

void *CFHTTPAuthenticationCreateFromResponse(CFAllocatorRef alloc, void *response) {
    (void)alloc; (void)response;
    MineCFHTTPAuth *a = [[MineCFHTTPAuth alloc] init];
    a->method = [@"Basic" retain];
    return a;
}
Boolean CFHTTPAuthenticationIsValid(void *auth, CFStreamError *error) {
    if (error) *error = (CFStreamError){0, 0};
    return auth != NULL ? 1 : 0;
}
CFStringRef CFHTTPAuthenticationCopyMethod(void *auth) {
    if (!auth) return NULL;
    return (CFStringRef)[((MineCFHTTPAuth *)auth)->method copy];
}
Boolean CFHTTPAuthenticationRequiresUserNameAndPassword(void *auth) { (void)auth; return 1; }
Boolean CFHTTPAuthenticationRequiresAccountDomain(void *auth) { (void)auth; return 0; }

Boolean CFHostSetClient(CFHostRef host, void *cb, void *ctx) { (void)host; (void)cb; (void)ctx; return 1; }
void CFHostScheduleWithRunLoop(CFHostRef host, CFRunLoopRef rl, CFStringRef mode) { (void)host; (void)rl; (void)mode; }
void CFHostUnscheduleFromRunLoop(CFHostRef host, CFRunLoopRef rl, CFStringRef mode) { (void)host; (void)rl; (void)mode; }

CFReadStreamRef CFReadStreamCreateForHTTPRequest(CFAllocatorRef alloc, void *req) {
    (void)alloc; (void)req;
    return CFReadStreamCreateWithBytesNoCopy(alloc, (const UInt8 *)"", 0, kCFAllocatorNull);
}
CFReadStreamRef CFReadStreamCreateForStreamedHTTPRequest(CFAllocatorRef alloc, void *req, CFReadStreamRef body) {
    (void)alloc; (void)req; (void)body;
    return CFReadStreamCreateWithBytesNoCopy(alloc, (const UInt8 *)"", 0, kCFAllocatorNull);
}
void CFStreamCreatePairWithSocketToCFHost(CFAllocatorRef alloc, CFHostRef host, SInt32 port,
                                          CFReadStreamRef *readStream, CFWriteStreamRef *writeStream) {
    (void)alloc; (void)host; (void)port;
    if (readStream) *readStream = NULL;
    if (writeStream) *writeStream = NULL;
}
