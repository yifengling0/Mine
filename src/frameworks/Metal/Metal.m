/* SPDX-License-Identifier: MIT -- real Native-backed initial Metal objects. */
#import <Metal/Metal.h>
#import <Block.h>
#import "RenderPassStorage.h"
#include "ResourceOptions.h"
#include "FunctionConstants.h"
#include <mine/metal_abi.h>
#include <mine/color_program.h>
#include <mine/pixel_abi.h>
#include <mine_gfx.h>
#include <mine_msl.h>
#include <mine_tensor.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
NSString *const MTLLibraryErrorDomain=@"MTLLibraryErrorDomain";
NSString *const MTLDynamicLibraryDomain=@"MTLDynamicLibraryDomain";
NSString *const MTLCommandBufferErrorDomain=@"MTLCommandBufferErrorDomain";
NSErrorDomain const MTLBinaryArchiveDomain=@"MTLBinaryArchiveDomain";
/* Command-buffer failures carry their own domain and Metal's documented codes;
 * they never masquerade as library compile failures. */
static MTLCommandBufferError commandBufferErrorCode(int status) {
    switch(status) {
    case MINE_METAL_UNSUPPORTED:return MTLCommandBufferErrorInvalidResource;
    case MINE_METAL_INVALID:return MTLCommandBufferErrorInvalidResource;
    case MINE_METAL_BACKEND:return MTLCommandBufferErrorInternal;
    case MINE_METAL_TIMEOUT:return MTLCommandBufferErrorTimeout;
    case MINE_METAL_NOT_FOUND:return MTLCommandBufferErrorInvalidResource;
    case MINE_METAL_COMPILE:return MTLCommandBufferErrorInternal;
    default:return MTLCommandBufferErrorInternal;
    }
}
static void libraryError(NSError **error,int status,const char *text) {
    if(getenv("MINE_TRACE_METAL_ERRORS"))fprintf(stderr,"mine: Metal library error %d: %s\n",status,text?text:"");
    if(!error)return;
    NSInteger code=status==MINE_METAL_UNSUPPORTED?MTLLibraryErrorUnsupported:
        (status==MINE_METAL_INTERNAL||status==MINE_METAL_BACKEND)?MTLLibraryErrorInternal:MTLLibraryErrorCompileFailure;
    NSString *message=[NSString stringWithUTF8String:text&&*text?text:"Mine Metal: operation failed"];
    *error=[NSError errorWithDomain:MTLLibraryErrorDomain code:code
        userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void releaseHandle(mine_metal_handle h) {
    if(!h)return;char d[256];int status=mine_metal_handle_release(h,d,sizeof(d));
    if(status)fprintf(stderr,"mine: Metal object release failed: %s\n",d);
}
@interface MineMetalTemporalContext : NSObject {
@public
    mine_metal_handle _handle;
}
@end
@implementation MineMetalTemporalContext
- (void)dealloc { releaseHandle(_handle); [super dealloc]; }
@end

static BOOL isFloatPlaneFormat(MTLPixelFormat format) {
    return format==MTLPixelFormatR16Float||format==MTLPixelFormatR32Float||
           format==MTLPixelFormatRG16Float||format==MTLPixelFormatRG32Float;
}
static void metalRaise(NSString *reason);
@interface MineMTLDevice : NSObject <MTLDevice> {
@public mine_metal_handle _handle;
    NSString *_name;
    uint64_t _registryID;
    BOOL _lowPower;
    NSUInteger _maxThreadgroupMemoryLength;
    MTLSize _maxThreadsPerThreadgroup;
    uint64_t _recommendedMaxWorkingSetSize;
    uint64_t _maxBufferLength;
    uint32_t _capabilityFlags;
    uint32_t _maxTextureDimension2D;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle info:(const mine_metal_device_info *)info adapter:(const mine_gfx_adapter *)adapter;
- (id<MTLSharedEvent>)mineNewSharedEventFromHandle:(MTLSharedEventHandle *)sharedEventHandle;
@end
@interface MineMTLCommandQueue : NSObject <MTLCommandQueue> {
@public mine_metal_handle _handle;
@private
    id<MTLDevice> _device;
    NSString *_label;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device;
@end
@interface MineMTLFence : NSObject <MTLFence> {
@public
    mine_metal_handle _handle;
@private
    id<MTLDevice> _device;
    NSString *_label;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device;
@end
@interface MineMTLEvent : NSObject <MTLEvent> {
@public mine_metal_handle _handle;
@private
    id<MTLDevice> _device;
    NSString *_label;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device;
@end
@interface MineMTLSharedEvent : MineMTLEvent <MTLSharedEvent>
@end
@interface MTLCommandBuffer (MineQueue)
- (instancetype)initWithQueue:(MineMTLCommandQueue *)queue;
@end
@interface MineMTLLibrary : NSObject <MTLLibrary> {
@public
    mine_metal_handle _handle;
    NSURL *_sourceURL;
    NSArray<NSString *> *_dependencies;
    NSMutableDictionary *_loadedProviders;
    NSString *_installName;
    MTLLibraryType _type;
@private
    id<MTLDevice> _device;
    NSString *_label;
    NSArray *_functionNames;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device;
@end
@interface MineMTLDynamicLibrary : NSObject <MTLDynamicLibrary> {
@public MineMTLLibrary *_library;
}
- (instancetype)initWithLibrary:(MineMTLLibrary *)library;
@end
@interface MineMTLFunction : NSObject <MTLFunction> {
@public mine_metal_handle _handle;
    MineMTLLibrary *_library;
    id<MTLDevice> _device;
    NSString *_name;
    MTLFunctionType _functionType;
    NSArray<MTLVertexAttribute *> *_vertexAttributes;
    NSArray<MTLAttribute *> *_stageInputAttributes;
    struct mine_color_program *_mineColorProgram;
    BOOL _triedColorProgram;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle library:(MineMTLLibrary *)library info:(const mine_metal_function_info *)info;
@end
static id<MTLLibrary> mineNewBinaryLibrary(MineMTLDevice *,dispatch_data_t,NSError **);
static MineMTLLibrary *newBinaryLibraryBytes(MineMTLDevice *,const void *,size_t,NSURL *,NSError **);
static BOOL validMacroName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    const char *text = name.UTF8String;
    if (!text || !*text || strlen(text) != [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return NO;
    for (const char *p = text; *p; ++p) {
        if (*p == '_' || (*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') ||
            (p != text && *p >= '0' && *p <= '9')) continue;
        return NO;
    }
    return YES;
}

static NSString *normalizeMSLSubheaders(NSString *source) {
    static NSArray<NSString *> *subheaders = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        subheaders = [@[
            @"<metal_graphics>", @"<metal_common>", @"<metal_math>", @"<metal_geometric>",
            @"<metal_matrix>", @"<metal_relational>", @"<metal_integer>", @"<metal_texture>",
            @"<metal_compute>", @"<metal_pack>", @"<metal_atomic>", @"<metal_interpolation>",
            @"<metal_quadgroup>", @"<metal_simdgroup>", @"<metal_simdgroup_matrix>",
            @"<metal_types>"
        ] retain];
    });
    BOOL found = NO;
    for (NSString *hdr in subheaders) {
        if ([source rangeOfString:hdr].location != NSNotFound) { found = YES; break; }
    }
    if (!found) return source;
    BOOL hasStdlib = [source rangeOfString:@"<metal_stdlib>"].location != NSNotFound;
    NSMutableString *out = [NSMutableString stringWithCapacity:source.length + 32];
    NSArray<NSString *> *lines = [source componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < lines.count; ++i) {
        NSString *line = lines[i];
        BOOL replaced = NO;
        if ([line rangeOfString:@"#include"].location != NSNotFound) {
            for (NSString *hdr in subheaders) {
                if ([line rangeOfString:hdr].location != NSNotFound) {
                    if (!hasStdlib) {
                        [out appendString:@"#include <metal_stdlib>"];
                        hasStdlib = YES;
                    } else {
                        [out appendString:@"/* subheader in metal_stdlib */"];
                    }
                    replaced = YES;
                    break;
                }
            }
        }
        if (!replaced) [out appendString:line];
        if (i + 1 < lines.count) [out appendString:@"\n"];
    }
    return out;
}

static NSString *sourceWithMacros(NSString *source, NSDictionary *definitions, NSError **error) {
    if (!definitions.count) return source;
    NSArray *names = definitions.allKeys;
    for (id name in names) {
        if (!validMacroName(name)) {
            libraryError(error, MINE_METAL_INVALID, "invalid Metal preprocessor macro name");
            return nil;
        }
    }
    NSMutableString *combined = [NSMutableString stringWithCapacity:source.length];
    // Identical dictionaries must share compiled libraries regardless of insertion order.
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
        id value = [definitions objectForKey:name];
        if ([value isKindOfClass:[NSNumber class]]) value = [value stringValue];
        if (![value isKindOfClass:[NSString class]]) {
            libraryError(error, MINE_METAL_INVALID, "Metal preprocessor macro values must be NSString or NSNumber");
            return nil;
        }
        NSString *replacement = value;
        const char *text = replacement.UTF8String;
        NSUInteger size = [replacement lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (!text || strlen(text) != size || strpbrk(text, "\r\n")) {
            libraryError(error, MINE_METAL_INVALID, "invalid Metal preprocessor macro replacement");
            return nil;
        }
        // The separator also prevents an ending backslash from splicing two definitions.
        [combined appendFormat:@"#define %@ %@ /**/\n", name, replacement];
    }
    [combined appendString:@"#line 1\n"];
    [combined appendString:source];
    return combined;
}
@implementation MTLCompileOptions
@synthesize fastMathEnabled=_fastMathEnabled,preserveInvariance=_preserveInvariance,languageVersion=_languageVersion,
            optimizationLevel=_optimizationLevel,libraryType=_libraryType,preprocessorMacros=_preprocessorMacros,
            installName=_installName,libraries=_libraries;
- (instancetype)init {
    if((self=[super init])){_fastMathEnabled=YES;_languageVersion=MTLLanguageVersion1_2;}
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLCompileOptions *copy=[[[self class] allocWithZone:zone]init];
    copy.fastMathEnabled=_fastMathEnabled;copy.preserveInvariance=_preserveInvariance;
    copy.languageVersion=_languageVersion;copy.optimizationLevel=_optimizationLevel;copy.libraryType=_libraryType;
    copy.preprocessorMacros=_preprocessorMacros;copy.installName=_installName;copy.libraries=_libraries;
    return copy;
}
- (void)dealloc {[_preprocessorMacros release];[_installName release];[_libraries release];[super dealloc];}
@end
@implementation MineMTLDevice
- (BOOL)mineSupportsTemporalScale {
    return mine_host_metal_temporal_supported(_handle) != 0;
}
- (id)mineNewTemporalContext:(const mine_metal_temporal_descriptor *)descriptor {
    MineMetalTemporalContext *context=[MineMetalTemporalContext new];
    char diagnostic[256]={0};
    if (mine_host_metal_temporal_create(_handle,descriptor,&context->_handle,diagnostic,sizeof(diagnostic))) {
        if (getenv("MINE_TRACE_METAL_ERRORS")) fprintf(stderr,"mine: %s\n",diagnostic);
        [context release];
        return nil;
    }
    return context;
}
- (instancetype)initWithHandle:(mine_metal_handle)handle info:(const mine_metal_device_info *)info adapter:(const mine_gfx_adapter *)adapter {
    if((self=[super init])){
        _handle=handle;
        _name=[[NSString alloc]initWithUTF8String:info->name];
        _registryID=adapter->registry_id;
        _lowPower=adapter->low_power!=0;
        _maxThreadgroupMemoryLength = info->max_threadgroup_memory_length;
        const uint32_t *axes = info->max_threads_per_threadgroup;
        _maxThreadsPerThreadgroup = MTLSizeMake(axes[0], axes[1], axes[2]);
        if (info->struct_size >= sizeof(mine_metal_device_info)) {
            _recommendedMaxWorkingSetSize = info->recommended_max_working_set_size;
            _maxBufferLength = info->max_buffer_length;
            _capabilityFlags = info->capability_flags;
            _maxTextureDimension2D = info->max_texture_dimension_2d;
        }
        if (!_recommendedMaxWorkingSetSize)
            _recommendedMaxWorkingSetSize = _lowPower ? (1ull << 31) : (1ull << 32);
        if (!_maxBufferLength)
            _maxBufferLength = 1ull << 30;
    }
    return self;
}
- (NSString *)name {return _name;}
- (uint64_t)registryID {return _registryID;}
- (BOOL)isLowPower {return _lowPower;}
- (BOOL)isHeadless {return NO;}
/* low_power is set only for Vulkan's INTEGRATED_GPU physical-device type.
 * A discrete device alone says nothing about a soldered, slotted or external
 * connection. The adapter ABI does not currently carry physical-slot metadata. */
- (MTLDeviceLocation)location {return _lowPower?MTLDeviceLocationBuiltIn:MTLDeviceLocationUnspecified;}
- (NSUInteger)locationNumber {return 0;}
/* This backend has no removable-device or cross-device peer-group contract.
 * Zero transfer rate also leaves unreported PCI/Thunderbolt bandwidth unknown;
 * it must not be inferred from Vulkan API version, vendor, or device name. */
- (BOOL)isRemovable {return NO;}
- (uint64_t)maxTransferRate {return 0;}
- (uint64_t)peerGroupID {return 0;}
- (uint32_t)peerIndex {return 0;}
- (uint32_t)peerCount {return 0;}
- (BOOL)supportsFamily:(MTLGPUFamily)gpuFamily {
    switch (gpuFamily) {
    case MTLGPUFamilyCommon1:
    case MTLGPUFamilyCommon2:
        return YES;
    case MTLGPUFamilyMac1:
    case MTLGPUFamilyMac2:
        return (_capabilityFlags & MINE_METAL_CAP_BC_COMPRESSION) != 0 || !_capabilityFlags;
    default:
        return NO;
    }
}
- (BOOL)supportsFeatureSet:(MTLFeatureSet)featureSet {
    /* macOS GPUFamily1 v1..v4 (10000..10004) and GPUFamily2 v1 (10005). */
    return featureSet >= 10000 && featureSet <= 10005;
}
- (BOOL)supportsCounterSampling:(MTLCounterSamplingPoint)samplingPoint {
    (void)samplingPoint;
    return NO;
}
- (void)sampleTimestamps:(MTLTimestamp *)cpuTimestamp gpuTimestamp:(MTLTimestamp *)gpuTimestamp {
    if (gpuTimestamp && !mine_host_metal_device_sample_timestamps(_handle, cpuTimestamp, gpuTimestamp))
        return;
    if (cpuTimestamp) *cpuTimestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (gpuTimestamp) *gpuTimestamp = 0;
}
- (NSArray *)counterSets { return @[]; }
- (id<MTLCounterSampleBuffer>)newCounterSampleBufferWithDescriptor:(MTLCounterSampleBufferDescriptor *)descriptor
                                                             error:(NSError **)error {
    // This backend exposes calibrated timestamps, but no GPU sample buffers.
    (void)descriptor;
    if (error) *error = [NSError errorWithDomain:MTLCounterErrorDomain code:MTLCounterSampleBufferErrorInvalid
                                       userInfo:@{NSLocalizedDescriptionKey: @"GPU counter sampling is unavailable"}];
    return nil;
}
/* Optional capability query used by clients that can supply texture storage.
 * Mine currently requires a backing buffer or an explicit IOSurface. */
- (BOOL)supportsBufferlessClientStorageTexture {return NO;}
- (BOOL)hasUnifiedMemory {
    return _capabilityFlags ? ((_capabilityFlags & MINE_METAL_CAP_UNIFIED_MEMORY) != 0) : _lowPower;
}
- (NSUInteger)recommendedMaxWorkingSetSize { return (NSUInteger)_recommendedMaxWorkingSetSize; }
- (NSUInteger)currentAllocatedSize { return mine_host_metal_device_allocated_size(_handle); }
- (NSUInteger)maxBufferLength { return (NSUInteger)_maxBufferLength; }
- (NSUInteger)maxThreadgroupMemoryLength { return _maxThreadgroupMemoryLength; }
- (MTLSize)maxThreadsPerThreadgroup { return _maxThreadsPerThreadgroup; }
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(MTLPixelFormat)format {
    (void)format;
    return 256;
}
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(MTLPixelFormat)format {
    (void)format;
    return 256;
}
- (MTLReadWriteTextureTier)readWriteTextureSupport {
    return (_capabilityFlags & MINE_METAL_CAP_READ_WRITE_TIER2) ? 2 : 1;
}
- (MTLArgumentBuffersTier)argumentBuffersSupport { return 1; }
- (BOOL)areRasterOrderGroupsSupported { return NO; }
- (BOOL)areProgrammableSamplePositionsSupported { return NO; }
- (BOOL)areBarycentricCoordsSupported { return NO; }
- (BOOL)supportsRaytracing { return NO; }
- (BOOL)supports32BitFloatFiltering {
    return _capabilityFlags ? ((_capabilityFlags & MINE_METAL_CAP_FLOAT32_FILTERING) != 0) : YES;
}
- (BOOL)supports32BitMSAA {
    return _capabilityFlags ? ((_capabilityFlags & MINE_METAL_CAP_FLOAT32_MSAA) != 0) : YES;
}
- (BOOL)supportsQueryTextureLOD {
    return _capabilityFlags ? ((_capabilityFlags & MINE_METAL_CAP_QUERY_TEXTURE_LOD) != 0) : YES;
}
- (BOOL)supportsBCTextureCompression {
    return _capabilityFlags ? ((_capabilityFlags & MINE_METAL_CAP_BC_COMPRESSION) != 0) : YES;
}
- (BOOL)supportsPullModelInterpolation { return NO; }
- (BOOL)supportsShaderBarycentricCoordinates { return NO; }
- (BOOL)supportsFunctionPointers { return NO; }
- (id<MTLCommandQueue>)newCommandQueue {
    char d[2048];mine_metal_handle handle=0;
    if(mine_metal_queue_create(_handle,&handle,d,sizeof(d))){fprintf(stderr,"mine: Metal newCommandQueue failed: %s\n",d);return nil;}
    return [[MineMTLCommandQueue alloc]initWithHandle:handle device:self];
}
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)maxCommandBufferCount {
    (void)maxCommandBufferCount;
    return [self newCommandQueue];
}
- (id<MTLFence>)newFence {
    mine_metal_handle handle=0;
    if (mine_host_metal_pass_fence_create(_handle,&handle,NULL,0)) return nil;
    MineMTLFence *fence=[[MineMTLFence alloc] initWithHandle:handle device:self];
    if (!fence) releaseHandle(handle);
    return fence;
}
- (id<MTLEvent>)newEvent {
    char diagnostic[256];
    mine_metal_handle handle = 0;
    if (mine_host_metal_event_create(_handle, &handle, diagnostic, sizeof(diagnostic))) {
        fprintf(stderr, "mine: Metal newEvent failed: %s\n", diagnostic);
        return nil;
    }
    return [[MineMTLEvent alloc] initWithHandle:handle device:self];
}
- (id<MTLSharedEvent>)newSharedEvent {
    char diagnostic[256];
    mine_metal_handle handle = 0;
    if (mine_host_metal_shared_event_create(_handle, &handle, diagnostic, sizeof(diagnostic))) {
        fprintf(stderr, "mine: Metal newSharedEvent failed: %s\n", diagnostic);
        return nil;
    }
    return [[MineMTLSharedEvent alloc] initWithHandle:handle device:self];
}
- (id<MTLSharedEvent>)newSharedEventWithHandle:(MTLSharedEventHandle *)sharedEventHandle {
    if (![sharedEventHandle isKindOfClass:MTLSharedEventHandle.class]) return nil;
    return [self mineNewSharedEventFromHandle:sharedEventHandle];
}
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error {
    if(error)*error=nil;
    if(!source||![source isKindOfClass:[NSString class]]){libraryError(error,MINE_METAL_INVALID,"Mine Metal: source must be a non-null NSString");return nil;}
    if(options&&![options isKindOfClass:[MTLCompileOptions class]]){libraryError(error,MINE_METAL_INVALID,"Mine Metal: invalid compile-options object");return nil;}
    MTLLanguageVersion version=options?options.languageVersion:MTLLanguageVersion1_2;
    if(version && version<MTLLanguageVersion1_2){libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal source compiler requires MSL 1.2 or newer");return nil;}
    if(options.libraryType||options.libraries.count||options.installName.length){libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal source compiler does not support dynamic libraries or install names");return nil;}
    source = sourceWithMacros(source, options.preprocessorMacros, error);
    if (!source) return nil;
    source = normalizeMSLSubheaders(source);
    const char *bytes=[source UTF8String];NSUInteger length=[source lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    mine_metal_handle handle=0;char d[4096]={0};
    uint32_t compilerVersion=version>=MTLLanguageVersion2_0?MTLLanguageVersion2_0:MTLLanguageVersion1_2;
    mine_metal_source_options sourceOptions={sizeof(sourceOptions),compilerVersion,options?(options.fastMathEnabled?1u:0u):1u,0};
    int status=mine_metal_library_create_options(_handle,bytes,length,&sourceOptions,&handle,d,sizeof(d));
    if(status){libraryError(error,status,d);return nil;}
    return [[MineMTLLibrary alloc]initWithHandle:handle device:self];
}
- (void)newLibraryWithSource:(NSString *)source options:(MTLCompileOptions *)options
           completionHandler:(void (^)(id<MTLLibrary> library, NSError *error))completionHandler {
    if (!completionHandler) return;
    void (^copied)(id<MTLLibrary>, NSError *) = Block_copy(completionHandler);
    NSString *srcCopy = [source copy];
    MTLCompileOptions *optCopy = [options copy];
    MineMTLDevice *dev = [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            id<MTLLibrary> library = [dev newLibraryWithSource:srcCopy options:optCopy error:&error];
            copied([library autorelease], error);
        }
        Block_release(copied);
        [srcCopy release];
        [optCopy release];
        [dev release];
    });
}
- (id<MTLLibrary>)newDefaultLibrary {
    return [self newDefaultLibraryWithBundle:[NSBundle mainBundle] error:NULL];
}
- (id<MTLLibrary>)newLibraryWithData:(dispatch_data_t)data error:(NSError **)error {
    return mineNewBinaryLibrary(self,data,error);
}
- (id<MTLLibrary>)newLibraryWithURL:(NSURL *)url error:(NSError **)error {
    if (error) *error=nil;
    NSData *bytes=[url isKindOfClass:NSURL.class] && url.isFileURL ?
        [NSData dataWithContentsOfFile:url.path options:NSDataReadingMappedIfSafe error:NULL] : nil;
    if (!bytes) {
        if (error) *error=[NSError errorWithDomain:MTLLibraryErrorDomain code:MTLLibraryErrorFileNotFound
                                         userInfo:@{NSLocalizedDescriptionKey:@"Cannot read the Metal library file"}];
        return nil;
    }
    return newBinaryLibraryBytes(self,bytes.bytes,bytes.length,url,error);
}
- (id<MTLLibrary>)newLibraryWithFile:(NSString *)path error:(NSError **)error {
    NSURL *url=[path isKindOfClass:NSString.class] && path.length ? [NSURL fileURLWithPath:path] : nil;
    return [self newLibraryWithURL:url error:error];
}
- (id<MTLLibrary>)newDefaultLibraryWithBundle:(NSBundle *)bundle error:(NSError **)error {
    return [self newLibraryWithFile:[bundle pathForResource:@"default" ofType:@"metallib"] error:error];
}
- (id<MTLDynamicLibrary>)newDynamicLibrary:(id<MTLLibrary>)library error:(NSError **)error {
    if (error) *error=nil;
    if (![(id)library isKindOfClass:MineMTLLibrary.class] || library.device!=self || library.type!=MTLLibraryTypeDynamic) {
        if (error) *error=[NSError errorWithDomain:MTLDynamicLibraryDomain code:MTLDynamicLibraryErrorInvalidFile
                                         userInfo:@{NSLocalizedDescriptionKey:@"A dynamic Metal library from the same device is required"}];
        return nil;
    }
    if (!library.installName.length) {
        if (error) *error=[NSError errorWithDomain:MTLDynamicLibraryDomain code:MTLDynamicLibraryErrorUnresolvedInstallName
                                         userInfo:@{NSLocalizedDescriptionKey:@"Metal dynamic library has no install name"}];
        return nil;
    }
    return [[MineMTLDynamicLibrary alloc] initWithLibrary:(MineMTLLibrary *)library];
}
- (id<MTLDynamicLibrary>)newDynamicLibraryWithURL:(NSURL *)url error:(NSError **)error {
    NSError *readError=nil;
    id<MTLLibrary> library=[self newLibraryWithURL:url error:&readError];
    if (!library) {
        if (error) *error=[NSError errorWithDomain:MTLDynamicLibraryDomain code:MTLDynamicLibraryErrorInvalidFile
                                         userInfo:readError.userInfo];
        return nil;
    }
    id<MTLDynamicLibrary> dynamic=[self newDynamicLibrary:library error:error];
    [library release];
    return dynamic;
}
- (BOOL)supportsRenderDynamicLibraries { return YES; }
- (BOOL)supportsDynamicLibraries { return YES; }
- (void)dealloc {releaseHandle(_handle);[_name release];[super dealloc];}
@end
@implementation MineMTLCommandQueue
@synthesize device=_device,label=_label;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
    if((self=[super init])){_handle=handle;_device=[device retain];}return self;
}
- (void)dealloc {releaseHandle(_handle);[_device release];[_label release];[super dealloc];}
@end
@interface MTLSharedEventHandle () {
@public
    mine_metal_handle _eventHandle;
    NSString *_label;
}
- (instancetype)initWithEventHandle:(mine_metal_handle)handle label:(NSString *)label;
@end
@implementation MTLSharedEventListener {
    dispatch_queue_t _dispatchQueue;
}
+ (MTLSharedEventListener *)sharedListener {
    static MTLSharedEventListener *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[MTLSharedEventListener alloc] init]; });
    return shared;
}
- (instancetype)init {
    dispatch_queue_t queue = dispatch_queue_create("com.mine.metal.shared-event-listener", DISPATCH_QUEUE_SERIAL);
    self = [self initWithDispatchQueue:queue];
    if (queue) dispatch_release(queue);
    return self;
}
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)dispatchQueue {
    if ((self = [super init])) {
        if (dispatchQueue) {
            dispatch_retain(dispatchQueue);
            _dispatchQueue = dispatchQueue;
        } else {
            _dispatchQueue = dispatch_queue_create("com.mine.metal.shared-event-listener", DISPATCH_QUEUE_SERIAL);
        }
    }
    return self;
}
- (dispatch_queue_t)dispatchQueue { return _dispatchQueue; }
- (void)dealloc {
    if (_dispatchQueue) dispatch_release(_dispatchQueue);
    [super dealloc];
}
@end
@implementation MTLSharedEventHandle
@synthesize label = _label;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithEventHandle:(mine_metal_handle)handle label:(NSString *)label {
    if ((self = [super init])) {
        _eventHandle = handle;
        _label = [label copy];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSData *bytes = [coder decodeObjectOfClass:NSData.class forKey:@"mineEventCapability"];
    NSString *label = [coder decodeObjectOfClass:NSString.class forKey:@"label"];
    mine_metal_event_token token;
    char diagnostic[256] = "Invalid Metal shared event archive";
    mine_metal_handle handle = 0;
    if (bytes.length == sizeof(token)) {
        [bytes getBytes:&token length:sizeof(token)];
        mine_host_metal_event_handle_decode(&token, &handle, diagnostic, sizeof(diagnostic));
    }
    if (!handle) {
        [self release];
        NSString *reason = [NSString stringWithUTF8String:diagnostic];
        [coder failWithError:[NSError errorWithDomain:@"Metal" code:1
                                             userInfo:@{NSLocalizedDescriptionKey: reason}]];
        return nil;
    }
    return [self initWithEventHandle:handle label:label];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    mine_metal_event_token token;
    char diagnostic[256];
    if (mine_host_metal_event_handle_encode(_eventHandle, &token, diagnostic, sizeof(diagnostic))) {
        [NSException raise:NSInvalidArchiveOperationException format:@"%s", diagnostic];
        return;
    }
    [coder encodeObject:[NSData dataWithBytes:&token length:sizeof(token)] forKey:@"mineEventCapability"];
    if (_label) [coder encodeObject:_label forKey:@"label"];
}
- (void)dealloc {
    releaseHandle(_eventHandle);
    [_label release];
    [super dealloc];
}
@end
@implementation MineMTLFence
@synthesize device = _device, label = _label;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
    if ((self = [super init])) {
        _handle=handle;
        _device=[device retain];
    }
    return self;
}
- (void)dealloc {
    releaseHandle(_handle);
    [_device release];
    [_label release];
    [super dealloc];
}
@end
@implementation MineMTLEvent
@synthesize device = _device, label = _label;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
    if ((self = [super init])) {
        _handle = handle;
        _device = [device retain];
    }
    return self;
}
- (void)dealloc {
    releaseHandle(_handle);
    [_device release];
    [_label release];
    [super dealloc];
}
@end
@implementation MineMTLSharedEvent
- (uint64_t)signaledValue {
    uint64_t value = 0;
    char diagnostic[256];
    mine_host_metal_event_get_value(_handle, &value, diagnostic, sizeof(diagnostic));
    return value;
}
- (void)setSignaledValue:(uint64_t)signaledValue {
    char diagnostic[256];
    if (mine_host_metal_event_set_value(_handle, signaledValue, diagnostic, sizeof(diagnostic)))
        fprintf(stderr, "mine: Metal setSignaledValue failed: %s\n", diagnostic);
}
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)milliseconds {
    uint64_t timeoutNS = (milliseconds >= UINT64_MAX / 1000000ULL)
        ? UINT64_MAX : milliseconds * 1000000ULL;
    uint64_t signaled = 0;
    char diagnostic[256];
    return mine_host_metal_event_wait_value(_handle, value, timeoutNS, &signaled,
                                            diagnostic, sizeof(diagnostic)) == 0;
}
- (void)notifyListener:(MTLSharedEventListener *)listener
               atValue:(uint64_t)value
                 block:(MTLSharedEventNotificationBlock)block {
    if (!block) return;
    dispatch_queue_t targetQueue = listener.dispatchQueue ?: dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_retain(targetQueue);
    MTLSharedEventNotificationBlock copied = Block_copy(block);
    uint64_t current = self.signaledValue;
    if (current >= value) {
        MineMTLSharedEvent *retained = [self retain];
        dispatch_async(targetQueue, ^{
            @autoreleasepool {
                copied(retained, current);
            }
            Block_release(copied);
            [retained release];
            dispatch_release(targetQueue);
        });
        return;
    }
    MineMTLSharedEvent *retained = [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        uint64_t reached = 0;
        char diagnostic[256];
        int st = mine_host_metal_event_wait_value(retained->_handle, value, UINT64_MAX, &reached,
                                                  diagnostic, sizeof(diagnostic));
        if (st == 0) {
            dispatch_async(targetQueue, ^{
                @autoreleasepool {
                    copied(retained, reached);
                }
                Block_release(copied);
                [retained release];
                dispatch_release(targetQueue);
            });
        } else {
            Block_release(copied);
            [retained release];
            dispatch_release(targetQueue);
        }
    });
}
- (MTLSharedEventHandle *)newSharedEventHandle {
    char diagnostic[256];
    mine_metal_handle handle = 0;
    if (mine_host_metal_event_handle_create(_handle, &handle, diagnostic, sizeof(diagnostic))) {
        fprintf(stderr, "mine: Metal newSharedEventHandle failed: %s\n", diagnostic);
        return nil;
    }
    return [[MTLSharedEventHandle alloc] initWithEventHandle:handle label:self.label];
}
@end
@implementation MineMTLDevice (MineSharedEventHandle)
- (id<MTLSharedEvent>)mineNewSharedEventFromHandle:(MTLSharedEventHandle *)sharedEventHandle {
    if (!sharedEventHandle || !sharedEventHandle->_eventHandle) return nil;
    char diagnostic[256];
    mine_metal_handle handle = 0;
    if (mine_host_metal_event_handle_open(_handle, sharedEventHandle->_eventHandle, &handle,
                                          diagnostic, sizeof(diagnostic))) {
        fprintf(stderr, "mine: Metal newSharedEventWithHandle failed: %s\n", diagnostic);
        return nil;
    }
    MineMTLSharedEvent *event = [[MineMTLSharedEvent alloc] initWithHandle:handle device:self];
    if (sharedEventHandle.label) event.label = sharedEventHandle.label;
    return event;
}
@end
@implementation MineMTLDynamicLibrary
@synthesize label=_label;
- (instancetype)initWithLibrary:(MineMTLLibrary *)library {
    if ((self=[super init])) _library=[library retain];
    return self;
}
- (id<MTLDevice>)device { return _library.device; }
- (NSString *)installName { return _library.installName; }
- (void)dealloc { [_library release]; [_label release]; [super dealloc]; }
@end
@implementation MineMTLLibrary
@synthesize device=_device,label=_label,type=_type,installName=_installName;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
    if((self=[super init])) {
        _handle=handle;_device=[device retain];uint64_t count=0;char d[4096];
        if(mine_metal_library_count(handle,&count,d,sizeof(d))){fprintf(stderr,"mine: Metal library count failed: %s\n",d);[self release];return nil;}
        NSMutableArray *names=[NSMutableArray arrayWithCapacity:count];
        for(uint64_t i=0;i<count;++i){mine_metal_function_info info={.struct_size=sizeof(info)};
            if(mine_metal_library_entry(handle,i,&info,d,sizeof(d))){fprintf(stderr,"mine: Metal library entry failed: %s\n",d);[self release];return nil;}
            [names addObject:[NSString stringWithUTF8String:info.name]];}
        _functionNames=[names copy];
    }return self;
}
- (NSArray *)functionNames {return _functionNames;}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name {
    if(!name||![name isKindOfClass:[NSString class]])return nil;
    mine_metal_handle handle=0;mine_metal_function_info info={.struct_size=sizeof(info)};char d[4096];
    int status=mine_metal_function_create(_handle,[name UTF8String],&handle,&info,d,sizeof(d));
    if(status){if(status!=MINE_METAL_NOT_FOUND)fprintf(stderr,"mine: Metal newFunction failed: %s\n",d);return nil;}
    return [[MineMTLFunction alloc]initWithHandle:handle library:self info:&info];
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)error {
    if(error)*error=nil;
    if (![name isKindOfClass:NSString.class] || (values && ![values isKindOfClass:MTLFunctionConstantValues.class])) {
        libraryError(error,MINE_METAL_INVALID,"Mine Metal requires a function name and constant-values object");return nil;
    }
    NSData *snapshot=values?[values mineConstantData]:nil;
    mine_metal_handle handle=0;mine_metal_function_info info={.struct_size=sizeof(info)};char diagnostic[4096]={0};
    int status=mine_metal_function_create_constants(_handle,name.UTF8String,snapshot.bytes,
        snapshot.length/sizeof(mine_shader_constant),&handle,&info,diagnostic,sizeof(diagnostic));
    if (status) { libraryError(error,status,diagnostic);return nil; }
    return [[MineMTLFunction alloc]initWithHandle:handle library:self info:&info];
}
- (id<MTLFunction>)newFunctionWithDescriptor:(MTLFunctionDescriptor *)descriptor error:(NSError **)error {
    if(error)*error=nil;
    if(![descriptor isKindOfClass:MTLFunctionDescriptor.class]||!descriptor.name){libraryError(error,MINE_METAL_INVALID,"Mine Metal function descriptor requires a name");return nil;}
    if(descriptor.specializedName.length||descriptor.linkedFunctions.functions.count||descriptor.linkedFunctions.binaryFunctions.count||descriptor.linkedFunctions.privateFunctions.count){libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal renamed/linked functions are not yet lowered");return nil;}
    return [self newFunctionWithName:descriptor.name constantValues:descriptor.constantValues error:error];
}
- (void)dealloc {releaseHandle(_handle);[_device release];[_label release];[_functionNames release];[_sourceURL release];[_dependencies release];[_loadedProviders release];[_installName release];[super dealloc];}
@end
@interface MTLVertexAttribute ()
- (instancetype)initWithReflection:(const mine_shader_input_attribute *)attribute;
@end
@interface MTLAttribute ()
- (instancetype)initWithReflection:(const mine_shader_input_attribute *)attribute;
@end
@implementation MTLVertexAttribute
@synthesize name=_name, attributeIndex=_attributeIndex, attributeType=_attributeType, active=_active;
- (instancetype)initWithReflection:(const mine_shader_input_attribute *)attribute {
    if ((self=[super init])) {
        _name=[[NSString alloc] initWithUTF8String:attribute->name];
        _attributeIndex=attribute->index;
        _attributeType=attribute->data_type;
        _active=attribute->active!=0;
    }
    return self;
}
- (BOOL)isPatchData { return NO; }
- (BOOL)isPatchControlPointData { return NO; }
- (void)dealloc { [_name release]; [super dealloc]; }
@end
@implementation MTLAttribute {
    MTLVertexAttribute *_reflection;
}
- (instancetype)initWithReflection:(const mine_shader_input_attribute *)attribute {
    if ((self=[super init]))
        _reflection=[[MTLVertexAttribute alloc] initWithReflection:attribute];
    return self;
}
- (NSString *)name { return _reflection.name; }
- (NSUInteger)attributeIndex { return _reflection.attributeIndex; }
- (MTLDataType)attributeType { return _reflection.attributeType; }
- (BOOL)isActive { return _reflection.active; }
- (BOOL)isPatchData { return _reflection.patchData; }
- (BOOL)isPatchControlPointData { return _reflection.patchControlPointData; }
- (void)dealloc { [_reflection release]; [super dealloc]; }
@end
@implementation MineMTLFunction
@synthesize device=_device,name=_name,functionType=_functionType;
- (instancetype)initWithHandle:(mine_metal_handle)handle library:(MineMTLLibrary *)library info:(const mine_metal_function_info *)info {
    if((self=[super init])){_handle=handle;_library=[library retain];_device=[library.device retain];_name=[[NSString alloc]initWithUTF8String:info->name];_functionType=info->function_type;}
    return self;
}
- (const struct mine_color_program *)mineColorProgram {
    @synchronized(self) {
        if (!_triedColorProgram) {
            _triedColorProgram=YES;
            char error[512]={0};
            _mineColorProgram=calloc(1,sizeof(*_mineColorProgram));
            if (_mineColorProgram && mine_host_metal_function_color_program(_handle,_mineColorProgram,error,sizeof(error))) {
                fprintf(stderr,"mine: Metal color function %s: %s\n",_name.UTF8String,error);
                free(_mineColorProgram);
                _mineColorProgram=NULL;
            }
        }
        return _mineColorProgram;
    }
}
- (NSArray *)copyInputAttributesWithClass:(Class)attributeClass {
    mine_shader_input_attribute attributes[31];
    size_t count=0;
    char message[512];
    if (mine_host_metal_function_input_attributes(_handle,attributes,31,&count,message,sizeof(message))) {
        fprintf(stderr,"mine: Metal stage input reflection: %s\n",message);
        return nil;
    }
    NSMutableArray *list=[[NSMutableArray alloc] initWithCapacity:count];
    for (size_t i=0;i<count;i++) {
        id attribute=[[attributeClass alloc] initWithReflection:&attributes[i]];
        [list addObject:attribute];
        [attribute release];
    }
    NSArray *result=[list copy];
    [list release];
    return result;
}
- (NSArray<MTLVertexAttribute *> *)vertexAttributes {
    if (_functionType!=MTLFunctionTypeVertex) return nil;
    @synchronized(self) {
        if (!_vertexAttributes) _vertexAttributes=[self copyInputAttributesWithClass:MTLVertexAttribute.class];
        return _vertexAttributes;
    }
}
- (NSArray<MTLAttribute *> *)stageInputAttributes {
    if (_functionType!=MTLFunctionTypeVertex && _functionType!=MTLFunctionTypeFragment) return nil;
    @synchronized(self) {
        if (!_stageInputAttributes) _stageInputAttributes=[self copyInputAttributesWithClass:MTLAttribute.class];
        return _stageInputAttributes;
    }
}
- (void)dealloc {
    free(_mineColorProgram);releaseHandle(_handle);[_library release];[_device release];[_name release];[_vertexAttributes release];[_stageInputAttributes release];
    [super dealloc];
}
@end

// The system owns a canonical device while its physical adapter is online.
// An enumeration array and the caller's autorelease pool have shorter lifetimes.
static NSMutableDictionary *onlineMetalDevices;

static MineMTLDevice *copyMetalDevice(const mine_gfx_adapter *adapter) {
    NSData *key=[NSData dataWithBytes:adapter->uuid length:sizeof(adapter->uuid)];
    MineMTLDevice *device=[onlineMetalDevices objectForKey:key];
    if(device)return [device retain];
    mine_metal_handle handle=0;
    mine_metal_device_info info={.struct_size=sizeof(info)};
    char message[512];
    if(mine_host_metal_device_create_adapter(adapter->uuid,&handle,&info,message,sizeof(message))){
        fprintf(stderr,"mine: Metal device creation failed: %s\n",message);
        return nil;
    }
    device=[[MineMTLDevice alloc]initWithHandle:handle info:&info adapter:adapter];
    if(device)[onlineMetalDevices setObject:device forKey:key];
    return device;
}
static id copyOnlineMetalDevices(BOOL defaultOnly,uint32_t vendor,uint64_t preferred) {
    mine_gfx_adapter stack[8];
    mine_gfx_adapter *adapters=stack;
    size_t capacity=sizeof(stack)/sizeof(stack[0]),count=0;
    char message[512];
    NSMutableArray *devices=defaultOnly?nil:[[NSMutableArray alloc]init];
    id selected=nil;
    for(;;){
        if(mine_host_metal_device_list(adapters,capacity,&count,message,sizeof(message))){
            fprintf(stderr,"mine: Metal device enumeration failed: %s\n",message);
            [devices release];devices=nil;
            break;
        }
        if(count<=capacity){
            if(!onlineMetalDevices)onlineMetalDevices=[NSMutableDictionary new];
            for(NSData *key in onlineMetalDevices.allKeys) {
                size_t i=0;
                while(i<count && memcmp(key.bytes,adapters[i].uuid,sizeof(adapters[i].uuid)))++i;
                if(i==count)[onlineMetalDevices removeObjectForKey:key];
            }
            if(defaultOnly) {
                // Select by physical adapter metadata before creating a real
                // backend. Only try integrated hardware if no preferred device
                // can be created, preserving real failure fallback and filters.
                for(size_t i=0;preferred&&i<count&&!selected;++i) {
                    if(adapters[i].registry_id==preferred&&(!vendor||adapters[i].vendor==vendor))
                        selected=copyMetalDevice(&adapters[i]);
                }
                for(unsigned pass=0;pass<2&&!selected;++pass) {
                    for(size_t i=0;i<count;++i) {
                        if((vendor&&adapters[i].vendor!=vendor)||adapters[i].registry_id==preferred)continue;
                        if((adapters[i].low_power!=0)!=(pass!=0))continue;
                        selected=copyMetalDevice(&adapters[i]);
                        if(selected)break;
                    }
                }
            } else {
                for(size_t i=0;i<count;++i) {
                    if(vendor&&adapters[i].vendor!=vendor)continue;
                    MineMTLDevice *device=copyMetalDevice(&adapters[i]);
                    if(!device)continue;
                    [devices addObject:device];
                    [device release];
                }
            }
            break;
        }
        if(adapters!=stack)free(adapters);
        adapters=count<=SIZE_MAX/sizeof(*adapters)?malloc(count*sizeof(*adapters)):NULL;
        if(!adapters){[devices release];devices=nil;break;}
        capacity=count;
    }
    if(adapters!=stack)free(adapters);
    if(defaultOnly)return selected;
    NSArray *result=[devices copy];
    [devices release];
    return result;
}
static id copyMetalDevices(BOOL defaultOnly,uint32_t vendor) {
    uint64_t preferred=defaultOnly?mine_host_metal_preferred_registry_id():0;
    @synchronized([MineMTLDevice class]) {
        return copyOnlineMetalDevices(defaultOnly,vendor,preferred);
    }
}
id<MTLDevice> MTLCreateSystemDefaultDevice(void) {
    uint32_t vendor=0;
    const char *selection=getenv("MINE_METAL_DEVICE_VENDOR");
    if(selection&&*selection){
        char *end=NULL;unsigned long value=strtoul(selection,&end,0);
        if(!end||*end||value>UINT32_MAX){fprintf(stderr,"mine: invalid MINE_METAL_DEVICE_VENDOR\n");return nil;}
        vendor=(uint32_t)value;
    }
    return copyMetalDevices(YES,vendor);
}
NSArray<id<MTLDevice>> *MTLCopyAllDevices(void) {
    /* A forced device vendor also restricts enumeration: an app that scores
     * adapters itself must not pick a different physical GPU than the one the
     * operator selected, otherwise every shared surface becomes cross-GPU. */
    uint32_t vendor=0;
    const char *selection=getenv("MINE_METAL_DEVICE_VENDOR");
    if(selection&&*selection){
        char *end=NULL;unsigned long value=strtoul(selection,&end,0);
        if(end&&!*end&&value<=UINT32_MAX)vendor=(uint32_t)value;
    }
    return copyMetalDevices(NO,vendor) ?: [[NSArray alloc] init];
}

MTLDeviceNotificationName const MTLDeviceWasAddedNotification=@"MTLDeviceWasAdded";
MTLDeviceNotificationName const MTLDeviceRemovalRequestedNotification=@"MTLDeviceRemovalRequested";
MTLDeviceNotificationName const MTLDeviceWasRemovedNotification=@"MTLDeviceWasRemoved";

@interface MineMTLDeviceObserver : NSObject {
@public
    MTLDeviceNotificationHandler callback;
}
@end
@implementation MineMTLDeviceObserver
- (void)dealloc { [callback release];[super dealloc]; }
@end

static dispatch_queue_t deviceObserverQueue;
static dispatch_source_t deviceWatch;
static NSMutableArray<MineMTLDeviceObserver *> *deviceObservers;
static NSArray<id<MTLDevice>> *deviceSnapshot;
static char deviceObserverKey;

static void onDeviceObserverQueue(dispatch_block_t work) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        deviceObserverQueue=dispatch_queue_create("mine.metal.devices",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(deviceObserverQueue,&deviceObserverKey,&deviceObserverKey,NULL);
        deviceObservers=[NSMutableArray new];
    });
    if (dispatch_get_specific(&deviceObserverKey)) work();
    else dispatch_sync(deviceObserverQueue,work);
}

static void notifyChangedDevices(NSArray<id<MTLDevice>> *devices, NSArray<id<MTLDevice>> *other,
                                NSArray<MineMTLDeviceObserver *> *observers, MTLDeviceNotificationName name) {
    for (id<MTLDevice> device in devices) {
        if ([other containsObject:device]) continue;
        for (MineMTLDeviceObserver *observer in observers) {
            if ([deviceObservers containsObject:observer]) observer->callback(device,name);
        }
    }
}

static void refreshDeviceObservers(void) {
    NSArray *current=copyMetalDevices(NO,0);
    if (!current) return;
    NSArray *previous=deviceSnapshot;
    deviceSnapshot=[current retain];
    NSArray *observers=[deviceObservers copy];
    notifyChangedDevices(previous,current,observers,MTLDeviceWasRemovedNotification);
    notifyChangedDevices(current,previous,observers,MTLDeviceWasAddedNotification);
    [observers release];[previous release];[current release];
}

static void startDeviceWatch(void) {
    int fd=open("/dev/dri",O_RDONLY|O_CLOEXEC|O_DIRECTORY);
    if (fd>=0) {
        deviceWatch=dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,(uintptr_t)fd,
            DISPATCH_VNODE_WRITE|DISPATCH_VNODE_RENAME|DISPATCH_VNODE_DELETE,deviceObserverQueue);
        if (deviceWatch) dispatch_source_set_cancel_handler(deviceWatch,^{ close(fd); });
        else close(fd);
    }
    if (!deviceWatch) {
        deviceWatch=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,deviceObserverQueue);
        if (deviceWatch) dispatch_source_set_timer(deviceWatch,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),
                                                   2*NSEC_PER_SEC,NSEC_PER_SEC/2);
    }
    if (deviceWatch) {
        dispatch_source_set_event_handler(deviceWatch,^{ @autoreleasepool { refreshDeviceObservers(); } });
        dispatch_resume(deviceWatch);
    }
}

NSArray<id<MTLDevice>> *MTLCopyAllDevicesWithObserver(id<NSObject> *observer, MTLDeviceNotificationHandler handler) {
    if (observer) *observer=nil;
    if (!observer || !handler) return MTLCopyAllDevices();
    __block MineMTLDeviceObserver *token=nil;
    __block NSArray *devices=nil;
    onDeviceObserverQueue(^{
        if (!deviceObservers.count) {
            startDeviceWatch();
            deviceSnapshot=MTLCopyAllDevices();
        }
        devices=[deviceSnapshot retain];
        token=[MineMTLDeviceObserver new];
        token->callback=[handler copy];
        [deviceObservers addObject:token];
    });
    *observer=[token autorelease];
    return devices;
}

void MTLRemoveDeviceObserver(id<NSObject> observer) {
    if (![(id)observer isKindOfClass:MineMTLDeviceObserver.class]) return;
    onDeviceObserverQueue(^{
        [deviceObservers removeObjectIdenticalTo:observer];
        if (deviceObservers.count) return;
        if (deviceWatch) {
            dispatch_source_cancel(deviceWatch);
            dispatch_release(deviceWatch);
            deviceWatch=NULL;
        }
        [deviceSnapshot release];deviceSnapshot=nil;
    });
}

@implementation MTLRenderPipelineColorAttachmentDescriptor
@synthesize pixelFormat=_pixelFormat,writeMask=_writeMask,blendingEnabled=_blendingEnabled,
 sourceRGBBlendFactor=_sourceRGBBlendFactor,destinationRGBBlendFactor=_destinationRGBBlendFactor,
 sourceAlphaBlendFactor=_sourceAlphaBlendFactor,destinationAlphaBlendFactor=_destinationAlphaBlendFactor,
 rgbBlendOperation=_rgbBlendOperation,alphaBlendOperation=_alphaBlendOperation;
- (instancetype)init { if((self=[super init])){_writeMask=MTLColorWriteMaskAll;_sourceRGBBlendFactor=MTLBlendFactorOne;_sourceAlphaBlendFactor=MTLBlendFactorOne;}return self; }
- (id)copyWithZone:(NSZone *)zone {
 MTLRenderPipelineColorAttachmentDescriptor *copy=[[[self class]allocWithZone:zone]init];
 copy.pixelFormat=_pixelFormat;copy.writeMask=_writeMask;copy.blendingEnabled=_blendingEnabled;
 copy.sourceRGBBlendFactor=_sourceRGBBlendFactor;copy.destinationRGBBlendFactor=_destinationRGBBlendFactor;
 copy.sourceAlphaBlendFactor=_sourceAlphaBlendFactor;copy.destinationAlphaBlendFactor=_destinationAlphaBlendFactor;
 copy.rgbBlendOperation=_rgbBlendOperation;copy.alphaBlendOperation=_alphaBlendOperation;return copy;
}
@end
@implementation MTLRenderPipelineColorAttachmentDescriptorArray
- (instancetype)init { if((self=[super init])){_items=[NSMutableArray new];for(unsigned i=0;i<8;i++)[_items addObject:[[[MTLRenderPipelineColorAttachmentDescriptor alloc]init]autorelease]];}return self; }
- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)index {
 if(index>=8)[[NSException exceptionWithName:NSRangeException reason:@"Metal color attachment index outside 0..7" userInfo:nil]raise];
 return [_items objectAtIndex:index];
}
- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)value atIndexedSubscript:(NSUInteger)index {
 if(index>=8)[[NSException exceptionWithName:NSRangeException reason:@"Metal color attachment index outside 0..7" userInfo:nil]raise];
 if(value && ![value isKindOfClass:MTLRenderPipelineColorAttachmentDescriptor.class])
  [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Metal color attachment requires a descriptor" userInfo:nil]raise];
 [_items replaceObjectAtIndex:index withObject:value?:[[[MTLRenderPipelineColorAttachmentDescriptor alloc]init]autorelease]];
}
- (id)copyWithZone:(NSZone *)zone {
 MTLRenderPipelineColorAttachmentDescriptorArray *copy=[[[self class]allocWithZone:zone]init];
 for(unsigned i=0;i<8;i++){id item=[[_items objectAtIndex:i]copy];[copy setObject:item atIndexedSubscript:i];[item release];}return copy;
}
- (void)dealloc {[_items release];[super dealloc];}
@end
// @executable_path in a metallib is relative to the original stage library.
static NSURL *dynamicDependencyURL(NSString *name,NSURL *referringURL,NSURL *executableURL) {
    if (name.isAbsolutePath) return [NSURL fileURLWithPath:name];
    NSString *loader=@"@loader_path/", *executable=@"@executable_path/";
    if ([name hasPrefix:loader]) {
        return [referringURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:[name substringFromIndex:loader.length]];
    }
    if ([name hasPrefix:executable]) {
        return [executableURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:[name substringFromIndex:executable.length]];
    }
    return nil;
}

// Keep automatic providers alive with their stage library. Repeated pipeline
// creation can reuse both its parsed filenames and its host specialization.
static MineMTLDynamicLibrary *providerAtURL(MineMTLLibrary *executable,NSURL *url) {
    NSString *path=url.path.stringByStandardizingPath;
    if (!path) return nil;
    @synchronized(executable) {
        MineMTLDynamicLibrary *dynamic=[executable->_loadedProviders objectForKey:path];
        if (dynamic) return dynamic;
        dynamic=(MineMTLDynamicLibrary *)[executable.device newDynamicLibraryWithURL:url error:NULL];
        if (!dynamic) return nil;
        if (!executable->_loadedProviders) executable->_loadedProviders=[NSMutableDictionary new];
        [executable->_loadedProviders setObject:dynamic forKey:path];
        [dynamic release];
        return dynamic;
    }
}
// An empty output handle means that the original function can be used directly.
static BOOL linkPipelineStage(MineMTLFunction *function,NSArray *preloaded,
                            mine_metal_handle *out,NSError **error) {
    if (!function) return YES;
    MineMTLLibrary *executable=function->_library;
    if (!preloaded.count && !executable->_dependencies.count) return YES;
    NSMutableArray<MineMTLDynamicLibrary *> *providers=[NSMutableArray array];
    NSMutableSet *names=[NSMutableSet set];
    for (MineMTLDynamicLibrary *dynamic in preloaded) {
        if (![dynamic isKindOfClass:MineMTLDynamicLibrary.class] || dynamic.device!=function.device) {
            libraryError(error,MINE_METAL_INVALID,"Preloaded Metal libraries must belong to the stage device");
            return NO;
        }
        [providers addObject:dynamic];
        [names addObject:dynamic.installName];
    }
    // Adding new providers to the work list after recording their install name
    // gives explicit providers priority and terminates circular dependencies.
    for (NSUInteger i=0;i<=providers.count;i++) {
        MineMTLLibrary *referring=i ? [providers objectAtIndex:i-1]->_library : executable;
        for (NSString *name in referring->_dependencies) {
            if ([names containsObject:name]) continue;
            NSURL *url=dynamicDependencyURL(name,referring->_sourceURL,executable->_sourceURL);
            MineMTLDynamicLibrary *dynamic=providerAtURL(executable,url);
            if (!dynamic) {
                // A preloaded library with a different install name may replace
                // every referenced symbol. The linker checks that each exists.
                if (preloaded.count) continue;
                libraryError(error,MINE_METAL_NOT_FOUND,[[NSString stringWithFormat:@"Cannot load Metal dependency %@",name] UTF8String]);
                return NO;
            }
            [names addObject:name];
            if (![providers containsObject:dynamic]) [providers addObject:dynamic];
            [names addObject:dynamic.installName];
        }
    }
    NSMutableData *handles=[NSMutableData dataWithLength:providers.count*sizeof(mine_metal_handle)];
    mine_metal_handle *values=handles.mutableBytes;
    for (NSUInteger i=0;i<providers.count;i++) values[i]=[providers objectAtIndex:i]->_library->_handle;
    char message[2048]={0};
    int status=mine_host_metal_function_link(function->_handle,values,providers.count,out,message,sizeof(message));
    if (status) libraryError(error,status,message);
    return !status;
}

@implementation MTLRenderPipelineDescriptor
@synthesize vertexFunction=_vertexFunction, fragmentFunction=_fragmentFunction,
            vertexStride=_vertexStride, depthTestEnabled=_depthTestEnabled,
            depthWriteEnabled=_depthWriteEnabled, vertexDescriptor=_vertexDescriptor,
            linkedFunctions=_linkedFunctions, binaryArchives=_binaryArchives, label=_label, rasterizationEnabled=_rasterizationEnabled;
- (MTLRenderPipelineColorAttachmentDescriptorArray *)colorAttachments {return _colorAttachments;}
- (instancetype)init {
    if((self=[super init])){_vertexPreloadedLibraries=[NSArray new];_fragmentPreloadedLibraries=[NSArray new];_colorAttachments=[MTLRenderPipelineColorAttachmentDescriptorArray new];_rasterSampleCount=1;_rasterizationEnabled=YES;}
    return self;
}
- (NSUInteger)sampleCount {return _rasterSampleCount;}
- (void)setSampleCount:(NSUInteger)count {self.rasterSampleCount=count;}
- (void)mineSetVertexAttributeLocation:(NSUInteger)location components:(NSUInteger)components offset:(NSUInteger)offset {
    _attributeLocation=location;_attributeComponents=components;_attributeOffset=offset;
}
- (id)copyWithZone:(NSZone *)zone {
 MTLRenderPipelineDescriptor *copy=[[[self class]allocWithZone:zone]init];
 copy.vertexFunction=_vertexFunction;copy.fragmentFunction=_fragmentFunction;copy.vertexStride=_vertexStride;
 copy.vertexDescriptor=_vertexDescriptor;copy.linkedFunctions=_linkedFunctions;copy.label=_label;
 copy.binaryArchives=_binaryArchives;
 copy.vertexPreloadedLibraries=_vertexPreloadedLibraries;copy.fragmentPreloadedLibraries=_fragmentPreloadedLibraries;
 copy.depthAttachmentPixelFormat=_depthAttachmentPixelFormat;copy.stencilAttachmentPixelFormat=_stencilAttachmentPixelFormat;copy.rasterSampleCount=_rasterSampleCount;
 copy.inputPrimitiveTopology=_inputPrimitiveTopology;
 copy.supportIndirectCommandBuffers=_supportIndirectCommandBuffers;
 copy.depthTestEnabled=_depthTestEnabled;copy.depthWriteEnabled=_depthWriteEnabled;copy.rasterizationEnabled=_rasterizationEnabled;
 [copy mineSetVertexAttributeLocation:_attributeLocation components:_attributeComponents offset:_attributeOffset];
 [copy->_colorAttachments release];copy->_colorAttachments=[_colorAttachments copy];return copy;
}
- (void)dealloc {[_vertexPreloadedLibraries release];[_fragmentPreloadedLibraries release];[_colorAttachments release];[_vertexFunction release];[_fragmentFunction release];[_vertexDescriptor release];[_linkedFunctions release];[_binaryArchives release];[_label release];[super dealloc];}
@end

@interface MTLRenderCommandEncoder (MinePrivateInit)
- (instancetype)initWithCommand:(MTLCommandBuffer *)command;
@end

@implementation MTLRenderPipelineState
@synthesize supportIndirectCommandBuffers=_supportIndirectCommandBuffers;
@synthesize device=_device,label=_label;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
    if((self=[super init])){_handle=handle;_device=[device retain];}return self;
}
- (void)dealloc {releaseHandle(_handle);[_device release];[_label release];[super dealloc];}
@end

static BOOL heapAlias(mine_metal_handle handle, uint32_t operation, BOOL enable) {
    mine_metal_heap_request request={.operation=operation,.flags=enable};
    mine_metal_heap_result result={0};
    mine_host_metal_heap_operation(handle,&request,&result,NULL,0);
    return result.aliasable!=0;
}

@interface MTLTexture (MineParentBuffer)
- (void)mineSetParentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow;
@end

@interface MTLBuffer () {
    void *_externalBytes;
    void (^_externalDeallocator)(void *, NSUInteger);
}
- (void)mineSetExternalBytes:(void *)bytes deallocator:(void (^)(void *, NSUInteger))deallocator;
- (void)mineSyncExternalBytes;
- (BOOL)mineHasExternalBytes;
- (BOOL)minePublishExternalBytesAtOffset:(NSUInteger)offset row:(NSUInteger)row
                              rowBytes:(NSUInteger)rowBytes rows:(NSUInteger)rows;
@end

@implementation MTLBuffer
@synthesize device=_device,storageMode=_storageMode,heap=_heap,heapOffset=_heapOffset;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device length:(NSUInteger)length options:(MTLResourceOptions)options {
    if((self=[super init])) {
        _handle=handle;_device=[device retain];_length=length;
        NSUInteger cache=0,hazard=0;
        mineMetalDecodeOptions(options,&_storageMode,&cache,&hazard);
        _resourceOptions=mineMetalOptions(_storageMode,cache,mineMetalResolvedHazard(hazard,NO));
    }
    return self;
}
- (void)mineSetExternalBytes:(void *)bytes deallocator:(void (^)(void *, NSUInteger))deallocator {
    _externalBytes = bytes;
    _externalDeallocator = deallocator ? Block_copy(deallocator) : NULL;
}
- (void)mineSyncExternalBytes {
    if (!_externalBytes || !_length) return;
    char d[256];
    void *dst = mine_metal_buffer_contents(_handle, d, sizeof(d));
    if (dst && dst != _externalBytes) memcpy(dst, _externalBytes, _length);
}
- (BOOL)mineHasExternalBytes { return _externalBytes != NULL; }
- (BOOL)minePublishExternalBytesAtOffset:(NSUInteger)offset row:(NSUInteger)row
                              rowBytes:(NSUInteger)rowBytes rows:(NSUInteger)rows {
    char diagnostic[256];
    const uint8_t *mapped = mine_metal_buffer_contents(_handle, diagnostic, sizeof(diagnostic));
    if (!mapped) return NO;
    uint8_t *external = _externalBytes;
    if (mapped != external) {
        for (NSUInteger y = 0; y < rows; ++y) {
            const NSUInteger start = offset + y * row;
            memcpy(external + start, mapped + start, rowBytes);
        }
    }
    return YES;
}
- (NSUInteger)length{return _length;}
- (NSUInteger)cpuCacheMode{return (_resourceOptions&MTLResourceCPUCacheModeMask)>>MTLResourceCPUCacheModeShift;}
- (NSUInteger)hazardTrackingMode{return (_resourceOptions&MTLResourceHazardTrackingModeMask)>>MTLResourceHazardTrackingModeShift;}
- (MTLResourceOptions)resourceOptions{return _resourceOptions;}
- (void)makeAliasable { if(_heap)heapAlias(_handle,MINE_METAL_HEAP_BUFFER_ALIAS,YES); }
- (BOOL)isAliasable { return _heap && heapAlias(_handle,MINE_METAL_HEAP_BUFFER_ALIAS,NO); }
- (void *)contents {
    if (_externalBytes) return _externalBytes;
    char d[256];
    return mine_metal_buffer_contents(_handle,d,sizeof(d));
}
- (void)didModifyRange:(NSRange)range {
    if(_storageMode!=MTLStorageModeManaged || range.location>_length || range.length>_length-range.location)
        metalRaise(@"Metal didModifyRange requires a managed buffer and a valid byte range");
    if (_externalBytes && range.length) {
        char d[256];
        void *dst = mine_metal_buffer_contents(_handle, d, sizeof(d));
        if (dst && dst != _externalBytes)
            memcpy((uint8_t *)dst + range.location, (const uint8_t *)_externalBytes + range.location, range.length);
    }
    // Managed buffers use Vulkan host-coherent storage. The submit path
    // already synchronizes preceding host writes with device access.
}
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)descriptor
                                  offset:(NSUInteger)offset
                             bytesPerRow:(NSUInteger)bytesPerRow {
    if (![descriptor isKindOfClass:MTLTextureDescriptor.class] || !descriptor.width || !descriptor.height ||
        offset > _length || !bytesPerRow)
        return nil;
    MTLTextureDescriptor *desc = [descriptor copy];
    NSUInteger usage = desc.usage & ~MTLTextureUsagePixelFormatView;
    desc.usage = usage ? usage : MTLTextureUsageShaderRead;
    if (desc.storageMode != _storageMode) desc.storageMode = _storageMode;
    MTLTexture *texture = [_device newTextureWithDescriptor:desc];
    if (!texture && desc.usage != MTLTextureUsageShaderRead) {
        desc.usage = MTLTextureUsageShaderRead;
        texture = [_device newTextureWithDescriptor:desc];
    }
    [desc release];
    if (!texture) return nil;
    [texture mineSetParentBuffer:self offset:offset bytesPerRow:bytesPerRow];
    return texture;
}
- (void)dealloc {
    if (_externalDeallocator) {
        _externalDeallocator(_externalBytes, _length);
        Block_release(_externalDeallocator);
        _externalDeallocator = NULL;
    }
    [_argumentResources release];releaseHandle(_handle);[_heap release];[_device release];[_label release];[super dealloc];
}
@end

static void metalRaise(NSString *reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
@interface MTLTexture (PrivateInit)
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device surface:(IOSurfaceRef)surface descriptor:(MTLTextureDescriptor *)descriptor;
@end
/* Only a successful retained Native video import constructs this class. */
@interface MineDecodedPlaneTexture : MTLTexture
@end
@implementation MineDecodedPlaneTexture
@end
@interface NSObject (MineSurface)
- (MTLTexture *)texture;
- (void)mineSetProducer:(id)value;
- (id)mineSharedBackingForKey:(id)key;
- (void)mineSetSharedBacking:(id)value forKey:(id)key;
- (const void *)minePixelBytesForUpload:(NSUInteger *)version;
@end
@interface MineMetalSurfaceBacking : NSObject {
@public mine_metal_handle handle;
    id device;
    NSUInteger uploadedVersion;
}
@end
@implementation MineMetalSurfaceBacking
- (void)dealloc { releaseHandle(handle);[device release];[super dealloc]; }
@end
@interface MTLTexture (MineSurfaceUpdates)
- (int)minePrepareSurfaceContents:(char *)diagnostic capacity:(size_t)capacity;
- (NSUInteger)mineTransferPixelBytes;
@end
@interface MineMetalSurfaceProducer : NSObject {mine_metal_handle _command;id _device;NSUInteger _width,_height,_row,_bytesPerPixel;BOOL _zeroCopy;}
- (instancetype)initWithCommand:(mine_metal_handle)command device:(id)device texture:(MTLTexture *)texture
                     currentOnly:(BOOL)currentOnly superseded:(BOOL *)superseded;
@end
@implementation MineMetalSurfaceProducer
- (instancetype)initWithCommand:(mine_metal_handle)command device:(id)device texture:(MTLTexture *)texture
                     currentOnly:(BOOL)currentOnly superseded:(BOOL *)superseded {
    if ((self = [super init])) {
        char diagnostic[256];
        int (*clone)(mine_metal_handle, mine_metal_handle, mine_metal_handle *, char *, size_t) =
            currentOnly ? mine_host_metal_command_output_clone_current : mine_host_metal_command_output_clone;
        int status = clone(command, texture->_handle, &_command, diagnostic, sizeof(diagnostic));
        if (status || !_command) {
            *superseded = !status && currentOnly;
            [self release];
            return nil;
        }
        _device = [device retain];
        _width = texture.width;
        _height = texture.height;
        _row = IOSurfaceGetBytesPerRow(texture.iosurface);
        _bytesPerPixel = IOSurfaceGetBytesPerElement(texture.iosurface);
        uint32_t sharing = 0;
        if (mine_host_metal_texture_sharing(texture->_handle, &sharing, diagnostic, sizeof(diagnostic))) {
            [self release];
            return nil;
        }
        _zeroCopy = sharing != 0;
    }
    return self;
}
- (BOOL)mineZeroCopySurface{return _zeroCopy;}
- (uint64_t)mineSurfaceOpenGLCommand{return _zeroCopy?_command:0;}
- (uint64_t)mineSurfaceMetalCommand{return _command;}
- (uint64_t)mineSurfaceExternalVersion{return _zeroCopy?mine_host_metal_surface_version(_command):0;}
- (BOOL)mineSurfaceReadable {char d[256];return mine_metal_command_state(_command,d,sizeof(d))==0&&strtoul(d,NULL,10)!=MINE_GFX_COMMAND_FAILED;}
- (BOOL)mineDrawSurfaceGPU:(uint64_t)renderer state:(const struct mine_ui_gpu_state *)state source:(const struct mine_ui_gpu_rect *)source destination:(const struct mine_ui_gpu_rect *)destination opacity:(float)opacity flip:(BOOL)flip transfer:(uint32_t)transfer {
 if(!_zeroCopy||![self mineSurfaceReadable])return NO;char d[2048];int status=mine_host_metal_draw_surface_colorspace(_command,renderer,state,source,destination,opacity,flip,1,transfer,d,sizeof(d));
 if(status){
  if(status==MINE_METAL_UNSUPPORTED){_zeroCopy=NO;if(getenv("MINE_TRACE_GPU_UI"))fprintf(stderr,"mine: IOSurface shared GPU presentation unavailable; CPU fallback: %s\n",d);}
  else fprintf(stderr,"mine: IOSurface external GPU composition failed: %s\n",d);
  return NO;
 }return YES;
}
- (BOOL)mineCopySurfaceBytes:(void *)bytes length:(NSUInteger)length {
 if(!bytes||length<_row*_height)return NO;
 NSUInteger pitch=_width*_bytesPerPixel;
 NSMutableData *tight=pitch==_row?nil:[NSMutableData dataWithLength:pitch*_height];
 if(pitch!=_row&&!tight)return NO;
 char d[2048];
 int status=mine_metal_command_readback(_command,tight?tight.mutableBytes:bytes,pitch*_height,10000000000ull,d,sizeof(d));
 if(status){fprintf(stderr,"mine: IOSurface GPU synchronization failed: %s\n",d);return NO;}
 if(tight)for(NSUInteger y=0;y<_height;y++)memcpy((char *)bytes+y*_row,(const char *)tight.bytes+y*pitch,pitch);
 return YES;
}
- (int)mineCopySurfaceToHostMemory:(mine_metal_handle)memory {
 char diagnostic[2048]={0};
 int result=mine_host_metal_command_readback_surface(_command,memory,_row,UINT64_C(10000000000),
                                                      diagnostic,sizeof(diagnostic));
 if(result&&result!=MINE_METAL_UNSUPPORTED)
    fprintf(stderr,"mine: IOSurface direct GPU synchronization failed: %s\n",diagnostic);
 return result;
}
- (void)dealloc {releaseHandle(_command);[_device release];[super dealloc];}
@end
@implementation MTLTexture {
    MTLBuffer *_parentBuffer;
    NSUInteger _parentBufferOffset;
    NSUInteger _parentBufferBytesPerRow;
    BOOL _preparingParentBuffer;
}
@synthesize device=_device,width=_width,height=_height,pixelFormat=_pixelFormat,usage=_usage,textureType=_textureType,
    arrayLength=_arrayLength,storageMode=_storageMode,sampleCount=_sampleCount,mipmapLevelCount=_mipmapLevelCount,
    resourceOptions=_resourceOptions,heap=_heap,heapOffset=_heapOffset;
- (void)mineSetParentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset bytesPerRow:(NSUInteger)bytesPerRow {
    [buffer retain];
    [_parentBuffer release];
    _parentBuffer = buffer;
    _parentBufferOffset = offset;
    _parentBufferBytesPerRow = bytesPerRow;
}
- (MTLBuffer *)buffer { return _parentBuffer; }
- (NSUInteger)bufferOffset { return _parentBufferOffset; }
- (NSUInteger)bufferBytesPerRow { return _parentBufferBytesPerRow; }
- (NSUInteger)depth { return 1; }
- (BOOL)isFramebufferOnly { return NO; }
- (MTLTexture *)newTextureViewWithPixelFormat:(MTLPixelFormat)pixelFormat {
    return pixelFormat == _pixelFormat ? [self retain] : nil;
}
- (instancetype)initWithHandle:(mine_metal_handle)h device:(id<MTLDevice>)d surface:(IOSurfaceRef)surface descriptor:(MTLTextureDescriptor *)desc {
 if((self=[super init])){_handle=h;_device=[d retain];_surface=(IOSurfaceRef)[(id)surface retain];_width=desc.width;_height=desc.height;_pixelFormat=desc.pixelFormat;_usage=desc.usage;_textureType=desc.textureType;_arrayLength=desc.arrayLength;_storageMode=desc.storageMode;_resourceOptions=mineMetalOptions(_storageMode,desc.cpuCacheMode,mineMetalResolvedHazard(desc.hazardTrackingMode,NO));_sampleCount=desc.sampleCount;_mipmapLevelCount=desc.mipmapLevelCount;}return self;
}
- (NSUInteger)cpuCacheMode{return (_resourceOptions&MTLResourceCPUCacheModeMask)>>MTLResourceCPUCacheModeShift;}
- (NSUInteger)hazardTrackingMode{return (_resourceOptions&MTLResourceHazardTrackingModeMask)>>MTLResourceHazardTrackingModeShift;}
- (void)makeAliasable { if(_heap)heapAlias(_handle,MINE_METAL_HEAP_TEXTURE_ALIAS,YES); }
- (BOOL)isAliasable { return _heap && heapAlias(_handle,MINE_METAL_HEAP_TEXTURE_ALIAS,NO); }
- (BOOL)mineUploadTensorBytes:(const void *)bytes length:(NSUInteger)length {char d[2048];int st=mine_host_metal_tensor_upload(_handle,bytes,length,d,sizeof(d));if(st)fprintf(stderr,"mine: tensor upload failed: %s\n",d);return st==0;}
- (BOOL)mineUploadFloat32:(const void *)bytes length:(NSUInteger)length {return [self mineUploadTensorBytes:bytes length:length];}
- (IOSurfaceRef)iosurface{return _surface;}
- (NSUInteger)mineTransferPixelBytes {
    switch(_pixelFormat) {
    case MTLPixelFormatR8Unorm:return 1;
    case MTLPixelFormatRG8Unorm:case MTLPixelFormatR16Float:return 2;
    case MTLPixelFormatRGBA8Unorm:case MTLPixelFormatRGBA8Unorm_sRGB:
    case MTLPixelFormatBGRA8Unorm:case MTLPixelFormatBGRA8Unorm_sRGB:
    case MTLPixelFormatRG16Float:case MTLPixelFormatR32Float:return 4;
    case MTLPixelFormatRGBA16Float:case MTLPixelFormatRG32Float:return 8;
    case MTLPixelFormatRGBA32Float:return 16;
    default:return 0;
    }
}
- (void)mineTransferBytes:(void *)bytes row:(NSUInteger)row image:(NSUInteger)imageBytes region:(MTLRegion)region
     level:(NSUInteger)level slice:(NSUInteger)slice write:(BOOL)write {
    NSUInteger element=[self mineTransferPixelBytes];
    MTLOrigin origin=region.origin;
    MTLSize size=region.size;
    if(_storageMode==MTLStorageModePrivate||(_textureType!=MTLTextureType2D&&_textureType!=MTLTextureType2DArray&&_textureType!=MTLTextureTypeCube)||
       _sampleCount!=1||level>=_mipmapLevelCount||slice>=(_textureType==MTLTextureTypeCube?6:_arrayLength)||origin.z||size.depth!=1||!bytes||!element) {
        metalRaise(@"Metal texture CPU access requires a valid non-private two-dimensional subresource");return;
    }
    const NSUInteger mipWidth=_width>>level,mipHeight=_height>>level;
    const NSUInteger width=mipWidth?mipWidth:1,height=mipHeight?mipHeight:1;
    if(origin.x>width||size.width>width-origin.x||origin.y>height||size.height>height-origin.y) {
        metalRaise(@"Metal texture CPU region is outside the mip level");return;
    }
    if(!size.width||!size.height)return;
    if(size.width>NSUIntegerMax/element){metalRaise(@"Metal texture CPU row is too large");return;}
    NSUInteger tight=size.width*element;
    if(row<tight||(imageBytes&&(imageBytes<tight||(size.height-1)>(imageBytes-tight)/row))||
       (size.height-1)>(NSUIntegerMax-tight)/row) {
        metalRaise(@"Metal texture CPU row or image stride is too small");return;
    }
    if(_surface) {
        @synchronized((id)_surface) {
            mine_cv_plane plane={0};
            int status=write ? mine_cv_surface_get_writable_plane(_surface,0,&plane) : mine_cv_surface_get_plane(_surface,0,&plane);
            if(status||!plane.data||plane.bytes_per_element!=element){
                metalRaise(@"Cannot access IOSurface texture bytes");return;
            }
            uint8_t *surfaceBytes=(uint8_t *)plane.data+origin.y*plane.bytes_per_row+origin.x*element;
            for(NSUInteger y=0;y<size.height;y++) {
                uint8_t *cpu=(uint8_t *)bytes+y*row,*gpu=surfaceBytes+y*plane.bytes_per_row;
                if(write)memcpy(gpu,cpu,tight);else memcpy(cpu,gpu,tight);
            }
        }
        return;
    }
    if(size.height>NSUIntegerMax/tight){metalRaise(@"Metal texture CPU transfer is too large");return;}
    MTLBuffer *staging=[_device newBufferWithLength:tight*size.height options:MTLResourceStorageModeShared];
    id<MTLCommandQueue> queue=[_device newCommandQueue];
    @try {
        if(!staging.contents||!queue){metalRaise(@"Cannot allocate Metal texture staging storage");return;}
        MTLCommandBuffer *command=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
        if(!blit){metalRaise(@"Cannot create Metal texture transfer command");return;}
        if(write) {
            for(NSUInteger y=0;y<size.height;y++)memcpy((uint8_t *)staging.contents+y*tight,(const uint8_t *)bytes+y*row,tight);
            [blit copyFromBuffer:staging sourceOffset:0 sourceBytesPerRow:tight sourceBytesPerImage:0
                sourceSize:size toTexture:self destinationSlice:slice destinationLevel:level destinationOrigin:origin];
        } else {
            [blit copyFromTexture:self sourceSlice:slice sourceLevel:level sourceOrigin:origin sourceSize:size
                toBuffer:staging destinationOffset:0 destinationBytesPerRow:tight destinationBytesPerImage:0];
        }
        [blit endEncoding];[command commit];
        if(command.error){metalRaise(command.error.localizedDescription);return;}
        [command waitUntilCompleted];
        if(command.error){metalRaise(command.error.localizedDescription);return;}
        if(!write)for(NSUInteger y=0;y<size.height;y++)memcpy((uint8_t *)bytes+y*row,(uint8_t *)staging.contents+y*tight,tight);
    } @finally { [staging release];[queue release]; }
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level {
    [self getBytes:bytes bytesPerRow:row bytesPerImage:0 fromRegion:region mipmapLevel:level slice:0];
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)imageBytes
      fromRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice {
    [self mineTransferBytes:bytes row:row image:imageBytes region:region level:level slice:slice write:NO];
}
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row {
    [self replaceRegion:region mipmapLevel:level slice:0 withBytes:bytes bytesPerRow:row bytesPerImage:0];
}
- (void)replaceRegion:(MTLRegion)region mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice
            withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)imageBytes {
    [self mineTransferBytes:(void *)bytes row:row image:imageBytes region:region level:level slice:slice write:YES];
}
- (int)minePrepareSurfaceContents:(char *)diagnostic capacity:(size_t)capacity {
 if (_parentBuffer && _storageMode != MTLStorageModePrivate && !_preparingParentBuffer) {
  _preparingParentBuffer = YES;
  @try {
   [_parentBuffer mineSyncExternalBytes];
   const uint8_t *src = (const uint8_t *)[_parentBuffer contents];
   NSUInteger element = [self mineTransferPixelBytes];
   if (src && element && _width && _height && _parentBufferBytesPerRow >= _width * element) {
    NSUInteger needed = _parentBufferOffset + (_height - 1) * _parentBufferBytesPerRow + _width * element;
    if (needed <= _parentBuffer.length) {
     [self replaceRegion:MTLRegionMake2D(0, 0, _width, _height)
             mipmapLevel:0
               withBytes:src + _parentBufferOffset
             bytesPerRow:_parentBufferBytesPerRow];
    }
   }
  } @catch (NSException *e) {
   (void)e;
  } @finally {
   _preparingParentBuffer = NO;
  }
  return 0;
 }
 id surface=(id)_surface;
 if(![surface respondsToSelector:@selector(minePixelBytesForUpload:)])return 0;
 @synchronized(surface) {
    NSUInteger version=0;
    const void *bytes=[surface minePixelBytesForUpload:&version];
    if(!bytes)return 0;
    MineMetalSurfaceBacking *backing=[surface mineSharedBackingForKey:@(((MineMTLDevice *)_device)->_handle)];
    if(!backing||version==backing->uploadedVersion)return 0;
    int status=mine_host_metal_texture_upload(_handle,bytes,IOSurfaceGetBytesPerRow(_surface),IOSurfaceGetAllocSize(_surface),diagnostic,capacity);
    if(!status)backing->uploadedVersion=version;
    return status;
 }
}
- (void)dealloc {[_parentBuffer release];releaseHandle(_handle);[_heap release];[_device release];[(id)_surface release];[_label release];[super dealloc];}
@end
#include "ResourceHeap.inc"
@implementation MTLCommandBuffer {
    NSMutableArray *_scheduledHandlers,*_completionHandlers;
    NSMutableArray *_bufferPublications;
    NSString *_label;
    id<MTLCommandQueue> _commandQueue;
    dispatch_once_t _finishDeferredOnce;
    pthread_t _completionThread;
    dispatch_group_t _completionDelivery;
    BOOL _deferred, _observingDeferred;
    BOOL _scheduled,_completionStarted,_completionWaiting,_completed,_enqueued;
}
@synthesize device=_device,error=_error,label=_label,commandQueue=_commandQueue;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device {
 if((self=[super init])){_handle=handle;_device=[device retain];}return self;
}
- (instancetype)initWithQueue:(MineMTLCommandQueue *)queue {
    if ((self = [self initWithHandle:0 device:queue.device])) _commandQueue = [queue retain];
    return self;
}
- (MTLCommandBufferStatus)status {
    if(_error)return MTLCommandBufferStatusError;
    if(!_committed)return _enqueued?MTLCommandBufferStatusEnqueued:MTLCommandBufferStatusNotEnqueued;
    if(!_handle)return MTLCommandBufferStatusCompleted;
    char d[64]={0};
    if(mine_metal_command_state(_handle,d,sizeof(d)))return MTLCommandBufferStatusError;
    unsigned value=strtoul(d,NULL,10);
    if(value==MINE_GFX_ENCODING)return MTLCommandBufferStatusCommitted;
    if(value==MINE_GFX_SUBMITTED)return MTLCommandBufferStatusScheduled;
    if(value==MINE_GFX_COMPLETED) {
        @synchronized(self) {
            if (_error) return MTLCommandBufferStatusError;
            return _bufferPublications.count ? MTLCommandBufferStatusScheduled : MTLCommandBufferStatusCompleted;
        }
    }
    return MTLCommandBufferStatusError;
}
- (BOOL)isCommitted {return _committed||_error!=nil;}
- (void)mineSetError:(const char *)text status:(int)status {
    if(getenv("MINE_TRACE_METAL_ERRORS"))fprintf(stderr,"mine: Metal command error %d: %s\n",status,text?text:"");
    NSString *message=[NSString stringWithUTF8String:text&&*text?text:"Mine Metal: command buffer failed"];
    NSError *e=[NSError errorWithDomain:MTLCommandBufferErrorDomain code:commandBufferErrorCode(status)
        userInfo:@{NSLocalizedDescriptionKey:message}];
    [_error release];
    _error=[e retain];
}
- (void)enqueue {
    if(_committed||_error){metalRaise(@"Metal command buffer cannot be enqueued twice");return;}
    _enqueued=YES;
}
- (void)addScheduledHandler:(void (^)(MTLCommandBuffer *))handler {
    if(!handler)return;
    BOOL pending, scheduled;
    @synchronized(self) {
        pending = !_scheduled && !_completionStarted;
        if (pending) {
            if (!_scheduledHandlers) _scheduledHandlers = [NSMutableArray new];
            [_scheduledHandlers addObject:[[handler copy] autorelease]];
        }
        scheduled = _scheduled;
    }
    if (pending) [self mineObserveDeferredIfNeeded];
    else if (scheduled) handler(self);
}
- (void)addCompletedHandler:(void (^)(MTLCommandBuffer *))handler {
    if(!handler)return;
    BOOL invoke;
    @synchronized(self) {
        invoke=_completed;
        if(!invoke) {
            if(!_completionHandlers)_completionHandlers=[NSMutableArray new];
            [_completionHandlers addObject:[[handler copy] autorelease]];
        }
    }
    if (invoke) handler(self);
    else {
        [self mineObserveDeferredIfNeeded];
        [self mineStartCompletionIfNeeded];
    }
}
- (void)mineCompleteHandlers {
    NSArray *handlers = nil;
    dispatch_group_t delivery = NULL;
    @synchronized(self) {
        if (!_completed) {
            if (!_error) {
                for (BOOL (^publish)(void) in _bufferPublications) {
                    if (!publish()) {
                        [self mineSetError:"Cannot map Metal blit destination to publish its external bytes"
                                    status:MINE_METAL_BACKEND];
                        break;
                    }
                }
            }
            [_bufferPublications release];
            _bufferPublications = nil;
            _completed = YES;
            handlers = _completionHandlers;
            _completionHandlers = nil;
            if (handlers) _completionThread = pthread_self();
        } else if (_completionThread && !pthread_equal(_completionThread, pthread_self())) {
            // Allocate a gate only when a second thread actually races the
            // callback. Reentrant waits from the delivery thread have finished.
            if (!_completionDelivery) {
                _completionDelivery = dispatch_group_create();
                dispatch_group_enter(_completionDelivery);
            }
            delivery = _completionDelivery;
        }
    }
    if (delivery) dispatch_group_wait(delivery, DISPATCH_TIME_FOREVER);
    if (!handlers) return;
    @try { for (void (^handler)(MTLCommandBuffer *) in handlers) handler(self); }
    @finally {
        [handlers release];
        @synchronized(self) {
            _completionThread = NULL;
            if (_completionDelivery) dispatch_group_leave(_completionDelivery);
        }
    }
}
- (void)mineTrackExternalBufferWrite:(MTLBuffer *)buffer offset:(NSUInteger)offset
                                row:(NSUInteger)row rowBytes:(NSUInteger)rowBytes rows:(NSUInteger)rows {
    if (!rowBytes || !rows || ![buffer mineHasExternalBytes]) return;
    if (!_bufferPublications) _bufferPublications = [NSMutableArray new];
    BOOL (^publish)(void) = Block_copy(^BOOL {
        return [buffer minePublishExternalBytesAtOffset:offset row:row rowBytes:rowBytes rows:rows];
    });
    [_bufferPublications addObject:publish];
    Block_release(publish);
}
- (void)mineFinishSubmission {
    NSArray *scheduled;
    @synchronized(self) {
        _scheduled=_committed&&!_error;
        scheduled=_scheduledHandlers;
        _scheduledHandlers=nil;
    }
    @try {
        if(_scheduled)for(void (^handler)(MTLCommandBuffer *) in scheduled)handler(self);
    } @finally {
        [scheduled release];
        @synchronized(self) {_completionStarted=YES;}
        [self mineStartCompletionIfNeeded];
    }
}
- (void)mineStartCompletionIfNeeded {
    @synchronized(self) {
        if(!_completionStarted||_completed||_completionWaiting||
           (!_completionHandlers.count&&!_bufferPublications.count))return;
        _completionWaiting=YES;
    }
    if(_handle && _committed && !_error) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
            @autoreleasepool {
                [self waitUntilCompleted];
                [self mineCompleteHandlers];
            }
        });
    } else [self mineCompleteHandlers];
}
- (MTLRenderCommandEncoder *)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)descriptor {
 if(_committed||_error||_encoderActive){metalRaise(@"Metal render encoder requires an uncommitted command without another active encoder");return nil;}
 if(![descriptor isKindOfClass:MTLRenderPassDescriptor.class]){metalRaise(@"Mine Metal requires a render pass descriptor");return nil;}
 MTLRenderPassColorAttachmentDescriptor *a=minePassColor(descriptor.colorAttachments, 0);
 for(NSUInteger i=1;i<8;i++)if(minePassColor(descriptor.colorAttachments, i).texture){metalRaise(@"Mine Metal supports one color attachment");return nil;}
 MTLRenderPassDepthAttachmentDescriptor *depth=descriptor.depthAttachment;
 MTLRenderPassStencilAttachmentDescriptor *stencil=descriptor.stencilAttachment;
 NSUInteger width=descriptor.renderTargetWidth,height=descriptor.renderTargetHeight;
 // An unavailable drawable can leave the pass empty during view setup. There
 // is no render encoder to open and earlier work in the command stays valid.
 if(!a.texture&&!depth.texture&&!stencil.texture&&!width&&!height)return nil;
 if(width>UINT32_MAX||height>UINT32_MAX){
    metalRaise(@"Mine Metal requires valid render target dimensions");return nil;
 }
 MTLTexture *color=a.texture;
 BOOL resolves=color&&(a.storeAction==MTLStoreActionMultisampleResolve||a.storeAction==MTLStoreActionStoreAndMultisampleResolve);
 MTLTexture *resolve=resolves?a.resolveTexture:nil;
 if(color&&(![color isKindOfClass:MTLTexture.class]||color.device!=_device||!(color.usage&MTLTextureUsageRenderTarget))){
    [self mineSetError:"Mine Metal requires a same-device render-target texture" status:MINE_METAL_UNSUPPORTED];return nil;
 }
 if(color&&(a.loadAction>MTLLoadActionClear||a.storeAction>MTLStoreActionStoreAndMultisampleResolve||
     a.level||a.slice>=(color.textureType==MTLTextureTypeCube?6:1)||a.depthPlane||
     (resolves&&(![resolve isKindOfClass:MTLTexture.class]||resolve==color||resolve.device!=_device||
       resolve.sampleCount!=1||resolve.pixelFormat!=color.pixelFormat||!(resolve.usage&MTLTextureUsageRenderTarget)||
       a.resolveLevel||a.resolveSlice||a.resolveDepthPlane)))) {
    [self mineSetError:"Mine Metal requires a valid color attachment slice at level and plane zero"
                  status:MINE_METAL_UNSUPPORTED];
    return nil;
 }
 MTLTexture *attachment=depth.texture ?: stencil.texture;
 if(attachment && (![attachment isKindOfClass:MTLTexture.class]||attachment.device!=_device||!(attachment.usage&MTLTextureUsageRenderTarget)||
    depth.level||depth.slice||depth.depthPlane||depth.resolveTexture||
    stencil.level||stencil.slice||stencil.depthPlane||stencil.resolveTexture||
    (depth.texture&&stencil.texture&&depth.texture!=stencil.texture)||(color&&color.sampleCount!=attachment.sampleCount)||
    (depth.texture&&(depth.loadAction>MTLLoadActionClear||depth.storeAction>MTLStoreActionStore))||
    (stencil.texture&&(stencil.loadAction>MTLLoadActionClear||stencil.storeAction>MTLStoreActionStore||
      (attachment.pixelFormat!=MTLPixelFormatDepth24Unorm_Stencil8&&attachment.pixelFormat!=MTLPixelFormatDepth32Float_Stencil8))))) {
    [self mineSetError:"Mine Metal requires compatible depth/stencil aspects of one render-target texture"
                  status:MINE_METAL_UNSUPPORTED];
    return nil;
 }
 uint32_t flags=0;
 if(color) {
    if(a.loadAction==MTLLoadActionLoad)flags|=MINE_GFX_COLOR_LOAD;
    if(a.loadAction==MTLLoadActionDontCare)flags|=MINE_GFX_COLOR_LOAD_DONT_CARE;
    if(a.storeAction==MTLStoreActionDontCare||a.storeAction==MTLStoreActionMultisampleResolve)flags|=MINE_GFX_COLOR_STORE_DONT_CARE;
 }
 NSUInteger defaultSamples=(!color&&!attachment)?descriptor.defaultRasterSampleCount:0;
 if(defaultSamples&&![_device supportsTextureSampleCount:defaultSamples]){
    metalRaise(@"Mine Metal attachment-free raster sample count is unsupported");return nil;
 }
 MTLClearColor clear = a ? a.clearColor : (MTLClearColor){0};
 mine_metal_pass_options o={sizeof(o),flags,{clear.red,clear.green,clear.blue,clear.alpha},
    depth.texture?depth.clearDepth:1,(uint32_t)(color?a.slice:defaultSamples)};
 mine_metal_depth_pass actions={depth.texture?(uint32_t)depth.loadAction:0,depth.texture?(uint32_t)depth.storeAction:0,
    stencil.texture?(uint32_t)stencil.loadAction:0,stencil.texture?(uint32_t)stencil.storeAction:0,stencil.clearStencil&0xff};
 char d[2048];mine_metal_handle result=0;
 int st;
 NSUInteger renderWidth=width?:color.width,renderHeight=height?:color.height;
 if(attachment){renderWidth=MIN(renderWidth,attachment.width);renderHeight=MIN(renderHeight,attachment.height);}
 if(resolve){renderWidth=MIN(renderWidth,resolve.width);renderHeight=MIN(renderHeight,resolve.height);}
 if(color&&(a.loadAction==MTLLoadActionLoad||renderWidth<color.width||renderHeight<color.height)) {
    st=[color minePrepareSurfaceContents:d capacity:sizeof(d)];
    if(st){[self mineSetError:d status:st];return nil;}
 }
 if(resolve&&(renderWidth<resolve.width||renderHeight<resolve.height)) {
    st=[resolve minePrepareSurfaceContents:d capacity:sizeof(d)];
    if(st){[self mineSetError:d status:st];return nil;}
 }
 st=mine_host_metal_render_append_resolve(((MineMTLDevice *)_device)->_handle,_handle,
    color?color->_handle:0,attachment?attachment->_handle:0,resolve?resolve->_handle:0,(uint32_t)width,(uint32_t)height,
    &o,attachment?&actions:NULL,&result,d,sizeof(d));
 if(st){[self mineSetError:d status:st];return nil;}
 _handle=result;
 MTLTexture *output=resolve?:color;
 if(output){[_targetTexture release];_targetTexture=[output retain];[self mineTrackSurface:output];}
 _encoderActive=YES;return [[[MTLRenderCommandEncoder alloc]initWithCommand:self]autorelease];
}
- (void)presentDrawable:(id<MTLDrawable>)drawable {
 if(_error){metalRaise(@"Metal command buffer failed before presentation");return;}
 if(_committed||_minePresentationDrawable||!drawable||![drawable respondsToSelector:@selector(present)]||![drawable respondsToSelector:@selector(texture)]){metalRaise(@"Mine Metal presentation requires one texture-backed drawable before commit");return;}
 MTLTexture *texture=[(id)drawable texture];
 if(![texture isKindOfClass:MTLTexture.class]||texture.device!=_device){metalRaise(@"Metal drawable must belong to the command buffer device");return;}
 _minePresentationDrawable=[drawable retain];
}
- (void)mineEncodeEvent:(id<MTLEvent>)event value:(uint64_t)value signal:(BOOL)signal {
    if (_committed || _encoderActive) {
        metalRaise(@"Metal events must be encoded outside an active encoder before commit");
        return;
    }
    if (_error) return;
    if (![(id)event isKindOfClass:MineMTLEvent.class]) {
        metalRaise(@"Metal event must belong to the command buffer device");
        return;
    }
    BOOL foreignDevice = event.device != _device;
    if (foreignDevice && ![(id)event isKindOfClass:MineMTLSharedEvent.class]) {
        metalRaise(@"Metal event must belong to the command buffer device");
        return;
    }
    char diagnostic[256];
    mine_metal_handle result = 0;
    mine_metal_handle eventHandle = ((MineMTLEvent *)event)->_handle;
    const int status = foreignDevice
        ? mine_host_metal_event_encode_on_device(((MineMTLDevice *)_device)->_handle, _handle,
            eventHandle, value, signal, &result, diagnostic, sizeof(diagnostic))
        : mine_host_metal_event_encode(_handle, eventHandle, value, signal, &result, diagnostic, sizeof(diagnostic));
    if (status) [self mineSetError:diagnostic status:status];
    else _handle = result;
}
- (void)encodeWaitForEvent:(id<MTLEvent>)event value:(uint64_t)value {
    [self mineEncodeEvent:event value:value signal:NO];
}
- (void)encodeSignalEvent:(id<MTLEvent>)event value:(uint64_t)value {
    [self mineEncodeEvent:event value:value signal:YES];
}
- (void)commit {
    if (_committed || _encoderActive) {
        metalRaise(@"Metal commit requires ended encoder and an uncommitted command buffer");
        return;
    }
    [self mineWithSurfaceLocks:[self mineOrderedOutputTextures] atIndex:0 action:^{ [self mineSubmitWithLockedSurfaces]; }];
    if (_deferred) [self mineObserveDeferredIfNeeded];
    else [self mineFinishSubmission];
}
- (NSArray *)mineOrderedOutputTextures {
    return [_mineOutputTextures sortedArrayUsingComparator:^NSComparisonResult(MTLTexture *a, MTLTexture *b) {
        uintptr_t x = (uintptr_t)a.iosurface, y = (uintptr_t)b.iosurface;
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
}
- (void)mineObserveDeferredIfNeeded {
    @synchronized(self) {
        if (!_deferred || _observingDeferred || _completionStarted) return;
        if (!_scheduledHandlers.count && !_completionHandlers.count && !_bufferPublications.count &&
            !_mineOutputTextures.count && !_minePresentationDrawable) return;
        _observingDeferred = YES;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        @autoreleasepool { [self mineFinishDeferredSubmission]; }
    });
}
- (void)mineFinishDeferredSubmission {
    // An event may be signaled by another queue at any future time. The
    // Vulkan scheduler retains the pending work even without a CPU observer.
    dispatch_once(&_finishDeferredOnce, ^{
        char diagnostic[256];
        const int status = mine_host_metal_command_wait_scheduled(_handle, UINT64_MAX,
                                                                 diagnostic, sizeof(diagnostic));
        if (status) [self mineSetError:diagnostic status:status];
        else [self mineWithSurfaceLocks:[self mineOrderedOutputTextures] atIndex:0
                                 action:^{ [self minePublishSubmittedSurfaces]; }];
        [self mineFinishSubmission];
    });
}
- (void)mineWithSurfaceLocks:(NSArray *)outputs atIndex:(NSUInteger)index action:(void (^)(void))action {
    if (index == outputs.count) {
        action();
        return;
    }
    MTLTexture *texture = outputs[index];
    @synchronized((id)texture.iosurface) {
        [self mineWithSurfaceLocks:outputs atIndex:index+1 action:action];
    }
}
- (void)mineSubmitWithLockedSurfaces {
    if (_error) {
        _committed = YES;
        return;
    }
    char diagnostic[2048];
    uint32_t scheduled = 1;
    int status = 0;
    const mine_metal_handle queue = _commandQueue ? ((MineMTLCommandQueue *)_commandQueue)->_handle : 0;
    if (!_handle && queue)
        status = mine_host_metal_queue_marker(queue, &_handle, diagnostic, sizeof(diagnostic));
    if (!status && _handle) {
        status = mine_host_metal_command_commit_ordered(_handle, queue, &scheduled, diagnostic, sizeof(diagnostic));
    }
    @synchronized(self) {
        _committed = YES;
        _deferred = !status && !scheduled;
    }
    if (status) [self mineSetError:diagnostic status:status];
    else if (scheduled) [self minePublishSubmittedSurfaces];
}
- (void)minePublishSubmittedSurfaces {
    BOOL present = _minePresentationDrawable != nil;
    for (MTLTexture *texture in _mineOutputTextures) {
        BOOL superseded = NO;
        id producer = [[MineMetalSurfaceProducer alloc] initWithCommand:_handle device:_device texture:texture
                                                           currentOnly:_deferred superseded:&superseded];
        if (superseded) {
            if (texture == [(id)_minePresentationDrawable texture]) present = NO;
            continue;
        }
        if (!producer) {
            [self mineSetError:"Mine Metal could not retain submitted surface producer" status:MINE_METAL_INTERNAL];
            return;
        }
        [(id)texture.iosurface mineSetProducer:producer];
        [producer release];
    }
    if (_minePresentationDrawable) {
        id drawable = _minePresentationDrawable;
        _minePresentationDrawable = nil;
        @try { if (present) [drawable present]; }
        @finally { [drawable release]; }
    }
}
- (void)waitUntilScheduled {
    if (!_committed && !_error) {
        metalRaise(@"Metal command must be committed before waitUntilScheduled");
        return;
    }
    if (_deferred) [self mineFinishDeferredSubmission];
}
- (void)waitUntilCompleted {
 if(!_committed){metalRaise(@"Metal command must be committed before waitUntilCompleted");return;}
 if (_deferred) {
     @synchronized(self) {
         if (_completionThread && pthread_equal(_completionThread, pthread_self())) return;
     }
     [self mineFinishDeferredSubmission];
 }
 if(_error){[self mineCompleteHandlers];return;}
 char d[2048];int st=_handle?mine_metal_command_finish(_handle,UINT64_MAX,d,sizeof(d)):0;
 if(st)[self mineSetError:d status:st];
 [self mineCompleteHandlers];
}
- (BOOL)mineReadbackRGBA8:(void *)bytes length:(NSUInteger)length {char d[2048];if(!_committed||!_handle||_targetTexture.pixelFormat==MTLPixelFormatRGBA16Float)return NO;int st=mine_metal_command_readback(_handle,bytes,length,10000000000ull,d,sizeof(d));if(st){[self mineSetError:d status:st];return NO;}if(_targetTexture.pixelFormat==80)for(NSUInteger i=0;i<length;i+=4){unsigned char *p=bytes;unsigned char t=p[i];p[i]=p[i+2];p[i+2]=t;}return YES;}
- (BOOL)mineEncodeScaleSource:(MTLTexture *)source destination:(MTLTexture *)destination kind:(uint32_t)kind blur:(const mine_metal_gaussian *)blur {
 if(_committed||_encoderActive||_error||!source||!destination||source.device!=_device||destination.device!=_device||!(source.usage&1)||!(destination.usage&(blur?6:4)))return NO;
 char d[2048];mine_metal_handle result=0;int st=blur ? mine_host_metal_gaussian_encode(((MineMTLDevice*)_device)->_handle,_handle,source->_handle,destination->_handle,blur,&result,d,sizeof(d)) : mine_host_metal_scale_encode(((MineMTLDevice*)_device)->_handle,_handle,source->_handle,destination->_handle,kind,&result,d,sizeof(d));if(st){[self mineSetError:d status:st];return NO;}_handle=result;[_targetTexture release];_targetTexture=[destination retain];[self mineTrackSurface:destination];return YES;
}
- (BOOL)mineEncodeBilinearSource:(MTLTexture *)source destination:(MTLTexture *)destination{return [self mineEncodeScaleSource:source destination:destination kind:1 blur:NULL];}
- (BOOL)mineEncodeLanczosSource:(MTLTexture *)source destination:(MTLTexture *)destination{return [self mineEncodeScaleSource:source destination:destination kind:2 blur:NULL];}
- (BOOL)mineEncodeSpatialScaleSource:(MTLTexture *)source destination:(MTLTexture *)destination
                               width:(uint32_t)width height:(uint32_t)height {
 if(_committed||_encoderActive||_error||source.device!=_device||destination.device!=_device)return NO;
 mine_metal_spatial_extent extent={width,height};
 char message[512];mine_metal_handle result=0;
 int status=[source minePrepareSurfaceContents:message capacity:sizeof(message)];
 if(!status)status=mine_host_metal_spatial_scale_encode(((MineMTLDevice *)_device)->_handle,_handle,
      source->_handle,destination->_handle,&extent,&result,message,sizeof(message));
 if(status){[self mineSetError:message status:status];return NO;}
 _handle=result;
 [_targetTexture release];_targetTexture=[destination retain];
 [self mineTrackSurface:destination];
 return YES;
}
- (BOOL)mineEncodeTemporalContext:(MineMetalTemporalContext *)context color:(MTLTexture *)color
    depth:(MTLTexture *)depth motion:(MTLTexture *)motion output:(MTLTexture *)output
    exposure:(MTLTexture *)exposure parameters:(const mine_metal_temporal_parameters *)parameters {
    if (_committed||_encoderActive||_error||!context||!parameters||
        color.device!=_device||depth.device!=_device||motion.device!=_device||output.device!=_device||
        (exposure&&exposure.device!=_device)) return NO;
    mine_metal_temporal_frame frame={color->_handle,depth->_handle,motion->_handle,output->_handle,
                                     exposure?exposure->_handle:0,*parameters};
    char diagnostic[512]={0};
    mine_metal_handle result=0;
    const int status=mine_host_metal_temporal_encode(context->_handle,_handle,&frame,&result,
                                                     diagnostic,sizeof(diagnostic));
    if (status) {
        [self mineSetError:diagnostic status:status];
        return NO;
    }
    _handle=result;
    [_targetTexture release];
    _targetTexture=[output retain];
    return YES;
}
- (BOOL)mineEncodeGaussianSource:(MTLTexture *)source destination:(MTLTexture *)destination sigma:(float)sigma clamp:(BOOL)clamp {
 mine_metal_gaussian blur={sigma,clamp};return [self mineEncodeScaleSource:source destination:destination kind:3 blur:&blur];
}
- (BOOL)mineEncodeTensorSource:(MTLTexture *)source destination:(MTLTexture *)destination options:(const mine_tensor_options *)options values:(const void *)values count:(NSUInteger)count {
 if(_committed||_encoderActive||_error||!source||!destination||source.device!=_device||destination.device!=_device||!(source.usage&1)||!(destination.usage&2))return NO;
 char d[2048];mine_metal_handle result=0;int st=mine_host_metal_tensor_encode(((MineMTLDevice *)_device)->_handle,_handle,source->_handle,destination->_handle,options,values,count,&result,d,sizeof(d));
 if(st){[self mineSetError:d status:st];return NO;}_handle=result;[_targetTexture release];_targetTexture=[destination retain];[self mineTrackSurface:destination];return YES;
}
- (BOOL)mineEncodeBinaryTensorPrimary:(MTLTexture *)primary secondary:(MTLTexture *)secondary
                         destination:(MTLTexture *)destination options:(const mine_tensor_binary_options *)options {
 if(_committed||_encoderActive||_error||!primary||!secondary||!destination||primary.device!=_device||
    secondary.device!=_device||destination.device!=_device||!(primary.usage&1)||!(secondary.usage&1)||!(destination.usage&2))return NO;
 char text[2048];mine_metal_handle output=0;
 int status=mine_host_metal_tensor_encode_binary(((MineMTLDevice *)_device)->_handle,_handle,primary->_handle,
   secondary->_handle,destination->_handle,options,&output,text,sizeof(text));
 if(status){[self mineSetError:text status:status];return NO;}
 _handle=output;[_targetTexture release];_targetTexture=[destination retain];[self mineTrackSurface:destination];return YES;
}
- (BOOL)mineEncodeRearrangeTensorSource:(MTLTexture *)source destination:(MTLTexture *)destination
                                options:(const mine_tensor_rearrange_options *)options {
 if(_committed||_encoderActive||_error||!source||!destination||source.device!=_device||
    destination.device!=_device||!(source.usage&1)||!(destination.usage&2))return NO;
 char text[2048];mine_metal_handle output=0;
 int status=mine_host_metal_tensor_encode_rearrange(((MineMTLDevice *)_device)->_handle,_handle,source->_handle,
   destination->_handle,options,&output,text,sizeof(text));
 if(status){[self mineSetError:text status:status];return NO;}
 _handle=output;[_targetTexture release];_targetTexture=[destination retain];[self mineTrackSurface:destination];return YES;
}
- (BOOL)mineReadbackTensorBytes:(void *)bytes length:(NSUInteger)length {if(!_committed||!_handle)return NO;char d[2048];int st=mine_host_metal_tensor_readback(_handle,bytes,length,10000000000ull,d,sizeof(d));if(st){[self mineSetError:d status:st];return NO;}return YES;}
- (BOOL)mineReadbackFloat32:(void *)bytes length:(NSUInteger)length {return [self mineReadbackTensorBytes:bytes length:length];}
- (void)mineTrackSurface:(MTLTexture*)texture{if(!texture.iosurface)return;if(!_mineOutputTextures)_mineOutputTextures=[NSMutableArray new];if(![_mineOutputTextures containsObject:texture])[_mineOutputTextures addObject:texture];}
- (void)dealloc {
    if (_completionDelivery) dispatch_release(_completionDelivery);
    [_commandQueue release];
    [_scheduledHandlers release];
    [_completionHandlers release];
    [_bufferPublications release];
    [_mineOutputTextures release];
    [_minePresentationDrawable release];
    releaseHandle(_handle);
    [_device release];
    [_targetTexture release];
    [_error release];
    [_label release];
    [super dealloc];
}
@end

enum { RenderBufferSlots=31, RenderTextureSlots=128, RenderSamplerSlots=16, RenderInlineLimit=4096 };
@interface MineRenderBufferBinding : NSObject {
@public MTLBuffer *buffer;
    NSData *bytes;
    NSUInteger offset;
}
@end
@implementation MineRenderBufferBinding
- (void)dealloc {
    [buffer release];
    [bytes release];
    [super dealloc];
}
@end

@interface MineMTLRenderSampler : NSObject <MTLSamplerState> {
@public mine_metal_handle handle;
    BOOL supportsArgumentBuffers;
    id<MTLDevice> _device;
    NSString *_label;
}
- (instancetype)initWithHandle:(mine_metal_handle)value device:(id<MTLDevice>)device label:(NSString *)label;
@end
@implementation MineMTLRenderSampler
@synthesize device=_device, label=_label;
- (instancetype)initWithHandle:(mine_metal_handle)value device:(id<MTLDevice>)device label:(NSString *)label {
    if ((self=[super init])) {
        handle=value;
        _device=[device retain];
        _label=[label copy];
    }
    return self;
}
- (void)dealloc {
    releaseHandle(handle);
    [_device release];
    [_label release];
    [super dealloc];
}
@end

@interface MineMTLDepthStencilState : NSObject <MTLDepthStencilState> {
@public
    NSUInteger comparison;
    BOOL writesDepth;
    id _frontFaceStencil;
    id _backFaceStencil;
    id<MTLDevice> _device;
    NSString *_label;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLDepthStencilDescriptor *)descriptor;
@end
@implementation MineMTLDepthStencilState
@synthesize device=_device,label=_label;
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MTLDepthStencilDescriptor *)descriptor {
    if((self=[super init])) {
        _device=[device retain];
        _label=[descriptor.label copy];
        comparison=descriptor.depthCompareFunction;
        writesDepth=descriptor.depthWriteEnabled;
        _frontFaceStencil=[descriptor.frontFaceStencil copy];
        _backFaceStencil=[descriptor.backFaceStencil copy];
    }
    return self;
}
- (void)dealloc {[_frontFaceStencil release];[_backFaceStencil release];[_device release];[_label release];[super dealloc];}
@end
@interface MTLRenderCommandEncoder () {
    NSString *_label;
    NSMutableDictionary *_vertexInputs, *_fragmentInputs;
    NSMutableDictionary *_vertexTextures, *_vertexSamplers, *_fragmentTextures, *_fragmentSamplers;
    MineMTLDepthStencilState *_depthState;
    MTLViewport _viewport;
    MTLScissorRect _scissor;
    BOOL _hasScissor;
    MTLCullMode _cullMode;
    MTLWinding _winding;
    MTLDepthClipMode _depthClipMode;
    MTLTriangleFillMode _triangleFillMode;
    float _depthBias,_depthBiasSlope,_depthBiasClamp,_blendColor[4];
    uint32_t _stencilFrontRef, _stencilBackRef;
}
@end

static void setRenderSlot(NSMutableDictionary **slots,NSUInteger index,id value) {
    NSNumber *key=@(index);
    if (value) {
        if (!*slots) *slots=[NSMutableDictionary new];
        [*slots setObject:value forKey:key];
    } else {
        [*slots removeObjectForKey:key];
    }
}

static void setRenderBufferSlot(NSMutableDictionary **slots,NSUInteger index,MTLBuffer *buffer,
                                NSUInteger offset,NSData *bytes) {
    MineRenderBufferBinding *binding=nil;
    if (buffer || bytes) {
        binding=[MineRenderBufferBinding new];
        binding->buffer=[buffer retain];
        binding->bytes=[bytes retain];
        binding->offset=offset;
    }
    setRenderSlot(slots,index,binding);
    [binding release];
}

static BOOL validRenderBuffer(MTLBuffer *buffer,NSUInteger offset,id<MTLDevice> device) {
    return !buffer || ([buffer isKindOfClass:MTLBuffer.class] && buffer.device==device && offset<=buffer.length);
}

#include "Indirect.inc"

static mine_metal_render_binding renderConstant(uint32_t kind,uint32_t index,MTLBuffer *buffer,
                                                 NSUInteger offset,NSData *bytes) {
    [buffer mineSyncExternalBytes];
    return (mine_metal_render_binding){kind,index,buffer?buffer->_handle:0,offset,bytes.bytes,bytes.length};
}

static void encodePassFence(MTLCommandBuffer *command,BOOL ended,id<MTLFence> fence,
                            uint32_t stages,BOOL update) {
    if (ended||!command->_encoderActive||command->_committed||
        ![(id)fence isKindOfClass:MineMTLFence.class]||fence.device!=command.device) {
        metalRaise(@"Metal fence requires an active encoder and a same-device fence");
        return;
    }
    if (command->_error) return;
    char text[512];
    const int status=mine_host_metal_pass_fence_encode(command->_handle,((MineMTLFence *)fence)->_handle,
                                                       stages,update,text,sizeof(text));
    if (status) {
        [command mineSetError:text status:status];
        if (status==MINE_METAL_INVALID) metalRaise([NSString stringWithUTF8String:text]);
    }
}
static void encodeRenderPassFence(MTLCommandBuffer *command,BOOL ended,id<MTLFence> fence,
                                  MTLRenderStages stages,BOOL update) {
    if (!stages || (stages&~(MTLRenderStageVertex|MTLRenderStageFragment))) {
        metalRaise(@"Metal render fence stages must select vertex or fragment work");
        return;
    }
    const uint32_t native=(stages&MTLRenderStageVertex ? MINE_METAL_FENCE_VERTEX : 0) |
                          (stages&MTLRenderStageFragment ? MINE_METAL_FENCE_FRAGMENT : 0);
    encodePassFence(command,ended,fence,native,update);
}

@implementation MTLRenderCommandEncoder
@synthesize label=_label;
- (instancetype)initWithCommand:(MTLCommandBuffer *)command {
    if ((self=[super init])) _command=[command retain];
    return self;
}
- (void)setRenderPipelineState:(MTLRenderPipelineState *)pipelineState {
    if (_ended || (pipelineState && (![pipelineState isKindOfClass:MTLRenderPipelineState.class] ||
                                    pipelineState.device!=_command.device))) {
        metalRaise(@"Metal pipeline requires an active encoder and same-device state");
        return;
    }
    [pipelineState retain];
    [_pipeline release];
    _pipeline=pipelineState;
}
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state {
    if(_ended||(state&&(![(id)state isKindOfClass:MineMTLDepthStencilState.class]||state.device!=_command.device))) {
        metalRaise(@"Metal depth state requires an active encoder and a same-device state");return;
    }
    [(id)state retain];[_depthState release];_depthState=(id)state;
}
- (void)setViewport:(MTLViewport)viewport {
    if(_ended||!isfinite(viewport.originX)||!isfinite(viewport.originY)||!isfinite(viewport.width)||!isfinite(viewport.height)||
       viewport.width<=0||!(viewport.znear>=0&&viewport.znear<=1)||!(viewport.zfar>=0&&viewport.zfar<=1)) {
        metalRaise(@"Invalid Metal viewport");return;
    }
    _viewport=viewport;
}
- (void)setScissorRect:(MTLScissorRect)rect {
    if(_ended||rect.x>UINT32_MAX||rect.y>UINT32_MAX||rect.width>UINT32_MAX||rect.height>UINT32_MAX) {
        metalRaise(@"Invalid Metal scissor rectangle");return;
    }
    _scissor=rect;_hasScissor=YES;
}
- (void)setCullMode:(MTLCullMode)mode {
    if(_ended||mode>MTLCullModeBack){metalRaise(@"Invalid Metal cull mode");return;}
    _cullMode=mode;
}
- (void)setFrontFacingWinding:(MTLWinding)winding {
    if(_ended||winding>MTLWindingCounterClockwise){metalRaise(@"Invalid Metal front-face winding");return;}
    _winding=winding;
}
- (void)setDepthClipMode:(MTLDepthClipMode)mode {
    if(_ended||mode>MTLDepthClipModeClamp){metalRaise(@"Invalid Metal depth clip mode");return;}
    _depthClipMode=mode;
}
- (void)setTriangleFillMode:(MTLTriangleFillMode)mode {
    if(_ended||mode>MTLTriangleFillModeLines){metalRaise(@"Invalid Metal triangle fill mode");return;}
    _triangleFillMode=mode;
}
- (void)setDepthBias:(float)bias slopeScale:(float)slopeScale clamp:(float)clamp {
    if(_ended||!isfinite(bias)||!isfinite(slopeScale)||!isfinite(clamp)){metalRaise(@"Invalid Metal depth bias");return;}
    _depthBias=bias;_depthBiasSlope=slopeScale;_depthBiasClamp=clamp;
}
- (void)setBlendColorRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha {
    if(_ended||!isfinite(red)||!isfinite(green)||!isfinite(blue)||!isfinite(alpha)){metalRaise(@"Invalid Metal blend color");return;}
    _blendColor[0]=red;_blendColor[1]=green;_blendColor[2]=blue;_blendColor[3]=alpha;
}
- (void)setStencilReferenceValue:(uint32_t)referenceValue {
    if (_ended) { metalRaise(@"Invalid Metal stencil reference value"); return; }
    _stencilFrontRef = referenceValue;
    _stencilBackRef = referenceValue;
}
- (void)setStencilFrontReferenceValue:(uint32_t)frontReferenceValue backReferenceValue:(uint32_t)backReferenceValue {
    if (_ended) { metalRaise(@"Invalid Metal stencil reference value"); return; }
    _stencilFrontRef = frontReferenceValue;
    _stencilBackRef = backReferenceValue;
}
- (void)setVertexBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    if (_ended || index>=RenderBufferSlots || !validRenderBuffer(buffer,offset,_command.device)) {
        metalRaise(@"Metal vertex buffer requires a valid active encoder binding");
        return;
    }
    if (index==0) {
        if (_vertexInputs) setRenderSlot(&_vertexInputs,0,nil);
        [buffer retain];
        [_vertex release];
        _vertex=buffer;
        _vertexOffset=offset;
    } else {
        setRenderBufferSlot(&_vertexInputs,index,buffer,offset,nil);
    }
}
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index {
    if (_ended || index>=RenderBufferSlots || length>RenderInlineLimit || (length && !bytes)) {
        metalRaise(@"Metal vertex bytes require a valid active encoder binding");
        return;
    }
    if (index==0) {
        [_vertex release];
        _vertex=nil;
        _vertexOffset=0;
    }
    NSData *data=length?[[NSData alloc] initWithBytes:bytes length:length]:nil;
    setRenderBufferSlot(&_vertexInputs,index,nil,0,data);
    [data release];
}
- (void)setFragmentBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    if (_ended || index>=RenderBufferSlots || !validRenderBuffer(buffer,offset,_command.device)) {
        metalRaise(@"Metal fragment buffer requires a valid active encoder binding");
        return;
    }
    if (index==0) {
        [_fragmentBytes release];
        _fragmentBytes=nil;
    }
    setRenderBufferSlot(&_fragmentInputs,index,buffer,offset,nil);
}
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)length atIndex:(NSUInteger)index {
    if (_ended || index>=RenderBufferSlots || length>RenderInlineLimit || (length && !bytes)) {
        metalRaise(@"Metal fragment bytes require a valid active encoder binding");
        return;
    }
    NSData *data=length?[[NSData alloc] initWithBytes:bytes length:length]:nil;
    if (index==0) {
        if (_fragmentInputs) setRenderSlot(&_fragmentInputs,0,nil);
        [_fragmentBytes release];
        _fragmentBytes=data;
    } else {
        setRenderBufferSlot(&_fragmentInputs,index,nil,0,data);
        [data release];
    }
}
- (void)mineSetRenderTexture:(MTLTexture *)texture atIndex:(NSUInteger)index slots:(NSMutableDictionary **)slots {
    if (_ended || index>=RenderTextureSlots ||
        (texture && (![texture isKindOfClass:MTLTexture.class] || texture.device!=_command.device))) {
        metalRaise(@"Metal render texture requires an active same-device binding");
        return;
    }
    char diagnostic[512];
    int status=[texture minePrepareSurfaceContents:diagnostic capacity:sizeof(diagnostic)];
    if(status){[_command mineSetError:diagnostic status:status];return;}
    setRenderSlot(slots,index,texture);
}
- (void)mineSetRenderSampler:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index slots:(NSMutableDictionary **)slots {
    if (_ended || index>=RenderSamplerSlots ||
        (sampler && (![sampler isKindOfClass:MineMTLRenderSampler.class] || sampler.device!=_command.device))) {
        metalRaise(@"Metal render sampler requires an active same-device binding");
        return;
    }
    setRenderSlot(slots,index,sampler);
}
- (void)setVertexTexture:(MTLTexture *)texture atIndex:(NSUInteger)index {
    [self mineSetRenderTexture:texture atIndex:index slots:&_vertexTextures];
}
- (void)setFragmentTexture:(MTLTexture *)texture atIndex:(NSUInteger)index {
    [self mineSetRenderTexture:texture atIndex:index slots:&_fragmentTextures];
}
- (void)setVertexSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index {
    [self mineSetRenderSampler:sampler atIndex:index slots:&_vertexSamplers];
}
- (void)setFragmentSamplerState:(id<MTLSamplerState>)sampler atIndex:(NSUInteger)index {
    [self mineSetRenderSampler:sampler atIndex:index slots:&_fragmentSamplers];
}
- (void)setVertexBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range {
    if(range.location>RenderBufferSlots||range.length>RenderBufferSlots-range.location||
       (range.length&&(!buffers||!offsets))){metalRaise(@"Invalid Metal vertex buffer range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setVertexBuffer:buffers[i] offset:offsets[i] atIndex:range.location+i];
}
- (void)setFragmentBuffers:(MTLBuffer *const *)buffers offsets:(const NSUInteger *)offsets withRange:(NSRange)range {
    if(range.location>RenderBufferSlots||range.length>RenderBufferSlots-range.location||
       (range.length&&(!buffers||!offsets))){metalRaise(@"Invalid Metal fragment buffer range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setFragmentBuffer:buffers[i] offset:offsets[i] atIndex:range.location+i];
}
- (void)setFragmentTextures:(MTLTexture *const *)textures withRange:(NSRange)range {
    if(range.location>RenderTextureSlots||range.length>RenderTextureSlots-range.location||
       (range.length&&!textures)){metalRaise(@"Invalid Metal fragment texture range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setFragmentTexture:textures[i] atIndex:range.location+i];
}
- (void)setVertexTextures:(MTLTexture *const *)textures withRange:(NSRange)range {
    if(range.location>RenderTextureSlots||range.length>RenderTextureSlots-range.location||
       (range.length&&!textures)){metalRaise(@"Invalid Metal vertex texture range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setVertexTexture:textures[i] atIndex:range.location+i];
}
- (void)setFragmentSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range {
    if(range.location>RenderSamplerSlots||range.length>RenderSamplerSlots-range.location||
       (range.length&&!samplers)){metalRaise(@"Invalid Metal fragment sampler range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setFragmentSamplerState:samplers[i] atIndex:range.location+i];
}
- (void)setVertexSamplerStates:(id<MTLSamplerState> const *)samplers withRange:(NSRange)range {
    if(range.location>RenderSamplerSlots||range.length>RenderSamplerSlots-range.location||
       (range.length&&!samplers)){metalRaise(@"Invalid Metal vertex sampler range");return;}
    for(NSUInteger i=0;i<range.length;++i)[self setVertexSamplerState:samplers[i] atIndex:range.location+i];
}
- (BOOL)mineHasRenderResources {
    return _pipeline->_vertexStreams || _vertexInputs.count || _fragmentInputs.count ||
           _vertexTextures.count || _vertexSamplers.count ||
           _fragmentTextures.count || _fragmentSamplers.count;
}
- (void)mineDrawWithResources:(MTLBuffer *)vertices offset:(NSUInteger)offset draw:(mine_metal_render_draw *)draw {
    mine_metal_render_binding bindings[MINE_METAL_RENDER_BINDING_LIMIT];
    size_t total=0;
    uint32_t streams=_pipeline->_vertexStreams;
    if (_vertex && streams && ![_vertexInputs objectForKey:@0]) {
        uint32_t kind=(streams&1)?MINE_METAL_RENDER_VERTEX_STREAM:MINE_METAL_RENDER_VERTEX_CONSTANT;
        bindings[total++]=renderConstant(kind,0,_vertex,_vertexOffset,nil);
    }
    for (NSNumber *key in _vertexInputs) {
        uint32_t index=key.unsignedIntValue;
        MineRenderBufferBinding *value=[_vertexInputs objectForKey:key];
        uint32_t kind=(streams&(1u<<index))?MINE_METAL_RENDER_VERTEX_STREAM:MINE_METAL_RENDER_VERTEX_CONSTANT;
        bindings[total++]=renderConstant(kind,index,value->buffer,value->offset,value->bytes);
    }
    if (_fragmentBytes)
        bindings[total++]=renderConstant(MINE_METAL_RENDER_FRAGMENT_CONSTANT,0,nil,0,_fragmentBytes);
    for (NSNumber *key in _fragmentInputs) {
        MineRenderBufferBinding *value=[_fragmentInputs objectForKey:key];
        bindings[total++]=renderConstant(MINE_METAL_RENDER_FRAGMENT_CONSTANT,key.unsignedIntValue,
                                         value->buffer,value->offset,value->bytes);
    }
    for (unsigned stage=0;stage<2;++stage) {
        NSMutableDictionary *textures=stage?_fragmentTextures:_vertexTextures;
        NSMutableDictionary *samplers=stage?_fragmentSamplers:_vertexSamplers;
        uint32_t textureKind=stage?MINE_METAL_RENDER_FRAGMENT_TEXTURE:MINE_METAL_RENDER_VERTEX_TEXTURE;
        uint32_t samplerKind=stage?MINE_METAL_RENDER_FRAGMENT_SAMPLER:MINE_METAL_RENDER_VERTEX_SAMPLER;
        for (NSNumber *key in textures) {
            MTLTexture *value=[textures objectForKey:key];
            bindings[total++]=(mine_metal_render_binding){textureKind,key.unsignedIntValue,value->_handle,0,NULL,0};
        }
        for (NSNumber *key in samplers) {
            MineMTLRenderSampler *value=[samplers objectForKey:key];
            bindings[total++]=(mine_metal_render_binding){samplerKind,key.unsignedIntValue,value->handle,0,NULL,0};
        }
    }
    char text[1024];
    int status=mine_host_metal_encoder_draw_state(_command->_handle,_pipeline->_handle,vertices?vertices->_handle:0,
                                                     offset,draw,bindings,total,text,sizeof(text));
    if (status) [_command mineSetError:text status:status];
}
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)vertexStart vertexCount:(NSUInteger)vertexCount {
    [self drawPrimitives:primitiveType vertexStart:vertexStart vertexCount:vertexCount instanceCount:1 baseInstance:0];
}
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)first vertexCount:(NSUInteger)count instanceCount:(NSUInteger)instances {
    [self drawPrimitives:primitiveType vertexStart:first vertexCount:count instanceCount:instances baseInstance:0];
}
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType vertexStart:(NSUInteger)first vertexCount:(NSUInteger)count instanceCount:(NSUInteger)instances baseInstance:(NSUInteger)baseInstance {
    [self mineDraw:primitiveType first:first count:count instances:instances baseVertex:0 baseInstance:baseInstance indexBuffer:nil offset:0 type:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset {
    [self drawIndexedPrimitives:primitiveType indexCount:count indexType:type indexBuffer:buffer indexBufferOffset:offset instanceCount:1 baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)instances {
    [self drawIndexedPrimitives:primitiveType indexCount:count indexType:type indexBuffer:buffer indexBufferOffset:offset instanceCount:instances baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)primitiveType indexCount:(NSUInteger)count indexType:(MTLIndexType)type indexBuffer:(MTLBuffer *)buffer indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)instances baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance {
    if(![buffer isKindOfClass:MTLBuffer.class]||buffer.device!=_command.device||type>MTLIndexTypeUInt32){
        metalRaise(@"Metal indexed draw requires a valid same-device index buffer");return;
    }
    [self mineDraw:primitiveType first:0 count:count instances:instances baseVertex:baseVertex baseInstance:baseInstance indexBuffer:buffer offset:offset type:type];
}
- (void)mineDraw:(MTLPrimitiveType)primitiveType first:(NSUInteger)first count:(NSUInteger)count instances:(NSUInteger)instances baseVertex:(NSInteger)baseVertex baseInstance:(NSUInteger)baseInstance indexBuffer:(MTLBuffer *)indexBuffer offset:(NSUInteger)indexOffset type:(MTLIndexType)type {
    if (_ended || primitiveType>MTLPrimitiveTypeTriangleStrip || !_pipeline ||
        first>UINT32_MAX||count>UINT32_MAX||instances>UINT32_MAX||baseVertex<INT32_MIN||baseVertex>INT32_MAX||baseInstance>UINT32_MAX ||
        (!_pipeline->_perDrawRaster && (_depthState||_cullMode))) {
        metalRaise(@"Metal draw requires an active pipeline and valid primitive and vertex range");
        return;
    }
    if(!count||!instances)return;
    MTLBuffer *vertices=_pipeline->_vertexStreams?nil:_vertex;
    NSUInteger offset=vertices?_vertexOffset:0;
    if (vertices) [vertices mineSyncExternalBytes];
    if (indexBuffer) [indexBuffer mineSyncExternalBytes];
    if (!vertices||primitiveType!=MTLPrimitiveTypeTriangle||[self mineHasRenderResources] || _pipeline->_perDrawRaster || _viewport.width || _hasScissor || indexBuffer || instances!=1 || baseInstance ||
        _depthClipMode || _triangleFillMode || _depthBias || _depthBiasSlope || _depthBiasClamp ||
        _blendColor[0] || _blendColor[1] || _blendColor[2] || _blendColor[3]) {
        mine_metal_render_draw draw={.struct_size=sizeof(draw),.first=(uint32_t)first,.count=(uint32_t)count,
            .instances=(uint32_t)instances,.first_instance=(uint32_t)baseInstance,.index_type=(uint32_t)type,.base_vertex=(int32_t)baseVertex,
            .indices=indexBuffer?indexBuffer->_handle:0,.index_offset=indexOffset,
            .viewport={_viewport.originX,_viewport.originY,_viewport.width,_viewport.height,_viewport.znear,_viewport.zfar},
            .scissor={_scissor.x,_scissor.y,_scissor.width,_scissor.height},.has_scissor=_hasScissor,.cull_mode=(uint32_t)_cullMode,
            .clockwise=_winding==MTLWindingClockwise,.depth_compare=_depthState?(uint32_t)_depthState->comparison:7,
            .depth_write=_depthState&&_depthState->writesDepth,
            .triangle_strip=(const uint32_t[]){MINE_GFX_PRIMITIVE_POINT,MINE_GFX_PRIMITIVE_LINE,MINE_GFX_PRIMITIVE_LINE_STRIP,
                MINE_GFX_PRIMITIVE_TRIANGLE,MINE_GFX_PRIMITIVE_TRIANGLE_STRIP}[primitiveType],
            .depth_clip_mode=(uint32_t)_depthClipMode,.triangle_fill_mode=(uint32_t)_triangleFillMode,
            .depth_bias=_depthBias,.depth_bias_slope=_depthBiasSlope,.depth_bias_clamp=_depthBiasClamp,
            .blend_color={_blendColor[0],_blendColor[1],_blendColor[2],_blendColor[3]}};
        [self mineDrawWithResources:vertices offset:offset draw:&draw];
    } else {
        char text[1024];
        int status=mine_metal_encoder_draw(_command->_handle,_pipeline->_handle,vertices->_handle,offset,
            _fragmentBytes.bytes,_fragmentBytes.length,(uint32_t)first,(uint32_t)count,text,sizeof(text));
        if (status) [_command mineSetError:text status:status];
    }
    _first=first;
    _count=count;
}
- (void)drawPrimitives:(MTLPrimitiveType)primitiveType indirectBuffer:(MTLBuffer *)buffer indirectBufferOffset:(NSUInteger)offset {
    if (_ended || primitiveType!=MTLPrimitiveTypeTriangle || !_pipeline || !_vertex || [self mineHasRenderResources] ||
        ![buffer isKindOfClass:MTLBuffer.class] || buffer.device!=_command.device ||
        offset%4 || offset>buffer.length || sizeof(MTLDrawPrimitivesIndirectArguments)>buffer.length-offset) {
        metalRaise(@"Metal indirect draw requires an active triangle pass and valid same-device argument record");
        return;
    }
    char text[1024];
    int status=mine_host_metal_encoder_draw_indirect(_command->_handle,_pipeline->_handle,_vertex->_handle,_vertexOffset,
        buffer->_handle,offset,_fragmentBytes.bytes,_fragmentBytes.length,text,sizeof(text));
    if (status) [_command mineSetError:text status:status];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)buffer withRange:(NSRange)range {
    if (_ended || ![(id)buffer isKindOfClass:MineMTLIndirectCommandBuffer.class] || buffer.device != _command.device ||
        range.location > buffer.size || range.length > buffer.size - range.location) {
        metalRaise(@"Metal indirect commands require an active encoder, valid range, and same-device buffer");
        return;
    }
    MineMTLIndirectCommandBuffer *icb = (MineMTLIndirectCommandBuffer *)buffer;
    if (icb->computeIndexes) {
        metalRaise(@"Metal indirect compute commands require a compute encoder");
        return;
    }
    if (icb->descriptor.inheritPipelineState && !_pipeline.supportIndirectCommandBuffers) {
        metalRaise(@"The inherited pipeline must support Metal indirect commands");
        return;
    }
    MTLRenderPipelineState *savedPipeline = _pipeline;
    MTLBuffer *savedVertex = _vertex;
    NSUInteger savedOffset = _vertexOffset;
    NSData *savedFragmentBytes = _fragmentBytes;
    NSMutableDictionary *savedVertexInputs = _vertexInputs, *savedFragmentInputs = _fragmentInputs;
    @try {
        for (NSUInteger i = 0; i < range.length; i++) {
            MineMTLIndirectRenderCommand *entry;
            @synchronized(icb) {
                entry = [[icb->commands objectForKey:@(range.location+i)] retain];
            }
            if (!entry) continue;
            @try {
                @synchronized(entry) {
                    if (!entry->encoded) continue;
                    if (!icb->descriptor.inheritPipelineState) _pipeline = entry->pipeline;
                    if (!_pipeline.supportIndirectCommandBuffers) {
                        metalRaise(@"Each Metal indirect draw requires a pipeline that supports it");
                        return;
                    }
                    if (!icb->descriptor.inheritBuffers) {
                        MineRenderBufferBinding *slotZero = [entry->vertexBuffers objectForKey:@0];
                        _vertex = slotZero ? slotZero->buffer : nil;
                        _vertexOffset = slotZero ? slotZero->offset : 0;
                        _vertexInputs = entry->vertexBuffers;
                        _fragmentBytes = nil;
                        _fragmentInputs = entry->fragmentBuffers;
                    }
                    [self mineDraw:entry->primitive first:entry->first count:entry->count instances:entry->instances
                        baseVertex:entry->baseVertex baseInstance:entry->baseInstance indexBuffer:entry->indexBuffer
                        offset:entry->indexOffset type:entry->indexType];
                }
            } @finally { [entry release]; }
        }
    } @finally {
        _pipeline = savedPipeline;
        _vertex = savedVertex;
        _vertexOffset = savedOffset;
        _fragmentBytes = savedFragmentBytes;
        _vertexInputs = savedVertexInputs;
        _fragmentInputs = savedFragmentInputs;
    }
}
- (void)updateFence:(id<MTLFence>)fence afterStages:(MTLRenderStages)stages {
    encodeRenderPassFence(_command,_ended,fence,stages,YES);
}
- (void)waitForFence:(id<MTLFence>)fence beforeStages:(MTLRenderStages)stages {
    encodeRenderPassFence(_command,_ended,fence,stages,NO);
}
- (void)endEncoding {
    if (_ended) {
        metalRaise(@"Metal encoder already ended");
        return;
    }
    _ended=YES;
    _command->_encoderActive=NO;
}
- (void)dealloc {
    [_command release];
    [_pipeline release];
    [_vertex release];
    [_fragmentBytes release];
    [_vertexInputs release];
    [_fragmentInputs release];
    [_vertexTextures release];
    [_vertexSamplers release];
    [_fragmentTextures release];
    [_fragmentSamplers release];
    [_depthState release];
    [_label release];
    [super dealloc];
}
@end

static BOOL renderVertexLayout(MTLRenderPipelineDescriptor *descriptor,mine_metal_render_options *options,
                               mine_metal_vertex_attribute *attributes,uint32_t *streams) {
    *streams=0;
    MTLVertexDescriptor *vertexDescriptor=descriptor.vertexDescriptor;
    if (!vertexDescriptor) {
        if ((descriptor.vertexStride==0)!=(descriptor.attributeComponents==0) || descriptor.vertexStride>UINT32_MAX ||
            descriptor.attributeComponents>UINT32_MAX || descriptor.attributeLocation>UINT32_MAX ||
            descriptor.attributeOffset>UINT32_MAX) return NO;
        options->vertex_stride=(uint32_t)descriptor.vertexStride;
        options->attribute_count=descriptor.attributeComponents?1:0;
        attributes[0]=(mine_metal_vertex_attribute){(uint32_t)descriptor.attributeLocation,
            (uint32_t)descriptor.attributeComponents,(uint32_t)descriptor.attributeOffset,0};
        return YES;
    }
    if (descriptor.vertexStride || descriptor.attributeComponents || ![vertexDescriptor isKindOfClass:MTLVertexDescriptor.class])
        return NO;
    for (NSUInteger index=0; index<vertexDescriptor.attributes.count; ++index) {
        MTLVertexAttributeDescriptor *attribute=vertexDescriptor.attributes[index];
        if (attribute.format==MTLVertexFormatInvalid) continue;
        uint32_t components,encoding=0;
        if(attribute.format>=MTLVertexFormatFloat&&attribute.format<=MTLVertexFormatFloat4)
            components=(uint32_t)(attribute.format-MTLVertexFormatFloat+1);
        else if(attribute.format==MTLVertexFormatUCharNormalized ||
                (attribute.format>=MTLVertexFormatUChar2Normalized&&attribute.format<=MTLVertexFormatUChar4Normalized)) {
            components=attribute.format==MTLVertexFormatUCharNormalized?1:(uint32_t)(attribute.format-MTLVertexFormatUChar2Normalized+2);
            encoding=MINE_GFX_VERTEX_UNORM8;
        } else return NO;
        if (attribute.bufferIndex>=RenderBufferSlots || attribute.offset>UINT32_MAX ||
            options->attribute_count>=RenderBufferSlots) return NO;
        MTLVertexBufferLayoutDescriptor *layout=vertexDescriptor.layouts[attribute.bufferIndex];
        if (!layout.stride || layout.stride>UINT16_MAX || layout.stepRate!=1 ||
            (layout.stepFunction!=MTLVertexStepFunctionPerVertex && layout.stepFunction!=MTLVertexStepFunctionPerInstance))
            return NO;
        *streams|=1u<<attribute.bufferIndex;
        encoding|=(uint32_t)attribute.bufferIndex<<MINE_GFX_VERTEX_BINDING_SHIFT;
        encoding|=(uint32_t)layout.stride<<MINE_GFX_VERTEX_STRIDE_SHIFT;
        if (layout.stepFunction==MTLVertexStepFunctionPerInstance) encoding|=MINE_GFX_VERTEX_PER_INSTANCE;
        attributes[options->attribute_count++]=(mine_metal_vertex_attribute){(uint32_t)index,
            components,(uint32_t)attribute.offset,encoding};
    }
    return YES;
}

static BOOL validRenderSamplerAddress(NSUInteger value) {
    return value==MTLSamplerAddressModeClampToEdge || value==MTLSamplerAddressModeRepeat ||
           value==MTLSamplerAddressModeMirrorRepeat || value==MTLSamplerAddressModeClampToZero;
}

@interface MTLArrayType ()
- (instancetype)initWithMember:(const mine_shader_member *)member;
@end
@interface MTLStructMember ()
- (instancetype)initWithMember:(const mine_shader_member *)member;
@end
@interface MTLStructType ()
- (instancetype)initWithMembers:(const mine_shader_member *)members count:(NSUInteger)count;
@end
@interface MTLArgument ()
- (instancetype)initWithArgument:(const mine_shader_argument *)argument members:(const mine_shader_member *)members;
@end
@interface MTLRenderPipelineReflection ()
- (instancetype)initWithVertex:(NSArray *)vertex fragment:(NSArray *)fragment;
@end

@implementation MTLType
- (MTLDataType)dataType { return MTLDataTypeNone; }
@end
@implementation MTLArrayType
@synthesize arrayLength=_arrayLength, stride=_stride, elementType=_elementType;
- (instancetype)initWithMember:(const mine_shader_member *)member {
    if ((self=[super init])) {
        _arrayLength=member->array_length;
        _stride=member->array_stride;
        _elementType=member->data_type;
    }
    return self;
}
- (MTLDataType)dataType { return MTLDataTypeArray; }
@end
@implementation MTLStructMember {
    MTLArrayType *_arrayType;
}
@synthesize name=_name, offset=_offset, dataType=_dataType;
- (instancetype)initWithMember:(const mine_shader_member *)member {
    if ((self=[super init])) {
        _name=[[NSString alloc] initWithUTF8String:member->name];
        _offset=member->offset;
        _dataType=member->array_length?MTLDataTypeArray:member->data_type;
        if (member->array_length) _arrayType=[[MTLArrayType alloc] initWithMember:member];
    }
    return self;
}
- (MTLArrayType *)arrayType { return _arrayType; }
- (void)dealloc { [_name release]; [_arrayType release]; [super dealloc]; }
@end
@implementation MTLStructType
@synthesize members=_members;
- (instancetype)initWithMembers:(const mine_shader_member *)members count:(NSUInteger)count {
    if ((self=[super init])) {
        NSMutableArray *list=[[NSMutableArray alloc] initWithCapacity:count];
        for (NSUInteger i=0;i<count;i++) {
            MTLStructMember *member=[[MTLStructMember alloc] initWithMember:&members[i]];
            [list addObject:member];
            [member release];
        }
        _members=[list copy];
        [list release];
    }
    return self;
}
- (MTLDataType)dataType { return MTLDataTypeStruct; }
- (MTLStructMember *)memberByName:(NSString *)name {
    for (MTLStructMember *member in _members)
        if ([member.name isEqualToString:name]) return member;
    return nil;
}
- (void)dealloc { [_members release]; [super dealloc]; }
@end
@implementation MTLArgument
@synthesize name=_name, type=_type, index=_index, active=_active, access=_access, bufferAlignment=_bufferAlignment,
            bufferDataSize=_bufferDataSize, bufferDataType=_bufferDataType, bufferStructType=_bufferStructType,
            textureType=_textureType, textureDataType=_textureDataType;
- (instancetype)initWithArgument:(const mine_shader_argument *)argument members:(const mine_shader_member *)members {
    if ((self=[super init])) {
        _name=[[NSString alloc] initWithUTF8String:argument->name];
        _index=argument->index;
        _active=argument->active!=0;
        _access=MTLArgumentAccessReadOnly;
        switch (argument->kind) {
        case MINE_MSL_THREADGROUP_MEMORY:
            _type=MTLArgumentTypeThreadgroupMemory;
            _access=MTLArgumentAccessReadWrite;
            _threadgroupMemoryAlignment=argument->alignment;
            _threadgroupMemoryDataSize=argument->byte_size;
            break;
        case MINE_MSL_BUFFER:
        case MINE_MSL_WRITE_ONLY_BUFFER:
        case MINE_MSL_READ_WRITE_BUFFER:
            if (argument->kind==MINE_MSL_WRITE_ONLY_BUFFER) _access=MTLArgumentAccessWriteOnly;
            if (argument->kind==MINE_MSL_READ_WRITE_BUFFER) _access=MTLArgumentAccessReadWrite;
            _type=MTLArgumentTypeBuffer;
            _bufferAlignment=argument->alignment;
            _bufferDataSize=argument->byte_size;
            _bufferDataType=argument->data_type;
            if (members) _bufferStructType=[[MTLStructType alloc] initWithMembers:members count:argument->member_count];
            break;
        case MINE_MSL_SAMPLED_IMAGE_2D:
        case MINE_MSL_SAMPLED_IMAGE_2D_ARRAY:
        case MINE_MSL_SAMPLED_IMAGE_CUBE:
        case MINE_MSL_SAMPLED_IMAGE_3D:
        case MINE_MSL_WRITE_ONLY_IMAGE_2D:
            _type=MTLArgumentTypeTexture;
            switch(argument->kind) {
                case MINE_MSL_SAMPLED_IMAGE_2D_ARRAY: _textureType=MTLTextureType2DArray; break;
                case MINE_MSL_SAMPLED_IMAGE_CUBE: _textureType=MTLTextureTypeCube; break;
                case MINE_MSL_SAMPLED_IMAGE_3D: _textureType=MTLTextureType3D; break;
                default: _textureType=MTLTextureType2D; break;
            }
            _textureDataType=argument->data_type;
            if (argument->kind==MINE_MSL_WRITE_ONLY_IMAGE_2D) _access=MTLArgumentAccessWriteOnly;
            break;
        case MINE_MSL_SAMPLER:
            _type=MTLArgumentTypeSampler;
            break;
        }
    }
    return self;
}
- (BOOL)isUsed { return self.isActive; }
- (BOOL)isArgument { return YES; }
- (NSUInteger)arrayLength { return 1; }
- (BOOL)isDepthTexture { return NO; }
- (void)dealloc { [_name release]; [_bufferStructType release]; [super dealloc]; }
@end
@implementation MTLRenderPipelineReflection
@synthesize vertexArguments=_vertexArguments, fragmentArguments=_fragmentArguments;
- (instancetype)initWithVertex:(NSArray *)vertex fragment:(NSArray *)fragment {
    if ((self=[super init])) {
        _vertexArguments=[vertex copy];
        _fragmentArguments=[fragment copy];
    }
    return self;
}
- (void)dealloc { [_vertexArguments release]; [_fragmentArguments release]; [super dealloc]; }
@end

static NSArray *pipelineStageArguments(mine_metal_handle pipeline,uint32_t stage,BOOL includeMembers,NSError **error) {
    size_t count=0;
    char message[512];
    int status=mine_host_metal_render_pipeline_reflection(pipeline,stage,0,&count,NULL,NULL,0,message,sizeof(message));
    if (status) { libraryError(error,status,message); return nil; }
    NSMutableArray *arguments=[NSMutableArray arrayWithCapacity:count];
    for (size_t i=0;i<count;i++) {
        mine_shader_argument info;
        size_t memberCount=0;
        status=mine_host_metal_render_pipeline_reflection(pipeline,stage,i,&memberCount,&info,NULL,0,message,sizeof(message));
        if (status) { libraryError(error,status,message); return nil; }
        mine_shader_member *members=NULL;
        if (includeMembers && memberCount) {
            members=calloc(memberCount,sizeof(*members));
            if (!members) { libraryError(error,MINE_METAL_INTERNAL,"cannot allocate Metal buffer reflection"); return nil; }
            status=mine_host_metal_render_pipeline_reflection(pipeline,stage,i,&memberCount,&info,members,memberCount,
                                                               message,sizeof(message));
        }
        if (status) { free(members); libraryError(error,status,message); return nil; }
        MTLArgument *argument=[[MTLArgument alloc] initWithArgument:&info members:members];
        free(members);
        [arguments addObject:argument];
        [argument release];
    }
    return arguments;
}

#include "BinaryArchive.inc"

@implementation MineMTLDevice (MineGraphicsDeviceMethods)
- (id<MTLDepthStencilState>)newDepthStencilStateWithDescriptor:(MTLDepthStencilDescriptor *)descriptor {
    if(![descriptor isKindOfClass:MTLDepthStencilDescriptor.class]||descriptor.depthCompareFunction>7)return nil;
    return [[MineMTLDepthStencilState alloc] initWithDevice:self descriptor:descriptor];
}
- (MTLRenderPipelineState *)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor error:(NSError **)error {
    return [self mineNewRenderPipelineWithDescriptor:descriptor capture:nil options:MTLPipelineOptionNone error:error];
}
- (MTLRenderPipelineState *)mineNewRenderPipelineWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    capture:(MineMTLBinaryArchive *)capture options:(MTLPipelineOption)pipelineOptions error:(NSError **)error {
    if(error)*error=nil;
    if (![descriptor isKindOfClass:MTLRenderPipelineDescriptor.class]) {
        libraryError(error,MINE_METAL_INVALID,"invalid Metal render pipeline descriptor");
        return nil;
    }
    MineMTLFunction *vertex=(MineMTLFunction *)descriptor.vertexFunction;
    MineMTLFunction *fragment=(MineMTLFunction *)descriptor.fragmentFunction;
    BOOL discard=descriptor&&!descriptor.isRasterizationEnabled;
    if(![vertex isKindOfClass:MineMTLFunction.class]||((fragment||!discard)&&![fragment isKindOfClass:MineMTLFunction.class])){
        libraryError(error,MINE_METAL_INVALID,"Mine Metal: render descriptor requires a vertex function and a fragment function for rasterization");return nil;
    }
    if (vertex.device!=self || (fragment && fragment.device!=self)) {
        libraryError(error,MINE_METAL_INVALID,"Render functions must belong to the pipeline device");return nil;
    }
    if(descriptor.linkedFunctions.functions.count||descriptor.linkedFunctions.binaryFunctions.count||descriptor.linkedFunctions.privateFunctions.count){libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal linked render functions are not yet lowered");return nil;}
    MTLRenderPipelineColorAttachmentDescriptor *color=[descriptor.colorAttachments objectAtIndexedSubscript:0];
    MTLPixelFormat depth=descriptor.depthAttachmentPixelFormat ?: descriptor.stencilAttachmentPixelFormat;
    if(descriptor.inputPrimitiveTopology>MTLPrimitiveTopologyClassTriangle) {
        libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal pipeline primitive topology is unsupported");return nil;
    }
    if(![self supportsTextureSampleCount:descriptor.rasterSampleCount] ||
       (depth&&(depth>UINT32_MAX||!mine_host_metal_depth_format_supported(_handle,(uint32_t)depth))) ||
       (descriptor.stencilAttachmentPixelFormat && (descriptor.stencilAttachmentPixelFormat!=depth||depth==MTLPixelFormatDepth32Float))){
        libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal pipeline sample count or depth/stencil format is unsupported");return nil;
    }
    BOOL hasColor=color.pixelFormat!=MTLPixelFormatInvalid;
    if(hasColor && ((!isFloatPlaneFormat(color.pixelFormat) && color.pixelFormat!=MTLPixelFormatR8Unorm && color.pixelFormat!=MTLPixelFormatRG8Unorm && color.pixelFormat!=MTLPixelFormatRGBA8Unorm && color.pixelFormat!=MTLPixelFormatBGRA8Unorm && color.pixelFormat!=MTLPixelFormatRGBA16Float) || color.writeMask>MTLColorWriteMaskAll)){
        char message[160];
        snprintf(message,sizeof(message),"Mine Metal color attachment format %lu or write mask 0x%lx is unsupported",
                 color.pixelFormat,color.writeMask);
        libraryError(error,MINE_METAL_UNSUPPORTED,message);return nil;
    }
    uint32_t blend=MINE_GFX_BLEND_CONFIGURED | (uint32_t)color.writeMask;
    if(hasColor && color.isBlendingEnabled) {
        if(color.rgbBlendOperation>MTLBlendOperationMax || color.alphaBlendOperation>MTLBlendOperationMax ||
           color.sourceRGBBlendFactor>MTLBlendFactorOneMinusBlendAlpha || color.destinationRGBBlendFactor>MTLBlendFactorOneMinusBlendAlpha ||
           color.sourceAlphaBlendFactor>MTLBlendFactorOneMinusBlendAlpha || color.destinationAlphaBlendFactor>MTLBlendFactorOneMinusBlendAlpha) {
            libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal blend factor or operation is unsupported");return nil;
        }
        blend|=MINE_GFX_BLEND_ENABLED | (uint32_t)color.sourceRGBBlendFactor<<4 |
            (uint32_t)color.destinationRGBBlendFactor<<8 | (uint32_t)color.sourceAlphaBlendFactor<<12 |
            (uint32_t)color.destinationAlphaBlendFactor<<16 | (uint32_t)color.rgbBlendOperation<<20 |
            (uint32_t)color.alphaBlendOperation<<23;
    }
    for(NSUInteger i=1;i<8;i++)if([descriptor.colorAttachments objectAtIndexedSubscript:i].pixelFormat!=MTLPixelFormatInvalid){
      libraryError(error,MINE_METAL_UNSUPPORTED,"Mine Metal current graphics slice supports one color attachment");return nil;
    }
    BOOL perDrawRaster=descriptor.vertexDescriptor && !descriptor.depthTestEnabled && !descriptor.depthWriteEnabled;
    uint32_t raster=(uint32_t)depth<<MINE_GFX_DEPTH_FORMAT_SHIFT;
    raster|=(uint32_t)descriptor.inputPrimitiveTopology<<MINE_GFX_TOPOLOGY_CLASS_SHIFT;
    if(descriptor.rasterSampleCount>1)raster|=(uint32_t)descriptor.rasterSampleCount<<MINE_GFX_SAMPLE_COUNT_SHIFT;
    if(!hasColor)raster|=MINE_GFX_RENDER_NO_COLOR;
    if(discard)raster|=MINE_GFX_RASTER_DISCARD;
    if(perDrawRaster)raster|=MINE_GFX_DRAW_RASTER|MINE_GFX_DYNAMIC_TOPOLOGY;
    mine_metal_render_options options={sizeof(options),0,0,descriptor.depthTestEnabled,descriptor.depthWriteEnabled,
        {(uint32_t)color.pixelFormat,blend,raster}};
    mine_metal_vertex_attribute attributes[RenderBufferSlots]={0};
    uint32_t streams=0;
    if (!renderVertexLayout(descriptor,&options,attributes,&streams)) {
        libraryError(error,MINE_METAL_INVALID,"Mine Metal: invalid or unsupported vertex layout");
        return nil;
    }
    mine_metal_archive_request archive={0};
    if (!prepareArchiveRequest(self,descriptor.binaryArchives,capture,pipelineOptions,&archive,error)) return nil;
    mine_metal_handle handle=0;
    char text[2048];
    mine_metal_handle linkedVertex=0,linkedFragment=0;
    if (!linkPipelineStage(vertex,descriptor.vertexPreloadedLibraries,&linkedVertex,error)) return nil;
    if (!linkPipelineStage(fragment,descriptor.fragmentPreloadedLibraries,&linkedFragment,error)) {
        releaseHandle(linkedVertex);
        return nil;
    }
    const mine_metal_handle vertexHandle=linkedVertex ?: vertex->_handle;
    const mine_metal_handle fragmentHandle=linkedFragment ?: (fragment ? fragment->_handle : 0);
    int status=archive.flags||archive.count ?
        mine_host_metal_render_pipeline_archive(vertexHandle,fragmentHandle,&options,attributes,&handle,text,sizeof(text),&archive) :
        mine_metal_render_pipeline_create(vertexHandle,fragmentHandle,&options,attributes,&handle,text,sizeof(text));
    releaseHandle(linkedVertex);
    releaseHandle(linkedFragment);
    if (status) {
        pipelineArchiveStatus(error,status,text);
        return nil;
    }
    MTLRenderPipelineState *pipeline=[[MTLRenderPipelineState alloc] initWithHandle:handle device:self];
    if (pipeline) {
        pipeline->_vertexStreams=streams;pipeline->_perDrawRaster=perDrawRaster;pipeline->_label=[descriptor.label copy];
        pipeline->_supportIndirectCommandBuffers=descriptor.supportIndirectCommandBuffers;
    }
    else releaseHandle(handle);
    return pipeline;
}
- (MTLRenderPipelineState *)newRenderPipelineStateWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedRenderPipelineReflection *)reflection error:(NSError **)error {
    if (reflection) *reflection=nil;
    const MTLPipelineOption reflectionOptions=options&(MTLPipelineOptionArgumentInfo|MTLPipelineOptionBufferTypeInfo);
    if (options&~(reflectionOptions|MTLPipelineOptionFailOnBinaryArchiveMiss)) {
        libraryError(error,MINE_METAL_UNSUPPORTED,"unsupported Metal render pipeline option");
        return nil;
    }
    MTLRenderPipelineState *pipeline=[self mineNewRenderPipelineWithDescriptor:descriptor capture:nil options:options error:error];
    if (pipeline && reflection && reflectionOptions) {
        BOOL members=(options&MTLPipelineOptionBufferTypeInfo)!=0;
        NSArray *vertex=pipelineStageArguments(pipeline->_handle,MINE_MSL_VERTEX,members,error);
        NSArray *fragment=vertex?pipelineStageArguments(pipeline->_handle,MINE_MSL_FRAGMENT,members,error):nil;
        if (!fragment) { [pipeline release]; return nil; }
        *reflection=[[[MTLRenderPipelineReflection alloc] initWithVertex:vertex fragment:fragment] autorelease];
    }
    return pipeline;
}
- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)descriptor {
    if (![descriptor isKindOfClass:MTLSamplerDescriptor.class] || !descriptor.normalizedCoordinates ||
        descriptor.mipFilter>MTLSamplerMipFilterLinear || descriptor.compareFunction!=0 ||
        descriptor.minFilter>MTLSamplerMinMagFilterLinear || descriptor.magFilter>MTLSamplerMinMagFilterLinear ||
        descriptor.maxAnisotropy<1 || descriptor.maxAnisotropy>16 ||
        !validRenderSamplerAddress(descriptor.sAddressMode) || !validRenderSamplerAddress(descriptor.tAddressMode) ||
        !validRenderSamplerAddress(descriptor.rAddressMode)) return nil;
    mine_metal_render_sampler_options options={sizeof(options),(uint32_t)descriptor.minFilter,(uint32_t)descriptor.magFilter,
        (uint32_t)descriptor.sAddressMode,(uint32_t)descriptor.tAddressMode,(uint32_t)descriptor.rAddressMode,
        (uint32_t)descriptor.mipFilter,(uint32_t)descriptor.maxAnisotropy};
    mine_metal_handle handle=0;
    char text[1024];
    if (mine_host_metal_render_sampler_create(_handle,&options,&handle,text,sizeof(text))) return nil;
    MineMTLRenderSampler *sampler=[[MineMTLRenderSampler alloc] initWithHandle:handle device:self label:descriptor.label];
    if (sampler) sampler->supportsArgumentBuffers=descriptor.supportArgumentBuffers;
    else releaseHandle(handle);
    return sampler;
}
- (MTLBuffer *)newBufferWithLength:(NSUInteger)length options:(NSUInteger)options {
    NSUInteger storage=0;
    if(!mineMetalDecodeOptions(options,&storage,NULL,NULL))return nil;
    BOOL deviceLocal=storage==MTLStorageModePrivate;
    uint32_t usage=MINE_GFX_VERTEX_BUFFER|MINE_GFX_CONSTANT_BUFFER|MINE_GFX_STORAGE_BUFFER|MINE_GFX_INDIRECT_BUFFER|MINE_GFX_INDEX_BUFFER;
    if(deviceLocal)usage|=MINE_GFX_PRIVATE_BUFFER;
    mine_metal_handle handle=0;char diagnostic[1024];
    if(mine_metal_buffer_create(_handle,length,usage,&handle,diagnostic,sizeof(diagnostic)))return nil;
    // Untracked remains a valid caller choice; the existing conservative
    // Native barriers/retention are kept for both hazard modes.
    return [[MTLBuffer alloc]initWithHandle:handle device:self length:length options:options];
}
- (MTLBuffer *)newBufferWithBytes:(const void *)bytes length:(NSUInteger)length options:(NSUInteger)options {
    NSUInteger storage=0;
    if (!bytes || !length || !mineMetalDecodeOptions(options,&storage,NULL,NULL) || storage==MTLStorageModePrivate) return nil;
    MTLBuffer *buffer=[self newBufferWithLength:length options:options];
    void *contents=buffer.contents;
    if (!contents) { [buffer release]; return nil; }
    memcpy(contents,bytes,length);
    if (buffer.storageMode==MTLStorageModeManaged) [buffer didModifyRange:NSMakeRange(0,length)];
    return buffer;
}
- (MTLBuffer *)newBufferWithBytesNoCopy:(void *)pointer length:(NSUInteger)length options:(MTLResourceOptions)options
                            deallocator:(void (^)(void *pointer, NSUInteger length))deallocator {
    NSUInteger storage=0;
    if (!pointer || !length || !mineMetalDecodeOptions(options,&storage,NULL,NULL) || storage==MTLStorageModePrivate) return nil;
    MTLBuffer *buffer=[self newBufferWithLength:length options:options];
    if (!buffer) return nil;
    void *contents=buffer.contents;
    if (contents) memcpy(contents,pointer,length);
    [buffer mineSetExternalBytes:pointer deallocator:deallocator];
    return buffer;
}
- (id<MTLIndirectCommandBuffer>)newIndirectCommandBufferWithDescriptor:(MTLIndirectCommandBufferDescriptor *)descriptor
    maxCommandCount:(NSUInteger)count options:(NSUInteger)options {
    if (![descriptor isKindOfClass:MTLIndirectCommandBufferDescriptor.class] || !count ||
        count > UINT32_MAX || !descriptor.commandTypes ||
        (descriptor.commandTypes & ~(renderIndirectTypes|computeIndirectTypes)) ||
        ((descriptor.commandTypes&renderIndirectTypes) && (descriptor.commandTypes&computeIndirectTypes)) ||
        (options & ~0x31u) || (options >> 4) > MTLStorageModeManaged) return nil;
    if (descriptor.commandTypes&computeIndirectTypes) {
        if ((!descriptor.inheritBuffers && descriptor.maxKernelBufferBindCount>31) ||
            descriptor.maxKernelThreadgroupMemoryBindCount>31) return nil;
    } else if (!descriptor.inheritBuffers && (descriptor.maxVertexBufferBindCount>RenderBufferSlots ||
               descriptor.maxFragmentBufferBindCount>RenderBufferSlots)) return nil;
    return [[MineMTLIndirectCommandBuffer alloc] initWithDevice:self descriptor:descriptor count:count options:options];
}
@end

@implementation MineMTLCommandQueue (MineGraphicsQueueMethods)
- (MTLCommandBuffer *)commandBuffer {return [[[MTLCommandBuffer alloc]initWithQueue:self]autorelease];}
- (MTLCommandBuffer *)commandBufferWithUnretainedReferences {return [self commandBuffer];}
@end

@implementation MineMTLDevice (MineTextureMethods)
- (BOOL)isDepth24Stencil8PixelFormatSupported {
    return mine_host_metal_depth_format_supported(_handle,MTLPixelFormatDepth24Unorm_Stencil8)!=0;
}
- (BOOL)supportsTextureSampleCount:(NSUInteger)sampleCount {
    return sampleCount<=UINT32_MAX&&mine_host_metal_sample_count_supported(_handle,(uint32_t)sampleCount);
}
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats *)stats {char d[256];return mine_host_metal_stats_get(_handle,stats,sizeof(*stats),d,sizeof(d))==0;}
- (BOOL)mineGetGraphicsInteropStats:(mine_gfx_interop_stats *)stats {char d[256];return mine_host_metal_interop_stats_get(_handle,stats,sizeof(*stats),d,sizeof(d))==0;}
static void metalTextureDescriptorError(MTLTextureDescriptor *desc) {
 fprintf(stderr,"mine: unsupported Metal texture descriptor type=%lu format=%lu dimensions=%lux%lux%lu "
         "levels=%lu slices=%lu samples=%lu storage=%lu usage=%lu options=%lu\n",
         (unsigned long)desc.textureType,(unsigned long)desc.pixelFormat,
         (unsigned long)desc.width,(unsigned long)desc.height,(unsigned long)desc.depth,
         (unsigned long)desc.mipmapLevelCount,(unsigned long)desc.arrayLength,(unsigned long)desc.sampleCount,
         (unsigned long)desc.storageMode,(unsigned long)desc.usage,(unsigned long)desc.resourceOptions);
}
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)desc {
 const BOOL validDescriptor=[desc isKindOfClass:MTLTextureDescriptor.class];
 if(!validDescriptor||!mineMetalDecodeOptions(desc.resourceOptions,NULL,NULL,NULL))return nil;
 const BOOL writableColor=(desc.usage&MTLTextureUsageShaderWrite)&&
     (desc.pixelFormat==MTLPixelFormatR8Unorm||desc.pixelFormat==MTLPixelFormatRG8Unorm||
      desc.pixelFormat==MTLPixelFormatRGBA8Unorm||desc.pixelFormat==MTLPixelFormatBGRA8Unorm||
      (desc.pixelFormat==MTLPixelFormatRGBA16Float&&(desc.usage&MTLTextureUsageRenderTarget)));
 const BOOL sampledArray=desc.textureType==MTLTextureType2DArray&&
     !(desc.usage&~MTLTextureUsageShaderRead)&&
     (desc.pixelFormat==MTLPixelFormatR8Unorm||desc.pixelFormat==MTLPixelFormatRG8Unorm||
      desc.pixelFormat==MTLPixelFormatRGBA8Unorm||desc.pixelFormat==MTLPixelFormatRGBA8Unorm_sRGB||
      desc.pixelFormat==MTLPixelFormatBGRA8Unorm||desc.pixelFormat==MTLPixelFormatBGRA8Unorm_sRGB);
 const BOOL cube=desc.textureType==MTLTextureTypeCube;
 if(desc.mipmapLevelCount>1||sampledArray||writableColor||cube) {
  const BOOL array=desc.textureType==MTLTextureType2DArray;
  const BOOL render=(desc.usage&MTLTextureUsageRenderTarget)!=0;
  const NSUInteger allowed=MTLTextureUsageShaderRead|MTLTextureUsageRenderTarget|
      (writableColor?MTLTextureUsageShaderWrite:0);
  if((cube&&(desc.width!=desc.height||desc.arrayLength!=1))||
     (!array&&!cube&&(desc.textureType!=MTLTextureType2D||desc.arrayLength!=1))||
     !desc.arrayLength||desc.arrayLength>UINT32_MAX||!desc.width||!desc.height||
     desc.width>INT32_MAX||desc.height>INT32_MAX||desc.pixelFormat>UINT32_MAX||
     desc.depth!=1||!desc.mipmapLevelCount||desc.mipmapLevelCount>32||desc.sampleCount!=1||desc.storageMode>MTLStorageModePrivate||
     (desc.usage&~allowed)||(writableColor&&(array||cube)))return nil;
  const uint32_t usage=(render?MINE_METAL_TEXTURE_RENDER_TARGET:0)|
      (writableColor?MINE_METAL_TEXTURE_SHADER_WRITE:0);
  uint32_t shape=cube?MINE_METAL_VIEW_CUBE:array?MINE_METAL_VIEW_2D_ARRAY:MINE_METAL_VIEW_2D;
  mine_metal_mip_texture info={desc.width,desc.height,desc.pixelFormat,desc.mipmapLevelCount,cube?6:desc.arrayLength,shape,usage};
  char message[512];
  mine_metal_handle handle=0;
  if(mine_host_metal_mip_texture_create(_handle,&info,&handle,message,sizeof(message))){
   fprintf(stderr,"mine: Metal color texture allocation failed: %s\n",message);
   return nil;
  }
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class]&&desc.textureType==MTLTextureType2DMultisample) {
  if(desc.sampleCount<=1||![self supportsTextureSampleCount:desc.sampleCount]||desc.arrayLength!=1||
     !desc.width||!desc.height||desc.width>UINT32_MAX||desc.height>UINT32_MAX||desc.pixelFormat>UINT32_MAX||
     desc.depth!=1||desc.mipmapLevelCount!=1||desc.storageMode!=MTLStorageModePrivate||desc.usage!=MTLTextureUsageRenderTarget)return nil;
  char message[512];mine_metal_handle handle=0;
  int status=mine_host_metal_multisample_texture_create(_handle,(uint32_t)desc.width,(uint32_t)desc.height,
    (uint32_t)desc.pixelFormat,(uint32_t)desc.sampleCount,&handle,message,sizeof(message));
  if(status){fprintf(stderr,"mine: multisample render target allocation failed: %s\n",message);return nil;}
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class] && desc.usage==MTLTextureUsageShaderRead &&
    (desc.pixelFormat==MTLPixelFormatR8Unorm || desc.pixelFormat==MTLPixelFormatRG8Unorm ||
     desc.pixelFormat==MTLPixelFormatRGBA8Unorm || desc.pixelFormat==MTLPixelFormatRGBA8Unorm_sRGB ||
     desc.pixelFormat==MTLPixelFormatBGRA8Unorm || desc.pixelFormat==MTLPixelFormatBGRA8Unorm_sRGB ||
     (desc.pixelFormat==MTLPixelFormatRGBA32Float && desc.storageMode!=MTLStorageModePrivate) ||
     isFloatPlaneFormat(desc.pixelFormat))) {
  if(desc.textureType!=MTLTextureType2D||desc.arrayLength!=1||!desc.width||!desc.height||desc.width>UINT32_MAX||desc.height>UINT32_MAX||
     desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.storageMode>MTLStorageModePrivate)return nil;
  char text[512];mine_metal_handle handle=0;
  if(mine_host_metal_sampled_texture_create(_handle,(uint32_t)desc.width,(uint32_t)desc.height,(uint32_t)desc.pixelFormat,&handle,text,sizeof(text)))return nil;
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class] &&
    (desc.pixelFormat==MTLPixelFormatDepth32Float || desc.pixelFormat==MTLPixelFormatDepth24Unorm_Stencil8 ||
     desc.pixelFormat==MTLPixelFormatDepth32Float_Stencil8)) {
  if(desc.textureType!=MTLTextureType2D||desc.arrayLength!=1||!desc.width||!desc.height||desc.width>UINT32_MAX||desc.height>UINT32_MAX||
     desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.storageMode!=MTLStorageModePrivate||
     (desc.usage!=MTLTextureUsageRenderTarget &&
      (desc.pixelFormat!=MTLPixelFormatDepth32Float ||
       desc.usage!=(MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead))))return nil;
  char text[512];mine_metal_handle handle=0;
  if(mine_host_metal_texture_create(_handle,(uint32_t)desc.width,(uint32_t)desc.height,(uint32_t)desc.pixelFormat,&handle,text,sizeof(text)))return nil;
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class]&&(desc.pixelFormat==70||desc.pixelFormat==80||
    ((desc.pixelFormat==MTLPixelFormatR8Unorm||desc.pixelFormat==MTLPixelFormatRG8Unorm||
      isFloatPlaneFormat(desc.pixelFormat))&&(desc.usage&MTLTextureUsageRenderTarget))||
    (desc.pixelFormat==MTLPixelFormatRGBA16Float&&(desc.usage&MTLTextureUsageRenderTarget)))) {
  const NSUInteger storage=desc.storageMode;
  if(desc.textureType!=MTLTextureType2D||desc.arrayLength!=1||!desc.width||!desc.height||
     desc.width>INT32_MAX||desc.height>INT32_MAX||desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||
     storage>MTLStorageModePrivate||
     (desc.usage&~(storage==MTLStorageModeManaged?7u:5u))||!(desc.usage&MTLTextureUsageRenderTarget)) {
   metalTextureDescriptorError(desc);return nil;
  }
  char message[2048];mine_metal_handle handle=0;
  int status=mine_host_metal_texture_create(_handle,desc.width,desc.height,desc.pixelFormat,&handle,message,sizeof(message));
  if(status){fprintf(stderr,"mine: private render target allocation failed: %s\n",message);return nil;}
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class]&&desc.pixelFormat==MTLPixelFormatRGBA16Float){
  BOOL array=desc.textureType==MTLTextureType2DArray;
  if((!array&&(desc.textureType!=MTLTextureType2D||desc.arrayLength!=1))||!desc.arrayLength||desc.arrayLength>UINT32_MAX||!desc.width||!desc.height||desc.width>INT32_MAX||desc.height>INT32_MAX||desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.storageMode!=MTLStorageModePrivate||(desc.usage&~3u)||!desc.usage){fprintf(stderr,"mine: unsupported private RGBA16Float descriptor\n");return nil;}
  char text[2048];mine_metal_handle handle=0;
  int status=array?mine_host_metal_tensor_create_format(_handle,desc.width,desc.height,desc.arrayLength,MTLPixelFormatRGBA16Float,&handle,text,sizeof(text)):
   mine_host_metal_half_create(_handle,desc.width,desc.height,&handle,text,sizeof(text));
  if(status){fprintf(stderr,"mine: RGBA16Float allocation: %s\n",text);return nil;}
  return [[MTLTexture alloc]initWithHandle:handle device:self surface:NULL descriptor:desc];
 }
 if(![desc isKindOfClass:MTLTextureDescriptor.class]||desc.pixelFormat!=125||(desc.textureType!=2&&desc.textureType!=3)||(desc.textureType==2&&desc.arrayLength!=1)||!desc.arrayLength||desc.arrayLength>UINT32_MAX||!desc.width||!desc.height||desc.width>INT32_MAX||desc.height>INT32_MAX||desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.storageMode!=2||(desc.usage&~3u)||!desc.usage){metalTextureDescriptorError(desc);return nil;}
 char d[2048];mine_metal_handle h=0;int st=mine_host_metal_tensor_create(_handle,desc.width,desc.height,desc.arrayLength,&h,d,sizeof(d));if(st){fprintf(stderr,"mine: Float32 texture allocation failed: %s\n",d);return nil;}return [[MTLTexture alloc]initWithHandle:h device:self surface:NULL descriptor:desc];
}
- (MTLTexture *)newTextureWithDescriptor:(MTLTextureDescriptor *)desc iosurface:(IOSurfaceRef)surface plane:(NSUInteger)plane {
 if([desc isKindOfClass:MTLTextureDescriptor.class]&&plane==0&&desc.pixelFormat==MTLPixelFormatBGRA8Unorm&&desc.usage==MTLTextureUsageShaderRead&&desc.storageMode==MTLStorageModeShared&&mine_cv_surface_decode_frame(surface)){
  mine_cv_plane info;if(mine_cv_surface_get_plane_info(surface,0,&info)||info.pixel_format!=0x42475241||desc.width!=info.width||desc.height!=info.height||desc.textureType!=MTLTextureType2D||desc.arrayLength!=1||desc.depth!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.resourceOptions)return nil;
  mine_metal_handle handle=0;char diagnostic[256];if(mine_host_metal_texture_from_video(_handle,mine_cv_surface_decode_frame(surface),0,desc.width,desc.height,&handle,diagnostic,sizeof(diagnostic)))return nil;
  return [[MineDecodedPlaneTexture alloc]initWithHandle:handle device:self surface:surface descriptor:desc];
 }
 if([desc isKindOfClass:MTLTextureDescriptor.class]&&
    (desc.pixelFormat==MTLPixelFormatR8Unorm||desc.pixelFormat==MTLPixelFormatRG8Unorm)) {
  if(plane>1||desc.pixelFormat!=(plane?MTLPixelFormatRG8Unorm:MTLPixelFormatR8Unorm)||
     desc.textureType!=MTLTextureType2D||desc.depth!=1||desc.arrayLength!=1||desc.mipmapLevelCount!=1||
     desc.sampleCount!=1||desc.storageMode!=MTLStorageModeShared||desc.resourceOptions||desc.usage!=MTLTextureUsageShaderRead)return nil;
  uintptr_t frame=mine_cv_surface_decode_frame(surface);
  if(!frame||desc.width>UINT32_MAX||desc.height>UINT32_MAX)return nil;
  mine_metal_handle handle=0;char diagnostic[256];
  if(mine_host_metal_texture_from_video(_handle,frame,(uint32_t)plane,(uint32_t)desc.width,(uint32_t)desc.height,&handle,diagnostic,sizeof(diagnostic)))return nil;
  return [[MineDecodedPlaneTexture alloc]initWithHandle:handle device:self surface:surface descriptor:desc];
 }
 if(![desc isKindOfClass:MTLTextureDescriptor.class])return nil;
 uint32_t surfaceFormat=IOSurfaceGetPixelFormat(surface);
 NSUInteger bytesPerPixel=IOSurfaceGetBytesPerElement(surface);
 BOOL packedFormat=(bytesPerPixel==4&&((desc.pixelFormat==80&&surfaceFormat==0x42475241)||(desc.pixelFormat==70&&surfaceFormat==0x52474241)))||
    (bytesPerPixel==8&&desc.pixelFormat==MTLPixelFormatRGBA16Float&&surfaceFormat==0x52476841);
 if(![(id)surface respondsToSelector:@selector(mineSetProducer:)]||plane||desc.textureType!=2||desc.depth!=1||desc.arrayLength!=1||desc.mipmapLevelCount!=1||desc.sampleCount!=1||desc.storageMode!=0||desc.resourceOptions!=0||(desc.usage&~7u)||!desc.usage||desc.width!=IOSurfaceGetWidth(surface)||desc.height!=IOSurfaceGetHeight(surface)||!packedFormat){fprintf(stderr,"mine: unsupported or inconsistent IOSurface Metal texture descriptor\n");return nil;}
 @synchronized((id)surface){
 char d[2048];mine_metal_handle h=0;NSNumber *key=@(_handle);MineMetalSurfaceBacking *backing=[(id)surface mineSharedBackingForKey:key];
 if(!backing){
  mine_metal_mip_texture info={desc.width,desc.height,desc.pixelFormat,1,1,MINE_METAL_VIEW_2D,
      MINE_METAL_TEXTURE_RENDER_TARGET|MINE_METAL_TEXTURE_IOSURFACE};
  int st=mine_host_metal_mip_texture_create(_handle,&info,&h,d,sizeof(d));if(st){fprintf(stderr,"mine: Metal texture allocation failed: %s\n",d);return nil;}backing=[[[MineMetalSurfaceBacking alloc]init]autorelease];backing->handle=h;backing->device=[self retain];[(id)surface mineSetSharedBacking:backing forKey:key];}
 if(mine_host_metal_handle_clone(backing->handle,&h,d,sizeof(d))){fprintf(stderr,"mine: Metal texture retain failed: %s\n",d);return nil;}return [[MTLTexture alloc]initWithHandle:h device:self surface:surface descriptor:desc];
 }
}
@end

#include "ArgumentEncoder.inc"
#include "Compute.inc"
