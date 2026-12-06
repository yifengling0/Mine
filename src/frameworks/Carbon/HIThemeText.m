/* SPDX-License-Identifier: MIT */
#import <Carbon/HITheme.h>
#import <Foundation/Foundation.h>
#include <math.h>

typedef struct {
    CGFloat width, height, baseline;
    CGFloat defaultAscent, defaultDescent;
    NSArray *lines;
} ThemeTextLayout;

static BOOL validTextInfo(const HIThemeTextInfo *info) {
    return info && info->version <= kHIThemeTextInfoVersionOne &&
           info->horizontalFlushness <= kHIThemeTextHorizontalFlushDefault &&
           info->verticalFlushness <= kHIThemeTextVerticalFlushDefault &&
           info->truncationPosition <= kHIThemeTextTruncationDefault;
}

CTFontUIFontType HIThemeGetUIFontType(ThemeFontID fontID) {
    static const CTFontUIFontType common[] = {
        kCTFontUIFontSystem, kCTFontUIFontSmallSystem, kCTFontUIFontSmallEmphasizedSystem, kCTFontUIFontViews,
        kCTFontUIFontEmphasizedSystem, kCTFontUIFontApplication, kCTFontUIFontLabel,
        kCTFontUIFontSystemDetail, kCTFontUIFontEmphasizedSystemDetail,
    };
    static const CTFontUIFontType controls[] = {
        kCTFontUIFontMenuTitle, kCTFontUIFontMenuItem, kCTFontUIFontMenuItemMark, kCTFontUIFontMenuItemCmdKey,
        kCTFontUIFontWindowTitle, kCTFontUIFontPushButton, kCTFontUIFontUtilityWindowTitle,
        kCTFontUIFontAlertHeader, kCTFontUIFontToolbar, kCTFontUIFontMiniSystem,
    };
    if (fontID < sizeof(common) / sizeof(common[0])) return common[fontID];
    if (fontID >= kThemeMenuTitleFont && fontID <= kThemeMiniSystemFont)
        return controls[fontID - kThemeMenuTitleFont];
    return kCTFontUIFontNone;
}

static CTFontRef themeFont(const HIThemeTextInfo *info) {
    if (info->fontID == kThemeSpecifiedFont) {
        if (info->version != kHIThemeTextInfoVersionOne || !info->font ||
            CFGetTypeID(info->font) != CTFontGetTypeID()) return NULL;
        return (CTFontRef)CFRetain(info->font);
    }
    CTFontUIFontType type = HIThemeGetUIFontType(info->fontID);
    if (type == kCTFontUIFontNone) type = kCTFontUIFontSystem;
    return CTFontCreateUIFontForLanguage(type, 0, NULL);
}

static NSAttributedString *themeString(CFTypeRef text, const HIThemeTextInfo *info, CTFontRef font) {
    if ([(id)text isKindOfClass:NSAttributedString.class]) return (NSAttributedString *)text;
    if (![(id)text isKindOfClass:NSString.class]) return nil;
    NSDictionary *attributes = @{
        (id)kCTFontAttributeName: (id)font,
        (id)kCTForegroundColorFromContextAttributeName: @YES,
        (id)kCTVerticalFormsAttributeName: @((info->options & kHIThemeTextBoxOptionStronglyVertical) != 0),
    };
    return [[[NSAttributedString alloc] initWithString:(NSString *)text attributes:attributes] autorelease];
}

static CTLineRef shortenedLine(NSAttributedString *text, CFIndex start, CGFloat width,
                               HIThemeTextTruncation truncation) {
    NSRange rest = NSMakeRange(start, text.length - start);
    NSMutableAttributedString *content = [[[text attributedSubstringFromRange:rest] mutableCopy] autorelease];
    NSCharacterSet *newlines = NSCharacterSet.newlineCharacterSet;
    for (NSUInteger i = 0; i < content.length; ++i) {
        if ([newlines characterIsMember:[content.string characterAtIndex:i]])
            [content replaceCharactersInRange:NSMakeRange(i, 1) withString:@" "];
    }
    NSDictionary *attributes = [text attributesAtIndex:start effectiveRange:NULL];
    NSAttributedString *ellipsis = [[[NSAttributedString alloc] initWithString:@"…"
                                                                       attributes:attributes] autorelease];
    CTLineRef token = CTLineCreateWithAttributedString((CFAttributedStringRef)ellipsis);
    CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)content);
    if (token && line && CTLineGetTypographicBounds(line, NULL, NULL, NULL) <= width) {
        CFRelease(line);
        [content appendAttributedString:ellipsis];
        line = CTLineCreateWithAttributedString((CFAttributedStringRef)content);
    }
    CTLineRef result = NULL;
    if (line && token) {
        CTLineTruncationType type = truncation == kHIThemeTextTruncationMiddle ?
            kCTLineTruncationMiddle : kCTLineTruncationEnd;
        result = CTLineCreateTruncatedLine(line, width, type, token);
    }
    if (line) CFRelease(line);
    if (token) CFRelease(token);
    return result;
}

static OSStatus layoutText(CFTypeRef input, CGFloat width, CGFloat height,
                           HIThemeTextInfo *info, ThemeTextLayout *output) {
    if (!validTextInfo(info) || !input || !isfinite(width) || width < 0) return -50;
    info->truncationHappened = false;
    CTFontRef font = themeFont(info);
    if (!font) return -50;
    NSAttributedString *text = themeString(input, info, font);
    CGFloat defaultAscent = CTFontGetAscent(font), defaultDescent = CTFontGetDescent(font);
    output->defaultAscent = defaultAscent;
    output->defaultDescent = defaultDescent;
    CFRelease(font);
    if (!text) return -50;
    if (text.length == 0) return 0;

    const CGFloat extent = 0x1p24;
    const CGFloat layoutWidth = width > 0 ? fmin(width, extent) : extent;
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, layoutWidth, extent), NULL);
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)text);
    CTFrameRef frame = path && setter ? CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL) : NULL;
    if (setter) CFRelease(setter);
    if (path) CGPathRelease(path);
    if (!frame) return -108;
    NSArray *allLines = (NSArray *)CTFrameGetLines(frame);
    NSMutableArray *lines = [NSMutableArray array];
    BOOL truncate = info->truncationPosition != kHIThemeTextTruncationNone;
    NSUInteger limit = truncate && info->truncationMaxLines ? info->truncationMaxLines : allLines.count;
    CGFloat measuredHeight = 0;
    for (id object in allLines) {
        if (lines.count >= limit) break;
        CGFloat ascent, descent, leading;
        CTLineGetTypographicBounds((CTLineRef)object, &ascent, &descent, &leading);
        CGFloat lineHeight = ascent + descent + leading;
        if (lineHeight <= 0) lineHeight = defaultAscent + defaultDescent;
        if (lines.count && measuredHeight + lineHeight > height) break;
        [lines addObject:object];
        measuredHeight += lineHeight;
    }
    if (truncate && lines.count > 0 && lines.count < allLines.count) {
        CTLineRef last = (CTLineRef)lines.lastObject;
        CFIndex start = CTLineGetStringRange(last).location;
        CTLineRef replacement = start >= 0 && (NSUInteger)start < text.length ?
            shortenedLine(text, start, layoutWidth, info->truncationPosition) : NULL;
        [lines removeLastObject];
        if (replacement) {
            [lines addObject:(id)replacement];
            CFRelease(replacement);
        }
        info->truncationHappened = true;
    }
    for (id object in lines) {
        CGFloat ascent, descent, leading;
        CTLineRef line = (CTLineRef)object;
        CGFloat lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading) -
            CTLineGetTrailingWhitespaceWidth(line);
        if (ascent + descent + leading <= 0) {
            ascent = defaultAscent;
            descent = defaultDescent;
        }
        if (!output->height) output->baseline = ascent;
        output->height += ascent + descent + leading;
        output->width = fmax(output->width, lineWidth);
    }
    output->lines = lines;
    CFRelease(frame);
    return 0;
}

OSStatus HIThemeGetTextDimensions(CFTypeRef text, CGFloat width, HIThemeTextInfo *info,
                                   CGFloat *outWidth, CGFloat *outHeight, CGFloat *outBaseline) {
    @autoreleasepool {
        ThemeTextLayout layout = {0};
        OSStatus result = layoutText(text, width, INFINITY, info, &layout);
        if (result) return result;
        if (outWidth) *outWidth = layout.width;
        if (outHeight) *outHeight = layout.height;
        if (outBaseline) *outBaseline = layout.baseline;
        return 0;
    }
}

OSStatus HIThemeDrawTextBox(CFTypeRef text, const HIRect *bounds, HIThemeTextInfo *info,
                             CGContextRef context, HIThemeOrientation orientation) {
    if (!bounds || !context || orientation > kHIThemeOrientationInverted ||
        !isfinite(bounds->origin.x) || !isfinite(bounds->origin.y) ||
        !isfinite(bounds->size.width) || !isfinite(bounds->size.height) ||
        bounds->size.width <= 0 || bounds->size.height <= 0) return -50;
    @autoreleasepool {
        ThemeTextLayout layout = {0};
        BOOL clip = !info || (info->options & kHIThemeTextBoxOptionDontClip) == 0;
        CGFloat height = clip ? bounds->size.height : INFINITY;
        OSStatus status = layoutText(text, bounds->size.width, height, info, &layout);
        if (status) return status;
        CGFloat spare = fmax(0, bounds->size.height - layout.height);
        CGFloat offset = info->verticalFlushness == kHIThemeTextVerticalFlushBottom ? spare :
            info->verticalFlushness == kHIThemeTextVerticalFlushCenter ? spare / 2 : 0;
        CGFloat horizontal = info->horizontalFlushness == kHIThemeTextHorizontalFlushRight ? 1 :
            info->horizontalFlushness == kHIThemeTextHorizontalFlushCenter ? 0.5 : 0;
        CGAffineTransform textMatrix = CGContextGetTextMatrix(context);
        CGPoint textPosition = CGContextGetTextPosition(context);
        CGContextSaveGState(context);
        @try {
            if (clip) CGContextClipToRect(context, *bounds);
            if (orientation == kHIThemeOrientationNormal) {
                CGContextTranslateCTM(context, bounds->origin.x, bounds->origin.y);
                CGContextScaleCTM(context, 1, -1);
            } else {
                CGContextTranslateCTM(context, bounds->origin.x, CGRectGetMaxY(*bounds));
            }
            CGContextSetTextMatrix(context, CGAffineTransformIdentity);
            if (info->state == kThemeStateUnavailable || info->state == kThemeStateUnavailableInactive)
                CGContextSetGrayFillColor(context, 0.5, 1);
            for (id object in layout.lines) {
                CGFloat ascent, descent, leading;
                CTLineRef line = (CTLineRef)object;
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
                if (ascent + descent + leading <= 0) {
                    ascent = layout.defaultAscent;
                    descent = layout.defaultDescent;
                }
                CGFloat x = CTLineGetPenOffsetForFlush(line, horizontal, bounds->size.width);
                CGContextSetTextPosition(context, x, -(offset + ascent));
                CTLineDraw(line, context);
                offset += ascent + descent + leading;
            }
        } @finally {
            CGContextRestoreGState(context);
            CGContextSetTextMatrix(context, textMatrix);
            CGContextSetTextPosition(context, textPosition.x, textPosition.y);
        }
        return 0;
    }
}
