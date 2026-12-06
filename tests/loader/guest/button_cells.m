/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/Foundation/MineArchive.h"
#include <stdint.h>
#include <math.h>
#include <string.h>
@interface NSGraphicsContext (ButtonProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSImage (ButtonProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface ButtonReceiver : NSObject
@property NSUInteger clicks;
- (void)clicked:(id)sender;
@end
@implementation ButtonReceiver
- (void)clicked:(id)sender { _clicks++; }
@end
@interface CustomTabCell : NSButtonCell
@property NSUInteger paintOrder;
@end
@implementation CustomTabCell
- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView *)view {
    CHECK(NSEqualRects(frame, view.bounds));
    self.paintOrder = 1;
}
- (NSRect)imageRectForBounds:(NSRect)bounds { return NSMakeRect(2,3,12,12); }
- (NSRect)titleRectForBounds:(NSRect)bounds { return NSMakeRect(20,2,45,15); }
- (void)drawImage:(NSImage *)image withFrame:(NSRect)frame inView:(NSView *)view {
    CHECK(self.paintOrder == 1 && NSEqualRects(frame, NSMakeRect(2,3,12,12)));
    self.paintOrder = 2;
}
- (NSRect)drawTitle:(NSAttributedString *)title withFrame:(NSRect)frame inView:(NSView *)view {
    CHECK(self.paintOrder == 2 && [title.string isEqual:@"Home"]);
    CHECK(NSEqualRects(frame, NSMakeRect(20,2,45,15)));
    self.paintOrder = 3;
    return frame;
}
@end
static void customTabPainting(void) {
    NSButton *button = [NSButton buttonWithTitle:@"" target:nil action:NULL];
    NSImage *icon = [[[NSImage alloc] initWithSize:NSMakeSize(12,12)] autorelease];
    CHECK(button.imagePosition == NSNoImage);
    button.image = icon;
    CHECK(button.imagePosition == NSImageOnly);
    button.imagePosition = NSImageRight;
    button.image = icon;
    CHECK(button.imagePosition == NSImageRight);
    NSButtonCell *iconCell = [[[NSButtonCell alloc] initImageCell:icon] autorelease];
    CHECK(!iconCell.title.length && iconCell.imagePosition == NSImageOnly);
    CustomTabCell *cell = [[[CustomTabCell alloc] initTextCell:@"Home"] autorelease];
    cell.bordered = NO;
    cell.image = icon;
    cell.imagePosition = NSImageLeft;
    button.cell = cell;
    button.frame = NSMakeRect(0,0,80,24);
    [button drawRect:button.bounds];
    CHECK(cell.paintOrder == 3);
}
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static NSButtonCell *decode(NSUInteger flags,NSUInteger flags2,NSUInteger cellFlags,NSUInteger cellFlags2,NSButtonType type){
    NSArray *o=@[@"$null",@{@"$classname":@"NSButtonCell",@"$classes":@[@"NSButtonCell",@"NSCell",@"NSObject"]},
      @{@"$class":ref(1),@"NSContents":ref(3),@"NSButtonFlags":@(flags),@"NSButtonFlags2":@(flags2),
        @"NSCellFlags":@(cellFlags),@"NSCellFlags2":@(cellFlags2),@"NSAuxButtonType":@(type)},@"Example"];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"cell":ref(2)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    CHECK(data);NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc] initForReadingWithData:data] autorelease];
    NSButtonCell *cell=[u decodeObjectForKey:@"cell"];[u finishDecoding];CHECK([cell isKindOfClass:NSButtonCell.class]);return cell;
}
static NSControl *decodeEnabledControl(NSString *className,BOOL archivedCell,BOOL enabled){
    NSString *cellClass=[className isEqual:@"NSButton"]?@"NSButtonCell":@"NSTextFieldCell";
    NSMutableDictionary *control=[NSMutableDictionary dictionaryWithDictionary:@{@"$class":ref(1),@"NSFrame":@"{{0, 0}, {100, 32}}",@"NSEnabled":@(enabled)}];
    if(archivedCell)control[@"NSCell"]=ref(4);
    NSArray *objects=@[@"$null",
      @{@"$classname":className,@"$classes":@[className,@"NSControl",@"NSView",@"NSResponder",@"NSObject"]},control,
      @{@"$classname":cellClass,@"$classes":@[cellClass,@"NSCell",@"NSObject"]},
      @{@"$class":ref(3),@"NSContents":ref(5),@"NSCellFlags":@0x24000000U,@"NSButtonFlags":@0x86804000U,@"NSButtonFlags2":@1},@"Example"];
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":objects,@"$top":@{@"control":ref(2)}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    CHECK(data);NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc] initForReadingWithData:data] autorelease];
    NSControl *result=[u decodeObjectForKey:@"control"];[u finishDecoding];CHECK([result isKindOfClass:NSClassFromString(className)]);return result;
}
static void archivedControlEnabled(void){
    for(NSString *className in @[@"NSButton",@"NSTextField"]){
        // A control's redundant enabled key must not re-enable its disabled cell.
        NSControl *disabled=decodeEnabledControl(className,YES,YES);
        CHECK(!disabled.enabled && !disabled.cell.enabled);
        disabled.enabled=YES;CHECK(disabled.enabled && disabled.cell.enabled);
        disabled.enabled=NO;CHECK(!disabled.enabled && !disabled.cell.enabled);
        // Cell-less authored archives still use the control-level key.
        for(NSUInteger enabled=0;enabled<2;enabled++){
            NSControl *fallback=decodeEnabledControl(className,NO,enabled);
            CHECK(fallback.enabled==(BOOL)enabled && fallback.cell.enabled==(BOOL)enabled);
            fallback.enabled=!enabled;CHECK(fallback.enabled==!enabled && fallback.cell.enabled==!enabled);
        }
    }
}
static void archives(void){
    NSButtonCell *check=decode(0x483c5100U,2,0x04000000U,0,NSButtonTypeSwitch);
    CHECK(check.buttonType==NSButtonTypeSwitch && !check.bordered && !check.bezeled && check.state==0);
    CHECK(check.highlightsBy==NSContentsCellMask && check.showsStateBy==NSContentsCellMask);
    CHECK(check.bezelStyle==NSRegularSquareBezelStyle && check.imagePosition==NSImageLeft && [check.title isEqual:@"Example"]);
    NSButtonCell *radio=decode(0x48385100U,0,0x84000000U,0,NSButtonTypeRadio);
    CHECK(radio.buttonType==NSButtonTypeRadio && radio.state==1 && !radio.bordered && radio.bezelStyle==NSTexturedSquareBezelStyle);
    NSButtonCell *push=decode(0x86804000U,1,0x04000000U,0,NSButtonTypeMomentaryPushIn);
    CHECK(push.bordered && !push.bezeled && push.bezelStyle==NSRoundedBezelStyle && push.state==0);
    CHECK(push.highlightsBy==(NSPushInCellMask|NSChangeBackgroundCellMask|NSChangeGrayCellMask) && !push.showsStateBy);
    NSButtonCell *plain=decode(0x08004000U,0x86,0x04000000U,0,NSButtonTypeMomentaryPushIn);
    CHECK(!plain.bordered && plain.bezelStyle==NSShadowlessSquareBezelStyle && !plain.transparent);
    NSButtonCell *mixed=decode(0xff80c000U,(NSEventModifierFlagCommand<<8)|8|0x25,0xe4400000U,0x01000000U,NSButtonTypeSwitch);
    CHECK(mixed.allowsMixedState && !mixed.enabled && mixed.highlighted && mixed.bordered && mixed.bezeled && mixed.transparent);
    CHECK(mixed.showsBorderOnlyWhileMouseInside && mixed.keyEquivalentModifierMask==NSEventModifierFlagCommand && mixed.bezelStyle==NSRecessedBezelStyle);
    mixed.state=-1;NSButtonCell *copy=[[mixed copy] autorelease];
    CHECK(copy.state==-1 && copy.bordered==mixed.bordered && copy.bezeled==mixed.bezeled && copy.bezelStyle==mixed.bezelStyle && copy.transparent && copy.allowsMixedState);
    CHECK(copy.highlightsBy==mixed.highlightsBy && copy.showsStateBy==mixed.showsStateBy && copy.keyEquivalentModifierMask==mixed.keyEquivalentModifierMask);
    for(NSControlSize size=NSControlSizeRegular;size<=NSControlSizeLarge;size++) {
        NSButtonCell *sized=decode(0x86804000U,1,0x04000000U,(size<<17)|0x04000600U,NSButtonTypeMomentaryPushIn);
        CHECK(sized.controlSize==size && sized.font.pointSize==13 && [sized.title isEqual:@"Example"]);
        NSButtonCell *other=[[sized copy] autorelease];CHECK(other.controlSize==size && [other.font isEqual:sized.font]);
    }
    NSButton *button=[NSButton buttonWithTitle:@"Size" target:nil action:NULL];NSFont *font=button.font;
    button.controlSize=NSControlSizeSmall;CHECK(button.controlSize==NSControlSizeSmall && button.cell.controlSize==NSControlSizeSmall && button.font==font);
    button.cell.controlSize=NSControlSizeMini;CHECK(button.controlSize==NSControlSizeMini && button.font==font);
    button.font=[NSFont systemFontOfSize:17];CHECK(button.controlSize==NSControlSizeMini && button.cell.font.pointSize==17);
}
static BOOL near(CGFloat a,CGFloat b) { return fabs(a-b)<.00001; }
static void metadata(void) {
    NSButton *button=[NSButton buttonWithTitle:@"Choose..." target:nil action:NULL];
    const NSEdgeInsets insets[]={{4,6,6,6},{3,5,6,5},{0,1,1,1},{5,5,5,5}};
    const CGFloat fonts[]={13,11,9,15},heights[]={22,18,15,30},raw[]={32,27,16,40},first[]={15,13,10,19},last[]={7,5,5,11};
    for(NSControlSize size=0;size<4;size++) {
        button.controlSize=size;button.font=[NSFont systemFontOfSize:fonts[size]];
        NSEdgeInsets value=button.alignmentRectInsets;
        CHECK(near(value.top,insets[size].top) && near(value.left,insets[size].left) && near(value.bottom,insets[size].bottom) && near(value.right,insets[size].right));
        CHECK(near(button.intrinsicContentSize.height,heights[size]) && near(button.cell.cellSize.height,raw[size]));
        CHECK(near(button.firstBaselineOffsetFromTop,first[size]) && near(button.lastBaselineOffsetFromBottom,last[size]));
        NSRect alignment=[button alignmentRectForFrame:NSMakeRect(10,20,102,raw[size])];
        CHECK(near(alignment.size.height,heights[size]) && NSEqualRects([button frameForAlignmentRect:alignment],NSMakeRect(10,20,102,raw[size])));
    }
    for(NSUInteger size=0;size<2;size++) {
        NSButton *check=[NSButton checkboxWithTitle:@"Add Subtitle File" target:nil action:NULL];
        check.controlSize=size;check.font=[NSFont systemFontOfSize:size ? 11 : 13];
        CHECK(near(check.intrinsicContentSize.height,size ? 14 : 17) && near(check.cell.cellSize.height,size ? 16 : 18));
        CHECK(near(check.alignmentRectInsets.left,size ? 1 : 2) && near(check.alignmentRectInsets.top,size ? 1 : .5));
        CHECK(near(check.firstBaselineOffsetFromTop,size ? 11 : 14) && near(check.lastBaselineOffsetFromBottom,3));
    }
    for(NSUInteger size=0;size<2;size++)for(NSUInteger f=0;f<2;f++) {
        NSTextField *field=[NSTextField labelWithString:@"Stop time"];field.font=[NSFont systemFontOfSize:f ? 13 : 11];field.controlSize=size;
        CHECK(near(field.alignmentRectInsets.left,2) && near(field.alignmentRectInsets.right,2));
        CHECK(near(field.intrinsicContentSize.height,f ? 17 : 14));
        CHECK(near(field.firstBaselineOffsetFromTop,f ? 14 : 11) && near(field.lastBaselineOffsetFromBottom,3));
        field.bezeled=YES;field.editable=YES;
        CHECK(near(field.intrinsicContentSize.width,NSViewNoIntrinsicMetric) && near(field.intrinsicContentSize.height,f ? 22 : 19));
        CHECK(near(field.firstBaselineOffsetFromTop,f ? 17 : 14) && near(field.lastBaselineOffsetFromBottom,5));
        CHECK(near(field.alignmentRectInsets.top,0) && near(field.alignmentRectInsets.left,0));
    }
}
static const uint32_t background=0xffe8e0d8U;
static uint32_t *renderWithView(NSButtonCell *cell,NSUInteger scale,BOOL standalone){
    NSUInteger width=144*scale,height=40*scale;uint32_t *pixels=malloc(width*height*4);CHECK(pixels);
    for(NSUInteger i=0;i<width*height;i++)pixels[i]=background;
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];
    NSView *view=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,144,40)] autorelease];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    [cell drawWithFrame:NSMakeRect(4,4,132,32) inView:standalone ? nil : view];
    [NSGraphicsContext restoreGraphicsState];uint32_t *copy=malloc(width*height*4);CHECK(copy);memcpy(copy,pixels,width*height*4);return copy;
}
static uint32_t *render(NSButtonCell *cell,NSUInteger scale){return renderWithView(cell,scale,NO);}
static uint32_t pixel(uint32_t *pixels,NSUInteger scale,NSUInteger x,NSUInteger y){return pixels[(40*scale-1-y*scale)*(144*scale)+x*scale];}
static NSUInteger changes(uint32_t *a,uint32_t *b,NSUInteger scale,NSRect rect){
    NSUInteger n=0;for(NSUInteger y=rect.origin.y*scale;y<NSMaxY(rect)*scale;y++)for(NSUInteger x=rect.origin.x*scale;x<NSMaxX(rect)*scale;x++)if(a[(40*scale-1-y)*144*scale+x]!=b[(40*scale-1-y)*144*scale+x])n++;return n;
}
static void pixels(void){
    NSButtonCell *cell=[[[NSButtonCell alloc] initTextCell:@"Example"] autorelease];cell.font=[NSFont systemFontOfSize:13];
    for(NSUInteger scale=1;scale<=2;scale++){
        cell.buttonType=NSButtonTypeSwitch;cell.state=0;cell.enabled=YES;
        uint32_t *off=render(cell,scale);cell.state=1;uint32_t *on=render(cell,scale);
        CHECK(pixel(off,scale,40,5)==background && pixel(on,scale,40,5)==background);
        CHECK(changes(off,on,scale,NSMakeRect(6,13,13,14))>20*scale);
        cell.showsStateBy=NSNoCellMask;cell.highlightsBy=NSNoCellMask;cell.highlighted=YES;uint32_t *unmarked=render(cell,scale);
        CHECK(memcmp(off,unmarked,144*40*scale*scale*4)==0);free(unmarked);cell.highlighted=NO;cell.showsStateBy=NSContentsCellMask;cell.highlightsBy=NSContentsCellMask;
        NSUInteger label=0;for(NSUInteger y=7;y<33;y++)for(NSUInteger x=23;x<114;x++)if(pixel(off,scale,x,y)!=background)label++;
        CHECK(label>80);
        cell.allowsMixedState=YES;cell.state=-1;uint32_t *mixed=render(cell,scale);
        CHECK(changes(on,mixed,scale,NSMakeRect(6,13,13,14))>5*scale);
        cell.buttonType=NSButtonTypeRadio;cell.state=0;uint32_t *radioOff=render(cell,scale);cell.state=1;uint32_t *radioOn=render(cell,scale);
        CHECK(changes(radioOff,radioOn,scale,NSMakeRect(6,13,13,14))>20*scale);
        CHECK(pixel(radioOn,scale,4,10)==background);
        cell.enabled=NO;uint32_t *disabled=render(cell,scale);CHECK(changes(disabled,radioOn,scale,NSMakeRect(4,4,132,32))>50*scale);
        cell.enabled=YES;cell.buttonType=NSButtonTypeMomentaryPushIn;cell.bordered=YES;cell.bezelStyle=NSRoundedBezelStyle;cell.state=0;
        uint32_t *push=render(cell,scale);
        uint32_t *standalone=renderWithView(cell,scale,YES);CHECK(memcmp(push,standalone,144*40*scale*scale*4)==0);free(standalone);
        for(NSUInteger x=4;x<136;x++)for(NSUInteger y=4;y<36;y++)if(x<10 || x>=130 || y<10 || y>=32)CHECK(pixel(push,scale,x,y)==background);
        CHECK(pixel(push,scale,40,12)!=background && pixel(push,scale,4,4)==background);
        cell.bordered=NO;uint32_t *plain=render(cell,scale);CHECK(pixel(plain,scale,40,12)==background && pixel(plain,scale,6,16)==background);
        CHECK(changes(push,plain,scale,NSMakeRect(4,4,132,32))>1000*scale);
        cell.transparent=YES;uint32_t *transparent=render(cell,scale);for(NSUInteger i=0;i<144*40*scale*scale;i++)CHECK(transparent[i]==background);cell.transparent=NO;
        const uint32_t red[4]={0xffff0000,0xffff0000,0xffff0000,0xffff0000};
        cell.image=[NSImage mineImageWithPremultipliedPixels:red width:2 height:2];[(NSImage *)cell.image setSize:NSMakeSize(10,10)];cell.imagePosition=NSImageOnly;
        uint32_t *image=render(cell,scale);CHECK(pixel(image,scale,70,20)==0xffff0000 && pixel(image,scale,22,20)==background);
        cell.enabled=NO;uint32_t *dim=render(cell,scale);CHECK(pixel(dim,scale,70,20)!=0xffff0000 && (pixel(dim,scale,70,20)>>24)==255);
        cell.image=nil;cell.imagePosition=NSImageLeft;cell.enabled=YES;
        free(off);free(on);free(mixed);free(radioOff);free(radioOn);free(disabled);free(push);free(plain);free(transparent);free(image);free(dim);
    }
}
static void actions(void){
    ButtonReceiver *receiver=[[[ButtonReceiver alloc] init] autorelease];
    NSButton *button=[NSButton checkboxWithTitle:@"Toggle" target:receiver action:@selector(clicked:)];
    [button performClick:nil];CHECK(button.state==1 && receiver.clicks==1);[button performClick:nil];CHECK(button.state==0 && receiver.clicks==2);
    button.allowsMixedState=YES;[button performClick:nil];[button performClick:nil];CHECK(button.state==-1);[button performClick:nil];CHECK(button.state==0);
    button.enabled=NO;[button performClick:nil];CHECK(button.state==0 && receiver.clicks==5);
    NSView *group=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,100,100)] autorelease];
    NSButton *a=[NSButton radioButtonWithTitle:@"A" target:receiver action:@selector(clicked:)],*b=[NSButton radioButtonWithTitle:@"B" target:receiver action:@selector(clicked:)];
    [group addSubview:a];[group addSubview:b];[a performClick:nil];[a performClick:nil];CHECK(a.state==1 && !b.state);[b performClick:nil];CHECK(b.state==1 && !a.state);
    NSButton *push=[NSButton buttonWithTitle:@"Push" target:receiver action:@selector(clicked:)];[push performClick:nil];CHECK(push.state==0 && receiver.clicks==9);
}
static void original(NSString *path){
    NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc] initForReadingWithData:[NSData dataWithContentsOfFile:path]] autorelease];
    [u setClass:NSClassFromString(@"MineNibButtonImageSource") forClassName:@"NSButtonImageSource"];
    for(NSNumber *index in @[@57,@831,@885,@973,@1140,@1414]){
        NSButtonCell *cell=[u mineDecodeReference:ref(index.unsignedIntegerValue)];CHECK(cell.buttonType==NSButtonTypeSwitch && !cell.bordered && !cell.bezeled && cell.state==0);
    }
    NSButtonCell *radio=[u mineDecodeReference:ref(1238)];CHECK(radio.buttonType==NSButtonTypeRadio && radio.state==1 && !radio.bordered);
    NSButtonCell *push=[u mineDecodeReference:ref(101)];CHECK(push.buttonType==NSButtonTypeMomentaryPushIn && push.bordered && push.bezelStyle==NSRoundedBezelStyle);
    fprintf(stderr,"original-open:6 checkbox cells, selected radio, rounded Cancel verified\n");
}
int main(int argc,char **argv){@try{@autoreleasepool{
    
    [NSApplication sharedApplication];@autoreleasepool{archives();archivedControlEnabled();}@autoreleasepool{metadata();}@autoreleasepool{pixels();}@autoreleasepool{actions();}if(argc==2)original([NSString stringWithUTF8String:argv[1]]);
    customTabPainting();
}}@catch(NSException *error){fprintf(stderr,"button-exception:%s %s\n",error.name.UTF8String,error.reason.UTF8String);return 1;}puts("button-cells:archived flags types state copy; 1x/2x checkbox radio rounded borderless disabled image pixels; toggle mixed radio actions; control-size alignment baselines");return 0;}
