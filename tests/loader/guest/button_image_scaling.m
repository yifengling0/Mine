/* SPDX-License-Identifier: MIT -- independent button image layout and pixel probe. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"%s:%d: %s\n",__FILE__,__LINE__,#x);abort();}}while(0)
@interface NSImage (ScalingProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t*)pixels width:(NSUInteger)w height:(NSUInteger)h;
+ (instancetype)mineImageNamed:(NSString*)name inBundle:(NSBundle*)bundle;
@end
@interface NSGraphicsContext (ScalingProbe)
+ (instancetype)mineContextWithPixels:(uint32_t*)pixels width:(NSUInteger)w height:(NSUInteger)h backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView*)view;
@end
@interface CapturedImage:NSImage
@property NSRect drawn;
@end
@implementation CapturedImage
- (void)drawInRect:(NSRect)destination fromRect:(NSRect)source operation:(NSCompositingOperation)op fraction:(CGFloat)alpha {_drawn=destination;}
@end
@interface UnFlippedButton:NSButton
@end
@implementation UnFlippedButton
- (BOOL)isFlipped{return NO;}
@end
static BOOL near(CGFloat a,CGFloat b){return fabs(a-b)<.00001;}
static BOOL sameRect(NSRect a,NSRect b){return near(a.origin.x,b.origin.x)&&near(a.origin.y,b.origin.y)&&near(a.size.width,b.size.width)&&near(a.size.height,b.size.height);}
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static NSButtonCell *decoded(NSUInteger bits){
    NSArray *objects=@[@"$null",@{@"$classname":@"NSButtonCell",@"$classes":@[@"NSButtonCell",@"NSCell",@"NSObject"]},
       @{@"$class":ref(1),@"NSContents":@"",@"NSCellFlags":@0x04000000U,@"NSButtonFlags":@0x00400000U,@"NSButtonFlags2":@(6|(bits<<6))}];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"cell":ref(2)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:data]autorelease];NSButtonCell *cell=[u decodeObjectForKey:@"cell"];[u finishDecoding];return cell;
}
static void geometry(void){
    const NSImageScaling modes[]={NSImageScaleNone,NSImageScaleProportionallyUpOrDown,NSImageScaleProportionallyDown,NSImageScaleAxesIndependently};
    const NSRect large[]={{{-16,-2},{64,32}},{{4,8},{24,12}},{{4,8},{24,12}},{{4,4},{24,20}}};
    const NSRect tiny[]={{{13,12},{6,4}},{{4,6},{24,16}},{{13,12},{6,4}},{{4,4},{24,20}}};
    NSButton *button=[NSButton buttonWithTitle:@"" target:nil action:NULL];NSButtonCell *cell=(NSButtonCell*)button.cell;
    CHECK(button.imageScaling==NSImageScaleNone && cell.imageScaling==NSImageScaleNone);
    cell.imagePosition=NSImageOnly;cell.bordered=NO;
    for(NSUInteger n=0;n<4;n++){
        NSButtonCell *archive=decoded(n);CHECK(archive.imageScaling==modes[n]);
        NSButtonCell *copy=[[archive copy]autorelease];CHECK(copy.imageScaling==modes[n]);
        for(NSUInteger small=0;small<2;small++){
            CapturedImage *image=[[[CapturedImage alloc]initWithSize:small?NSMakeSize(6,4):NSMakeSize(64,32)]autorelease];
            cell.image=image;button.imageScaling=modes[n];CHECK(cell.imageScaling==modes[n]);
            [cell drawInteriorWithFrame:NSMakeRect(4,4,24,20) inView:button];CHECK(sameRect(image.drawn,small?tiny[n]:large[n]));
            CHECK(NSEqualSizes(image.size,small?NSMakeSize(6,4):NSMakeSize(64,32)));
        }
    }
    // Runtime changes mark the actual cell's control for repaint.
    button.needsDisplay=NO;button.imageScaling=NSImageScaleProportionallyDown;CHECK(button.needsDisplay);
    // Image/text groups must fit for both vertical and horizontal arrangements.
    CapturedImage *image=[[[CapturedImage alloc]initWithSize:NSMakeSize(128,64)]autorelease];cell.image=image;cell.title=@"Go";cell.imageScaling=NSImageScaleProportionallyUpOrDown;
    NSRect frame=NSMakeRect(4,4,72,56);
    for(NSUInteger pos=NSImageLeft;pos<=NSImageOverlaps;pos++)for(NSUInteger flip=0;flip<2;flip++){
        NSButton *view=[[[(flip?NSButton.class:UnFlippedButton.class) alloc]initWithFrame:NSMakeRect(0,0,80,64)]autorelease];
        cell.imagePosition=pos;[cell drawInteriorWithFrame:frame inView:view];NSRect imageRect=image.drawn;
        CHECK(NSMinX(imageRect)>=NSMinX(frame)-.00001 && NSMaxX(imageRect)<=NSMaxX(frame)+.00001);
        CHECK(NSMinY(imageRect)>=NSMinY(frame)-.00001 && NSMaxY(imageRect)<=NSMaxY(frame)+.00001);
        CHECK(near(imageRect.size.width/imageRect.size.height,2));
    }
}
static NSData *render(NSButtonCell *cell,uint64_t gpu,NSUInteger scale,BOOL flip,BOOL reference){
    NSUInteger width=80*scale,height=64*scale;uint32_t *pixels=NULL;const uint32_t background=0xffdedede;
    if(gpu)CHECK(!mine_ui_gpu_begin(gpu,background));else{pixels=malloc(width*height*4);CHECK(pixels);for(NSUInteger i=0;i<width*height;i++)pixels[i]=background;}
    NSGraphicsContext *context=gpu?[NSGraphicsContext mineContextWithGPU:gpu width:width height:height backingScale:scale]:[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];
    NSButton *view=[[[(flip?NSButton.class:UnFlippedButton.class) alloc]initWithFrame:NSMakeRect(0,0,80,64)]autorelease];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];[context mineSetView:view];
    NSRect rect=NSMakeRect(4,4,72,56);NSRectClip(rect);
    if(reference){NSImageCell *existing=[[[NSImageCell alloc]initImageCell:cell.image]autorelease];existing.imageScaling=cell.imageScaling;[existing drawInteriorWithFrame:rect inView:view];}
    else [cell drawInteriorWithFrame:rect inView:view];CHECK(!context.mineGPUFailure);
    if(gpu){pixels=malloc(width*height*4);CHECK(pixels);CHECK(!mine_ui_gpu_readback(gpu,pixels,width*height));}
    NSData *data=[NSData dataWithBytes:pixels length:width*height*4];if(gpu)free(pixels);[NSGraphicsContext restoreGraphicsState];return data;
}
static NSUInteger different(NSData *a,NSData *b,unsigned allowance){
    CHECK(a.length==b.length);NSUInteger changed=0;const uint32_t *x=a.bytes,*y=b.bytes;
    for(NSUInteger n=0;n<a.length/4;n++){BOOL bad=NO;for(unsigned shift=0;shift<32;shift+=8){unsigned av=(x[n]>>shift)&255,bv=(y[n]>>shift)&255;if((av>bv?av-bv:bv-av)>allowance)bad=YES;}if(bad)changed++;}return changed;
}
static void layoutOracle(void){
    const NSSize sizes[]={{128,128},{128,32},{16,128},{6,4}};
    const NSImageScaling modes[]={NSImageScaleNone,NSImageScaleProportionallyUpOrDown,NSImageScaleProportionallyDown,NSImageScaleAxesIndependently};NSUInteger count=0;
    for(NSUInteger scale=1;scale<=2;scale++){
        uint64_t gpu=mine_ui_gpu_create(80*scale,64*scale,1);CHECK(gpu);
        for(NSUInteger shape=0;shape<4;shape++){
            NSUInteger width=sizes[shape].width,height=sizes[shape].height;uint32_t *pixels=malloc(width*height*4);CHECK(pixels);
            for(NSUInteger y=0;y<height;y++)for(NSUInteger x=0;x<width;x++){unsigned a=(x+y)%3?255:128;pixels[y*width+x]=(a<<24)|((x%(a+1))<<16)|((y%(a+1))<<8)|((x+y)%(a+1));}
            NSImage *image=[NSImage mineImageWithPremultipliedPixels:pixels width:width height:height];free(pixels);
            for(NSUInteger mode=0;mode<4;mode++)for(NSUInteger flip=0;flip<2;flip++)for(NSUInteger backend=0;backend<2;backend++){@autoreleasepool{
                NSButtonCell *cell=[[[NSButtonCell alloc]initTextCell:@""]autorelease];cell.image=image;cell.imagePosition=NSImageOnly;cell.imageScaling=modes[mode];
                NSData *button=render(cell,backend?gpu:0,scale,flip,NO),*existing=render(cell,backend?gpu:0,scale,flip,YES);
                CHECK(!different(button,existing,0));count++;
            }}
        }
        CHECK(!mine_ui_gpu_destroy(gpu));
    }
    printf("button-image-scaling-layout:archive copy runtime redraw text positions; %lu exact existing-image-cell pixel oracles 1x/2x CPU/GPU four modes tiny large aspect flipped\n",(unsigned long)count);
}
int main(void){@try{@autoreleasepool{[NSApplication sharedApplication];geometry();layoutOracle();}}
@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
