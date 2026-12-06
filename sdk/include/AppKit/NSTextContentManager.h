/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextElement.h>
#import <AppKit/NSTextStorage.h>

@class NSTextLayoutManager, NSTextContentManager, NSTextContentStorage;
typedef NS_OPTIONS(NSUInteger, NSTextContentManagerEnumerationOptions) {
    NSTextContentManagerEnumerationOptionsNone = 0,
    NSTextContentManagerEnumerationOptionsReverse = 1
};

@protocol NSTextElementProvider <NSObject>
@property(readonly, retain) NSTextRange *documentRange;
- (id<NSTextLocation>)enumerateTextElementsFromLocation:(id<NSTextLocation>)location
    options:(NSTextContentManagerEnumerationOptions)options usingBlock:(BOOL (^)(NSTextElement *))block;
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements;
- (void)synchronizeToBackingStore:(void (^)(NSError *))completion;
@optional
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset;
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to;
- (NSTextRange *)adjustedRangeFromRange:(NSTextRange *)range forEditingTextSelection:(BOOL)selection;
@end

@protocol NSTextContentManagerDelegate <NSObject>
@optional
- (NSTextElement *)textContentManager:(NSTextContentManager *)manager textElementAtLocation:(id<NSTextLocation>)location;
- (BOOL)textContentManager:(NSTextContentManager *)manager shouldEnumerateTextElement:(NSTextElement *)element
    options:(NSTextContentManagerEnumerationOptions)options;
@end

@interface NSTextContentManager : NSObject <NSTextElementProvider, NSSecureCoding>
@property(weak) id<NSTextContentManagerDelegate> delegate;
@property(readonly, copy) NSArray<NSTextLayoutManager *> *textLayoutManagers;
@property(retain) NSTextLayoutManager *primaryTextLayoutManager;
@property(readonly) BOOL hasEditingTransaction;
@property BOOL automaticallySynchronizesTextLayoutManagers, automaticallySynchronizesToBackingStore;
- (void)addTextLayoutManager:(NSTextLayoutManager *)manager;
- (void)removeTextLayoutManager:(NSTextLayoutManager *)manager;
- (void)synchronizeTextLayoutManagers:(void (^)(NSError *))completion;
- (NSArray<NSTextElement *> *)textElementsForRange:(NSTextRange *)range;
- (void)performEditingTransactionUsingBlock:(void (^)(void))transaction;
- (void)recordEditActionInRange:(NSTextRange *)originalRange newTextRange:(NSTextRange *)newRange;
@end

@protocol NSTextContentStorageDelegate <NSTextContentManagerDelegate>
@optional
- (NSTextParagraph *)textContentStorage:(NSTextContentStorage *)storage textParagraphWithRange:(NSRange)range;
@end

@interface NSTextContentStorage : NSTextContentManager <NSTextStorageObserving>
@property(weak) id<NSTextContentStorageDelegate> delegate;
@property(copy) NSAttributedString *attributedString;
@property BOOL includesTextListMarkers;
- (NSAttributedString *)attributedStringForTextElement:(NSTextElement *)element;
- (NSTextElement *)textElementForAttributedString:(NSAttributedString *)string;
@end
