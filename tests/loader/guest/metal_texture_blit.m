/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

#define CHECK(expression) do { if (!(expression)) { \
    fprintf(stderr,"metal_texture_blit:%d %s\n",__LINE__,#expression); return 1; \
} } while (0)

static MTLTexture *texture(id<MTLDevice> device,NSUInteger width,NSUInteger height,NSUInteger slices) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:width height:height mipmapped:YES];
    desc.textureType=MTLTextureType2DArray;
    desc.arrayLength=slices;
    desc.storageMode=MTLStorageModeShared;
    desc.usage=MTLTextureUsageShaderRead;
    return [[device newTextureWithDescriptor:desc] autorelease];
}

static MTLRegion region(MTLTexture *texture,NSUInteger level) {
    return MTLRegionMake2D(0,0,MAX(1,texture.width>>level),MAX(1,texture.height>>level));
}

static BOOL matches(MTLTexture *texture,NSUInteger level,NSUInteger slice,uint8_t value) {
    MTLRegion mip=region(texture,level);
    uint8_t pixels[8*4*4]={0};
    NSUInteger row=mip.size.width*4;
    [texture getBytes:pixels bytesPerRow:row bytesPerImage:row*mip.size.height
           fromRegion:mip mipmapLevel:level slice:slice];
    for(NSUInteger i=0;i<row*mip.size.height;++i)if(pixels[i]!=value)return NO;
    return YES;
}

static void fill(MTLTexture *texture,NSUInteger level,NSUInteger slice,uint8_t value) {
    MTLRegion mip=region(texture,level);
    uint8_t bytes[8*4*4];
    memset(bytes,value,sizeof(bytes));
    [texture replaceRegion:mip mipmapLevel:level slice:slice withBytes:bytes
                bytesPerRow:mip.size.width*4 bytesPerImage:mip.size.width*4*mip.size.height];
}

static BOOL finish(MTLCommandBuffer *command,id<MTLBlitCommandEncoder> blit) {
    [blit endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if(command.error)fprintf(stderr,"Metal texture copy: %s\n",command.error.localizedDescription.UTF8String);
    return command.status==MTLCommandBufferStatusCompleted;
}

static int testExternalDestination(id<MTLDevice> device,id<MTLCommandQueue> queue,MTLTexture *source) {
    static uint8_t external[65536] __attribute__((aligned(65536)));
    memset(external,0xa5,sizeof(external));
    MTLBuffer *buffer=[[device newBufferWithBytesNoCopy:external length:sizeof(external)
        options:MTLResourceStorageModeShared deallocator:nil] autorelease];
    CHECK(buffer && buffer.contents==external);
    CHECK(source.width==8 && source.height==4);
    const NSUInteger offset=256,row=256,rowBytes=source.width*4;
    MTLCommandBuffer *command=[queue commandBuffer];
    __block BOOL visibleInHandler=NO;
    [command addCompletedHandler:^(MTLCommandBuffer *completed) {
        visibleInHandler=completed.status==MTLCommandBufferStatusCompleted && external[offset]==42;
    }];
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromTexture:source sourceSlice:2 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(source.width,source.height,1) toBuffer:buffer
          destinationOffset:offset destinationBytesPerRow:row destinationBytesPerImage:0];
    CHECK(finish(command,blit)&&visibleInHandler);
    CHECK(external[offset-1]==0xa5);
    for (NSUInteger y=0;y<source.height;++y) {
        for (NSUInteger x=0;x<row;++x) {
            CHECK(external[offset+y*row+x]==(x<rowBytes ? 42 : 0xa5));
        }
    }

    uint32_t marker=0x01020304;
    MTLBuffer *input=[[device newBufferWithBytes:&marker length:sizeof(marker)
        options:MTLResourceStorageModeShared] autorelease];
    CHECK(input);
    command=[queue commandBuffer];
    blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromBuffer:input sourceOffset:0 toBuffer:buffer destinationOffset:0 size:sizeof(marker)];
    CHECK(finish(command,blit));
    CHECK(memcmp(external,&marker,sizeof(marker))==0 && external[sizeof(marker)]==0xa5);
    return 0;
}

static int testSampling(id<MTLDevice> device,id<MTLCommandQueue> queue,MTLTexture *source,MTLTexture *target) {
    NSString *shader=@"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct Input { float4 point [[attribute(0)]]; };\n"
        "struct Output { float4 position [[position]]; };\n"
        "struct Color { float4 value [[color(0)]]; };\n"
        "vertex Output showVertex(Input i [[stage_in]]) { Output o={}; o.position=i.point; return o; }\n"
        "fragment Color showMip(texture2d<float> image [[texture(0)]], sampler s [[sampler(0)]])"
        " { Color o={}; o.value=image.sample(s,float2(0.5),level(2)); return o; }";
    NSError *error=nil;
    id<MTLLibrary> library=[[device newLibraryWithSource:shader options:nil error:&error] autorelease];
    if(error)fprintf(stderr,"Metal texture shader: %s\n",error.localizedDescription.UTF8String);
    CHECK(library);
    MTLRenderPipelineDescriptor *desc=[[[MTLRenderPipelineDescriptor alloc] init] autorelease];
    desc.vertexFunction=[[library newFunctionWithName:@"showVertex"] autorelease];
    desc.fragmentFunction=[[library newFunctionWithName:@"showMip"] autorelease];
    desc.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;
    MTLVertexDescriptor *layout=[MTLVertexDescriptor vertexDescriptor];
    layout.attributes[0].format=MTLVertexFormatFloat4;
    layout.layouts[0].stride=16;
    desc.vertexDescriptor=layout;
    MTLRenderPipelineState *pipeline=[[device newRenderPipelineStateWithDescriptor:desc error:&error] autorelease];
    if(error)fprintf(stderr,"Metal texture pipeline: %s\n",error.localizedDescription.UTF8String);
    CHECK(pipeline);
    MTLSamplerDescriptor *samplerDesc=[[[MTLSamplerDescriptor alloc] init] autorelease];
    samplerDesc.mipFilter=MTLSamplerMipFilterNearest;
    id<MTLSamplerState> sampler=[[device newSamplerStateWithDescriptor:samplerDesc] autorelease];
    CHECK(sampler);

    const float triangle[][4]={{-1,-1,0,1},{3,-1,0,1},{-1,3,0,1}};
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=target;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    MTLCommandBuffer *command=[queue commandBuffer];
    MTLRenderCommandEncoder *render=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(render);
    [render setRenderPipelineState:pipeline];
    [render setVertexBytes:triangle length:sizeof(triangle) atIndex:0];
    [render setFragmentTexture:source atIndex:0];
    [render setFragmentSamplerState:sampler atIndex:0];
    [render drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [render endEncoding];
    [command commit];
    [command waitUntilCompleted];
    if(command.error)fprintf(stderr,"Metal texture sampling: %s\n",command.error.localizedDescription.UTF8String);
    CHECK(command.status==MTLCommandBufferStatusCompleted);
    return 0;
}

int main(void) { @autoreleasepool {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if(!device)return 77;
    fprintf(stderr,"Metal texture device: %s\n",device.name.UTF8String);
    MTLTexture *large=texture(device,8,4,3),*small=texture(device,4,2,2);
    id<MTLCommandQueue> queue=[[device newCommandQueue] autorelease];
    CHECK(large&&small&&queue&&large.mipmapLevelCount==4&&small.mipmapLevelCount==3);
    for(NSUInteger slice=0;slice<large.arrayLength;++slice)
        for(NSUInteger level=0;level<large.mipmapLevelCount;++level)
            fill(large,level,slice,10+16*slice+level);
    CHECK(testExternalDestination(device,queue,large)==0);
    MTLCommandBuffer *command=[queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromTexture:large toTexture:small];
    CHECK(finish(command,blit));
    for(NSUInteger slice=0;slice<small.arrayLength;++slice)
        for(NSUInteger level=0;level<small.mipmapLevelCount;++level)
            CHECK(matches(small,level,slice,11+16*slice+level));

    command=[queue commandBuffer];
    blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromTexture:large sourceSlice:2 sourceLevel:2 toTexture:small
         destinationSlice:1 destinationLevel:1 sliceCount:1 levelCount:2];
    [blit copyFromTexture:small toTexture:large];
    CHECK(finish(command,blit));
    CHECK(matches(large,0,1,26)&&matches(large,2,1,44)&&matches(large,3,1,45));
    CHECK(matches(large,1,2,43)&&matches(small,0,1,27)&&matches(small,1,0,12));

    command=[queue commandBuffer];
    blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit copyFromTexture:large sourceSlice:0 sourceLevel:1 toTexture:large
         destinationSlice:2 destinationLevel:1 sliceCount:1 levelCount:1];
    [blit copyFromTexture:large sourceSlice:2 sourceLevel:1 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:region(large,2).size toTexture:large destinationSlice:2
         destinationLevel:2 destinationOrigin:MTLOriginMake(0,0,0)];
    CHECK(finish(command,blit));
    CHECK(matches(large,1,2,11)&&matches(large,2,2,11)&&matches(large,0,2,42));

    command=[queue commandBuffer];
    blit=[command blitCommandEncoder];
    CHECK(blit);
    [blit generateMipmapsForTexture:large];
    CHECK(finish(command,blit));
    for(NSUInteger slice=0;slice<large.arrayLength;++slice)
        for(NSUInteger level=1;level<large.mipmapLevelCount;++level)
            CHECK(matches(large,level,slice,10+16*slice));

    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:8 height:4 mipmapped:YES];
    desc.storageMode=MTLStorageModeShared;
    desc.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    MTLTexture *renderTarget=[[device newTextureWithDescriptor:desc] autorelease];
    CHECK(renderTarget);
    fill(renderTarget,2,0,91);
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=renderTarget;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(1,1,1,1);
    command=[queue commandBuffer];
    MTLRenderCommandEncoder *render=[command renderCommandEncoderWithDescriptor:pass];
    CHECK(render);
    [render endEncoding];
    [command commit];
    [command waitUntilCompleted];
    CHECK(command.status==MTLCommandBufferStatusCompleted);
    CHECK(matches(renderTarget,0,0,255)&&matches(renderTarget,2,0,91));
    fill(renderTarget,2,0,92);
    MTLTexture *sampleOutput=[[device newTextureWithDescriptor:desc] autorelease];
    CHECK(sampleOutput&&testSampling(device,queue,renderTarget,sampleOutput)==0&&matches(sampleOutput,0,0,92));
    puts("texture copies, external buffer writes, mip generation and render sampling passed");
    [device release];
    return 0;
} }
