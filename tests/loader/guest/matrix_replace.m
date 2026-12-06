/* SPDX-License-Identifier: MIT -- authored matrix slot/ownership/action regression. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#include <stdio.h>
#include <stdlib.h>
static unsigned checks,deaths,actions;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"matrix-replace:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface OwnedCell:NSButtonCell @end
@implementation OwnedCell
- (void)drawWithFrame:(NSRect)rect inView:(NSView *)view{[(self.tag==91?NSColor.redColor:NSColor.blueColor)setFill];NSRectFill(rect);}
- (void)dealloc{deaths++;[super dealloc];}
@end
@interface ActionTarget:NSObject
- (void)pick:(id)sender;
@end
@implementation ActionTarget
- (void)pick:(id)sender{actions++;}
@end
static NSEvent *event(NSMatrix *matrix,BOOL up){return [NSEvent mouseEventWithType:up?NSEventTypeLeftMouseUp:NSEventTypeLeftMouseDown location:[matrix convertPoint:NSMakePoint(5,25)toView:nil] modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];}
static void pixel(NSMatrix *matrix,BOOL red){
 uint32_t *p=calloc(40*40,4);CHECK(p);NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:p width:40 height:40];[NSGraphicsContext setCurrentContext:ctx];[matrix mineDrawTreeInContext:ctx];uint32_t value=p[10*40+30];[NSGraphicsContext setCurrentContext:old];[old release];CHECK(red?((value>>16)&255)>200&&(value&255)<20:(value&255)>200&&((value>>16)&255)<20);
}
static void checkAddRowWithCells(void) {
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    NSMatrix *matrix = [[NSMatrix alloc] initWithFrame:NSMakeRect(0, 0, 250, 100)];
    NSCell *first = [OwnedCell new];
    NSCell *second = [OwnedCell new];
    NSCell *third = [OwnedCell new];
    NSCell *fourth = [OwnedCell new];
    NSCell *extra = [OwnedCell new];
    [matrix addRowWithCells:@[first, second]];
    CHECK(matrix.numberOfRows == 1 && matrix.numberOfColumns == 2);
    CHECK([matrix cellAtRow:0 column:0] == first && [matrix cellAtRow:0 column:1] == second);
    CHECK(first.controlView == matrix && second.controlView == matrix);
    CHECK(matrix.selectedCell == first && first.state == NSControlStateValueOn);

    matrix.needsDisplay = NO;
    [matrix addRowWithCells:@[third, fourth, extra]];
    CHECK(matrix.needsDisplay);
    CHECK(matrix.numberOfRows == 2 && matrix.numberOfColumns == 2);
    CHECK([matrix cellAtRow:1 column:0] == third && [matrix cellAtRow:1 column:1] == fourth);
    CHECK(third.controlView == matrix && fourth.controlView == matrix && !extra.controlView);
    CHECK(matrix.selectedCells.count == 1 && matrix.selectedCell == first && matrix.selectedRow == 0);

    [matrix addRowWithCells:@[extra]];
    CHECK([matrix cellAtRow:2 column:0] == extra && [matrix cellAtRow:2 column:1]);
    [matrix removeRow:2];
    CHECK(!extra.controlView && matrix.numberOfRows == 2);
    [matrix release];
    [pool drain];
    CHECK(!first.controlView && !second.controlView && !third.controlView && !fourth.controlView);
    [first release];
    [second release];
    [third release];
    [fourth release];
    [extra release];
}
int main(void){@autoreleasepool{
 checkAddRowWithCells();
 NSAutoreleasePool *temporary=[NSAutoreleasePool new];
 NSMatrix *m=[[NSMatrix alloc]initWithFrame:NSMakeRect(0,0,40,40) mode:NSListModeMatrix cellClass:OwnedCell.class numberOfRows:2 numberOfColumns:2];m.cellSize=NSMakeSize(20,20);m.intercellSpacing=NSZeroSize;
 NSCell *tipCell=[m cellAtRow:0 column:1];m.toolTip=@"matrix fallback";
 CHECK(![m toolTipForCell:tipCell]);NSMutableString *tip=[NSMutableString stringWithString:@"cell help"];
 [m setToolTip:tip forCell:tipCell];[tip appendString:@" changed"];CHECK([[m toolTipForCell:tipCell]isEqual:@"cell help"]);
 CHECK([[m mineToolTipAtWindowPoint:[m convertPoint:NSMakePoint(25,5)toView:nil]]isEqual:@"cell help"]);
 m.cellSize=NSMakeSize(10,20);CHECK([[m mineToolTipAtWindowPoint:[m convertPoint:NSMakePoint(15,5)toView:nil]]isEqual:@"cell help"]);m.cellSize=NSMakeSize(20,20);
 [m setToolTip:nil forCell:tipCell];CHECK([[m mineToolTipAtWindowPoint:[m convertPoint:NSMakePoint(25,5)toView:nil]]isEqual:@"matrix fallback"]);
 [m setToolTip:@"discarded help" forCell:tipCell];
 NSCell *untouched=[m cellAtRow:0 column:0],*old=[[m cellAtRow:0 column:1]retain],*oldLead=[[m cellAtRow:1 column:0]retain];[m selectCell:old];[m selectCell:oldLead];CHECK(m.selectedCells.count==2&&m.selectedCell==oldLead);pixel(m,NO);
 OwnedCell *replacement=[OwnedCell new];replacement.tag=91;replacement.state=NSControlStateValueMixed;m.needsDisplay=NO;[m putCell:replacement atRow:0 column:1];CHECK(m.needsDisplay);CHECK([m cellAtRow:0 column:1]==replacement);CHECK(replacement.controlView==m&&old.controlView==nil);CHECK(replacement.state==NSControlStateValueMixed);CHECK(m.selectedCells.count==2&&[m.selectedCells containsObject:replacement]&&![m.selectedCells containsObject:old]);CHECK(m.selectedCell==oldLead&&m.selectedRow==1&&m.selectedColumn==0);CHECK([m cellAtRow:0 column:0]==untouched&&m.numberOfRows==2&&m.numberOfColumns==2);pixel(m,YES);
 CHECK(![m toolTipForCell:old]);NSUInteger count=deaths;[old release];count=deaths;[replacement release];CHECK(deaths==count);replacement=(OwnedCell *)[m cellAtRow:0 column:1];
 [m setToolTip:@"replacement help" forCell:replacement];[m removeAllToolTips];CHECK(![m toolTipForCell:replacement] && !m.toolTip);
 OwnedCell *next=[OwnedCell new];CHECK(next.state==0);[m putCell:next atRow:1 column:0];CHECK(m.selectedCell==next&&m.selectedRow==1&&m.selectedColumn==0);CHECK(m.selectedCells.count==2&&[m.selectedCells containsObject:next]);CHECK(oldLead.controlView==nil&&next.controlView==m&&next.state==0);[oldLead release];
 [m putCell:next atRow:1 column:0];CHECK(m.selectedCell==next&&m.selectedCells.count==2);NSInteger row=-1,column=-1;CHECK([m getRow:&row column:&column ofCell:next]&&row==1&&column==0);
 for(unsigned i=0;i<4;i++){@try{[m putCell:next atRow:i<2?-1:2 column:i%2?-1:2];CHECK(NO);}@catch(NSException *e){CHECK([e.name isEqual:NSRangeException]);}}CHECK(m.selectedCell==next);
 @try{[m putCell:nil atRow:0 column:0];CHECK(NO);}@catch(NSException *e){CHECK([e.name isEqual:NSInvalidArgumentException]);}CHECK([m cellAtRow:0 column:0]==untouched);
 ActionTarget *target=[ActionTarget new];m.target=target;m.action=@selector(pick:);[m mouseDown:event(m,NO)];OwnedCell *during=[OwnedCell new];[m putCell:during atRow:1 column:0];[m mouseUp:event(m,YES)];CHECK(actions==0&&m.selectedCell==during);[during release];
 CHECK(next.controlView==nil);[next release];[replacement retain];[m release];[temporary drain];CHECK(replacement.controlView==nil);[replacement release];[target release];
 NSAutoreleasePool *lifePool=[NSAutoreleasePool new];NSMatrix *life=[[NSMatrix alloc]initWithFrame:NSMakeRect(0,0,20,20) mode:NSRadioModeMatrix cellClass:NSCell.class numberOfRows:1 numberOfColumns:1];OwnedCell *held=[OwnedCell new];[life putCell:held atRow:0 column:0];count=deaths;[held release];CHECK(deaths==count);NSCell *plain=[NSCell new];[life putCell:plain atRow:0 column:0];CHECK(deaths==count+1);CHECK(plain.controlView==life);[life release];[lifePool drain];CHECK(plain.controlView==nil);[plain release];
 printf("matrix-replace:%u checks row insertion slot identity selection ownership redraw and tracking cancellation\n",checks);
}return 0;}
