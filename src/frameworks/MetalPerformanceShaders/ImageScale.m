/* SPDX-License-Identifier: MIT -- original MPS values and actual GPU bilinear/Lanczos slice. */
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <math.h>
#include <limits.h>
const MTLRegion MPSRectNoClip={{0,0,0},{(NSUInteger)-1,(NSUInteger)-1,(NSUInteger)-1}};
BOOL MPSSupportsMTLDevice(id<MTLDevice> device) { return device != nil; }
static void unsupported(NSString *reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
@interface MTLCommandBuffer (MineMPSImageOperation)
- (BOOL)mineEncodeBilinearSource:(MTLTexture *)source destination:(MTLTexture *)destination;
- (BOOL)mineEncodeLanczosSource:(MTLTexture *)source destination:(MTLTexture *)destination;
- (BOOL)mineEncodeGaussianSource:(MTLTexture *)source destination:(MTLTexture *)destination sigma:(float)sigma clamp:(BOOL)clamp;
@end
@implementation MPSKernel {id<MTLDevice> _device;MPSKernelOptions _options;NSString *_label;}
@synthesize device=_device,options=_options,label=_label;
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if(!device){[self release];return nil;}if((self=[super init]))_device=[device retain];return self;
}
- (id)copyWithZone:(NSZone *)zone{MPSKernel *copy=[[[self class]allocWithZone:zone]initWithDevice:_device];copy.options=_options;copy.label=_label;return copy;}
- (void)dealloc{[_device release];[_label release];[super dealloc];}
@end
@implementation MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device{if((self=[super initWithDevice:device])){_clipRect=MPSRectNoClip;_edgeMode=MPSImageEdgeModeZero;}return self;}
- (id)copyWithZone:(NSZone *)zone{MPSUnaryImageKernel *copy=[super copyWithZone:zone];copy.offset=_offset;copy.clipRect=_clipRect;copy.edgeMode=_edgeMode;return copy;}
@end
@implementation MPSImageScale { MPSScaleTransform _transform;BOOL _hasTransform; }
- (instancetype)initWithDevice:(id<MTLDevice>)device{if((self=[super initWithDevice:device]))self.edgeMode=MPSImageEdgeModeClamp;return self;}
- (const MPSScaleTransform *)scaleTransform{return _hasTransform?&_transform:NULL;}
- (void)setScaleTransform:(const MPSScaleTransform *)value{if(value){_transform=*value;_hasTransform=YES;}else _hasTransform=NO;}
- (id)copyWithZone:(NSZone *)zone{MPSImageScale *copy=[super copyWithZone:zone];copy.scaleTransform=self.scaleTransform;return copy;}
@end
@implementation MPSImageGaussianBlur
- (instancetype)initWithDevice:(id<MTLDevice>)device sigma:(float)sigma {
    if (!isfinite(sigma) || sigma<=0 || sigma>1024) { [self release]; return nil; }
    if ((self=[super initWithDevice:device])) _sigma=sigma;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MPSImageGaussianBlur *copy=[[[self class] allocWithZone:zone] initWithDevice:self.device sigma:self.sigma];
    copy.options=self.options; copy.label=self.label; copy.edgeMode=self.edgeMode; copy.offset=self.offset; copy.clipRect=self.clipRect;
    return copy;
}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination {
    MTLRegion clip=self.clipRect; MPSOffset offset=self.offset;
    if (command.device!=self.device || source.device!=self.device || destination.device!=self.device ||
        self.edgeMode>MPSImageEdgeModeClamp || self.options || offset.x || offset.y || offset.z ||
        clip.origin.x || clip.origin.y || clip.origin.z || clip.size.width<destination.width ||
        clip.size.height<destination.height || !clip.size.depth ||
        ![command mineEncodeGaussianSource:source destination:destination sigma:self.sigma clamp:self.edgeMode==MPSImageEdgeModeClamp])
        unsupported(@"The Gaussian filter requires compatible full-size textures and zero offset.");
}
@end
@implementation MPSImageBilinearScale
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination {
    if(![command isKindOfClass:MTLCommandBuffer.class]||![source isKindOfClass:MTLTexture.class]||![destination isKindOfClass:MTLTexture.class]||
       command.device!=self.device||source.device!=self.device||destination.device!=self.device||source.pixelFormat!=destination.pixelFormat||
       (source.pixelFormat!=MTLPixelFormatRGBA8Unorm&&source.pixelFormat!=MTLPixelFormatBGRA8Unorm))
        unsupported(@"Bilinear resampling requires same-device, same-format RGBA8/BGRA8 textures and command");
    MPSOffset offset=self.offset;MTLRegion clip=self.clipRect;
    if(self.options||self.edgeMode!=MPSImageEdgeModeClamp||offset.x||offset.y||offset.z||clip.origin.x||clip.origin.y||clip.origin.z||
       clip.size.width<destination.width||clip.size.height<destination.height||!clip.size.depth)
        unsupported(@"Current bilinear operation supports clamp/full destination, zero offset and no kernel options");
    const MPSScaleTransform *transform=self.scaleTransform;
    if(transform&&(transform->translateX!=0||transform->translateY!=0||
       transform->scaleX!=(double)destination.width/source.width||transform->scaleY!=(double)destination.height/source.height))
        unsupported(@"Current bilinear scale transform must map the complete source to the complete destination");
    if(![command mineEncodeBilinearSource:source destination:destination])unsupported(@"Bilinear GPU command encoding failed");
}
@end
@implementation MPSImageLanczosScale
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination {
    if(![command isKindOfClass:MTLCommandBuffer.class]||![source isKindOfClass:MTLTexture.class]||![destination isKindOfClass:MTLTexture.class]||
       command.device!=self.device||source.device!=self.device||destination.device!=self.device||source.pixelFormat!=destination.pixelFormat||
       (source.pixelFormat!=MTLPixelFormatRGBA8Unorm&&source.pixelFormat!=MTLPixelFormatBGRA8Unorm))
        unsupported(@"Lanczos resampling requires same-device, same-format RGBA8/BGRA8 textures and command");
    MPSOffset offset=self.offset;MTLRegion clip=self.clipRect;
    if(self.options||self.edgeMode!=MPSImageEdgeModeClamp||offset.x||offset.y||offset.z||clip.origin.x||clip.origin.y||clip.origin.z||
       clip.size.width<destination.width||clip.size.height<destination.height||!clip.size.depth)
        unsupported(@"Current Lanczos operation supports clamp/full destination, zero offset and no kernel options");
    const MPSScaleTransform *transform=self.scaleTransform;
    if(transform&&(transform->translateX!=0||transform->translateY!=0||
       transform->scaleX!=(double)destination.width/source.width||transform->scaleY!=(double)destination.height/source.height))
        unsupported(@"Current Lanczos transform must map the complete source to the complete destination");
    if(![command mineEncodeLanczosSource:source destination:destination])unsupported(@"Lanczos GPU command encoding failed");
}
@end
@implementation MPSCNNKernel
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination {unsupported(@"MPSCNNKernel requires a supported concrete GPU operation");}
- (instancetype)initWithDevice:(id<MTLDevice>)device{if((self=[super initWithDevice:device])){_clipRect=MPSRectNoClip;_strideInPixelsX=_strideInPixelsY=1;}return self;}
- (id)copyWithZone:(NSZone *)zone{MPSCNNKernel *copy=[super copyWithZone:zone];copy.offset=_offset;copy.clipRect=_clipRect;copy.strideInPixelsX=_strideInPixelsX;copy.strideInPixelsY=_strideInPixelsY;copy.edgeMode=_edgeMode;copy.destinationFeatureChannelOffset=_destinationFeatureChannelOffset;return copy;}
@end
@implementation MPSCNNConvolutionDescriptor
+ (instancetype)cnnConvolutionDescriptorWithKernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height inputFeatureChannels:(NSUInteger)input outputFeatureChannels:(NSUInteger)output neuronFilter:(id)neuron {
    if(!width||!height||!input||!output)return nil;MPSCNNConvolutionDescriptor *value=[[[self alloc]init]autorelease];
    value.kernelWidth=width;value.kernelHeight=height;value.inputFeatureChannels=input;value.outputFeatureChannels=output;value.neuron=neuron;return value;
}
- (instancetype)init{if((self=[super init]))_strideInPixelsX=_strideInPixelsY=_dilationRateX=_dilationRateY=_groups=1;return self;}
- (id)copyWithZone:(NSZone *)zone{MPSCNNConvolutionDescriptor *copy=[[[self class]allocWithZone:zone]init];copy.kernelWidth=_kernelWidth;copy.kernelHeight=_kernelHeight;copy.inputFeatureChannels=_inputFeatureChannels;copy.outputFeatureChannels=_outputFeatureChannels;copy.strideInPixelsX=_strideInPixelsX;copy.strideInPixelsY=_strideInPixelsY;copy.dilationRateX=_dilationRateX;copy.dilationRateY=_dilationRateY;copy.groups=_groups;copy.neuron=_neuron;return copy;}
- (void)dealloc{[_neuron release];[super dealloc];}
@end
@implementation MPSCNNDepthWiseConvolutionDescriptor
- (instancetype)init{if((self=[super init]))_channelMultiplier=1;return self;}
- (id)copyWithZone:(NSZone *)zone{MPSCNNDepthWiseConvolutionDescriptor *copy=[super copyWithZone:zone];copy.channelMultiplier=_channelMultiplier;return copy;}
@end
@implementation MPSImageDescriptor
+ (instancetype)imageDescriptorWithChannelFormat:(MPSImageFeatureChannelFormat)format width:(NSUInteger)width height:(NSUInteger)height featureChannels:(NSUInteger)channels {
    return [self imageDescriptorWithChannelFormat:format width:width height:height featureChannels:channels numberOfImages:1 usage:3];
}
+ (instancetype)imageDescriptorWithChannelFormat:(MPSImageFeatureChannelFormat)format width:(NSUInteger)width height:(NSUInteger)height featureChannels:(NSUInteger)channels numberOfImages:(NSUInteger)images usage:(NSUInteger)usage {
    if(format<1||format>4||!width||!height||!channels||!images)return nil;
    MPSImageDescriptor *value=[[[self alloc]init]autorelease];value.channelFormat=format;value.width=width;value.height=height;value.featureChannels=channels;value.numberOfImages=images;value.usage=usage;return value;
}
- (instancetype)init{if((self=[super init])){_numberOfImages=1;_usage=3;_storageMode=2;}return self;}
- (id)copyWithZone:(NSZone *)zone{MPSImageDescriptor *copy=[[[self class]allocWithZone:zone]init];copy.channelFormat=_channelFormat;copy.width=_width;copy.height=_height;copy.featureChannels=_featureChannels;copy.numberOfImages=_numberOfImages;copy.usage=_usage;copy.storageMode=_storageMode;return copy;}
@end
@implementation MPSImage
@synthesize texture=_texture,device=_imageDevice,label=_label;
- (instancetype)initWithTexture:(MTLTexture *)texture featureChannels:(NSUInteger)channels {
    if(![texture isKindOfClass:MTLTexture.class]||!channels||channels>INT32_MAX){[self release];return nil;}
    NSUInteger slices=channels/4+(channels%4!=0),images=1;
    if(texture.pixelFormat==MTLPixelFormatRGBA32Float||texture.pixelFormat==MTLPixelFormatRGBA16Float){
      BOOL half=texture.pixelFormat==MTLPixelFormatRGBA16Float;
      if((texture.textureType!=MTLTextureType2DArray&&(half||texture.textureType!=MTLTextureType2D))||!texture.arrayLength||texture.arrayLength%slices){[self release];return nil;}
      images=texture.arrayLength/slices;
    }
    else if(channels!=4||(texture.pixelFormat!=70&&texture.pixelFormat!=80)){[self release];return nil;}
    if((self=[super init])){_texture=[texture retain];_imageDevice=[texture.device retain];_channels=channels;_images=images;}return self;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device imageDescriptor:(MPSImageDescriptor *)descriptor {
    if(!device||![descriptor isKindOfClass:MPSImageDescriptor.class]||!descriptor.width||!descriptor.height||!descriptor.featureChannels||!descriptor.numberOfImages||descriptor.featureChannels>INT32_MAX||descriptor.numberOfImages>INT32_MAX||(descriptor.usage&~7u)){[self release];return nil;}
    if(descriptor.channelFormat==MPSImageFeatureChannelFormatFloat32||descriptor.channelFormat==MPSImageFeatureChannelFormatFloat16){
      uint64_t layers=(descriptor.featureChannels/4+(descriptor.featureChannels%4!=0))*(uint64_t)descriptor.numberOfImages;
      if(descriptor.storageMode!=2||layers>UINT32_MAX||(descriptor.usage&~3u)){[self release];return nil;}
      BOOL half=descriptor.channelFormat==MPSImageFeatureChannelFormatFloat16;
      MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:half?MTLPixelFormatRGBA16Float:MTLPixelFormatRGBA32Float width:descriptor.width height:descriptor.height mipmapped:NO];d.arrayLength=layers;d.textureType=layers==1&&!half?MTLTextureType2D:MTLTextureType2DArray;d.storageMode=2;d.usage=descriptor.usage;
      MTLTexture *texture=[device newTextureWithDescriptor:d];if(!texture){[self release];return nil;}self=[self initWithTexture:texture featureChannels:descriptor.featureChannels];[texture release];return self;
    }
    if(descriptor.channelFormat!=MPSImageFeatureChannelFormatUnorm8||descriptor.featureChannels!=4||descriptor.numberOfImages!=1||descriptor.storageMode!=0){[self release];return nil;}
    NSDictionary *properties=@{@"IOSurfaceWidth":@(descriptor.width),@"IOSurfaceHeight":@(descriptor.height),@"IOSurfaceBytesPerElement":@4,@"IOSurfacePixelFormat":@(0x52474241U)};
    IOSurfaceRef surface=IOSurfaceCreate((CFDictionaryRef)properties);if(!surface){[self release];return nil;}
    MTLTextureDescriptor *textureDescriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:70 width:descriptor.width height:descriptor.height mipmapped:NO];textureDescriptor.usage=descriptor.usage|4;textureDescriptor.storageMode=0;
    MTLTexture *texture=[device newTextureWithDescriptor:textureDescriptor iosurface:surface plane:0];CFRelease(surface);
    if(!texture){[self release];return nil;}self=[self initWithTexture:texture featureChannels:4];[texture release];return self;
}
- (NSUInteger)width{return _texture.width;}- (NSUInteger)height{return _texture.height;}
- (NSUInteger)featureChannels{return _channels;}- (NSUInteger)numberOfImages{return _images;}
- (MPSImageFeatureChannelFormat)featureChannelFormat{
    if(_texture.pixelFormat==MTLPixelFormatRGBA32Float)return MPSImageFeatureChannelFormatFloat32;
    if(_texture.pixelFormat==MTLPixelFormatRGBA16Float)return MPSImageFeatureChannelFormatFloat16;
    return MPSImageFeatureChannelFormatUnorm8;
}
- (void)dealloc{[_texture release];[_imageDevice release];[_label release];[super dealloc];}
@end
@implementation MPSTemporaryImage { MTLCommandBuffer *_command;NSUInteger _readCount; }
+ (instancetype)temporaryImageWithCommandBuffer:(MTLCommandBuffer *)command imageDescriptor:(MPSImageDescriptor *)descriptor {
    if(![command isKindOfClass:MTLCommandBuffer.class])return nil;MPSTemporaryImage *image=[[[self alloc]initWithDevice:command.device imageDescriptor:descriptor]autorelease];
    if(image){image->_command=[command retain];image->_readCount=1;}return image;
}
- (NSUInteger)readCount{return _readCount;}
- (void)setReadCount:(NSUInteger)value{_readCount=value;if(!value){[_texture release];_texture=nil;}}
- (void)dealloc{[_command release];[super dealloc];}
@end
@implementation MPSImageConvolution { NSUInteger _kernelWidth, _kernelHeight; float _bias; NSData *_weights; }
@synthesize kernelWidth=_kernelWidth, kernelHeight=_kernelHeight, bias=_bias;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height weights:(const float *)weights {
    if (!device || !width || !height || !weights) { [self release]; return nil; }
    if ((self = [super initWithDevice:device])) {
        _kernelWidth = width; _kernelHeight = height;
        _weights = [[NSData alloc] initWithBytes:weights length:width * height * sizeof(float)];
    }
    return self;
}
- (void)dealloc { [_weights release]; [super dealloc]; }
@end
@implementation MPSMatrixDescriptor
+ (size_t)rowBytesForColumns:(NSUInteger)columns dataType:(MPSDataType)dataType {
    size_t elem = (dataType & 0xFFu) / 8u;
    if (!elem) elem = sizeof(float);
    return ((columns * elem + 15u) & ~(size_t)15u);
}
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)rowBytes dataType:(MPSDataType)dataType {
    return [self matrixDescriptorWithRows:rows columns:columns matrices:1 rowBytes:rowBytes matrixBytes:rows * rowBytes dataType:dataType];
}
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns matrices:(NSUInteger)matrices rowBytes:(NSUInteger)rowBytes matrixBytes:(NSUInteger)matrixBytes dataType:(MPSDataType)dataType {
    MPSMatrixDescriptor *d = [[[self alloc] init] autorelease];
    d.rows = rows; d.columns = columns; d.matrices = matrices; d.rowBytes = rowBytes; d.matrixBytes = matrixBytes; d.dataType = dataType;
    return d;
}
@end
@implementation MPSMatrix {
    id<MTLDevice> _device; MTLBuffer *_data;
    NSUInteger _rows, _columns, _matrices, _rowBytes, _matrixBytes, _offset;
    MPSDataType _dataType;
}
@synthesize device=_device, data=_data, rows=_rows, columns=_columns, matrices=_matrices, rowBytes=_rowBytes, matrixBytes=_matrixBytes, offset=_offset, dataType=_dataType;
- (instancetype)initWithBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset descriptor:(MPSMatrixDescriptor *)descriptor {
    if (!buffer || !descriptor) { [self release]; return nil; }
    if ((self = [super init])) {
        _data = [buffer retain];
        _device = [[(id)buffer device] retain];
        _offset = offset; _rows = descriptor.rows; _columns = descriptor.columns;
        _matrices = descriptor.matrices ?: 1; _rowBytes = descriptor.rowBytes;
        _matrixBytes = descriptor.matrixBytes; _dataType = descriptor.dataType;
    }
    return self;
}
- (instancetype)initWithBuffer:(MTLBuffer *)buffer descriptor:(MPSMatrixDescriptor *)descriptor {
    return [self initWithBuffer:buffer offset:0 descriptor:descriptor];
}
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSMatrixDescriptor *)descriptor {
    if (!device || !descriptor) { [self release]; return nil; }
    NSUInteger len = (descriptor.matrices ?: 1) * (descriptor.matrixBytes ?: descriptor.rows * descriptor.rowBytes);
    if (!len) len = 4;
    MTLBuffer *buf = [device newBufferWithLength:len options:MTLResourceStorageModeShared];
    self = [self initWithBuffer:buf offset:0 descriptor:descriptor];
    [buf release];
    return self;
}
- (void)dealloc { [_data release]; [_device release]; [super dealloc]; }
@end
@implementation MPSMatrixMultiplication {
    BOOL _transposeLeft, _transposeRight;
    NSUInteger _resultRows, _resultColumns, _interiorColumns;
    double _alpha, _beta;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device transposeLeft:(BOOL)transposeLeft transposeRight:(BOOL)transposeRight resultRows:(NSUInteger)resultRows resultColumns:(NSUInteger)resultColumns interiorColumns:(NSUInteger)interiorColumns alpha:(double)alpha beta:(double)beta {
    if ((self = [super initWithDevice:device])) {
        _transposeLeft = transposeLeft; _transposeRight = transposeRight;
        _resultRows = resultRows; _resultColumns = resultColumns; _interiorColumns = interiorColumns;
        _alpha = alpha; _beta = beta; _batchSize = NSUIntegerMax;
    }
    return self;
}
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer leftMatrix:(MPSMatrix *)leftMatrix rightMatrix:(MPSMatrix *)rightMatrix resultMatrix:(MPSMatrix *)resultMatrix {
    (void)commandBuffer; (void)leftMatrix; (void)rightMatrix; (void)resultMatrix;
    unsupported(@"MPSMatrixMultiplication GPU encoding is not yet implemented");
}
@end
