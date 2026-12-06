/* SPDX-License-Identifier: MIT -- independently packed words and authored text-web archive. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#import "../../../src/frameworks/AppKit/MineTextEditing.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"textview-wrap:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static NSString *words(void){return @"Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon.";}
static NSArray *packed(NSString *text,NSFont *font,CGFloat available){
 NSMutableArray *lines=[NSMutableArray array];NSString *line=@"";NSDictionary *attrs=@{NSFontAttributeName:font};
 for(NSString *word in [text componentsSeparatedByString:@" "]){NSString *next=line.length?[NSString stringWithFormat:@"%@ %@",line,word]:word;if(line.length&&[next sizeWithAttributes:attrs].width>available){[lines addObject:line];line=word;}else line=next;}
 if(line.length)[lines addObject:line];return lines;
}
static uint32_t *pixels(NSTextView *view,NSInteger scale,BOOL reference,NSUInteger width,NSUInteger height){
 uint32_t *buffer=malloc(width*height*4);for(NSUInteger i=0;i<width*height;i++)buffer[i]=0xffff00ff;
 NSGraphicsContext *old=[NSGraphicsContext.currentContext retain],*ctx=[NSGraphicsContext mineContextWithPixels:buffer width:width height:height backingScale:scale];[NSGraphicsContext setCurrentContext:ctx];
 if(reference){[ctx mineSetView:view];CGFloat y=0,h=[@"M"sizeWithAttributes:@{NSFontAttributeName:view.font}].height;for(NSString *line in packed(view.string,view.font,NSWidth(view.bounds)-10)){[line drawAtPoint:NSMakePoint(5,y)withAttributes:@{NSFontAttributeName:view.font,NSForegroundColorAttributeName:NSColor.blackColor}];y+=h;}}
 else [view mineDrawTreeInContext:ctx];
 uint32_t *copy=malloc(width*height*4);memcpy(copy,buffer,width*height*4);[NSGraphicsContext setCurrentContext:old];[old release];return copy;
}
static void imageOracle(void){
 for(NSInteger scale=1;scale<=2;scale++){@autoreleasepool{
  NSTextView *view=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,140,200)]autorelease];view.font=[NSFont systemFontOfSize:12];view.drawsBackground=NO;view.textContainerInset=NSZeroSize;view.string=words();
  NSUInteger width=180*scale,height=220*scale;uint32_t *actual=pixels(view,scale,NO,width,height),*reference=pixels(view,scale,YES,width,height);NSUInteger ink=0,missing=0;CGFloat first=[@"M"sizeWithAttributes:@{NSFontAttributeName:view.font}].height;
  for(NSUInteger y=(NSUInteger)(first*scale);y<height;y++)for(NSUInteger x=0;x<140*scale;x++)if(reference[y*width+x]!=0xffff00ff){ink++;missing+=actual[y*width+x]!=reference[y*width+x];}
  if(missing)fprintf(stderr,"word ink scale=%ld missing=%lu of%lu\n",(long)scale,(unsigned long)missing,(unsigned long)ink);CHECK(ink>100);CHECK(!missing);
  for(NSUInteger y=0;y<height;y++)for(NSUInteger x=140*scale;x<width;x++)CHECK(actual[y*width+x]==0xffff00ff);
  free(actual);free(reference);
 }}
}
static void linkDecoration(void) {
 NSTextView *view=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,200,40)]autorelease];
 view.drawsBackground=NO;
 view.string=@"link plain";
 NSRange link=NSMakeRange(0,4);
 [view.textStorage addAttribute:NSLinkAttributeName value:@"https://example.invalid" range:link];
 NSMutableDictionary *attributes=[NSMutableDictionary dictionaryWithObject:NSColor.redColor
                                                                    forKey:NSForegroundColorAttributeName];
 view.linkTextAttributes=attributes;
 attributes[NSForegroundColorAttributeName]=NSColor.blueColor;
 CHECK([view.linkTextAttributes[NSForegroundColorAttributeName] isEqual:NSColor.redColor]);
 uint32_t *styled=pixels(view,1,NO,200,40);
 view.linkTextAttributes=nil;
 uint32_t *plain=pixels(view,1,NO,200,40);
 CHECK(![view.linkTextAttributes count]);
 CHECK(memcmp(styled,plain,200*40*4)!=0);
 CHECK([[view.textStorage attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL]
          isEqual:NSColor.blackColor]);
 CHECK([[view.textStorage attribute:NSLinkAttributeName atIndex:0 effectiveRange:NULL]
          isEqual:@"https://example.invalid"]);
 free(styled);
 free(plain);
}
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id v){id u=ref(o.count);[o addObject:v];return u;}
static id cls(NSMutableArray *o,NSString *name){return add(o,@{@"$classname":name,@"$classes":@[name,@"NSObject"]});}
static NSData *textArchive(void){
 NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];id vc=cls(o,@"NSTextView"),tc=cls(o,@"NSTextContainer"),lc=cls(o,@"NSLayoutManager"),sc=cls(o,@"NSTextStorage"),ac=cls(o,@"NSArray"),dc=cls(o,@"NSDictionary"),sharedc=cls(o,@"NSTextViewSharedData");
 NSMutableDictionary *v=[NSMutableDictionary dictionary],*t=[NSMutableDictionary dictionary],*l=[NSMutableDictionary dictionary];id vr=add(o,v),tr=add(o,t),lr=add(o,l);
 id attrs=add(o,@{@"$class":dc,@"NS.keys":@[],@"NS.objects":@[]});id storage=add(o,@{@"$class":sc,@"NSString":words(),@"NSAttributes":attrs});
 [v addEntriesFromDictionary:@{@"$class":vc,@"NSFrameSize":@"{140, 30}",@"NSTextContainer":tr,@"NSTVFlags":@198,@"NSMaxSize":@"{140, 10000}",@"NSMinize":@"{140, 30}",@"NSSharedData":add(o,@{@"$class":sharedc,@"NSFlags":@2912})}];
 [t addEntriesFromDictionary:@{@"$class":tc,@"NSWidth":@140,@"NSTCFlags":@1,@"NSTextView":vr,@"NSLayoutManager":lr}];
 [l addEntriesFromDictionary:@{@"$class":lc,@"NSTextStorage":storage,@"NSTextContainers":add(o,@{@"$class":ac,@"NS.objects":@[tr]})}];
 return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"view":vr}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static void model(void){
 NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:textArchive()]autorelease];NSTextView *v=[u decodeObjectForKey:@"view"];[u finishDecoding];
 CHECK([v.string isEqual:words()]);CHECK(v.textStorage==v.layoutManager.textStorage);CHECK(v.textContainer.layoutManager==v.layoutManager&&v.textContainer.textView==v);CHECK(v.textStorage.layoutManagers.count==1&&v.layoutManager.textContainers.count==1);
 CHECK(v.textContainer.widthTracksTextView&&!v.textContainer.heightTracksTextView);CHECK(!v.editable&&!v.selectable&&!v.richText&&v.drawsBackground);CHECK(v.verticallyResizable&&!v.horizontallyResizable);CHECK(v.maxSize.height==10000&&v.minSize.height==30);
 v.font=[NSFont systemFontOfSize:12];[v sizeToFit];CGFloat height=NSHeight(v.frame);CHECK(height>30);
 NSRange first;NSRect r=[v.layoutManager lineFragmentRectForGlyphAtIndex:0 effectiveRange:&first];NSRange second;NSRect r2=[v.layoutManager lineFragmentRectForGlyphAtIndex:NSMaxRange(first)effectiveRange:&second];NSRange chars=[v.layoutManager characterRangeForGlyphRange:second actualGlyphRange:NULL];
 CHECK(r2.origin.y==NSMaxY(r));CHECK([v mineIndexAtPoint:NSMakePoint(1,NSMidY(r2))]==chars.location);
 v.selectable=YES;v.selectedRange=NSMakeRange(chars.location+1,0);[v moveToBeginningOfLine:nil];CHECK(NSEqualRanges(v.selectedRange,NSMakeRange(chars.location,0)));v.selectable=NO;
 v.needsLayout=NO;[v.textStorage.mutableString appendString:@" Extra text creates more visual lines at the same width."];CHECK(v.needsLayout);[v sizeToFit];CHECK(NSHeight(v.frame)>height);
 height=NSHeight(v.frame);v.frame=NSMakeRect(0,0,80,height);[v sizeToFit];CHECK(v.textContainer.containerSize.width==80&&NSHeight(v.frame)>height);
 CGFloat previousHeight=NSHeight(v.frame);v.needsLayout=NO;[v setBoundsSize:NSMakeSize(60,NSHeight(v.bounds))];CHECK(v.needsLayout);[v layoutSubtreeIfNeeded];CHECK(v.textContainer.containerSize.width==60);CHECK(NSHeight(v.frame)>previousHeight);
 CGFloat narrow=NSHeight(v.frame);[v.textStorage addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:20] range:NSMakeRange(0,v.textStorage.length)];[v sizeToFit];CHECK(NSHeight(v.frame)>narrow);
 v.textContainerInset=NSMakeSize(6,7);[v sizeToFit];CHECK(v.textContainer.containerSize.width==NSWidth(v.bounds)-12);
 NSTextView *editor=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,40,24)]autorelease];editor.fieldEditor=YES;editor.string=words();NSRect frame=editor.frame;[editor sizeToFit];CHECK(NSEqualRects(frame,editor.frame));CHECK([editor mineIndexAtPoint:NSMakePoint(1000,12)]==editor.string.length);
 editor.selectedRange=NSMakeRange(2,0);[editor moveToBeginningOfLine:nil];CHECK(NSEqualRanges(editor.selectedRange,NSMakeRange(0,0)));
 [editor moveToEndOfLine:nil];CHECK(NSEqualRanges(editor.selectedRange,NSMakeRange(editor.string.length,0)));
 v.textContainer.widthTracksTextView=NO;v.textContainer.containerSize=NSMakeSize(10000,10000);v.maxSize=NSMakeSize(10000,10000);v.horizontallyResizable=YES;[v sizeToFit];CHECK(NSWidth(v.frame)>140);CHECK(v.textContainer.containerSize.width==10000);
 NSTextView *owner=[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,100,30)];NSTextStorage *storage=[owner.textStorage retain];NSTextContainer *container=[owner.textContainer retain];[owner release];CHECK(container.textView==nil);[storage.mutableString appendString:@"Alive after view release"];CHECK(storage.layoutManagers.count==1);[container release];[storage release];
}
int main(int argc,char **argv){@try{@autoreleasepool{[NSApplication sharedApplication];imageOracle();linkDecoration();if(argc<2||strcmp(argv[1],"pixels"))model();printf("textview-wrap:%u checks content wrapping pixels 1x2x archive text web resize edits caret field-editor and lifetime\n",checks);}return 0;}@catch(NSException *e){fprintf(stderr,"textview-wrap exception:%s %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
