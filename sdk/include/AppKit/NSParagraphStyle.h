/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextView.h>
@class NSTextBlock;
typedef NSUInteger NSTextTabType;
enum { NSLeftTabStopType, NSRightTabStopType, NSCenterTabStopType, NSDecimalTabStopType };
typedef NSString *NSTextTabOptionKey;
FOUNDATION_EXPORT NSTextTabOptionKey const NSTabColumnTerminatorsAttributeName;
@interface NSTextTab : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTextAlignment:(NSTextAlignment)alignment location:(CGFloat)location
                              options:(NSDictionary<NSTextTabOptionKey, id> *)options;
- (instancetype)initWithType:(NSTextTabType)type location:(CGFloat)location;
+ (NSCharacterSet *)columnTerminatorsForLocale:(NSLocale *)locale;
@property(readonly) NSTextAlignment alignment;
@property(readonly) CGFloat location;
@property(readonly) NSTextTabType tabStopType;
@property(readonly, copy) NSDictionary<NSTextTabOptionKey, id> *options;
@end
@interface NSParagraphStyle : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
+ (BOOL)supportsSecureCoding;
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (NSParagraphStyle *)defaultParagraphStyle;
@property(readonly) NSTextAlignment alignment;
@property(readonly) NSLineBreakMode lineBreakMode;
@property(readonly) BOOL allowsDefaultTighteningForTruncation;
@property(readonly) CGFloat lineSpacing;
@property(readonly) CGFloat firstLineHeadIndent;
@property(readonly, copy) NSArray<NSTextTab *> *tabStops;
@property(readonly) CGFloat defaultTabInterval;
@property(readonly, copy) NSArray<NSTextBlock *> *textBlocks;
@end
@interface NSMutableParagraphStyle : NSParagraphStyle
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) NSLineBreakMode lineBreakMode;
@property(nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property(nonatomic) CGFloat lineSpacing;
@property(nonatomic) CGFloat firstLineHeadIndent;
@property(nonatomic, copy) NSArray<NSTextTab *> *tabStops;
@property(nonatomic) CGFloat defaultTabInterval;
@property(nonatomic, copy) NSArray<NSTextBlock *> *textBlocks;
- (void)addTabStop:(NSTextTab *)stop;
- (void)removeTabStop:(NSTextTab *)stop;
@end
