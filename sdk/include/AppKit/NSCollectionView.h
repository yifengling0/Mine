/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSViewController.h>
#import <AppKit/NSDragging.h>
@class NSCollectionView, NSCollectionViewItem, NSCollectionViewLayout, NSCollectionViewFlowLayout, NSImageView, NSTextField;
typedef NSUInteger NSCollectionViewItemHighlightState, NSCollectionViewScrollPosition;
typedef NSInteger NSCollectionViewScrollDirection, NSCollectionElementCategory;
enum { NSCollectionViewItemHighlightNone, NSCollectionViewItemHighlightForSelection, NSCollectionViewItemHighlightForDeselection,
       NSCollectionViewItemHighlightAsDropTarget };
enum { NSCollectionViewScrollDirectionVertical, NSCollectionViewScrollDirectionHorizontal };
enum { NSCollectionElementCategoryItem, NSCollectionElementCategorySupplementaryView, NSCollectionElementCategoryDecorationView,
       NSCollectionElementCategoryInterItemGap };
enum { NSCollectionViewScrollPositionNone=0, NSCollectionViewScrollPositionTop=1, NSCollectionViewScrollPositionCenteredVertically=2,
       NSCollectionViewScrollPositionBottom=4, NSCollectionViewScrollPositionLeft=8, NSCollectionViewScrollPositionCenteredHorizontally=16,
       NSCollectionViewScrollPositionRight=32, NSCollectionViewScrollPositionLeadingEdge=64, NSCollectionViewScrollPositionTrailingEdge=128,
       NSCollectionViewScrollPositionNearestHorizontalEdge=256, NSCollectionViewScrollPositionNearestVerticalEdge=512 };
FOUNDATION_EXPORT NSString *const NSCollectionElementKindSectionHeader, *const NSCollectionElementKindSectionFooter;

@interface NSCollectionViewLayoutAttributes : NSObject <NSCopying>
+ (instancetype)layoutAttributesForItemWithIndexPath:(NSIndexPath *)path;
+ (instancetype)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind withIndexPath:(NSIndexPath *)path;
@property NSRect frame;
@property NSPoint center;
@property NSSize size;
@property CGFloat alpha;
@property NSInteger zIndex;
@property(getter=isHidden) BOOL hidden;
@property(copy) NSIndexPath *indexPath;
@property(readonly) NSCollectionElementCategory representedElementCategory;
@property(readonly, copy) NSString *representedElementKind;
@end
@interface NSCollectionViewLayout : NSObject <NSCoding>
@property(readonly, assign) NSCollectionView *collectionView;
@property(readonly) NSSize collectionViewContentSize;
- (void)prepareLayout;
- (void)invalidateLayout;
+ (Class)invalidationContextClass;
- (void)invalidateLayoutWithContext:(id)context;
- (id)invalidationContextForBoundsChange:(NSRect)newBounds;
- (NSArray<NSCollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(NSRect)rect;
- (NSCollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path;
- (NSCollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path;
- (BOOL)shouldInvalidateLayoutForBoundsChange:(NSRect)bounds;
@end
@interface NSCollectionViewFlowLayout : NSCollectionViewLayout
@property(nonatomic) NSSize itemSize, estimatedItemSize, headerReferenceSize, footerReferenceSize;
@property(nonatomic) CGFloat minimumLineSpacing, minimumInteritemSpacing;
@property(nonatomic) NSEdgeInsets sectionInset;
@property(nonatomic) NSCollectionViewScrollDirection scrollDirection;
@property(nonatomic) BOOL sectionHeadersPinToVisibleBounds, sectionFootersPinToVisibleBounds;
@end
@interface NSCollectionViewGridLayout : NSCollectionViewLayout
@property(nonatomic) NSEdgeInsets margins;
@property(nonatomic) CGFloat minimumInteritemSpacing, minimumLineSpacing;
@property(nonatomic) NSUInteger maximumNumberOfRows, maximumNumberOfColumns;
@property(nonatomic) NSSize minimumItemSize, maximumItemSize;
@property(nonatomic, copy) NSArray<NSColor *> *backgroundColors;
@end
@interface NSCollectionViewItem : NSViewController
@property(nonatomic, getter=isSelected) BOOL selected;
@property(nonatomic) NSCollectionViewItemHighlightState highlightState;
@property(nonatomic, retain) NSImageView *imageView;
@property(nonatomic, retain) NSTextField *textField;
@property(readonly, assign) NSCollectionView *collectionView;
@property(nonatomic, copy) NSUserInterfaceItemIdentifier identifier;
- (void)prepareForReuse;
@end

@protocol NSCollectionViewDataSource <NSObject>
- (NSInteger)collectionView:(NSCollectionView *)view numberOfItemsInSection:(NSInteger)section;
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)path;
@optional
- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)view;
- (NSView *)collectionView:(NSCollectionView *)view viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path;
@end
@protocol NSCollectionViewDelegate <NSObject>
@optional
- (NSSet<NSIndexPath *> *)collectionView:(NSCollectionView *)view shouldSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (NSSet<NSIndexPath *> *)collectionView:(NSCollectionView *)view shouldDeselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)collectionView:(NSCollectionView *)view didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)collectionView:(NSCollectionView *)view didDeselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)collectionView:(NSCollectionView *)view willDisplayItem:(NSCollectionViewItem *)item forRepresentedObjectAtIndexPath:(NSIndexPath *)path;
- (void)collectionView:(NSCollectionView *)view didEndDisplayingItem:(NSCollectionViewItem *)item forRepresentedObjectAtIndexPath:(NSIndexPath *)path;
@end
@protocol NSCollectionViewDelegateFlowLayout <NSCollectionViewDelegate>
@optional
- (NSSize)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path;
- (NSEdgeInsets)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout insetForSectionAtIndex:(NSInteger)section;
- (CGFloat)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout minimumLineSpacingForSectionAtIndex:(NSInteger)section;
- (CGFloat)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout minimumInteritemSpacingForSectionAtIndex:(NSInteger)section;
- (NSSize)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section;
- (NSSize)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout referenceSizeForFooterInSection:(NSInteger)section;
@end

@interface NSCollectionView : NSView <NSDraggingSource>
- (void)setDraggingSourceOperationMask:(NSDragOperation)mask forLocal:(BOOL)local;
@property(nonatomic, assign) id<NSCollectionViewDataSource> dataSource;
@property(nonatomic, assign) id<NSCollectionViewDelegate> delegate;
@property(nonatomic, retain) NSCollectionViewLayout *collectionViewLayout;
@property(nonatomic, getter=isSelectable) BOOL selectable;
@property(nonatomic) BOOL allowsMultipleSelection, allowsEmptySelection;
@property(nonatomic, copy) NSSet<NSIndexPath *> *selectionIndexPaths;
@property(nonatomic, copy) NSIndexSet *selectionIndexes;
@property(nonatomic, copy) NSArray *content, *backgroundColors;
@property(nonatomic, retain) NSCollectionViewItem *itemPrototype;
@property(nonatomic) NSSize minItemSize, maxItemSize;
@property(nonatomic) NSUInteger maxNumberOfRows, maxNumberOfColumns;
@property(nonatomic, retain) NSView *backgroundView;
@property(nonatomic) BOOL backgroundViewScrollsWithContent;
@property(readonly) NSInteger numberOfSections;
@property(readonly, copy) NSArray<NSCollectionViewItem *> *visibleItems;
@property(readonly, copy) NSSet<NSIndexPath *> *indexPathsForVisibleItems;
- (NSInteger)numberOfItemsInSection:(NSInteger)section;
- (NSCollectionViewItem *)newItemForRepresentedObject:(id)object;
- (NSCollectionViewItem *)itemAtIndex:(NSUInteger)index;
- (NSRect)frameForItemAtIndex:(NSUInteger)index;
- (NSRect)frameForItemAtIndex:(NSUInteger)index withNumberOfItems:(NSUInteger)numberOfItems;
- (NSCollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)indexPath;
- (NSCollectionViewLayoutAttributes *)layoutAttributesForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath;
- (NSView *)supplementaryViewForElementKind:(NSString *)kind atIndexPath:(NSIndexPath *)path;
- (NSArray<NSView *> *)visibleSupplementaryViewsOfKind:(NSString *)kind;
- (NSSet<NSIndexPath *> *)indexPathsForVisibleSupplementaryElementsOfKind:(NSString *)kind;
- (void)registerClass:(Class)cls forSupplementaryViewOfKind:(NSString *)kind withIdentifier:(NSUserInterfaceItemIdentifier)identifier;
- (void)registerNib:(NSNib *)nib forSupplementaryViewOfKind:(NSString *)kind withIdentifier:(NSUserInterfaceItemIdentifier)identifier;
- (NSView *)makeSupplementaryViewOfKind:(NSString *)kind withIdentifier:(NSUserInterfaceItemIdentifier)identifier forIndexPath:(NSIndexPath *)path;
- (void)reloadSections:(NSIndexSet *)sections;
- (void)insertSections:(NSIndexSet *)sections;
- (void)deleteSections:(NSIndexSet *)sections;
- (void)moveSection:(NSInteger)section toSection:(NSInteger)newSection;
- (void)selectAll:(id)sender;
- (void)deselectAll:(id)sender;
- (NSCollectionViewItem *)itemAtIndexPath:(NSIndexPath *)path;
- (NSIndexPath *)indexPathForItem:(NSCollectionViewItem *)item;
- (NSIndexPath *)indexPathForItemAtPoint:(NSPoint)point;
- (void)registerClass:(Class)cls forItemWithIdentifier:(NSUserInterfaceItemIdentifier)identifier;
- (void)registerNib:(NSNib *)nib forItemWithIdentifier:(NSUserInterfaceItemIdentifier)identifier;
- (NSCollectionViewItem *)makeItemWithIdentifier:(NSUserInterfaceItemIdentifier)identifier forIndexPath:(NSIndexPath *)path;
- (void)reloadData;
- (void)reloadItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)insertItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)deleteItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)moveItemAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to;
- (void)performBatchUpdates:(void (^)(void))updates completionHandler:(void (^)(BOOL))completion;
- (void)selectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths scrollPosition:(NSCollectionViewScrollPosition)position;
- (void)deselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths;
- (void)scrollToItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths scrollPosition:(NSCollectionViewScrollPosition)position;
@end

@interface NSIndexPath (NSCollectionViewItems)
+ (instancetype)indexPathForItem:(NSInteger)item inSection:(NSInteger)section;
@property(readonly) NSInteger item, section;
@end
