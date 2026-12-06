/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/Foundation/MineArchive.h"
#import <objc/runtime.h>
@interface BindingOwner : NSObject
@property(retain) NSStepper *stepper;
@property(retain) NSTextField *field;
@property(retain) NSButton *check;
@property double level, fileSubDelay, fileSubFps;
@property BOOL blocked, awakeReady;
@property(retain) NSMutableDictionary *outlets;
@end
@implementation BindingOwner
- (instancetype)init {if((self=[super init]))_outlets=[NSMutableDictionary new];return self;}
- (id)valueForUndefinedKey:(NSString *)key {return _outlets[key];}
- (void)subOverride:(id)sender {
    (void)sender;
    BOOL enabled=[_outlets[@"fileSubOverrideCheckbox"] state]!=NSControlStateValueOff;
    for(NSString *name in @[@"fileSubDelayStepper",@"fileSubDelayTextField",@"fileSubFPSStepper",@"fileSubFPSTextField"])
        [(NSControl *)_outlets[name] setEnabled:enabled];
}
- (void)awakeFromNib {
    if(_field)_awakeReady=[_field infoForBinding:NSValueBinding][NSObservedObjectKey]==self && _field.doubleValue==_level && _field.formatter!=nil;
}
- (void)dealloc {[_stepper release];[_field release];[_check release];[_outlets release];[super dealloc];}
@end
@interface SelectionChangeCounter : NSObject
@property NSUInteger changes;
@end
@implementation SelectionChangeCounter
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context { ++_changes; }
@end
static id ref(NSUInteger n){return @{@"CF$UID":@(n)};}
static id add(NSMutableArray *o,id v){id u=ref(o.count);[o addObject:v];return u;}
static id type(NSMutableArray *o,NSString *s){return add(o,@{@"$classname":s,@"$classes":@[s,@"NSObject"]});}
static NSData *fixture(void){
    NSMutableArray *o=[NSMutableArray arrayWithObject:@"$null"];
    id array=type(o,@"NSArray"),dictionary=type(o,@"NSDictionary"),connection=type(o,@"NSNibBindingConnector"),outlet=type(o,@"NSNibOutletConnector");
    id owner=add(o,@{@"$class":type(o,@"NSCustomObject"),@"NSClassName":@"BindingOwner"});
    id stepper=add(o,@{@"$class":type(o,@"NSStepper"),@"NSFrame":@"{{5, 5}, {19, 27}}"});
    id attributes=add(o,@{@"$class":dictionary,@"NS.keys":@[@"minimum",@"maximum",@"allowsFloats",@"maximumFractionDigits"],@"NS.objects":@[@0,@60,@YES,@3]});
    id formatter=add(o,@{@"$class":type(o,@"NSNumberFormatter"),@"NS.attributes":attributes});
    id cell=add(o,@{@"$class":type(o,@"NSTextFieldCell"),@"NSContents":@0,@"NSCellFlags":@0x14e00400U,@"NSDrawsBackground":@YES,@"NSFormatter":formatter});
    id field=add(o,@{@"$class":type(o,@"NSTextField"),@"NSFrame":@"{{30, 5}, {100, 24}}",@"NSCell":cell});
    id check=add(o,@{@"$class":type(o,@"NSButton"),@"NSFrame":@"{{5, 38}, {80, 22}}"});
    id content=add(o,@{@"$class":type(o,@"NSView"),@"NSFrameSize":@"{160, 80}",@"NSSubviews":add(o,@{@"$class":array,@"NS.objects":@[stepper,field,check]})});
    id window=add(o,@{@"$class":type(o,@"NSWindowTemplate"),@"NSWindowClass":@"NSWindow",@"NSWindowRect":@"{{0, 0}, {160, 80}}",@"NSWindowView":content});
    NSMutableArray *links=[NSMutableArray array];
    for(NSArray *pair in @[@[@"stepper",stepper],@[@"field",field],@[@"check",check]])
        [links addObject:add(o,@{@"$class":outlet,@"NSSource":owner,@"NSDestination":pair[1],@"NSLabel":pair[0]})];
    id live=add(o,@{@"$class":dictionary,@"NS.keys":@[NSContinuouslyUpdatesValueBindingOption],@"NS.objects":@[@YES]});
    id negate=add(o,@{@"$class":dictionary,@"NS.keys":@[NSValueTransformerNameBindingOption],@"NS.objects":@[NSNegateBooleanTransformerName]});
    for(id source in @[stepper,field])
        [links addObject:add(o,@{@"$class":connection,@"NSNibBindingConnectorVersion":@2,@"NSSource":source,@"NSDestination":owner,@"NSBinding":NSValueBinding,@"NSKeyPath":@"self.level",@"NSLabel":@"value: self.level",@"NSOptions":source==field?live:ref(0)})];
    [links addObject:add(o,@{@"$class":connection,@"NSNibBindingConnectorVersion":@2,@"NSSource":check,@"NSDestination":owner,@"NSBinding":NSEnabledBinding,@"NSKeyPath":@"self.blocked",@"NSOptions":negate})];
    id root=add(o,@{@"$class":type(o,@"NSIBObjectData"),@"NSRoot":owner,@"NSTopLevelObjects":add(o,@{@"$class":array,@"NS.objects":@[window]}),@"NSConnections":add(o,@{@"$class":array,@"NS.objects":links})});
    return [NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"IB.objectdata":root}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
// Real outlet setters for this test owner are registered from the unchanged
// archive before decoding it. Unknown-key KVC is not an AppKit outlet hook.
static NSMutableDictionary *fixtureSetterLabels;
static void fixtureSetOutlet(BindingOwner *owner,SEL setter,id value) {
    NSString *label=fixtureSetterLabels[NSStringFromSelector(setter)];
    CHECK(label!=nil);
    if(value)owner.outlets[label]=value;
    else [owner.outlets removeObjectForKey:label];
}
static void registerOriginalOutletSetters(NSData *data) {
    if(!fixtureSetterLabels)fixtureSetterLabels=[NSMutableDictionary new];
    NSKeyedUnarchiver *reader=[[[NSKeyedUnarchiver alloc] initForReadingWithData:data] autorelease];
    for(id record in reader.mineRecords) {
        if(![record isKindOfClass:NSDictionary.class])continue;
        NSString *type=[reader mineClassNameForRecord:record];
        if(![type isEqual:@"NSNibOutletConnector"] && ![type isEqual:@"NSNibOutletConnector2"])continue;
        NSString *label=[reader mineDecodeReference:record[@"NSLabel"]];
        CHECK([label isKindOfClass:NSString.class] && label.length);
        NSString *name=[@"set" stringByAppendingString:[[label substringToIndex:1] uppercaseString]];
        name=[[name stringByAppendingString:[label substringFromIndex:1]] stringByAppendingString:@":"];
        SEL setter=NSSelectorFromString(name);
        if(class_getInstanceMethod(BindingOwner.class,setter))continue;
        CHECK(fixtureSetterLabels[name]==nil || [fixtureSetterLabels[name] isEqual:label]);
        fixtureSetterLabels[name]=label;
        CHECK(class_addMethod(BindingOwner.class,setter,(IMP)fixtureSetOutlet,"v@:@"));
    }
    [reader finishDecoding];
    CHECK(fixtureSetterLabels.count>100);
}
static void originalOpen(NSString *path,NSString *bundle){
    NSData *data=[NSData dataWithContentsOfFile:path];
    registerOriginalOutletSetters(data);
    BindingOwner *owner=[[[BindingOwner alloc] init] autorelease];owner.fileSubDelay=1.25;owner.fileSubFps=25;
    NSNib *nib=[[[NSNib alloc] initWithNibData:data bundle:[NSBundle bundleWithPath:bundle]] autorelease];NSArray *top=nil;
    CHECK([nib instantiateWithOwner:owner topLevelObjects:&top]);CHECK(top.count && owner.outlets.count>100);
    for(NSString *name in @[@"fileSubDelayStepper",@"fileSubDelayTextField",@"fileSubFPSStepper",@"fileSubFPSTextField"]){
        NSControl *control=owner.outlets[name];NSDictionary *info=[control infoForBinding:NSValueBinding];
        CHECK(control && info[NSObservedObjectKey]==owner);
        CHECK([info[NSObservedKeyPathKey] isEqual:[name hasPrefix:@"fileSubDelay"]?@"self.fileSubDelay":@"self.fileSubFps"]);
    }
    NSTextField *delay=owner.outlets[@"fileSubDelayTextField"],*fps=owner.outlets[@"fileSubFPSTextField"];
    CHECK([delay.formatter isKindOfClass:NSNumberFormatter.class] && [fps.formatter isKindOfClass:NSNumberFormatter.class]);
    NSNumberFormatter *screen=(NSNumberFormatter *)[owner.outlets[@"screenFPSTextField"] formatter];
    CHECK([screen isKindOfClass:NSNumberFormatter.class] && screen.minimum.doubleValue==1 && screen.maximum.doubleValue==60);
    owner.fileSubDelay=2.5;CHECK(delay.doubleValue==2.5 && [owner.outlets[@"fileSubDelayStepper"] doubleValue]==2.5);
    [owner.outlets[@"fileSubDelayStepper"] setDoubleValue:3.75];CHECK(owner.fileSubDelay==3.75 && delay.doubleValue==3.75);
    fps.doubleValue=30.5;CHECK(owner.fileSubFps==30.5 && [owner.outlets[@"fileSubFPSStepper"] doubleValue]==30.5);
    NSWindow *sheet=owner.outlets[@"fileSubSheet"];
    // The original archive disables subtitle overrides. This fixture owner
    // supplies the real controller action before requesting editor focus.
    NSButton *override=owner.outlets[@"fileSubOverrideCheckbox"];
    CHECK(!delay.enabled && !fps.enabled && !delay.acceptsFirstResponder);
    CHECK(override && override.target==owner && override.action==@selector(subOverride:));
    override.state=NSControlStateValueOn;
    CHECK([override sendAction:override.action to:override.target]);
    CHECK(delay.enabled && fps.enabled);
    CHECK([sheet makeFirstResponder:delay]);
    NSTextView *editor=(NSTextView *)delay.currentEditor;CHECK(editor);
    [editor selectAll:nil];[editor insertText:@"4.125"];
    CHECK(owner.fileSubDelay==4.125 && [owner.outlets[@"fileSubDelayStepper"] doubleValue]==4.125);
    [editor selectAll:nil];[editor insertText:@"10001"];CHECK(owner.fileSubDelay==4.125);
    CHECK([delay abortEditing]);
    for(NSString *name in @[@"fileSubDelayStepper",@"fileSubDelayTextField",@"fileSubFPSStepper",@"fileSubFPSTextField"])[owner.outlets[name] unbind:NSValueBinding];
    fprintf(stderr,"original-open:top=%lu outlets=%lu four bindings connected; real formatter and two-way numeric values\n",(unsigned long)top.count,(unsigned long)owner.outlets.count);
    for(NSWindow *item in top)if([item isKindOfClass:NSWindow.class]){item.releasedWhenClosed=NO;[item close];}
}
static void multipleBooleanBindings(void) {
    BindingOwner *owner=[[[BindingOwner alloc]init]autorelease];owner.blocked=YES;owner.level=0;
    NSButton *button=[[[NSButton alloc]initWithFrame:NSMakeRect(0,0,50,20)]autorelease];
    [button bind:@"enabled" toObject:owner withKeyPath:@"blocked" options:nil];
    CHECK(button.enabled && [button.exposedBindings containsObject:@"enabled2"]);
    [button bind:@"enabled2" toObject:owner withKeyPath:@"level" options:nil];
    CHECK(!button.enabled && [button.exposedBindings containsObject:@"enabled3"]);
    [button unbind:@"enabled"];
    CHECK(!button.enabled && [button.exposedBindings containsObject:@"enabled2"] && [button infoForBinding:@"enabled2"]);
    [button bind:@"enabled" toObject:owner withKeyPath:@"blocked" options:nil];
    owner.level=1;CHECK(button.enabled);owner.blocked=NO;CHECK(!button.enabled);
    owner.blocked=YES;CHECK(button.enabled);
    button.enabled=NO;CHECK(owner.blocked && owner.level==1);
    owner.level=2;CHECK(button.enabled);
    owner.level=0;CHECK(!button.enabled);[button unbind:@"enabled2"];CHECK(button.enabled);
    CHECK(![button infoForBinding:@"enabled2"] && [button infoForBinding:@"enabled"]);
    [button bind:@"hidden" toObject:owner withKeyPath:@"blocked" options:nil];
    [button bind:@"hidden2" toObject:owner withKeyPath:@"level" options:nil];CHECK(button.hidden);
    owner.blocked=NO;CHECK(!button.hidden);owner.level=1;CHECK(button.hidden);
    [button unbind:@"hidden2"];CHECK(!button.hidden);
    [button unbind:@"hidden"];[button unbind:@"enabled"];
    owner.blocked=YES;owner.level=0;
    NSMenuItem *item=[[[NSMenuItem alloc]initWithTitle:@"Import" action:NULL keyEquivalent:@""]autorelease];
    [item bind:@"enabled" toObject:owner withKeyPath:@"blocked" options:nil];
    [item bind:@"enabled2" toObject:owner withKeyPath:@"level" options:@{NSValueTransformerNameBindingOption:NSNegateBooleanTransformerName}];
    CHECK(item.enabled);owner.level=1;CHECK(!item.enabled && owner.blocked);
    [item unbind:@"enabled2"];CHECK(item.enabled);[item unbind:@"enabled"];
}
static void matrixIndexBinding(void) {
    BindingOwner *owner=[[[BindingOwner alloc]init]autorelease];owner.level=2;
    NSMatrix *matrix=[[[NSMatrix alloc]initWithFrame:NSMakeRect(0,0,200,40) mode:NSRadioModeMatrix
        cellClass:NSButtonCell.class numberOfRows:2 numberOfColumns:2]autorelease];matrix.intercellSpacing=NSZeroSize;
    [matrix bind:NSSelectedIndexBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(matrix.selectedRow==1 && matrix.selectedColumn==0);
    owner.level=1;CHECK(matrix.selectedRow==0 && matrix.selectedColumn==1);
    [matrix selectCellAtRow:1 column:1];CHECK(owner.level==3);
    NSCell *selected=matrix.selectedCell;
    [matrix insertColumn:0];CHECK(matrix.selectedCell==selected && matrix.selectedColumn==2 && owner.level==5);
    [matrix removeColumn:0];CHECK(matrix.selectedCell==selected && owner.level==3);
    [matrix removeRow:0];CHECK(matrix.selectedRow==0 && matrix.selectedColumn==1 && owner.level==1);
    matrix.allowsEmptySelection=YES;[matrix deselectAllCells];CHECK(!matrix.selectedCell && owner.level==-1);
    owner.level=0;CHECK(matrix.selectedRow==0 && matrix.selectedColumn==0);
    NSPoint point=[matrix convertPoint:NSMakePoint(150,5) toView:nil];
    for (NSNumber *type in @[@(NSEventTypeLeftMouseDown),@(NSEventTypeLeftMouseUp)]) {
        NSEvent *event=[NSEvent mouseEventWithType:type.integerValue location:point modifierFlags:0 timestamp:1
            windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];
        if (event.type==NSEventTypeLeftMouseDown) [matrix mouseDown:event];else [matrix mouseUp:event];
    }
    CHECK(matrix.selectedColumn==1 && owner.level==1);
    [matrix unbind:NSSelectedIndexBinding];owner.level=7;CHECK(matrix.selectedColumn==1);
    [matrix selectCellAtRow:0 column:0];CHECK(owner.level==7);
}
static void matrixTagBinding(void) {
    BindingOwner *owner = [[[BindingOwner alloc] init] autorelease];
    NSMatrix *matrix = [[[NSMatrix alloc] initWithFrame:NSMakeRect(0, 0, 120, 40)
        mode:NSRadioModeMatrix cellClass:NSButtonCell.class numberOfRows:1 numberOfColumns:3] autorelease];
    [matrix cellAtRow:0 column:0].tag = 10;
    [matrix cellAtRow:0 column:1].tag = 42;
    [matrix cellAtRow:0 column:2].tag = -5;
    owner.level = 42;
    CHECK([matrix.exposedBindings containsObject:NSSelectedTagBinding]);
    [matrix bind:NSSelectedTagBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(matrix.selectedTag == 42 && matrix.selectedColumn == 1);
    owner.level = -5;
    CHECK(matrix.selectedTag == -5 && matrix.selectedColumn == 2);
    CHECK([matrix selectCellWithTag:10] && owner.level == 10);
    owner.level = 19;
    CHECK(matrix.selectedTag == 10 && owner.level == 19);
    [matrix deselectAllCells];
    CHECK(matrix.selectedTag == 10);
    matrix.allowsEmptySelection = YES;
    [matrix deselectAllCells];
    CHECK(!matrix.selectedCell && owner.level == -1);
    [matrix unbind:NSSelectedTagBinding];
    CHECK([matrix selectCellWithTag:42] && owner.level == -1);
}
static void segmentedTagBinding(void) {
    BindingOwner *owner = [[[BindingOwner alloc] init] autorelease];
    NSSegmentedControl *control = [[[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 160, 24)] autorelease];
    control.segmentCount = 3;
    [control setTag:42 forSegment:0];
    [control setTag:-5 forSegment:1];
    [control setTag:10 forSegment:2];
    owner.level = -5;
    [control bind:NSSelectedTagBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(control.selectedTag == -5 && control.selectedSegment == 1);
    owner.level = 10;
    CHECK(control.selectedTag == 10 && control.selectedSegment == 2);
    NSSegmentedCell *cell = (NSSegmentedCell *)control.cell;
    [cell setTag:11 forSegment:2];
    CHECK(owner.level == 11);
    [cell setSelected:YES forSegment:0];
    CHECK(owner.level == 42);
    control.selectedSegment = -1;
    CHECK(owner.level == -1 && control.selectedTag == -1);
    [control unbind:NSSelectedTagBinding];
    owner.level = 11;
    [cell bind:NSSelectedTagBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(control.selectedSegment == 2);
    control.segmentCount = 2;
    CHECK(owner.level == -1);
    [cell unbind:NSSelectedTagBinding];
}
static void popupTagBinding(void) {
    BindingOwner *owner=[[[BindingOwner alloc]init]autorelease];owner.level=77;
    NSPopUpButton *popup=[[[NSPopUpButton alloc]initWithFrame:NSMakeRect(0,0,100,24) pullsDown:NO]autorelease];
    [popup addItemsWithTitles:@[@"First",@"Second",@"Third"]];
    [popup itemAtIndex:0].tag=10;[popup itemAtIndex:1].tag=77;[popup itemAtIndex:2].tag=-5;
    [popup bind:NSSelectedTagBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(popup.selectedTag==77 && popup.indexOfSelectedItem==1);
    SelectionChangeCounter *counter=[[[SelectionChangeCounter alloc]init]autorelease];
    [popup addObserver:counter forKeyPath:@"selectedTag" options:0 context:NULL];
    owner.level=-5;CHECK(popup.selectedTag==-5 && counter.changes==1);
    [popup selectItemWithTag:10];CHECK(owner.level==10 && counter.changes==2);
    [(NSPopUpButtonCell *)popup.cell selectItemWithTag:77];CHECK(owner.level==77 && counter.changes==3);
    [popup selectItemWithTag:77];CHECK(counter.changes==3);
    [popup selectItem:nil];CHECK(popup.selectedTag==-1 && owner.level==-1 && counter.changes==4);
    [popup unbind:NSSelectedTagBinding];owner.level=7;CHECK(popup.selectedTag==-1);
    [popup selectItemWithTag:10];CHECK(owner.level==7 && counter.changes==5);
    [popup removeObserver:counter forKeyPath:@"selectedTag" context:NULL];
    NSPopUpButtonCell *cell=[[[NSPopUpButtonCell alloc]initTextCell:@"First" pullsDown:NO]autorelease];
    [cell addItemWithTitle:@"Second"];[cell itemAtIndex:0].tag=10;[cell itemAtIndex:1].tag=77;
    owner.level=77;[cell bind:NSSelectedTagBinding toObject:owner withKeyPath:@"level" options:nil];
    CHECK(cell.selectedTag==77);owner.level=10;CHECK(cell.selectedTag==10);
    [cell selectItemWithTag:77];CHECK(owner.level==77);[cell selectItem:nil];CHECK(owner.level==-1 && cell.selectedTag==-1);
    [cell unbind:NSSelectedTagBinding];
}
int main(int argc,char **argv){@try{@autoreleasepool{
    [NSApplication sharedApplication];
    multipleBooleanBindings();
    matrixIndexBinding();
    matrixTagBinding();
    segmentedTagBinding();
    popupTagBinding();
    if(argc==3){originalOpen([NSString stringWithUTF8String:argv[1]],[NSString stringWithUTF8String:argv[2]]);puts("nib-bindings-original-open:whole unchanged archive outlets numeric bindings and formatters");return 0;}
    BindingOwner *owner=[[[BindingOwner alloc] init] autorelease];owner.level=12.5;
    NSNib *nib=[[[NSNib alloc] initWithNibData:fixture() bundle:nil] autorelease];NSArray *top=nil;
    CHECK([nib instantiateWithOwner:owner topLevelObjects:&top] && top.count==1 && owner.awakeReady);
    CHECK(owner.stepper.doubleValue==12.5 && owner.field.doubleValue==12.5 && owner.check.enabled);
    CHECK([owner.field infoForBinding:NSValueBinding][NSOptionsKey][NSContinuouslyUpdatesValueBindingOption]);
    owner.level=19.5;CHECK(owner.field.doubleValue==19.5 && owner.stepper.doubleValue==19.5);
    owner.stepper.doubleValue=23.25;CHECK(owner.level==23.25 && owner.field.doubleValue==23.25);
    owner.blocked=YES;CHECK(!owner.check.enabled);owner.blocked=NO;CHECK(owner.check.enabled);
    NSWindow *window=top[0];window.releasedWhenClosed=NO;CHECK([window makeFirstResponder:owner.field]);
    NSTextView *editor=(NSTextView *)owner.field.currentEditor;CHECK(editor);
    [editor selectAll:nil];[editor insertText:@"37.25"];
    CHECK(window.firstResponder==editor && owner.level==37.25 && owner.stepper.doubleValue==37.25);
    [editor selectAll:nil];[editor insertText:@"61"];
    CHECK(owner.level==37.25 && owner.field.doubleValue==37.25);CHECK([owner.field abortEditing]);
    [owner.field unbind:NSValueBinding];CHECK([window makeFirstResponder:owner.field]);editor=(NSTextView *)owner.field.currentEditor;
    [editor selectAll:nil];[editor insertText:@"25.5"];CHECK(owner.level==37.25);
    CHECK([window makeFirstResponder:nil]);CHECK(owner.field.doubleValue==25.5 && owner.level==37.25);
    owner.level=8.5;CHECK(owner.stepper.doubleValue==8.5 && owner.field.doubleValue==25.5);
    [owner.stepper unbind:NSValueBinding];[owner.check unbind:NSEnabledBinding];[window close];
}}@catch(NSException *error){fprintf(stderr,"nib-binding-probe:%s %s\n",error.name.UTF8String,error.reason.UTF8String);return 1;}
puts("nib-bindings:archived connectors owner initial two-way transform continuous formatter validation unbind");return 0;}
