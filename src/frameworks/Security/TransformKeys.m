/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CFNumber.h>
#include <Security/Security.h>
#include <Security/cssmerr.h>

CFStringRef const kSecDigestSHA1 = CFSTR("SHA1 Digest");
CFStringRef const kSecTransformInputAttributeName = CFSTR("INPUT");
CFStringRef const kSecTransformOutputAttributeName = CFSTR("OUTPUT");
CFStringRef const kSecTransformErrorDomain = CFSTR("com.apple.security.transforms.error");
CFStringRef const kSecBase64Encoding = CFSTR("base64");
CFStringRef const kSecBase32Encoding = CFSTR("base32");
CFStringRef const kSecEncodeTypeAttribute = CFSTR("EncodeType");
CFStringRef const kSecDecodeTypeAttribute = CFSTR("DecodeType");
CFStringRef const kSecEncodeLineLengthAttribute = CFSTR("LineLength");
CFStringRef const kSecLineLength64 = CFSTR("64");
CFStringRef const kSecLineLength76 = CFSTR("76");

@interface MineEncodingTransform : NSObject {
@public
    NSData *input;
    NSData *output;
    NSNumber *lineLength;
    CFStringRef encoding;
    BOOL decoding;
    BOOL executed;
}
@end

@implementation MineEncodingTransform
- (void)dealloc {
    [input release];
    [output release];
    [lineLength release];
    [super dealloc];
}
@end

@interface MineReadTransform : NSObject {
@public
    CFReadStreamRef stream;
    BOOL executed;
}
@end
@implementation MineReadTransform
- (void)dealloc {
    if (stream) CFRelease(stream);
    [super dealloc];
}
@end

@interface MineTransformGroup : NSObject {
@public
    NSMutableArray *chains;
    BOOL executed;
}
@end
@implementation MineTransformGroup
- (instancetype)init {
    self = [super init];
    if (self) chains = [NSMutableArray new];
    return self;
}
- (void)dealloc {
    [chains release];
    [super dealloc];
}
@end

static void transformError(CFErrorRef *error, CFIndex code, NSString *description) {
    if (error)
        *error = CFErrorCreate(NULL, kSecTransformErrorDomain, code,
                               (CFDictionaryRef)@{NSLocalizedDescriptionKey: description});
}

static SecTransformRef createTransform(CFTypeRef encoding, CFErrorRef *error, BOOL decoding) {
    if (error) *error = NULL;
    CFStringRef selected = kSecBase64Encoding;
    if (encoding && CFEqual(encoding, kSecBase32Encoding))
        selected = kSecBase32Encoding;
    else if (encoding && !CFEqual(encoding, kSecBase64Encoding)) {
        transformError(error, kSecTransformErrorInvalidInput, @"Unsupported encoding");
        return NULL;
    }
    MineEncodingTransform *transform = [MineEncodingTransform new];
    transform->encoding = selected;
    transform->decoding = decoding;
    return (SecTransformRef)transform;
}

SecTransformRef SecEncodeTransformCreate(CFTypeRef encoding, CFErrorRef *error) {
    return createTransform(encoding, error, NO);
}

SecTransformRef SecDecodeTransformCreate(CFTypeRef encoding, CFErrorRef *error) {
    return createTransform(encoding, error, YES);
}

static BOOL isTransform(SecTransformRef transform) {
    return [(id)transform isKindOfClass:MineEncodingTransform.class];
}

Boolean SecTransformSetAttribute(SecTransformRef reference, CFStringRef key, CFTypeRef value,
                                 CFErrorRef *error) {
    if (error) *error = NULL;
    if (!isTransform(reference) || !key) {
        transformError(error, kSecTransformInvalidArgument, @"Invalid transform or attribute");
        return false;
    }
    MineEncodingTransform *transform = (id)reference;
    @synchronized (transform) {
        if (transform->executed) {
            transformError(error, kSecTransformErrorUnsupportedAttribute, @"Transform has already executed");
            return false;
        }
        if (CFEqual(key, kSecTransformInputAttributeName)) {
            if (value && CFGetTypeID(value) != CFDataGetTypeID()) {
                transformError(error, kSecTransformErrorInvalidType, @"Encoding input must be data");
                return false;
            }
            NSData *inputCopy = [(NSData *)value copy];
            [transform->input release];
            transform->input = inputCopy;
            return true;
        }
        if (!transform->decoding && CFEqual(key, kSecEncodeLineLengthAttribute)) {
            double length = 0;
            if (value && CFGetTypeID(value) == CFNumberGetTypeID())
                length = [(NSNumber *)value doubleValue];
            else if (value && CFEqual(value, kSecLineLength64))
                length = 64;
            else if (value && CFEqual(value, kSecLineLength76))
                length = 76;
            else if (value) {
                transformError(error, kSecTransformErrorInvalidType, @"Line length must be numeric");
                return false;
            }
            if (!(length >= 0 && length <= INT32_MAX) || (uint32_t)length != length) {
                transformError(error, kSecTransformErrorInvalidInput, @"Invalid line length");
                return false;
            }
            NSNumber *newLength = [[NSNumber alloc] initWithUnsignedInt:(uint32_t)length];
            [transform->lineLength release];
            transform->lineLength = newLength;
            return true;
        }
        transformError(error, kSecTransformErrorAttributeNotFound, @"Unknown or read-only attribute");
        return false;
    }
}

CFTypeRef SecTransformGetAttribute(SecTransformRef reference, CFStringRef key) {
    if (!isTransform(reference) || !key) return NULL;
    MineEncodingTransform *transform = (id)reference;
    @synchronized (transform) {
        if (CFEqual(key, kSecTransformInputAttributeName)) return (CFTypeRef)transform->input;
        if (CFEqual(key, kSecTransformOutputAttributeName)) return (CFTypeRef)transform->output;
        if (!transform->decoding && CFEqual(key, kSecEncodeLineLengthAttribute))
            return (CFTypeRef)transform->lineLength;
        CFStringRef type = transform->decoding ? kSecDecodeTypeAttribute : kSecEncodeTypeAttribute;
        return CFEqual(key, type) ? transform->encoding : NULL;
    }
}

static NSData *wrapEncodedLines(NSData *encoded, NSUInteger lineLength, NSUInteger quantum) {
    if (!lineLength || lineLength >= encoded.length)
        return encoded;
    lineLength = lineLength < quantum ? quantum : lineLength - lineLength % quantum;
    const uint8_t *bytes = encoded.bytes;
    NSUInteger length = encoded.length;
    if (length > NSUIntegerMax - (length - 1) / lineLength)
        return nil;
    NSMutableData *lines = [NSMutableData dataWithCapacity:length + (length - 1) / lineLength];
    for (NSUInteger offset = 0; offset < length;) {
        if (offset) [lines appendBytes:"\n" length:1];
        NSUInteger available = length - offset;
        NSUInteger chunk = available < lineLength ? available : lineLength;
        [lines appendBytes:bytes + offset length:chunk];
        offset += chunk;
    }
    return lines;
}

static NSData *stripEncodingWhitespace(NSData *input) {
    const uint8_t *bytes = input.bytes;
    NSUInteger start = 0;
    NSMutableData *filtered = nil;
    for (NSUInteger i = 0; i < input.length; ++i) {
        uint8_t c = bytes[i];
        if (c != ' ' && c != '\t' && c != '\n' && c != '\r') continue;
        if (!filtered) filtered = [NSMutableData dataWithCapacity:input.length];
        [filtered appendBytes:bytes + start length:i - start];
        start = i + 1;
    }
    if (filtered) [filtered appendBytes:bytes + start length:input.length - start];
    return filtered ?: input;
}

static NSData *encodeBase32(NSData *input) {
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    NSUInteger groups = input.length / 5 + (input.length % 5 != 0);
    if (groups > NSUIntegerMax / 8) return nil;
    NSMutableData *result = [NSMutableData dataWithLength:groups * 8];
    const uint8_t *source = input.bytes;
    uint8_t *target = result.mutableBytes;
    NSUInteger output = 0;
    uint32_t bits = 0;
    unsigned available = 0;
    for (NSUInteger i = 0; i < input.length; ++i) {
        bits = (bits << 8) | source[i];
        available += 8;
        while (available >= 5) {
            available -= 5;
            target[output++] = alphabet[(bits >> available) & 31];
        }
    }
    if (available) target[output++] = alphabet[(bits << (5 - available)) & 31];
    while (output < result.length) target[output++] = '=';
    return result;
}

static NSData *decodeBase32(NSData *input) {
    if (input.length % 8) return nil;
    const uint8_t *source = input.bytes;
    NSUInteger end = input.length;
    while (end && source[end - 1] == '=') --end;
    NSUInteger padding = input.length - end;
    if (padding != 0 && padding != 1 && padding != 3 && padding != 4 && padding != 6) return nil;
    NSUInteger size = end / 8 * 5 + end % 8 * 5 / 8;
    NSMutableData *result = [NSMutableData dataWithLength:size];
    uint8_t *target = result.mutableBytes;
    NSUInteger output = 0;
    uint32_t bits = 0;
    unsigned available = 0;
    for (NSUInteger i = 0; i < end; ++i) {
        uint8_t character = source[i];
        unsigned value;
        if (character >= 'A' && character <= 'Z') value = character - 'A';
        else if (character >= 'a' && character <= 'z') value = character - 'a';
        else if (character >= '2' && character <= '7') value = character - '2' + 26;
        else return nil;
        bits = (bits << 5) | value;
        available += 5;
        if (available >= 8) {
            available -= 8;
            target[output++] = (uint8_t)(bits >> available);
        }
    }
    return (bits & ((1u << available) - 1)) ? nil : result;
}

SecGroupTransformRef SecTransformCreateGroupTransform(void) {
    return (SecGroupTransformRef)[MineTransformGroup new];
}

SecTransformRef SecTransformCreateReadTransformWithReadStream(CFReadStreamRef stream) {
    if (!stream) return NULL;
    MineReadTransform *transform = [MineReadTransform new];
    if (transform) transform->stream = (CFReadStreamRef)CFRetain(stream);
    return (SecTransformRef)transform;
}

SecGroupTransformRef SecTransformConnectTransforms(SecTransformRef source, CFStringRef outputKey,
    SecTransformRef destination, CFStringRef inputKey, SecGroupTransformRef group, CFErrorRef *error) {
    if (error) *error = NULL;
    if (![(id)group isKindOfClass:MineTransformGroup.class] ||
        (!isTransform(source) && ![(id)source isKindOfClass:MineReadTransform.class]) ||
        !isTransform(destination) || source == destination || !outputKey || !inputKey ||
        !CFEqual(outputKey, kSecTransformOutputAttributeName) || !CFEqual(inputKey, kSecTransformInputAttributeName)) {
        transformError(error, kSecTransformInvalidArgument, @"Invalid transform connection");
        return NULL;
    }
    MineTransformGroup *graph = (id)group;
    @synchronized (graph) {
        if (graph->executed) {
            transformError(error, kSecTransformErrorUnsupportedAttribute, @"Transform group has already executed");
            return NULL;
        }
        NSMutableArray *before = nil, *after = nil;
        for (NSMutableArray *chain in graph->chains) {
            if ([chain containsObject:(id)source]) {
                if (chain.lastObject == (id)source) before = chain;
                else {
                    transformError(error, kSecTransformErrorMoreThanOneOutput, @"Source output is already connected");
                    return NULL;
                }
            }
            if ([chain containsObject:(id)destination]) {
                if (chain.firstObject == (id)destination) after = chain;
                else {
                    transformError(error, kSecTransformErrorInvalidInput, @"Destination input is already connected");
                    return NULL;
                }
            }
        }
        if (before && before == after) {
            transformError(error, kSecTransformErrorInvalidInput, @"Transform connection would form a cycle");
            return NULL;
        }
        if (!before) {
            before = [NSMutableArray arrayWithObject:(id)source];
            [graph->chains addObject:before];
        }
        if (after) {
            [before addObjectsFromArray:after];
            [graph->chains removeObjectIdenticalTo:after];
        } else [before addObject:(id)destination];
        return group;
    }
}

static CFTypeRef readTransform(MineReadTransform *transform, CFErrorRef *error) {
    @synchronized (transform) {
        if (transform->executed) {
            transformError(error, kSecTransformErrorMoreThanOneOutput, @"Read transform has already executed");
            return NULL;
        }
        transform->executed = YES;
        CFReadStreamRef stream = transform->stream;
        BOOL opened = CFReadStreamGetStatus(stream) == kCFStreamStatusNotOpen;
        if (opened && !CFReadStreamOpen(stream)) {
            if (error) *error = CFReadStreamCopyError(stream);
            if (error && !*error) transformError(error, kSecTransformErrorInvalidInput, @"Could not open stream");
            return NULL;
        }
        NSMutableData *data = [NSMutableData data];
        uint8_t block[8192];
        CFIndex length;
        @try {
            while ((length = CFReadStreamRead(stream, block, sizeof(block))) > 0)
                [data appendBytes:block length:(NSUInteger)length];
            if (length < 0 && error) {
                *error = CFReadStreamCopyError(stream);
                if (!*error) transformError(error, kSecTransformErrorInvalidInput, @"Could not read stream");
            }
        } @finally {
            if (opened) CFReadStreamClose(stream);
        }
        return length < 0 ? NULL : (CFTypeRef)[data copy];
    }
}

static CFTypeRef executeGroup(MineTransformGroup *group, CFErrorRef *error) {
    NSArray *chain;
    @synchronized (group) {
        if (group->executed || group->chains.count != 1) {
            transformError(error, kSecTransformErrorMoreThanOneOutput, @"The group must have a single output");
            return NULL;
        }
        chain = [[group->chains.firstObject copy] autorelease];
        group->executed = YES;
    }
    CFTypeRef data = NULL;
    for (id stage in chain) {
        if (data) {
            Boolean accepted = SecTransformSetAttribute((SecTransformRef)stage, kSecTransformInputAttributeName, data, error);
            CFRelease(data);
            if (!accepted) return NULL;
        }
        data = SecTransformExecute((SecTransformRef)stage, error);
        if (!data) return NULL;
    }
    return data;
}

CFTypeRef SecTransformExecute(SecTransformRef reference, CFErrorRef *error) {
    if ([(id)reference isKindOfClass:MineTransformGroup.class]) {
        if (error) *error = NULL;
        return executeGroup((id)reference, error);
    }
    if ([(id)reference isKindOfClass:MineReadTransform.class]) {
        if (error) *error = NULL;
        return readTransform((id)reference, error);
    }
    if (error) *error = NULL;
    if (!isTransform(reference)) {
        transformError(error, kSecTransformInvalidArgument, @"Invalid transform");
        return NULL;
    }
    MineEncodingTransform *transform = (id)reference;
    @synchronized (transform) {
        if (transform->executed) {
            transformError(error, kSecTransformErrorMoreThanOneOutput, @"Transform has already executed");
            return NULL;
        }
        if (!transform->input) {
            transformError(error, kSecTransformErrorNotInitializedCorrectly, @"Missing transform input");
            return NULL;
        }
        transform->executed = YES;
        BOOL base32 = transform->encoding == kSecBase32Encoding;
        NSData *output;
        if (transform->decoding) {
            NSData *input = stripEncodingWhitespace(transform->input);
            output = base32 ? decodeBase32(input) :
                [[[NSData alloc] initWithBase64EncodedData:input options:0] autorelease];
        } else {
            NSData *encoded = base32 ? encodeBase32(transform->input) :
                [transform->input base64EncodedDataWithOptions:0];
            output = wrapEncodedLines(encoded, transform->lineLength.unsignedIntValue, base32 ? 8 : 4);
        }
        if (!output) {
            transformError(error, kSecTransformErrorInvalidInput, @"Invalid encoded data");
            return NULL;
        }
        transform->output = [output copy];
        return (CFTypeRef)[transform->output retain];
    }
}

CFStringRef SecCopyErrorMessageString(OSStatus status, void *reserved) {
    (void)reserved;
    CFStringRef message;
    switch (status) {
        case errSecSuccess: message = CFSTR("No error."); break;
        case errSecUnimplemented: message = CFSTR("This operation is unavailable."); break;
        case errSecParam: message = CFSTR("An invalid parameter was supplied."); break;
        case errSecAllocate: message = CFSTR("Memory allocation failed."); break;
        case errSecNotAvailable: message = CFSTR("No keychain is available."); break;
        case errSecAuthFailed: message = CFSTR("Authentication failed."); break;
        case errSecDuplicateItem: message = CFSTR("The item already exists."); break;
        case errSecItemNotFound: message = CFSTR("The item could not be found."); break;
        case errSecBufferTooSmall: message = CFSTR("The output buffer is too small."); break;
        case errSecInvalidSearchRef: message = CFSTR("The search reference is invalid."); break;
        case errSecInteractionNotAllowed: message = CFSTR("User interaction is unavailable."); break;
        case errSecPolicyNotFound: message = CFSTR("The security policy could not be found."); break;
        case errSecUnknownFormat: message = CFSTR("The data format is unknown."); break;
        case errSecDecode: message = CFSTR("The data could not be decoded."); break;
        case errSecInvalidCertificateRef: message = CFSTR("The certificate reference is invalid."); break;
        case errSecVerifyFailed:
        case CSSMERR_TP_VERIFICATION_FAILURE: message = CFSTR("The signature could not be verified."); break;
        case CSSMERR_TP_CERT_REVOKED: message = CFSTR("The certificate was revoked."); break;
        case CSSMERR_TP_CERT_EXPIRED: message = CFSTR("The certificate has expired."); break;
        case CSSMERR_TP_CERT_NOT_VALID_YET: message = CFSTR("The certificate is not yet valid."); break;
        case CSSMERR_TP_NOT_TRUSTED: message = CFSTR("The certificate chain is not trusted."); break;
        case CSSMERR_APPLETP_HOSTNAME_MISMATCH: message = CFSTR("The certificate does not match the host name."); break;
        case CSSMERR_APPLETP_INCOMPLETE_REVOCATION_CHECK: message = CFSTR("Certificate revocation could not be checked."); break;
        case CSSMERR_TP_VERIFY_ACTION_FAILED: message = CFSTR("The certificate failed the trust policy."); break;
        case errSecMissingEntitlement: message = CFSTR("A required entitlement is missing."); break;
        default: return NULL;
    }
    return (CFStringRef)CFRetain(message);
}
