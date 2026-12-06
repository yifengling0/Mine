/* SPDX-License-Identifier: MIT -- real typed Metal descriptor storage. */
#import <Metal/Metal.h>
#import "RenderPassStorage.h"
static void badIndex(void){[[NSException exceptionWithName:NSRangeException reason:@"Metal color attachment index outside 0..7" userInfo:nil]raise];}
@implementation MTLTextureDescriptor {
    BOOL _allowGPUOptimizedContents;
}
@synthesize textureType=_textureType,pixelFormat=_pixelFormat,width=_width,height=_height,depth=_depth,mipmapLevelCount=_mipmapLevelCount,sampleCount=_sampleCount,arrayLength=_arrayLength,resourceOptions=_resourceOptions,usage=_usage,storageMode=_storageMode,allowGPUOptimizedContents=_allowGPUOptimizedContents;
- (void)setResourceOptions:(NSUInteger)options {
    _resourceOptions=options;
    _storageMode=(options&MTLResourceStorageModeMask)>>MTLResourceStorageModeShift;
}
- (void)setStorageMode:(NSUInteger)mode {
    _storageMode=mode;
    _resourceOptions=(_resourceOptions&~MTLResourceStorageModeMask)|(mode<<MTLResourceStorageModeShift);
}
- (NSUInteger)cpuCacheMode {
    return (_resourceOptions&MTLResourceCPUCacheModeMask)>>MTLResourceCPUCacheModeShift;
}
- (void)setCpuCacheMode:(NSUInteger)mode {
    _resourceOptions=(_resourceOptions&~MTLResourceCPUCacheModeMask)|(mode<<MTLResourceCPUCacheModeShift);
}
- (NSUInteger)hazardTrackingMode {
    return (_resourceOptions&MTLResourceHazardTrackingModeMask)>>MTLResourceHazardTrackingModeShift;
}
- (void)setHazardTrackingMode:(NSUInteger)mode {
    _resourceOptions=(_resourceOptions&~MTLResourceHazardTrackingModeMask)|(mode<<MTLResourceHazardTrackingModeShift);
}
- (instancetype)init {
    if ((self = [super init])) {
        _textureType = MTLTextureType2D;
        _width = _height = _depth = _mipmapLevelCount = _sampleCount = _arrayLength = 1;
        _usage = MTLTextureUsageShaderRead;
        _allowGPUOptimizedContents = YES;
    }
    return self;
}
+ (instancetype)texture2DDescriptorWithPixelFormat:(NSUInteger)format width:(NSUInteger)width height:(NSUInteger)height mipmapped:(BOOL)mipmapped {
 MTLTextureDescriptor *d=[[[self alloc]init]autorelease];d.pixelFormat=format;d.width=width;d.height=height;if(mipmapped){NSUInteger m=width>height?width:height,n=1;while(m>1){m>>=1;n++;}d.mipmapLevelCount=n;}return d;
}
- (id)copyWithZone:(NSZone *)zone{MTLTextureDescriptor *c=[[[self class]allocWithZone:zone]init];c.textureType=_textureType;c.pixelFormat=_pixelFormat;c.width=_width;c.height=_height;c.depth=_depth;c.mipmapLevelCount=_mipmapLevelCount;c.sampleCount=_sampleCount;c.arrayLength=_arrayLength;c.resourceOptions=_resourceOptions;c.usage=_usage;return c;}
@end
@implementation MTLRenderPassAttachmentDescriptor
@synthesize texture=_texture,resolveTexture=_resolveTexture,loadAction=_loadAction,storeAction=_storeAction,
            level=_level,slice=_slice,depthPlane=_depthPlane,resolveLevel=_resolveLevel,
            resolveSlice=_resolveSlice,resolveDepthPlane=_resolveDepthPlane;
- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassAttachmentDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.texture=_texture;
    copy.resolveTexture=_resolveTexture;
    copy.loadAction=_loadAction;
    copy.storeAction=_storeAction;
    copy.level=_level;
    copy.slice=_slice;
    copy.depthPlane=_depthPlane;
    copy.resolveLevel=_resolveLevel;
    copy.resolveSlice=_resolveSlice;
    copy.resolveDepthPlane=_resolveDepthPlane;
    return copy;
}
- (void)dealloc{[_texture release];[_resolveTexture release];[super dealloc];}
@end
@implementation MTLRenderPassColorAttachmentDescriptor
@synthesize clearColor=_clearColor;
- (instancetype)init {
    if ((self=[super init])) _storeAction=MTLStoreActionStore;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassColorAttachmentDescriptor *copy=[super copyWithZone:zone];
    copy.clearColor=_clearColor;
    return copy;
}
@end
@implementation MTLRenderPassColorAttachmentDescriptorArray {
    void *_slots[8];
}
- (instancetype)init {
    if ((self = [super init]) && object_getClass(self) != MTLRenderPassColorAttachmentDescriptorArray.class) {
        // Existing subclasses can access the SDK's protected NSMutableArray.
        _items = [NSMutableArray new];
        for (NSUInteger i = 0; i < 8; ++i)
            [_items addObject:[[[MTLRenderPassColorAttachmentDescriptor alloc] init] autorelease]];
    }
    return self;
}
- (MTLRenderPassColorAttachmentDescriptor *)mineExistingColorAtIndex:(NSUInteger)index {
    return __atomic_load_n(&_slots[index], __ATOMIC_ACQUIRE);
}
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)index {
    if (index >= 8) badIndex();
    if (_items) return [_items objectAtIndex:index];
    MTLRenderPassColorAttachmentDescriptor *color = __atomic_load_n(&_slots[index], __ATOMIC_ACQUIRE);
    if (!color) {
        @synchronized (self) {
            color = __atomic_load_n(&_slots[index], __ATOMIC_RELAXED);
            if (!color) {
                color = [MTLRenderPassColorAttachmentDescriptor new];
                __atomic_store_n(&_slots[index], color, __ATOMIC_RELEASE);
            }
        }
    }
    return color;
}
- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)value atIndexedSubscript:(NSUInteger)index {
    if (index >= 8) badIndex();
    if (value && ![value isKindOfClass:MTLRenderPassColorAttachmentDescriptor.class])
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Metal attachment requires descriptor" userInfo:nil] raise];
    if (_items) {
        [_items replaceObjectAtIndex:index withObject:value ?: [[[MTLRenderPassColorAttachmentDescriptor alloc] init] autorelease]];
        return;
    }
    [value retain];
    MTLRenderPassColorAttachmentDescriptor *previous;
    @synchronized (self) {
        previous = __atomic_exchange_n(&_slots[index], value, __ATOMIC_ACQ_REL);
    }
    [previous release];
}
- (void)dealloc {
    for (NSUInteger i = 0; i < 8; ++i) [(id)_slots[i] release];
    [_items release];
    [super dealloc];
}
@end
@implementation MTLRenderPassDepthAttachmentDescriptor
@synthesize clearDepth=_clearDepth,depthResolveFilter=_depthResolveFilter;
- (instancetype)init {
    if ((self=[super init])) {
        _loadAction=MTLLoadActionClear;
        _clearDepth=1;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassDepthAttachmentDescriptor *copy=[super copyWithZone:zone];
    copy.clearDepth=_clearDepth;
    copy.depthResolveFilter=_depthResolveFilter;
    return copy;
}
@end
@implementation MTLRenderPassStencilAttachmentDescriptor
@synthesize clearStencil=_clearStencil,stencilResolveFilter=_stencilResolveFilter;
- (instancetype)init {
    if ((self=[super init])) _loadAction=MTLLoadActionClear;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassStencilAttachmentDescriptor *copy=[super copyWithZone:zone];
    copy.clearStencil=_clearStencil;
    copy.stencilResolveFilter=_stencilResolveFilter;
    return copy;
}
@end
@implementation MTLRenderPassDescriptor
@synthesize colorAttachments=_colorAttachments,depthAttachment=_depthAttachment,stencilAttachment=_stencilAttachment;
@synthesize renderTargetWidth=_renderTargetWidth,renderTargetHeight=_renderTargetHeight,defaultRasterSampleCount=_defaultRasterSampleCount;
+ (instancetype)renderPassDescriptor{return [[[self alloc]init]autorelease];}
- (instancetype)init {
    if ((self=[super init])) {
        _colorAttachments=[MTLRenderPassColorAttachmentDescriptorArray new];
        _depthAttachment=[MTLRenderPassDepthAttachmentDescriptor new];
        _stencilAttachment=[MTLRenderPassStencilAttachmentDescriptor new];
        _defaultRasterSampleCount=1;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassDescriptor *copy=[[[self class] allocWithZone:zone] init];
    BOOL sparse = object_getClass(self) == MTLRenderPassDescriptor.class &&
                  object_getClass(copy) == MTLRenderPassDescriptor.class;
    for(NSUInteger index=0;index<8;index++) {
        MTLRenderPassColorAttachmentDescriptor *source = sparse ? minePassColor(_colorAttachments, index) : _colorAttachments[index];
        if (sparse && !source) continue;
        MTLRenderPassColorAttachmentDescriptor *attachment=[source copy];
        copy.colorAttachments[index]=attachment;
        [attachment release];
    }
    copy.depthAttachment=_depthAttachment;
    copy.stencilAttachment=_stencilAttachment;
    copy.renderTargetWidth=_renderTargetWidth;
    copy.renderTargetHeight=_renderTargetHeight;
    copy.defaultRasterSampleCount=_defaultRasterSampleCount;
    return copy;
}
- (void)dealloc{[_colorAttachments release];[_depthAttachment release];[_stencilAttachment release];[super dealloc];}
@end
