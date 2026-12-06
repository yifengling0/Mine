/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextContentManager.h>
#import <AppKit/NSTextContainer.h>
#import <AppKit/NSTextLayoutFragment.h>
#import <AppKit/NSTextSelectionNavigation.h>
#import <AppKit/NSTextViewportLayoutController.h>

@protocol NSTextLayoutManagerDelegate;
@class NSTextLayoutFragment, NSTextLineFragment;

@interface NSTextLayoutManager : NSObject <NSSecureCoding, NSTextSelectionDataSource>
@property(weak) id<NSTextLayoutManagerDelegate> delegate;
@property(readonly, weak) NSTextContentManager *textContentManager;
@property(retain) NSTextContainer *textContainer;
@property(readonly) CGRect usageBoundsForTextContainer;
@property(readonly, retain) NSTextViewportLayoutController *textViewportLayoutController;
@property BOOL usesFontLeading, usesHyphenation, limitsLayoutForSuspiciousContents;
@property(copy) NSArray<NSTextSelection *> *textSelections;
@property(retain) NSTextSelectionNavigation *textSelectionNavigation;
@property(copy) void (^renderingAttributesValidator)(NSTextLayoutManager *, NSTextLayoutFragment *);
@property(class, readonly) NSDictionary<NSString *, id> *linkRenderingAttributes;
- (void)replaceTextContentManager:(NSTextContentManager *)manager;
- (void)ensureLayoutForRange:(NSTextRange *)range;
- (void)ensureLayoutForBounds:(CGRect)bounds;
- (void)invalidateLayoutForRange:(NSTextRange *)range;
- (void)enumerateRenderingAttributesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
    usingBlock:(BOOL (^)(NSTextLayoutManager *, NSDictionary<NSString *, id> *, NSTextRange *))block;
- (void)setRenderingAttributes:(NSDictionary<NSString *, id> *)attributes forTextRange:(NSTextRange *)range;
- (void)addRenderingAttribute:(NSString *)attribute value:(id)value forTextRange:(NSTextRange *)range;
- (void)removeRenderingAttribute:(NSString *)attribute forTextRange:(NSTextRange *)range;
- (void)invalidateRenderingAttributesForTextRange:(NSTextRange *)range;
- (NSDictionary<NSString *, id> *)renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location;
- (NSTextLayoutFragment *)textLayoutFragmentForPosition:(CGPoint)position;
- (NSTextLayoutFragment *)textLayoutFragmentForLocation:(id<NSTextLocation>)location;
- (id<NSTextLocation>)enumerateTextLayoutFragmentsFromLocation:(id<NSTextLocation>)location
    options:(NSTextLayoutFragmentEnumerationOptions)options usingBlock:(BOOL (^)(NSTextLayoutFragment *))block;
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements;
- (void)replaceContentsInRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)string;
@end

@protocol NSTextLayoutManagerDelegate <NSObject>
@optional
- (NSTextLayoutFragment *)textLayoutManager:(NSTextLayoutManager *)manager
    textLayoutFragmentForLocation:(id<NSTextLocation>)location inTextElement:(NSTextElement *)element;
- (NSDictionary<NSString *, id> *)textLayoutManager:(NSTextLayoutManager *)manager
    renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location
    defaultAttributes:(NSDictionary<NSString *, id> *)attributes;
@end
