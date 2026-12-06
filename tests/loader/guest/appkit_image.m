/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <string.h>
@interface NSGraphicsContext (ImageProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)w height:(NSUInteger)h;
@end
@interface NSGraphicsContext (PixelProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels
                                width:(NSUInteger)width
                               height:(NSUInteger)height;
- (void)mineSetView:(NSView *)view;
@end
@interface NSImage (PixelProbe)
- (NSImage *)mineAtlasImageAtX:(NSUInteger)x bottom:(NSUInteger)y width:(NSUInteger)width height:(NSUInteger)height;
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels
                                           width:(NSUInteger)width
                                          height:(NSUInteger)height;
@end
@interface PixelFlippedView : NSView
@end

@interface PixelTestImage : NSImage
@end
@implementation PixelTestImage
@end
@implementation PixelFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

static const uint32_t background = 0xff0000ff;
static NSGraphicsContext *canvas(uint32_t **pixels) {
    *pixels = calloc(36, sizeof(**pixels));
    CHECK(*pixels);
    for (unsigned i = 0; i < 36; ++i)
        (*pixels)[i] = background;
    NSGraphicsContext *context = [NSGraphicsContext mineContextWithPixels:*pixels width:6 height:6];
    [NSGraphicsContext setCurrentContext:context];
    return context;
}
static void expectBlock(const uint32_t *pixels, unsigned left, unsigned top, unsigned width,
                        unsigned height, const uint32_t *expected) {
    for (unsigned row = 0; row < 6; ++row)
        for (unsigned column = 0; column < 6; ++column) {
            uint32_t wanted =
                row >= top && row < top + height && column >= left && column < left + width
                    ? expected[(row - top) * width + column - left]
                    : background;
            if (pixels[row * 6 + column] != wanted) {
                fprintf(stderr, "image-pixel-copy:(%u,%u) got %08x expected %08x\n", column, row,
                        pixels[row * 6 + column], wanted);
                abort();
            }
        }
}
static void draw(NSImage *image, NSCompositingOperation operation, BOOL respect) {
    [image drawInRect:NSMakeRect(1, 1, 2, 2)
              fromRect:NSZeroRect
             operation:operation
              fraction:1
        respectFlipped:respect
                 hints:nil];
}
static void drawIntoQuartzContext(void) {
    const uint32_t cap[] = {0xffffffff};
    const uint32_t stripe[] = {0xffff0000, 0xff00ff00};
    NSImage *end = [NSImage mineImageWithPremultipliedPixels:cap width:1 height:1];
    NSImage *center = [NSImage mineImageWithPremultipliedPixels:stripe width:2 height:1];
    uint32_t pixels[36];
    for (unsigned i = 0; i < 36; ++i) pixels[i] = background;
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef quartz = CGBitmapContextCreate(pixels, 6, 6, 8, 24, rgb,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    CHECK(quartz);
    CGContextTranslateCTM(quartz, 1, 1);
    const CGRect clip[] = {CGRectNull, CGRectMake(0, 0, 4, 1)};
    CGContextClipToRects(quartz, clip, 2);
    CGContextClipToRect(quartz, CGRectInfinite);
    CGContextSetInterpolationQuality(quartz, kCGInterpolationNone);
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:quartz flipped:NO]];
    NSDrawThreePartImage(NSMakeRect(0, 0, 5, 1), end, center, end, NO, NSCompositeSourceOver, 1, NO);
    const uint32_t expected[] = {cap[0], stripe[0], stripe[1], stripe[0]};
    expectBlock(pixels, 1, 4, 4, 1, expected);
    CGContextClipToRect(quartz, CGRectNull);
    CHECK(CGRectIsNull(CGContextGetClipBoundingBox(quartz)));
    NSDrawThreePartImage(NSMakeRect(0, 0, 5, 1), end, end, end, NO, NSCompositeCopy, 1, NO);
    expectBlock(pixels, 1, 4, 4, 1, expected);
    [NSGraphicsContext setCurrentContext:nil];
    CGContextRelease(quartz);
}
static void flippedImageFocus(void) {
    uint32_t *pixels;
    NSGraphicsContext *outer = canvas(&pixels);
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(2, 2)] autorelease];
    [image lockFocusFlipped:YES];
    CHECK(NSGraphicsContext.currentContext.isFlipped);
    [NSColor.redColor setFill];
    NSRectFill(NSMakeRect(0, 0, 2, 1));
    [image lockFocus];
    CHECK(!NSGraphicsContext.currentContext.isFlipped);
    [NSColor.greenColor setFill];
    NSRectFill(NSMakeRect(0, 0, 2, 1));
    [image unlockFocus];
    CHECK(NSGraphicsContext.currentContext.isFlipped);
    [image unlockFocus];
    CHECK(NSGraphicsContext.currentContext == outer && !outer.isFlipped);
    draw(image, NSCompositeCopy, NO);
    const uint32_t expected[] = {0xffff0000, 0xffff0000, 0xff00ff00, 0xff00ff00};
    expectBlock(pixels, 1, 3, 2, 2, expected);
    [NSGraphicsContext setCurrentContext:nil];
}
static void drawTextIntoQuartzContext(void) {
    uint32_t pixels[48 * 24] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef quartz = CGBitmapContextCreate(pixels, 48, 24, 8, 48 * 4, rgb,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    CHECK(quartz);
    CGContextTranslateCTM(quartz, 4, 0);
    CGContextClipToRect(quartz, CGRectMake(0, 0, 36, 24));
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:quartz flipped:NO]];
    [@"Word" drawAtPoint:NSMakePoint(0, 2) withAttributes:@{
        NSFontAttributeName : [NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName : NSColor.redColor
    }];
    unsigned ink = 0;
    for (unsigned y = 0; y < 24; ++y)
        for (unsigned x = 0; x < 48; ++x)
            if (pixels[y * 48 + x]) {
                CHECK(x >= 4 && x < 40 && !(pixels[y * 48 + x] & 0xffff));
                ++ink;
            }
    CHECK(ink > 10);
    [NSGraphicsContext setCurrentContext:nil];
    CGContextRelease(quartz);
}
static void tintImageInQuartzLayer(void) {
    const uint32_t shape[] = {0xffffffff, 0};
    NSImage *mask = [NSImage mineImageWithPremultipliedPixels:shape width:2 height:1];
    uint32_t *pixels;
    NSGraphicsContext *context = canvas(&pixels);
    NSAffineTransform *offset = [NSAffineTransform transform];
    [offset translateXBy:1 yBy:1];
    [offset concat];
    CGContextRef port = context.CGContext;
    CGContextSetAlpha(port, .5);
    CGContextBeginTransparencyLayerWithRect(port, CGRectMake(0, 0, 2, 1), NULL);
    [NSGraphicsContext saveGraphicsState];
    [mask drawInRect:NSMakeRect(0, 0, 2, 1)];
    [NSColor.redColor setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 0, 2, 1), NSCompositeSourceAtop);
    [NSGraphicsContext restoreGraphicsState];
    expectBlock(pixels, 0, 0, 0, 0, NULL);
    CGContextEndTransparencyLayer(port);
    const uint32_t expected[] = {0xff800080};
    expectBlock(pixels, 1, 4, 1, 1, expected);
    [NSGraphicsContext setCurrentContext:nil];
}
static void pixelCopy(void) {
    // Top-down input: red / half-alpha green, then blue / transparent.
    const uint32_t samples[] = {0xffff0000, 0x80008000, 0xff0000ff, 0};
    NSImage *image = [NSImage mineImageWithPremultipliedPixels:samples width:2 height:2];
    CHECK(image);
    const uint32_t over[] = {0xffff0000, 0xff00807f, 0xff0000ff, 0xff0000ff};
    const uint32_t reverse[] = {0xff0000ff, 0xff0000ff, 0xffff0000, 0xff00807f};
    const uint32_t clear[] = {0, 0, 0, 0};
    uint32_t *pixels;
    const uint32_t atlasPixels[] = {1, 2, 3, 4, 5, 6, 0xff123456, 0xffabcdef, 9, 10, 0xff112233, 0xff445566};
    NSImage *atlas = [NSImage mineImageWithPremultipliedPixels:atlasPixels width:4 height:3];
    atlas.size = NSMakeSize(2, 1.5);
    NSImage *tile = [atlas mineAtlasImageAtX:2 bottom:0 width:2 height:2];
    CHECK(NSEqualSizes(tile.size, NSMakeSize(2, 2)));
    CHECK(![atlas mineAtlasImageAtX:2 bottom:2 width:2 height:2]);
    canvas(&pixels);
    draw(tile, NSCompositeCopy, YES);
    const uint32_t expectedTile[] = {0xff123456, 0xffabcdef, 0xff112233, 0xff445566};
    expectBlock(pixels, 1, 3, 2, 2, expectedTile);
    canvas(&pixels);
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, over);
    canvas(&pixels);
    draw(image, NSCompositeCopy, YES);
    expectBlock(pixels, 1, 3, 2, 2, samples);
    canvas(&pixels);
    draw(image, NSCompositeClear, YES);
    expectBlock(pixels, 1, 3, 2, 2, clear);

    // A 2x backing bitmap still copies its individual pixels at device scale 1:1.
    canvas(&pixels);
    image.size = NSMakeSize(1, 1);
    NSAffineTransform *scale = [NSAffineTransform transform];
    [scale scaleBy:2];
    [scale concat];
    [image drawInRect:NSMakeRect(1, 1, 1, 1)];
    expectBlock(pixels, 2, 2, 2, 2, over);
    image.size = NSMakeSize(2, 2);

    canvas(&pixels);
    NSAffineTransform *flip = [NSAffineTransform transform];
    [flip translateXBy:0 yBy:6];
    [flip scaleXBy:1 yBy:-1];
    [flip concat];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, reverse);
    PixelFlippedView *view =
        [[[PixelFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 6, 6)] autorelease];
    NSGraphicsContext *context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, over);
    context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, NO);
    expectBlock(pixels, 1, 1, 2, 2, reverse);

    canvas(&pixels);
    NSRectClip(NSMakeRect(2, 1, 1, 2));
    draw(image, NSCompositeSourceOver, YES);
    const uint32_t clipped[] = {0xff0000ff, 0xff00807f, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    [[NSBezierPath bezierPathWithRect:NSMakeRect(2, 1, 1, 2)] addClip];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    [image drawInRect:NSMakeRect(1, 1, 2, 2)
             fromRect:NSZeroRect
            operation:NSCompositeSourceOver
             fraction:.5];
    const uint32_t faded[] = {0xff80007f, 0xff0040bf, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, faded);
    const uint32_t opaque[] = {0xffff0000, 0xff00ff00, 0xff0000ff, 0xffffffff};
    NSImage *solid = [NSImage mineImageWithPremultipliedPixels:opaque width:2 height:2];
    canvas(&pixels);
    draw(solid, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, opaque);
    canvas(&pixels);
    [solid drawInRect:NSMakeRect(-1, 5, 2, 2)];
    const uint32_t white[] = {0xffffffff};
    expectBlock(pixels, 0, 0, 1, 1, white);
}
static void backingReduction(void) {
    // Four independently specified 2x2 blocks average to the four expected pixels below.
    // The translucent block has alphas 128,0,64,0 and premultiplied greens 128,0,64,0.
    const uint32_t samples[] = {
        0xffff0000, 0xff000000, 0x80008000, 0, 0xff000000, 0xffff0000, 0x40004000, 0,
        0xff0000ff, 0xff0000ff, 0,          0, 0xff00ff00, 0xff00ff00, 0,          0};
    const uint32_t copied[] = {0xff800000, 0x30003000, 0xff008080, 0};
    const uint32_t over[] = {0xff800000, 0xff0030cf, 0xff008080, 0xff0000ff};
    const uint32_t reversed[] = {0xff008080, 0xff0000ff, 0xff800000, 0xff0030cf};
    const uint32_t clear[] = {0, 0, 0, 0};
    NSImage *image = [NSImage mineImageWithPremultipliedPixels:samples width:4 height:4];
    image.size = NSMakeSize(2, 2);
    uint32_t *pixels;
    canvas(&pixels);
    draw(image, NSCompositeCopy, YES);
    expectBlock(pixels, 1, 3, 2, 2, copied);
    canvas(&pixels);
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 3, 2, 2, over);
    canvas(&pixels);
    draw(image, NSCompositeClear, YES);
    expectBlock(pixels, 1, 3, 2, 2, clear);
    canvas(&pixels);
    NSRectClip(NSMakeRect(2, 1, 1, 2));
    draw(image, NSCompositeSourceOver, YES);
    const uint32_t clipped[] = {0xff0000ff, 0xff0030cf, 0xff0000ff, 0xff0000ff};
    expectBlock(pixels, 1, 3, 2, 2, clipped);
    canvas(&pixels);
    NSAffineTransform *flip = [NSAffineTransform transform];
    [flip translateXBy:0 yBy:6];
    [flip scaleXBy:1 yBy:-1];
    [flip concat];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, reversed);
    PixelFlippedView *view =
        [[[PixelFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 6, 6)] autorelease];
    NSGraphicsContext *context = canvas(&pixels);
    [context mineSetView:view];
    draw(image, NSCompositeSourceOver, YES);
    expectBlock(pixels, 1, 1, 2, 2, over);
}

static uint32_t referencedPixel(NSImage *image) {
    uint32_t *pixels=calloc(1,4);
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:1 height:1];
    [NSGraphicsContext saveGraphicsState];
    @try {
        [NSGraphicsContext setCurrentContext:context];
        [image drawInRect:NSMakeRect(0,0,1,1) fromRect:NSZeroRect operation:NSCompositeCopy fraction:1];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
    return pixels[0];
}
static void referencedFiles(const uint8_t *png,NSUInteger length) {
    NSFileManager *manager=NSFileManager.defaultManager;
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([manager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *path=[directory stringByAppendingPathComponent:@"created-later.png"];
    NSImage *image=[[[NSImage alloc] initByReferencingFile:path] autorelease];
    NSImage *copy=[[image copy] autorelease];
    CHECK(image && copy && ![manager fileExistsAtPath:path]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:path atomically:NO]);
    CHECK(image.valid && copy.valid && image.representations.count>0);
    CHECK(NSEqualSizes(image.size,NSMakeSize(1,1)) && referencedPixel(image)==0x80283c50);
    CHECK([manager removeItemAtPath:path error:NULL]);
    CHECK(referencedPixel(image)==0x80283c50 && referencedPixel(copy)==0x80283c50);
    const uint32_t blue=0xff0000ff;
    NSImage *replacement=[NSImage mineImageWithPremultipliedPixels:&blue width:1 height:1];
    CHECK([replacement.TIFFRepresentation writeToFile:path atomically:NO]);
    [image recache];
    CHECK(image.valid && referencedPixel(image)==blue && referencedPixel(copy)==0x80283c50);
    NSString *cwd=manager.currentDirectoryPath;
    CHECK([manager changeCurrentDirectoryPath:directory]);
    NSImage *relative=[[[NSImage alloc] initByReferencingFile:@"relative.png"] autorelease];
    relative.size=NSMakeSize(3,2);
    CHECK([manager changeCurrentDirectoryPath:cwd]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:[directory stringByAppendingPathComponent:@"relative.png"] atomically:NO]);
    CHECK(relative.valid && NSEqualSizes(relative.size,NSMakeSize(3,2)) && referencedPixel(relative)==0x80283c50);
    NSString *badPath=[directory stringByAppendingPathComponent:@"invalid.png"];
    CHECK([[NSData dataWithBytes:png length:5] writeToFile:badPath atomically:NO]);
    NSImage *bad=[[[NSImage alloc] initByReferencingFile:badPath] autorelease];
    bad.size=NSMakeSize(1,1);
    CHECK(bad && !bad.valid && ![bad CGImageForProposedRect:NULL context:nil hints:nil]);
    CHECK([[NSData dataWithBytes:png length:length] writeToFile:badPath atomically:NO]);
    [bad recache];CHECK(bad.valid && referencedPixel(bad)==0x80283c50);
    CHECK([manager removeItemAtPath:directory error:NULL]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        for (NSString *name in @[NSImageNameAddTemplate, NSImageNameRemoveTemplate,
                NSImageNameLockLockedTemplate, NSImageNameLockUnlockedTemplate,
                NSImageNameStatusAvailable, NSImageNameStatusNone,
                NSImageNameStatusPartiallyAvailable, NSImageNameStatusUnavailable]) {
            NSImage *named = [NSImage imageNamed:name];
            CHECK(named.valid && named == [NSImage imageNamed:name]);
            CHECK(named.isTemplate == [name hasSuffix:@"Template"]);
            CHECK([named CGImageForProposedRect:NULL context:nil hints:nil]);
        }
        uint32_t hitPixels[] = { 0, 0, 0xff00ff00, 0 };
        NSImage *hitImage = [NSImage mineImageWithPremultipliedPixels:hitPixels width:2 height:2];
        CHECK(!hitImage.name && [hitImage setName:@"MineNamedImage"]);
        CHECK([hitImage.name isEqual:@"MineNamedImage"] && [NSImage imageNamed:@"MineNamedImage"] == hitImage);
        NSImage *unnamed = [hitImage copy];
        CHECK(!unnamed.name && ![unnamed setName:@"MineNamedImage"]);
        CHECK([hitImage setName:@"MineRenamedImage"] && ![NSImage imageNamed:@"MineNamedImage"]);
        CHECK([hitImage setName:nil] && ![NSImage imageNamed:@"MineRenamedImage"]);
        NSRect destination = NSMakeRect(20, 30, 8, 8);
        NSRect lowerLeft = NSMakeRect(21, 31, 1, 1);
        CHECK([hitImage hitTestRect:lowerLeft withImageDestinationRect:destination context:nil hints:nil flipped:NO]);
        CHECK(![hitImage hitTestRect:lowerLeft withImageDestinationRect:destination context:nil hints:nil flipped:YES]);
        CHECK([hitImage hitTestRect:NSMakeRect(21, 35, 1, 1) withImageDestinationRect:destination context:nil hints:nil flipped:YES]);
        CHECK(![hitImage hitTestRect:NSMakeRect(15, 25, 2, 2) withImageDestinationRect:destination context:nil hints:nil flipped:NO]);
        pixelCopy();
        flippedImageFocus();
        drawIntoQuartzContext();
        tintImageInQuartzLayer();
        drawTextIntoQuartzContext();
        backingReduction();
        [NSGraphicsContext setCurrentContext:nil];
        NSImage *pattern = [PixelTestImage imageWithSize:NSMakeSize(2, 2)
                                          flipped:NO
                                   drawingHandler:^BOOL(NSRect rect) {
                                     [[NSColor redColor] setFill];
                                     NSRectFill(NSMakeRect(0, 1, 2, 1));
                                     [[NSColor blueColor] setFill];
                                     NSRectFill(NSMakeRect(0, 0, 2, 1));
                                     return YES;
                                   }];
        CHECK(pattern && pattern.valid);
        NSImage *copy = [[pattern copy] autorelease];
        CHECK(copy.class == PixelTestImage.class);
        [copy lockFocus];
        [[NSColor greenColor] setFill];
        NSRectFill(NSMakeRect(0, 1, 1, 1));
        [copy unlockFocus];
        CHECK(!NSGraphicsContext.currentContext);
        uint32_t *out = calloc(36, 4);
        NSGraphicsContext *ctx = [NSGraphicsContext mineContextWithPixels:out width:6 height:6];
        [NSGraphicsContext setCurrentContext:ctx];
        // One RGBA pixel. Check straight-to-premultiplied conversion and malformed input.
        static const uint8_t png[] = {
            0x89, 0x50, 0x4e, 0x47, 0xd,  0xa,  0x1a, 0xa,  0x0,  0x0,  0x0,  0xd,  0x49, 0x48,
            0x44, 0x52, 0x0,  0x0,  0x0,  0x1,  0x0,  0x0,  0x0,  0x1,  0x8,  0x6,  0x0,  0x0,
            0x0,  0x1f, 0x15, 0xc4, 0x89, 0x0,  0x0,  0x0,  0xd,  0x49, 0x44, 0x41, 0x54, 0x78,
            0x9c, 0x63, 0x8,  0xa8, 0x58, 0xd0, 0x0,  0x0,  0x4,  0x6d, 0x1,  0xe9, 0x6c, 0xe8,
            0xf1, 0x38, 0x0,  0x0,  0x0,  0x0,  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82};
        NSImage *decoded =
            [[[NSImage alloc] initWithData:[NSData dataWithBytes:png
                                                          length:sizeof(png)]] autorelease];
        CHECK(decoded && NSEqualSizes(decoded.size, NSMakeSize(1, 1)));
        NSBitmapImageRep *rep = (NSBitmapImageRep *)decoded.representations.firstObject;
        NSBitmapImageRep *repCopy = [[rep copy] autorelease];
        CHECK(repCopy && repCopy != rep && repCopy.bytesPerPlane == rep.bytesPerPlane);
        CHECK(repCopy.bitmapData != rep.bitmapData && !memcmp(repCopy.bitmapData, rep.bitmapData, rep.bytesPerPlane));
        repCopy.bitmapData[0] ^= 255;
        CHECK(repCopy.bitmapData[0] != rep.bitmapData[0]);
        [decoded drawInRect:NSMakeRect(0, 5, 1, 1)];
        CHECK(out[0] == 0x80283c50);
        CHECK(![[NSImage alloc] initWithData:[NSData dataWithBytes:png length:5]]);
        referencedFiles(png,sizeof(png));
        [copy drawInRect:NSMakeRect(5, 5, 1, 1)];
        CHECK(out[5] == 0xff404080);
        [pattern drawInRect:NSMakeRect(1, 1, 2, 2)];
        CHECK(out[3 * 6 + 1] == 0xffff0000 && out[4 * 6 + 1] == 0xff0000ff);
        NSImageView *view =
            [[[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 2, 2)] autorelease];
        view.image = copy;
        [view.cell drawWithFrame:NSMakeRect(3, 1, 2, 2) inView:view];
        CHECK(out[3 * 6 + 3] == 0xff00ff00 && out[3 * 6 + 4] == 0xffff0000);
        [copy drawInRect:NSMakeRect(0, 0, 1, 1)
                fromRect:NSMakeRect(0, 1, 1, 1)
               operation:NSCompositeSourceOver
                fraction:.5];
        CHECK(out[30] == 0x80008000);
        [NSGraphicsContext setCurrentContext:nil];
        if (argc == 3) {
            NSImage *image = [NSImage imageNamed:[NSString stringWithUTF8String:argv[1]]];
            CHECK(image && image == [NSImage imageNamed:[NSString stringWithUTF8String:argv[1]]]);
            int w = image.size.width, h = image.size.height;
            CHECK(w > 0 && h > 0 && (size_t)w * h < 10000000);
            uint32_t *pixels = calloc((size_t)w * h, 4);
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels
                                                                                    width:w
                                                                                   height:h]];
            [image drawInRect:NSMakeRect(0, 0, w, h)];
            FILE *f = fopen(argv[2], "wb");
            CHECK(f && fwrite(pixels, 4, (size_t)w * h, f) == (size_t)w * h && !fclose(f));
            printf("%dx%d\n", w, h);
            [NSGraphicsContext setCurrentContext:nil];
        }
    }
    puts("image:focus drawing independence crop and image view");
    return 0;
}
