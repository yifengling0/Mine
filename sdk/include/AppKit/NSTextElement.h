/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextRange.h>

@class NSTextContentManager;

@interface NSTextElement : NSObject
- (instancetype)initWithTextContentManager:(NSTextContentManager *)manager;
@property(weak) NSTextContentManager *textContentManager;
@property(retain) NSTextRange *elementRange;
@property(readonly, copy) NSArray<NSTextElement *> *childElements;
@property(readonly, weak) NSTextElement *parentElement;
@property(readonly, getter=isRepresentedElement) BOOL representedElement;
@end

@interface NSTextParagraph : NSTextElement
- (instancetype)initWithAttributedString:(NSAttributedString *)string;
@property(readonly, retain) NSAttributedString *attributedString;
@property(readonly, retain) NSTextRange *paragraphContentRange;
@property(readonly, retain) NSTextRange *paragraphSeparatorRange;
@end
