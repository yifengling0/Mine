/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <Security/Security.h>

static NSData *transform(NSData *input, CFStringRef encoding, BOOL decode, CFErrorRef *error) {
    SecTransformRef stage = decode ? SecDecodeTransformCreate(encoding, error) :
                                    SecEncodeTransformCreate(encoding, error);
    if (!stage) return nil;
    NSData *output = nil;
    if (SecTransformSetAttribute(stage, kSecTransformInputAttributeName, (CFDataRef)input, error))
        output = [(NSData *)SecTransformExecute(stage, error) autorelease];
    CFRelease(stage);
    return output;
}

int main(void) {
    @autoreleasepool {
        NSArray *vectors = @[@[@"", @""], @[@"f", @"MY======"], @[@"fo", @"MZXQ===="],
            @[@"foo", @"MZXW6==="], @[@"foob", @"MZXW6YQ="], @[@"fooba", @"MZXW6YTB"],
            @[@"foobar", @"MZXW6YTBOI======"]];
        for (NSArray *entry in vectors) {
            NSData *plain = [entry[0] dataUsingEncoding:NSUTF8StringEncoding];
            NSData *encoded = [entry[1] dataUsingEncoding:NSUTF8StringEncoding];
            CHECK([transform(plain, kSecBase32Encoding, NO, NULL) isEqual:encoded]);
            CHECK([transform(encoded, kSecBase32Encoding, YES, NULL) isEqual:plain]);
        }
        NSData *plain = [@"foobar" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *wrapped = [@"mzxw6ytb\noi======" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([transform(wrapped, kSecBase32Encoding, YES, NULL) isEqual:plain]);
        for (NSString *bad in @[@"MZ======", @"MY=Q====", @"========", @"MY"]) {
            CFErrorRef error = NULL;
            CHECK(!transform([bad dataUsingEncoding:NSUTF8StringEncoding], kSecBase32Encoding, YES, &error));
            CHECK(error && CFErrorGetCode(error) == kSecTransformErrorInvalidInput);
            CFRelease(error);
        }
        NSData *base64 = [@"Zm9vYmFy" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([transform(plain, kSecBase64Encoding, NO, NULL) isEqual:base64]);
        CHECK([transform(base64, kSecBase64Encoding, YES, NULL) isEqual:plain]);
        puts("security encoding: Base32 and Base64 round trips");
    }
    return 0;
}
