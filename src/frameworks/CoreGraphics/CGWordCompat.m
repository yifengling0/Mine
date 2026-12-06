/* SPDX-License-Identifier: MIT -- CoreGraphics PDF context, PSConverter, Display & EventSource compat for Office 16.55. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>

const CFStringRef kCGPDFContextMediaBox = CFSTR("MediaBox");

void CGContextBeginPage(CGContextRef c, const CGRect *mediaBox) { (void)c; (void)mediaBox; }
void CGContextEndPage(CGContextRef c) { (void)c; }
void CGContextClipToMask(CGContextRef c, CGRect rect, CGImageRef mask) {
    (void)mask;
    if (c) CGContextClipToRect(c, rect);
}
void CGContextReplacePathWithStrokedPath(CGContextRef c) { (void)c; }
void CGContextSetGrayStrokeColor(CGContextRef c, CGFloat gray, CGFloat alpha) {
    if (c) CGContextSetRGBStrokeColor(c, gray, gray, gray, alpha);
}
void CGContextStrokeRectWithWidth(CGContextRef c, CGRect rect, CGFloat width) {
    if (!c) return;
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, width);
    CGContextStrokeRect(c, rect);
    CGContextRestoreGState(c);
}

CGDataProviderRef CGDataProviderCreateWithFilename(const char *filename) {
    if (!filename) return NULL;
    NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:filename]];
    return d ? CGDataProviderCreateWithCFData((CFDataRef)d) : NULL;
}

CFStringRef CGDisplayModeCopyPixelEncoding(CGDisplayModeRef mode) {
    (void)mode;
    return (CFStringRef)[@"--------RRRRRRRRGGGGGGGGBBBBBBBB" copy];
}
uint32_t CGEventSourceCounterForEventType(int32_t stateID, uint32_t eventType) {
    (void)stateID; (void)eventType; return 0;
}
uint64_t CGEventSourceFlagsState(int32_t stateID) { (void)stateID; return 0; }
double CGEventSourceSecondsSinceLastEventType(int32_t stateID, uint32_t eventType) {
    (void)stateID; (void)eventType; return 10.0;
}
CFStringRef CGFontCopyFullName(CGFontRef font) {
    CFStringRef ps = font ? CGFontCopyPostScriptName(font) : NULL;
    return ps ? ps : (CFStringRef)[@"Helvetica" copy];
}
int32_t CGGetDisplaysWithPoint(CGPoint point, uint32_t maxDisplays, uint32_t *displays, uint32_t *matchingDisplayCount) {
    (void)point;
    uint32_t mainId = CGMainDisplayID();
    if (displays && maxDisplays > 0) displays[0] = mainId;
    if (matchingDisplayCount) *matchingDisplayCount = 1;
    return 0;
}
CGImageRef CGImageCreateWithMask(CGImageRef image, CGImageRef mask) {
    (void)mask;
    return image ? CGImageRetain(image) : NULL;
}
CGContextRef CGPDFContextCreate(CGDataConsumerRef consumer, const CGRect *mediaBox, CFDictionaryRef auxiliaryInfo) {
    (void)consumer; (void)auxiliaryInfo;
    CGRect box = mediaBox ? *mediaBox : CGRectMake(0, 0, 612, 792);
    size_t w = box.size.width > 1 ? (size_t)box.size.width : 612;
    size_t h = box.size.height > 1 ? (size_t)box.size.height : 792;
    if (w > 2048) w = 2048;
    if (h > 2048) h = 2048;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    if (cs) CGColorSpaceRelease(cs);
    return ctx;
}
void CGPDFContextBeginPage(CGContextRef c, CFDictionaryRef pageInfo) { (void)c; (void)pageInfo; }
void CGPDFContextEndPage(CGContextRef c) { (void)c; }
void CGPDFContextClose(CGContextRef c) { (void)c; }

void *CGPSConverterCreate(void *info, const void *callbacks, CFDictionaryRef options) {
    (void)info; (void)callbacks; (void)options;
    return [[NSObject alloc] init];
}
bool CGPSConverterConvert(void *converter, CGDataProviderRef provider, CGDataConsumerRef consumer, CFDictionaryRef options) {
    (void)converter; (void)provider; (void)consumer; (void)options;
    return false;
}
int32_t CGWindowLevelForKey(int32_t key) {
    switch (key) {
    case 0: return -2147483643; /* base */
    case 2: return -2147483623; /* desktop */
    case 4: return 0;           /* normal */
    case 5: return 3;           /* floating */
    case 6: return 8;           /* modalPanel */
    case 8: return 24;          /* mainMenu */
    case 9: return 25;          /* status */
    case 10: return 101;        /* popUpMenu */
    case 11: return 102;        /* overlay */
    case 12: return 200;        /* help */
    case 13: return 1000;       /* dragging */
    case 14: return 1000;       /* screenSaver */
    default: return 0;
    }
}

/* ---------------- Excel & PowerPoint 16.55 CoreGraphics additions ---------------- */
const CFStringRef kCGDisplayShowDuplicateLowResolutionModes = CFSTR("kCGDisplayShowDuplicateLowResolutionModes");

CGContextRef CGDisplayGetDrawingContext(uint32_t display) {
    (void)display;
    return NULL;
}
int32_t CGBeginDisplayConfiguration(void **config) {
    if (!config) return 1000;
    *config = calloc(1, 16);
    return *config ? 0 : 1001;
}
int32_t CGCancelDisplayConfiguration(void *config) {
    free(config);
    return 0;
}
int32_t CGCompleteDisplayConfiguration(void *config, uint32_t option) {
    (void)option;
    free(config);
    return 0;
}
int32_t CGConfigureDisplayMirrorOfDisplay(void *config, uint32_t display, uint32_t master) {
    (void)config; (void)display; (void)master;
    return 0;
}
bool CGDisplayIsInMirrorSet(uint32_t display) { (void)display; return false; }
bool CGDisplayIsAlwaysInMirrorSet(uint32_t display) { (void)display; return false; }
int32_t CGDisplaySetDisplayMode(uint32_t display, CGDisplayModeRef mode, CFDictionaryRef options) {
    (void)display; (void)mode; (void)options;
    return 0;
}
void CGRestorePermanentDisplayConfiguration(void) {}
CGContextRef CGPDFContextCreateWithURL(CFURLRef url, const CGRect *mediaBox, CFDictionaryRef auxiliaryInfo) {
    (void)url;
    return CGPDFContextCreate(NULL, mediaBox, auxiliaryInfo);
}
void CGPDFContextAddDestinationAtPoint(CGContextRef c, CFStringRef name, CGPoint point) {
    (void)c; (void)name; (void)point;
}
void CGPDFContextSetDestinationForRect(CGContextRef c, CFStringRef name, CGRect rect) {
    (void)c; (void)name; (void)rect;
}
void CGPDFContextSetURLForRect(CGContextRef c, CFURLRef url, CGRect rect) {
    (void)c; (void)url; (void)rect;
}
