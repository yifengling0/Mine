/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextSelection.h>
#import <CoreGraphics/CoreGraphics.h>

typedef NS_ENUM(NSInteger, NSTextSelectionNavigationDirection) {
    NSTextSelectionNavigationDirectionForward,
    NSTextSelectionNavigationDirectionBackward,
    NSTextSelectionNavigationDirectionRight,
    NSTextSelectionNavigationDirectionLeft,
    NSTextSelectionNavigationDirectionUp,
    NSTextSelectionNavigationDirectionDown,
};
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationDestination) {
    NSTextSelectionNavigationDestinationCharacter,
    NSTextSelectionNavigationDestinationWord,
    NSTextSelectionNavigationDestinationLine,
    NSTextSelectionNavigationDestinationSentence,
    NSTextSelectionNavigationDestinationParagraph,
    NSTextSelectionNavigationDestinationContainer,
    NSTextSelectionNavigationDestinationDocument,
};
typedef NS_OPTIONS(NSUInteger, NSTextSelectionNavigationModifier) {
    NSTextSelectionNavigationModifierExtend = 1 << 0,
    NSTextSelectionNavigationModifierVisual = 1 << 1,
    NSTextSelectionNavigationModifierMultiple = 1 << 2,
};
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationWritingDirection) {
    NSTextSelectionNavigationWritingDirectionLeftToRight,
    NSTextSelectionNavigationWritingDirectionRightToLeft,
};
typedef NS_ENUM(NSInteger, NSTextSelectionNavigationLayoutOrientation) {
    NSTextSelectionNavigationLayoutOrientationHorizontal,
    NSTextSelectionNavigationLayoutOrientationVertical,
};

@protocol NSTextSelectionDataSource <NSObject>
@property(readonly, retain) NSTextRange *documentRange;
- (void)enumerateSubstringsFromLocation:(id<NSTextLocation>)location options:(NSStringEnumerationOptions)options
    usingBlock:(void (^)(NSString *, NSTextRange *, NSTextRange *, BOOL *))block;
- (NSTextRange *)textRangeForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingLocation:(id<NSTextLocation>)location;
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset;
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to;
- (NSTextSelectionNavigationWritingDirection)baseWritingDirectionAtLocation:(id<NSTextLocation>)location;
- (void)enumerateCaretOffsetsInLineFragmentAtLocation:(id<NSTextLocation>)location
    usingBlock:(void (^)(CGFloat, id<NSTextLocation>, BOOL, BOOL *))block;
- (NSTextRange *)lineFragmentRangeForPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location;
@optional
- (void)enumerateContainerBoundariesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
    usingBlock:(void (^)(id<NSTextLocation>, BOOL *))block;
- (NSTextSelectionNavigationLayoutOrientation)textLayoutOrientationAtLocation:(id<NSTextLocation>)location;
@end

@interface NSTextSelectionNavigation : NSObject
- (instancetype)initWithDataSource:(id<NSTextSelectionDataSource>)dataSource;
@property(readonly, weak) id<NSTextSelectionDataSource> textSelectionDataSource;
@property BOOL allowsNonContiguousRanges;
@property BOOL rotatesCoordinateSystemForLayoutOrientation;
- (void)flushLayoutCache;
- (NSTextSelection *)destinationSelectionForTextSelection:(NSTextSelection *)selection
    direction:(NSTextSelectionNavigationDirection)direction destination:(NSTextSelectionNavigationDestination)destination
    extending:(BOOL)extending confined:(BOOL)confined;
- (NSArray<NSTextSelection *> *)textSelectionsInteractingAtPoint:(CGPoint)point
    inContainerAtLocation:(id<NSTextLocation>)location anchors:(NSArray<NSTextSelection *> *)anchors
    modifiers:(NSTextSelectionNavigationModifier)modifiers selecting:(BOOL)selecting bounds:(CGRect)bounds;
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingTextSelection:(NSTextSelection *)selection;
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity
    enclosingPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location;
- (id<NSTextLocation>)resolvedInsertionLocationForTextSelection:(NSTextSelection *)selection
    writingDirection:(NSTextSelectionNavigationWritingDirection)direction;
- (NSArray<NSTextRange *> *)deletionRangesForTextSelection:(NSTextSelection *)selection
    direction:(NSTextSelectionNavigationDirection)direction destination:(NSTextSelectionNavigationDestination)destination
    allowsDecomposition:(BOOL)allowsDecomposition;
@end
