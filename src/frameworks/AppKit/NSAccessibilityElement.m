/* SPDX-License-Identifier: MIT -- real provider metadata and legacy tree traversal.
 * Desktop notification transport and external client action dispatch are separate capabilities.
 */
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <dispatch/dispatch.h>
extern id mineAccessibilityResolvedValue(id element,NSString *attribute);
NSRect NSAccessibilityFrameInView(NSView *parentView, NSRect frame) {
    NSRect windowFrame = [parentView convertRect:frame toView:nil];
    return parentView.window ? [parentView.window convertRectToScreen:windowFrame] : windowFrame;
}
NSPoint NSAccessibilityPointInView(NSView *parentView, NSPoint point) {
    return NSAccessibilityFrameInView(parentView, (NSRect){point, NSZeroSize}).origin;
}
void NSAccessibilityRaiseBadArgumentException(id element,NSString *attribute,id value) {
    NSDictionary *details=@{@"AXElement":element ?: NSNull.null,@"AXAttribute":attribute ?: NSNull.null,
                             @"AXValue":value ?: NSNull.null};
    @throw [NSException exceptionWithName:NSInvalidArgumentException
        reason:[NSString stringWithFormat:@"Invalid value %@ for accessibility attribute %@ on %@",value,attribute,element]
        userInfo:details];
}
@interface NSObject (MineAccessibilityModernProvider)
- (id)accessibilityParent;
- (NSArray *)accessibilityChildren;
- (NSRect)accessibilityFrame;
- (BOOL)isAccessibilityElement;
@end
static BOOL ignored(id element) {
    if([element respondsToSelector:@selector(isAccessibilityElement)])return ![element isAccessibilityElement];
    if([element respondsToSelector:@selector(accessibilityIsIgnored)])return [(id<NSAccessibility>)element accessibilityIsIgnored];
    return NO;
}
static id parentOf(id element) {
    id parent=mineAccessibilityResolvedValue(element,@"AXParent");
    if(!parent && [element respondsToSelector:@selector(accessibilityParent)])parent=[element accessibilityParent];
    if(!parent && [element isKindOfClass:NSView.class])parent=[(NSView*)element superview] ?: [(NSView*)element window];
    return parent;
}
static NSArray *childrenOf(id element) {
    id children=mineAccessibilityResolvedValue(element,@"AXChildren");
    if(!children && [element respondsToSelector:@selector(accessibilityChildren)])children=[element accessibilityChildren];
    return [children isKindOfClass:NSArray.class]?children:nil;
}
static NSNumber *identity(id object){return [NSNumber numberWithUnsignedLongLong:(uintptr_t)object];}
id NSAccessibilityUnignoredAncestor(id element) {
    if(!element||!ignored(element))return element;
    NSMutableSet *seen=[NSMutableSet set];
    while(element) {
        if(!ignored(element))return element;
        NSNumber *key=identity(element);if([seen containsObject:key])return nil;[seen addObject:key];
        element=parentOf(element);
    }
    return nil;
}
static void collect(NSArray *children,NSMutableArray *result,NSMutableSet *path) {
    for(id element in children) {
        NSNumber *key=identity(element);if([path containsObject:key])continue;
        if(!ignored(element)){[result addObject:element];continue;}
        [path addObject:key];collect(childrenOf(element),result,path);[path removeObject:key];
    }
}
NSArray *NSAccessibilityUnignoredChildren(NSArray *children) {
    if(!children)return nil;
    if(![children isKindOfClass:NSArray.class])
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"An accessibility children array is required" userInfo:nil];
    NSMutableArray *result=[NSMutableArray array];collect(children,result,[NSMutableSet set]);return [[result copy]autorelease];
}
id NSAccessibilityUnignoredDescendant(id element) {
    if(!element || !ignored(element))return element;
    NSMutableArray *result=[NSMutableArray array];
    collect(childrenOf(element),result,[NSMutableSet setWithObject:identity(element)]);
    return result.count==1 ? result[0] : nil;
}
NSArray *NSAccessibilityUnignoredChildrenForOnlyChild(id element) {
    return element ? NSAccessibilityUnignoredChildren(@[element]) : nil;
}
static NSString *accessibilityDescription(NSString *value) {
    return value ? [[NSBundle bundleForClass:NSAccessibilityElement.class] localizedStringForKey:value
                                                                      value:value table:@"Accessibility"] : nil;
}
NSString *NSAccessibilityActionDescription(NSAccessibilityActionName action) {
    if (![action isKindOfClass:NSString.class]) return nil;
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names=[@{@"AXPress":@"press", @"AXIncrement":@"increment", @"AXDecrement":@"decrement",
            @"AXConfirm":@"confirm", @"AXCancel":@"cancel", @"AXDelete":@"delete", @"AXPick":@"pick",
            @"AXRaise":@"raise", @"AXShowMenu":@"show menu", @"AXScrollToVisible":@"scroll to visible",
            @"AXShowAlternateUI":@"show alternate UI", @"AXShowDefaultUI":@"show default UI"} retain];
    });
    return accessibilityDescription(names[action]);
}
NSString *NSAccessibilityRoleDescription(NSAccessibilityRole role,NSAccessibilitySubrole subrole) {
    if(![role isKindOfClass:NSString.class])return nil;
    NSString *description=nil;
    if([subrole isEqual:@"AXSecureTextField"])description=@"secure text field";
    else if([subrole isEqual:@"AXOutlineRow"])description=@"row";
    else if([subrole isEqual:NSAccessibilityTimelineSubrole])description=@"timeline";
    else if([role isEqual:NSAccessibilitySheetRole])description=@"sheet";
    else {
        // English is the installed fallback language; normal bundle localization can override it.
        static NSDictionary *roleNames;static dispatch_once_t once;
        dispatch_once(&once,^{
        NSArray *roles=@[@"AXUnknown",@"AXButton",@"AXCheckBox",@"AXRadioButton",@"AXRadioGroup",@"AXColorWell",
            @"AXColumn",@"AXComboBox",@"AXGroup",@"AXImage",@"AXIncrementor",@"AXLevelIndicator",@"AXLink",@"AXList",
            @"AXMenuBar",@"AXMenuItem",@"AXMenu",@"AXOutline",@"AXPopUpButton",@"AXProgressIndicator",@"AXRow",
            @"AXScrollBar",@"AXSlider",@"AXSplitter",@"AXStaticText",@"AXTabGroup",@"AXTable",@"AXTextField",
            @"AXToolbar",@"AXValueIndicator",@"AXWindow",@"AXApplication",@"AXCell",@"AXDisclosureTriangle",
            @"AXGrid",@"AXHandle",@"AXLayoutArea",@"AXLayoutItem",@"AXTextArea"];
        NSArray *descriptions=@[@"unknown",@"button",@"checkbox",@"radio button",@"radio group",@"color well",
            @"column",@"combo box",@"group",@"image",@"stepper",@"level indicator",@"link",@"list",
            @"menu bar",@"menu item",@"menu",@"outline",@"pop up button",@"progress indicator",@"row",
            @"scroll bar",@"slider",@"splitter",@"text",@"tab group",@"table",@"text field",@"toolbar",@"value indicator",@"window",
            @"application",@"cell",@"disclosure triangle",@"grid",@"handle",@"layout area",@"layout item",@"text area"];
        NSMutableDictionary *map=[NSMutableDictionary dictionary];
        for(NSUInteger i=0;i<roles.count;++i)map[[roles objectAtIndex:i]]=[descriptions objectAtIndex:i];
        roleNames=[map copy];
        });
        description=roleNames[role];
    }
    return accessibilityDescription(description);
}
@implementation NSAccessibilityElement {
    NSString *_role,*_subrole,*_title,*_label,*_identifier,*_help;id _value;__weak id _parent;
    NSArray *_children;NSRect _frame;BOOL _relative,_element,_enabled,_focused;
}
- (instancetype)init {if((self=[super init])){_element=YES;_enabled=YES;_children=[NSArray new];}return self;}
+ (instancetype)accessibilityElementWithRole:(NSAccessibilityRole)role frame:(NSRect)frame label:(NSString *)label parent:(id)parent {
    NSAccessibilityElement *element=[[[self alloc]init]autorelease];element.accessibilityRole=role;
    element.accessibilityFrame=frame;element.accessibilityLabel=label;element.accessibilityParent=parent;return element;
}
- (void)dealloc {[_role release];[_subrole release];[_title release];[_label release];[_identifier release];[_help release];[_value release];[_children release];[super dealloc];}
#define COPY_PROPERTY(Name,name,ivar) - (NSString*)name{return ivar;} - (void)set##Name:(NSString*)value{NSString *copy=[value copy];[ivar release];ivar=copy;}
COPY_PROPERTY(AccessibilityRole,accessibilityRole,_role)
COPY_PROPERTY(AccessibilitySubrole,accessibilitySubrole,_subrole)
COPY_PROPERTY(AccessibilityLabel,accessibilityLabel,_label)
COPY_PROPERTY(AccessibilityIdentifier,accessibilityIdentifier,_identifier)
COPY_PROPERTY(AccessibilityHelp,accessibilityHelp,_help)
#undef COPY_PROPERTY
- (NSString*)accessibilityTitle{return _title ?: self.accessibilityLabel;}
- (void)setAccessibilityTitle:(NSString*)value{NSString *copy=[value copy];[_title release];_title=copy;}
- (id)accessibilityValue{return _value;}
- (void)setAccessibilityValue:(id)value{[value retain];[_value release];_value=value;}
- (id)accessibilityParent{return _parent;}
- (void)setAccessibilityParent:(id)value{_parent=value;}
- (NSArray*)accessibilityChildren{return _children;}
- (void)setAccessibilityChildren:(NSArray*)value {
    if(value&&![value isKindOfClass:NSArray.class])@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"An accessibility children array is required" userInfo:nil];
    NSArray *copy=[value copy];[_children release];_children=copy;
}
- (void)accessibilityAddChildElement:(NSAccessibilityElement*)child {
    if(!child||child==self)return;
    NSMutableArray *children=[NSMutableArray arrayWithArray:_children ?: @[]];
    if([children indexOfObjectIdenticalTo:child]==NSNotFound)[children addObject:child];
    self.accessibilityChildren=children;child.accessibilityParent=self;
}
- (NSPoint)parentOrigin {
    id parent=_parent;return [parent respondsToSelector:@selector(accessibilityFrame)]?[parent accessibilityFrame].origin:NSZeroPoint;
}
- (NSRect)accessibilityFrame {
    NSRect frame=_frame;if(_relative){NSPoint p=[self parentOrigin];frame.origin.x+=p.x;frame.origin.y+=p.y;}return frame;
}
- (void)setAccessibilityFrame:(NSRect)frame{_frame=frame;_relative=NO;}
- (NSRect)accessibilityFrameInParentSpace {
    if(_relative)return _frame;NSRect frame=_frame;NSPoint p=[self parentOrigin];frame.origin.x-=p.x;frame.origin.y-=p.y;return frame;
}
- (void)setAccessibilityFrameInParentSpace:(NSRect)frame{_frame=frame;_relative=YES;}
- (BOOL)isAccessibilityElement{return _element;}
- (void)setAccessibilityElement:(BOOL)value{_element=!!value;}
- (BOOL)isAccessibilityEnabled{return _enabled;}
- (void)setAccessibilityEnabled:(BOOL)value{_enabled=!!value;}
- (BOOL)isAccessibilityFocused{return _focused;}
- (void)setAccessibilityFocused:(BOOL)value{_focused=!!value;}
- (NSString*)accessibilityRoleDescription{return NSAccessibilityRoleDescription(self.accessibilityRole ?: @"AXUnknown",self.accessibilitySubrole);}
- (BOOL)accessibilityIsIgnored{return !self.isAccessibilityElement;}
- (BOOL)accessibilityIsAttributeSettable:(NSString*)attribute{return NO;}
- (NSArray*)accessibilityAttributeNames{return @[@"AXRole",@"AXSubrole",@"AXRoleDescription",@"AXTitle",@"AXDescription",@"AXIdentifier",@"AXHelp",@"AXValue",@"AXParent",@"AXChildren",@"AXPosition",@"AXSize",@"AXEnabled",@"AXFocused"];}
- (id)accessibilityAttributeValue:(NSString*)attribute {
    if([attribute isEqual:@"AXRole"])return self.accessibilityRole ?: @"AXUnknown";
    if([attribute isEqual:@"AXSubrole"])return self.accessibilitySubrole;
    if([attribute isEqual:@"AXRoleDescription"])return self.accessibilityRoleDescription;
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXDescription"])return self.accessibilityLabel;
    if([attribute isEqual:@"AXIdentifier"])return self.accessibilityIdentifier;
    if([attribute isEqual:@"AXHelp"])return self.accessibilityHelp;
    if([attribute isEqual:@"AXValue"])return self.accessibilityValue;
    if([attribute isEqual:@"AXParent"])return self.accessibilityParent;
    if([attribute isEqual:@"AXChildren"])return self.accessibilityChildren;
    if([attribute isEqual:@"AXPosition"])return [NSValue valueWithPoint:self.accessibilityFrame.origin];
    if([attribute isEqual:@"AXSize"])return [NSValue valueWithSize:self.accessibilityFrame.size];
    if([attribute isEqual:@"AXEnabled"])return @(self.isAccessibilityEnabled);
    if([attribute isEqual:@"AXFocused"])return @(self.isAccessibilityFocused);
    return nil;
}
@end

// The provider geometry uses the existing view/window conversion chain. These
// getters make virtual children track their actual parent when it moves.
@implementation NSView (MineAccessibilityProviderGeometry)
- (id)accessibilityParent {return self.superview ?: self.window;}
- (NSArray*)accessibilityChildren {return self.subviews;}
- (NSRect)accessibilityFrame {
    NSRect rect=[self convertRect:self.bounds toView:nil];
    return self.window?[self.window convertRectToScreen:rect]:rect;
}
@end
@implementation NSWindow (MineAccessibilityProviderGeometry)
- (id)accessibilityParent { return self.sheetParent; }
- (NSArray *)accessibilityChildren {
    NSArray *content = self.contentView ? @[self.contentView] : @[];
    if (!self.attachedSheet) return content;
    NSMutableArray *children = [NSMutableArray arrayWithArray:content];
    for (NSWindow *sheet in self.sheets)
        if (sheet.visible) [children addObject:sheet];
    return children;
}
- (NSRect)accessibilityFrame {return self.frame;}
@end
