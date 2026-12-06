/* SPDX-License-Identifier: MIT -- independently authored initial Metal interface slice. */
#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>
#include <dispatch/dispatch.h>
#include <IOSurface/IOSurface.h>
#include <mine/metal_abi.h>
typedef NSUInteger MTLLanguageVersion;
typedef NSUInteger MTLResourceOptions, MTLCPUCacheMode, MTLStorageMode, MTLHazardTrackingMode;
#define MTLResourceCPUCacheModeShift 0
#define MTLResourceCPUCacheModeMask (0xfUL << MTLResourceCPUCacheModeShift)
#define MTLResourceStorageModeShift 4
#define MTLResourceStorageModeMask (0xfUL << MTLResourceStorageModeShift)
#define MTLResourceHazardTrackingModeShift 8
#define MTLResourceHazardTrackingModeMask (0x3UL << MTLResourceHazardTrackingModeShift)
enum { MTLLanguageVersion1_0=0x10000,MTLLanguageVersion1_1=0x10001,
       MTLLanguageVersion1_2=0x10002,MTLLanguageVersion2_0=0x20000,
       MTLLanguageVersion2_1=0x20001,MTLLanguageVersion2_2=0x20002,
       MTLLanguageVersion2_3=0x20003,MTLLanguageVersion2_4=0x20004,
       MTLLanguageVersion3_0=0x30000,MTLLanguageVersion3_1=0x30001,
       MTLLanguageVersion3_2=0x30002 };
typedef NSUInteger MTLLibraryType;
enum { MTLLibraryTypeExecutable=0, MTLLibraryTypeDynamic=1 };
enum { MTLLibraryOptimizationLevelDefault=0, MTLLibraryOptimizationLevelSize=1 };
typedef NSUInteger MTLFunctionType;
enum { MTLFunctionTypeVertex=1,MTLFunctionTypeFragment=2,MTLFunctionTypeKernel=3,MTLFunctionTypeVisible=5 };
typedef NSUInteger MTLPipelineOption;
enum { MTLPipelineOptionNone=0, MTLPipelineOptionArgumentInfo=1, MTLPipelineOptionBindingInfo=1,
       MTLPipelineOptionBufferTypeInfo=2, MTLPipelineOptionFailOnBinaryArchiveMiss=4 };
typedef NSUInteger MTLLibraryError;
enum { MTLLibraryErrorUnsupported=1,MTLLibraryErrorInternal=2,
       MTLLibraryErrorCompileFailure=3,MTLLibraryErrorCompileWarning=4,
       MTLLibraryErrorFileNotFound=6,MTLLibraryErrorFunctionNotFound=5 };
FOUNDATION_EXPORT NSString *const MTLLibraryErrorDomain;
typedef NSUInteger MTLDynamicLibraryError;
enum { MTLDynamicLibraryErrorNone=0, MTLDynamicLibraryErrorInvalidFile=1,
       MTLDynamicLibraryErrorCompilationFailure=2, MTLDynamicLibraryErrorUnresolvedInstallName=3,
       MTLDynamicLibraryErrorDependencyLoadFailure=4, MTLDynamicLibraryErrorUnsupported=5 };
FOUNDATION_EXPORT NSString *const MTLDynamicLibraryDomain;
typedef struct { NSUInteger size, align; } MTLSizeAndAlign;
typedef struct MTLSize {NSUInteger width,height,depth;} MTLSize;
typedef NSUInteger MTLDeviceLocation;
enum { MTLDeviceLocationBuiltIn=0, MTLDeviceLocationSlot=1,
       MTLDeviceLocationExternal=2, MTLDeviceLocationUnspecified=(NSUInteger)-1 };
typedef NSInteger MTLGPUFamily;
enum { MTLGPUFamilyApple1=1001, MTLGPUFamilyApple2=1002, MTLGPUFamilyApple3=1003,
       MTLGPUFamilyApple4=1004, MTLGPUFamilyApple5=1005, MTLGPUFamilyApple6=1006,
       MTLGPUFamilyApple7=1007, MTLGPUFamilyApple8=1008, MTLGPUFamilyApple9=1009,
       MTLGPUFamilyApple10=1010, MTLGPUFamilyApple11=1011,
       MTLGPUFamilyMac1=2001, MTLGPUFamilyMac2=2002,
       MTLGPUFamilyCommon1=3001, MTLGPUFamilyCommon2=3002, MTLGPUFamilyCommon3=3003,
       MTLGPUFamilyMacCatalyst1=4001, MTLGPUFamilyMacCatalyst2=4002,
       MTLGPUFamilyMetal3=5001, MTLGPUFamilyMetal4=5002 };
@class MTLTexture, MTLTextureDescriptor, MTLCompileOptions, MTLRenderPipelineDescriptor, MTLRenderPipelineState, MTLBuffer, MTLCommandBuffer, MTLVertexDescriptor, MTLSamplerDescriptor, MTLHeapDescriptor, MTLLinkedFunctions, MTLFunctionConstantValues, MTLFunctionDescriptor, MTLComputePipelineDescriptor, MTLArgumentDescriptor, MTLDepthStencilDescriptor;
@class MTLVertexAttribute, MTLAttribute;
@class MTLRenderPipelineReflection, MTLComputePipelineReflection;
@class MTLIndirectCommandBufferDescriptor;
typedef MTLRenderPipelineReflection *MTLAutoreleasedRenderPipelineReflection;
typedef MTLComputePipelineReflection *MTLAutoreleasedComputePipelineReflection;
@protocol MTLDepthStencilState;
@protocol MTLDevice,MTLCommandQueue,MTLLibrary,MTLDynamicLibrary,MTLFunction,MTLArgumentEncoder,MTLComputePipelineState,MTLComputeCommandEncoder,MTLBlitCommandEncoder,MTLSamplerState,MTLHeap;
@protocol MTLIndirectCommandBuffer, MTLIndirectRenderCommand, MTLIndirectComputeCommand;
@protocol MTLEvent <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
@end
@class MTLSharedEventHandle;
@protocol MTLSharedEvent;
typedef void (^MTLSharedEventNotificationBlock)(id<MTLSharedEvent> event, uint64_t value);
@interface MTLSharedEventListener : NSObject
+ (MTLSharedEventListener *)sharedListener;
- (instancetype)init;
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)dispatchQueue;
@property(readonly,nonatomic) dispatch_queue_t dispatchQueue;
@end
@interface MTLSharedEventHandle : NSObject <NSSecureCoding>
@property(readonly) NSString *label;
@end
@protocol MTLSharedEvent <MTLEvent>
@property(readwrite) uint64_t signaledValue;
- (void)notifyListener:(MTLSharedEventListener *)listener
               atValue:(uint64_t)value
                 block:(MTLSharedEventNotificationBlock)block;
- (MTLSharedEventHandle *)newSharedEventHandle;
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)milliseconds;
@end
typedef NSUInteger MTLFeatureSet;
typedef uint64_t MTLTimestamp;
typedef NSUInteger MTLCounterSamplingPoint;
typedef NSString *const MTLCommonCounter;
typedef NSString *const MTLCommonCounterSet;
FOUNDATION_EXPORT MTLCommonCounter MTLCommonCounterTimestamp;
FOUNDATION_EXPORT MTLCommonCounterSet MTLCommonCounterSetTimestamp;
FOUNDATION_EXPORT NSErrorDomain const MTLCounterErrorDomain;
typedef NS_ENUM(NSInteger, MTLCounterSampleBufferError) {
    MTLCounterSampleBufferErrorOutOfMemory,
    MTLCounterSampleBufferErrorInvalid,
    MTLCounterSampleBufferErrorInternal,
};

@protocol MTLCounterSet, MTLCounterSampleBuffer;
@interface MTLCounterSampleBufferDescriptor : NSObject <NSCopying>
@property(retain, nullable) id<MTLCounterSet> counterSet;
@property(copy) NSString *label;
@property MTLStorageMode storageMode;
@property NSUInteger sampleCount;
@end
typedef NSUInteger MTLReadWriteTextureTier;
typedef NSUInteger MTLArgumentBuffersTier;
typedef NSUInteger MTLPixelFormat;
typedef NSUInteger MTLBinaryArchiveError;
enum {
    MTLBinaryArchiveErrorNone = 0,
    MTLBinaryArchiveErrorInvalidFile = 1,
    MTLBinaryArchiveErrorUnexpectedElement = 2,
    MTLBinaryArchiveErrorCompilationFailure = 3,
    MTLBinaryArchiveErrorInternalError = 4,
};
FOUNDATION_EXPORT NSErrorDomain const MTLBinaryArchiveDomain;
@interface MTLBinaryArchiveDescriptor : NSObject <NSCopying>
@property(copy, nullable) NSURL *url;
@end
@protocol MTLBinaryArchive <NSObject>
@property(copy, nullable) NSString *label;
@property(readonly, retain) id<MTLDevice> device;
- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error;
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error;
@end
@protocol MTLFence <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
@end
@protocol MTLDevice <NSObject>
@property(readonly,copy) NSString *name;
@property(readonly,getter=isDepth24Stencil8PixelFormatSupported) BOOL depth24Stencil8PixelFormatSupported;
- (BOOL)supportsTextureSampleCount:(NSUInteger)sampleCount;
@property(readonly) uint64_t registryID;
@property(readonly,getter=isLowPower) BOOL lowPower;
@property(readonly,getter=isHeadless) BOOL headless;
@property(readonly,getter=isRemovable) BOOL removable;
@property(readonly) MTLDeviceLocation location;
@property(readonly) NSUInteger locationNumber;
@property(readonly) uint64_t maxTransferRate, peerGroupID;
@property(readonly) uint32_t peerIndex, peerCount;
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily;
- (BOOL)supportsFeatureSet:(MTLFeatureSet)featureSet;
- (BOOL)supportsCounterSampling:(MTLCounterSamplingPoint)samplingPoint;
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp;
@property(readonly) NSArray *counterSets;
- (nullable id<MTLCounterSampleBuffer>)newCounterSampleBufferWithDescriptor:(MTLCounterSampleBufferDescriptor *)descriptor
                                                                      error:(NSError **)error;
@property(readonly) BOOL hasUnifiedMemory;
@property(readonly) NSUInteger recommendedMaxWorkingSetSize;
@property(readonly) NSUInteger currentAllocatedSize;
@property(readonly) NSUInteger maxBufferLength;
@property(readonly) NSUInteger maxThreadgroupMemoryLength;
@property(readonly) MTLSize maxThreadsPerThreadgroup;
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(MTLPixelFormat)format;
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(MTLPixelFormat)format;
@property(readonly) MTLReadWriteTextureTier readWriteTextureSupport;
@property(readonly) MTLArgumentBuffersTier argumentBuffersSupport;
@property(readonly,getter=areRasterOrderGroupsSupported) BOOL rasterOrderGroupsSupported;
@property(readonly,getter=areProgrammableSamplePositionsSupported) BOOL programmableSamplePositionsSupported;
@property(readonly,getter=areBarycentricCoordsSupported) BOOL barycentricCoordsSupported;
@property(readonly) BOOL supportsRaytracing;
@property(readonly) BOOL supports32BitFloatFiltering;
@property(readonly) BOOL supports32BitMSAA;
@property(readonly) BOOL supportsQueryTextureLOD;
@property(readonly) BOOL supportsBCTextureCompression;
@property(readonly) BOOL supportsPullModelInterpolation;
@property(readonly) BOOL supportsShaderBarycentricCoordinates;
@property(readonly) BOOL supportsFunctionPointers;
- (id<MTLCommandQueue>)newCommandQueue;
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount;
- (id<MTLFence>)newFence;
- (id<MTLEvent>)newEvent;
- (id<MTLSharedEvent>)newSharedEvent;
- (id<MTLSharedEvent>)newSharedEventWithHandle:(MTLSharedEventHandle *)sharedEventHandle;
- (id<MTLBinaryArchive>)newBinaryArchiveWithDescriptor:(MTLBinaryArchiveDescriptor *)descriptor error:(NSError **)error;
- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor;
- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function options:(MTLPipelineOption)options
    reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error;
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error;
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor iosurface:(IOSurfaceRef)surface plane:(NSUInteger)plane;
- (MTLRenderPipelineState *)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (MTLRenderPipelineState *)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedRenderPipelineReflection *)reflection error:(NSError **)error;
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (MTLBuffer *)newBufferWithBytes:(const void *)bytes length:(NSUInteger)length options:(NSUInteger)options;
- (MTLBuffer *)newBufferWithBytesNoCopy:(void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options
                            deallocator:(void (^)(void *pointer, NSUInteger length))deallocator;
- (id<MTLIndirectCommandBuffer>)newIndirectCommandBufferWithDescriptor:(MTLIndirectCommandBufferDescriptor *)descriptor
    maxCommandCount:(NSUInteger)maxCommandCount options:(NSUInteger)options;
- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)descriptor;
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)length options:(NSUInteger)options;
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (void)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options
           completionHandler:(void (^)(id<MTLLibrary> library, NSError *error))completionHandler;
- (id<MTLLibrary>)newDefaultLibrary;
- (id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error;
- (id<MTLArgumentEncoder>)newArgumentEncoderWithArguments:(NSArray<MTLArgumentDescriptor *> *)arguments;
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)error;
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error;
- (id<MTLDynamicLibrary>)newDynamicLibrary:(id<MTLLibrary>)library error:(NSError **)error;
- (id<MTLDynamicLibrary>)newDynamicLibraryWithURL:(NSURL *)url error:(NSError **)error;
@property(readonly) BOOL supportsRenderDynamicLibraries;
@property(readonly) BOOL supportsDynamicLibraries;
- (id<MTLLibrary>)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error;
@end
@protocol MTLCommandQueue <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
- (MTLCommandBuffer *)commandBuffer;
- (MTLCommandBuffer *)commandBufferWithUnretainedReferences;
@end
@protocol MTLDynamicLibrary <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
@property(readonly,copy) NSString *installName;
@end
@protocol MTLLibrary <NSObject>
@property(readonly) MTLLibraryType type;
@property(readonly,copy) NSString *installName;
@property(readonly,retain) id<MTLDevice> device;
@property(readonly,copy) NSArray *functionNames;
@property(copy) NSString *label;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name;
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)constantValues error:(NSError **)error;
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(NSError **)error;
@end
@protocol MTLArgumentEncoder <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
@property(readonly) NSUInteger encodedLength, alignment;
- (void)setArgumentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset;
- (void)setArgumentBuffer:(MTLBuffer *)buffer startOffset:(NSUInteger)offset arrayElement:(NSUInteger)element;
- (void)setBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setTexture:(MTLTexture *)texture atIndex:(NSUInteger)index;
- (void)setTextures:(MTLTexture *const *)textures withRange:(NSRange)range;
- (void)setSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range;
- (void *)constantDataAtIndex:(NSUInteger)index;
@end
@protocol MTLFunction <NSObject>
- (id<MTLArgumentEncoder>)newArgumentEncoderWithBufferIndex:(NSUInteger)index;
@property(readonly,retain) id<MTLDevice> device;
@property(readonly,copy) NSString *name;
@property(readonly) MTLFunctionType functionType;
@property(readonly) NSArray<MTLVertexAttribute *> *vertexAttributes;
@property(readonly) NSArray<MTLAttribute *> *stageInputAttributes;
@end
@interface MTLCompileOptions : NSObject <NSCopying> {
    BOOL _fastMathEnabled, _preserveInvariance;
    MTLLanguageVersion _languageVersion;
    NSUInteger _optimizationLevel, _libraryType;
    NSDictionary *_preprocessorMacros;
    NSString *_installName;
    NSArray *_libraries;
}
@property BOOL fastMathEnabled, preserveInvariance;
@property MTLLanguageVersion languageVersion;
@property NSUInteger optimizationLevel, libraryType;
@property(copy) NSDictionary *preprocessorMacros;
@property(copy) NSString *installName;
@property(copy) NSArray *libraries;
@end

typedef NSUInteger MTLPrimitiveType;
enum { MTLPrimitiveTypePoint=0, MTLPrimitiveTypeLine=1, MTLPrimitiveTypeLineStrip=2, MTLPrimitiveTypeTriangle=3, MTLPrimitiveTypeTriangleStrip=4 };
typedef NSUInteger MTLPrimitiveTopologyClass;
enum { MTLPrimitiveTopologyClassUnspecified=0,MTLPrimitiveTopologyClassPoint=1,
       MTLPrimitiveTopologyClassLine=2,MTLPrimitiveTopologyClassTriangle=3 };
typedef NSUInteger MTLIndexType, MTLCullMode, MTLWinding, MTLDepthClipMode, MTLTriangleFillMode;
enum { MTLIndexTypeUInt16=0,MTLIndexTypeUInt32=1 };
enum { MTLCullModeNone=0,MTLCullModeFront=1,MTLCullModeBack=2 };
enum { MTLWindingClockwise=0,MTLWindingCounterClockwise=1 };
enum { MTLDepthClipModeClip=0,MTLDepthClipModeClamp=1 };
enum { MTLTriangleFillModeFill=0,MTLTriangleFillModeLines=1 };
typedef struct {double originX,originY,width,height,znear,zfar;} MTLViewport;
typedef struct {NSUInteger x,y,width,height;} MTLScissorRect;
enum { MTLResourceCPUCacheModeDefaultCache=0,MTLResourceCPUCacheModeWriteCombined=1,
       MTLResourceStorageModeShared=0,MTLResourceStorageModeManaged=1u<<4,
       MTLResourceStorageModePrivate=2u<<4,MTLResourceStorageModeMemoryless=3u<<4,
       MTLResourceHazardTrackingModeDefault=0,MTLResourceHazardTrackingModeUntracked=1u<<8,
       MTLResourceHazardTrackingModeTracked=2u<<8 };
typedef struct { uint32_t vertexCount,instanceCount,vertexStart,baseInstance; } MTLDrawPrimitivesIndirectArguments;
typedef NSUInteger MTLIndirectCommandType;
enum { MTLIndirectCommandTypeDraw=1u<<0, MTLIndirectCommandTypeDrawIndexed=1u<<1,
       MTLIndirectCommandTypeDrawPatches=1u<<2, MTLIndirectCommandTypeDrawIndexedPatches=1u<<3,
       MTLIndirectCommandTypeConcurrentDispatch=1u<<5, MTLIndirectCommandTypeConcurrentDispatchThreads=1u<<6 };
typedef struct { uint32_t location,length; } MTLIndirectCommandBufferExecutionRange;
static inline MTLIndirectCommandBufferExecutionRange MTLIndirectCommandBufferExecutionRangeMake(uint32_t location,uint32_t length) {
    return (MTLIndirectCommandBufferExecutionRange){location,length};
}
typedef struct { uint32_t threadgroupsPerGrid[3]; } MTLDispatchThreadgroupsIndirectArguments;
@interface MTLIndirectCommandBufferDescriptor : NSObject <NSCopying>
@property MTLIndirectCommandType commandTypes;
@property BOOL inheritPipelineState, inheritBuffers;
@property NSUInteger maxVertexBufferBindCount, maxFragmentBufferBindCount, maxKernelBufferBindCount;
@property NSUInteger maxKernelThreadgroupMemoryBindCount;
@end
@protocol MTLIndirectRenderCommand <NSObject>
- (void)setRenderPipelineState:(MTLRenderPipelineState *)pipeline;
- (void)setVertexBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count
    instanceCount:(NSUInteger)instances baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)indexType
    indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)instances
    baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)reset;
@end
@protocol MTLIndirectComputeCommand <NSObject>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)pipeline;
- (void)setKernelBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setBarrier;
- (void)clearBarrier;
- (void)concurrentDispatchThreadgroups:(MTLSize)threadgroupsPerGrid
    threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)concurrentDispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)reset;
@end
@protocol MTLIndirectCommandBuffer <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) NSUInteger size, storageMode, cpuCacheMode;
@property(copy) NSString *label;
- (id<MTLIndirectRenderCommand>)indirectRenderCommandAtIndex:(NSUInteger)index;
- (id<MTLIndirectComputeCommand>)indirectComputeCommandAtIndex:(NSUInteger)index;
- (void)resetWithRange:(NSRange)range;
@end
@class MTLRenderCommandEncoder, MTLRenderPassDescriptor;
typedef NSUInteger MTLColorWriteMask, MTLBlendFactor, MTLBlendOperation;
enum { MTLPixelFormatInvalid=0, MTLPixelFormatR8Unorm=10, MTLPixelFormatRG8Unorm=30,
       MTLPixelFormatR16Float=25, MTLPixelFormatR32Float=55, MTLPixelFormatRG16Float=65, MTLPixelFormatRG32Float=105,
       MTLPixelFormatRGBA8Unorm=70,MTLPixelFormatRGBA8Unorm_sRGB=71,MTLPixelFormatBGRA8Unorm=80,MTLPixelFormatBGRA8Unorm_sRGB=81,
       MTLPixelFormatRGBA16Float=115,MTLPixelFormatRGBA32Float=125,
       MTLPixelFormatDepth32Float=252,MTLPixelFormatDepth24Unorm_Stencil8=255,MTLPixelFormatDepth32Float_Stencil8=260 };
typedef struct MTLOrigin {NSUInteger x,y,z;} MTLOrigin;
typedef struct MTLRegion {MTLOrigin origin;MTLSize size;} MTLRegion;
static inline MTLSize MTLSizeMake(NSUInteger w,NSUInteger h,NSUInteger d){return (MTLSize){w,h,d};}
static inline MTLOrigin MTLOriginMake(NSUInteger x,NSUInteger y,NSUInteger z){return (MTLOrigin){x,y,z};}
static inline MTLRegion MTLRegionMake2D(NSUInteger x,NSUInteger y,NSUInteger w,NSUInteger h){
    return (MTLRegion){{x,y,0},{w,h,1}};
}
typedef NSUInteger MTLTextureType, MTLTextureUsage;
enum {MTLStorageModeShared=0,MTLStorageModeManaged=1,MTLStorageModePrivate=2,MTLStorageModeMemoryless=3,MTLTextureType2D=2,MTLTextureType2DArray=3,MTLTextureType2DMultisample=4,MTLTextureTypeCube=5,MTLTextureType3D=7,
      MTLTextureUsageUnknown=0,MTLTextureUsageShaderRead=1,MTLTextureUsageShaderWrite=2,MTLTextureUsageRenderTarget=4,MTLTextureUsagePixelFormatView=16};
@protocol MTLComputePipelineState <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) NSUInteger maxTotalThreadsPerThreadgroup,threadExecutionWidth;
@property(readonly) BOOL supportIndirectCommandBuffers;
@property(copy) NSString *label;
@end
@protocol MTLComputeCommandEncoder <NSObject>
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index;
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state;
- (void)setBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setTexture:(MTLTexture *)texture atIndex:(NSUInteger)index;
- (void)dispatchThreads:(MTLSize)threadsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreadgroups:(MTLSize)threadgroupsPerGrid threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLBuffer *)indirectBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset threadsPerThreadgroup:(MTLSize)threadsPerThreadgroup;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)commands withRange:(NSRange)range;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)commands indirectBuffer:(MTLBuffer *)indirectRangeBuffer
    indirectBufferOffset:(NSUInteger)indirectBufferOffset;
- (void)updateFence:(id<MTLFence>)fence;
- (void)waitForFence:(id<MTLFence>)fence;
- (void)endEncoding;
@end
typedef NSUInteger MTLBlitOption;
enum { MTLBlitOptionNone=0, MTLBlitOptionDepthFromDepthStencil=1u<<0,
       MTLBlitOptionStencilFromDepthStencil=1u<<1, MTLBlitOptionRowLinearPVRTC=1u<<2 };
@class MTLBlitCommandEncoder;
@protocol MTLBlitCommandEncoder <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
- (void)synchronizeResource:(id)resource;
- (void)synchronizeTexture:(MTLTexture *)texture slice:(NSUInteger)slice level:(NSUInteger)level;
- (void)generateMipmapsForTexture:(MTLTexture *)texture;
- (void)updateFence:(id<MTLFence>)fence;
- (void)waitForFence:(id<MTLFence>)fence;
- (void)copyFromBuffer:(MTLBuffer *)source sourceOffset:(NSUInteger)sourceOffset
    toBuffer:(MTLBuffer *)destination destinationOffset:(NSUInteger)destinationOffset size:(NSUInteger)size;
- (void)copyFromBuffer:(MTLBuffer *)buffer sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)imageBytes sourceSize:(MTLSize)size toTexture:(MTLTexture *)texture destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin;
- (void)copyFromBuffer:(MTLBuffer *)buffer sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)imageBytes sourceSize:(MTLSize)size toTexture:(MTLTexture *)texture destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin options:(MTLBlitOption)options;
- (void)copyFromTexture:(MTLTexture *)texture sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level sourceOrigin:(MTLOrigin)origin sourceSize:(MTLSize)size toBuffer:(MTLBuffer *)buffer destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)imageBytes;
- (void)copyFromTexture:(MTLTexture *)texture sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level sourceOrigin:(MTLOrigin)origin sourceSize:(MTLSize)size toBuffer:(MTLBuffer *)buffer destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)imageBytes options:(MTLBlitOption)options;
- (void)copyFromTexture:(MTLTexture *)source sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)size toTexture:(MTLTexture *)destination destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin;
- (void)copyFromTexture:(MTLTexture *)source toTexture:(MTLTexture *)destination;
- (void)copyFromTexture:(MTLTexture *)source sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    toTexture:(MTLTexture *)destination destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level
    sliceCount:(NSUInteger)sliceCount levelCount:(NSUInteger)levelCount;
- (void)endEncoding;
@end

enum { MTLColorWriteMaskNone=0, MTLColorWriteMaskAlpha=1, MTLColorWriteMaskBlue=2, MTLColorWriteMaskGreen=4, MTLColorWriteMaskRed=8, MTLColorWriteMaskAll=15 };
enum { MTLBlendFactorZero=0, MTLBlendFactorOne=1, MTLBlendFactorSourceColor=2,
       MTLBlendFactorOneMinusSourceColor=3, MTLBlendFactorSourceAlpha=4, MTLBlendFactorOneMinusSourceAlpha=5,
       MTLBlendFactorDestinationColor=6, MTLBlendFactorOneMinusDestinationColor=7,
       MTLBlendFactorDestinationAlpha=8, MTLBlendFactorOneMinusDestinationAlpha=9, MTLBlendFactorSourceAlphaSaturated=10,
       MTLBlendFactorBlendColor=11, MTLBlendFactorOneMinusBlendColor=12,
       MTLBlendFactorBlendAlpha=13, MTLBlendFactorOneMinusBlendAlpha=14 };
enum { MTLBlendOperationAdd=0, MTLBlendOperationSubtract=1, MTLBlendOperationReverseSubtract=2,
       MTLBlendOperationMin=3, MTLBlendOperationMax=4 };
@interface MTLRenderPipelineColorAttachmentDescriptor : NSObject <NSCopying> {
    MTLPixelFormat _pixelFormat;
    MTLColorWriteMask _writeMask;
    BOOL _blendingEnabled;
    MTLBlendFactor _sourceRGBBlendFactor,_destinationRGBBlendFactor,_sourceAlphaBlendFactor,_destinationAlphaBlendFactor;
    MTLBlendOperation _rgbBlendOperation,_alphaBlendOperation;
}
@property MTLPixelFormat pixelFormat;
@property MTLColorWriteMask writeMask;
@property(getter=isBlendingEnabled) BOOL blendingEnabled;
@property MTLBlendFactor sourceRGBBlendFactor,destinationRGBBlendFactor,sourceAlphaBlendFactor,destinationAlphaBlendFactor;
@property MTLBlendOperation rgbBlendOperation,alphaBlendOperation;
@end
@interface MTLRenderPipelineColorAttachmentDescriptorArray : NSObject <NSCopying> {
    NSMutableArray *_items;
}
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)descriptor atIndexedSubscript:(NSUInteger)index;
@end
@interface MTLRenderPipelineDescriptor : NSObject <NSCopying> {
    MTLRenderPipelineColorAttachmentDescriptorArray *_colorAttachments;
    id<MTLFunction> _vertexFunction, _fragmentFunction;
    NSUInteger _vertexStride, _attributeComponents, _attributeOffset, _attributeLocation;
    BOOL _depthTestEnabled, _depthWriteEnabled, _rasterizationEnabled;
    MTLVertexDescriptor *_vertexDescriptor;
    MTLLinkedFunctions *_linkedFunctions;
    NSArray<id<MTLBinaryArchive>> *_binaryArchives;
    NSString *_label;
}
@property(copy) NSString *label;
@property(readonly) MTLRenderPipelineColorAttachmentDescriptorArray *colorAttachments;
@property(retain) id<MTLFunction> vertexFunction;
@property(retain) id<MTLFunction> fragmentFunction;
@property(copy) MTLVertexDescriptor *vertexDescriptor;
@property(copy) MTLLinkedFunctions *linkedFunctions;
@property(copy, nullable) NSArray<id<MTLBinaryArchive>> *binaryArchives;
@property(copy) NSArray<id<MTLDynamicLibrary>> *vertexPreloadedLibraries, *fragmentPreloadedLibraries;
@property MTLPixelFormat depthAttachmentPixelFormat,stencilAttachmentPixelFormat;
@property NSUInteger sampleCount,rasterSampleCount;
@property MTLPrimitiveTopologyClass inputPrimitiveTopology;
@property(getter=isRasterizationEnabled) BOOL rasterizationEnabled;
@property BOOL supportIndirectCommandBuffers;
@property NSUInteger vertexStride;
@property BOOL depthTestEnabled, depthWriteEnabled;
@property(readonly) NSUInteger attributeComponents, attributeLocation, attributeOffset;
/* Initial private descriptor slice: one vertex attribute at this location. */
- (void)mineSetVertexAttributeLocation:(NSUInteger)location components:(NSUInteger)components offset:(NSUInteger)offset;
@end
@interface MTLRenderPipelineState : NSObject {
@public mine_metal_handle _handle; id<MTLDevice> _device;
    uint32_t _vertexStreams;
    BOOL _perDrawRaster, _supportIndirectCommandBuffers;
    NSString *_label;
}
@property(readonly,retain) id<MTLDevice> device;
@property(readonly,copy) NSString *label;
@property(readonly) BOOL supportIndirectCommandBuffers;
@end
@interface MTLBuffer : NSObject {
@public mine_metal_handle _handle; id<MTLDevice> _device; NSUInteger _length,_storageMode,_resourceOptions;
 id<MTLHeap> _heap; NSUInteger _heapOffset;
@private NSMutableDictionary *_argumentResources;
}
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) NSUInteger length,storageMode,cpuCacheMode,hazardTrackingMode;
@property(readonly) MTLResourceOptions resourceOptions;
@property(copy) NSString *label;
@property(readonly) id<MTLHeap> heap;
@property(readonly) NSUInteger heapOffset;
- (void)makeAliasable;
- (BOOL)isAliasable;
- (void *)contents;
- (void)didModifyRange:(NSRange)range;
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow;
@end
typedef struct { double red,green,blue,alpha; } MTLClearColor;
static inline MTLClearColor MTLClearColorMake(double r,double g,double b,double a){return (MTLClearColor){r,g,b,a};}
enum { MTLLoadActionDontCare=0,MTLLoadActionLoad=1,MTLLoadActionClear=2,MTLStoreActionDontCare=0,MTLStoreActionStore=1,
       MTLStoreActionMultisampleResolve=2,MTLStoreActionStoreAndMultisampleResolve=3 };
@interface MTLTextureDescriptor : NSObject <NSCopying> {
 NSUInteger _textureType,_pixelFormat,_width,_height,_depth,_mipmapLevelCount,_sampleCount,_arrayLength,_resourceOptions,_usage,_storageMode;
}
@property NSUInteger textureType,pixelFormat,width,height,depth,mipmapLevelCount,sampleCount,arrayLength,resourceOptions,usage,storageMode,cpuCacheMode,hazardTrackingMode;
@property BOOL allowGPUOptimizedContents;
+ (instancetype)texture2DDescriptorWithPixelFormat:(NSUInteger)format width:(NSUInteger)width height:(NSUInteger)height mipmapped:(BOOL)mipmapped;
@end
@interface MTLTexture : NSObject {
@public mine_metal_handle _handle; id<MTLDevice> _device; IOSurfaceRef _surface; NSUInteger _width,_height,_pixelFormat,_usage;
 NSUInteger _textureType,_arrayLength,_storageMode,_sampleCount,_mipmapLevelCount,_resourceOptions;
 id<MTLHeap> _heap; NSUInteger _heapOffset;
}
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) NSUInteger width,height,pixelFormat,usage;
@property(readonly) NSUInteger textureType,arrayLength,storageMode,sampleCount,mipmapLevelCount,resourceOptions,cpuCacheMode,hazardTrackingMode;
@property(copy) NSString *label;
@property(readonly) id<MTLHeap> heap;
@property(readonly) NSUInteger heapOffset;
@property(readonly) MTLBuffer *buffer;
@property(readonly) NSUInteger bufferOffset, bufferBytesPerRow, depth;
@property(readonly,getter=isFramebufferOnly) BOOL framebufferOnly;
- (MTLTexture *)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat;
- (void)makeAliasable;
- (BOOL)isAliasable;
@property(readonly) IOSurfaceRef iosurface;
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level;
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)imageBytes
      fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row;
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice
            withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)imageBytes;
@end
@interface MTLRenderPassAttachmentDescriptor : NSObject <NSCopying> {
 MTLTexture *_texture,*_resolveTexture;
 NSUInteger _loadAction,_storeAction,_level,_slice,_depthPlane,_resolveLevel,_resolveSlice,_resolveDepthPlane;
}
@property(retain) MTLTexture *texture,*resolveTexture;
@property NSUInteger loadAction,storeAction,level,slice,resolveLevel,resolveSlice;
@property NSUInteger depthPlane,resolveDepthPlane;
@end
@interface MTLRenderPassColorAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
 MTLClearColor _clearColor;
}
@property MTLClearColor clearColor;
@end
@interface MTLRenderPassColorAttachmentDescriptorArray : NSObject {
 NSMutableArray *_items;
}
- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)value atIndexedSubscript:(NSUInteger)index;
@end
typedef NSUInteger MTLMultisampleDepthResolveFilter;
enum {
 MTLMultisampleDepthResolveFilterSample0=0, MTLMultisampleDepthResolveFilterMin=1, MTLMultisampleDepthResolveFilterMax=2
};
typedef NSUInteger MTLMultisampleStencilResolveFilter;
enum {
 MTLMultisampleStencilResolveFilterSample0=0, MTLMultisampleStencilResolveFilterDepthResolvedSample=1
};
@interface MTLRenderPassDepthAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
 double _clearDepth;
 MTLMultisampleDepthResolveFilter _depthResolveFilter;
}
@property double clearDepth;
@property MTLMultisampleDepthResolveFilter depthResolveFilter;
@end
@interface MTLRenderPassStencilAttachmentDescriptor : MTLRenderPassAttachmentDescriptor {
 uint32_t _clearStencil;
 MTLMultisampleStencilResolveFilter _stencilResolveFilter;
}
@property uint32_t clearStencil;
@property MTLMultisampleStencilResolveFilter stencilResolveFilter;
@end
@interface MTLRenderPassDescriptor : NSObject <NSCopying> {
 MTLRenderPassColorAttachmentDescriptorArray *_colorAttachments;
 MTLRenderPassDepthAttachmentDescriptor *_depthAttachment;
 MTLRenderPassStencilAttachmentDescriptor *_stencilAttachment;
 NSUInteger _renderTargetWidth,_renderTargetHeight,_defaultRasterSampleCount;
}
@property(readonly,retain) MTLRenderPassColorAttachmentDescriptorArray *colorAttachments;
@property(copy) MTLRenderPassDepthAttachmentDescriptor *depthAttachment;
@property(copy) MTLRenderPassStencilAttachmentDescriptor *stencilAttachment;
@property NSUInteger renderTargetWidth,renderTargetHeight,defaultRasterSampleCount;
+ (instancetype)renderPassDescriptor;
@end
@protocol MTLDrawable <NSObject>
- (void)present;
- (void)presentAtTime:(double)time;
- (void)presentAfterMinimumDuration:(double)duration;
@property(readonly) NSUInteger drawableID;
@property(readonly) double presentedTime;
@end
/* Real Metal command-buffer lifecycle values. Mine reports Completed only after
 * the backend fence retires, and Error whenever a recorded operation failed. */
typedef NSUInteger MTLCommandBufferStatus;
enum {
    MTLCommandBufferStatusNotEnqueued=0, MTLCommandBufferStatusEnqueued=1,
    MTLCommandBufferStatusCommitted=2, MTLCommandBufferStatusScheduled=3,
    MTLCommandBufferStatusCompleted=4, MTLCommandBufferStatusError=5
};
typedef NSUInteger MTLCommandBufferError;
enum {
    MTLCommandBufferErrorNone=0, MTLCommandBufferErrorInternal=1,
    MTLCommandBufferErrorTimeout=2, MTLCommandBufferErrorPageFault=3,
    MTLCommandBufferErrorBlacklisted=4, MTLCommandBufferErrorNotPermitted=7,
    MTLCommandBufferErrorOutOfMemory=8, MTLCommandBufferErrorInvalidResource=9,
    MTLCommandBufferErrorMemoryless=10, MTLCommandBufferErrorDeviceRemoved=11
};
FOUNDATION_EXPORT NSString *const MTLCommandBufferErrorDomain;
@interface MTLCommandBuffer : NSObject {
@public mine_metal_handle _handle; id<MTLDevice> _device; BOOL _committed,_encoderActive; MTLTexture *_targetTexture; NSError *_error; id<MTLDrawable> _minePresentationDrawable; NSMutableArray *_mineOutputTextures;
}
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) MTLCommandBufferStatus status;
@property(readonly,retain) NSError *error;
@property(readonly,getter=isCommitted) BOOL committed;
@property(readonly,retain) id<MTLCommandQueue> commandQueue;
@property(copy) NSString *label;
- (void)enqueue;
- (void)waitUntilScheduled;
- (void)addScheduledHandler:(void (^)(MTLCommandBuffer *))handler;
- (void)addCompletedHandler:(void (^)(MTLCommandBuffer *))handler;
- (id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (MTLRenderCommandEncoder *)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)descriptor;
- (void)encodeWaitForEvent:(id<MTLEvent>)event value:(uint64_t)value;
- (void)encodeSignalEvent:(id<MTLEvent>)event value:(uint64_t)value;
- (void)presentDrawable:(id<MTLDrawable>)drawable;
- (void)commit;
- (void)waitUntilCompleted;
/* Private offscreen validation API; this is an explicit readback, not a display present. */
- (BOOL)mineReadbackRGBA8:(void *)bytes length:(NSUInteger)length;
@end
typedef NSUInteger MTLRenderStages;
enum {
    MTLRenderStageVertex=1u<<0, MTLRenderStageFragment=1u<<1, MTLRenderStageTile=1u<<2,
    MTLRenderStageObject=1u<<3, MTLRenderStageMesh=1u<<4
};
@interface MTLRenderCommandEncoder : NSObject {
    MTLCommandBuffer *_command; MTLRenderPipelineState *_pipeline; MTLBuffer *_vertex;
    NSUInteger _vertexOffset, _first, _count; NSData *_fragmentBytes; BOOL _ended;
}
@property(copy) NSString *label;
- (void)setRenderPipelineState:(MTLRenderPipelineState *)pipelineState;
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state;
- (void)updateFence:(id<MTLFence>)fence afterStages:(MTLRenderStages)stages;
- (void)waitForFence:(id<MTLFence>)fence beforeStages:(MTLRenderStages)stages;
- (void)setViewport:(MTLViewport)viewport;
- (void)setScissorRect:(MTLScissorRect)rect;
- (void)setCullMode:(MTLCullMode)mode;
- (void)setFrontFacingWinding:(MTLWinding)winding;
- (void)setDepthClipMode:(MTLDepthClipMode)mode;
- (void)setTriangleFillMode:(MTLTriangleFillMode)mode;
- (void)setDepthBias:(float)bias slopeScale:(float)slopeScale clamp:(float)clamp;
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
- (void)setStencilReferenceValue:(uint32_t)referenceValue;
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue;
- (void)setVertexBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setVertexBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)setVertexTexture:(MTLTexture *)texture atIndex:(NSUInteger)index;
- (void)setVertexTextures:(MTLTexture *const *)textures withRange:(NSRange)range;
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setVertexSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range;
- (void)setFragmentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index;
- (void)setFragmentBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range;
- (void)setFragmentTexture:(MTLTexture *)texture atIndex:(NSUInteger)index;
- (void)setFragmentTextures:(MTLTexture *const *)textures withRange:(NSRange)range;
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index;
- (void)setFragmentSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range;
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount instanceCount:(NSUInteger)instanceCount baseInstance:(NSUInteger)baseInstance;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)instances;
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)instances baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance;
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(MTLBuffer *)buffer indirectBufferOffset:(NSUInteger)offset;
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)commands withRange:(NSRange)range;
- (void)endEncoding;
@end

@interface NSObject (MineGraphicsDeviceMethods)
- (MTLRenderPipelineState *)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error;
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
@end
@interface NSObject (MineGraphicsQueueMethods)
- (MTLCommandBuffer *)commandBuffer;
@end
FOUNDATION_EXPORT id<MTLDevice> MTLCreateSystemDefaultDevice(void) __attribute__((ns_returns_retained));
FOUNDATION_EXPORT NSArray<id<MTLDevice>> *MTLCopyAllDevices(void) __attribute__((ns_returns_retained));
typedef NSString *MTLDeviceNotificationName __attribute__((swift_wrapper(struct)));
typedef void (^MTLDeviceNotificationHandler)(id<MTLDevice>, MTLDeviceNotificationName);
FOUNDATION_EXPORT MTLDeviceNotificationName const MTLDeviceWasAddedNotification;
FOUNDATION_EXPORT MTLDeviceNotificationName const MTLDeviceRemovalRequestedNotification;
FOUNDATION_EXPORT MTLDeviceNotificationName const MTLDeviceWasRemovedNotification;
FOUNDATION_EXPORT NSArray<id<MTLDevice>> *MTLCopyAllDevicesWithObserver(id<NSObject> *, MTLDeviceNotificationHandler)
    __attribute__((ns_returns_retained));
FOUNDATION_EXPORT void MTLRemoveDeviceObserver(id<NSObject>);

typedef NS_ENUM(NSInteger, MTLCaptureDestination) {
    MTLCaptureDestinationDeveloperTools = 1,
    MTLCaptureDestinationGPUTraceDocument,
};
typedef NS_ENUM(NSInteger, MTLCaptureError) {
    MTLCaptureErrorNotSupported = 1,
    MTLCaptureErrorAlreadyCapturing,
    MTLCaptureErrorInvalidDescriptor,
};
FOUNDATION_EXPORT NSErrorDomain const MTLCaptureErrorDomain;

@interface MTLCaptureDescriptor : NSObject <NSCopying>
@property(retain, nullable) id captureObject;
@property MTLCaptureDestination destination;
@property(copy, nullable) NSURL *outputURL;
@end

@interface MTLCaptureManager : NSObject
+ (instancetype)sharedCaptureManager;
- (id)newCaptureScopeWithCommandQueue:(id)queue;
- (BOOL)supportsDestination:(MTLCaptureDestination)destination;
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)descriptor error:(NSError **)error;
- (BOOL)isCapturing;
- (void)stopCapture;
@end

@interface MTLDepthStencilDescriptor : NSObject <NSCopying> {
    NSUInteger _depthCompareFunction;
    BOOL _depthWriteEnabled;
    id _frontFaceStencil;
    id _backFaceStencil;
    NSString *_label;
}
@property NSUInteger depthCompareFunction;
@property BOOL depthWriteEnabled;
@property(copy) id frontFaceStencil;
@property(copy) id backFaceStencil;
@property(copy, nullable) NSString *label;
@end
@protocol MTLDepthStencilState <NSObject>
@property(readonly) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@end

enum {
    MTLSamplerMinMagFilterNearest=0, MTLSamplerMinMagFilterLinear=1,
    MTLSamplerMipFilterNotMipmapped=0, MTLSamplerMipFilterNearest=1, MTLSamplerMipFilterLinear=2,
    MTLSamplerAddressModeClampToEdge=0, MTLSamplerAddressModeRepeat=2,
    MTLSamplerAddressModeMirrorRepeat=3, MTLSamplerAddressModeClampToZero=4
};
@protocol MTLSamplerState <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(readonly, nullable) NSString *label;
@end
@interface MTLSamplerDescriptor : NSObject <NSCopying> {
    NSUInteger _minFilter, _magFilter, _mipFilter, _sAddressMode, _tAddressMode, _rAddressMode, _compareFunction;
    NSUInteger _maxAnisotropy, _borderColor;
    float _lodMinClamp, _lodMaxClamp;
    BOOL _normalizedCoordinates, _supportArgumentBuffers, _lodAverage;
    NSString *_label;
}
@property NSUInteger minFilter, magFilter, mipFilter, sAddressMode, tAddressMode, rAddressMode, compareFunction;
@property NSUInteger maxAnisotropy, borderColor;
@property float lodMinClamp, lodMaxClamp;
@property BOOL normalizedCoordinates, supportArgumentBuffers, lodAverage;
@property(copy, nullable) NSString *label;
@end

@interface MTLStencilDescriptor : NSObject <NSCopying> {
    NSUInteger _stencilCompareFunction, _stencilFailureOperation, _depthFailureOperation, _depthStencilPassOperation, _readMask, _writeMask;
}
@property NSUInteger stencilCompareFunction, stencilFailureOperation, depthFailureOperation, depthStencilPassOperation, readMask, writeMask;
@end

enum {
    MTLVertexFormatInvalid=0, MTLVertexFormatUChar2Normalized=7,MTLVertexFormatUChar3Normalized=8,MTLVertexFormatUChar4Normalized=9,
    MTLVertexFormatUCharNormalized=47, MTLVertexFormatFloat=28, MTLVertexFormatFloat2=29,
    MTLVertexFormatFloat3=30, MTLVertexFormatFloat4=31,
    MTLVertexStepFunctionConstant=0, MTLVertexStepFunctionPerVertex=1, MTLVertexStepFunctionPerInstance=2
};
@interface MTLVertexAttributeDescriptor : NSObject {
    NSUInteger _format, _offset, _bufferIndex;
}
@property NSUInteger format, offset, bufferIndex;
@end
@interface MTLVertexBufferLayoutDescriptor : NSObject {
    NSUInteger _stepFunction, _stepRate, _stride;
}
@property NSUInteger stepFunction, stepRate, stride;
@end
@interface MTLVertexDescriptor : NSObject <NSCopying>
+ (instancetype)vertexDescriptor;
@property(readonly,retain) NSArray<MTLVertexAttributeDescriptor *> *attributes;
@property(readonly,retain) NSArray<MTLVertexBufferLayoutDescriptor *> *layouts;
@end

enum { MTLCPUCacheModeDefaultCache=0, MTLCPUCacheModeWriteCombined=1 };
enum { MTLHazardTrackingModeDefault=0, MTLHazardTrackingModeUntracked=1, MTLHazardTrackingModeTracked=2 };
enum { MTLHeapTypeAutomatic=0, MTLHeapTypePlacement=1, MTLHeapTypeSparse=2 };
enum { MTLSparsePageSize16=101, MTLSparsePageSize64=102, MTLSparsePageSize256=103 };
typedef NSUInteger MTLDataType;
enum {
    MTLDataTypeNone=0, MTLDataTypeStruct=1, MTLDataTypeArray=2,
    MTLDataTypeFloat=3, MTLDataTypeFloat2=4, MTLDataTypeFloat3=5, MTLDataTypeFloat4=6,
    MTLDataTypeFloat2x2=7, MTLDataTypeFloat2x3, MTLDataTypeFloat2x4,
    MTLDataTypeFloat3x2, MTLDataTypeFloat3x3, MTLDataTypeFloat3x4,
    MTLDataTypeFloat4x2, MTLDataTypeFloat4x3, MTLDataTypeFloat4x4,
    MTLDataTypeHalf=16, MTLDataTypeHalf2, MTLDataTypeHalf3, MTLDataTypeHalf4,
    MTLDataTypeHalf2x2=20, MTLDataTypeHalf2x3, MTLDataTypeHalf2x4,
    MTLDataTypeHalf3x2, MTLDataTypeHalf3x3, MTLDataTypeHalf3x4, MTLDataTypeHalf4x2, MTLDataTypeHalf4x3, MTLDataTypeHalf4x4,
    MTLDataTypeInt=29, MTLDataTypeInt2, MTLDataTypeInt3, MTLDataTypeInt4,
    MTLDataTypeUInt, MTLDataTypeUInt2, MTLDataTypeUInt3, MTLDataTypeUInt4,
    MTLDataTypeShort, MTLDataTypeShort2, MTLDataTypeShort3, MTLDataTypeShort4,
    MTLDataTypeUShort, MTLDataTypeUShort2, MTLDataTypeUShort3, MTLDataTypeUShort4,
    MTLDataTypeChar, MTLDataTypeChar2, MTLDataTypeChar3, MTLDataTypeChar4,
    MTLDataTypeUChar, MTLDataTypeUChar2, MTLDataTypeUChar3, MTLDataTypeUChar4,
    MTLDataTypeBool, MTLDataTypeBool2, MTLDataTypeBool3, MTLDataTypeBool4,
    MTLDataTypeTexture=58, MTLDataTypeSampler=59, MTLDataTypePointer=60,
    MTLDataTypeLong=81, MTLDataTypeLong2, MTLDataTypeLong3, MTLDataTypeLong4,
    MTLDataTypeULong=85, MTLDataTypeULong2, MTLDataTypeULong3, MTLDataTypeULong4
};

@interface MTLVertexAttribute : NSObject
@property(readonly) NSString *name;
@property(readonly) NSUInteger attributeIndex;
@property(readonly) MTLDataType attributeType;
@property(readonly,getter=isActive) BOOL active;
@property(readonly,getter=isPatchData) BOOL patchData;
@property(readonly,getter=isPatchControlPointData) BOOL patchControlPointData;
@end

@interface MTLAttribute : NSObject
@property(readonly) NSString *name;
@property(readonly) NSUInteger attributeIndex;
@property(readonly) MTLDataType attributeType;
@property(readonly,getter=isActive) BOOL active;
@property(readonly,getter=isPatchData) BOOL patchData;
@property(readonly,getter=isPatchControlPointData) BOOL patchControlPointData;
@end

typedef NSUInteger MTLArgumentType;
enum { MTLArgumentTypeBuffer=0, MTLArgumentTypeThreadgroupMemory=1, MTLArgumentTypeTexture=2, MTLArgumentTypeSampler=3 };
typedef NSUInteger MTLArgumentAccess;
enum { MTLArgumentAccessReadOnly=0, MTLArgumentAccessReadWrite=1, MTLArgumentAccessWriteOnly=2 };
@class MTLStructMember;
@interface MTLType : NSObject
@property(readonly) MTLDataType dataType;
@end
@interface MTLArrayType : MTLType
@property(readonly) NSUInteger arrayLength, stride;
@property(readonly) MTLDataType elementType;
@end
@interface MTLStructType : MTLType
@property(readonly) NSArray<MTLStructMember *> *members;
- (MTLStructMember *)memberByName:(NSString *)name;
@end
@interface MTLStructMember : NSObject
@property(readonly) NSString *name;
@property(readonly) MTLDataType dataType;
@property(readonly) NSUInteger offset;
- (MTLArrayType *)arrayType;
@end
@protocol MTLBinding <NSObject>
@property(readonly) NSString *name;
@property(readonly) NSUInteger type, access, index;
@property(readonly,getter=isUsed) BOOL used;
@property(readonly,getter=isArgument) BOOL argument;
@end
@interface MTLArgument : NSObject <MTLBinding>
@property(readonly) NSString *name;
@property(readonly) MTLArgumentType type;
@property(readonly) MTLArgumentAccess access;
@property(readonly) NSUInteger threadgroupMemoryAlignment, threadgroupMemoryDataSize;
@property(readonly) NSUInteger index, bufferAlignment, bufferDataSize, textureType, arrayLength;
@property(readonly) MTLDataType bufferDataType, textureDataType;
@property(readonly) MTLStructType *bufferStructType;
@property(readonly,getter=isActive) BOOL active;
@property(readonly,getter=isDepthTexture) BOOL depthTexture;
@end
@interface MTLRenderPipelineReflection : NSObject
@property(readonly) NSArray<MTLArgument *> *vertexArguments, *fragmentArguments;
@end
@interface MTLComputePipelineReflection : NSObject
@property(readonly) NSArray<MTLArgument *> *arguments;
@property(readonly) NSArray<id<MTLBinding>> *bindings;
@end

@interface MTLHeapDescriptor : NSObject <NSCopying> {
    NSUInteger _size, _storageMode, _cpuCacheMode, _hazardTrackingMode, _resourceOptions, _type, _sparsePageSize;
}
@property NSUInteger size, storageMode, cpuCacheMode, hazardTrackingMode, resourceOptions, type, sparsePageSize;
@end
@protocol MTLHeap <NSObject>
@property(readonly,retain) id<MTLDevice> device;
@property(copy) NSString *label;
@property(readonly) NSUInteger size, usedSize, currentAllocatedSize, storageMode, cpuCacheMode, type;
@property(readonly) NSUInteger hazardTrackingMode;
@property(readonly) MTLResourceOptions resourceOptions;
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options;
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options offset:(NSUInteger)offset;
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor;
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor offset:(NSUInteger)offset;
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment;
@end

@interface MTLLinkedFunctions : NSObject <NSCopying> {
    NSArray *_functions, *_binaryFunctions, *_privateFunctions;
    NSDictionary *_groups;
}
@property(copy) NSArray *functions, *binaryFunctions, *privateFunctions;
@property(copy) NSDictionary *groups;
@end

@interface MTLFunctionConstantValues : NSObject <NSCopying>
- (void)setConstantValue:(const void *)value type:(MTLDataType)type atIndex:(NSUInteger)index;
- (void)setConstantValues:(const void *)values type:(MTLDataType)type withRange:(NSRange)range;
- (void)setConstantValue:(const void *)value type:(MTLDataType)type withName:(NSString *)name;
- (void)reset;
@property(readonly) NSUInteger mineConstantCount;
@end

@interface MTLFunctionDescriptor : NSObject <NSCopying> {
    NSString *_name, *_specializedName;
    MTLFunctionConstantValues *_constantValues;
    MTLLinkedFunctions *_linkedFunctions;
    NSUInteger _options;
}
@property(copy) NSString *name, *specializedName;
@property(copy) MTLFunctionConstantValues *constantValues;
@property(copy) MTLLinkedFunctions *linkedFunctions;
@property NSUInteger options;
+ (instancetype)functionDescriptor;
@end

@interface MTLComputePipelineDescriptor : NSObject <NSCopying> {
    NSString *_label;
    id<MTLFunction> _computeFunction;
    MTLLinkedFunctions *_linkedFunctions;
    NSArray<id<MTLDynamicLibrary>> *_preloadedLibraries;
    NSArray<id<MTLBinaryArchive>> *_binaryArchives;
    id _stageInputDescriptor;
    BOOL _threadGroupSizeIsMultipleOfThreadExecutionWidth, _supportIndirectCommandBuffers;
    NSUInteger _maxTotalThreadsPerThreadgroup;
}
@property(copy) NSString *label;
@property(retain) id<MTLFunction> computeFunction;
@property(copy) MTLLinkedFunctions *linkedFunctions;
@property(copy) NSArray<id<MTLDynamicLibrary>> *preloadedLibraries;
@property(copy, nullable) NSArray<id<MTLBinaryArchive>> *binaryArchives;
@property(copy) id stageInputDescriptor;
@property BOOL threadGroupSizeIsMultipleOfThreadExecutionWidth;
@property BOOL supportIndirectCommandBuffers;
@property NSUInteger maxTotalThreadsPerThreadgroup;
- (void)reset;
@end

@interface MTLArgumentDescriptor : NSObject <NSCopying> {
    NSUInteger _dataType, _index, _arrayLength, _access, _textureType, _constantBlockAlignment;
}
@property NSUInteger dataType, index, arrayLength, access, textureType, constantBlockAlignment;
+ (instancetype)argumentDescriptor;
@end
