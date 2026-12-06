/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <string.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "string failed line %d: %s\n", __LINE__, #x);                          \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
@interface TwoLetters : NSString
@end
@implementation TwoLetters
- (NSUInteger)length {
    return 2;
}
- (unichar)characterAtIndex:(NSUInteger)i {
    return i == 0 ? 'm' : 'e';
}
@end
int main(void) {
    @autoreleasepool {
        NSString *ascii = @"Mine", *unicode = @"桥😀", *embedded = @"x\0z";
        TEST(ascii.length == 4 && [ascii isKindOfClass:[NSString class]]);
        TEST(unicode.length == 3 && [unicode characterAtIndex:1] == 0xd83d &&
             [unicode characterAtIndex:2] == 0xde00);
        TEST(!strcmp(unicode.UTF8String, "桥😀") && !memcmp(embedded.UTF8String, "x\0z", 4));
        const char bytes[] = {'A', 0, 'B'};
        NSString *nul = [[NSString alloc] initWithBytes:bytes
                                                 length:3
                                               encoding:NSUTF8StringEncoding];
        TEST(nul.length == 3 && [nul isEqualToString:@"A\0B"] && nul.hash == [@"A\0B" hash]);
        TEST(![NSString stringWithUTF8String:"\xc0\xaf"] &&
             ![NSString stringWithUTF8String:"\xf0\x9f"]);
        TEST(![@"é" isEqualToString:@"e\u0301"]);
        TEST([[[TwoLetters new] substringWithRange:NSMakeRange(0, 2)] isEqualToString:@"me"]);
        TEST([[[NSString stringWithUTF8String:"桥😀"] substringFromIndex:1] isEqualToString:@"😀"]);
        NSString *half = [unicode substringWithRange:NSMakeRange(2, 1)];
        TEST(half.length == 1 && [half characterAtIndex:0] == 0xde00);
        NSString *shortened = [unicode stringByPaddingToLength:2 withString:@"x" startingAtIndex:0];
        TEST(shortened.length == 2 && [shortened characterAtIndex:1] == 0xd83d);
        TEST([[ascii stringByPaddingToLength:12 withString:@"abc" startingAtIndex:1]
                isEqualToString:@"Minebcabcabc"]);
        NSMutableString *source = [NSMutableString stringWithString:@"0123456789桥😀"];
        NSString *slice = [source substringWithRange:NSMakeRange(1, 12)];
        [source setString:@"changed"];
        TEST([slice isEqualToString:@"123456789桥😀"]);
        NSMutableString *m = [unicode mutableCopy];
        NSString *saved = [m copy];
        [m replaceCharactersInRange:NSMakeRange(1, 2) withString:m];
        TEST([m isEqualToString:@"桥桥😀"] && [saved isEqualToString:unicode]);
        [m deleteCharactersInRange:NSMakeRange(0, 2)];
        [m insertString:ascii atIndex:0];
        TEST([m isEqualToString:@"Mine😀"] && !strcmp([m UTF8String], "Mine😀"));
        char fixed[5] = {0};
        TEST([ascii getCString:fixed maxLength:5 encoding:NSASCIIStringEncoding] &&
             !strcmp(fixed, "Mine"));
        TEST(![unicode getCString:fixed maxLength:5 encoding:NSASCIIStringEncoding]);
        const unsigned char bom[] = {0xfe, 0xff, 0x68, 0x65};
        TEST([[[NSString alloc] initWithBytes:bom + 2 length:2
                                     encoding:NSUTF16StringEncoding] isEqualToString:@"桥"]);
        TEST([[[NSString alloc] initWithBytes:bom length:4
                                     encoding:NSUTF16StringEncoding] isEqualToString:@"桥"]);
        TEST([unicode lengthOfBytesUsingEncoding:NSUTF8StringEncoding] == 7);
        BOOL caught = NO;
        @try {
            [ascii stringByPaddingToLength:5 withString:@"" startingAtIndex:0];
        } @catch (NSException *e) {
            caught = [e.name isEqualToString:NSInvalidArgumentException];
        }
        TEST(caught);
        caught = NO;
        @try {
            [ascii substringWithRange:NSMakeRange((NSUInteger)-1, 2)];
        } @catch (NSException *e) {
            caught = [e.name isEqualToString:NSRangeException] && e.reason.length > 0;
        }
        TEST(caught);
        NSMutableString *reason = [NSMutableString stringWithString:@"before"];
        NSException *e = [NSException exceptionWithName:NSInvalidArgumentException
                                                 reason:reason
                                               userInfo:nil];
        [reason setString:@"after"];
        caught = NO;
        @try {
            [e raise];
        } @catch (NSException *same) {
            caught = e == same && [same.reason isEqualToString:@"before"];
        }
        TEST(caught);
        __weak NSString *immortal;
        @autoreleasepool {
            immortal = unicode;
            TEST([[immortal copy] isEqual:unicode]);
        }
        TEST(immortal == unicode);
        TEST([[@"ＡＢＣ" stringByApplyingTransform:NSStringTransformFullwidthToHalfwidth reverse:NO] isEqual:@"ABC"]);
        TEST([[@"カナ" stringByApplyingTransform:NSStringTransformHiraganaToKatakana reverse:YES] isEqual:@"かな"]);
        NSMutableString *transformed = [NSMutableString stringWithString:@"ＡＢＣ"];
        NSRange updated = NSMakeRange(NSNotFound, 0);
        TEST([transformed applyTransform:NSStringTransformFullwidthToHalfwidth reverse:NO
                                  range:NSMakeRange(1, 1) updatedRange:&updated]);
        TEST([transformed isEqual:@"ＡBＣ"] && NSEqualRanges(updated, NSMakeRange(1, 1)));
        TEST(![transformed applyTransform:@"NoSuchLanguage-NoSuchTransform" reverse:NO
                                   range:NSMakeRange(0, 3) updatedRange:&updated]);
        TEST([transformed isEqual:@"ＡBＣ"] && NSEqualRanges(updated, NSMakeRange(1, 1)));
    }
    puts("foundation-strings:literals utf16 utf8 embedded-nul mutation subclass exceptions");
    return 0;
}
