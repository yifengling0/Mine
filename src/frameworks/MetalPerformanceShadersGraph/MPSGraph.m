/* SPDX-License-Identifier: MIT */
#import <MetalPerformanceShadersGraph/MetalPerformanceShadersGraph.h>
#import "../MetalPerformanceShaders/TensorPrivate.h"
#include <stdint.h>
#include <string.h>

static void require(BOOL valid, NSString *reason) {
    if (!valid) [[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil] raise];
}
static void deviceFailure(NSString *reason) {
    [[NSException exceptionWithName:NSInternalInconsistencyException reason:reason userInfo:nil] raise];
}

static BOOL imageDataType(MPSDataType type) {
    return type==MPSDataTypeFloat16||type==MPSDataTypeFloat32;
}
static BOOL validFixedShape(MPSShape *shape,MPSDataType type) {
    // Shape constants have Int32 metadata. Their four-byte element size can
    // share the overflow and dimension checks of the Float32 descriptor.
    MPSDataType validationType=type==MPSDataTypeInt32?MPSDataTypeFloat32:type;
    return [MPSNDArrayDescriptor descriptorWithDataType:validationType shape:shape]!=nil;
}

@implementation MPSGraphObject @end
@implementation MPSGraphType @end

@implementation MPSGraphShapedType {
    MPSShape *_shape;
    MPSDataType _dataType;
}
@synthesize shape=_shape,dataType=_dataType;
- (instancetype)initWithShape:(MPSShape *)shape dataType:(MPSDataType)type {
    if (!(self=[super init])) return nil;
    if ((!imageDataType(type)&&type!=MPSDataTypeInt32) || (shape&&!validFixedShape(shape,type))) {
        [self release];
        return nil;
    }
    _shape=[shape copy];
    _dataType=type;
    return self;
}
- (BOOL)isEqualTo:(MPSGraphShapedType *)type {
    return type && _dataType==type.dataType && (_shape==type.shape||[_shape isEqualToArray:type.shape]);
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:MPSGraphShapedType.class] && [self isEqualTo:other];
}
- (NSUInteger)hash { return _shape.hash^_dataType; }
- (void)dealloc { [_shape release]; [super dealloc]; }
@end

@implementation MPSGraphDevice { id<MTLDevice> _metalDevice; }
@synthesize metalDevice=_metalDevice;
+ (instancetype)deviceWithMTLDevice:(id<MTLDevice>)device {
    if (!device) return nil;
    MPSGraphDevice *value=[[[self alloc] init] autorelease];
    value->_metalDevice=[device retain];
    return value;
}
- (void)dealloc { [_metalDevice release]; [super dealloc]; }
@end

@implementation MPSGraphCompilationDescriptor
- (instancetype)init {
    if ((self=[super init])) _optimizationLevel=MPSGraphOptimizationLevel1;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphCompilationDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.optimizationLevel=_optimizationLevel;
    copy.waitForCompilationCompletion=_waitForCompilationCompletion;
    return copy;
}
@end

@implementation MPSGraphConvolution2DOpDescriptor
- (instancetype)init {
    if ((self=[super init])) _strideInX=_strideInY=_dilationRateInX=_dilationRateInY=_groups=1;
    return self;
}
+ (instancetype)descriptorWithStrideInX:(NSUInteger)x strideInY:(NSUInteger)y
    dilationRateInX:(NSUInteger)dx dilationRateInY:(NSUInteger)dy groups:(NSUInteger)groups
    paddingLeft:(NSUInteger)left paddingRight:(NSUInteger)right paddingTop:(NSUInteger)top paddingBottom:(NSUInteger)bottom
    paddingStyle:(MPSGraphPaddingStyle)style dataLayout:(MPSGraphTensorNamedDataLayout)data
    weightsLayout:(MPSGraphTensorNamedDataLayout)weights {
    if (!x||!y||!dx||!dy||!groups) return nil;
    MPSGraphConvolution2DOpDescriptor *v=[[[self alloc] init] autorelease];
    v.strideInX=x; v.strideInY=y; v.dilationRateInX=dx; v.dilationRateInY=dy; v.groups=groups;
    v.paddingLeft=left; v.paddingRight=right; v.paddingTop=top; v.paddingBottom=bottom;
    v.paddingStyle=style; v.dataLayout=data; v.weightsLayout=weights;
    return v;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphConvolution2DOpDescriptor *v=[[[self class] allocWithZone:zone] init];
    v.strideInX=_strideInX; v.strideInY=_strideInY;
    v.dilationRateInX=_dilationRateInX; v.dilationRateInY=_dilationRateInY; v.groups=_groups;
    v.paddingLeft=_paddingLeft; v.paddingRight=_paddingRight; v.paddingTop=_paddingTop; v.paddingBottom=_paddingBottom;
    v.paddingStyle=_paddingStyle; v.dataLayout=_dataLayout; v.weightsLayout=_weightsLayout;
    return v;
}
@end

static BOOL sizes(NSArray *values, NSUInteger count, NSUInteger minimum) {
    if (![values isKindOfClass:NSArray.class] || values.count!=count) return NO;
    for (id n in values) {
        if (![n isKindOfClass:NSNumber.class]) return NO;
        double value=[n doubleValue];
        if (!(value>=minimum&&value<=INT32_MAX) || value!=(NSUInteger)value) return NO;
    }
    return YES;
}

@implementation MPSGraphPooling4DOpDescriptor
- (instancetype)init {
    if ((self=[super init])) {
        _kernelSizes=[@[@1,@1,@1,@1] retain];
        _strides=[_kernelSizes retain];
        _dilationRates=[_kernelSizes retain];
        _paddingValues=[@[@0,@0,@0,@0,@0,@0,@0,@0] retain];
    }
    return self;
}
+ (instancetype)descriptorWithKernelSizes:(NSArray *)kernelSizes strides:(NSArray *)strides
    dilationRates:(NSArray *)dilationRates paddingValues:(NSArray *)paddingValues paddingStyle:(MPSGraphPaddingStyle)style {
    if (!sizes(kernelSizes,4,1)||!sizes(strides,4,1)||!sizes(dilationRates,4,1)||!sizes(paddingValues,8,0)) return nil;
    MPSGraphPooling4DOpDescriptor *v=[[[self alloc] init] autorelease];
    v.kernelSizes=kernelSizes; v.strides=strides; v.dilationRates=dilationRates;
    v.paddingValues=paddingValues; v.paddingStyle=style;
    return v;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphPooling4DOpDescriptor *v=[[[self class] allocWithZone:zone] init];
    v.kernelSizes=_kernelSizes; v.strides=_strides; v.dilationRates=_dilationRates; v.paddingValues=_paddingValues;
    v.paddingStyle=_paddingStyle; v.ceilMode=_ceilMode; v.includeZeroPadToAverage=_includeZeroPadToAverage;
    return v;
}
- (void)dealloc {
    [_kernelSizes release]; [_strides release]; [_dilationRates release]; [_paddingValues release];
    [super dealloc];
}
@end
@implementation MPSGraphDepthwiseConvolution2DOpDescriptor
- (instancetype)init {
    if ((self=[super init])) _strideInX=_strideInY=_dilationRateInX=_dilationRateInY=_channelMultiplier=1;
    return self;
}
+ (instancetype)descriptorWithDataLayout:(MPSGraphTensorNamedDataLayout)dataLayout weightsLayout:(MPSGraphTensorNamedDataLayout)weightsLayout {
    MPSGraphDepthwiseConvolution2DOpDescriptor *d=[[[self alloc] init] autorelease];
    d.dataLayout=dataLayout; d.weightsLayout=weightsLayout;
    return d;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphDepthwiseConvolution2DOpDescriptor *v=[[[self class] allocWithZone:zone] init];
    v.strideInX=_strideInX; v.strideInY=_strideInY; v.dilationRateInX=_dilationRateInX; v.dilationRateInY=_dilationRateInY;
    v.paddingLeft=_paddingLeft; v.paddingRight=_paddingRight; v.paddingTop=_paddingTop; v.paddingBottom=_paddingBottom;
    v.paddingStyle=_paddingStyle; v.dataLayout=_dataLayout; v.weightsLayout=_weightsLayout; v.channelMultiplier=_channelMultiplier;
    return v;
}
@end
@implementation MPSGraphPooling2DOpDescriptor
- (instancetype)init {
    if ((self=[super init])) _kernelWidth=_kernelHeight=_strideInX=_strideInY=_dilationRateInX=_dilationRateInY=1;
    return self;
}
+ (instancetype)descriptorWithKernelWidth:(NSUInteger)kw kernelHeight:(NSUInteger)kh
    strideInX:(NSUInteger)sx strideInY:(NSUInteger)sy
    dilationRateInX:(NSUInteger)dx dilationRateInY:(NSUInteger)dy
    paddingLeft:(NSUInteger)pl paddingRight:(NSUInteger)pr
    paddingTop:(NSUInteger)pt paddingBottom:(NSUInteger)pb
    paddingStyle:(MPSGraphPaddingStyle)style dataLayout:(MPSGraphTensorNamedDataLayout)layout {
    MPSGraphPooling2DOpDescriptor *v=[[[self alloc] init] autorelease];
    v.kernelWidth=kw; v.kernelHeight=kh; v.strideInX=sx; v.strideInY=sy;
    v.dilationRateInX=dx; v.dilationRateInY=dy;
    v.paddingLeft=pl; v.paddingRight=pr; v.paddingTop=pt; v.paddingBottom=pb;
    v.paddingStyle=style; v.dataLayout=layout;
    return v;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphPooling2DOpDescriptor *v=[[[self class] allocWithZone:zone] init];
    v.kernelWidth=_kernelWidth; v.kernelHeight=_kernelHeight; v.strideInX=_strideInX; v.strideInY=_strideInY;
    v.dilationRateInX=_dilationRateInX; v.dilationRateInY=_dilationRateInY;
    v.paddingLeft=_paddingLeft; v.paddingRight=_paddingRight; v.paddingTop=_paddingTop; v.paddingBottom=_paddingBottom;
    v.paddingStyle=_paddingStyle; v.dataLayout=_dataLayout; v.ceilMode=_ceilMode; v.includeZeroPadToAverage=_includeZeroPadToAverage;
    return v;
}
@end
@implementation MPSGraphExecutionDescriptor
- (id)copyWithZone:(NSZone *)zone {
    MPSGraphExecutionDescriptor *v=[[[self class] allocWithZone:zone] init];
    v.scheduledHandler=_scheduledHandler; v.completionHandler=_completionHandler;
    v.waitUntilCompleted=_waitUntilCompleted; v.compilationDescriptor=_compilationDescriptor;
    return v;
}
- (void)dealloc {
    [_scheduledHandler release]; [_completionHandler release]; [_compilationDescriptor release];
    [super dealloc];
}
@end

typedef enum { Feed, Constant, ReLU, Sigmoid, MaxPool, Convolution, Cast, Alias, Add, Multiply, Reshape, SwapAxes, MatMul } NodeKind;
typedef struct {
    NSUInteger batch, channels, height, width;
} ImageShape;
typedef struct {
    NSUInteger width,height,strideX,strideY,dilationX,dilationY,groups,left,top;
    BOOL paddedPool;
} SpatialOperation;

@interface MPSGraphTensor () {
@public
    id owner;
    NodeKind kind;
    MPSGraphTensor *input,*secondary;
    NSData *values;
    SpatialOperation spatial;
    uint32_t dimensionA,dimensionB;
}
- (instancetype)mineInitWithOwner:(id)owner kind:(NodeKind)kind shape:(MPSShape *)shape
    dataType:(MPSDataType)type name:(NSString *)name;
@end
@implementation MPSGraphTensor {
    MPSShape *_shape;
    NSString *_name;
    MPSDataType _dataType;
}
@synthesize shape=_shape,dataType=_dataType,name=_name;
- (instancetype)mineInitWithOwner:(id)token kind:(NodeKind)operation shape:(MPSShape *)shape
    dataType:(MPSDataType)type name:(NSString *)name {
    if ((self=[super init])) {
        owner=[token retain]; kind=operation; _shape=[shape copy]; _name=[name copy]; _dataType=type;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc {
    [owner release]; [input release]; [secondary release]; [values release]; [_shape release]; [_name release]; [super dealloc];
}
@end

static ImageShape imageShape(MPSShape *shape) {
    require(shape&&shape.count<=4,@"GPU image tensor requires a fixed shape of rank at most four");
    NSUInteger d[]={1,1,1,1};
    for (NSUInteger i=0;i<shape.count;++i) d[4-shape.count+i]=[shape[i] unsignedIntegerValue];
    return (ImageShape){d[0],d[1],d[2],d[3]};
}
static NSUInteger elementSize(MPSDataType type){return type==MPSDataTypeFloat16?sizeof(uint16_t):sizeof(float);}
static NSUInteger shapeBytes(MPSShape *shape, MPSDataType type) {
    require(validFixedShape(shape,type),@"Invalid fixed tensor shape or data type");
    NSUInteger bytes=elementSize(type);
    for (NSNumber *extent in shape) bytes*=extent.unsignedIntegerValue;
    return bytes;
}
static NSUInteger imageBytes(ImageShape shape,MPSDataType type) {
    NSUInteger bytes=4*elementSize(type);
    const NSUInteger sizes[]={shape.batch,(shape.channels+3)/4,shape.height,shape.width};
    for (unsigned i=0;i<4;++i)
        require(!__builtin_mul_overflow(bytes,sizes[i],&bytes),@"Image tensor byte size overflow");
    return bytes;
}
static MPSImage *makeImage(id<MTLDevice> device, ImageShape shape,MPSDataType type) {
    MPSImageFeatureChannelFormat format=type==MPSDataTypeFloat16?MPSImageFeatureChannelFormatFloat16:MPSImageFeatureChannelFormatFloat32;
    MPSImageDescriptor *desc=[MPSImageDescriptor imageDescriptorWithChannelFormat:format
        width:shape.width height:shape.height featureChannels:shape.channels numberOfImages:shape.batch
        usage:MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite];
    MPSImage *image=[[[MPSImage alloc] initWithDevice:device imageDescriptor:desc] autorelease];
    if (!image) deviceFailure(@"Could not allocate a same-device graph tensor image");
    return image;
}

@interface MPSNDArray (MineGraphStorage)
- (MPSShape *)mineGraphShape;
- (void *)mineGraphPackedBytes;
@end
@interface MTLTexture (MineGraphTransfer)
- (BOOL)mineUploadTensorBytes:(const void *)bytes length:(NSUInteger)length;
@end
@interface MTLCommandBuffer (MineGraphTransfer)
- (BOOL)mineReadbackTensorBytes:(void *)bytes length:(NSUInteger)length;
- (BOOL)mineEncodeBinaryTensorPrimary:(MTLTexture *)primary secondary:(MTLTexture *)secondary
    destination:(MTLTexture *)destination options:(const mine_tensor_binary_options *)options;
- (BOOL)mineEncodeRearrangeTensorSource:(MTLTexture *)source destination:(MTLTexture *)destination
    options:(const mine_tensor_rearrange_options *)options;
@end

// Convert only the storage layout at the explicit array/image boundary. The
// graph's arithmetic and all intermediate image values stay on the GPU.
static inline __attribute__((always_inline)) void transferImageWidth(unsigned char *image,unsigned char *dense,
                                                                      ImageShape s,NSUInteger width,BOOL upload) {
    NSUInteger groups=(s.channels+3)/4;
    for (NSUInteger n=0;n<s.batch;++n)
        for (NSUInteger c=0;c<s.channels;++c)
            for (NSUInteger y=0;y<s.height;++y)
                for (NSUInteger x=0;x<s.width;++x) {
                    NSUInteger i=((((n*groups+c/4)*s.height+y)*s.width+x)*4+c%4);
                    NSUInteger j=((n*s.channels+c)*s.height+y)*s.width+x;
                    if (upload) __builtin_memcpy(image+i*width,dense+j*width,width);
                    else __builtin_memcpy(dense+j*width,image+i*width,width);
                }
}
static void transferImage(unsigned char *image,unsigned char *dense,ImageShape s,MPSDataType type,BOOL upload) {
    if(type==MPSDataTypeFloat16)transferImageWidth(image,dense,s,sizeof(uint16_t),upload);
    else transferImageWidth(image,dense,s,sizeof(float),upload);
}
static MPSImage *uploadImage(id<MTLDevice> device,MPSShape *shape,MPSDataType type,const void *dense){
    ImageShape s=imageShape(shape);
    MPSImage *image=makeImage(device,s,type);
    NSMutableData *data=[NSMutableData dataWithLength:imageBytes(s,type)];
    if (!data.mutableBytes||!dense) deviceFailure(@"Graph tensor upload storage is unavailable");
    transferImage(data.mutableBytes,(void *)dense,s,type,YES);
    if (![image.texture mineUploadTensorBytes:data.bytes length:data.length]) deviceFailure(@"Graph tensor upload failed");
    return image;
}

@interface MPSGraphTensorData ()
- (MPSImage *)mineImageForDevice:(id<MTLDevice>)device;
- (id<MTLDevice>)mineDevice;
- (void)mineSetImage:(MPSImage *)image command:(MTLCommandBuffer *)command shape:(MPSShape *)shape;
@end
@implementation MPSGraphTensorData {
    MPSNDArray *_array;
    MPSImage *_image;
    MTLCommandBuffer *_command;
    MPSShape *_shape;
}
- (instancetype)initWithMPSNDArray:(MPSNDArray *)array {
    if (!(self=[super init])) return nil;
    if (![array isKindOfClass:MPSNDArray.class]||!array.device) { [self release]; return nil; }
    _array=[array retain];
    _shape=[[array mineGraphShape] copy];
    return self;
}
- (MPSShape *)shape { return _shape; }
- (MPSDataType)dataType {
    if (!_image) return _array.dataType;
    return _image.featureChannelFormat==MPSImageFeatureChannelFormatFloat16?MPSDataTypeFloat16:MPSDataTypeFloat32;
}
- (id<MTLDevice>)mineDevice { return _image?_image.device:_array.device; }
- (void)mineSetImage:(MPSImage *)image command:(MTLCommandBuffer *)command shape:(MPSShape *)shape {
    @synchronized(self) {
        MPSShape *saved=[shape copy];
        [_shape release]; _shape=saved;
        [image retain]; [_image release]; _image=image;
        [command retain]; [_command release]; _command=command;
    }
}
- (MPSImage *)mineImageForDevice:(id<MTLDevice>)device {
    @synchronized(self) {
        require([self mineDevice]==device,@"Graph feed requires a same-device tensor array");
        if (_image) return [[_image retain] autorelease];
        return uploadImage(device,_shape,self.dataType,[_array mineGraphPackedBytes]);
    }
}
- (MPSNDArray *)mpsndarray {
    @synchronized(self) {
        if (_image) {
            ImageShape s=imageShape(_shape);
            MPSDataType type=self.dataType;
            if (!_array) {
                MPSNDArrayDescriptor *desc=[MPSNDArrayDescriptor descriptorWithDataType:type shape:_shape];
                _array=[[MPSNDArray alloc] initWithDevice:_image.device descriptor:desc];
            }
            NSMutableData *data=[NSMutableData dataWithLength:imageBytes(s,type)];
            void *dense=[_array mineGraphPackedBytes];
            if (!dense||!data.mutableBytes||![_command mineReadbackTensorBytes:data.mutableBytes length:data.length])
                deviceFailure(@"Graph result readback failed");
            transferImage(data.mutableBytes,dense,s,type,NO);
            [_image release]; _image=nil;
            [_command release]; _command=nil;
        }
        return _array;
    }
}
- (void)dealloc { [_array release]; [_image release]; [_command release]; [_shape release]; [super dealloc]; }
@end

static NSUInteger outputExtent(NSUInteger in,NSUInteger k,NSUInteger stride,NSUInteger dilation,
                               NSUInteger before,NSUInteger after) {
    require(k&&k<=31&&stride&&stride<=INT32_MAX&&dilation&&dilation<=31&&before<=INT32_MAX&&after<=INT32_MAX,
            @"Graph spatial kernel, stride, dilation or padding is outside the supported range");
    NSUInteger padded=in+before+after, effective=(k-1)*dilation+1;
    require(padded>=effective,@"Graph spatial kernel does not fit the padded input");
    NSUInteger out=(padded-effective)/stride+1;
    require(out<=INT32_MAX,@"Graph output extent exceeds shader coordinates");
    return out;
}

static MPSOffset convolutionOffset(SpatialOperation s){
    return (MPSOffset){(NSInteger)(((s.width-1)*s.dilationX+1)/2)-(NSInteger)s.left,
                       (NSInteger)(((s.height-1)*s.dilationY+1)/2)-(NSInteger)s.top,0};
}
static void encodeTypedNode(MPSGraphTensor *node,MTLCommandBuffer *command,MPSImage *image,MPSImage *next){
    MPSCNNKernel *kernel=[[[MPSCNNKernel alloc] initWithDevice:command.device] autorelease];
    if (!kernel) deviceFailure(@"Could not create the graph tensor kernel");
    BOOL cast=node->kind==Cast;
    SpatialOperation s=node->spatial;
    if(!cast){kernel.offset=convolutionOffset(s);kernel.strideInPixelsX=s.strideX;kernel.strideInPixelsY=s.strideY;}
    mine_tensor_options options=MineMPSOptions(kernel,command,image,next,cast?MINE_TENSOR_CAST:MINE_TENSOR_CONVOLUTION);
    if(!cast){
        options.kernel_width=s.width;options.kernel_height=s.height;
        options.dilation_x=s.dilationX;options.dilation_y=s.dilationY;options.groups=s.groups;
    }
    MineMPSEncode(command,image,next,&options,node->values.bytes,node->values.length/sizeof(uint16_t));
}
static void encodeBinaryNode(MPSGraphTensor *node,MTLCommandBuffer *command,MPSImage *primary,MPSImage *rhs,MPSImage *out){
    uint32_t operation=MINE_TENSOR_MATMUL;
    if(node->kind==Add)operation=MINE_TENSOR_ADD;
    if(node->kind==Multiply)operation=MINE_TENSOR_MULTIPLY;
    mine_tensor_binary_options options={
        .struct_size=sizeof(options),.operation=operation,
        .primary_channels=primary.featureChannels,.primary_batch=primary.numberOfImages,
        .secondary_channels=rhs.featureChannels,.secondary_batch=rhs.numberOfImages,
        .result_channels=out.featureChannels,.result_batch=out.numberOfImages,
    };
    if(![command mineEncodeBinaryTensorPrimary:primary.texture secondary:rhs.texture destination:out.texture options:&options])
        deviceFailure(@"Graph GPU binary tensor encoding failed");
}

static void encodeLayoutNode(MPSGraphTensor *node,MTLCommandBuffer *command,MPSImage *source,MPSImage *out){
    mine_tensor_rearrange_options options={
        .struct_size=sizeof(options),.operation=node->kind==SwapAxes?MINE_TENSOR_SWAP_AXES:MINE_TENSOR_RESHAPE,
        .source_channels=source.featureChannels,.source_batch=source.numberOfImages,
        .result_channels=out.featureChannels,.result_batch=out.numberOfImages,
        .dimension_a=node->dimensionA,.dimension_b=node->dimensionB,
    };
    if(![command mineEncodeRearrangeTensorSource:source.texture destination:out.texture options:&options])
        deviceFailure(@"Graph GPU tensor layout encoding failed");
}

static void collectNodes(MPSGraphTensor *node,NSMutableSet *seen,NSMutableArray *plan,NSUInteger *operations){
    if([seen containsObject:node])return;
    require(seen.count<2049,@"Graph exceeds the bounded image node plan");
    [seen addObject:node];
    if(node->input)collectNodes(node->input,seen,plan,operations);
    if(node->secondary)collectNodes(node->secondary,seen,plan,operations);
    require(imageDataType(node.dataType),@"Int32 tensors are supported only as static graph metadata");
    (void)imageShape(node.shape);
    if(node->kind!=Feed&&node->kind!=Constant&&node->kind!=Alias)
        require(++*operations<=1024,@"Graph exceeds the GPU command operation bound");
    [plan addObject:node];
}

@interface MPSGraphExecutable ()
- (instancetype)mineInitWithFeeds:(NSArray *)feeds targets:(NSArray *)targets plan:(NSArray *)plan device:(id<MTLDevice>)device;
@end
@implementation MPSGraphExecutable {
    NSArray *_feedTensors,*_targetTensors,*_plan;
    id<MTLDevice> _device;
}
@synthesize feedTensors=_feedTensors,targetTensors=_targetTensors;
- (instancetype)mineInitWithFeeds:(NSArray *)feeds targets:(NSArray *)targets plan:(NSArray *)plan device:(id<MTLDevice>)device {
    if ((self=[super init])) { _feedTensors=[feeds copy]; _targetTensors=[targets copy]; _plan=[plan copy]; _device=[device retain]; }
    return self;
}
- (NSArray *)runWithMTLCommandQueue:(id<MTLCommandQueue>)queue inputsArray:(NSArray *)inputs
    resultsArray:(NSArray *)results executionDescriptor:(MPSGraphExecutableExecutionDescriptor *)descriptor {
    require(queue.device&&(!_device||_device==queue.device)&&!descriptor,@"Graph run requires the compiled device and default execution options");
    require(inputs.count==_feedTensors.count&&(!results||results.count==1),@"Graph run needs the compiled feeds and an optional single result array");
    id<MTLDevice> device=queue.device;
    MPSGraphTensorData *result=results.firstObject;
    MPSGraphTensor *target=_targetTensors.firstObject;
    if (result) require([result isKindOfClass:MPSGraphTensorData.class]&&result.dataType==target.dataType&&
        [result mineDevice]==device&&[result.shape isEqualToArray:target.shape],@"Graph result shape, type or device mismatch");
    NSMutableDictionary *images=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<_feedTensors.count;++i){
        MPSGraphTensor *feed=_feedTensors[i];
        MPSGraphTensorData *source=inputs[i];
        require([source isKindOfClass:MPSGraphTensorData.class]&&source.dataType==feed.dataType&&
            [source mineDevice]==device&&[source.shape isEqualToArray:feed.shape],@"Graph feed shape, type or device mismatch");
        images[feed]=[source mineImageForDevice:device];
    }
    MTLCommandBuffer *command=[queue commandBuffer];
    if (!command) deviceFailure(@"Could not create a graph command on the requested queue");
    BOOL didEncode=NO;
    for (MPSGraphTensor *node in _plan) {
        if(node->kind==Feed)continue;
        if(node->kind==Constant){images[node]=uploadImage(device,node.shape,node.dataType,node->values.bytes);continue;}
        MPSImage *image=images[node->input];
        // An identity target over a bare feed still needs a producer for
        // normal command completion and explicit result readback.
        if(node->kind==Alias&&(node!=target||didEncode)){images[node]=image;continue;}
        didEncode=YES;
        MPSImage *next=makeImage(device,imageShape(node.shape),node.dataType);
        images[node]=next;
        if(node->secondary){encodeBinaryNode(node,command,image,images[node->secondary],next);continue;}
        if(node->kind==Reshape||node->kind==SwapAxes||node->kind==Alias){encodeLayoutNode(node,command,image,next);continue;}
        if (node->kind==Cast||(node->kind==Convolution&&node.dataType==MPSDataTypeFloat16)){
            encodeTypedNode(node,command,image,next);
            continue;
        }
        SpatialOperation s=node->spatial;
        MPSCNNKernel *kernel=nil;
        switch (node->kind) {
        case ReLU: kernel=[[[MPSCNNNeuronReLU alloc] initWithDevice:device] autorelease]; break;
        case Sigmoid: kernel=[[[MPSCNNNeuronSigmoid alloc] initWithDevice:device] autorelease]; break;
        case MaxPool:
            kernel=[[[MPSCNNPoolingMax alloc] initWithDevice:device kernelWidth:s.width kernelHeight:s.height
                strideInPixelsX:s.strideX strideInPixelsY:s.strideY] autorelease];
            kernel.offset=(MPSOffset){(NSInteger)(s.width/2)-(NSInteger)s.left,
                                      (NSInteger)(s.height/2)-(NSInteger)s.top,0};
            if(s.paddedPool)kernel.edgeMode=MPSImageEdgeModeClamp;
            break;
        case Convolution: {
            MPSCNNConvolutionDescriptor *conv=[MPSCNNConvolutionDescriptor cnnConvolutionDescriptorWithKernelWidth:s.width
                kernelHeight:s.height inputFeatureChannels:image.featureChannels outputFeatureChannels:next.featureChannels neuronFilter:nil];
            conv.groups=s.groups; conv.strideInPixelsX=s.strideX; conv.strideInPixelsY=s.strideY;
            conv.dilationRateX=s.dilationX; conv.dilationRateY=s.dilationY;
            kernel=[[[MPSCNNConvolution alloc] initWithDevice:device convolutionDescriptor:conv
                kernelWeights:node->values.bytes biasTerms:NULL flags:MPSCNNConvolutionFlagsNone] autorelease];
            kernel.offset=convolutionOffset(s);
            break;
        }
        default: deviceFailure(@"Invalid compiled graph node");
        }
        if (!kernel) deviceFailure(@"Graph operator could not create its GPU kernel");
        [kernel encodeToCommandBuffer:command sourceImage:image destinationImage:next];
    }
    [command commit];
    [command waitUntilCompleted];
    if (command.error||command.status!=4) deviceFailure(@"Graph GPU execution failed");
    if (!result) result=[[[MPSGraphTensorData alloc] init] autorelease];
    [result mineSetImage:images[target] command:command shape:target.shape];
    if (results) [result mpsndarray];
    return @[result];
}
- (void)dealloc { [_feedTensors release]; [_targetTensors release]; [_plan release]; [_device release]; [super dealloc]; }
@end

@implementation MPSGraph { id _owner; NSMutableArray *_placeholders; }
- (instancetype)init {
    if ((self=[super init])) { _owner=[NSObject new]; _placeholders=[NSMutableArray new]; }
    return self;
}
- (NSArray *)placeholderTensors { return [[_placeholders copy] autorelease]; }
- (MPSGraphTensor *)mineTensor:(NodeKind)kind shape:(MPSShape *)shape type:(MPSDataType)type name:(NSString *)name {
    return [[[[MPSGraphTensor class] alloc] mineInitWithOwner:_owner kind:kind shape:shape dataType:type name:name] autorelease];
}
- (void)mineCheckTensor:(MPSGraphTensor *)tensor {
    require([tensor isKindOfClass:MPSGraphTensor.class]&&tensor->owner==_owner,@"Tensor belongs to a different graph");
}
- (MPSGraphTensor *)placeholderWithShape:(MPSShape *)shape dataType:(MPSDataType)type name:(NSString *)name {
    shapeBytes(shape,type);
    MPSGraphTensor *tensor=[self mineTensor:Feed shape:shape type:type name:name];
    [_placeholders addObject:tensor];
    return tensor;
}
- (MPSGraphTensor *)constantWithData:(NSData *)data shape:(MPSShape *)shape dataType:(MPSDataType)type {
    require([data isKindOfClass:NSData.class]&&data.length==shapeBytes(shape,type),@"Graph constant byte size does not match its shape");
    MPSGraphTensor *tensor=[self mineTensor:Constant shape:shape type:type name:nil];
    tensor->values=[data copy];
    return tensor;
}
- (MPSGraphTensor *)constantWithScalar:(double)scalar shape:(MPSShape *)shape dataType:(MPSDataType)type {
    require(type==MPSDataTypeFloat32||type==MPSDataTypeInt32,@"Scalar constants currently support Float32 and Int32");
    if(type==MPSDataTypeInt32)
        require(scalar>=INT32_MIN&&scalar<=INT32_MAX&&scalar==(int32_t)scalar,@"Int32 scalar requires an exact integral value");
    NSUInteger bytes=shapeBytes(shape,type);
    NSMutableData *data=[NSMutableData dataWithLength:bytes];
    void *values=data.mutableBytes;
    if(!values)deviceFailure(@"Could not allocate graph scalar data");
    if(type==MPSDataTypeInt32){
        int32_t *integers=values;
        for(NSUInteger i=0;i<bytes/sizeof(*integers);++i)integers[i]=(int32_t)scalar;
    }else{
        float *floats=values;
        for(NSUInteger i=0;i<bytes/sizeof(*floats);++i)floats[i]=(float)scalar;
    }
    return [self constantWithData:data shape:shape dataType:type];
}
- (MPSGraphTensor *)mineLayoutNode:(NodeKind)kind source:(MPSGraphTensor *)source
    shape:(MPSShape *)shape identity:(BOOL)identity name:(NSString *)name {
    require(imageDataType(source.dataType),@"GPU tensor layout requires Float32 or Float16");
    MPSGraphTensor *node=[self mineTensor:identity?Alias:kind shape:shape type:source.dataType name:name];
    node->input=[source retain];
    return node;
}
- (MPSGraphTensor *)reshapeTensor:(MPSGraphTensor *)tensor withShape:(MPSShape *)shape name:(NSString *)name {
    [self mineCheckTensor:tensor];
    require([shape isKindOfClass:NSArray.class]&&shape.count<=4,@"Reshape requires at most four fixed dimensions");
    NSUInteger elements=shapeBytes(tensor.shape,tensor.dataType)/elementSize(tensor.dataType),known=1;
    NSInteger inferred=-1;
    NSMutableArray *resolved=[NSMutableArray arrayWithArray:shape];
    for(NSUInteger i=0;i<shape.count;++i){
        NSNumber *number=shape[i];
        require([number isKindOfClass:NSNumber.class],@"Reshape dimensions must be numeric");
        double value=number.doubleValue;
        if(value==-1){require(inferred<0,@"Reshape permits one inferred dimension");inferred=i;continue;}
        require(value>=1&&value<=INT32_MAX&&value==(NSUInteger)value&&known<=elements/(NSUInteger)value,
                @"Reshape extent is invalid");
        known*=(NSUInteger)value;
    }
    if(inferred>=0){
        require(elements%known==0&&elements/known<=INT32_MAX,@"Cannot infer the reshape dimension");
        resolved[inferred]=@(elements/known);
    } else require(known==elements,@"Reshape must preserve the element count");
    if(tensor->kind==Constant){
        MPSGraphTensor *value=[self mineTensor:Constant shape:resolved type:tensor.dataType name:name];
        value->values=[tensor->values retain];
        return value;
    }
    ImageShape from=imageShape(tensor.shape),to=imageShape(resolved);
    BOOL same=from.batch==to.batch&&from.channels==to.channels&&from.height==to.height&&from.width==to.width;
    return [self mineLayoutNode:Reshape source:tensor shape:resolved identity:same name:name];
}
- (MPSGraphTensor *)reshapeTensor:(MPSGraphTensor *)tensor withShapeTensor:(MPSGraphTensor *)shapeTensor name:(NSString *)name {
    [self mineCheckTensor:shapeTensor];
    require(shapeTensor->kind==Constant&&shapeTensor.dataType==MPSDataTypeInt32&&shapeTensor.shape.count==1,
            @"Reshape shape requires an immutable rank-one Int32 tensor");
    NSUInteger count=shapeTensor->values.length/sizeof(int32_t);
    require(count<=4,@"Reshape shape tensor exceeds four dimensions");
    int32_t dimensions[4];
    memcpy(dimensions,shapeTensor->values.bytes,count*sizeof(*dimensions));
    NSMutableArray *shape=[NSMutableArray array];
    for(NSUInteger i=0;i<count;++i)[shape addObject:@(dimensions[i])];
    return [self reshapeTensor:tensor withShape:shape name:name];
}
- (MPSGraphTensor *)transposeTensor:(MPSGraphTensor *)tensor dimension:(NSInteger)first
    withDimension:(NSInteger)second name:(NSString *)name {
    [self mineCheckTensor:tensor];
    NSInteger rank=tensor.shape.count;
    require(first>=-rank&&first<rank&&second>=-rank&&second<rank,@"Transpose axis is out of bounds");
    if(first<0)first+=rank;
    if(second<0)second+=rank;
    NSMutableArray *shape=[NSMutableArray arrayWithArray:tensor.shape];
    shape[first]=tensor.shape[second];
    shape[second]=tensor.shape[first];
    MPSGraphTensor *node=[self mineLayoutNode:SwapAxes source:tensor shape:shape identity:first==second name:name];
    node->dimensionA=4-rank+first;node->dimensionB=4-rank+second;
    return node;
}
- (MPSGraphTensor *)mineBinary:(NodeKind)kind primary:(MPSGraphTensor *)primary secondary:(MPSGraphTensor *)rhs name:(NSString *)name {
    [self mineCheckTensor:primary]; [self mineCheckTensor:rhs];
    require(imageDataType(primary.dataType)&&primary.dataType==rhs.dataType,@"Binary graph tensors must have the same floating-point data type");
    MPSShape *a=primary.shape,*b=rhs.shape;
    NSUInteger rank=MAX(a.count,b.count),broadcastRank=rank;
    require(rank<=4,@"Binary image broadcast supports at most four dimensions");
    if(kind==MatMul){
        require(a.count>=2&&b.count>=2,@"Matrix multiplication requires fixed tensors of rank two through four");
        require([a.lastObject isEqual:b[b.count-2]],@"Matrix multiplication reduction dimensions must agree");
        broadcastRank-=2;
    }
    NSUInteger padA=rank-a.count,padB=rank-b.count;
    NSMutableArray *shape=[NSMutableArray array];
    for(NSUInteger i=0;i<broadcastRank;++i){
        NSUInteger x=i<padA?1:[a[i-padA] unsignedIntegerValue],y=i<padB?1:[b[i-padB] unsignedIntegerValue];
        require(x==y||x==1||y==1,@"Binary graph broadcast dimensions are incompatible");
        [shape addObject:@(MAX(x,y))];
    }
    if(kind==MatMul){
        [shape addObject:a[a.count-2]];
        [shape addObject:b.lastObject];
    }
    shapeBytes(shape,primary.dataType);
    MPSGraphTensor *node=[self mineTensor:kind shape:shape type:primary.dataType name:name];
    node->input=[primary retain]; node->secondary=[rhs retain];
    return node;
}
- (MPSGraphTensor *)additionWithPrimaryTensor:(MPSGraphTensor *)primary secondaryTensor:(MPSGraphTensor *)rhs name:(NSString *)name {
    return [self mineBinary:Add primary:primary secondary:rhs name:name];
}
- (MPSGraphTensor *)multiplicationWithPrimaryTensor:(MPSGraphTensor *)primary secondaryTensor:(MPSGraphTensor *)rhs name:(NSString *)name {
    return [self mineBinary:Multiply primary:primary secondary:rhs name:name];
}
- (MPSGraphTensor *)matrixMultiplicationWithPrimaryTensor:(MPSGraphTensor *)primary
    secondaryTensor:(MPSGraphTensor *)rhs name:(NSString *)name {
    return [self mineBinary:MatMul primary:primary secondary:rhs name:name];
}
- (MPSGraphTensor *)castTensor:(MPSGraphTensor *)tensor toType:(MPSDataType)type name:(NSString *)name {
    [self mineCheckTensor:tensor];
    require(imageDataType(tensor.dataType)&&imageDataType(type),@"GPU graph cast supports Float32 and Float16");
    shapeBytes(tensor.shape,type);
    if(tensor.dataType==type)return tensor;
    MPSGraphTensor *node=[self mineTensor:Cast shape:tensor.shape type:type name:name];
    node->input=[tensor retain];
    return node;
}
- (MPSGraphTensor *)mineNode:(NodeKind)kind source:(MPSGraphTensor *)source shape:(MPSShape *)shape name:(NSString *)name {
    [self mineCheckTensor:source];
    MPSGraphTensor *tensor=[self mineTensor:kind shape:shape type:source.dataType name:name];
    tensor->input=[source retain];
    return tensor;
}
- (MPSGraphTensor *)reLUWithTensor:(MPSGraphTensor *)tensor name:(NSString *)name {
    return [self mineNode:ReLU source:tensor shape:tensor.shape name:name];
}
- (MPSGraphTensor *)sigmoidWithTensor:(MPSGraphTensor *)tensor name:(NSString *)name {
    return [self mineNode:Sigmoid source:tensor shape:tensor.shape name:name];
}
- (MPSGraphTensor *)maxPooling4DWithSourceTensor:(MPSGraphTensor *)source
    descriptor:(MPSGraphPooling4DOpDescriptor *)d name:(NSString *)name {
    [self mineCheckTensor:source];
    require([d isKindOfClass:MPSGraphPooling4DOpDescriptor.class]&&source.shape.count==4&&!d.ceilMode&&
        sizes(d.kernelSizes,4,1)&&sizes(d.strides,4,1)&&[d.dilationRates isEqual:@[@1,@1,@1,@1]]&&
        (d.paddingStyle==MPSGraphPaddingStyleExplicit||d.paddingStyle==MPSGraphPaddingStyleTF_VALID),
        @"Max pooling needs rank-four undilated windows with explicit or VALID padding");
    require([d.kernelSizes[0] unsignedIntegerValue]==1&&[d.kernelSizes[1] unsignedIntegerValue]==1&&
        [d.strides[0] unsignedIntegerValue]==1&&[d.strides[1] unsignedIntegerValue]==1,
        @"Pooling across the batch or feature dimension is unsupported");
    ImageShape s=imageShape(source.shape);
    NSUInteger x=[d.kernelSizes[3] unsignedIntegerValue],y=[d.kernelSizes[2] unsignedIntegerValue];
    NSUInteger sx=[d.strides[3] unsignedIntegerValue],sy=[d.strides[2] unsignedIntegerValue];
    NSUInteger left=0,right=0,top=0,bottom=0;
    if(d.paddingStyle==MPSGraphPaddingStyleExplicit){
        NSArray *padding=d.paddingValues;
        require(sizes(padding,8,0),@"Explicit pooling padding requires eight nonnegative extents");
        for(NSUInteger i=0;i<4;++i)require([padding[i] unsignedIntegerValue]==0,
            @"Pooling padding across the batch or feature dimension is unsupported");
        top=[padding[4] unsignedIntegerValue]; bottom=[padding[5] unsignedIntegerValue];
        left=[padding[6] unsignedIntegerValue]; right=[padding[7] unsignedIntegerValue];
    }
    NSUInteger w=outputExtent(s.width,x,sx,1,left,right),h=outputExtent(s.height,y,sy,1,top,bottom);
    // With overlapping, undilated windows, clamping out-of-range coordinates
    // only duplicates samples already in the window and does not change max.
    // Reject an entirely padded window rather than give it an edge value.
    require(left<x&&top<y&&(w-1)*sx<s.width+left&&(h-1)*sy<s.height+top,
        @"Max pooling does not support windows entirely outside the source");
    MPSGraphTensor *node=[self mineNode:MaxPool source:source shape:@[@(s.batch),@(s.channels),@(h),@(w)] name:name];
    node->spatial=(SpatialOperation){.width=x,.height=y,.strideX=sx,.strideY=sy,.left=left,.top=top,
                                     .paddedPool=left||right||top||bottom};
    return node;
}
- (MPSGraphTensor *)convolution2DWithSourceTensor:(MPSGraphTensor *)source weightsTensor:(MPSGraphTensor *)weights
    descriptor:(MPSGraphConvolution2DOpDescriptor *)d name:(NSString *)name {
    [self mineCheckTensor:source]; [self mineCheckTensor:weights];
    require([d isKindOfClass:MPSGraphConvolution2DOpDescriptor.class]&&source.shape.count==4&&weights.shape.count==4&&
        source.dataType==weights.dataType&&weights->kind==Constant&&
        d.dataLayout==MPSGraphTensorNamedDataLayoutNCHW&&(d.weightsLayout==MPSGraphTensorNamedDataLayoutHWIO||
        d.weightsLayout==MPSGraphTensorNamedDataLayoutOIHW),@"Convolution needs NCHW input and same-dtype constant HWIO or OIHW weights");
    require(d.paddingStyle==MPSGraphPaddingStyleExplicit||d.paddingStyle==MPSGraphPaddingStyleTF_VALID,@"Unsupported convolution padding style");
    ImageShape s=imageShape(source.shape),k=imageShape(weights.shape);
    BOOL hwio=d.weightsLayout==MPSGraphTensorNamedDataLayoutHWIO;
    NSUInteger kw=hwio?k.channels:k.width,kh=hwio?k.batch:k.height;
    NSUInteger ci=hwio?k.height:k.channels,co=hwio?k.width:k.batch;
    require(d.groups&&s.channels%d.groups==0&&co%d.groups==0&&s.channels/d.groups==ci&&
        (d.groups==1||(!(ci%4)&&!((co/d.groups)%4))),@"Convolution groups do not match the feature layout");
    BOOL explicit=d.paddingStyle==MPSGraphPaddingStyleExplicit;
    NSUInteger left=explicit?d.paddingLeft:0,top=explicit?d.paddingTop:0;
    NSUInteger w=outputExtent(s.width,kw,d.strideInX,d.dilationRateInX,left,explicit?d.paddingRight:0);
    NSUInteger h=outputExtent(s.height,kh,d.strideInY,d.dilationRateInY,top,explicit?d.paddingBottom:0);
    NSUInteger width=elementSize(source.dataType);
    require(weights->values.length/width<=(1u<<25),@"Convolution coefficients exceed the GPU buffer bound");
    NSMutableData *packed=[NSMutableData dataWithLength:weights->values.length];
    const unsigned char *raw=weights->values.bytes;
    unsigned char *dest=packed.mutableBytes;
    if (!dest) deviceFailure(@"Could not pack convolution coefficients");
    for (NSUInteger o=0;o<co;++o)
        for (NSUInteger y=0;y<kh;++y)
            for (NSUInteger x=0;x<kw;++x)
                for (NSUInteger i=0;i<ci;++i){
                    NSUInteger from=hwio?((y*kw+x)*ci+i)*co+o:((o*ci+i)*kh+y)*kw+x;
                    if(width==sizeof(uint16_t))__builtin_memcpy(dest,raw+from*width,sizeof(uint16_t));
                    else __builtin_memcpy(dest,raw+from*width,sizeof(float));
                    dest+=width;
                }
    MPSGraphTensor *node=[self mineNode:Convolution source:source shape:@[@(s.batch),@(co),@(h),@(w)] name:name];
    node->values=[packed copy];
    node->spatial=(SpatialOperation){kw,kh,d.strideInX,d.strideInY,d.dilationRateInX,d.dilationRateInY,d.groups,left,top};
    return node;
}
- (MPSGraphExecutable *)compileWithDevice:(MPSGraphDevice *)device feeds:(NSDictionary *)feeds targetTensors:(NSArray *)targets
    targetOperations:(NSArray *)operations compilationDescriptor:(MPSGraphCompilationDescriptor *)descriptor {
    require((!device||([device isKindOfClass:MPSGraphDevice.class]&&device.metalDevice))&&
        (!descriptor||([descriptor isKindOfClass:MPSGraphCompilationDescriptor.class]&&
                       descriptor.optimizationLevel<=MPSGraphOptimizationLevel1)),@"Unsupported graph device or compilation options");
    require(targets.count==1&&!operations.count,@"This GPU graph path compiles one target without side-effect operations");
    MPSGraphTensor *target=targets.firstObject;
    [self mineCheckTensor:target];
    NSUInteger operationCount=0;
    NSMutableSet *seen=[NSMutableSet set];
    NSMutableArray *plan=[NSMutableArray array],*order=[NSMutableArray array];
    collectNodes(target,seen,plan,&operationCount);
    for(MPSGraphTensor *feed in _placeholders)if([seen containsObject:feed]){
        MPSGraphShapedType *type=feeds[feed];
        require([type isKindOfClass:MPSGraphShapedType.class]&&type.dataType==feed.dataType&&[type.shape isEqualToArray:feed.shape],
                @"Graph compile feed type or shape mismatch");
        [order addObject:feed];
    }
    require((operationCount||target->kind==Alias)&&order.count==feeds.count,@"Graph feeds must match the executable graph plan");
    return [[[MPSGraphExecutable alloc] mineInitWithFeeds:order targets:targets plan:plan device:device.metalDevice] autorelease];
}
- (void)dealloc { [_owner release]; [_placeholders release]; [super dealloc]; }
@end
