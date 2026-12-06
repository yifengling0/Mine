/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <objc/runtime.h>
static char overrideKey,elementKey,titleKey,parentKey,childrenKey,frameKey,focusedKey,selectedKey,
    titleUIElemKey,linkedElemsKey,placeholderKey,valueDescKey,sharedFocusKey,servesAsTitleKey;
@interface MineWeakAXRef : NSObject {
@public __weak id target;
}
@end
@implementation MineWeakAXRef @end
static id weakAXGet(id obj, const void *key) {
    MineWeakAXRef *box = objc_getAssociatedObject(obj, key);
    return box ? box->target : nil;
}
static void weakAXSet(id obj, const void *key, id value) {
    if (!value) { objc_setAssociatedObject(obj, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }
    MineWeakAXRef *box = [[MineWeakAXRef new] autorelease];
    box->target = value;
    objc_setAssociatedObject(obj, key, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
// Keep an explicit participation value separate from the class's legacy
// default. This lets existing subclasses keep their accessibilityIsIgnored
// implementation until an application supplies the modern property.
static NSNumber *elementOverride(id element) {
    return objc_getAssociatedObject(element,&elementKey);
}
static void setElementOverride(id element,BOOL participates) {
    objc_setAssociatedObject(element,&elementKey,@(!!participates),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void setTitleOverride(id element,NSString *title) {
    objc_setAssociatedObject(element,&titleKey,title,OBJC_ASSOCIATION_COPY_NONATOMIC);
}
static NSWindow *accessibilityDocumentWindow(NSWindow *window) {
    while (window.sheetParent) window = window.sheetParent;
    return window;
}
@implementation NSObject (NSAccessibilityOverrides)
- (BOOL)accessibilitySetOverrideValue:(id)value forAttribute:(NSString *)attribute {
    if(![attribute isKindOfClass:NSString.class] || !attribute.length ||
        ![self respondsToSelector:@selector(accessibilityAttributeValue:)] ||
        ![self respondsToSelector:@selector(accessibilityAttributeNames)])return NO;
    if([self respondsToSelector:@selector(isAccessibilityElement)] ?
       ![(id<NSAccessibility>)self isAccessibilityElement] :
       ([self respondsToSelector:@selector(accessibilityIsIgnored)] && [(id<NSAccessibility>)self accessibilityIsIgnored]))return NO;
    @synchronized(self){
        NSMutableDictionary *values=objc_getAssociatedObject(self,&overrideKey);
        if(!values && value){values=[NSMutableDictionary dictionary];objc_setAssociatedObject(self,&overrideKey,values,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        if(value)values[attribute]=value;else [values removeObjectForKey:attribute];
    }
    return YES;
}
@end
// Native overrides are outside the legacy protocol getters. A platform adapter
// must resolve them before asking the underlying object for its normal value.
id mineAccessibilityResolvedValue(id element,NSString *attribute) {
    id value=nil;
    @synchronized(element){value=[[objc_getAssociatedObject(element,&overrideKey) objectForKey:attribute] retain];}
    if(value)return [value autorelease];
    return [element respondsToSelector:@selector(accessibilityAttributeValue:)] ? [element accessibilityAttributeValue:attribute] : nil;
}
@implementation NSCell (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle {
    NSString *title=objc_getAssociatedObject(self,&titleKey);
    if(title)return title;
    return [self isKindOfClass:NSButtonCell.class] ? [(NSButtonCell *)self title] : self.stringValue;
}
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (id)accessibilityParent { return weakAXGet(self,&parentKey) ?: self.controlView; }
- (void)setAccessibilityParent:(id)parent { weakAXSet(self,&parentKey,parent); }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXValue",@"AXEnabled",@"AXDescription",@"AXParent"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    NSButtonCell *button=[self isKindOfClass:NSButtonCell.class] ? (id)self : nil;
    if([attribute isEqual:@"AXRole"]){
        if(button)return button.buttonType==NSButtonTypeSwitch ? @"AXCheckBox" : button.buttonType==NSButtonTypeRadio ? @"AXRadioButton" : @"AXButton";
        return @"AXUnknown";
    }
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXValue"])return button ? @(button.state) : self.objectValue;
    if([attribute isEqual:@"AXEnabled"])return @(self.enabled);
    if([attribute isEqual:@"AXParent"])return self.accessibilityParent;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : [self isKindOfClass:NSSegmentedCell.class]; }
@end
static char cellHelpKey,cellLabelKey,cellIdentifierKey,cellRoleKey,cellRoleDescKey,cellSubroleKey,cellValueKey,cellEnabledKey,cellCustomActionsKey,cellCustomRotorsKey;
@implementation NSCell (MineAccessibilityExtras)
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&cellHelpKey); }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&cellHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&cellLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&cellLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&cellIdentifierKey); }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&cellIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityRole { return objc_getAssociatedObject(self,&cellRoleKey) ?: [self accessibilityAttributeValue:@"AXRole"]; }
- (void)setAccessibilityRole:(NSString *)value { objc_setAssociatedObject(self,&cellRoleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityRoleDescription { return objc_getAssociatedObject(self,&cellRoleDescKey); }
- (void)setAccessibilityRoleDescription:(NSString *)value { objc_setAssociatedObject(self,&cellRoleDescKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilitySubrole { return objc_getAssociatedObject(self,&cellSubroleKey); }
- (void)setAccessibilitySubrole:(NSString *)value { objc_setAssociatedObject(self,&cellSubroleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (id)accessibilityValue { return objc_getAssociatedObject(self,&cellValueKey) ?: [self accessibilityAttributeValue:@"AXValue"]; }
- (void)setAccessibilityValue:(id)value { objc_setAssociatedObject(self,&cellValueKey,value,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilityEnabled {
    NSNumber *v = objc_getAssociatedObject(self,&cellEnabledKey);
    return v ? v.boolValue : self.enabled;
}
- (void)setAccessibilityEnabled:(BOOL)value { objc_setAssociatedObject(self,&cellEnabledKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilityFocused { return [objc_getAssociatedObject(self,&focusedKey) boolValue]; }
- (void)setAccessibilityFocused:(BOOL)value { objc_setAssociatedObject(self,&focusedKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilitySelected { return [objc_getAssociatedObject(self,&selectedKey) boolValue]; }
- (void)setAccessibilitySelected:(BOOL)value { objc_setAssociatedObject(self,&selectedKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (NSArray *)accessibilityChildren { return objc_getAssociatedObject(self,&childrenKey) ?: @[]; }
- (void)setAccessibilityChildren:(NSArray *)value { objc_setAssociatedObject(self,&childrenKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSRect)accessibilityFrame {
    NSValue *v = objc_getAssociatedObject(self,&frameKey);
    return v ? v.rectValue : (self.controlView ? self.controlView.bounds : NSZeroRect);
}
- (void)setAccessibilityFrame:(NSRect)frame { objc_setAssociatedObject(self,&frameKey,[NSValue valueWithRect:frame],OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (id)accessibilityTitleUIElement { return weakAXGet(self,&titleUIElemKey); }
- (void)setAccessibilityTitleUIElement:(id)value { weakAXSet(self,&titleUIElemKey,value); }
- (NSArray *)accessibilityLinkedUIElements { return objc_getAssociatedObject(self,&linkedElemsKey) ?: @[]; }
- (void)setAccessibilityLinkedUIElements:(NSArray *)value { objc_setAssociatedObject(self,&linkedElemsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityCustomActions { return objc_getAssociatedObject(self,&cellCustomActionsKey) ?: @[]; }
- (void)setAccessibilityCustomActions:(NSArray *)value { objc_setAssociatedObject(self,&cellCustomActionsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityCustomRotors { return objc_getAssociatedObject(self,&cellCustomRotorsKey) ?: @[]; }
- (void)setAccessibilityCustomRotors:(NSArray *)value { objc_setAssociatedObject(self,&cellCustomRotorsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityPlaceholderValue { return objc_getAssociatedObject(self,&placeholderKey); }
- (void)setAccessibilityPlaceholderValue:(NSString *)value { objc_setAssociatedObject(self,&placeholderKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityValueDescription { return objc_getAssociatedObject(self,&valueDescKey); }
- (void)setAccessibilityValueDescription:(NSString *)value { objc_setAssociatedObject(self,&valueDescKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilitySharedFocusElements { return objc_getAssociatedObject(self,&sharedFocusKey) ?: @[]; }
- (void)setAccessibilitySharedFocusElements:(NSArray *)value { objc_setAssociatedObject(self,&sharedFocusKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityServesAsTitleForUIElements { return objc_getAssociatedObject(self,&servesAsTitleKey) ?: @[]; }
- (void)setAccessibilityServesAsTitleForUIElements:(NSArray *)value { objc_setAssociatedObject(self,&servesAsTitleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (id)accessibilityWindow { return accessibilityDocumentWindow(self.controlView.window); }
- (id)accessibilityTopLevelUIElement { return self.controlView.window; }
- (id)accessibilityHitTest:(NSPoint)point { (void)point; return self; }
@end
@implementation NSView (MineAccessibilityReadOnly)
static char viewHelpKey,viewLabelKey,viewIdentifierKey,viewCustomRotorsKey,viewRoleKey,viewRoleDescKey,viewSubroleKey,viewValueKey,viewCustomActionsKey,viewEnabledKey;
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle {
    NSString *title=objc_getAssociatedObject(self,&titleKey);
    if(title)return title;
    return [self isKindOfClass:NSControl.class] ? [(NSControl *)self cell].accessibilityTitle : nil;
}
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&viewHelpKey) ?: self.toolTip; }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&viewHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&viewLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&viewLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&viewIdentifierKey) ?: self.identifier; }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&viewIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityRole { return objc_getAssociatedObject(self,&viewRoleKey) ?: @"AXGroup"; }
- (void)setAccessibilityRole:(NSString *)value { objc_setAssociatedObject(self,&viewRoleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityRoleDescription { return objc_getAssociatedObject(self,&viewRoleDescKey); }
- (void)setAccessibilityRoleDescription:(NSString *)value { objc_setAssociatedObject(self,&viewRoleDescKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilitySubrole { return objc_getAssociatedObject(self,&viewSubroleKey); }
- (void)setAccessibilitySubrole:(NSString *)value { objc_setAssociatedObject(self,&viewSubroleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (id)accessibilityValue { return objc_getAssociatedObject(self,&viewValueKey); }
- (void)setAccessibilityValue:(id)value { objc_setAssociatedObject(self,&viewValueKey,value,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilityEnabled {
    NSNumber *v = objc_getAssociatedObject(self,&viewEnabledKey);
    if (v) return v.boolValue;
    return [self isKindOfClass:NSControl.class] ? [(NSControl *)self isEnabled] : YES;
}
- (void)setAccessibilityEnabled:(BOOL)value { objc_setAssociatedObject(self,&viewEnabledKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (NSArray *)accessibilityCustomActions { return objc_getAssociatedObject(self,&viewCustomActionsKey) ?: @[]; }
- (void)setAccessibilityCustomActions:(NSArray *)value { objc_setAssociatedObject(self,&viewCustomActionsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityCustomRotors { return objc_getAssociatedObject(self,&viewCustomRotorsKey) ?: @[]; }
- (void)setAccessibilityCustomRotors:(NSArray *)value { objc_setAssociatedObject(self,&viewCustomRotorsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (void)setAccessibilityParent:(id)parent { weakAXSet(self,&parentKey,parent); }
- (void)setAccessibilityChildren:(NSArray *)value { objc_setAssociatedObject(self,&childrenKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (void)setAccessibilityFrame:(NSRect)frame { objc_setAssociatedObject(self,&frameKey,[NSValue valueWithRect:frame],OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilityFocused { return [objc_getAssociatedObject(self,&focusedKey) boolValue]; }
- (void)setAccessibilityFocused:(BOOL)value { objc_setAssociatedObject(self,&focusedKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (BOOL)isAccessibilitySelected { return [objc_getAssociatedObject(self,&selectedKey) boolValue]; }
- (void)setAccessibilitySelected:(BOOL)value { objc_setAssociatedObject(self,&selectedKey,@(value),OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
- (id)accessibilityTitleUIElement { return weakAXGet(self,&titleUIElemKey); }
- (void)setAccessibilityTitleUIElement:(id)value { weakAXSet(self,&titleUIElemKey,value); }
- (NSArray *)accessibilityLinkedUIElements { return objc_getAssociatedObject(self,&linkedElemsKey) ?: @[]; }
- (void)setAccessibilityLinkedUIElements:(NSArray *)value { objc_setAssociatedObject(self,&linkedElemsKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityPlaceholderValue { return objc_getAssociatedObject(self,&placeholderKey); }
- (void)setAccessibilityPlaceholderValue:(NSString *)value { objc_setAssociatedObject(self,&placeholderKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityValueDescription { return objc_getAssociatedObject(self,&valueDescKey); }
- (void)setAccessibilityValueDescription:(NSString *)value { objc_setAssociatedObject(self,&valueDescKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilitySharedFocusElements { return objc_getAssociatedObject(self,&sharedFocusKey) ?: @[]; }
- (void)setAccessibilitySharedFocusElements:(NSArray *)value { objc_setAssociatedObject(self,&sharedFocusKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityServesAsTitleForUIElements { return objc_getAssociatedObject(self,&servesAsTitleKey) ?: @[]; }
- (void)setAccessibilityServesAsTitleForUIElements:(NSArray *)value { objc_setAssociatedObject(self,&servesAsTitleKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (id)accessibilityWindow { return accessibilityDocumentWindow(self.window); }
- (id)accessibilityTopLevelUIElement { return self.window; }
- (id)accessibilityHitTest:(NSPoint)point { (void)point; return self; }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXChildren",@"AXDescription",@"AXHelp",@"AXIdentifier"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if([attribute isEqual:@"AXRole"])return @"AXGroup";
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXChildren"])return self.subviews;
    if([attribute isEqual:@"AXDescription"])return self.accessibilityLabel ?: self.toolTip;
    if([attribute isEqual:@"AXHelp"])return self.accessibilityHelp;
    if([attribute isEqual:@"AXIdentifier"])return self.accessibilityIdentifier;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : [self isKindOfClass:NSControl.class]; }
@end
@implementation NSWindow (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle { return objc_getAssociatedObject(self,&titleKey) ?: self.title; }
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSArray *)accessibilityAttributeNames {
    NSArray *names = @[@"AXRole", @"AXRoleDescription", @"AXTitle", @"AXChildren"];
    return self.sheetParent ? [names arrayByAddingObjectsFromArray:@[@"AXParent", @"AXWindow"]] : names;
}
- (id)accessibilityAttributeValue:(NSString *)attribute {
    NSAccessibilityRole role = self.sheetParent ? NSAccessibilitySheetRole : NSAccessibilityWindowRole;
    if([attribute isEqual:@"AXRole"])return role;
    if([attribute isEqual:@"AXRoleDescription"])return NSAccessibilityRoleDescription(role, nil);
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXChildren"])return self.accessibilityChildren;
    if([attribute isEqual:@"AXParent"])return self.accessibilityParent;
    if([attribute isEqual:@"AXWindow"] && self.sheetParent) return accessibilityDocumentWindow(self);
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : NO; }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&viewIdentifierKey); }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&viewIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&viewHelpKey); }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&viewHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&viewLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&viewLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
@end
@implementation NSMenuItem (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : YES; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle { return objc_getAssociatedObject(self,&titleKey) ?: self.title; }
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&viewHelpKey) ?: self.toolTip; }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&viewHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&viewLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&viewLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&viewIdentifierKey); }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&viewIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (id)accessibilityParent { return self.menu; }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXEnabled",@"AXHelp",@"AXIdentifier",@"AXParent"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if([attribute isEqual:@"AXRole"])return @"AXMenuItem";
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXEnabled"])return @(self.enabled);
    if([attribute isEqual:@"AXHelp"])return self.accessibilityHelp;
    if([attribute isEqual:@"AXIdentifier"])return self.accessibilityIdentifier;
    if([attribute isEqual:@"AXParent"])return self.menu;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { (void)attribute; return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : NO; }
@end
@implementation NSMenu (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : YES; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle { return objc_getAssociatedObject(self,&titleKey) ?: self.title; }
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&viewHelpKey); }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&viewHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&viewLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&viewLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&viewIdentifierKey); }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&viewIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXChildren",@"AXIdentifier"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if([attribute isEqual:@"AXRole"])return @"AXMenu";
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXChildren"])return self.itemArray;
    if([attribute isEqual:@"AXIdentifier"])return self.accessibilityIdentifier;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { (void)attribute; return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : NO; }
@end
