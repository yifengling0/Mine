/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSEvent.h>
@class NSImage, NSFont, NSColor;
typedef NSUInteger NSButtonType;
enum {
    NSButtonTypeMomentaryLight = 0,
    NSButtonTypePushOnPushOff = 1,
    NSButtonTypeToggle = 2,
    NSButtonTypeSwitch = 3,
    NSButtonTypeRadio = 4,
    NSButtonTypeMomentaryChange = 5,
    NSButtonTypeOnOff = 6,
    NSButtonTypeMomentaryPushIn = 7
};
typedef NSUInteger NSBezelStyle;
enum {
    NSRoundedBezelStyle=1, NSRegularSquareBezelStyle=2, NSThickSquareBezelStyle=3,
    NSThickerSquareBezelStyle=4, NSDisclosureBezelStyle=5, NSShadowlessSquareBezelStyle=6,
    NSCircularBezelStyle=7, NSTexturedSquareBezelStyle=8, NSHelpButtonBezelStyle=9,
    NSSmallSquareBezelStyle=10, NSTexturedRoundedBezelStyle=11, NSRoundRectBezelStyle=12,
    NSRecessedBezelStyle=13, NSRoundedDisclosureBezelStyle=14, NSInlineBezelStyle=15
};
typedef NSUInteger NSCellImagePosition;
enum { NSNoImage, NSImageOnly, NSImageLeft, NSImageRight, NSImageBelow, NSImageAbove,
       NSImageOverlaps, NSImageLeading, NSImageTrailing };
@interface NSButtonCell : NSActionCell
@property(nonatomic, copy) NSColor *backgroundColor;
@property(nonatomic,retain) NSFont *font;
@property(retain) NSImage *alternateImage;
@property(copy) NSString *title, *alternateTitle, *keyEquivalent;
@property(nonatomic, copy) NSAttributedString *attributedTitle, *attributedAlternateTitle;
@property NSEventModifierFlags keyEquivalentModifierMask;
@property BOOL allowsMixedState;
@property(nonatomic) BOOL showsBorderOnlyWhileMouseInside;
@property(nonatomic) NSButtonType buttonType;
@property(nonatomic, getter=isBordered) BOOL bordered;
@property(nonatomic, getter=isTransparent) BOOL transparent;
@property(nonatomic) NSBezelStyle bezelStyle;
@property NSCellImagePosition imagePosition;
@property(nonatomic) NSImageScaling imageScaling;
@property BOOL imageDimsWhenDisabled, imageHugsTitle;
@property NSCellStyleMask showsStateBy,highlightsBy;
- (void)drawBezelWithFrame:(NSRect)frame inView:(NSView *)controlView;
- (void)drawImage:(NSImage *)image withFrame:(NSRect)frame inView:(NSView *)controlView;
- (NSRect)drawTitle:(NSAttributedString *)title withFrame:(NSRect)frame inView:(NSView *)controlView;
- (void)setNextState;
@end
@interface NSButton : NSControl
@property(retain) NSImage *image, *alternateImage;
+ (instancetype)buttonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
+ (instancetype)buttonWithTitle:(NSString *)title image:(NSImage *)image target:(id)target action:(SEL)action;
+ (instancetype)buttonWithImage:(NSImage *)image target:(id)target action:(SEL)action;
+ (instancetype)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action;
+ (instancetype)radioButtonWithTitle:(NSString *)title target:(id)target action:(SEL)action;
@property(copy) NSString *title, *alternateTitle, *keyEquivalent;
@property(nonatomic, copy) NSAttributedString *attributedTitle, *attributedAlternateTitle;
@property NSEventModifierFlags keyEquivalentModifierMask;
@property NSControlStateValue state;
@property BOOL allowsMixedState;
@property(nonatomic) NSButtonType buttonType;
@property(nonatomic, getter=isBordered) BOOL bordered;
@property(nonatomic, getter=isTransparent) BOOL transparent;
@property(nonatomic) NSBezelStyle bezelStyle;
@property(nonatomic) NSCellImagePosition imagePosition;
@property(nonatomic) NSImageScaling imageScaling;
@property(readonly, getter=isHighlighted) BOOL highlighted;
- (void)highlight:(BOOL)flag;
- (void)setNextState;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
@end
