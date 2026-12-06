/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdint.h>
@interface ActionRecorder : NSObject
@property NSUInteger count;
@property double value;
- (void)record:(NSControl *)sender;
@end
@implementation ActionRecorder
- (void)record:(NSControl *)sender { _count++;_value=sender.doubleValue; }
@end
@interface InputWindow : NSWindow
@property NSUInteger drags;
@property CGFloat density;
@end
@implementation InputWindow
- (CGFloat)backingScaleFactor { return _density ?: 1; }
- (void)performWindowDragWithEvent:(NSEvent *)event { _drags++; }
@end
@interface InputControl : NSControl
@property NSUInteger downs;
@property NSPoint lastPoint;
@end
@implementation InputControl
- (void)mouseDown:(NSEvent *)event {
    _downs++;_lastPoint=[self convertPoint:event.locationInWindow fromView:nil];
}
@end
static void pointerEvent(InputWindow *window, NSView *view, NSPoint local, NSEventType type) {
    [window sendEvent:[NSEvent mouseEventWithType:type location:[view convertPoint:local toView:nil]
        modifierFlags:0 timestamp:1 windowNumber:window.windowNumber context:nil eventNumber:1
        clickCount:1 pressure:type == NSEventTypeLeftMouseUp ? 0 : 1]];
}
static void click(InputWindow *window,NSView *view,NSPoint local) {
    pointerEvent(window, view, local, NSEventTypeLeftMouseDown);
    pointerEvent(window, view, local, NSEventTypeLeftMouseUp);
}
static void paintOnlyProperties(void) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,200,100)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES];window.releasedWhenClosed=NO;
    NSTextField *label=[NSTextField labelWithString:@"Layout stays stable"];
    [window.contentView addSubview:label];[window.contentView layoutSubtreeIfNeeded];
    CHECK(!window.contentView.needsLayout);
    NSSize before=label.intrinsicContentSize;label.needsDisplay=NO;
    label.textColor=NSColor.redColor;label.backgroundColor=NSColor.whiteColor;label.drawsBackground=YES;
    CHECK(label.needsDisplay && !window.contentView.needsLayout && NSEqualSizes(before,label.intrinsicContentSize));
    label.font=[NSFont systemFontOfSize:24];
    CHECK(window.contentView.needsLayout && label.intrinsicContentSize.height>before.height);
    [window close];
}
static NSEvent *controlEvent(NSControl *control,NSEventType type,NSPoint local) {
    return [NSEvent mouseEventWithType:type location:[control convertPoint:local toView:nil]
        modifierFlags:0 timestamp:1 windowNumber:control.window.windowNumber context:nil
        eventNumber:1 clickCount:1 pressure:1];
}
@interface TrackingButtonCell : NSButtonCell
@property NSUInteger starts, drags, stops;
@property BOOL released;
@end
@implementation TrackingButtonCell
- (BOOL)startTrackingAt:(NSPoint)point inView:(NSView *)view {
    CHECK(NSEqualPoints(point,NSMakePoint(30,12)));
    self.starts++;
    return YES;
}
- (BOOL)continueTracking:(NSPoint)last at:(NSPoint)point inView:(NSView *)view {
    CHECK(NSEqualPoints(last,NSMakePoint(30,12)) && NSEqualPoints(point,NSMakePoint(32,12)));
    self.drags++;
    return YES;
}
- (void)stopTracking:(NSPoint)last at:(NSPoint)point inView:(NSView *)view mouseIsUp:(BOOL)up {
    CHECK(NSEqualPoints(last,point));
    self.stops++;
    self.released=up;
}
@end
static void actionEventMasks(void) {
    NSControl *source=[[NSControl alloc] initWithFrame:NSZeroRect];source.doubleValue=23.5;
    NSTextField *mirror=[NSTextField textFieldWithString:@""];
    [mirror takeDoubleValueFrom:source];CHECK(mirror.doubleValue==23.5);
    [mirror takeFloatValueFrom:source];CHECK(mirror.floatValue==23.5f);
    [mirror takeIntValueFrom:source];CHECK(mirror.intValue==23);
    [mirror takeIntegerValueFrom:source];CHECK(mirror.integerValue==23);
    [mirror takeObjectValueFrom:source];CHECK([mirror.objectValue isEqual:source.objectValue]);
    [mirror takeStringValueFrom:source];CHECK([mirror.stringValue isEqual:source.stringValue]);
    [mirror.cell takeDoubleValueFrom:source];CHECK(mirror.doubleValue==23.5);
    [mirror.cell takeFloatValueFrom:source];CHECK(mirror.floatValue==23.5f);
    [mirror.cell takeIntValueFrom:source];CHECK(mirror.intValue==23);
    [mirror.cell takeIntegerValueFrom:source];CHECK(mirror.integerValue==23);
    [mirror.cell takeObjectValueFrom:source];CHECK([mirror.objectValue isEqual:source.objectValue]);
    [mirror.cell takeStringValueFrom:source];CHECK([mirror.stringValue isEqual:source.stringValue]);
    NSEventMask down=NSEventMaskFromType(NSEventTypeLeftMouseDown);
    NSEventMask up=NSEventMaskFromType(NSEventTypeLeftMouseUp);
    NSEventMask drag=NSEventMaskFromType(NSEventTypeLeftMouseDragged);
    NSEventMask periodic=NSEventMaskFromType(NSEventTypePeriodic);
    NSCell *cell=[[NSCell alloc] init];
    CHECK([cell sendActionOn:down|up|periodic]==(NSInteger)up && cell.continuous);
    cell.continuous=NO;
    CHECK([cell sendActionOn:drag]==(NSInteger)(down|up) && !cell.continuous);
    NSCell *copy=[cell copy];
    CHECK([copy sendActionOn:0]==(NSInteger)drag && [cell sendActionOn:0]==(NSInteger)drag);
    CHECK([cell sendActionOn:NSEventMaskFromType(NSEventTypeKeyDown)]==0);
    CHECK([cell sendActionOn:up]==0);
    // Prebuilt subclasses access this flag word directly. Keep the Darwin ABI.
    Ivar flags=class_getInstanceVariable(NSCell.class,"_cFlags");
    CHECK(ivar_getOffset(flags)==8);
    uint64_t *word=(uint64_t *)((char *)(__bridge void *)cell+ivar_getOffset(flags));
    *word|=1u<<23;
    CHECK(cell.continuous && [cell sendActionOn:0]==(NSInteger)(up|periodic));
    NSSliderCell *sliderCell=[[NSSliderCell alloc] init];sliderCell.continuous=YES;
    CHECK([sliderCell sendActionOn:periodic]==(NSInteger)(up|drag) && !sliderCell.continuous);
    sliderCell.continuous=YES;
    CHECK([sliderCell sendActionOn:up]==(NSInteger)(periodic|drag));

    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,260,120)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES];window.releasedWhenClosed=NO;
    ActionRecorder *recorder=[[ActionRecorder alloc] init];
    NSStepper *stepper=[[NSStepper alloc] initWithFrame:NSMakeRect(10,10,19,27)];
    [window.contentView addSubview:stepper];stepper.target=recorder;stepper.action=@selector(record:);
    stepper.autorepeat=NO;stepper.valueWraps=NO;stepper.maxValue=100;
    // This is the target/action connection used by an independent stepper+field pair.
    stepper.target=mirror;stepper.action=@selector(takeStringValueFrom:);[stepper sendActionOn:up];
    [stepper mouseDown:controlEvent(stepper,NSEventTypeLeftMouseDown,NSMakePoint(9,23))];
    [stepper mouseUp:controlEvent(stepper,NSEventTypeLeftMouseUp,NSMakePoint(9,23))];
    CHECK([mirror.stringValue isEqual:@"1"]);
    stepper.target=recorder;stepper.action=@selector(record:);stepper.doubleValue=0;
    NSPoint upper=NSMakePoint(9,23);
    [stepper sendActionOn:up];
    [stepper mouseDown:controlEvent(stepper,NSEventTypeLeftMouseDown,upper)];
    CHECK(recorder.count==0 && stepper.doubleValue==1);
    [stepper mouseUp:controlEvent(stepper,NSEventTypeLeftMouseUp,upper)];
    CHECK(recorder.count==1 && recorder.value==1);
    [stepper sendActionOn:down|drag];
    [stepper mouseDown:controlEvent(stepper,NSEventTypeLeftMouseDown,upper)];
    CHECK(recorder.count==2 && recorder.value==2);
    [stepper mouseDragged:controlEvent(stepper,NSEventTypeLeftMouseDragged,upper)];
    CHECK(recorder.count==3);
    [stepper mouseUp:controlEvent(stepper,NSEventTypeLeftMouseUp,upper)];
    CHECK(recorder.count==3);
    [stepper sendActionOn:0];[stepper performClick:nil];
    CHECK(recorder.count==4 && recorder.value==3);
    [stepper mouseDown:controlEvent(stepper,NSEventTypeLeftMouseDown,upper)];
    [stepper mouseUp:controlEvent(stepper,NSEventTypeLeftMouseUp,upper)];
    CHECK(recorder.count==4 && stepper.doubleValue==4);
    stepper.enabled=NO;[stepper performClick:nil];
    CHECK(recorder.count==4 && stepper.doubleValue==4);
    stepper.enabled=YES;stepper.autorepeat=YES;[stepper sendActionOn:periodic];
    [stepper mouseDown:controlEvent(stepper,NSEventTypeLeftMouseDown,upper)];
    CHECK(recorder.count==4);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.62]];
    CHECK(recorder.count>4 && stepper.doubleValue>5);
    [stepper mouseUp:controlEvent(stepper,NSEventTypeLeftMouseUp,upper)];
    NSUInteger saved=recorder.count;
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.12]];
    CHECK(recorder.count==saved);

    NSSlider *slider=[[NSSlider alloc] initWithFrame:NSMakeRect(40,10,180,20)];
    [window.contentView addSubview:slider];slider.target=recorder;slider.action=@selector(record:);
    recorder.count=0;[slider sendActionOn:up];
    [slider mouseDown:controlEvent(slider,NSEventTypeLeftMouseDown,NSMakePoint(20,10))];
    [slider mouseDragged:controlEvent(slider,NSEventTypeLeftMouseDragged,NSMakePoint(90,10))];
    CHECK(recorder.count==0 && slider.doubleValue>.4 && slider.doubleValue<.6);
    [slider mouseUp:controlEvent(slider,NSEventTypeLeftMouseUp,NSMakePoint(90,10))];
    CHECK(recorder.count==1);
    [slider sendActionOn:down|drag];
    [slider mouseDown:controlEvent(slider,NSEventTypeLeftMouseDown,NSMakePoint(30,10))];
    CHECK(recorder.count==2);
    [slider mouseDragged:controlEvent(slider,NSEventTypeLeftMouseDragged,NSMakePoint(140,10))];
    CHECK(recorder.count==3);
    [slider mouseUp:controlEvent(slider,NSEventTypeLeftMouseUp,NSMakePoint(140,10))];
    CHECK(recorder.count==3);

    NSButton *button=[NSButton checkboxWithTitle:@"Action" target:recorder action:@selector(record:)];
    button.frame=NSMakeRect(40,50,130,24);[window.contentView addSubview:button];
    NSPoint middle=NSMakePoint(30,12);recorder.count=0;
    [button sendActionOn:down|up];
    [button mouseDown:controlEvent(button,NSEventTypeLeftMouseDown,middle)];
    CHECK(recorder.count==1 && button.state==NSControlStateValueOn);
    [button mouseUp:controlEvent(button,NSEventTypeLeftMouseUp,middle)];
    CHECK(recorder.count==2 && button.state==NSControlStateValueOn);
    [button sendActionOn:0];
    [button mouseDown:controlEvent(button,NSEventTypeLeftMouseDown,middle)];
    [button mouseUp:controlEvent(button,NSEventTypeLeftMouseUp,middle)];
    CHECK(recorder.count==2 && button.state==NSControlStateValueOff);
    [button performClick:nil];CHECK(recorder.count==3 && button.state==NSControlStateValueOn);
    [button sendActionOn:periodic];
    [button mouseDown:controlEvent(button,NSEventTypeLeftMouseDown,middle)];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.62]];
    CHECK(recorder.count>3 && button.state==NSControlStateValueOff);
    [button removeFromSuperview];saved=recorder.count;
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.12]];
    CHECK(recorder.count==saved);
    TrackingButtonCell *cellTracking = [[TrackingButtonCell alloc] initTextCell:@"Tab"];
    button.cell = cellTracking;
    [window.contentView addSubview:button];
    [button mouseDown:controlEvent(button,NSEventTypeLeftMouseDown,middle)];
    [button mouseDragged:controlEvent(button,NSEventTypeLeftMouseDragged,NSMakePoint(32,12))];
    [button mouseUp:controlEvent(button,NSEventTypeLeftMouseUp,NSMakePoint(32,12))];
    CHECK(cellTracking.starts==1 && cellTracking.drags==1 && cellTracking.stops==1 && cellTracking.released);
    [button mouseDown:controlEvent(button,NSEventTypeLeftMouseDown,middle)];
    [button removeFromSuperview];
    CHECK(cellTracking.starts==2 && cellTracking.stops==2 && !cellTracking.released);
    [window close];
}
@interface MultiClickParent : NSView
@property NSUInteger downs,drags,ups;
@end
@implementation MultiClickParent
- (void)mouseDown:(NSEvent *)event { self.downs++; }
- (void)mouseDragged:(NSEvent *)event { self.drags++; }
- (void)mouseUp:(NSEvent *)event { self.ups++; }
@end
@interface MultiClickGestureTarget : NSObject
@property NSUInteger count;
@end
@implementation MultiClickGestureTarget
- (void)recognize:(NSGestureRecognizer *)recognizer { self.count++; }
@end
static void multiEvent(NSControl *control,NSEventType type,NSInteger count,NSPoint point) {
    [control.window sendEvent:[NSEvent mouseEventWithType:type location:[control convertPoint:point toView:nil]
        modifierFlags:0 timestamp:2 windowNumber:control.window.windowNumber context:nil
        eventNumber:1 clickCount:count pressure:1]];
}
static void multiPair(NSControl *control,NSInteger count,NSPoint point) {
    multiEvent(control,NSEventTypeLeftMouseDown,count,point);
    multiEvent(control,NSEventTypeLeftMouseUp,count,point);
}
static void multiClicks(void) {
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,280,160) styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed=NO;
    MultiClickParent *parent=[[MultiClickParent alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:parent];
    ActionRecorder *target=[ActionRecorder new];
    NSButton *button=[NSButton checkboxWithTitle:@"Counted clicks" target:target action:@selector(record:)];
    button.frame=NSMakeRect(10,10,150,24);[parent addSubview:button];NSPoint middle=NSMakePoint(30,12);
    CHECK(!button.ignoresMultiClick);
    multiPair(button,1,middle);multiPair(button,2,middle);multiPair(button,3,middle);
    CHECK(target.count==3 && parent.downs==0 && parent.ups==0);
    button.ignoresMultiClick=YES;button.state=NSControlStateValueOff;target.count=0;
    multiPair(button,1,middle);CHECK(target.count==1 && button.state==NSControlStateValueOn);
    multiEvent(button,NSEventTypeLeftMouseDown,2,middle);
    multiEvent(button,NSEventTypeLeftMouseDragged,2,middle);
    multiEvent(button,NSEventTypeLeftMouseUp,2,middle);multiPair(button,3,middle);
    CHECK(target.count==1 && button.state==NSControlStateValueOn && !button.cell.highlighted);
    CHECK(parent.downs==2 && parent.drags==1 && parent.ups==2);
    [button performClick:nil];CHECK(target.count==2 && button.state==NSControlStateValueOff);
    NSEventMask down=NSEventMaskFromType(NSEventTypeLeftMouseDown),up=NSEventMaskFromType(NSEventTypeLeftMouseUp);
    [button sendActionOn:down|up];target.count=0;multiPair(button,2,middle);CHECK(target.count==0);
    // Changing the property mid-sequence does not turn an ignored release into
    // a click, and does not cancel a valid single click already being tracked.
    multiEvent(button,NSEventTypeLeftMouseDown,2,middle);button.ignoresMultiClick=NO;
    multiEvent(button,NSEventTypeLeftMouseUp,2,middle);CHECK(target.count==0);
    multiEvent(button,NSEventTypeLeftMouseDown,1,middle);button.ignoresMultiClick=YES;
    multiEvent(button,NSEventTypeLeftMouseUp,1,middle);CHECK(target.count==2);
    [button sendActionOn:NSEventMaskFromType(NSEventTypePeriodic)];target.count=0;
    multiEvent(button,NSEventTypeLeftMouseDown,2,middle);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.55]];
    CHECK(target.count==0 && !button.cell.highlighted);multiEvent(button,NSEventTypeLeftMouseUp,2,middle);
    [button sendActionOn:up];
    MultiClickGestureTarget *gestureTarget=[MultiClickGestureTarget new];
    NSClickGestureRecognizer *gesture=[[NSClickGestureRecognizer alloc] initWithTarget:gestureTarget action:@selector(recognize:)];
    gesture.numberOfClicksRequired=2;gesture.delaysPrimaryMouseButtonEvents=NO;[button addGestureRecognizer:gesture];
    multiPair(button,2,middle);CHECK(gestureTarget.count==1 && target.count==0);
    [button removeGestureRecognizer:gesture];multiPair(button,1,middle);CHECK(target.count==1);

    NSSlider *slider=[[NSSlider alloc] initWithFrame:NSMakeRect(10,55,180,22)];
    [parent addSubview:slider];slider.target=target;slider.action=@selector(record:);slider.doubleValue=.25;
    slider.ignoresMultiClick=YES;target.count=0;multiPair(slider,2,NSMakePoint(165,11));
    CHECK(slider.doubleValue==.25 && target.count==0);
    slider.ignoresMultiClick=NO;multiPair(slider,2,NSMakePoint(165,11));CHECK(slider.doubleValue>.8 && target.count>0);
    NSStepper *stepper=[[NSStepper alloc] initWithFrame:NSMakeRect(210,15,19,27)];
    [parent addSubview:stepper];stepper.target=target;stepper.action=@selector(record:);stepper.autorepeat=NO;[stepper sendActionOn:up];
    stepper.ignoresMultiClick=YES;target.count=0;multiPair(stepper,2,NSMakePoint(9,23));
    CHECK(stepper.doubleValue==0 && target.count==0);
    stepper.ignoresMultiClick=NO;multiPair(stepper,2,NSMakePoint(9,23));CHECK(stepper.doubleValue==1 && target.count==1);
    [window close];
}

int main(void){@autoreleasepool{
    multiClicks();
    actionEventMasks();
    paintOnlyProperties();
    InputWindow *window=[[InputWindow alloc] initWithContentRect:NSMakeRect(0,0,240,160)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed=NO;window.movable=YES;window.movableByWindowBackground=YES;
    InputControl *control=[[InputControl alloc] initWithFrame:NSMakeRect(20,20,170,90)];
    [window.contentView addSubview:control];
    NSView *row=[[NSView alloc] initWithFrame:NSMakeRect(5,5,150,30)];[control addSubview:row];
    NSTextField *label=[NSTextField labelWithString:@"Read-only row label"];
    label.frame=NSMakeRect(4,5,80,20);[row addSubview:label];
    CHECK(!label.editable && !label.selectable && !row.opaque && !control.mouseDownCanMoveWindow);
    NSTextField *editable=[NSTextField textFieldWithString:@"editable"];
    editable.frame=NSMakeRect(5,45,100,18);editable.editable=YES;editable.selectable=YES;[control addSubview:editable];
    NSTextField *selectable=[NSTextField textFieldWithString:@"selectable"];
    selectable.frame=NSMakeRect(5,65,100,18);selectable.editable=NO;selectable.selectable=YES;[control addSubview:selectable];
    NSUInteger expectedDowns=0,expectedDrags=0;
    for(NSUInteger density=1;density<=2;density++)for(NSUInteger resized=0;resized<2;resized++){
        window.density=density;
        [window setFrame:NSMakeRect(0,0,resized?300:240,resized?200:160) display:NO];
        control.frame=resized?NSMakeRect(35,42,220,110):NSMakeRect(20,20,170,90);
        row.frame=NSMakeRect(5,5,resized?200:150,30);
        NSPoint labelPoint=NSMakePoint(10,8),expected=[label convertPoint:labelPoint toView:control];
        click(window,label,labelPoint);expectedDowns++;
        CHECK(control.downs==expectedDowns && NSEqualPoints(control.lastPoint,expected));
        CHECK(window.drags==expectedDrags && !label.currentEditor);
        NSPoint blank=NSMakePoint(resized?180:130,15);expected=[row convertPoint:blank toView:control];
        click(window,row,blank);expectedDowns++;
        CHECK(control.downs==expectedDowns && NSEqualPoints(control.lastPoint,expected));
        CHECK(window.drags==expectedDrags);
        click(window,editable,NSMakePoint(12,8));
        NSTextView *editor=(NSTextView *)editable.currentEditor;
        CHECK(editor && window.firstResponder==editor && editor.editable && editor.selectable);
        CHECK(control.downs==expectedDowns && window.drags==expectedDrags);
        CHECK([window makeFirstResponder:nil]);
        click(window,selectable,NSMakePoint(12,8));editor=(NSTextView *)selectable.currentEditor;
        CHECK(editor && window.firstResponder==editor && !editor.editable && editor.selectable);
        CHECK(control.downs==expectedDowns && window.drags==expectedDrags);
        CHECK([window makeFirstResponder:nil]);
        NSView *background = window.contentView;
        click(window, background, NSMakePoint(5,5));
        CHECK(window.drags==expectedDrags);
        pointerEvent(window, background, NSMakePoint(5,5), NSEventTypeLeftMouseDown);
        pointerEvent(window, background, NSMakePoint(7,5), NSEventTypeLeftMouseDragged);
        CHECK(window.drags==expectedDrags);
        pointerEvent(window, background, NSMakePoint(9,5), NSEventTypeLeftMouseDragged);
        pointerEvent(window, background, NSMakePoint(9,5), NSEventTypeLeftMouseUp);
        expectedDrags++;
        CHECK(window.drags==expectedDrags && control.downs==expectedDowns);
    }
    CHECK(expectedDowns==8 && expectedDrags==4);[window close];
}puts("control-input:label and transparent row forward without drag; editable/selectable retain editor; background drag; logical 1x/2x resized");return 0;}
