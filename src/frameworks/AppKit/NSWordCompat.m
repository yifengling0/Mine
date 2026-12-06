/* SPDX-License-Identifier: MIT -- AppKit accessibility, image names, scrubber, storyboard & OpenGL compat for Office 16.55. */
#import <AppKit/AppKit.h>

/* ---------------- Constants ---------------- */
NSString *const NSAccessibilityAnnotationElement = @"AXAnnotationElement";
NSString *const NSAccessibilityAnnotationLabel = @"AXAnnotationLabel";
NSString *const NSAccessibilityAnnotationLocation = @"AXAnnotationLocation";
NSString *const NSAccessibilityAnnotationTextAttribute = @"AXAnnotation";
NSString *const NSAccessibilityAttachmentTextAttribute = @"AXAttachment";
NSString *const NSAccessibilityAutocorrectedTextAttribute = @"AXAutocorrected";
NSString *const NSAccessibilityCustomTextAttribute = @"AXCustom";
NSString *const NSAccessibilityDecrementArrowSubrole = @"AXDecrementArrow";
NSString *const NSAccessibilityDecrementPageSubrole = @"AXDecrementPage";
NSString *const NSAccessibilityDeleteAction = @"AXDelete";
NSString *const NSAccessibilityFloatingWindowSubrole = @"AXFloatingWindow";
NSString *const NSAccessibilityFontFamilyKey = @"AXFontFamily";
NSString *const NSAccessibilityFontNameKey = @"AXFontName";
NSString *const NSAccessibilityIncrementArrowSubrole = @"AXIncrementArrow";
NSString *const NSAccessibilityIncrementPageSubrole = @"AXIncrementPage";
NSString *const NSAccessibilityLanguageTextAttribute = @"AXLanguage";
NSString *const NSAccessibilityLinkTextAttribute = @"AXLink";
NSString *const NSAccessibilityListItemIndexTextAttribute = @"AXListItemIndex";
NSString *const NSAccessibilityListItemLevelTextAttribute = @"AXListItemLevel";
NSString *const NSAccessibilityListItemPrefixTextAttribute = @"AXListItemPrefix";
NSString *const NSAccessibilityRulerMarkerRole = @"AXRulerMarker";
NSString *const NSAccessibilityRulerRole = @"AXRuler";
NSString *const NSAccessibilityShadowTextAttribute = @"AXShadow";
NSString *const NSAccessibilityStrikethroughColorTextAttribute = @"AXStrikethroughColor";
NSString *const NSAccessibilitySuperscriptTextAttribute = @"AXSuperscript";
NSString *const NSAccessibilityTabButtonSubrole = @"AXTabButton";
NSString *const NSAccessibilityTableRowSubrole = @"AXTableRow";
NSString *const NSAccessibilityTextAlignmentAttribute = @"AXTextAlignment";
NSString *const NSAccessibilityToggleSubrole = @"AXToggle";
NSString *const NSAccessibilityUIElementsKey = @"AXUIElements";
NSString *const NSAccessibilityUnderlineColorTextAttribute = @"AXUnderlineColor";
NSString *const NSAccessibilityVisibleNameKey = @"AXVisibleName";

NSString *const NSAllowsNullArgumentBindingOption = @"NSAllowsNullArgument";
NSString *const NSAnimationTriggerOrderIn = @"NSAnimationTriggerOrderIn";
NSString *const NSAnimationTriggerOrderOut = @"NSAnimationTriggerOrderOut";
NSString *const NSApplicationDidUpdateNotification = @"NSApplicationDidUpdateNotification";
NSString *const NSCursorAttributeName = @"NSCursor";
NSString *const NSDeviceResolution = @"NSDeviceResolution";
NSString *const NSImageNameAddTemplate = @"NSAddTemplate";
NSString *const NSImageNameGoBackTemplate = @"NSGoBackTemplate";
NSString *const NSImageNameGoForwardTemplate = @"NSGoForwardTemplate";
NSString *const NSImageNameLockLockedTemplate = @"NSLockLockedTemplate";
NSString *const NSImageNameLockUnlockedTemplate = @"NSLockUnlockedTemplate";
NSString *const NSImageNameMenuMixedStateTemplate = @"NSMenuMixedStateTemplate";
NSString *const NSImageNameRemoveTemplate = @"NSRemoveTemplate";
NSString *const NSImageNameShareTemplate = @"NSShareTemplate";
NSString *const NSImageNameTouchBarGoBackTemplate = @"NSTouchBarGoBackTemplate";
NSString *const NSImageNameTouchBarGoForwardTemplate = @"NSTouchBarGoForwardTemplate";
NSString *const NSImageNameTouchBarRotateLeftTemplate = @"NSTouchBarRotateLeftTemplate";
NSString *const NSImageNameTouchBarRotateRightTemplate = @"NSTouchBarRotateRightTemplate";
NSString *const NSImageNameTouchBarSearchTemplate = @"NSTouchBarSearchTemplate";
NSString *const NSImageNameTouchBarTextBoldTemplate = @"NSTouchBarTextBoldTemplate";
NSString *const NSImageNameTouchBarTextItalicTemplate = @"NSTouchBarTextItalicTemplate";
NSString *const NSImageNameTouchBarTextUnderlineTemplate = @"NSTouchBarTextUnderlineTemplate";
NSString *const NSOutlineViewDisclosureButtonKey = @"NSOutlineViewDisclosureButtonKey";
NSString *const NSPrintJobSavingFileNameExtensionHidden = @"NSJobSavingFileNameExtensionHidden";
NSString *const NSRTFDTextDocumentType = @"NSRTFD";
NSString *const NSScrollViewDidEndLiveMagnifyNotification = @"NSScrollViewDidEndLiveMagnifyNotification";
NSString *const NSScrollViewWillStartLiveMagnifyNotification = @"NSScrollViewWillStartLiveMagnifyNotification";
NSString *const NSSpeechCharacterModeProperty = @"char";
NSString *const NSSpeechModeLiteral = @"ltr";
NSString *const NSSpeechModeNormal = @"norm";
NSString *const NSSpeechStatusOutputPaused = @"OutputPaused";
NSString *const NSSpeechStatusProperty = @"stat";
NSString *const NSTouchBarItemIdentifierOtherItemsProxy = @"NSTouchBarItemIdentifierOtherItemsProxy";
NSString *const NSWebArchiveTextDocumentType = @"NSWebArchive";
NSString *const NSOutlineViewSelectionIsChangingNotification = @"NSOutlineViewSelectionIsChangingNotification";
NSString *const NSPrintMustCollate = @"NSMustCollate";
NSString *const NSPrintPanelAccessorySummaryItemDescriptionKey = @"description";
NSString *const NSPrintPanelAccessorySummaryItemNameKey = @"name";
NSString *const NSPrintPrinter = @"NSPrinter";
NSString *const NSPrintPrinterName = @"NSPrinterName";
NSString *const NSAccessibilityPickAction = @"AXPick";
NSString *const NSAccessibilityShownMenuAttribute = @"AXShownMenu";
NSString *const NSCharacterEncodingDocumentAttribute = @"CharacterEncoding";
NSString *const NSCollectionElementKindInterItemGapIndicator = @"NSCollectionElementKindInterItemGapIndicator";

/* ---------------- C Functions ---------------- */
NSString *NSAccessibilityRoleDescriptionForUIElement(id element) {
    (void)element;
    return @"";
}
static const NSInteger kMineWindowDepths[] = { 0x208, 0 }; /* NSWindowDepthTwentyfourBitRGB */
const NSInteger *NSAvailableWindowDepths(void) { return kMineWindowDepths; }
NSInteger NSBestDepth(NSString *colorSpace, NSInteger bps, NSInteger bpp, BOOL planar, BOOL *exactMatch) {
    (void)colorSpace; (void)bps; (void)bpp; (void)planar;
    if (exactMatch) *exactMatch = YES;
    return 0x208;
}
void NSOpenGLGetVersion(int32_t *major, int32_t *minor) {
    if (major) *major = 1;
    if (minor) *minor = 0;
}
void NSOpenGLGetOption(uint32_t pname, int32_t *param) { (void)pname; if (param) *param = 0; }
void NSOpenGLSetOption(uint32_t pname, int32_t param) { (void)pname; (void)param; }
void NSRectClipList(const NSRect *rects, NSInteger count) {
    if (!rects || count <= 0) return;
    NSBezierPath *path = [NSBezierPath bezierPath];
    for (NSInteger i = 0; i < count; ++i)
        [path appendBezierPathWithRect:rects[i]];
    [path addClip];
}
void NSRectFillListWithColorsUsingOperation(const NSRect *rects, NSColor *const *colors, NSInteger num, NSCompositingOperation op) {
    if (!rects || !colors || num <= 0) return;
    for (NSInteger i = 0; i < num; ++i) {
        [colors[i] setFill];
        NSRectFillUsingOperation(rects[i], op);
    }
}
void NSEraseRect(NSRect rect) {
    [NSGraphicsContext saveGraphicsState];
    [[NSColor whiteColor] setFill];
    NSRectFill(rect);
    [NSGraphicsContext restoreGraphicsState];
}

/* ---------------- Classes ---------------- */
@interface NSAccessibilityCustomAction : NSObject {
    NSString *_name;
    id _target;
    SEL _selector;
    BOOL (^_handler)(void);
}
- (instancetype)initWithName:(NSString *)name handler:(BOOL (^)(void))handler;
- (instancetype)initWithName:(NSString *)name target:(id)target selector:(SEL)selector;
@end
@implementation NSAccessibilityCustomAction
- (instancetype)initWithName:(NSString *)name handler:(BOOL (^)(void))handler {
    if ((self = [super init])) { _name = [name copy]; _handler = [handler copy]; }
    return self;
}
- (instancetype)initWithName:(NSString *)name target:(id)target selector:(SEL)selector {
    if ((self = [super init])) { _name = [name copy]; _target = target; _selector = selector; }
    return self;
}
- (void)dealloc { [_name release]; [_handler release]; [super dealloc]; }
@end

@interface NSAccessibilityCustomRotor : NSObject {
    NSString *_label;
    id _itemSearchDelegate;
    id _itemLoadingDelegate;
    NSInteger _type;
}
- (instancetype)initWithLabel:(NSString *)label itemSearchDelegate:(id)delegate;
- (instancetype)initWithRotorType:(NSInteger)type itemSearchDelegate:(id)delegate;
@end
@implementation NSAccessibilityCustomRotor
- (instancetype)initWithLabel:(NSString *)label itemSearchDelegate:(id)delegate {
    if ((self = [super init])) { _label = [label copy]; _itemSearchDelegate = delegate; }
    return self;
}
- (instancetype)initWithRotorType:(NSInteger)type itemSearchDelegate:(id)delegate {
    if ((self = [super init])) { _type = type; _itemSearchDelegate = delegate; }
    return self;
}
- (void)dealloc { [_label release]; [super dealloc]; }
@end

@interface NSAccessibilityCustomRotorItemResult : NSObject {
    id _targetElement;
    id _itemLoadingToken;
    NSRange _targetRange;
    NSString *_customLabel;
}
- (instancetype)initWithTargetElement:(id)targetElement;
- (instancetype)initWithItemLoadingToken:(id)token customLabel:(NSString *)label;
@end
@implementation NSAccessibilityCustomRotorItemResult
- (instancetype)initWithTargetElement:(id)targetElement {
    if ((self = [super init])) _targetElement = [targetElement retain];
    return self;
}
- (instancetype)initWithItemLoadingToken:(id)token customLabel:(NSString *)label {
    if ((self = [super init])) { _itemLoadingToken = [token retain]; _customLabel = [label copy]; }
    return self;
}
- (void)dealloc { [_targetElement release]; [_itemLoadingToken release]; [_customLabel release]; [super dealloc]; }
@end

@interface NSCIImageRep : NSImageRep {
    id _ciImage;
}
+ (instancetype)imageRepWithCIImage:(id)image;
- (instancetype)initWithCIImage:(id)image;
- (id)CIImage;
@end
@implementation NSCIImageRep
+ (instancetype)imageRepWithCIImage:(id)image { return [[[self alloc] initWithCIImage:image] autorelease]; }
- (instancetype)initWithCIImage:(id)image {
    if ((self = [super init])) _ciImage = [image retain];
    return self;
}
- (id)CIImage { return _ciImage; }
- (void)dealloc { [_ciImage release]; [super dealloc]; }
@end

@interface NSMagnificationGestureRecognizer : NSGestureRecognizer {
    CGFloat _magnification;
}
@property CGFloat magnification;
@end
@implementation NSMagnificationGestureRecognizer
@synthesize magnification = _magnification;
@end

@interface NSMediaLibraryBrowserController : NSObject {
    BOOL _visible;
    NSRect _frame;
    NSUInteger _mediaLibraries;
}
+ (NSMediaLibraryBrowserController *)sharedMediaLibraryBrowserController;
@property (getter=isVisible) BOOL visible;
@property NSRect frame;
@property NSUInteger mediaLibraries;
- (void)togglePanel:(id)sender;
@end
@implementation NSMediaLibraryBrowserController
@synthesize visible = _visible, frame = _frame, mediaLibraries = _mediaLibraries;
+ (NSMediaLibraryBrowserController *)sharedMediaLibraryBrowserController {
    static NSMediaLibraryBrowserController *s = nil;
    @synchronized(self) { if (!s) s = [[self alloc] init]; }
    return s;
}
- (void)togglePanel:(id)sender { (void)sender; _visible = !_visible; }
@end

@interface NSPageLayout : NSObject {
    NSMutableArray *_accessoryControllers;
    NSPrintInfo *_printInfo;
}
+ (NSPageLayout *)pageLayout;
- (NSInteger)runModal;
- (NSInteger)runModalWithPrintInfo:(NSPrintInfo *)printInfo;
- (void)beginSheetWithPrintInfo:(NSPrintInfo *)printInfo modalForWindow:(NSWindow *)docWindow delegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo;
- (void)addAccessoryController:(NSViewController *)accessoryController;
- (void)removeAccessoryController:(NSViewController *)accessoryController;
- (NSArray *)accessoryControllers;
- (NSPrintInfo *)printInfo;
@end
@implementation NSPageLayout
+ (NSPageLayout *)pageLayout { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self = [super init])) _accessoryControllers = [[NSMutableArray alloc] init];
    return self;
}
- (void)dealloc { [_accessoryControllers release]; [_printInfo release]; [super dealloc]; }
- (NSInteger)runModal { return NSModalResponseCancel; }
- (NSInteger)runModalWithPrintInfo:(NSPrintInfo *)printInfo { [_printInfo release]; _printInfo = [printInfo retain]; return NSModalResponseCancel; }
- (void)beginSheetWithPrintInfo:(NSPrintInfo *)printInfo modalForWindow:(NSWindow *)docWindow delegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo {
    (void)docWindow; [_printInfo release]; _printInfo = [printInfo retain];
    if (delegate && didEndSelector && [delegate respondsToSelector:didEndSelector]) {
        ((void(*)(id,SEL,id,NSInteger,void *))[delegate methodForSelector:didEndSelector])(delegate, didEndSelector, self, NSModalResponseCancel, contextInfo);
    }
}
- (void)addAccessoryController:(NSViewController *)c { if (c) [_accessoryControllers addObject:c]; }
- (void)removeAccessoryController:(NSViewController *)c { if (c) [_accessoryControllers removeObject:c]; }
- (NSArray *)accessoryControllers { return _accessoryControllers; }
- (NSPrintInfo *)printInfo { return _printInfo; }
@end

@interface NSScrubberSelectionStyle : NSObject
+ (NSScrubberSelectionStyle *)outlineOverlayStyle;
+ (NSScrubberSelectionStyle *)roundedBackgroundStyle;
@end
@implementation NSScrubberSelectionStyle
+ (NSScrubberSelectionStyle *)outlineOverlayStyle { return [[[self alloc] init] autorelease]; }
+ (NSScrubberSelectionStyle *)roundedBackgroundStyle { return [[[self alloc] init] autorelease]; }
@end

@interface NSScrubberFlowLayout : NSObject {
    CGFloat _itemSpacing;
    NSSize _itemSize;
}
@property CGFloat itemSpacing;
@property NSSize itemSize;
- (void)invalidateLayoutForItemsAtIndexes:(NSIndexSet *)invalidItemIndexes;
@end
@implementation NSScrubberFlowLayout
@synthesize itemSpacing = _itemSpacing, itemSize = _itemSize;
- (void)invalidateLayoutForItemsAtIndexes:(NSIndexSet *)idx { (void)idx; }
@end

@interface NSScrubberItemView : NSView
@end
@implementation NSScrubberItemView
@end

@interface NSScrubber : NSView {
    id _dataSource;
    id _delegate;
    id _scrubberLayout;
    NSInteger _selectedIndex;
    NSInteger _mode;
    BOOL _showsArrowButtons;
    BOOL _showsAdditionalContentIndicators;
    BOOL _floatsSelectionViews;
    BOOL _continuous;
    NSScrubberSelectionStyle *_selectionOverlayStyle;
    NSScrubberSelectionStyle *_selectionBackgroundStyle;
    NSColor *_backgroundColor;
    NSView *_backgroundView;
}
@property (assign) id dataSource;
@property (assign) id delegate;
@property (retain) id scrubberLayout;
@property NSInteger selectedIndex;
@property NSInteger mode;
@property BOOL showsArrowButtons;
@property BOOL showsAdditionalContentIndicators;
@property BOOL floatsSelectionViews;
@property (getter=isContinuous) BOOL continuous;
@property (retain) NSScrubberSelectionStyle *selectionOverlayStyle;
@property (retain) NSScrubberSelectionStyle *selectionBackgroundStyle;
@property (copy) NSColor *backgroundColor;
@property (retain) NSView *backgroundView;
- (void)registerClass:(Class)itemViewClass forItemIdentifier:(NSString *)itemIdentifier;
- (id)makeItemWithIdentifier:(NSString *)itemIdentifier owner:(id)owner;
- (void)reloadData;
- (void)reloadItemsAtIndexes:(NSIndexSet *)indexes;
- (void)scrollItemAtIndex:(NSInteger)index toAlignment:(NSInteger)alignment;
@end
@implementation NSScrubber
@synthesize dataSource = _dataSource, delegate = _delegate, scrubberLayout = _scrubberLayout,
            selectedIndex = _selectedIndex, mode = _mode, showsArrowButtons = _showsArrowButtons,
            showsAdditionalContentIndicators = _showsAdditionalContentIndicators,
            floatsSelectionViews = _floatsSelectionViews, continuous = _continuous,
            selectionOverlayStyle = _selectionOverlayStyle, selectionBackgroundStyle = _selectionBackgroundStyle,
            backgroundColor = _backgroundColor, backgroundView = _backgroundView;
- (void)registerClass:(Class)c forItemIdentifier:(NSString *)i { (void)c; (void)i; }
- (id)makeItemWithIdentifier:(NSString *)i owner:(id)o { (void)i; (void)o; return [[[NSScrubberItemView alloc] initWithFrame:NSZeroRect] autorelease]; }
- (void)reloadData {}
- (void)reloadItemsAtIndexes:(NSIndexSet *)idx { (void)idx; }
- (void)scrollItemAtIndex:(NSInteger)i toAlignment:(NSInteger)a { (void)i; (void)a; }
- (void)dealloc {
    [_scrubberLayout release]; [_selectionOverlayStyle release]; [_selectionBackgroundStyle release];
    [_backgroundColor release]; [_backgroundView release];
    [super dealloc];
}
@end

@interface NSTableViewRowAction : NSObject <NSCopying> {
    NSInteger _style;
    NSString *_title;
    NSColor *_backgroundColor;
    NSImage *_image;
    void (^_handler)(NSTableViewRowAction *, NSInteger);
}
+ (instancetype)rowActionWithStyle:(NSInteger)style title:(NSString *)title handler:(void (^)(NSTableViewRowAction *, NSInteger))handler;
@property (readonly) NSInteger style;
@property (copy) NSString *title;
@property (copy) NSColor *backgroundColor;
@property (retain) NSImage *image;
@end
@implementation NSTableViewRowAction
@synthesize style = _style, title = _title, backgroundColor = _backgroundColor, image = _image;
+ (instancetype)rowActionWithStyle:(NSInteger)style title:(NSString *)title handler:(void (^)(NSTableViewRowAction *, NSInteger))handler {
    NSTableViewRowAction *a = [[[self alloc] init] autorelease];
    a->_style = style; a->_title = [title copy]; a->_handler = [handler copy];
    return a;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_title release]; [_backgroundColor release]; [_image release]; [_handler release]; [super dealloc]; }
@end

@interface NSPrinter : NSObject <NSCopying> {
    NSString *_name;
    NSString *_type;
}
+ (NSArray *)printerNames;
+ (NSArray *)printerTypes;
+ (NSPrinter *)printerWithName:(NSString *)name;
+ (NSPrinter *)printerWithType:(NSString *)type;
- (NSString *)name;
- (NSString *)type;
- (NSInteger)languageLevel;
- (NSSize)pageSizeForPaper:(NSString *)paperName;
- (NSDictionary *)deviceDescription;
@end
@implementation NSPrinter
+ (NSArray *)printerNames { return @[@"MineVirtualPrinter"]; }
+ (NSArray *)printerTypes { return @[@"Generic PostScript Printer"]; }
+ (NSPrinter *)printerWithName:(NSString *)name {
    NSPrinter *p = [[[self alloc] init] autorelease];
    p->_name = [(name ?: @"MineVirtualPrinter") copy];
    p->_type = [@"Generic PostScript Printer" retain];
    return p;
}
+ (NSPrinter *)printerWithType:(NSString *)type {
    NSPrinter *p = [[[self alloc] init] autorelease];
    p->_name = [@"MineVirtualPrinter" retain];
    p->_type = [(type ?: @"Generic PostScript Printer") copy];
    return p;
}
- (instancetype)init {
    if ((self = [super init])) {
        _name = [@"MineVirtualPrinter" retain];
        _type = [@"Generic PostScript Printer" retain];
    }
    return self;
}
- (NSString *)name { return _name; }
- (NSString *)type { return _type; }
- (NSInteger)languageLevel { return 3; }
- (NSSize)pageSizeForPaper:(NSString *)paperName {
    if ([paperName isEqualToString:@"A4"] || [paperName isEqualToString:@"iso-a4"]) return NSMakeSize(595.28, 841.89);
    return NSMakeSize(612.0, 792.0);
}
- (NSDictionary *)deviceDescription { return @{}; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_name release]; [_type release]; [super dealloc]; }
@end

@interface NSCollectionViewFlowLayoutInvalidationContext : NSObject {
    BOOL _invalidateFlowLayoutDelegateMetrics;
    BOOL _invalidateFlowLayoutAttributes;
    BOOL _invalidateEverything;
    BOOL _invalidateDataSourceCounts;
}
@property BOOL invalidateFlowLayoutDelegateMetrics;
@property BOOL invalidateFlowLayoutAttributes;
@property (readonly) BOOL invalidateEverything;
@property (readonly) BOOL invalidateDataSourceCounts;
@end
@implementation NSCollectionViewFlowLayoutInvalidationContext
@synthesize invalidateFlowLayoutDelegateMetrics = _invalidateFlowLayoutDelegateMetrics,
            invalidateFlowLayoutAttributes = _invalidateFlowLayoutAttributes,
            invalidateEverything = _invalidateEverything,
            invalidateDataSourceCounts = _invalidateDataSourceCounts;
- (instancetype)init {
    if ((self = [super init])) {
        _invalidateFlowLayoutDelegateMetrics = YES;
        _invalidateFlowLayoutAttributes = YES;
    }
    return self;
}
@end

@interface NSScrubberSelectionView : NSView
@end
@implementation NSScrubberSelectionView
@end
