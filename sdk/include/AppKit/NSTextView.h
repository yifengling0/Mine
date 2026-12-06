/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSFont.h>
#import <AppKit/NSView.h>
#import <AppKit/NSTextStorage.h>
#import <AppKit/NSTextInputContext.h>
#import <Foundation/NSTextCheckingResult.h>
@class NSColor, NSLayoutManager, NSTextContainer, NSParagraphStyle, NSUndoManager;
typedef NSInteger NSTextMovement;
enum { NSIllegalTextMovement=0, NSOtherTextMovement=0, NSReturnTextMovement=0x10,
       NSTabTextMovement=0x11, NSBacktabTextMovement=0x12, NSLeftTextMovement=0x13,
       NSRightTextMovement=0x14, NSUpTextMovement=0x15, NSDownTextMovement=0x16,
       NSCancelTextMovement=0x17 };
typedef NSInteger NSTextAlignment, NSLineBreakMode;
typedef NS_ENUM(NSUInteger, NSSelectionAffinity) {
    NSSelectionAffinityUpstream = 0,
    NSSelectionAffinityDownstream = 1
};
enum {
    NSTextAlignmentLeft = 0,
    NSTextAlignmentRight = 1,
    NSTextAlignmentCenter = 2,
    NSTextAlignmentJustified = 3,
    NSTextAlignmentNatural = 4
};
enum {
    NSLineBreakByWordWrapping = 0,
    NSLineBreakByCharWrapping = 1,
    NSLineBreakByClipping = 2,
    NSLineBreakByTruncatingHead = 3,
    NSLineBreakByTruncatingTail = 4,
    NSLineBreakByTruncatingMiddle = 5
};
FOUNDATION_EXPORT NSNotificationName const NSTextDidBeginEditingNotification,
    NSTextDidChangeNotification, NSTextDidEndEditingNotification;
FOUNDATION_EXPORT NSNotificationName const NSTextViewDidChangeSelectionNotification;
@interface NSText : NSView
@property(nonatomic, copy) NSString *string;
@property(nonatomic, getter=isEditable) BOOL editable;
@property(nonatomic, getter=isSelectable) BOOL selectable;
@property(nonatomic, getter=isFieldEditor) BOOL fieldEditor;
@property(nonatomic, getter=isRichText) BOOL richText;
@property(nonatomic) NSRange selectedRange;
@property(nonatomic, retain) NSFont *font;
@property(nonatomic, retain) NSColor *textColor, *backgroundColor;
@property(nonatomic) BOOL drawsBackground;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic, getter=isHorizontallyResizable) BOOL horizontallyResizable;
@property(nonatomic, getter=isVerticallyResizable) BOOL verticallyResizable;
@property(nonatomic) NSSize minSize, maxSize;
@property(nonatomic, assign) id delegate;
- (void)selectAll:(id)sender;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string;
@end
@class NSTextView, NSTextLayoutManager, NSTextContentStorage;
FOUNDATION_EXPORT NSNotificationName const NSTextViewWillSwitchToNSLayoutManagerNotification;
FOUNDATION_EXPORT NSNotificationName const NSTextViewDidSwitchToNSLayoutManagerNotification;
@protocol NSTextViewDelegate <NSObject>
@optional
- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range
 replacementString:(NSString *)string;
@end

@interface NSTextView : NSText <NSTextInputClient>
@property(readonly) NSSelectionAffinity selectionAffinity;
@property(readonly, copy) NSArray<NSValue *> *selectedRanges;
- (void)setSelectedRange:(NSRange)range affinity:(NSSelectionAffinity)affinity
          stillSelecting:(BOOL)stillSelecting;
- (instancetype)initWithFrame:(NSRect)frame textContainer:(NSTextContainer *)container;
- (instancetype)initUsingTextLayoutManager:(BOOL)usingTextLayoutManager;
+ (instancetype)textViewUsingTextLayoutManager:(BOOL)usingTextLayoutManager;
@property(nonatomic) BOOL allowsUndo;
@property(nonatomic) BOOL usesFontPanel;
@property(nonatomic) BOOL displaysLinkToolTips;
@property(readonly) NSUndoManager *undoManager;
@property(nonatomic) NSTextCheckingTypes enabledTextCheckingTypes;
@property(nonatomic, getter=isGrammarCheckingEnabled) BOOL grammarCheckingEnabled;
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
@property(nonatomic,getter=isAutomaticTextCompletionEnabled) BOOL automaticTextCompletionEnabled;
@property(readonly) NSRange rangeForUserCompletion;
- (NSArray<NSString *> *)completionsForPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index;
- (void)complete:(id)sender;
@property(nonatomic, getter=isAutomaticSpellingCorrectionEnabled) BOOL automaticSpellingCorrectionEnabled;
@property(nonatomic, getter=isSmartInsertDeleteEnabled) BOOL smartInsertDeleteEnabled;
@property(nonatomic, getter=isAutomaticDashSubstitutionEnabled) BOOL automaticDashSubstitutionEnabled;
@property(nonatomic, getter=isAutomaticDataDetectionEnabled) BOOL automaticDataDetectionEnabled;
@property(nonatomic, getter=isAutomaticLinkDetectionEnabled) BOOL automaticLinkDetectionEnabled;
@property(nonatomic, getter=isAutomaticQuoteSubstitutionEnabled) BOOL automaticQuoteSubstitutionEnabled;
@property(nonatomic, getter=isAutomaticTextReplacementEnabled) BOOL automaticTextReplacementEnabled;
@property(nonatomic, getter=isContinuousSpellCheckingEnabled) BOOL continuousSpellCheckingEnabled;
@property(readonly, retain) NSTextStorage *textStorage;
@property(readonly) NSAttributedString *attributedString;
@property(readonly, retain) NSLayoutManager *layoutManager;
@property(readonly, weak) NSTextLayoutManager *textLayoutManager;
@property(readonly, weak) NSTextContentStorage *textContentStorage;
@property(nonatomic, retain) NSTextContainer *textContainer;
- (void)replaceTextContainer:(NSTextContainer *)container;
- (void)sizeToFit;
@property(readonly) BOOL hasMarkedText;
@property(readonly) NSRange markedRange;
@property(nonatomic) NSSize textContainerInset;
@property(readonly) NSPoint textContainerOrigin;
- (NSUInteger)characterIndexForInsertionAtPoint:(NSPoint)point;
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)string;
- (void)didChangeText;
@property(nonatomic, copy) NSDictionary *typingAttributes;
@property(nonatomic, copy) NSParagraphStyle *defaultParagraphStyle;
@property(nonatomic, copy, nullable) NSDictionary<NSAttributedStringKey, id> *linkTextAttributes;
- (void)insertText:(id)text;
- (void)insertText:(id)text replacementRange:(NSRange)range;
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)range;
- (void)unmarkText;
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range
                                                actualRange:(NSRange *)actual;
- (void)deleteBackward:(id)sender;
- (void)deleteForward:(id)sender;
- (void)moveToBeginningOfDocument:(id)sender;
- (void)moveToEndOfDocument:(id)sender;
- (void)moveToBeginningOfLine:(id)sender;
- (void)moveToEndOfLine:(id)sender;
- (void)moveLeft:(id)sender;
- (void)moveRight:(id)sender;
- (void)insertNewline:(id)sender;
- (void)insertTab:(id)sender;
- (void)insertBacktab:(id)sender;
@end
