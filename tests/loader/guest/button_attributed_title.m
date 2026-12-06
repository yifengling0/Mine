/* SPDX-License-Identifier: MIT -- independent public button rich-title fixture. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <math.h>
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"line %d: %s\n",__LINE__,#x);abort();}}while(0)
static unsigned checks;
@interface NSGraphicsContext (RichTitleProbe)
+ (instancetype)mineContextWithPixels:(uint32_t*)p width:(NSUInteger)w height:(NSUInteger)h backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView*)view;
@end
@interface UnFlippedRichButton:NSButton @end
@implementation UnFlippedRichButton
- (BOOL)isFlipped{return NO;}
@end
@interface ProbeToken:NSObject @end
static int tokenCount;
@implementation ProbeToken
- (instancetype)init{if((self=[super init]))tokenCount++;return self;}
- (void)dealloc{tokenCount--;[super dealloc];}
@end
static BOOL near(CGFloat a,CGFloat b){return fabs(a-b)<.00001;}
static uint64_t hash(NSData *data){uint64_t h=1469598103934665603ULL;const uint8_t *p=data.bytes;for(NSUInteger n=0;n<data.length;n++)h=(h^p[n])*1099511628211ULL;return h;}
static NSAttributedString *rich(void){
 NSMutableAttributedString *s=[[[NSMutableAttributedString alloc]initWithString:@"Red Blue" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.redColor}]autorelease];
 [s addAttributes:@{NSFontAttributeName:[NSFont boldSystemFontOfSize:23],NSForegroundColorAttributeName:NSColor.blueColor,NSUnderlineStyleAttributeName:@1}range:NSMakeRange(4,4)];return s;
}
static NSData *draw(NSButtonCell *cell,BOOL flip,NSUInteger scale,BOOL direct,NSAttributedString *title){
 NSUInteger w=240*scale,h=90*scale;uint32_t *pixels=calloc(w*h,4);CHECK(pixels);
 NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:w height:h backingScale:scale];
 NSButton *view=[[[(flip?NSButton.class:UnFlippedRichButton.class)alloc]initWithFrame:NSMakeRect(0,0,240,90)]autorelease];
 [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];[ctx mineSetView:view];
 NSRect frame=NSMakeRect(10,10,220,70);
 if(direct){NSSize size=title.size;[title drawAtPoint:NSMakePoint(NSMidX(frame)-size.width/2,NSMidY(frame)-size.height/2)];}
 else [cell drawInteriorWithFrame:frame inView:view];
 [NSGraphicsContext restoreGraphicsState];NSData *out=[NSData dataWithBytes:pixels length:w*h*4];return out;
}
static void metadata(void){
 NSButton *b=[[[NSButton alloc]initWithFrame:NSMakeRect(0,0,200,50)]autorelease];NSButtonCell *cell=(NSButtonCell*)b.cell;
 CHECK([b.attributedTitle.string isEqual:b.title]);CHECK([b.attributedAlternateTitle.string isEqual:@""]);
 NSMutableAttributedString *input=[[rich() mutableCopy]autorelease];b.needsDisplay=NO;b.attributedTitle=input;
 CHECK(b.needsDisplay);CHECK([b.title isEqual:@"Red Blue"]);CHECK([cell.attributedTitle isEqualToAttributedString:input]);
 CHECK([b.attributedTitle attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL]==[input attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL]);
 [input replaceCharactersInRange:NSMakeRange(0,3)withString:@"XXX"];CHECK([b.title isEqual:@"Red Blue"]);
 [input addAttribute:NSForegroundColorAttributeName value:NSColor.greenColor range:NSMakeRange(0,3)];CHECK([[b.attributedTitle attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.redColor]);
 NSSize text=rich().size;NSSize intrinsic=b.intrinsicContentSize;CHECK(near(intrinsic.width,ceil(24+text.width)));CHECK(intrinsic.height>=text.height);
 NSSize raw=cell.cellSize;CHECK(near(raw.width,intrinsic.width+12));CHECK(near(raw.height,intrinsic.height+10));
 b.attributedAlternateTitle=[[[NSAttributedString alloc]initWithString:@"Alt" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:18],NSForegroundColorAttributeName:NSColor.greenColor}]autorelease];
 CHECK([b.alternateTitle isEqual:@"Alt"]);CHECK([cell.attributedAlternateTitle.string isEqual:@"Alt"]);
 NSButtonCell *copy=[[cell copy]autorelease];CHECK([copy.attributedTitle isEqualToAttributedString:cell.attributedTitle]);CHECK([copy.attributedAlternateTitle isEqualToAttributedString:cell.attributedAlternateTitle]);
 b.title=@"Plain";CHECK([b.attributedTitle.string isEqual:@"Plain"]);CHECK(![b.attributedTitle attribute:NSUnderlineStyleAttributeName atIndex:0 effectiveRange:NULL]);CHECK(near(b.intrinsicContentSize.width,ceil(24+[@"Plain" sizeWithAttributes:@{NSFontAttributeName:b.font}].width)));
 b.alternateTitle=@"Other";CHECK([b.attributedAlternateTitle.string isEqual:@"Other"]);CHECK([b.attributedAlternateTitle attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL]==b.font);
 CHECK([copy.attributedTitle.string isEqual:@"Red Blue"]);CHECK([copy.attributedAlternateTitle.string isEqual:@"Alt"]);
 b.attributedTitle=nil;CHECK(!b.title.length);CHECK(!b.attributedTitle.length);
 @try{b.attributedTitle=(id)@"invalid";CHECK(NO);}@catch(NSException *e){CHECK([e.name isEqual:NSInvalidArgumentException]);}
}
static void pixels(void){
 for(NSUInteger scale=1;scale<=2;scale++)for(NSUInteger flip=0;flip<2;flip++){
  NSButtonCell *cell=[[[NSButtonCell alloc]init]autorelease];cell.bordered=NO;cell.imagePosition=NSNoImage;cell.attributedTitle=rich();
  NSAttributedString *title=cell.attributedTitle;NSData *actual=draw(cell,flip,scale,NO,nil),*expected=draw(cell,flip,scale,YES,title);CHECK([actual isEqual:expected]);
  const uint32_t *p=actual.bytes;NSUInteger red=0,blue=0;for(NSUInteger n=0;n<actual.length/4;n++){unsigned r=(p[n]>>16)&255,b=p[n]&255;if(r>0&&b==0)red++;if(b>0&&r==0)blue++;}CHECK(red>10);CHECK(blue>10);
  NSMutableAttributedString *plain=[[title mutableCopy]autorelease];[plain removeAttribute:NSUnderlineStyleAttributeName range:NSMakeRange(0,plain.length)];NSData *without=draw(cell,flip,scale,YES,plain);CHECK(![without isEqual:actual]);
  // The underline changes only its independently computed font-metric strip.
  NSFont *font=[title attribute:NSFontAttributeName atIndex:4 effectiveRange:NULL];NSSize full=title.size;
  CGFloat ascent=fmax([NSFont systemFontOfSize:13].ascender,font.ascender),below=fmax(-[NSFont systemFontOfSize:13].descender+[NSFont systemFontOfSize:13].leading,-font.descender+font.leading);
  CGFloat origin=45-full.height/2,base=flip?origin+ascent:origin+below;
  CGFloat center=base+(flip?-font.underlinePosition:font.underlinePosition),half=font.underlineThickness/2;
  const uint32_t *q=without.bytes;NSUInteger changed=0;
  for(NSUInteger y=0;y<90*scale;y++)for(NSUInteger x=0;x<240*scale;x++)if(p[y*240*scale+x]!=q[y*240*scale+x]){
   // CPU rows are top-first; the unflipped context maps logical y upward.
   CGFloat logical=flip?(CGFloat)y/scale:90-(CGFloat)y/scale;CHECK(logical>=center-half-1.0/scale && logical<=center+half+1.0/scale);changed++;
  }CHECK(changed>5);
  cell.attributedAlternateTitle=[[[NSAttributedString alloc]initWithString:@"Other" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:21],NSForegroundColorAttributeName:NSColor.greenColor,NSUnderlineStyleAttributeName:@1}]autorelease];cell.buttonType=NSButtonTypeToggle;cell.state=1;
  CHECK([draw(cell,flip,scale,NO,nil) isEqual:draw(cell,flip,scale,YES,cell.attributedAlternateTitle)]);
  cell.state=0;CHECK([draw(cell,flip,scale,NO,nil)isEqual:expected]);
  NSMutableAttributedString *multiline=[[[NSMutableAttributedString alloc]initWithAttributedString:rich()]autorelease];[multiline appendAttributedString:[[[NSAttributedString alloc]initWithString:@"\nSmall" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:11],NSForegroundColorAttributeName:NSColor.greenColor}]autorelease]];cell.attributedTitle=multiline;
  CHECK([draw(cell,flip,scale,NO,nil)isEqual:draw(cell,flip,scale,YES,multiline)]);CHECK(cell.cellSize.height>=multiline.size.height);
 }
}
static void lifetime(void){
 CHECK(tokenCount==0);@autoreleasepool{
  ProbeToken *token=[ProbeToken new];NSAttributedString *title=[[NSAttributedString alloc]initWithString:@"Hold" attributes:@{@"ProbeToken":token}];[token release];NSButtonCell *cell=[NSButtonCell new];cell.attributedTitle=title;[title release];CHECK(tokenCount==1);
  NSButtonCell *copy=[cell copy];[cell release];CHECK(tokenCount==1);copy.title=@"Plain";[copy release];
 }CHECK(tokenCount==0);
}
static void plainBaseline(void){
 for(NSUInteger size=0;size<4;size++)for(NSUInteger type=0;type<3;type++){
  NSButtonCell *cell=[[[NSButtonCell alloc]initTextCell:@"Plain baseline"]autorelease];cell.controlSize=size;cell.buttonType=type?type+2:NSButtonTypeMomentaryPushIn;
  NSSize s=cell.cellSize;printf("plain %lu %lu %.8f %.8f %016llx\n",(unsigned long)size,(unsigned long)type,s.width,s.height,(unsigned long long)hash(draw(cell,NO,1,NO,nil)));fflush(stdout);
 }
}
int main(int argc,char **argv){@try{@autoreleasepool{[NSApplication sharedApplication];if(argc>1){plainBaseline();return 0;}metadata();pixels();lifetime();printf("button-attributed-title:copy attributes font color single-underline size alternate plain-reset lifetime 1x2x flipped\n");}}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
