/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface AttributeView : NSView
@property NSInteger clicks;
@end
@interface FlippedNibDocument : NSView
@end
@implementation FlippedNibDocument
- (BOOL)isFlipped { return YES; }
@end
@interface NibWindow : NSWindow
@property(retain) NSView *categoryLabel;
@property BOOL outletReadyWhenAwoken;
@end
@implementation NibWindow
- (void)awakeFromNib { _outletReadyWhenAwoken=_categoryLabel!=nil; }
- (void)dealloc { [_categoryLabel release];[super dealloc]; }
@end
@interface NibTree : NSObject <NSOutlineViewDataSource>
@end
@implementation NibTree
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return !item || [item isEqual:@"root"] ? 1 : 0; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return item ? @"leaf" : @"root"; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return [item isEqual:@"root"]; }
@end
@implementation AttributeView
- (void)clicked:(id)sender { ++_clicks; }
@end
@interface NibLimitWindow : NSWindow
@property BOOL observedAutosave;
@property NSSize minimumWhenRestoring,maximumWhenRestoring;
@end
@implementation NibLimitWindow
- (BOOL)setFrameAutosaveName:(NSString *)name {
    self.observedAutosave=YES;
    self.minimumWhenRestoring=self.contentMinSize;
    self.maximumWhenRestoring=self.contentMaxSize;
    return [super setFrameAutosaveName:name];
}
@end
static id ref(NSUInteger n) { return @{@"CF$UID":@(n)}; }
static id append(NSMutableArray *objects,id object) { id r=ref(objects.count);[objects addObject:object];return r; }
static id type(NSMutableArray *objects,NSString *name) { return append(objects,@{@"$classname":name,@"$classes":@[name,@"NSObject"]}); }
static void checkTextViewArchiveOverrides(void) {
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id textCellType=type(objects,@"NSTextFieldCell"),textType=type(objects,@"NSTextField");
    id cellOff=append(objects,@{@"$class":textCellType,@"NSContents":@"text",
        @"NSCellFlags":@0x04000000U,@"NSCellFlags2":@0x10409200U});
    id cellOn=append(objects,@{@"$class":textCellType,@"NSContents":@"text",
        @"NSCellFlags":@0x04000400U,@"NSCellFlags2":@((NSUInteger)NSLineBreakByClipping<<9)});
    id actualShape=append(objects,@{@"$class":textType,@"NSFrame":@"{{93, 20}, {529, 16}}",
        @"NSCell":cellOff,@"NSDoNotTranslateAutoresizingMask":@NO,
        @"NSControlUsesSingleLineMode":@YES,@"NSControlLineBreakMode":@1});
    id zeroOverrides=append(objects,@{@"$class":textType,@"NSCell":cellOn,
        @"NSControlUsesSingleLineMode":@NO,@"NSControlLineBreakMode":@(NSLineBreakByWordWrapping)});
    id absentOverrides=append(objects,@{@"$class":textType,@"NSCell":append(objects,
        @{@"$class":textCellType,@"NSContents":@"text",@"NSCellFlags":@0x04000000U,@"NSCellFlags2":@0x10409200U})});
    id clipped=append(objects,@{@"$class":textType,@"NSCell":append(objects,
        @{@"$class":textCellType,@"NSContents":@"text",@"NSCellFlags":@0x04000000U}),
        @"NSControlUsesSingleLineMode":@YES,@"NSControlLineBreakMode":@(NSLineBreakByTruncatingTail)});
    id plain=append(objects,@{@"$class":type(objects,@"NSControl"),@"NSCell":append(objects,
        @{@"$class":type(objects,@"NSCell"),@"NSContents":@"plain"}),
        @"NSControlUsesSingleLineMode":@YES,@"NSControlLineBreakMode":@(NSLineBreakByClipping)});
    id top=append(objects,@{@"$class":type(objects,@"NSArray"),@"NS.objects":@[actualShape,zeroOverrides,absentOverrides,clipped,plain]});
    id graph=append(objects,@{@"$class":type(objects,@"NSIBObjectData"),@"NSTopLevelObjects":top});
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSNib *nib=[[[NSNib alloc]initWithNibData:data bundle:nil]autorelease];NSArray *views=nil;
    CHECK([nib instantiateWithOwner:nil topLevelObjects:&views] && views.count==5);
    NSTextField *actual=views[0],*zero=views[1],*absent=views[2],*tail=views[3];
    CHECK(actual.usesSingleLineMode && actual.lineBreakMode==1 && actual.translatesAutoresizingMaskIntoConstraints);
    CHECK(NSEqualRects(actual.frame,NSMakeRect(93,20,529,16)));
    CHECK(!zero.usesSingleLineMode && zero.lineBreakMode==NSLineBreakByWordWrapping);
    CHECK(!absent.usesSingleLineMode && absent.lineBreakMode==1);
    CHECK(tail.usesSingleLineMode && tail.lineBreakMode==NSLineBreakByTruncatingTail);
    CHECK([[(NSControl *)views[4] cell].stringValue isEqual:@"plain"]);
    CHECK(![(NSControl *)views[4] cell].usesSingleLineMode);
}
static void checkWindowArchiveLimits(void) {
    NSString *savedKey=@"NSWindow Frame MineNibLimitFixture";
    [NSUserDefaults.standardUserDefaults setObject:@"400 105 942 1145 0 0 1920 1200" forKey:savedKey];
    NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
    id windowType=type(objects,@"NSWindowTemplate");
    id modern=append(objects,@{@"$class":windowType,@"NSWindowClass":@"NibLimitWindow",
        @"NSWindowRect":@"{{400, 105}, {480, 84}}",
        @"NSWindowStyleMask":@(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable),
        @"NSMinSize":@"{20, 30}",@"NSMaxSize":@"{9000, 9000}",
        @"NSWindowContentMinSize":@"{480, 60}",@"NSWindowContentMaxSize":@"{4068, 150}",
        @"NSFrameAutosaveName":@"MineNibLimitFixture"});
    id legacy=append(objects,@{@"$class":windowType,@"NSWindowRect":@"{{0, 0}, {400, 120}}",
        @"NSWindowStyleMask":@(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable),
        @"NSMinSize":@"{320, 80}",@"NSMaxSize":@"{800, 240}"});
    id missing=append(objects,@{@"$class":windowType,@"NSWindowRect":@"{{0, 0}, {400, 120}}",
        @"NSWindowStyleMask":@(NSWindowStyleMaskTitled|NSWindowStyleMaskResizable)});
    id top=append(objects,@{@"$class":type(objects,@"NSArray"),@"NS.objects":@[modern,legacy,missing]});
    id graph=append(objects,@{@"$class":type(objects,@"NSIBObjectData"),@"NSTopLevelObjects":top});
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
        @"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSNib *nib=[[[NSNib alloc]initWithNibData:data bundle:nil]autorelease];NSArray *windows=nil;
    CHECK([nib instantiateWithOwner:nil topLevelObjects:&windows] && windows.count==3);
    NibLimitWindow *content=windows[0];NSWindow *frame=windows[1],*defaults=windows[2];
    CHECK(content.observedAutosave);
    CHECK(NSEqualSizes(content.minimumWhenRestoring,NSMakeSize(480,60)));
    CHECK(NSEqualSizes(content.maximumWhenRestoring,NSMakeSize(4068,150)));
    CHECK(NSEqualSizes(content.contentMinSize,NSMakeSize(480,60)));
    CHECK(NSEqualSizes(content.contentMaxSize,NSMakeSize(4068,150)));
    CHECK(NSEqualSizes(content.minSize,[content frameRectForContentRect:NSMakeRect(0,0,480,60)].size));
    CHECK(NSEqualSizes(content.maxSize,[content frameRectForContentRect:NSMakeRect(0,0,4068,150)].size));
    CHECK(NSEqualSizes(frame.minSize,NSMakeSize(320,80)) && NSEqualSizes(frame.maxSize,NSMakeSize(800,240)));
    CHECK(NSEqualSizes(frame.contentMinSize,[frame contentRectForFrameRect:NSMakeRect(0,0,320,80)].size));
    CHECK(NSEqualSizes(frame.contentMaxSize,[frame contentRectForFrameRect:NSMakeRect(0,0,800,240)].size));
    CHECK(NSEqualSizes(defaults.contentMinSize,NSZeroSize) && defaults.contentMaxSize.width>1e10 && defaults.contentMaxSize.height>1e10);
    for(NSWindow *window in windows){window.releasedWhenClosed=NO;[window close];}
    [NSUserDefaults.standardUserDefaults removeObjectForKey:savedKey];
}
int main(void) {
    @autoreleasepool {
        checkWindowArchiveLimits();
        checkTextViewArchiveOverrides();
        NSMutableArray *objects=[NSMutableArray arrayWithObject:@"$null"];
        id viewType=type(objects,@"NSView"),constraintType=type(objects,@"NSLayoutConstraint"),arrayType=type(objects,@"NSArray"),rootType=type(objects,@"NSIBObjectData");
        id attributeViewType=type(objects,@"AttributeView");
        NSMutableDictionary *parent=[@{@"$class":attributeViewType,@"NSFrame":@"{{0, 0}, {64, 32}}"} mutableCopy];
        id rootView=append(objects,parent);
        id child=append(objects,@{@"$class":viewType,@"NSFrame":@"{{0, 0}, {10, 10}}",@"NSDoNotTranslateAutoresizingMask":@YES});
        parent[@"NSSubviews"]=append(objects,@{@"$class":arrayType,@"NS.objects":@[child]});
        NSMutableArray *constraints=[NSMutableArray array];
        for(NSNumber *attribute in @[@(NSLayoutAttributeLeft),@(NSLayoutAttributeBottom)])
            [constraints addObject:append(objects,@{@"$class":constraintType,@"NSFirstItem":child,@"NSSecondItem":rootView,
                @"NSFirstAttribute":attribute,@"NSSecondAttribute":attribute,@"NSConstant":attribute.integerValue==NSLayoutAttributeLeft ? @4 : @-3})];
        [constraints addObject:append(objects,@{@"$class":constraintType,@"NSFirstItem":child,@"NSSecondItem":rootView,
            @"NSFirstAttributeV2":@(NSLayoutAttributeWidth),@"NSSecondAttributeV2":@(NSLayoutAttributeWidth),
            @"NSFirstAttribute":@(NSLayoutAttributeHeight),@"NSSecondAttribute":@(NSLayoutAttributeHeight),
            @"NSMultiplier":@.5,@"NSConstantV2":@2,@"NSConstant":@400,@"NSPriority":@750,@"NSIdentifier":@"half-width"})];
        [constraints addObject:append(objects,@{@"$class":constraintType,@"NSFirstItem":child,@"NSFirstAttribute":@(NSLayoutAttributeHeight),@"NSConstant":@8})];
        parent[@"NSViewConstraints"]=append(objects,@{@"$class":arrayType,@"NS.objects":constraints});
        id source=append(objects,@{@"$class":type(objects,@"NSCustomObject"),@"NSClassName":@"NibTree"});
        id colorType=type(objects,@"NSColor");
        id rgb=append(objects,@{@"$class":colorType,@"NSColorSpace":@1,@"NSRGB":[@"0.25 0.5 0.75 0.5" dataUsingEncoding:NSASCIIStringEncoding]});
        id named=append(objects,@{@"$class":colorType,@"NSColorSpace":@6,@"NSCatalogName":@"MineFixtureColors",@"NSColorName":@"unavailableColor",@"NSColor":rgb});
        id gray=append(objects,@{@"$class":colorType,@"NSColorSpace":@3,@"NSWhite":[@"0.25 0.75" dataUsingEncoding:NSASCIIStringEncoding]});
        NSMutableDictionary *tableRecord=[@{@"$class":type(objects,@"NSOutlineView"),@"NSFrame":@"{{0, 0}, {180, 80}}",
            @"NSRowHeight":@22,@"NSIntercellSpacingWidth":@1,@"NSIntercellSpacingHeight":@3,@"NSDataSource":source,
            @"NSBackgroundColor":named,
            @"NSOutlineViewAutoresizesOutlineColumnKey":@NO,@"NSOutlineViewIndentationPerLevelKey":@12} mutableCopy];
        id tableRef=append(objects,tableRecord);
        id header=append(objects,@{@"$class":type(objects,@"NSTableHeaderCell"),@"NSContents":@"Title"});
        id dataCell=append(objects,@{@"$class":type(objects,@"NSTextFieldCell"),@"NSContents":@"$null"});
        id column=append(objects,@{@"$class":type(objects,@"NSTableColumn"),@"NSIdentifier":@"name",@"NSWidth":@120,
            @"NSMinWidth":@40,@"NSMaxWidth":@200,@"NSIsEditable":@NO,@"NSHeaderCell":header,@"NSDataCell":dataCell,@"NSTableView":tableRef});
        tableRecord[@"NSTableColumns"]=append(objects,@{@"$class":arrayType,@"NS.objects":@[column]});
        id window=append(objects,@{@"$class":type(objects,@"NSWindowTemplate"),@"NSWindowClass":@"NibWindow",@"NSWindowRect":@"{{0, 0}, {64, 32}}",@"NSWindowView":rootView});
        id nullCollaborator=append(objects,@"$null");
        id emptyColumns=append(objects,@{@"$class":arrayType,@"NS.objects":@[]});
        id emptyTable=append(objects,@{@"$class":type(objects,@"NSOutlineView"),@"NSDataSource":nullCollaborator,@"NSDelegate":nullCollaborator,@"NSTableColumns":emptyColumns});
        id leading=append(objects,@{@"$class":viewType,@"NSFrame":@"{{0, 0}, {20, 40}}"});
        id trailing=append(objects,@{@"$class":viewType,@"NSFrame":@"{{21, 0}, {59, 40}}"});
        id panes=append(objects,@{@"$class":arrayType,@"NS.objects":@[leading,trailing]});
        id split=append(objects,@{@"$class":type(objects,@"NSSplitView"),@"NSFrameSize":@"{80, 40}",
            @"NSIsVertical":@YES,@"NSDividerStyle":@2,@"NSSubviews":panes});
        id fontName=append(objects,@".AppleSystemUIFontBold");
        id font=append(objects,@{@"$class":type(objects,@"NSFont"),@"NSName":fontName,@"NSSize":@11});
        id label=append(objects,@{@"$class":type(objects,@"NSTextFieldCell"),@"NSContents":@"Sidebar title",
            @"NSCellFlags":@0x04000040U,@"NSCellFlags2":@0x10400000U,@"NSSupport":font,
            @"NSBackgroundColor":gray,@"NSTextColor":rgb});
        id input=append(objects,@{@"$class":type(objects,@"NSTextFieldCell"),@"NSContents":@"Editable",
            @"NSCellFlags":@0x34e00000U,@"NSCellFlags2":@0x04000400U,@"NSDrawsBackground":@YES});
        id document=append(objects,@{@"$class":type(objects,@"FlippedNibDocument"),@"NSFrameSize":@"{100, 240}"});
        id clipChildren=append(objects,@{@"$class":arrayType,@"NS.objects":@[document]});
        id clip=append(objects,@{@"$class":type(objects,@"NSClipView"),@"NSFrame":@"{{1, 1}, {118, 78}}",
            @"NSSubviews":clipChildren,@"NSDocView":document,@"NScvFlags":@4,@"NSBGColor":rgb});
        id scroller=append(objects,@{@"$class":type(objects,@"NSScroller"),@"NSFrame":@"{{104, 1}, {15, 78}}"});
        id scrollChildren=append(objects,@{@"$class":arrayType,@"NS.objects":@[clip,scroller]});
        id scroll=append(objects,@{@"$class":type(objects,@"NSScrollView"),@"NSFrameSize":@"{120, 80}",
            @"NSContentView":clip,@"NSVScroller":scroller,@"NSsFlags":@0x212,@"NSSubviews":scrollChildren});
        id boxLeaf=append(objects,@{@"$class":viewType,@"NSFrame":@"{{5, 6}, {10, 8}}"});
        id boxLeaves=append(objects,@{@"$class":arrayType,@"NS.objects":@[boxLeaf]});
        id boxContent=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{80, 40}",@"NSSubviews":boxLeaves});
        id boxChildren=append(objects,@{@"$class":arrayType,@"NS.objects":@[boxContent]});
        id boxTitle=append(objects,@{@"$class":type(objects,@"NSTextFieldCell"),@"NSContents":@"Archived box",@"NSSupport":font});
        id box=append(objects,@{@"$class":type(objects,@"NSBox"),@"NSFrameSize":@"{80, 40}",
            @"NSSubviews":boxChildren,@"NSContentView":boxContent,@"NSOffsets":@"{0, 0}",
            @"NSBorderType":@0,@"NSTitlePosition":@0,@"NSBoxType":@0,
            @"NSTransparent":@NO,@"NSFullyTransparent":@YES,@"NSTitleCell":boxTitle});
        id front=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{30, 30}",@"NSReuseIdentifierKey":@"foreground"});
        id back=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{30, 30}",@"NSReuseIdentifierKey":@"background"});
        id ordinaryChildren=append(objects,@{@"$class":arrayType,@"NS.objects":@[back,front]});
        id ordinary=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{40, 40}",@"NSSubviews":ordinaryChildren,@"NSViewIsLayerTreeHost":@NO});
        id customFront=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{30, 30}",@"NSReuseIdentifierKey":@"foreground"});
        id customBack=append(objects,@{@"$class":viewType,@"NSFrameSize":@"{30, 30}",@"NSReuseIdentifierKey":@"background"});
        id customChildren=append(objects,@{@"$class":arrayType,@"NS.objects":@[customFront,customBack]});
        id custom=append(objects,@{@"$class":type(objects,@"NSCustomView"),@"NSClassName":@"NSView",
            @"NSFrameSize":@"{40, 40}",@"NSSubviews":customChildren,@"NSViewIsLayerTreeHost":@NO});
        id top=append(objects,@{@"$class":arrayType,@"NS.objects":@[rootView,tableRef,source,gray,window,emptyTable,split,label,input,scroll,box,ordinary,custom]});
        id paths=append(objects,@{@"$class":arrayType,@"NS.objects":@[@"autoresizesSubviews"]});
        id values=append(objects,@{@"$class":arrayType,@"NS.objects":@[@NO]});
        id attributes=append(objects,@{@"$class":type(objects,@"NSIBUserDefinedRuntimeAttributesConnector"),@"NSObject":rootView,@"NSKeyPaths":paths,@"NSValues":values});
        id application=append(objects,@{@"$class":type(objects,@"NSCustomObject"),@"NSClassName":@"NSApplication"});
        id action=append(objects,@{@"$class":type(objects,@"NSMenuItem"),@"NSTitle":@"Run",@"NSAction":@"clicked:",@"NSTarget":rootView});
        id menuItems=append(objects,@{@"$class":arrayType,@"NS.objects":@[action]});
        id menu=append(objects,@{@"$class":type(objects,@"NSMenu"),@"NSTitle":@"Dock",@"NSMenuItems":menuItems,@"NSMenuIdentifier":@"PECaptionRoleSelectorMenu"});
        id outlet=append(objects,@{@"$class":type(objects,@"NSNibOutletConnector"),@"NSSource":application,@"NSDestination":menu,@"NSLabel":@"dockMenu"});
        id customOutlet=append(objects,@{@"$class":type(objects,@"NSNibOutletConnector"),@"NSSource":window,@"NSDestination":child,@"NSLabel":@"categoryLabel"});
        id connections=append(objects,@{@"$class":arrayType,@"NS.objects":@[attributes,outlet,customOutlet]});
        id graph=append(objects,@{@"$class":rootType,@"NSTopLevelObjects":top,@"NSConnections":connections});
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,
            @"$objects":objects,@"$top":@{@"IB.objectdata":graph}} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        [parent release];
        [tableRecord release];
        NSNib *nib=[[[NSNib alloc] initWithNibData:data bundle:nil] autorelease];NSArray *views=nil;
        CHECK([nib instantiateWithOwner:nil topLevelObjects:&views] && views.count==13);
        NSView *root=views[0],*leaf=root.subviews[0];CHECK(root.constraints.count==4 && !leaf.translatesAutoresizingMaskIntoConstraints);
        CHECK(!root.autoresizesSubviews);
        CHECK(!root.wantsLayer && !leaf.wantsLayer);
        CHECK([views[11] wantsLayer] && [views[11] layer]);
        CHECK([views[12] wantsLayer] && [views[12] layer]);
        NSMenu *dock=[NSApp valueForKey:@"dockMenu"];CHECK([dock.title isEqual:@"Dock"] && dock.numberOfItems==1);
        CHECK([dock.identifier isEqual:@"PECaptionRoleSelectorMenu"]);
        [dock performActionForItemAtIndex:0];CHECK(((AttributeView *)root).clicks==1);
        [NSApp setValue:nil forKey:@"dockMenu"];
        [root layoutSubtreeIfNeeded];
        if(!NSEqualRects(leaf.frame,NSMakeRect(4,3,34,8)))fprintf(stderr,"nib frame %g %g %g %g\n",leaf.frame.origin.x,leaf.frame.origin.y,leaf.frame.size.width,leaf.frame.size.height);
        CHECK(NSEqualRects(leaf.frame,NSMakeRect(4,3,34,8)));
        NSLayoutConstraint *width=root.constraints[2];
        CHECK(width.active && width.firstItem==leaf && width.secondItem==root && width.priority==750 && [width.identifier isEqual:@"half-width"]);
        [root setFrameSize:NSMakeSize(80,40)];[root layoutSubtreeIfNeeded];CHECK(NSEqualRects(leaf.frame,NSMakeRect(4,3,42,8)));
        NSOutlineView *table=views[1];CHECK(table.dataSource==views[2] && table.numberOfRows==1 && table.numberOfColumns==1);
        NSTableColumn *decoded=table.outlineTableColumn;
        CHECK(decoded.tableView==table && [decoded.identifier isEqual:@"name"] && decoded.width==120 && decoded.minWidth==40 && decoded.maxWidth==200 && !decoded.editable);
        CHECK([decoded.headerCell.stringValue isEqual:@"Title"] && [decoded.dataCell.stringValue isEqual:@"$null"]);
        CHECK(table.rowHeight==22 && NSEqualSizes(table.intercellSpacing,NSMakeSize(1,3)) && !table.headerView);
        CHECK(!table.autoresizesOutlineColumn && table.indentationPerLevel==12);
        [table expandItem:@"root"];CHECK(table.numberOfRows==2 && decoded.width==120);
        CHECK(table.backgroundColor.redComponent==.25 && table.backgroundColor.greenComponent==.5 && table.backgroundColor.blueComponent==.75 && table.backgroundColor.alphaComponent==.5);
        NSColor *decodedGray=views[3];CHECK(decodedGray.redComponent==.25 && decodedGray.greenComponent==.25 && decodedGray.blueComponent==.25 && decodedGray.alphaComponent==.75);
        NibWindow *decodedWindow=views[4];CHECK([decodedWindow isKindOfClass:NibWindow.class] && decodedWindow.categoryLabel==leaf && decodedWindow.outletReadyWhenAwoken && decodedWindow.contentView==root);
        decodedWindow.releasedWhenClosed=NO;[decodedWindow close];
        NSOutlineView *empty=views[5];CHECK(!empty.dataSource && !empty.delegate && !empty.numberOfRows);
        NSSplitView *decodedSplit=views[6];
        CHECK(decodedSplit.isVertical && decodedSplit.dividerStyle==NSSplitViewDividerStyleThin && decodedSplit.dividerThickness==1);
        [decodedSplit layoutSubtreeIfNeeded];
        CHECK(NSEqualRects([decodedSplit.subviews[0] frame],NSMakeRect(0,0,20,40)));
        CHECK(NSEqualRects([decodedSplit.subviews[1] frame],NSMakeRect(21,0,59,40)));
        NSView *constrainedPane=decodedSplit.subviews[1];
        NSView *paneContent=[[[NSView alloc] initWithFrame:constrainedPane.bounds] autorelease];
        paneContent.translatesAutoresizingMaskIntoConstraints=NO;[constrainedPane addSubview:paneContent];
        for(NSNumber *edge in @[@(NSLayoutAttributeLeft),@(NSLayoutAttributeRight),@(NSLayoutAttributeTop),@(NSLayoutAttributeBottom)])
            [constrainedPane addConstraint:[NSLayoutConstraint constraintWithItem:paneContent attribute:edge.integerValue relatedBy:NSLayoutRelationEqual
                toItem:constrainedPane attribute:edge.integerValue multiplier:1 constant:0]];
        [decodedSplit setFrameSize:NSMakeSize(120,50)];[decodedSplit layoutSubtreeIfNeeded];
        CHECK(fabs(NSWidth(paneContent.frame)-NSWidth(constrainedPane.bounds))<1e-7 &&
            fabs(NSHeight(paneContent.frame)-NSHeight(constrainedPane.bounds))<1e-7);
        CHECK(!decodedSplit.needsLayout);
        [decodedSplit setPosition:30 ofDividerAtIndex:0];
        [decodedSplit layoutSubtreeIfNeeded];
        CHECK(NSEqualRects([decodedSplit.subviews[0] frame],NSMakeRect(0,0,30,50)));
        CHECK(NSEqualRects([decodedSplit.subviews[1] frame],NSMakeRect(31,0,89,50)));
        CHECK(NSEqualRects(paneContent.frame,NSMakeRect(0,0,89,50)));
        NSTextFieldCell *decodedLabel=views[7],*decodedInput=views[8];
        CHECK([decodedLabel.stringValue isEqual:@"Sidebar title"] && decodedLabel.enabled && !decodedLabel.editable && !decodedLabel.selectable);
        CHECK(!decodedLabel.bezeled && !decodedLabel.bordered && !decodedLabel.drawsBackground);
        CHECK(decodedLabel.font.pointSize==11 && decodedLabel.font.ascender>0);
        CHECK(([NSFontManager.sharedFontManager traitsOfFont:decodedLabel.font]&NSBoldFontMask)!=0);
        CHECK(decodedLabel.textColor.redComponent==.25 && decodedLabel.backgroundColor.alphaComponent==.75);
        CHECK(NSEqualRects([decodedLabel drawingRectForBounds:NSMakeRect(0,0,233,14)],NSMakeRect(2,0,229,14)));
        // A border and a bezel are mutually exclusive. The decoder selects the
        // border when an archive supplies both flags.
        CHECK(!decodedInput.enabled && decodedInput.editable && decodedInput.selectable &&
              !decodedInput.bezeled && decodedInput.bordered && decodedInput.drawsBackground);
        CHECK(decodedInput.alignment==NSTextAlignmentRight && decodedInput.lineBreakMode==NSLineBreakByClipping);
        NSScrollView *decodedScroll=views[9];NSView *decodedDocument=decodedScroll.documentView;
        CHECK([decodedDocument isKindOfClass:FlippedNibDocument.class] && decodedScroll.contentView.flipped);
        CHECK(decodedScroll.contentView.subviews.count==1 && decodedDocument.superview==decodedScroll.contentView && decodedScroll.subviews.count==2);
        CHECK(decodedScroll.borderType==NSBezelBorder && decodedScroll.hasVerticalScroller && !decodedScroll.hasHorizontalScroller && decodedScroll.autohidesScrollers);
        CHECK(decodedScroll.contentView.drawsBackground && decodedScroll.backgroundColor.redComponent==.25 && !decodedScroll.verticalScroller.hidden);
        // Native NSScrollView and the archived document are both flipped.
        CHECK([decodedDocument convertPoint:NSZeroPoint toView:decodedScroll].y==NSMinY(decodedScroll.contentView.frame));
        [decodedScroll.contentView scrollToPoint:NSMakePoint(0,50)];
        CHECK(decodedScroll.documentVisibleRect.origin.y==50 && decodedScroll.verticalScroller.doubleValue>0);
        [decodedDocument setFrameSize:NSMakeSize(100,20)];
        CHECK(decodedScroll.verticalScroller.hidden && decodedScroll.contentView.bounds.origin.y==0);
        NSBox *decodedBox=views[10];
        CHECK(decodedBox.transparent && decodedBox.borderType==NSNoBorder && decodedBox.titlePosition==NSNoTitle);
        CHECK([decodedBox.title isEqual:@"Archived box"] && decodedBox.titleFont.pointSize==11);
        CHECK(decodedBox.subviews.count==1 && decodedBox.contentView==decodedBox.subviews[0]);
        CHECK(decodedBox.contentView.subviews.count==1 &&
              NSEqualRects([decodedBox.contentView.subviews[0] frame],NSMakeRect(5,6,10,8)));
        [decodedBox layoutSubtreeIfNeeded];
        CHECK(NSEqualRects(decodedBox.contentView.frame,NSMakeRect(0,0,80,40)));
        [decodedBox setFrameSize:NSMakeSize(120,60)];[decodedBox layoutSubtreeIfNeeded];
        CHECK(NSEqualRects(decodedBox.contentView.frame,NSMakeRect(0,0,120,60)));
        // Keyed NSCustomView placeholders and ordinary views encode opposite
        // child order. Both must paint/hit the foreground above the background;
        // ordinary split-pane ordering above must remain unchanged as well.
        for(NSUInteger i=11;i<13;++i) {
            NSView *ordered=views[i];CHECK(ordered.subviews.count==2);
            CHECK([[ordered.subviews[0] identifier] isEqual:@"background"]);
            CHECK([[ordered.subviews[1] identifier] isEqual:@"foreground"]);
            CHECK([ordered hitTest:NSMakePoint(5,5)]==ordered.subviews[1]);
        }
    }
    puts("nib-layout:archived constraints V2 attributes multiplier priorities ownership and solved frames");return 0;
}
