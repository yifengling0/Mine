/* SPDX-License-Identifier: MIT -- AppKit/RunLoop/font metrics and drawing are Mine's shared implementations. */
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <Foundation/NSUserDefaults.h>
#import <dispatch/dispatch.h>
#import <MineSwiftUIHosting/MineHosting.h>
#import "../AppKit/MineCanvas.h"
#import "../AppKit/MineTextLineBreaks.h"
#include <math.h>
#include <objc/runtime.h>
#include <string.h>
@interface NSObject (MineHostingShader)
- (const struct mine_color_program *)mineColorProgram;
@end
@interface NSGraphicsContext (MineHostingBitmap)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface NSView (MineHostingTree)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface NSColor (MineHostingPixels)
@property(readonly) uint32_t minePixel;
@end
@interface NSImage (MineHostingResources)
+ (instancetype)mineImageNamed:(NSString *)name inBundle:(NSBundle *)bundle;
@end
static NSHashTable *liveHostingViews;
@implementation MineHostingSurface {
    void *_context; MineHostingCallbacks _callbacks;
    NSArray *_accessibilityNodes;
    NSTrackingArea *_hoverArea;
    MineHostingDropHandler _dropHandler;
    MineHostingMenuHandler _menuHandler;
    MineHostingDragHandler _dragHandler;
    MineHostingCommandHandler _commandHandler;
    NSPoint _dragStart;
    NSUInteger _dragGeneration;
    BOOL _mouseHeld,_dragAttempted;
    NSArray *_dropProviders;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])){
        if(!liveHostingViews)liveHostingViews=[[NSHashTable alloc]initWithOptions:NSHashTableWeakMemory|NSHashTableObjectPointerPersonality capacity:0];
        [liveHostingViews addObject:self];
    }
    return self;
}
- (instancetype)initWithRootContext:(void *)context callbacks:(MineHostingCallbacks)callbacks {
    if((self=[self initWithFrame:NSMakeRect(0,0,100,100)])){_context=context;_callbacks=callbacks;}
    return self;
}
- (BOOL)isFlipped{return YES;}
- (BOOL)acceptsFirstResponder{return YES;}
- (BOOL)becomeFirstResponder {
    if (_callbacks.focus) _callbacks.focus(_context,1);
    return YES;
}
- (BOOL)resignFirstResponder {
    if (_callbacks.focus) _callbacks.focus(_context,0);
    return YES;
}
- (BOOL)mineHasCommand:(SEL)selector execute:(BOOL)execute {
    return _commandHandler && selector && _commandHandler(_context, sel_getName(selector), execute);
}
- (BOOL)respondsToSelector:(SEL)selector {
    return [super respondsToSelector:selector] || [self mineHasCommand:selector execute:NO];
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *signature = [super methodSignatureForSelector:selector];
    if (signature || ![self mineHasCommand:selector execute:NO]) return signature;
    const char *name = sel_getName(selector);
    return [NSMethodSignature signatureWithObjCTypes:strchr(name, ':') ? "v@:@" : "v@:"];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    if (![self mineHasCommand:invocation.selector execute:YES])
        [super forwardInvocation:invocation];
}
- (void)mineSetCommandHandler:(MineHostingCommandHandler)handler { _commandHandler = handler; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (_callbacks.key && _callbacks.key(_context, event.keyCode, event.modifierFlags,
                                         event.charactersIgnoringModifiers.UTF8String, self.window.firstResponder == self))
        return YES;
    return [super performKeyEquivalent:event];
}
- (void)keyDown:(NSEvent *)event {
    if (!_callbacks.key || !_callbacks.key(_context, event.keyCode, event.modifierFlags,
                                          event.charactersIgnoringModifiers.UTF8String, YES))
        [super keyDown:event];
}
- (void)setFrame:(NSRect)frame {
    NSSize before=self.bounds.size;
    [super setFrame:frame];
    if(!NSEqualSizes(before,self.bounds.size))[self setNeedsDisplay:YES];
}
- (void)setBounds:(NSRect)bounds {
    NSSize before=self.bounds.size;
    [super setBounds:bounds];
    if(!NSEqualSizes(before,self.bounds.size))[self setNeedsDisplay:YES];
}
/* mineDrawTreeInContext calls drawRect. The root callback then paints with NSBezierPath
 * in the current graphics context, sized to the live view bounds. */
- (void)drawRect:(NSRect)rect {
    (void)rect;
    NSSize size=self.bounds.size;
    if(_callbacks.draw)_callbacks.draw(_context,size.width,size.height);
}
- (void)mineSetDragHandler:(MineHostingDragHandler)handler { _dragHandler=handler; }
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return NSDragOperationCopy;
}
- (BOOL)mineBeginDrag:(NSEvent *)event {
    if (!_dragHandler || !_mouseHeld || _dragAttempted) return NO;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    if (hypot(point.x-_dragStart.x,point.y-_dragStart.y)<4) return NO;
    _dragAttempted=YES;
    NSItemProvider *provider=[(NSItemProvider *)_dragHandler(_context,_dragStart.x,_dragStart.y) autorelease];
    NSArray *types=provider.registeredTypeIdentifiers;
    if (!types.count) return NO;
    NSUInteger generation=_dragGeneration;
    NSPasteboardItem *item=[[[NSPasteboardItem alloc] init] autorelease];
    __block NSUInteger pending=types.count;
    for (NSString *type in types) {
        [provider loadDataRepresentationForTypeIdentifier:type completionHandler:^(id value,NSError *error) {
            dispatch_async(dispatch_get_main_queue(),^{
                if (!_mouseHeld || generation!=_dragGeneration) return;
                NSData *bytes=nil;
                if ([value isKindOfClass:NSData.class]) bytes=value;
                else if ([value isKindOfClass:NSString.class]) bytes=[value dataUsingEncoding:NSUTF8StringEncoding];
                else if ([value isKindOfClass:NSURL.class]) bytes=[[value absoluteString] dataUsingEncoding:NSUTF8StringEncoding];
                if (bytes) [item setData:bytes forType:type];
                if (--pending || !item.types.count || !self.window) return;
                NSDraggingItem *drag=[[[NSDraggingItem alloc] initWithPasteboardWriter:item] autorelease];
                drag.draggingFrame=NSMakeRect(_dragStart.x,_dragStart.y,1,1);
                [self beginDraggingSessionWithItems:@[drag] event:event source:(id<NSDraggingSource>)self];
            });
        }];
    }
    return YES;
}
- (void)mineSetMenuHandler:(MineHostingMenuHandler)handler { _menuHandler=handler; }
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    return _menuHandler?[(NSMenu *)_menuHandler(_context,p.x,p.y) autorelease]:nil;
}
- (BOOL)mineShowMenu:(NSEvent *)event {
    NSMenu *menu=[self menuForEvent:event];
    if (!menu) return NO;
    [menu popUpMenuPositioningItem:nil atLocation:[self convertPoint:event.locationInWindow fromView:nil] inView:self];
    return YES;
}
- (void)rightMouseDown:(NSEvent *)event {
    if (![self mineShowMenu:event]) [super rightMouseDown:event];
}
- (void)mouseDown:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagControl) && [self mineShowMenu:event]) return;
    [self.window makeFirstResponder:self];NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    _mouseHeld=YES;_dragAttempted=NO;_dragStart=p;++_dragGeneration;
    if(_callbacks.mouse)_callbacks.mouse(_context,p.x,p.y,0,event.modifierFlags,(unsigned)event.clickCount);
}
- (void)mouseUp:(NSEvent *)event {
    _mouseHeld=NO;
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    if(_callbacks.mouse)_callbacks.mouse(_context,p.x,p.y,1,event.modifierFlags,(unsigned)event.clickCount);
}
- (void)mouseDragged:(NSEvent *)event {
    if ([self mineBeginDrag:event]) return;
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    if(_callbacks.mouse)_callbacks.mouse(_context,p.x,p.y,2,event.modifierFlags,(unsigned)event.clickCount);
}
- (void)mineSetDropHandler:(MineHostingDropHandler)handler { _dropHandler = handler; }
- (NSDragOperation)mineDrop:(id<NSDraggingInfo>)info phase:(unsigned)phase {
    if (!_dropHandler) return NSDragOperationNone;
    if (phase == 0) {
        [_dropProviders release];
        NSMutableArray *providers = [NSMutableArray array];
        for (NSPasteboardItem *item in info.draggingPasteboard.pasteboardItems) {
            NSItemProvider *provider = [[[NSItemProvider alloc] init] autorelease];
            for (NSString *type in item.types) {
                [provider registerDataRepresentationForTypeIdentifier:type visibility:NSItemProviderRepresentationVisibilityAll
                    loadHandler:^NSProgress *(NSItemProviderCompletionHandler complete, Class expected, NSDictionary *options) {
                        (void)expected; (void)options;
                        complete([item dataForType:type], nil);
                        return nil;
                    }];
            }
            [providers addObject:provider];
        }
        _dropProviders = [providers copy];
    }
    NSPoint location = [self convertPoint:info.draggingLocation fromView:nil];
    NSDragOperation operation = _dropHandler(_context, phase, location.x, location.y, _dropProviders);
    if (phase == 2 || phase == 3) {
        [_dropProviders release];
        _dropProviders = nil;
    }
    return operation & info.draggingSourceOperationMask;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return [self mineDrop:info phase:0]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return [self mineDrop:info phase:1]; }
- (void)draggingExited:(id<NSDraggingInfo>)info { [self mineDrop:info phase:2]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info { return [self mineDrop:info phase:3] != NSDragOperationNone; }
- (void)mineSetHoverTracking:(BOOL)enabled {
    if (enabled == (_hoverArea != nil)) return;
    if (enabled) {
        _hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
            owner:self userInfo:nil];
        [self addTrackingArea:_hoverArea];
    } else {
        [self removeTrackingArea:_hoverArea];
        [_hoverArea release];
        _hoverArea = nil;
    }
}
- (void)mouseMoved:(NSEvent *)event {
    if (!_hoverArea) { [super mouseMoved:event]; return; }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (_callbacks.mouse) _callbacks.mouse(_context,p.x,p.y,3,event.modifierFlags,0);
}
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event {
    if (_hoverArea && _callbacks.mouse) _callbacks.mouse(_context,0,0,4,event.modifierFlags,0);
}
- (void)mineDispatchMouseX:(double)x y:(double)y phase:(unsigned)phase {
    if(_callbacks.mouse)_callbacks.mouse(_context,x,y,phase,0,1);
}
- (void)mineSetAccessibilityNodes:(NSArray *)nodes {
    if (nodes != _accessibilityNodes) { [_accessibilityNodes release]; _accessibilityNodes = [nodes copy]; }
}
- (NSArray *)accessibilityChildren {
    return [_accessibilityNodes arrayByAddingObjectsFromArray:self.subviews] ?: self.subviews;
}
- (id)accessibilityAttributeValue:(NSString *)attribute {
    return [attribute isEqual:@"AXChildren"] ? self.accessibilityChildren : [super accessibilityAttributeValue:attribute];
}
- (void)dealloc {
    [_hoverArea release];
    [_dropProviders release];
    [_accessibilityNodes release];[liveHostingViews removeObject:self];
    if(_callbacks.release)_callbacks.release(_context);[super dealloc];
}
@end
@interface MineHostingAccessibilityElement : NSAccessibilityElement {
  @public __weak NSView *host;
    NSRect bounds;
    unsigned options;
    NSArray *actions;
    void *context;
    int (*action)(void *, const char *);
    void (*destroy)(void *);
}
@end
@implementation MineHostingAccessibilityElement
- (NSRect)accessibilityFrame {
    NSView *view = host;
    NSRect rect = view ? [view convertRect:bounds toView:nil] : bounds;
    return view.window ? [view.window convertRectToScreen:rect] : rect;
}
- (void)setInitialAccessibilityFocus:(BOOL)focused { [super setAccessibilityFocused:focused]; }
- (void)setAccessibilityFocused:(BOOL)focused {
    BOOL changed = self.isAccessibilityFocused != !!focused;
    [super setAccessibilityFocused:focused];
    if (changed && action) action(context, focused ? "MineFocusGained" : "MineFocusLost");
}
- (BOOL)accessibilityPerformPress { return action && action(context,"AXPress"); }
- (BOOL)accessibilityPerformIncrement { return action && action(context,"AXIncrement"); }
- (BOOL)accessibilityPerformDecrement { return action && action(context,"AXDecrement"); }
- (void)accessibilityPerformAction:(NSString *)name { if (action) action(context,name.UTF8String); }
- (NSArray *)accessibilityActionNames { return actions ?: @[]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if ([attribute isEqual:@"AXSelected"]) return @((options & 1) != 0);
    return [super accessibilityAttributeValue:attribute];
}
- (void)dealloc { [actions release]; if (destroy) destroy(context); [super dealloc]; }
@end
static NSString *accessibilityString(const char *value) {
    return value ? [NSString stringWithUTF8String:value] : nil;
}
void *mine_hosting_accessibility_element(void *surface, CGRect bounds, const char *role,
    const char *label, const char *value, const char *hint, const char *identifier, unsigned options,
    void *context, int (*action)(void *, const char *), void (*destroy)(void *)) {
    MineHostingAccessibilityElement *element = [MineHostingAccessibilityElement new];
    element->host = (id)surface;
    element->bounds = bounds;
    element->options = options;
    element->context = context;
    element->action = action;
    element->destroy = destroy;
    element.accessibilityParent = (id)surface;
    element.accessibilityRole = accessibilityString(role);
    element.accessibilityLabel = accessibilityString(label);
    element.accessibilityValue = accessibilityString(value);
    element.accessibilityHelp = accessibilityString(hint);
    element.accessibilityIdentifier = accessibilityString(identifier);
    [element setInitialAccessibilityFocus:(options & 2) != 0];
    return element;
}
void mine_hosting_accessibility_children(void *pointer, const void *const *children, size_t count) {
    NSMutableArray *nodes = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) [nodes addObject:(id)children[i]];
    id parent = (id)pointer;
    if ([parent isKindOfClass:MineHostingSurface.class]) [parent mineSetAccessibilityNodes:nodes];
    else {
        [(NSAccessibilityElement *)parent setAccessibilityChildren:nodes];
        for (NSAccessibilityElement *node in nodes) node.accessibilityParent = parent;
    }
}
void mine_hosting_accessibility_names(void *pointer, const char *const *names, size_t count) {
    MineHostingAccessibilityElement *element = (id)pointer;
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) [values addObject:accessibilityString(names[i]) ?: @""];
    [element->actions release];
    element->actions = [values copy];
}
void *mine_hosting_surface_create(void *context,MineHostingCallbacks callbacks) {
    return [[MineHostingSurface alloc] initWithRootContext:context callbacks:callbacks];
}
void mine_hosting_surface_drag_handler(void *surface,MineHostingDragHandler handler) {
    [(MineHostingSurface *)surface mineSetDragHandler:handler];
}
void mine_hosting_surface_menu_handler(void *surface,MineHostingMenuHandler handler) {
    [(MineHostingSurface *)surface mineSetMenuHandler:handler];
}
void mine_hosting_surface_drop_handler(void *surface, MineHostingDropHandler handler) {
    [(MineHostingSurface *)surface mineSetDropHandler:handler];
}
void mine_hosting_surface_command_handler(void *surface, MineHostingCommandHandler handler) {
    [(MineHostingSurface *)surface mineSetCommandHandler:handler];
}
void mine_hosting_surface_release(void *surface){[(id)surface release];}
void mine_hosting_surface_invalidate(void *surface){[(NSView *)surface setNeedsDisplay:YES];}
void mine_hosting_surface_snapshot(void *surface,uint32_t *pixels,unsigned width,unsigned height) {
    NSView *view=surface;view.frame=NSMakeRect(0,0,width,height);
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithBorrowedPixels:pixels width:width height:height backingScale:1];
    NSGraphicsContext *prior=[NSGraphicsContext.currentContext retain];
    [NSGraphicsContext setCurrentContext:context];
    @try{[view mineDrawTreeInContext:context];}
    @finally{[NSGraphicsContext setCurrentContext:prior];[prior release];}
}
void mine_hosting_surface_mouse(void *surface,double x,double y,unsigned phase) {
    [(MineHostingSurface *)surface mineDispatchMouseX:x y:y phase:phase];
}
void mine_hosting_request_focus(void *surface, int focused) {
    NSView *view = surface;
    if (focused) {
        if (view.window.firstResponder != view) [view.window makeFirstResponder:view];
    } else if (view.window.firstResponder == view) {
        [view.window makeFirstResponder:nil];
    }
}
@interface MineHostingWork:NSObject {@public void *_context;void(*_work)(void*);void(*_release)(void*);}
- (void)execute:(id)unused;
@end
@implementation MineHostingWork
- (void)execute:(id)unused {(void)unused;if(_work){void(*work)(void*)=_work;_work=NULL;work(_context);}}
- (void)dealloc {if(_release)_release(_context);[super dealloc];}
@end
void mine_hosting_surface_set_hover_tracking(void *surface, int enabled) {
    [(MineHostingSurface *)surface mineSetHoverTracking:enabled != 0];
}
void mine_hosting_enqueue(void *context,void(*work)(void*),void(*release)(void*)) {
    MineHostingWork *request=[MineHostingWork new];request->_context=context;request->_work=work;request->_release=release;
    [NSRunLoop.mainRunLoop performSelector:@selector(execute:) target:request argument:nil order:0 modes:@[NSRunLoopCommonModes]];
    [request release];
}
int mine_hosting_is_main_thread(void){return NSThread.isMainThread;}
int mine_swiftui_platform_layout_direction(void){NSString *language=[[NSLocale preferredLanguages]firstObject];return [NSLocale characterDirectionForLanguage:language]==NSLocaleLanguageDirectionRightToLeft;}
int mine_hosting_dark_appearance(void *surface) {
    NSAppearance *appearance = surface ? [(NSView *)surface effectiveAppearance] :
                                        NSApplication.sharedApplication.effectiveAppearance;
    NSAppearanceName name = appearance.name;
    return [name isEqual:NSAppearanceNameDarkAqua] || [name isEqual:NSAppearanceNameVibrantDark] ||
           [name isEqual:NSAppearanceNameAccessibilityHighContrastDarkAqua] ||
           [name isEqual:NSAppearanceNameAccessibilityHighContrastVibrantDark];
}
os_log_t mine_hosting_runtime_issues_log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.apple.runtime-issues", "SwiftUI"); });
    return log;
}
void mine_hosting_set_appearance(void *surface, int scheme) {
    NSView *view = surface;
    view.appearance = scheme < 0 ? nil : [NSAppearance appearanceNamed:
        (scheme ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
}

void *mine_hosting_font(const char *name, double size, double weight, int design, int digits, int italic) {
    NSString *family = name ? [NSString stringWithUTF8String:name] : nil;
    if (!family && !design && !digits && italic <= 0)
        return [[NSFont systemFontOfSize:size weight:weight] retain];
    static NSMutableDictionary *cache;
    NSArray *key = @[family ?: @"", @(size), @(weight), @(design), @(digits), @(italic)];
    @synchronized(MineHostingSurface.class) {
        NSFont *cached = cache[key];
        if (cached) return [cached retain];
        NSFont *font = family ? [NSFont fontWithName:family size:size] : nil;
        if (design == 1) family = @"serif";
        if (design == 2) family = @".SF NS Rounded";
        if (design == 3) family = @".SF NS Mono";
        if (design == 2 || design == 3) font = [NSFont fontWithName:family size:size];
        if (design == 3 && !font) family = @"monospace";
        if (!font) {
            if (design == 1 || design == 3) {
                NSFontDescriptor *descriptor = [NSFontDescriptor fontDescriptorWithFontAttributes:
                    @{NSFontFamilyAttribute:family,NSFontTraitsAttribute:@{NSFontWeightTrait:@(weight)}}];
                font = [NSFont fontWithDescriptor:descriptor size:size];
            }
            if (!font) font = [NSFont systemFontOfSize:size weight:weight];
        }
        if (weight && (name || design == 2 || design == 3)) {
            NSFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorByAddingAttributes:
                @{NSFontTraitsAttribute:@{NSFontWeightTrait:@(weight)}}];
            font = [NSFont fontWithDescriptor:descriptor size:size] ?: font;
        }
        if (italic >= 0 && font) {
            NSFontManager *manager = NSFontManager.sharedFontManager;
            font = (italic ? [manager convertFont:font toHaveTrait:NSItalicFontMask] :
                             [manager convertFont:font toNotHaveTrait:NSItalicFontMask]) ?: font;
        }
        if (digits && font) {
            NSFontDescriptor *descriptor = font.fontDescriptor;
            NSArray *previous = [descriptor objectForKey:NSFontFeatureSettingsAttribute];
            NSMutableArray *features = [NSMutableArray array];
            for (NSDictionary *entry in previous)
                if (![entry[NSFontFeatureTypeIdentifierKey] isEqual:@6]) [features addObject:entry];
            [features addObject:@{NSFontFeatureTypeIdentifierKey:@6,NSFontFeatureSelectorIdentifierKey:@0}];
            descriptor = [descriptor fontDescriptorByAddingAttributes:
                @{NSFontFeatureSettingsAttribute:features}];
            font = [NSFont fontWithDescriptor:descriptor size:size] ?: font;
        }
        if (!font) return NULL;
        if (!cache) cache = [NSMutableDictionary new];
        if (cache.count >= 128) [cache removeAllObjects];
        cache[key] = font;
        return [font retain];
    }
}

static void setTextColor(NSMutableDictionary *attributes, NSString *key, MineHostingTextColor color) {
    if (color.isSet)
        attributes[key] = [NSColor colorWithSRGBRed:color.red green:color.green blue:color.blue alpha:color.alpha];
}

void mine_hosting_append_text(void *owner, const char *bytes, size_t length, void *font,
                              const MineHostingTextRunStyle *style) {
    NSString *string = [[[NSString alloc] initWithBytes:bytes length:length
                                               encoding:NSUTF8StringEncoding] autorelease];
    if (!string.length || !font) return;
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithObject:(id)font forKey:NSFontAttributeName];
    setTextColor(attributes, NSForegroundColorAttributeName, style->foreground);
    setTextColor(attributes, NSBackgroundColorAttributeName, style->background);
    if (style->underline) {
        attributes[NSUnderlineStyleAttributeName] = @(style->underline);
        setTextColor(attributes, NSUnderlineColorAttributeName, style->underlineColor);
    }
    if (style->strikethrough) {
        attributes[NSStrikethroughStyleAttributeName] = @(style->strikethrough);
        setTextColor(attributes, NSStrikethroughColorAttributeName, style->strikethroughColor);
    }
    if (style->spacing && isfinite(style->spacing))
        attributes[NSKernAttributeName] = @(style->spacing);
    if (style->baselineOffset && isfinite(style->baselineOffset))
        attributes[NSBaselineOffsetAttributeName] = @(style->baselineOffset);
    NSAttributedString *run = [[[NSAttributedString alloc] initWithString:string attributes:attributes] autorelease];
    [(NSMutableAttributedString *)owner appendAttributedString:run];
}

@interface MineHostingTextLines : NSObject {
  @public
    NSMutableArray *lines, *sizes;
    NSSize measured;
    double spacing, firstBaseline, lastBaseline;
    int alignment;
}
@end
@implementation MineHostingTextLines
- (instancetype)init {
    if ((self = [super init])) { lines = [NSMutableArray new]; sizes = [NSMutableArray new]; }
    return self;
}
- (void)dealloc {
    [lines release]; [sizes release]; [super dealloc];
}
@end

static NSAttributedString *truncatedLine(NSAttributedString *text, NSDictionary *fallback,
                                         CGFloat width, int truncation) {
    NSMutableAttributedString *line = [[text mutableCopy] autorelease];
    NSString *string = line.string;
    for (NSUInteger i = string.length; i > 0; i--) {
        unichar c = [string characterAtIndex:i - 1];
        if (c == '\r' || mineTextHardBreak(c))
            [line replaceCharactersInRange:NSMakeRange(i - 1,1) withString:@" "];
    }
    NSUInteger insertion = truncation == 0 ? 0 : truncation == 1 ? line.length / 2 : line.length;
    if (insertion && insertion < line.length)
        insertion = [line.string rangeOfComposedCharacterSequenceAtIndex:insertion].location;
    NSDictionary *attributes = insertion < line.length ?
        [line attributesAtIndex:insertion effectiveRange:NULL] : line.length ?
        [line attributesAtIndex:line.length - 1 effectiveRange:NULL] : fallback;
    NSAttributedString *ellipsis = [[[NSAttributedString alloc] initWithString:@"…" attributes:attributes] autorelease];
    CGFloat ellipsisWidth = ellipsis.size.width;
    if (width >= 0 && ellipsisWidth > width)
        return [line attributedSubstringFromRange:NSMakeRange(0,0)];
    BOOL before = truncation != 0;
    while (width >= 0 && line.length && line.size.width + ellipsisWidth > width) {
        NSUInteger index = insertion && (before || insertion == line.length) ? insertion - 1 : insertion;
        NSRange cut = [line.string rangeOfComposedCharacterSequenceAtIndex:index];
        [line deleteCharactersInRange:cut];
        insertion = cut.location;
        if (truncation == 1) before = !before;
    }
    [line insertAttributedString:ellipsis atIndex:insertion];
    return line;
}

void *mine_hosting_text_layout(void *owner, void *baseFont, double width, MineHostingTextLayout settings) {
    NSAttributedString *text = owner;
    NSString *string = text.string;
    NSFont *font = baseFont;
    MineHostingTextLines *result = [MineHostingTextLines new];
    result->alignment = settings.alignment;
    result->spacing = isfinite(settings.spacing) ? MAX(0,settings.spacing) : 0;
    if (!string.length) return result;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceCharacterSet;
    NSUInteger start = 0, end = 0;
    BOOL trailingBreak = NO;
    NSDictionary *fallback = @{NSFontAttributeName:font};
    do {
        NSUInteger lastBreak = start, stop = start;
        while (stop < string.length) {
            unichar character = [string characterAtIndex:stop];
            if (character == '\r' || mineTextHardBreak(character)) break;
            stop++;
        }
        BOOL lastLine = settings.lineLimit && result->lines.count + 1 == settings.lineLimit;
        end = stop;
        if (width >= 0 && !lastLine && stop > start &&
            [text attributedSubstringFromRange:NSMakeRange(start,stop-start)].size.width > width) {
            end = start;
            while (end < stop) {
                NSRange cluster = [string rangeOfComposedCharacterSequenceAtIndex:end];
                NSUInteger next = NSMaxRange(cluster);
                CGFloat measure = [text attributedSubstringFromRange:NSMakeRange(start,next-start)].size.width;
                if (end > start && measure > width) {
                    if (lastBreak > start) end = lastBreak;
                    break;
                }
                end = next;
                if ([spaces characterIsMember:[string characterAtIndex:end - 1]]) lastBreak = end;
            }
        }
        NSAttributedString *part = [text attributedSubstringFromRange:NSMakeRange(start,end-start)];
        if (lastLine && (stop < string.length || (width >= 0 && part.size.width > width))) {
            part = [text attributedSubstringFromRange:NSMakeRange(start,string.length-start)];
            part = truncatedLine(part,fallback,width,settings.truncation);
        }
        NSSize size = part.length ? part.size : NSMakeSize(0,ceil(font.ascender-font.descender+font.leading));
        __block CGFloat ascent = part.length ? 0 : font.ascender;
        if (part.length) {
            [part enumerateAttributesInRange:NSMakeRange(0,part.length)
                                     options:0 usingBlock:^(NSDictionary *attributes, NSRange range, BOOL *stop) {
                NSFont *runFont = attributes[NSFontAttributeName] ?: font;
                CGFloat shift = [attributes[NSBaselineOffsetAttributeName] doubleValue];
                ascent = MAX(ascent, runFont.ascender + shift);
            }];
        }
        if (result->lines.count) result->measured.height += result->spacing;
        else result->firstBaseline = ascent;
        result->lastBaseline = result->measured.height + ascent;
        result->measured.height += size.height;
        result->measured.width = MAX(result->measured.width, size.width);
        [result->lines addObject:part];
        [result->sizes addObject:[NSValue valueWithSize:size]];
        if (lastLine) break;
        trailingBreak = end == stop && stop < string.length;
        if (trailingBreak) {
            if ([string characterAtIndex:end] == '\r' && end + 1 < string.length &&
                [string characterAtIndex:end + 1] == '\n') end++;
            end++;
        }
        start = end;
    } while (start < string.length || trailingBreak);
    if (width >= 0) result->measured.width = MIN(width,result->measured.width);
    return result;
}

void mine_hosting_text_layout_size(void *layout, double *width, double *height) {
    MineHostingTextLines *text = layout;
    *width = text ? text->measured.width : 0;
    *height = text ? text->measured.height : 0;
}
void mine_hosting_text_layout_baselines(void *layout, double *first, double *last) {
    MineHostingTextLines *text = layout;
    *first = text ? text->firstBaseline : 0;
    *last = text ? text->lastBaseline : 0;
}

void mine_hosting_text_layout_draw(void *layout, double x, double y, double width, double height,
                                   double r, double g, double b, double a, double opacity) {
    MineHostingTextLines *text = layout;
    if (!text || width <= 0 || height <= 0 || opacity <= 0) return;
    NSColor *inherited = r < 0 ? NSColor.labelColor : [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    NSGraphicsContext *context = NSGraphicsContext.currentContext;
    [context saveGraphicsState];
    @try {
        NSRectClip(NSMakeRect(x,y,width,height));
        for (NSUInteger i=0; i<text->lines.count; i++) {
            NSAttributedString *line = text->lines[i];
            NSSize size = [text->sizes[i] sizeValue];
            double left = x + MAX(0,width-size.width)*(text->alignment==1?.5:text->alignment==2?1:0);
            if (line.length) {
                NSMutableAttributedString *styled = [[line mutableCopy] autorelease];
                [line enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0,line.length)
                                  options:0 usingBlock:^(NSColor *ink, NSRange range, BOOL *stop) {
                    if (ink && opacity == 1) return;
                    ink = ink ?: inherited;
                    [styled addAttribute:NSForegroundColorAttributeName
                                    value:[ink colorWithAlphaComponent:ink.alphaComponent*opacity] range:range];
                }];
                if (opacity != 1) {
                    for (NSString *key in @[NSBackgroundColorAttributeName, NSUnderlineColorAttributeName,
                                             NSStrikethroughColorAttributeName]) {
                        [line enumerateAttribute:key inRange:NSMakeRange(0,line.length)
                                          options:0 usingBlock:^(NSColor *color, NSRange range, BOOL *stop) {
                            if (color) [styled addAttribute:key
                                value:[color colorWithAlphaComponent:color.alphaComponent*opacity] range:range];
                        }];
                    }
                }
                [styled drawInRect:NSMakeRect(left,y,width-(left-x),size.height)];
            }
            y += size.height + text->spacing;
        }
    } @finally { [context restoreGraphicsState]; }
}

/* Break only on complete composed character clusters. Metrics/drawing use the same
 * shared NSFont/NSString backend. No fixed character width or split UTF16 surrogate. */
static NSArray *textLines(const char *bytes,size_t length,double width,NSFont *font,NSSize *size) {
    NSString *text=[[[NSString alloc]initWithBytes:bytes length:length encoding:NSUTF8StringEncoding]autorelease];
    if(!text)text=@"";
    NSMutableArray *lines=[NSMutableArray array];NSMutableString *line=[NSMutableString string];
    NSDictionary *attributes=@{NSFontAttributeName:font};double widest=0;
    for(NSUInteger i=0;i<text.length;) {
        NSRange range=[text rangeOfComposedCharacterSequenceAtIndex:i];NSString *cluster=[text substringWithRange:range];i=NSMaxRange(range);
        if([cluster isEqual:@"\n"]||[cluster isEqual:@"\r"]||[cluster isEqual:@"\r\n"]){[lines addObject:[NSString stringWithString:line]];[line setString:@""];continue;}
        NSString *next=[line stringByAppendingString:cluster];double measured=[next sizeWithAttributes:attributes].width;
        if(width>=0 && measured>width && line.length){[lines addObject:[NSString stringWithString:line]];[line setString:cluster];}
        else[line appendString:cluster];
    }
    if(text.length)[lines addObject:[NSString stringWithString:line]];
    for(NSString *s in lines){double measured=[s sizeWithAttributes:attributes].width;if(measured>widest)widest=measured;}
    *size=NSMakeSize(widest,ceil(font.ascender-font.descender+font.leading)*lines.count);return lines;
}
void mine_hosting_measure_text(const char *bytes,size_t length,double width,double fontSize,double *outWidth,double *outHeight){
    NSSize size; textLines(bytes,length,width,[NSFont systemFontOfSize:fontSize],&size);*outWidth=size.width;*outHeight=size.height;
}
void mine_hosting_draw_text_rgba(const char *bytes,size_t length,double x,double y,double width,double height,double fontSize,double r,double g,double b,double a){
    NSFont *font=[NSFont systemFontOfSize:fontSize];NSSize size;NSArray *lines=textLines(bytes,length,width,font,&size);
    NSColor *color=r<0?[NSColor.labelColor colorWithAlphaComponent:a<0?1:a]:[NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    NSDictionary *attributes=@{NSFontAttributeName:font,NSForegroundColorAttributeName:color};
    double lineHeight=ceil(font.ascender-font.descender+font.leading);
    [NSGraphicsContext saveGraphicsState];NSRectClip(NSMakeRect(x,y,width,height));
    for(NSString *line in lines){[line drawAtPoint:NSMakePoint(x,y) withAttributes:attributes];y+=lineHeight;}
    [NSGraphicsContext restoreGraphicsState];
}
void mine_hosting_draw_text(const char *bytes,size_t length,double x,double y,double width,double height,double fontSize){
    mine_hosting_draw_text_rgba(bytes,length,x,y,width,height,fontSize,-1,-1,-1,1);
}
void mine_hosting_draw_switch(double x, double y, double scale, int on, double red, double green, double blue, double alpha) {
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, 32*scale, 18*scale)
                                                         xRadius:9*scale yRadius:9*scale];
    NSColor *color = on ? [NSColor colorWithCalibratedRed:red green:green blue:blue alpha:alpha] :
                          [NSColor colorWithCalibratedWhite:0.56 alpha:alpha];
    [color setFill]; [track fill];
    [[NSColor colorWithCalibratedWhite:1 alpha:alpha] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + (on ? 16 : 2)*scale, y + 2*scale, 14*scale, 14*scale)] fill];
}
void mine_hosting_draw_button(double x,double y,double width,double height,int pressed,double radius,
                              double red,double green,double blue,double alpha){
    NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,y,width,height) xRadius:radius yRadius:radius];
    NSColor *color = pressed ? NSColor.selectedControlColor : NSColor.controlColor;
    if (alpha >= 0) {
        double shade = pressed ? .8 : 1;
        color = [NSColor colorWithCalibratedRed:red*shade green:green*shade blue:blue*shade alpha:alpha];
    }
    [color setFill]; [path fill];
    [NSColor.separatorColor setStroke];[path stroke];
}
void mine_hosting_draw_focus(double x,double y,double width,double height) {
    if (width <= 0 || height <= 0) return;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,y,width,height) xRadius:4 yRadius:4];
    [NSColor.selectedControlColor setStroke];
    path.lineWidth = 2;
    [path stroke];
}
void mine_hosting_fill_rect(double x,double y,double width,double height,double r,double g,double b,double a){
    if(width<=0||height<=0||a<=0)return;
    [[NSColor colorWithSRGBRed:r green:g blue:b alpha:a] setFill];
    NSRectFillUsingOperation(NSMakeRect(x,y,width,height),NSCompositeSourceOver);
}
typedef struct { NSBezierPath *path; NSPoint origin; } MineHostingPath;
static NSPoint pathPoint(MineHostingPath *context, CGPoint point) {
    return NSMakePoint(context->origin.x+point.x,context->origin.y+point.y);
}
static void appendPathElement(void *info, const CGPathElement *element) {
    MineHostingPath *context = info;
    NSBezierPath *path = context->path;
    switch (element->type) {
    case kCGPathElementMoveToPoint:
        [path moveToPoint:pathPoint(context,element->points[0])];
        break;
    case kCGPathElementAddLineToPoint:
        [path lineToPoint:pathPoint(context,element->points[0])];
        break;
    case kCGPathElementAddQuadCurveToPoint: {
        NSPoint start = path.currentPoint, control = pathPoint(context,element->points[0]);
        NSPoint end = pathPoint(context,element->points[1]);
        [path curveToPoint:end controlPoint1:NSMakePoint((start.x+2*control.x)/3,(start.y+2*control.y)/3)
                 controlPoint2:NSMakePoint((end.x+2*control.x)/3,(end.y+2*control.y)/3)];
        break;
    }
    case kCGPathElementAddCurveToPoint:
        [path curveToPoint:pathPoint(context,element->points[2])
             controlPoint1:pathPoint(context,element->points[0])
             controlPoint2:pathPoint(context,element->points[1])];
        break;
    case kCGPathElementCloseSubpath:
        [path closePath];
        break;
    }
}
static NSBezierPath *hostingPath(CGPathRef geometry, double x, double y, int evenOdd) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    MineHostingPath context = {path,NSMakePoint(x,y)};
    CGPathApply(geometry,&context,appendPathElement);
    path.windingRule = evenOdd ? NSEvenOddWindingRule : NSNonZeroWindingRule;
    return path;
}
void mine_hosting_fill_path(CGPathRef geometry, double x, double y, int evenOdd, int antialias,
                            double r, double g, double b, double a) {
    if (!geometry || CGPathIsEmpty(geometry) || a <= 0) return;
    NSBezierPath *path = hostingPath(geometry,x,y,evenOdd);
    NSColor *color = r < 0 ? [NSColor.labelColor colorWithAlphaComponent:a] :
                            [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    [color setFill];
    [path fill];
}
void mine_hosting_draw_effect(MineHostingEffect effect, CGRect bounds, void *context,
                               void (*content)(void *), void (*mask)(void *)) {
    if (!content) return;
    NSColor *color = [NSColor colorWithSRGBRed:effect.red green:effect.green blue:effect.blue alpha:effect.alpha];
    struct mine_ui_gpu_effect command = {effect.radius,effect.offsetX,effect.offsetY,effect.kind,color.minePixel,effect.options};
    void (^drawMask)(void) = nil;
    if (mask) drawMask = ^{ mask(context); };
    [NSGraphicsContext.currentContext mineDrawEffect:command inRect:bounds
                                             content:^{ content(context); } mask:drawMask];
}
void mine_hosting_draw_clipped(CGPathRef geometry, double x, double y, int evenOdd,
                               void *context, void (*content)(void *)) {
    if (!geometry || CGPathIsEmpty(geometry) || !content) return;
    NSGraphicsContext *graphics = NSGraphicsContext.currentContext;
    [graphics saveGraphicsState];
    @try {
        [hostingPath(geometry,x,y,evenOdd) addClip];
        content(context);
    } @finally { [graphics restoreGraphicsState]; }
}
void mine_hosting_draw_color_function(void *function, const float *uniforms, const uint8_t *lanes, size_t count,
                                      CGRect bounds, void *context, void (*content)(void *)) {
    if (!content) return;
    const struct mine_color_program *program = [(id)function mineColorProgram];
    if (!program || count != program->uniform_count || (count && memcmp(lanes,program->uniform_lanes,count))) return;
    [NSGraphicsContext.currentContext mineDrawColorFunction:program uniforms:uniforms count:count
                                                     inRect:bounds content:^{ content(context); }];
}
void mine_hosting_draw_projective(const double *forward, CGRect bounds, void *context, void (*content)(void *)) {
    if (forward && content)
        [NSGraphicsContext.currentContext mineDrawProjective:forward inRect:bounds content:^{ content(context); }];
}
void mine_hosting_draw_transformed(double a, double b, double c, double d, double tx, double ty,
                                   void *context, void (*content)(void *)) {
    if (!content) return;
    NSGraphicsContext *graphics = NSGraphicsContext.currentContext;
    [graphics saveGraphicsState];
    @try {
        [graphics mineSetTransform:(NSAffineTransformStruct){a,b,c,d,tx,ty} append:YES];
        content(context);
    } @finally { [graphics restoreGraphicsState]; }
}
void mine_hosting_draw_gradient(CGPathRef geometry, double x, double y, int evenOdd, unsigned mode, unsigned options,
                                double cx, double cy, double ax, double ay, double denominator,
                                const MineHostingGradientStop *values, size_t count) {
    if (!geometry || CGPathIsEmpty(geometry) || !count || count > SIZE_MAX / sizeof(struct mine_ui_gpu_gradient_stop)) return;
    struct mine_ui_gpu_gradient_stop local[8];
    struct mine_ui_gpu_gradient_stop *stops = count <= 8 ? local : malloc(count*sizeof(*stops));
    if (!stops) return;
    @try {
        for (size_t i = 0; i < count; ++i)
            stops[i] = (struct mine_ui_gpu_gradient_stop){values[i].location,values[i].red,values[i].green,values[i].blue,values[i].alpha};
        struct mine_ui_gpu_gradient gradient = {cx+x,cy+y,ax,ay,denominator,mode,options};
        mineDrawCanvasGradient(hostingPath(geometry,x,y,evenOdd),&gradient,stops,count);
    } @finally { if (stops != local) free(stops); }
}
double mine_hosting_drawing_scale(void) {
    NSAffineTransformStruct transform = NSGraphicsContext.currentContext.mineCanvas.transform;
    return fmax(1, fmax(hypot(transform.m11,transform.m12),hypot(transform.m21,transform.m22)));
}
void mine_hosting_draw_cg_image(const void *image, CGRect bounds, double opacity) {
    NSImage *bitmap = [[[NSImage alloc] initWithCGImage:(CGImageRef)image size:bounds.size] autorelease];
    [bitmap drawInRect:bounds fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:opacity
        respectFlipped:YES hints:nil];
}
void mine_hosting_draw_image(void *image,double x,double y,double width,double height,double opacity){
    if(!image||width<=0||height<=0||opacity<=0)return;
    [(NSImage *)image drawInRect:NSMakeRect(x,y,width,height) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:opacity];
}
void *mine_hosting_bundle_image(const char *name, void *bundle) {
    return name ? [NSImage mineImageNamed:@(name) inBundle:(NSBundle *)bundle] : nil;
}
void *mine_hosting_shader_library(void *bundle, void *data) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLLibrary> library = nil;
    if (device && data) {
        NSData *bytes = (NSData *)data;
        dispatch_data_t contents = dispatch_data_create(bytes.bytes, bytes.length, NULL,
                                                        DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        if (contents) {
            library = [device newLibraryWithData:contents error:NULL];
            dispatch_release(contents);
        }
    } else if (device && bundle) {
        library = [device newDefaultLibraryWithBundle:(NSBundle *)bundle error:NULL];
    }
    [device release];
    return library;
}
void *mine_hosting_shader_function(void *library, const char *name) {
    id<MTLFunction> function = [(id<MTLLibrary>)library newFunctionWithName:@(name)];
    if (function.functionType == MTLFunctionTypeVisible) return function;
    [function release];
    return NULL;
}
/* Shapes go through NSBezierPath so a window GPU context and a CPU bitmap context
 * share the same AppKit paint path. An empty node is not a shape. */
void mine_hosting_draw_shape(int kind,double x,double y,double width,double height,double r,double g,double b,double a){
    if(width<=0||height<=0||a<=0)return;
    NSRect rect=NSMakeRect(x,y,width,height);
    NSBezierPath *path=kind==2?[NSBezierPath bezierPathWithOvalInRect:rect]:
        kind==3?[NSBezierPath bezierPathWithRoundedRect:rect xRadius:MIN(width,height)/2 yRadius:MIN(width,height)/2]:
        [NSBezierPath bezierPathWithRect:rect];
    NSColor *color=r<0?[NSColor.labelColor colorWithAlphaComponent:a]:[NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
    [color setFill];
    [path fill];
}
@interface MineHostingWatch:NSObject {@public void *object,*context;void(*notify)(void*);void(*release)(void*);}@end
@implementation MineHostingWatch @end
static NSMutableArray *hostingWatches;
void mine_hosting_watch_object(void *object,void *context,void(*notify)(void*),void(*release)(void*)){
    if(!object||!context||!notify)return;
    if(!hostingWatches)hostingWatches=[NSMutableArray new];
    MineHostingWatch *watch=[MineHostingWatch new];
    watch->object=object;watch->context=context;watch->notify=notify;watch->release=release;
    [hostingWatches addObject:watch];[watch release];
}
void mine_hosting_unwatch_object(void *object,void *context){
    for(MineHostingWatch *watch in [hostingWatches copy])if(watch->object==object&&watch->context==context){
        void(*release)(void*)=watch->release;watch->release=NULL;watch->notify=NULL;
        [hostingWatches removeObject:watch];if(release)release(context);
    }
}
void mine_hosting_note_object_will_change(void *object){
    if(!object)return;
    NSMutableArray *matched=[NSMutableArray array];
    for(MineHostingWatch *watch in hostingWatches)if(watch->object==object)[matched addObject:watch];
    NSArray *views=[liveHostingViews.allObjects copy];
    if(!matched.count&&!views.count){[views release];return;}
    void (^fire)(void)=^{
        for(MineHostingWatch *watch in matched)if(watch->notify)watch->notify(watch->context);
        for(MineHostingSurface *view in views)[view setNeedsDisplay:YES];
    };
    if(NSThread.isMainThread)fire();
    else dispatch_async(dispatch_get_main_queue(),fire);
    [views release];
}
@interface MineDefaultsWatch:NSObject {@public void *store,*context;void(*notify)(void*);void(*release)(void*);}@end
@implementation MineDefaultsWatch
- (void)dealloc { if (release) release(context); [super dealloc]; }
@end
static NSMutableArray *defaultsWatches;
static id defaultsToken;
static void ensureDefaultsObserver(void){
    if(defaultsToken)return;
    defaultsToken=[[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note){
        id store=note.object;
        void (^fire)(void)=^{
            NSArray *snapshot=[defaultsWatches copy];
            for(MineDefaultsWatch *watch in snapshot)
                if(watch->store==(void *)store && watch->notify)watch->notify(watch->context);
            [snapshot release];
        };
        if(NSThread.isMainThread)fire();
        else dispatch_async(dispatch_get_main_queue(),fire);
    }];
    [defaultsToken retain];
}
void mine_hosting_watch_defaults(void *store,void *context,void(*notify)(void*),void(*release)(void*)){
    if(!store||!context||!notify)return;
    if(!defaultsWatches)defaultsWatches=[NSMutableArray new];
    for(MineDefaultsWatch *watch in defaultsWatches)if(watch->store==store&&watch->context==context){
        if(release)release(context);
        return;
    }
    ensureDefaultsObserver();
    MineDefaultsWatch *watch=[MineDefaultsWatch new];
    watch->store=store;watch->context=context;watch->notify=notify;watch->release=release;
    [defaultsWatches addObject:watch];[watch release];
}
void mine_hosting_unwatch_defaults(void *store,void *context){
    NSArray *snapshot=[defaultsWatches copy];
    for(MineDefaultsWatch *watch in snapshot)if(watch->store==store&&watch->context==context){
        watch->notify=NULL;
        [defaultsWatches removeObject:watch];
    }
    [snapshot release];
}
