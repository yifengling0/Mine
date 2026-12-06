/* SPDX-License-Identifier: MIT -- supported HTML text import. */
#pragma once
#import <Foundation/NSAttributedString.h>
@class NSData,NSDictionary,NSError;
FOUNDATION_EXPORT NSString *const NSLinkAttributeName;
FOUNDATION_EXPORT NSString *const NSToolTipAttributeName;
FOUNDATION_EXPORT NSString *const NSLigatureAttributeName;
FOUNDATION_EXPORT NSString *const NSObliquenessAttributeName;
FOUNDATION_EXPORT NSString *const NSExpansionAttributeName;
FOUNDATION_EXPORT NSString *const NSBaselineOffsetAttributeName, *const NSKernAttributeName,
    *const NSStrokeColorAttributeName, *const NSStrokeWidthAttributeName;
FOUNDATION_EXPORT NSString *const NSDocumentTypeDocumentAttribute,*const NSHTMLTextDocumentType;
FOUNDATION_EXPORT NSString *const NSDocumentTypeDocumentOption,*const NSRTFTextDocumentType;
FOUNDATION_EXPORT NSString *const NSPlainTextDocumentType;
@interface NSAttributedString (NSHTMLTextImport)
- (instancetype)initWithHTML:(NSData *)data options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes;
- (instancetype)initWithHTML:(NSData *)data documentAttributes:(NSDictionary **)attributes;
@end
@interface NSMutableAttributedString (NSAttributeFixing)
- (void)fixAttributesInRange:(NSRange)range;
- (void)fixFontAttributeInRange:(NSRange)range;
- (void)fixParagraphStyleAttributeInRange:(NSRange)range;
- (void)fixAttachmentAttributeInRange:(NSRange)range;
@end
@interface NSAttributedString (NSRichTextDocuments)
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes error:(NSError **)error;
- (instancetype)initWithRTF:(NSData *)data documentAttributes:(NSDictionary **)attributes;
- (NSData *)dataFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes error:(NSError **)error;
- (NSData *)RTFFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes;
@end
