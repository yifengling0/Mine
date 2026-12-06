/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/NSViewController.h>
#import <AppKit/NSWindowController.h>
@implementation NSViewController {
    NSView *_view;
    NSArray *_top;
    NSStoryboard *_storyboard;
    NSURL *_storyboardViewNib;
    NSDictionary *_storyboardViewObjects;
    NSMutableArray *_childControllers;
    __weak NSViewController *_parentController;
    BOOL _loading;
}
- (instancetype)init {
    return [self initWithNibName:nil bundle:nil];
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if ((self = [super init])) {
        _nibName = [name copy];
        _nibBundle = [bundle retain];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [self initWithNibName:[c decodeObjectForKey:@"NSNibName"] bundle:nil])) {
        self.title = [c decodeObjectForKey:@"NSTitle"];
        self.representedObject = [c decodeObjectForKey:@"NSRepresentedObject"];
        NSView *v = [c decodeObjectForKey:@"NSView"];
        if (v)
            self.view = v;
    }
    return self;
}
- (BOOL)isViewLoaded {
    return _view != nil;
}
- (void)mineSetStoryboard:(NSStoryboard *)storyboard viewNib:(NSURL *)url
            externalObjects:(NSDictionary *)objects bundle:(NSBundle *)bundle {
    [_storyboard release];
    _storyboard = [storyboard retain];
    [_storyboardViewNib release];
    _storyboardViewNib = [url retain];
    [_nibBundle release];
    _nibBundle = [bundle retain];
    NSMutableDictionary *external = [NSMutableDictionary dictionary];
    for (NSString *key in objects) {
        id object = objects[key];
        external[key] = object == self ? NSNull.null : object;
    }
    [_storyboardViewObjects release];
    _storyboardViewObjects = [external copy];
}
- (NSView *)view {
    if (!_view && !_loading) {
        _loading = YES;
        @try {
            [self loadView];
        } @finally {
            _loading = NO;
        }
        if (_view)
            [self viewDidLoad];
    }
    return _view;
}
- (void)setView:(NSView *)v {
    if (v == _view)
        return;
    [v retain];
    [_view mineSetOwnerController:nil];
    [_view release];
    _view = v;
    [_view mineSetOwnerController:self];
    if (v && !_loading)
        [self viewDidLoad];
}
- (void)loadView {
    NSBundle *bundle = _nibBundle ?: [NSBundle bundleForClass:self.class];
    NSString *name = _nibName ?: NSStringFromClass(self.class);
    if (!_nibName && ![bundle URLForResource:name withExtension:@"nib"]) {
        self.view = [[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
        return;
    }
    NSArray *top = nil;
    BOOL ok;
    if (_storyboardViewNib) {
        NSMutableDictionary *external = [NSMutableDictionary dictionary];
        for (NSString *key in _storyboardViewObjects) {
            id object = _storyboardViewObjects[key];
            external[key] = object == NSNull.null ? self : object;
        }
        NSNib *nib = [[[NSNib alloc] mineInitWithURL:_storyboardViewNib bundle:bundle] autorelease];
        ok = [nib mineInstantiateWithOwner:self externalObjects:external topLevelObjects:&top];
    } else {
        ok = [bundle loadNibNamed:name owner:self topLevelObjects:&top];
    }
    if (ok && !_view)
        for (id candidate in top)
            if ([candidate isKindOfClass:NSView.class]) {
                self.view = candidate;
                break;
            }
    if (!ok || !_view)
        mineRaise(NSInternalInconsistencyException, @"View controller could not load its nib view");
    [_top release];
    _top = [top copy];
}
- (void)viewDidLoad {
}
- (void)viewWillAppear {
}
- (void)viewDidAppear {
}
- (void)viewWillDisappear {
}
- (void)viewDidDisappear {
}
- (void)viewWillLayout {
}
- (void)viewDidLayout {
}
- (void)updateViewConstraints {
}
- (NSViewController *)parentViewController { return _parentController; }
- (NSArray *)childViewControllers { return _childControllers ? [[_childControllers copy] autorelease] : @[]; }
- (void)addChildViewController:(NSViewController *)child {
    [self insertChildViewController:child atIndex:_childControllers.count];
}
- (void)insertChildViewController:(NSViewController *)child atIndex:(NSInteger)index {
    if (!child || index < 0 || (NSUInteger)index > _childControllers.count)
        mineRaise(NSInvalidArgumentException, @"Invalid child view controller or index");
    for (NSViewController *ancestor = self; ancestor; ancestor = ancestor.parentViewController)
        if (child == ancestor) mineRaise(NSInvalidArgumentException, @"A child view controller cannot be its own ancestor");
    if (child.parentViewController)
        mineRaise(NSInvalidArgumentException, @"View controller already has a parent");
    if (!_childControllers) _childControllers = [NSMutableArray new];
    [_childControllers insertObject:child atIndex:index];
    child->_parentController = self;
}
- (void)removeChildViewControllerAtIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _childControllers.count)
        mineRaise(NSRangeException, @"Child view controller index out of range");
    ((NSViewController *)_childControllers[index])->_parentController = nil;
    [_childControllers removeObjectAtIndex:index];
}
- (void)removeFromParentViewController {
    NSViewController *parent = self.parentViewController;
    if (parent) {
        NSUInteger index = [parent.childViewControllers indexOfObjectIdenticalTo:self];
        if (index != NSNotFound) [parent removeChildViewControllerAtIndex:index];
    }
}
- (void)dealloc {
    [_childControllers release];
    [_view mineSetOwnerController:nil];
    [_view release];
    [_top release];
    [_nibName release];
    [_nibBundle release];
    [_storyboardViewObjects release];
    [_storyboardViewNib release];
    [_storyboard release];
    [_representedObject release];
    [_title release];
    [super dealloc];
}
@end
@implementation NSWindowController {
    NSWindow *_window;
    NSString *_path, *_windowFrameAutosaveName;
    NSArray *_top;
    NSStoryboard *_storyboard;
    __weak id _owner, _document;
    BOOL _loading, _ownsNib, _shouldCloseDocument;
}
- (void)mineSetStoryboard:(NSStoryboard *)storyboard {
    [_storyboard release];
    _storyboard = [storyboard retain];
}
- (instancetype)init {
    return [self initWithWindow:nil];
}
- (void)mineInitializeWindowController {
    _shouldCascadeWindows=YES;
    _ownsNib=YES;
}
- (instancetype)initWithWindow:(NSWindow *)w {
    if ((self = [super init])) {
        [self mineInitializeWindowController];
        [self setWindow:w];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])) {
        [self mineInitializeWindowController];
        // A nib connects the window and other outlets after decoding the
        // complete graph. The responder's initializer must not load a nib or
        // create another controller/window while those connections are pending.
    }
    return self;
}
- (instancetype)initWithWindowNibName:(NSString *)name {
    return [self initWithWindowNibName:name owner:self];
}
- (instancetype)initWithWindowNibName:(NSString *)name owner:(id)owner {
    if ((self = [self initWithWindow:nil])) {
        _windowNibName = [name copy];
        _ownsNib = owner == self;
        _owner = owner;
    }
    return self;
}
- (instancetype)initWithWindowNibPath:(NSString *)path owner:(id)owner {
    if ((self = [self initWithWindowNibName:nil owner:owner]))
        _path = [path copy];
    return self;
}
- (id)owner {
    return _ownsNib ? self : _owner;
}
- (NSString *)windowNibPath {
    if (_path)
        return _path;
    NSString *name = self.windowNibName;
    if (!name)
        return nil;
    NSString *type = [name.pathExtension isEqual:@"nib"] ? nil : @"nib";
    NSBundle *bundle = [NSBundle bundleForClass:[self.owner class] ?: self.class];
    return [bundle pathForResource:name ofType:type] ?:
        [NSBundle.mainBundle pathForResource:name ofType:type];
}
- (BOOL)isWindowLoaded {
    return _window != nil;
}
- (NSWindow *)window {
    if (!_window && !_loading && (self.windowNibName || _path)) {
        _loading = YES;
        @try {
            [self windowWillLoad];
            id document=self.document;
            if([document respondsToSelector:@selector(windowControllerWillLoadNib:)])
                [document windowControllerWillLoadNib:self];
            [self loadWindow];
            if (_window) {
                [self windowDidLoad];
                document=self.document;
                if([document respondsToSelector:@selector(windowControllerDidLoadNib:)])
                    [document windowControllerDidLoadNib:self];
            }
        } @finally {
            _loading = NO;
        }
    }
    return _window;
}
- (NSString *)windowFrameAutosaveName {
    return _windowFrameAutosaveName ?: @"";
}
- (void)setWindowFrameAutosaveName:(NSString *)name {
    if (name && ![name isKindOfClass:NSString.class])
        mineRaise(NSInvalidArgumentException, @"Invalid window frame autosave name");
    NSString *copy = [(name ?: @"") copy];
    [_windowFrameAutosaveName release];
    _windowFrameAutosaveName = copy;
    // Setting controller metadata must not cause lazy nib loading.
    if (_window)
        [_window setFrameAutosaveName:copy];
}
- (void)setWindow:(NSWindow *)w {
    if (_window == w)
        return;
    [w retain];
    // A live old window must relinquish this name before its replacement can
    // claim it. Preserve a name explicitly changed on the window itself.
    if (_windowFrameAutosaveName.length &&
        [_window.frameAutosaveName isEqual:_windowFrameAutosaveName])
        [_window setFrameAutosaveName:@""];
    if (_window.windowController == self)
        _window.windowController = nil;
    [_window release];
    _window = w;
    if (w) {
        NSWindowController *old = w.windowController;
        if (old && old != self)
            old.window = nil;
        w.windowController = self;
        w.releasedWhenClosed = NO;
        if (_windowFrameAutosaveName)
            [w setFrameAutosaveName:_windowFrameAutosaveName];
    }
}
- (void)loadWindow {
    NSString *p = self.windowNibPath;
    if (!p) {
        NSLog(@"Unable to locate window nib %@ for %@", self.windowNibName, NSStringFromClass([self.owner class]));
        return;
    }
    NSNib *nib = [[[NSNib alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p]] autorelease];
    NSArray *top = nil;
    if (![nib instantiateWithOwner:self.owner topLevelObjects:&top])
        mineRaise(NSInternalInconsistencyException, @"Window controller could not load its nib");
    if (!_window)
        for (id obj in top)
            if ([obj isKindOfClass:NSWindow.class]) {
                self.window = obj;
                break;
            }
    if (!_window)
        mineRaise(NSInternalInconsistencyException, @"Window nib has no window");
    [_top release];
    _top = [top copy];
}
- (void)windowWillLoad {
}
- (void)windowDidLoad {
}
- (NSViewController *)contentViewController { return self.window.contentViewController; }
- (void)setContentViewController:(NSViewController *)controller { self.window.contentViewController = controller; }
- (id)document {
    return _document;
}
- (void)setDocument:(id)doc {
    _document = doc;
}
- (void)setDocumentEdited:(BOOL)dirtyFlag {
    if (_window) [_window setDocumentEdited:dirtyFlag];
}
- (BOOL)shouldCloseDocument {
    return _shouldCloseDocument;
}
- (void)setShouldCloseDocument:(BOOL)flag {
    _shouldCloseDocument = flag;
}
- (void)dismissController:(id)sender {
    (void)sender;
    [self close];
}
- (NSString *)windowTitleForDocumentDisplayName:(NSString *)s {
    return s;
}
- (void)synchronizeWindowTitleWithDocumentName {
    if ([_document respondsToSelector:NSSelectorFromString(@"displayName")])
        self.window.title =
            [self windowTitleForDocumentDisplayName:[_document valueForKey:@"displayName"]];
    if ([_document respondsToSelector:NSSelectorFromString(@"fileURL")]) {
        NSURL *url = [_document valueForKey:@"fileURL"];
        if ([url isKindOfClass:NSURL.class]) self.window.representedURL = url;
    }
}
- (void)showWindow:(id)sender {
    [self.window makeKeyAndOrderFront:sender];
}
- (void)close {
    [_window close];
}
- (void)dealloc {
    if (_window.windowController == self)
        _window.windowController = nil;
    [_window release];
    [_path release];
    [_windowFrameAutosaveName release];
    [_top release];
    [_windowNibName release];
    [_storyboard release];
    [super dealloc];
}
@end
