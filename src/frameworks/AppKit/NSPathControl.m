/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"

@implementation NSPathComponentCell
@synthesize attributedStringValue = _attributedStringValue;
- (void)setAttributedStringValue:(NSAttributedString *)value {
    NSAttributedString *copy=[value copy];[_attributedStringValue release];_attributedStringValue=copy;
    if (value) [super setStringValue:value.string];
}
- (void)setStringValue:(NSString *)string {
    [_attributedStringValue release];_attributedStringValue=nil;
    [super setStringValue:string];
}
- (id)copyWithZone:(NSZone *)zone {
    NSPathComponentCell *copy=[super copyWithZone:zone];
    copy.URL=self.URL;copy.attributedStringValue=self.attributedStringValue;
    return copy;
}
- (void)dealloc { [_URL release];[_attributedStringValue release];[super dealloc]; }
@end

@implementation NSPathControlItem
- (NSString *)title { return _attributedTitle.string ?: @""; }
- (void)setTitle:(NSString *)title {
    self.attributedTitle=[[[NSAttributedString alloc]initWithString:title ?: @""]autorelease];
}
- (void)dealloc { [_URL release];[_attributedTitle release];[_image release];[super dealloc]; }
@end

@interface NSPathCell (MinePathLayout)
- (void)mineSetClickedComponent:(NSPathComponentCell *)cell;
@end
@implementation NSPathCell {
    NSArray<NSPathComponentCell *> *_pathComponentCells;
    NSPathComponentCell *_clicked;
    __weak id _delegate;
}
+ (Class)pathComponentCellClass { return NSPathComponentCell.class; }
- (instancetype)init {
    if ((self=[super init])) { self.editable=YES;_backgroundColor=[NSColor.controlBackgroundColor retain]; }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        _pathStyle=[coder decodeIntegerForKey:@"NSPathStyle"];
        self.backgroundColor=[coder decodeObjectForKey:@"NSBackgroundColor"] ?: NSColor.controlBackgroundColor;
        self.allowedTypes=[coder decodeObjectForKey:@"NSAllowedTypes"];
        self.placeholderString=[coder decodeObjectForKey:@"NSPlaceholderString"];
        id url=[coder decodeObjectForKey:@"NSURL"] ?: [super objectValue];
        if ([url isKindOfClass:NSURL.class]) self.URL=url;
    }
    return self;
}
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)delegate { _delegate=delegate; }
- (NSArray *)pathComponentCells { return _pathComponentCells ?: @[]; }
- (void)setPathComponentCells:(NSArray *)cells {
    for (id cell in cells) if (![cell isKindOfClass:NSPathComponentCell.class])
        mineRaise(NSInvalidArgumentException,@"A path component cell is required");
    NSArray *copy=[cells copy];[_pathComponentCells release];_pathComponentCells=copy;
    [self mineSetClickedComponent:nil];
    [self.controlView setNeedsDisplay:YES];
}
- (NSURL *)URL {
    id value=[super objectValue];
    return [value isKindOfClass:NSURL.class] ? value : nil;
}
- (void)setURL:(NSURL *)url {
    if (url && ![url isKindOfClass:NSURL.class]) mineRaise(NSInvalidArgumentException,@"A path URL is required");
    [super setObjectValue:url];
    NSMutableArray *cells=[NSMutableArray array];
    NSURL *current=url;
    while (current && cells.count<1024) {
        NSString *name=current.lastPathComponent;
        if (!name.length || [name isEqual:@"/"]) name=current.isFileURL ? @"/" : (current.host ?: current.absoluteString);
        NSPathComponentCell *cell=[[[self.class.pathComponentCellClass alloc]initTextCell:name]autorelease];
        cell.URL=current;
        if (current.isFileURL) cell.image=[NSWorkspace.sharedWorkspace iconForFile:current.path];
        [cells insertObject:cell atIndex:0];
        NSURL *parent=current.URLByDeletingLastPathComponent;
        if ([current isEqual:parent] || !current.path.length || [current.path isEqual:@"/"]) break;
        current=parent;
    }
    self.pathComponentCells=cells;
}
- (void)setObjectValue:(id)value {
    if (!value || [value isKindOfClass:NSURL.class]) self.URL=value;
    else if ([value isKindOfClass:NSString.class]) self.URL=[NSURL fileURLWithPath:value];
    else mineRaise(NSInvalidArgumentException,@"A path string or URL is required");
}
- (NSPathComponentCell *)clickedPathComponentCell { return _clicked; }
- (void)mineSetClickedComponent:(NSPathComponentCell *)cell {
    [cell retain];[_clicked release];_clicked=cell;
}
- (NSDictionary *)mineLabelAttributes {
    return @{NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.controlTextColor};
}
- (CGFloat)mineWidthOfCell:(NSPathComponentCell *)cell {
    return fmax(24,(cell.attributedStringValue ? cell.attributedStringValue.size.width : [cell.stringValue sizeWithAttributes:self.mineLabelAttributes].width)+
        (cell.image ? 21 : 5)+14);
}
- (NSRect)rectOfPathComponentCell:(NSPathComponentCell *)cell withFrame:(NSRect)frame inView:(NSView *)view {
    NSUInteger count=_pathComponentCells.count;
    if (!count || [_pathComponentCells indexOfObjectIdenticalTo:cell]==NSNotFound) return NSZeroRect;
    if (_pathStyle==NSPathStylePopUp) return cell==_pathComponentCells.lastObject ? frame : NSZeroRect;
    CGFloat width=0;
    for (NSPathComponentCell *item in _pathComponentCells) width+=[self mineWidthOfCell:item];
    CGFloat scale=fmin(1,frame.size.width/fmax(1,width)),x=NSMinX(frame);
    for (NSPathComponentCell *item in _pathComponentCells) {
        CGFloat span=scale*[self mineWidthOfCell:item];
        if (item==cell) return NSMakeRect(x,NSMinY(frame),span,NSHeight(frame));
        x+=span;
    }
    return NSZeroRect;
}
- (NSPathComponentCell *)pathComponentCellAtPoint:(NSPoint)point withFrame:(NSRect)frame inView:(NSView *)view {
    for (NSPathComponentCell *cell in _pathComponentCells)
        if (NSPointInRect(point,[self rectOfPathComponentCell:cell withFrame:frame inView:view])) return cell;
    return nil;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (self.backgroundColor) { [self.backgroundColor setFill];NSRectFillUsingOperation(frame,NSCompositeSourceOver); }
    NSDictionary *attributes=self.mineLabelAttributes;
    if (!_pathComponentCells.count) {
        if (self.placeholderAttributedString) [self.placeholderAttributedString drawInRect:NSInsetRect(frame,3,1)];
        else [self.placeholderString drawInRect:NSInsetRect(frame,3,1) withAttributes:attributes];
        return;
    }
    for (NSPathComponentCell *cell in _pathComponentCells) {
        NSRect box=[self rectOfPathComponentCell:cell withFrame:frame inView:view];
        if (NSIsEmptyRect(box)) continue;
        [NSGraphicsContext saveGraphicsState];
        @try {
            NSRectClip(box);
            CGFloat side=fmin(16,box.size.height),x=NSMinX(box)+3;
            if (cell.image && box.size.width>20) {
                [cell.image drawInRect:NSMakeRect(x,NSMidY(box)-side/2,side,side)];x+=side+3;
            }
            NSRect text=NSMakeRect(x,NSMidY(box)-7,fmax(0,NSMaxX(box)-x-12),14);
            if (cell.attributedStringValue) [cell.attributedStringValue drawInRect:text];
            else [cell.stringValue drawInRect:text withAttributes:attributes];
            if (cell!=_pathComponentCells.lastObject || _pathStyle==NSPathStylePopUp) {
                NSBezierPath *arrow=[NSBezierPath bezierPath];
                CGFloat edge=NSMaxX(box)-7,center=NSMidY(box);
                if (_pathStyle==NSPathStylePopUp) {
                    [arrow moveToPoint:NSMakePoint(edge-3,center+2)];[arrow lineToPoint:NSMakePoint(edge,center-1)];
                    [arrow lineToPoint:NSMakePoint(edge+3,center+2)];
                } else {
                    [arrow moveToPoint:NSMakePoint(edge-2,center-3)];[arrow lineToPoint:NSMakePoint(edge+1,center)];
                    [arrow lineToPoint:NSMakePoint(edge-2,center+3)];
                }
                [NSColor.secondaryLabelColor setStroke];[arrow stroke];
            }
        } @finally { [NSGraphicsContext restoreGraphicsState]; }
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSPathCell *copy=[super copyWithZone:zone];
    copy.pathStyle=self.pathStyle;copy.pathComponentCells=self.pathComponentCells;copy.allowedTypes=self.allowedTypes;
    copy.backgroundColor=self.backgroundColor;copy.placeholderString=self.placeholderString;
    copy.placeholderAttributedString=self.placeholderAttributedString;copy.doubleAction=self.doubleAction;
    return copy;
}
- (void)dealloc {
    [_pathComponentCells release];[_clicked release];[_allowedTypes release];[_backgroundColor release];
    [_placeholderString release];[_placeholderAttributedString release];[super dealloc];
}
@end

@interface NSObject (MinePathControlDelegate)
- (void)pathControl:(NSPathControl *)control willPopUpMenu:(NSMenu *)menu;
- (void)pathControl:(NSPathControl *)control willDisplayOpenPanel:(NSOpenPanel *)panel;
@end
@implementation NSPathControl {
    NSUInteger _localDragMask,_remoteDragMask;
}
+ (Class)cellClass { return NSPathCell.class; }
- (NSPathCell *)minePathCell { return (NSPathCell *)self.cell; }
#define MINE_PATH_COVER(type,getter,setter) \
    - (type)getter { return [self.minePathCell getter]; } \
    - (void)setter:(type)value { [self.minePathCell setter:value];self.needsDisplay=YES; }
MINE_PATH_COVER(NSURL *,URL,setURL)
MINE_PATH_COVER(NSArray *,pathComponentCells,setPathComponentCells)
MINE_PATH_COVER(NSPathStyle,pathStyle,setPathStyle)
MINE_PATH_COVER(NSArray *,allowedTypes,setAllowedTypes)
MINE_PATH_COVER(id,delegate,setDelegate)
MINE_PATH_COVER(SEL,doubleAction,setDoubleAction)
MINE_PATH_COVER(NSColor *,backgroundColor,setBackgroundColor)
MINE_PATH_COVER(NSString *,placeholderString,setPlaceholderString)
MINE_PATH_COVER(NSAttributedString *,placeholderAttributedString,setPlaceholderAttributedString)
#undef MINE_PATH_COVER
- (BOOL)isEditable { return self.minePathCell.editable; }
- (void)setEditable:(BOOL)value {
    self.minePathCell.editable=value;
    if (value) [self registerForDraggedTypes:@[NSPasteboardTypeFileURL,NSPasteboardTypeURL,NSFilenamesPboardType]];
    else [self unregisterDraggedTypes];
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) self.editable=YES;
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) self.editable=self.minePathCell.editable;
    return self;
}
- (NSPathComponentCell *)clickedPathComponentCell { return self.minePathCell.clickedPathComponentCell; }
- (NSPathControlItem *)mineItemForCell:(NSPathComponentCell *)cell {
    if (!cell) return nil;
    NSPathControlItem *item=[[[NSPathControlItem alloc]init]autorelease];
    item.URL=cell.URL;item.image=cell.image;item.title=cell.stringValue;
    if (cell.attributedStringValue) item.attributedTitle=cell.attributedStringValue;
    return item;
}
- (NSArray *)pathItems {
    NSMutableArray *items=[NSMutableArray array];
    for (NSPathComponentCell *cell in self.pathComponentCells) [items addObject:[self mineItemForCell:cell]];
    return [[items copy]autorelease];
}
- (void)setPathItems:(NSArray *)items {
    NSMutableArray *cells=[NSMutableArray arrayWithCapacity:items.count];
    Class componentClass=[[self.minePathCell class] pathComponentCellClass];
    for (NSPathControlItem *item in items) {
        NSPathComponentCell *cell=[[[componentClass alloc]initTextCell:item.title]autorelease];
        cell.URL=item.URL;cell.image=item.image;cell.attributedStringValue=item.attributedTitle;
        [cells addObject:cell];
    }
    self.pathComponentCells=cells;
}
- (NSPathControlItem *)clickedPathItem { return [self mineItemForCell:self.clickedPathComponentCell]; }
- (void)mineInvokeComponent:(NSPathComponentCell *)component action:(SEL)action {
    if (!component || !action) return;
    [self.minePathCell mineSetClickedComponent:component];
    @try { [self sendAction:action to:self.target]; }
    @finally { [self.minePathCell mineSetClickedComponent:nil]; }
}
- (void)mineSelectPathMenuItem:(NSMenuItem *)item {
    [self mineInvokeComponent:item.representedObject action:self.action];
}
- (void)mineChoosePath:(id)sender {
    NSOpenPanel *panel=[NSOpenPanel openPanel];panel.canChooseFiles=YES;panel.canChooseDirectories=YES;
    panel.allowedFileTypes=self.allowedTypes;panel.directoryURL=self.URL.URLByDeletingLastPathComponent;
    if ([self.delegate respondsToSelector:@selector(pathControl:willDisplayOpenPanel:)])
        [self.delegate pathControl:self willDisplayOpenPanel:panel];
    if ([panel runModal]==NSModalResponseOK && panel.URL) {
        self.URL=panel.URL;[self mineInvokeComponent:self.pathComponentCells.lastObject action:self.action];
    }
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    if (!self.enabled) return;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    if (self.pathStyle==NSPathStylePopUp) {
        NSMenu *menu=self.menu ?: [[[NSMenu alloc]initWithTitle:@""]autorelease];
        if (!self.menu) {
            for (NSPathComponentCell *cell in [self.pathComponentCells reverseObjectEnumerator]) {
                NSMenuItem *item=[menu addItemWithTitle:cell.stringValue action:@selector(mineSelectPathMenuItem:) keyEquivalent:@""];
                item.target=self;item.representedObject=cell;item.image=cell.image;
            }
            if (self.isEditable) [menu addItemWithTitle:@"Choose…" action:@selector(mineChoosePath:) keyEquivalent:@""].target=self;
        }
        if ([self.delegate respondsToSelector:@selector(pathControl:willPopUpMenu:)])
            [self.delegate pathControl:self willPopUpMenu:menu];
        [menu popUpMenuPositioningItem:nil atLocation:point inView:self];
    } else {
        NSPathComponentCell *component=[self.minePathCell pathComponentCellAtPoint:point withFrame:self.bounds inView:self];
        [self mineInvokeComponent:component action:event.clickCount>1 && self.doubleAction ? self.doubleAction : self.action];
    }
}
- (void)setDraggingSourceOperationMask:(NSUInteger)mask forLocal:(BOOL)local {
    if (local) _localDragMask=mask;else _remoteDragMask=mask;
}
- (NSURL *)mineDraggedURL:(id<NSDraggingInfo>)info {
    NSURL *url=[[info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:nil] firstObject];
    if (!url) {
        NSString *path=[[info.draggingPasteboard propertyListForType:NSFilenamesPboardType] firstObject];
        if ([path isKindOfClass:NSString.class]) url=[NSURL fileURLWithPath:path];
    }
    if (self.allowedTypes.count && ![self.allowedTypes containsObject:url.pathExtension.lowercaseString]) return nil;
    return url;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    return self.isEditable && [self mineDraggedURL:info] ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    NSURL *url=self.isEditable ? [self mineDraggedURL:info] : nil;
    if (!url) return NO;
    self.URL=url;[self mineInvokeComponent:self.pathComponentCells.lastObject action:self.action];return YES;
}
- (NSSize)intrinsicContentSize { return NSMakeSize(90,22); }
@end
