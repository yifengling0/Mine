/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSAttributedString.h>
#import <Foundation/NSNotification.h>
@class NSLayoutManager, NSTextStorage;
@protocol NSTextStorageObserving <NSObject>
@property(retain) NSTextStorage *textStorage;
- (void)processEditingForTextStorage:(NSTextStorage *)storage edited:(NSUInteger)mask
    range:(NSRange)range changeInLength:(NSInteger)delta invalidatedRange:(NSRange)invalidatedRange;
- (void)performEditingTransactionForTextStorage:(NSTextStorage *)storage usingBlock:(void (^)(void))block;
@end
FOUNDATION_EXPORT NSNotificationName const NSTextStorageWillProcessEditingNotification;
FOUNDATION_EXPORT NSNotificationName const NSTextStorageDidProcessEditingNotification;
@interface NSTextStorage : NSMutableAttributedString
@property(assign) id delegate;
@property(weak) id<NSTextStorageObserving> textStorageObserver;
@property(readonly, copy) NSArray<NSLayoutManager *> *layoutManagers;
@property(readonly) NSUInteger editedMask;
@property(readonly) NSRange editedRange;
@property(readonly) NSInteger changeInLength;
@property(readonly) BOOL fixesAttributesLazily;
- (void)addLayoutManager:(NSLayoutManager *)manager;
- (void)removeLayoutManager:(NSLayoutManager *)manager;
- (void)edited:(NSUInteger)editedMask range:(NSRange)editedRange changeInLength:(NSInteger)delta;
- (void)processEditing;
- (void)invalidateAttributesInRange:(NSRange)range;
- (void)ensureAttributesAreFixedInRange:(NSRange)range;
@end
