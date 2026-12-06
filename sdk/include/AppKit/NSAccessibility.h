/* SPDX-License-Identifier: MIT -- local accessibility element providers and legacy overrides. */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSWindow.h>
FOUNDATION_EXPORT NSRect NSAccessibilityFrameInView(NSView *parentView, NSRect frame);
FOUNDATION_EXPORT NSPoint NSAccessibilityPointInView(NSView *parentView, NSPoint point);
@protocol NSAccessibility <NSObject>
@property(getter=isAccessibilityElement) BOOL accessibilityElement;
@property(copy) NSString *accessibilityTitle;
- (NSArray *)accessibilityAttributeNames;
- (id)accessibilityAttributeValue:(NSString *)attribute;
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute;
- (BOOL)accessibilityIsIgnored;
@end
@interface NSObject (NSAccessibilityOverrides)
- (BOOL)accessibilitySetOverrideValue:(id)value forAttribute:(NSString *)attribute;
@end
@interface NSCell (MineAccessibilityReadOnly) <NSAccessibility>
@property(assign) id accessibilityParent;
@property(copy) NSString *accessibilityHelp, *accessibilityLabel, *accessibilityIdentifier, *accessibilityRole, *accessibilityRoleDescription, *accessibilitySubrole, *accessibilityPlaceholderValue, *accessibilityValueDescription;
@property(retain) id accessibilityValue;
@property(getter=isAccessibilityEnabled) BOOL accessibilityEnabled;
@property(getter=isAccessibilityFocused) BOOL accessibilityFocused;
@property(getter=isAccessibilitySelected) BOOL accessibilitySelected;
@property(copy) NSArray *accessibilityChildren, *accessibilityLinkedUIElements, *accessibilityCustomActions, *accessibilityCustomRotors, *accessibilitySharedFocusElements, *accessibilityServesAsTitleForUIElements;
@property NSRect accessibilityFrame;
@property(assign) id accessibilityTitleUIElement;
@property(readonly, assign) id accessibilityWindow, accessibilityTopLevelUIElement;
- (id)accessibilityHitTest:(NSPoint)point;
@end
@interface NSView (MineAccessibilityReadOnly) <NSAccessibility>
@property(copy) NSString *accessibilityHelp, *accessibilityLabel, *accessibilityIdentifier, *accessibilityRole, *accessibilityRoleDescription, *accessibilitySubrole, *accessibilityPlaceholderValue, *accessibilityValueDescription;
@property(retain) id accessibilityValue;
@property(getter=isAccessibilityEnabled) BOOL accessibilityEnabled;
@property(getter=isAccessibilityFocused) BOOL accessibilityFocused;
@property(getter=isAccessibilitySelected) BOOL accessibilitySelected;
@property NSRect accessibilityFrame;
@property(assign) id accessibilityParent;
@property(copy) NSArray *accessibilityChildren, *accessibilityLinkedUIElements, *accessibilityCustomActions, *accessibilityCustomRotors, *accessibilitySharedFocusElements, *accessibilityServesAsTitleForUIElements;
@property(assign) id accessibilityTitleUIElement;
@property(readonly, assign) id accessibilityWindow, accessibilityTopLevelUIElement;
- (id)accessibilityHitTest:(NSPoint)point;
@end
@interface NSWindow (MineAccessibilityReadOnly) <NSAccessibility>
@property(readonly) NSRect accessibilityFrame;
@property(readonly,assign) id accessibilityParent;
@property(readonly,copy) NSArray *accessibilityChildren;
@end

typedef NSString *NSAccessibilityRole;
typedef NSString *NSAccessibilitySubrole;
typedef NSString *NSAccessibilityActionName;
FOUNDATION_EXPORT NSAccessibilityRole const NSAccessibilityWindowRole;
FOUNDATION_EXPORT NSAccessibilityRole const NSAccessibilitySheetRole;
FOUNDATION_EXPORT void NSAccessibilityRaiseBadArgumentException(id element,NSString *attribute,id value) __attribute__((noreturn));
FOUNDATION_EXPORT NSString *NSAccessibilityRoleDescription(NSAccessibilityRole,NSAccessibilitySubrole);
FOUNDATION_EXPORT NSString *NSAccessibilityActionDescription(NSAccessibilityActionName);
FOUNDATION_EXPORT id NSAccessibilityUnignoredAncestor(id);
FOUNDATION_EXPORT id NSAccessibilityUnignoredDescendant(id);
FOUNDATION_EXPORT NSArray *NSAccessibilityUnignoredChildren(NSArray *);
FOUNDATION_EXPORT NSArray *NSAccessibilityUnignoredChildrenForOnlyChild(id);
FOUNDATION_EXPORT void NSAccessibilityPostNotification(id element, NSString *notification);
FOUNDATION_EXPORT void NSAccessibilityPostNotificationWithUserInfo(id element, NSString *notification,
                                                                  NSDictionary *userInfo);
@interface NSAccessibilityElement : NSObject <NSAccessibility>
+ (instancetype)accessibilityElementWithRole:(NSAccessibilityRole)role frame:(NSRect)frame
    label:(NSString *)label parent:(id)parent;
@property(copy) NSAccessibilityRole accessibilityRole;
@property(copy) NSAccessibilitySubrole accessibilitySubrole;
@property(copy) NSString *accessibilityTitle, *accessibilityLabel, *accessibilityIdentifier, *accessibilityHelp;
@property(retain) id accessibilityValue;
@property(weak) id accessibilityParent;
@property(copy) NSArray *accessibilityChildren;
@property NSRect accessibilityFrame, accessibilityFrameInParentSpace;
@property(getter=isAccessibilityElement) BOOL accessibilityElement;
@property(getter=isAccessibilityEnabled) BOOL accessibilityEnabled;
@property(getter=isAccessibilityFocused) BOOL accessibilityFocused;
@property(readonly,copy) NSString *accessibilityRoleDescription;
- (void)accessibilityAddChildElement:(NSAccessibilityElement *)child;
@end
