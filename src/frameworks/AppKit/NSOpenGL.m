/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineCanvas.h"
#include <mine/opengl_abi.h>
#import <objc/runtime.h>
#include <math.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>

static char viewContextKey;
static _Thread_local NSOpenGLContext *currentContext;
static pthread_key_t contextKey;
static pthread_once_t contextKeyOnce=PTHREAD_ONCE_INIT;
static void releaseContext(void *value) {
    currentContext=nil;
    [(NSOpenGLContext *)value release];
}
static void createContextKey(void) {
    if (pthread_key_create(&contextKey,releaseContext)) abort();
}
static void rememberCurrentContext(NSOpenGLContext *next) {
    NSOpenGLContext *previous=currentContext;
    if (next==previous) return;
    pthread_once(&contextKeyOnce,createContextKey);
    [next retain];
    if (pthread_setspecific(contextKey,next)) {
        [next release];
        mineRaise(NSInternalInconsistencyException,@"Unable to store the current OpenGL context");
    }
    currentContext=next;
    [previous release];
}
static void checkGL(CGLError error) {
    if (error!=kCGLNoError)
        mineRaise(NSInternalInconsistencyException,[NSString stringWithFormat:@"OpenGL: %s",CGLErrorString(error)]);
}
@implementation NSOpenGLPixelFormat {
    CGLPixelFormatObj _format;
}
- (instancetype)initWithAttributes:(const NSOpenGLPixelFormatAttribute *)attributes {
    if ((self=[super init])) {
        GLint count=0;
        if (CGLChoosePixelFormat((const CGLPixelFormatAttribute *)attributes,&_format,&count)!=kCGLNoError || !count) {
            [self release];return nil;
        }
    }
    return self;
}
- (instancetype)initWithCGLPixelFormatObj:(CGLPixelFormatObj)format {
    if (!format) { [self release];return nil; }
    if ((self=[super init])) _format=CGLRetainPixelFormat(format);
    return self;
}
- (CGLPixelFormatObj)CGLPixelFormatObj { return _format; }
- (GLint)numberOfVirtualScreens { return _format ? 1 : 0; }
- (void)getValues:(GLint *)values forAttribute:(NSOpenGLPixelFormatAttribute)attribute forVirtualScreen:(GLint)screen {
    checkGL(CGLDescribePixelFormat(_format,screen,(CGLPixelFormatAttribute)attribute,values));
}
- (void)dealloc { CGLReleasePixelFormat(_format);[super dealloc]; }
@end

@interface NSOpenGLContext () {
    CGLContextObj _context;
    NSOpenGLPixelFormat *_pixelFormat;
    __weak NSView *_view;
    NSImage *_frameImage;
    uint64_t _frameSerial;
    BOOL _presentQueued;
    NSUInteger _displayDepth;
}
- (NSImage *)mineFrameImage;
- (void)mineFrameReady:(id)unused;
- (void)mineBeginDisplay;
- (void)mineEndDisplay;
- (void)mineUpdateAllowDirect:(BOOL)allowed;
@end
@implementation NSOpenGLContext
- (instancetype)initWithFormat:(NSOpenGLPixelFormat *)format shareContext:(NSOpenGLContext *)share {
    if ((self=[super init])) {
        if (!format || CGLCreateContext(format.CGLPixelFormatObj,share.CGLContextObj,&_context)!=kCGLNoError) {
            [self release];return nil;
        }
        _pixelFormat=[format retain];
    }
    return self;
}
- (instancetype)initWithCGLContextObj:(CGLContextObj)context {
    if (!context) { [self release];return nil; }
    if ((self=[super init])) {
        _context=CGLRetainContext(context);
        _pixelFormat=[[NSOpenGLPixelFormat alloc]initWithCGLPixelFormatObj:CGLGetPixelFormat(_context)];
    }
    return self;
}
- (CGLContextObj)CGLContextObj { return _context; }
- (NSOpenGLPixelFormat *)pixelFormat { return _pixelFormat; }
+ (NSOpenGLContext *)currentContext {
    NSOpenGLContext *context=currentContext;
    return context && context->_context==CGLGetCurrentContext() ? context : nil;
}
+ (void)clearCurrentContext {
    checkGL(CGLSetCurrentContext(NULL));
    rememberCurrentContext(nil);
}
- (void)makeCurrentContext {
    checkGL(CGLSetCurrentContext(_context));
    rememberCurrentContext(self);
}
- (NSView *)view { return _view; }
- (void)setView:(NSView *)view {
    if (view && ![view isKindOfClass:NSView.class]) mineRaise(NSInvalidArgumentException,@"Invalid OpenGL view");
    if (_view==view) { if (view) [self update];return; }
    [self retain];
    @try {
        NSView *old=_view;
        if (old && objc_getAssociatedObject(old,&viewContextKey)==self)
            objc_setAssociatedObject(old,&viewContextKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        _view=nil;
        checkGL(mine_cgl_drawable(_context,0,0,0));
        [_frameImage release];_frameImage=nil;
        [old setNeedsDisplay:YES];
        if (view) {
            NSOpenGLContext *previous=objc_getAssociatedObject(view,&viewContextKey);
            if (previous && previous!=self) [previous clearDrawable];
            _view=view;
            objc_setAssociatedObject(view,&viewContextKey,self,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self update];[view setNeedsDisplay:YES];
        }
    } @finally { [self release]; }
}
- (void)clearDrawable { self.view=nil; }
- (void)update { [self mineUpdateAllowDirect:YES]; }
- (void)mineUpdateAllowDirect:(BOOL)allowed {
    NSView *view=_view;
    if (!view) return;
    BOOL best=![view isKindOfClass:NSOpenGLView.class] || [(NSOpenGLView *)view wantsBestResolutionOpenGLSurface];
    NSSize size=best ? [view convertSizeToBacking:view.bounds.size] : [view convertSize:view.bounds.size toView:nil];
    if (!isfinite(size.width) || !isfinite(size.height) || size.width>INT_MAX || size.height>INT_MAX)
        mineRaise(NSInvalidArgumentException,@"Invalid OpenGL drawable dimensions");
    int width=size.width>1 ? (int)ceil(size.width) : 1;
    int height=size.height>1 ? (int)ceil(size.height) : 1;
    NSWindow *window=view.window;
    NSRect rect=[view convertRect:view.bounds toView:nil];
    CGFloat backing=best?window.backingScaleFactor:1;
    BOOL eligible=allowed && window.visible && view.isOpaque && !view.wantsLayer &&
        !view.hiddenOrHasHiddenAncestor && window.alphaValue==1 && NSEqualRects(view.visibleRect,view.bounds) &&
        isfinite(backing) && backing>=1 && backing<=8 && fabs(backing-round(backing))<.000001;
    for(NSView *ancestor=view;eligible && ancestor;ancestor=ancestor.superview)if(ancestor.alphaValue!=1)eligible=NO;
    CGFloat coordinates[]={rect.origin.x,window.frame.size.height-NSMaxY(rect),rect.size.width,rect.size.height};
    for(unsigned i=0;i<4;i++)if(!isfinite(coordinates[i]) || fabs(coordinates[i]-round(coordinates[i]))>.000001 || fabs(coordinates[i])>INT_MAX)eligible=NO;
    BOOL before=mine_cgl_direct(_context);
    if(eligible) {
        int result=mine_cgl_window(_context,window.windowNumber,(int)lround(coordinates[0]),(int)lround(coordinates[1]),
            (int)lround(coordinates[2]),(int)lround(coordinates[3]),(int)lround(backing),1);
        if(result<0)checkGL((CGLError)-result);
    } else {
        int result = mine_cgl_window(_context, window.windowNumber, 0, 0, width, height, 1, 0);
        if (result < 0) checkGL((CGLError)-result);
    }
    if(before!=mine_cgl_direct(_context)) {
        [_frameImage release];_frameImage=nil;
        [view setNeedsDisplay:YES];
    }
}
- (void)flushBuffer {
    checkGL(CGLFlushDrawable(_context));
    if(mine_cgl_direct(_context))return; // A swap commits only the GPU child.
    if (NSThread.isMainThread && _displayDepth) return; // This draw is composited below.
    @synchronized(self) {
        if (!_view || _presentQueued) return;
        _presentQueued=YES;
    }
    [self performSelectorOnMainThread:@selector(mineFrameReady:) withObject:nil waitUntilDone:NO];
}
- (void)mineFrameReady:(id)unused {
    @synchronized(self) { _presentQueued=NO; }
    [_view setNeedsDisplay:YES];
}
- (void)mineBeginDisplay { ++_displayDepth; }
- (void)mineEndDisplay { --_displayDepth; }
- (NSImage *)mineFrameImage {
    int32_t width=0,height=0;uint64_t serial=0;
    if (mine_cgl_copy_frame(_context,NULL,0,&width,&height,&serial)!=1) return nil;
    if (_frameImage && serial==_frameSerial) return _frameImage;
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)width*height*sizeof(uint32_t)];
    if (mine_cgl_copy_frame(_context,data.mutableBytes,data.length/sizeof(uint32_t),&width,&height,&serial)!=1) {
        [self mineFrameReady:nil];return nil;
    }
    NSImage *image=[NSImage mineImageWithPremultipliedPixels:data.bytes width:width height:height];
    if (!image) mineRaise(NSInternalInconsistencyException,@"Could not create OpenGL frame image");
    [image retain];[_frameImage release];_frameImage=image;_frameSerial=serial;
    return image;
}
- (void)setValues:(const GLint *)values forParameter:(NSOpenGLContextParameter)parameter {
    checkGL(CGLSetParameter(_context,(CGLContextParameter)parameter,values));
}
- (void)getValues:(GLint *)values forParameter:(NSOpenGLContextParameter)parameter {
    checkGL(CGLGetParameter(_context,(CGLContextParameter)parameter,values));
}
- (void)dealloc {
    mine_cgl_drawable(_context,0,0,0);
    CGLReleaseContext(_context);[_pixelFormat release];[_frameImage release];[super dealloc];
}
@end

@interface NSOpenGLView () {
    NSOpenGLPixelFormat *_pixelFormat;
    NSOpenGLContext *_openGLContext;
    BOOL _bestResolution,_prepared;
}
- (void)minePrepareOpenGL;
- (void)mineReshapeOpenGL;
@end
@implementation NSOpenGLView
+ (NSOpenGLPixelFormat *)defaultPixelFormat {
    NSOpenGLPixelFormatAttribute attributes[]={NSOpenGLPFADoubleBuffer,NSOpenGLPFAWindow,
        NSOpenGLPFAColorSize,24,NSOpenGLPFAAlphaSize,8,NSOpenGLPFADepthSize,24,0};
    return [[[NSOpenGLPixelFormat alloc] initWithAttributes:attributes] autorelease];
}
- (instancetype)initWithFrame:(NSRect)frame { return [self initWithFrame:frame pixelFormat:self.class.defaultPixelFormat]; }
- (instancetype)initWithFrame:(NSRect)frame pixelFormat:(NSOpenGLPixelFormat *)format {
    if ((self=[super initWithFrame:frame])) {
        _pixelFormat=[(format ?: self.class.defaultPixelFormat) retain];
        if (!_pixelFormat) { [self release];return nil; }
    }
    return self;
}
- (NSOpenGLPixelFormat *)pixelFormat { return _pixelFormat; }
- (void)setPixelFormat:(NSOpenGLPixelFormat *)format {
    if (format==_pixelFormat) return;
    [format retain];[_pixelFormat release];_pixelFormat=format;[self clearGLContext];
}
- (NSOpenGLContext *)openGLContext {
    if (!_openGLContext && _pixelFormat)
        _openGLContext=[[NSOpenGLContext alloc] initWithFormat:_pixelFormat shareContext:nil];
    if (_openGLContext.view!=self) [_openGLContext setView:self];
    return _openGLContext;
}
- (void)setOpenGLContext:(NSOpenGLContext *)context {
    if (context==_openGLContext) return;
    [context retain];[_openGLContext clearDrawable];[_openGLContext release];
    _openGLContext=context;_prepared=NO;[context setView:self];self.needsDisplay=YES;
}
- (void)clearGLContext { self.openGLContext=nil; }
- (BOOL)wantsBestResolutionOpenGLSurface { return _bestResolution; }
- (void)setWantsBestResolutionOpenGLSurface:(BOOL)value {
    if (_bestResolution==value) return;
    _bestResolution=value;
    if (_openGLContext) [self update];
    if (_prepared) [self mineReshapeOpenGL];
    self.needsDisplay=YES;
}
- (BOOL)isOpaque { return YES; }
- (void)prepareOpenGL {}
- (void)reshape {} // Cocoa's default callback intentionally does nothing.
- (void)update { [_openGLContext update]; }
- (void)minePrepareOpenGL {
    if (!_prepared) {
        _prepared=YES;[self prepareOpenGL];[self reshape];
    }
}
- (void)mineReshapeOpenGL {
    NSOpenGLContext *context=self.openGLContext;
    CGLContextObj c=CGLRetainContext(context.CGLContextObj);
    if (!c) return;
    checkGL(CGLLockContext(c));
    @try { [context makeCurrentContext];[self reshape]; }
    @finally { CGLUnlockContext(c);CGLReleaseContext(c); }
}
- (void)mineFrameDidChange {
    [super mineFrameDidChange];
    [self update];
    if (_prepared) [self mineReshapeOpenGL];
}
- (void)setBounds:(NSRect)bounds {
    if (NSEqualRects(bounds,self.bounds)) return;
    [super setBounds:bounds];[self update];if (_prepared) [self mineReshapeOpenGL];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) { [_openGLContext setView:self];[self update];if (_prepared) [self mineReshapeOpenGL]; }
    else [_openGLContext clearDrawable];
}
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    if (_bestResolution && _openGLContext) {
        [self update];
        if (_prepared) [self mineReshapeOpenGL];
    }
}
- (void)renewGState { [self update];[super renewGState]; }
- (void)dealloc {
    [_openGLContext clearDrawable];[_openGLContext release];[_pixelFormat release];[super dealloc];
}
@end
BOOL mineDrawOpenGLView(NSView *view,NSRect dirty) {
    if (![view isKindOfClass:NSOpenGLView.class]) return NO;
    NSOpenGLView *glView=(id)view;
    NSOpenGLContext *context=glView.openGLContext;
    if (!context) return YES;
    NSGraphicsContext *drawing=NSGraphicsContext.currentContext;
    MineCanvas canvas=[drawing mineCanvas];
    NSRect rectangle=[drawing mineWindowRectToDevice:[view convertRect:view.bounds toView:nil]];
    BOOL direct=!canvas.mask && !canvas.gpuMask && canvas.transform.m12==0 && canvas.transform.m21==0 &&
        NSEqualRects(NSIntersectionRect(rectangle,canvas.clip),rectangle) && NSEqualRects(NSIntersectionRect(rectangle,canvas.baseClip),rectangle);
    [context mineUpdateAllowDirect:direct];
    CGLContextObj c=CGLRetainContext(context.CGLContextObj);
    checkGL(CGLLockContext(c));
    @try {
        [context makeCurrentContext];[context mineBeginDisplay];
        @try { [glView minePrepareOpenGL];[view drawRect:dirty]; }
        @finally { [context mineEndDisplay]; }
    } @finally { CGLUnlockContext(c);CGLReleaseContext(c); }
    return YES;
}
void mineCompositeOpenGLView(NSView *view) {
    NSOpenGLContext *context=objc_getAssociatedObject(view,&viewContextKey);
    if (!context) return;
    if(mine_cgl_direct(context.CGLContextObj)) {
        [NSColor.clearColor setFill];NSRectFill(view.bounds);return;
    }
    NSImage *image=[context mineFrameImage];
    if (image) [image drawInRect:view.bounds];
    else { [NSColor.blackColor setFill];NSRectFill(view.bounds); }
}
