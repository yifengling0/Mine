/* SPDX-License-Identifier: MIT */
#pragma once
#include <MacTypes.h>
#include <CoreText/CoreText.h>

typedef CGRect HIRect;
typedef uint32_t ThemeDrawState;
typedef uint16_t ThemeFontID;
typedef uint32_t HIThemeOrientation;
typedef uint32_t HIThemeTextHorizontalFlush;
typedef uint32_t HIThemeTextVerticalFlush;
typedef uint32_t HIThemeTextBoxOptions;
typedef uint32_t HIThemeTextTruncation;

enum { kHIThemeOrientationNormal, kHIThemeOrientationInverted };
enum {
    kHIThemeTextHorizontalFlushLeft, kHIThemeTextHorizontalFlushCenter,
    kHIThemeTextHorizontalFlushRight, kHIThemeTextHorizontalFlushDefault,
};
enum {
    kHIThemeTextVerticalFlushTop, kHIThemeTextVerticalFlushCenter,
    kHIThemeTextVerticalFlushBottom, kHIThemeTextVerticalFlushDefault,
};
enum {
    kHIThemeTextTruncationNone, kHIThemeTextTruncationMiddle,
    kHIThemeTextTruncationEnd, kHIThemeTextTruncationDefault,
};
enum {
    kHIThemeTextBoxOptionNone = 0,
    kHIThemeTextBoxOptionStronglyVertical = 1 << 1,
    kHIThemeTextBoxOptionEngraved = 1 << 2,
    kHIThemeTextBoxOptionDontClip = 1 << 18,
};
enum { kHIThemeTextInfoVersionZero, kHIThemeTextInfoVersionOne };
enum {
    kThemeSystemFont, kThemeSmallSystemFont, kThemeSmallEmphasizedSystemFont, kThemeViewsFont,
    kThemeEmphasizedSystemFont, kThemeApplicationFont, kThemeLabelFont,
    kThemeSystemFontDetail, kThemeSystemFontDetailEmphasized,
    kThemeMenuTitleFont = 100, kThemeMenuItemFont, kThemeMenuItemMarkFont,
    kThemeMenuItemCmdKeyFont, kThemeWindowTitleFont, kThemePushButtonFont,
    kThemeUtilityWindowTitleFont, kThemeAlertHeaderFont, kThemeToolbarFont,
    kThemeMiniSystemFont, kThemeCurrentPortFont = 200, kThemeSpecifiedFont,
};
enum { kThemeStateInactive = 0, kThemeStateActive = 1,
       kThemeStateUnavailable = 7, kThemeStateUnavailableInactive = 8 };

#pragma pack(push, 2)
typedef struct HIThemeTextInfo {
    uint32_t version;
    ThemeDrawState state;
    ThemeFontID fontID;
    HIThemeTextHorizontalFlush horizontalFlushness;
    HIThemeTextVerticalFlush verticalFlushness;
    HIThemeTextBoxOptions options;
    HIThemeTextTruncation truncationPosition;
    uint32_t truncationMaxLines;
    Boolean truncationHappened;
    uint8_t filler1;
    CTFontRef font;
} HIThemeTextInfo;
#pragma pack(pop)

CF_EXTERN_C_BEGIN
CTFontUIFontType HIThemeGetUIFontType(ThemeFontID fontID);
OSStatus HIThemeGetTextDimensions(CFTypeRef text, CGFloat width, HIThemeTextInfo *info,
                                   CGFloat *outWidth, CGFloat *outHeight, CGFloat *outBaseline);
OSStatus HIThemeDrawTextBox(CFTypeRef text, const HIRect *bounds, HIThemeTextInfo *info,
                             CGContextRef context, HIThemeOrientation orientation);
CF_EXTERN_C_END
