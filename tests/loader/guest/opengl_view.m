/* SPDX-License-Identifier: MIT -- GLSL, window pixels and guest-thread rendering. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface GLFrameView : NSOpenGLView {
    GLuint _program,_texture,_vertices,_packBuffer,_readTexture,_readFBO;
    GLint _position;
    int _workerDone;
}
@property NSUInteger preparations,reshapes;
@property(readonly) BOOL workerDone;
- (void)renderPattern;
- (void)releaseGLObjects;
@end
static GLuint shader(GLenum type,const char *source) {
    GLuint object=glCreateShader(type);CHECK(object);glShaderSource(object,1,&source,NULL);glCompileShader(object);
    GLint ok=0;glGetShaderiv(object,GL_COMPILE_STATUS,&ok);
    if(!ok) { char log[1024];glGetShaderInfoLog(object,sizeof(log),NULL,log);fprintf(stderr,"GLSL: %s\n",log); }
    CHECK(ok);return object;
}
@implementation GLFrameView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)workerDone { return __atomic_load_n(&_workerDone,__ATOMIC_ACQUIRE); }
- (void)prepareOpenGL {
    CHECK(NSThread.isMainThread && NSOpenGLContext.currentContext==self.openGLContext);++_preparations;
    GLuint vertex=shader(GL_VERTEX_SHADER,"#version 120\nattribute vec2 position;varying vec2 uv;void main(){uv=position*0.5+0.5;gl_Position=vec4(position,0.0,1.0);}");
    GLuint fragment=shader(GL_FRAGMENT_SHADER,"#version 120\nuniform sampler2D image;varying vec2 uv;void main(){gl_FragColor=texture2D(image,uv);}");
    _program=glCreateProgram();glAttachShader(_program,vertex);glAttachShader(_program,fragment);glLinkProgram(_program);
    GLint ok=0;glGetProgramiv(_program,GL_LINK_STATUS,&ok);CHECK(ok);glDeleteShader(vertex);glDeleteShader(fragment);
    _position=glGetAttribLocation(_program,"position");CHECK(_position>=0);glUseProgram(_program);
    GLint sampler=glGetUniformLocation(_program,"image");CHECK(sampler>=0);glUniform1i(sampler,0);
    const GLfloat positions[]={-1,-1,1,-1,-1,1,1,1};
    glGenBuffers(1,&_vertices);glBindBuffer(GL_ARRAY_BUFFER,_vertices);glBufferData(GL_ARRAY_BUFFER,sizeof(positions),positions,GL_STATIC_DRAW);
    const unsigned char colors[]={255,0,0,255,0,255,0,255,0,0,255,255,255,255,0,255};
    glGenTextures(1,&_texture);glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,_texture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,2,2,0,GL_RGBA,GL_UNSIGNED_BYTE,colors);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    const uint32_t black=0xff000000;
    glGenTextures(1,&_readTexture);glBindTexture(GL_TEXTURE_2D,_readTexture);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,1,1,0,GL_RGBA,GL_UNSIGNED_BYTE,&black);
    glGenFramebuffers(1,&_readFBO);glBindFramebuffer(GL_FRAMEBUFFER,_readFBO);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,_readTexture,0);
    CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE);glBindFramebuffer(GL_FRAMEBUFFER,0);
    glGenBuffers(1,&_packBuffer);glBindBuffer(GL_PIXEL_PACK_BUFFER,_packBuffer);glBufferData(GL_PIXEL_PACK_BUFFER,1024,NULL,GL_STATIC_DRAW);glBindBuffer(GL_PIXEL_PACK_BUFFER,0);
    CHECK(glGetError()==GL_NO_ERROR);
}
- (void)reshape {
    CHECK(NSOpenGLContext.currentContext==self.openGLContext);++_reshapes;
    NSRect backing=[self convertRectToBacking:self.bounds];glViewport(0,0,backing.size.width,backing.size.height);
    [super reshape];
}
- (void)renderPattern {
    CHECK(NSOpenGLContext.currentContext==self.openGLContext);
    glBindFramebuffer(GL_FRAMEBUFFER,0);glUseProgram(_program);glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,_texture);
    glBindBuffer(GL_ARRAY_BUFFER,_vertices);glVertexAttribPointer(_position,2,GL_FLOAT,GL_FALSE,0,NULL);glEnableVertexAttribArray(_position);
    glDisable(GL_DITHER);glDrawArrays(GL_TRIANGLE_STRIP,0,4);
    glBindFramebuffer(GL_READ_FRAMEBUFFER,_readFBO);glBindBuffer(GL_PIXEL_PACK_BUFFER,_packBuffer);
    glPixelStorei(GL_PACK_ALIGNMENT,8);glPixelStorei(GL_PACK_ROW_LENGTH,17);glPixelStorei(GL_PACK_SKIP_ROWS,2);glPixelStorei(GL_PACK_SKIP_PIXELS,3);
    GLenum before=glGetError();if(before)fprintf(stderr,"OpenGL before flush: 0x%x\n",before);CHECK(before==GL_NO_ERROR);
    [self.openGLContext flushBuffer];
    GLenum after=glGetError();if(after)fprintf(stderr,"OpenGL after flush: 0x%x\n",after);CHECK(after==GL_NO_ERROR);
    GLint value;glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING,&value);CHECK(value==(GLint)_readFBO);
    glGetIntegerv(GL_FRAMEBUFFER_BINDING,&value);CHECK(!value);
    glGetIntegerv(GL_READ_BUFFER,&value);CHECK(value==GL_COLOR_ATTACHMENT0);
    glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING,&value);CHECK(value==(GLint)_packBuffer);
    glGetIntegerv(GL_PACK_ALIGNMENT,&value);CHECK(value==8);
    glGetIntegerv(GL_PACK_ROW_LENGTH,&value);CHECK(value==17);
    glGetIntegerv(GL_PACK_SKIP_ROWS,&value);CHECK(value==2);
    glGetIntegerv(GL_PACK_SKIP_PIXELS,&value);CHECK(value==3);
    glBindFramebuffer(GL_READ_FRAMEBUFFER,0);glBindBuffer(GL_PIXEL_PACK_BUFFER,0);
    glPixelStorei(GL_PACK_ALIGNMENT,4);glPixelStorei(GL_PACK_ROW_LENGTH,0);glPixelStorei(GL_PACK_SKIP_ROWS,0);glPixelStorei(GL_PACK_SKIP_PIXELS,0);
    CHECK(glGetError()==GL_NO_ERROR);
}
- (void)drawRect:(NSRect)dirty { if(!self.workerDone) [self renderPattern]; }
- (void)renderWorker:(id)unused {
    @autoreleasepool {
        CHECK(!NSThread.isMainThread);NSOpenGLContext *context=self.openGLContext;CGLContextObj c=context.CGLContextObj;
        CHECK(CGLLockContext(c)==kCGLNoError);[context makeCurrentContext];
        const unsigned char colors[]={0,255,255,255,255,0,255,255,255,255,255,255,0,0,0,255};
        glBindTexture(GL_TEXTURE_2D,_texture);glTexSubImage2D(GL_TEXTURE_2D,0,0,0,2,2,GL_RGBA,GL_UNSIGNED_BYTE,colors);
        [self renderPattern];__atomic_store_n(&_workerDone,1,__ATOMIC_RELEASE);
        CHECK(CGLUnlockContext(c)==kCGLNoError);
        CHECK(CGLGetCurrentContext()==c && NSOpenGLContext.currentContext==context);
    }
}
- (void)keyDown:(NSEvent *)event {
    CHECK(NSOpenGLContext.currentContext==self.openGLContext);
    CHECK([event.characters isEqual:@"w"] && NSEqualSizes(self.window.frame.size,NSMakeSize(96,72)));
    [NSThread detachNewThreadSelector:@selector(renderWorker:) toTarget:self withObject:nil];
}
- (void)releaseGLObjects {
    NSOpenGLContext *context=self.openGLContext;CGLContextObj c=context.CGLContextObj;CHECK(CGLLockContext(c)==kCGLNoError);
    [context makeCurrentContext];glDeleteBuffers(1,&_vertices);glDeleteBuffers(1,&_packBuffer);
    glDeleteFramebuffers(1,&_readFBO);glDeleteTextures(1,&_readTexture);glDeleteTextures(1,&_texture);glDeleteProgram(_program);
    CHECK(CGLUnlockContext(c)==kCGLNoError);[NSOpenGLContext clearCurrentContext];[self clearGLContext];
}
@end
@interface GLBackground : NSView @end
@implementation GLBackground
- (void)drawRect:(NSRect)dirty { [[NSColor colorWithSRGBRed:.25 green:.25 blue:.25 alpha:1] setFill];NSRectFill(self.bounds); }
@end
@interface GLWindowDelegate : NSObject <NSWindowDelegate>
@property BOOL closed;
@property(assign) GLFrameView *view;
@end
@implementation GLWindowDelegate
- (void)windowWillClose:(NSNotification *)note {
    CHECK(_view.workerDone && _view.preparations==1 && _view.reshapes>=2);
    _closed=YES;[NSApp stop:nil];
}
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSOpenGLPixelFormatAttribute invalid[]={0x7ffffffe,0};CHECK(![[NSOpenGLPixelFormat alloc] initWithAttributes:invalid]);
        NSOpenGLPixelFormat *format=[NSOpenGLView defaultPixelFormat];CHECK(format.numberOfVirtualScreens==1);
        GLint value=0;[format getValues:&value forAttribute:NSOpenGLPFADoubleBuffer forVirtualScreen:0];CHECK(value==1);
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,64,48) styleMask:NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;
        window.title=@"OpenGL frame probe";
        GLBackground *background=[[[GLBackground alloc] initWithFrame:NSMakeRect(0,0,64,48)] autorelease];window.contentView=background;
        GLFrameView *view=[[[GLFrameView alloc] initWithFrame:NSMakeRect(8,8,48,32) pixelFormat:format] autorelease];CHECK(view);
        view.wantsBestResolutionOpenGLSurface=YES;view.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [background addSubview:view];
        NSPoint point=NSMakePoint(-2,3);CHECK(NSEqualPoints([view convertPointFromBacking:[view convertPointToBacking:point]],point));
        CHECK(NSEqualRects([view convertRectFromBacking:[view convertRectToBacking:view.bounds]],view.bounds));
        value=1;[view.openGLContext setValues:&value forParameter:NSOpenGLCPSwapInterval];
        value=2;CHECK(CGLSetParameter(view.openGLContext.CGLContextObj,kCGLCPSwapInterval,&value)==kCGLBadValue);
        [view.openGLContext getValues:&value forParameter:NSOpenGLCPSwapInterval];CHECK(value==1);
        value=0;[view.openGLContext setValues:&value forParameter:NSOpenGLCPSwapInterval];
        GLWindowDelegate *delegate=[GLWindowDelegate new];delegate.view=view;window.delegate=delegate;
        CHECK([window makeFirstResponder:view]);[window makeKeyAndOrderFront:nil];[NSApp run];
        CHECK(delegate.closed);[view releaseGLObjects];window.delegate=nil;[delegate release];[window release];
    }
    puts("opengl-view:GLSL window pixels resize worker swap and GL state preservation");return 0;
}
