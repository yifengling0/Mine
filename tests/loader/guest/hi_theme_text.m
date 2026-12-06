/* SPDX-License-Identifier: MIT */
#import <Carbon/HITheme.h>
#import <Foundation/Foundation.h>
#include <stddef.h>
#include <stdio.h>

_Static_assert(sizeof(HIThemeTextInfo) == 40 && offsetof(HIThemeTextInfo, font) == 32,
               "LP64 HIToolbox text parameter layout");
#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "HIThemeText line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

int main(void) {
    @autoreleasepool {
        HIThemeTextInfo info = {.version = 1, .state = kThemeStateActive, .fontID = kThemeSystemFont};
        CFStringRef text = CFSTR("A theme drawing must wrap words and retain its baseline.");
        CGFloat width = 0, height = 0, baseline = 0;
        CHECK(!HIThemeGetTextDimensions(text, 0, &info, &width, &height, &baseline));
        CHECK(width > 100 && baseline > 0 && baseline < height);
        CGFloat oneLineHeight = height;
        CHECK(!HIThemeGetTextDimensions(text, 100, &info, &width, &height, &baseline));
        if (width > 100 || height <= oneLineHeight)
            fprintf(stderr, "wrapped width=%g height=%g one-line height=%g\n", width, height, oneLineHeight);
        CHECK(width <= 100 && height > oneLineHeight && !info.truncationHappened);
        info.truncationPosition = kHIThemeTextTruncationEnd;
        info.truncationMaxLines = 1;
        CHECK(!HIThemeGetTextDimensions(text, 100, &info, &width, &height, &baseline));
        CHECK(width > 0 && width <= 100 && height <= 1.1 * oneLineHeight && info.truncationHappened);
        CHECK(HIThemeGetUIFontType(kThemeMiniSystemFont) == kCTFontUIFontMiniSystem);
        CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontMiniSystem, 0, NULL);
        CHECK(font && CTFontGetSize(font) < 13);
        info.fontID = kThemeSpecifiedFont;
        info.font = font;

        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(NULL, 160, 80, 8, 160 * 4, space,
                                                     kCGImageAlphaPremultipliedLast);
        CHECK(context);
        CGContextSetRGBFillColor(context, 1, 0, 0, 1);
        CGContextSetTextPosition(context, 11, 12);
        HIRect bounds = CGRectMake(10, 10, 100, 50);
        CHECK(!HIThemeDrawTextBox(text, &bounds, &info, context, kHIThemeOrientationInverted));
        CGPoint position = CGContextGetTextPosition(context);
        CHECK(position.x == 11 && position.y == 12);
        const unsigned char *data = CGBitmapContextGetData(context);
        unsigned painted = 0;
        for (size_t i = 0; i < 160 * 80 * 4; ++i) painted += data[i] != 0;
        CHECK(painted > 0);
        CGContextRelease(context);
        CGColorSpaceRelease(space);
        CFRelease(font);
        puts("HITheme font selection, wrapping, truncation, layout and drawing passed");
    }
    return 0;
}
