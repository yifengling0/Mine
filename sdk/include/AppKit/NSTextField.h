/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <AppKit/NSTextView.h>
#import <Foundation/NSFormatter.h>
FOUNDATION_EXPORT NSNotificationName const NSControlTextDidBeginEditingNotification,
    NSControlTextDidChangeNotification, NSControlTextDidEndEditingNotification;
@protocol NSTextFieldDelegate <NSObject>
@optional
- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)editor;
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor;
- (NSArray<NSString *> *)control:(NSControl *)control textView:(NSTextView *)view
                     completions:(NSArray<NSString *> *)words forPartialWordRange:(NSRange)range
             indexOfSelectedItem:(NSInteger *)index;
- (void)controlTextDidBeginEditing:(NSNotification *)notification;
- (void)controlTextDidChange:(NSNotification *)notification;
- (void)controlTextDidEndEditing:(NSNotification *)notification;
@end
typedef NSUInteger NSTextFieldBezelStyle;
enum { NSTextFieldSquareBezel = 0, NSTextFieldRoundedBezel = 1 };
#define MINE_TEXT_FIELD_PROPERTIES                                                                 \
    @property(nonatomic, retain) NSFont *font;                                                     \
    @property(nonatomic, retain) NSColor *textColor, *backgroundColor;                             \
    @property(nonatomic) BOOL drawsBackground;                                                     \
    @property(nonatomic, getter=isBordered) BOOL bordered;                                         \
    @property(nonatomic) NSTextFieldBezelStyle bezelStyle;                                         \
    @property(nonatomic) NSTextAlignment alignment;                                                \
    @property(nonatomic) NSLineBreakMode lineBreakMode;                                            \
    @property(nonatomic) NSInteger maximumNumberOfLines;                                           \
    @property(nonatomic) BOOL allowsEditingTextAttributes;                                         \
    @property(nonatomic) BOOL wraps, usesSingleLineMode;                                           \
    @property(nonatomic, copy) NSString *placeholderString;                                        \
    @property(nonatomic, copy) NSAttributedString *attributedStringValue,                          \
        *placeholderAttributedString;                                                              \
    @property(nonatomic, getter=isSelectable) BOOL selectable;
@interface NSTextFieldCell : NSActionCell
- (instancetype)initWithCoder:(NSCoder *)coder;
MINE_TEXT_FIELD_PROPERTIES
@end
@interface NSTextField : NSControl
@property(nonatomic,getter=isAutomaticTextCompletionEnabled) BOOL automaticTextCompletionEnabled;
@property(nonatomic) BOOL allowsExpansionToolTips;
@property(nonatomic) BOOL importsGraphics;
@property(nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property(nonatomic) BOOL allowsCharacterPickerTouchBarItem;
@property(nonatomic) CGFloat preferredMaxLayoutWidth;
MINE_TEXT_FIELD_PROPERTIES
@property(nonatomic, getter=isEditable) BOOL editable;
@property(nonatomic, getter=isBezeled) BOOL bezeled;
@property(nonatomic, assign) id<NSTextFieldDelegate> delegate;
+ (instancetype)labelWithString:(NSString *)string;
+ (instancetype)wrappingLabelWithString:(NSString *)string;
+ (instancetype)textFieldWithString:(NSString *)string;
- (void)selectText:(id)sender;
@end
#undef MINE_TEXT_FIELD_PROPERTIES
@interface NSControl (NSControlEditing)
@property(nonatomic, retain) NSFormatter *formatter;
@property(readonly) NSText *currentEditor;
- (BOOL)abortEditing;
- (void)validateEditing;
@end
