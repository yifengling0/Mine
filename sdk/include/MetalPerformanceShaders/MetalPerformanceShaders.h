/* SPDX-License-Identifier: MIT -- authored MPS image/shape and bilinear interface slice. */
#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
typedef struct MPSOffset { NSInteger x,y,z; } MPSOffset;
typedef struct MPSScaleTransform { double scaleX,scaleY,translateX,translateY; } MPSScaleTransform;
typedef struct MPSImageCoordinate {NSInteger x,y,channel;} MPSImageCoordinate;
typedef NSUInteger MPSKernelOptions,MPSImageEdgeMode,MPSImageFeatureChannelFormat;
enum { MPSKernelOptionsNone=0,MPSImageEdgeModeZero=0,MPSImageEdgeModeClamp=1,
       MPSImageFeatureChannelFormatNone=0,MPSImageFeatureChannelFormatUnorm8=1,
       MPSImageFeatureChannelFormatUnorm16=2,MPSImageFeatureChannelFormatFloat16=3,
       MPSImageFeatureChannelFormatFloat32=4 };
FOUNDATION_EXPORT const MTLRegion MPSRectNoClip;
FOUNDATION_EXPORT BOOL MPSSupportsMTLDevice(id<MTLDevice> device);
@interface MPSKernel:NSObject<NSCopying>
- (instancetype)initWithDevice:(id<MTLDevice>)device;
@property(readonly,retain)id<MTLDevice> device;
@property MPSKernelOptions options;
@property(copy)NSString *label;
@end
@interface MPSUnaryImageKernel:MPSKernel
@property MPSOffset offset;
@property MTLRegion clipRect;
@property MPSImageEdgeMode edgeMode;
@end
@interface MPSImageScale:MPSUnaryImageKernel
@property const MPSScaleTransform *scaleTransform;
@end
@interface MPSImageGaussianBlur:MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device sigma:(float)sigma;
@property(readonly) float sigma;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination;
@end
@interface MPSImageBilinearScale:MPSImageScale
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination;
@end
@interface MPSImageLanczosScale:MPSImageScale
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceTexture:(MTLTexture *)source destinationTexture:(MTLTexture *)destination;
@end
@class MPSImage;
@interface MPSCNNKernel:MPSKernel
@property MPSOffset offset;
@property MTLRegion clipRect;
@property NSUInteger strideInPixelsX,strideInPixelsY;
@property MPSImageEdgeMode edgeMode;
@property NSUInteger destinationFeatureChannelOffset;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source destinationImage:(MPSImage *)destination;
@end
@interface MPSCNNConvolutionDescriptor:NSObject<NSCopying>
+ (instancetype)cnnConvolutionDescriptorWithKernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height inputFeatureChannels:(NSUInteger)input outputFeatureChannels:(NSUInteger)output neuronFilter:(id)neuron;
@property NSUInteger kernelWidth,kernelHeight,inputFeatureChannels,outputFeatureChannels;
@property NSUInteger strideInPixelsX,strideInPixelsY,dilationRateX,dilationRateY,groups;
@property(retain)id neuron;
@end
@interface MPSCNNDepthWiseConvolutionDescriptor:MPSCNNConvolutionDescriptor
@property NSUInteger channelMultiplier;
@end
@interface MPSImageDescriptor:NSObject<NSCopying>
+ (instancetype)imageDescriptorWithChannelFormat:(MPSImageFeatureChannelFormat)format width:(NSUInteger)width height:(NSUInteger)height featureChannels:(NSUInteger)channels;
+ (instancetype)imageDescriptorWithChannelFormat:(MPSImageFeatureChannelFormat)format width:(NSUInteger)width height:(NSUInteger)height featureChannels:(NSUInteger)channels numberOfImages:(NSUInteger)images usage:(NSUInteger)usage;
@property MPSImageFeatureChannelFormat channelFormat;
@property NSUInteger width,height,featureChannels,numberOfImages,usage,storageMode;
@end
@interface MPSImage:NSObject {
@protected MTLTexture *_texture;NSUInteger _channels,_images;id<MTLDevice> _imageDevice;NSString *_label;
}
- (instancetype)initWithTexture:(MTLTexture *)texture featureChannels:(NSUInteger)channels;
- (instancetype)initWithDevice:(id<MTLDevice>)device imageDescriptor:(MPSImageDescriptor *)descriptor;
@property(readonly,retain)MTLTexture *texture;
@property(readonly,retain)id<MTLDevice> device;
@property(readonly)NSUInteger width,height,featureChannels,numberOfImages;
@property(readonly)MPSImageFeatureChannelFormat featureChannelFormat;
@property(copy)NSString *label;
@end
@interface MPSTemporaryImage:MPSImage
+ (instancetype)temporaryImageWithCommandBuffer:(MTLCommandBuffer *)command imageDescriptor:(MPSImageDescriptor *)descriptor;
@property NSUInteger readCount;
@end

@interface MPSCNNNeuron:MPSCNNKernel
@property(readonly)float a,b;
@end
@interface MPSCNNNeuronReLU:MPSCNNNeuron
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a;
@end
@interface MPSCNNNeuronReLUN:MPSCNNNeuron
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a b:(float)b;
@end
@interface MPSCNNNeuronSigmoid:MPSCNNNeuron
@end
@interface MPSCNNNeuronTanH:MPSCNNNeuron
- (instancetype)initWithDevice:(id<MTLDevice>)device a:(float)a b:(float)b;
@end
@interface MPSCNNPooling:MPSCNNKernel
@property(readonly)NSUInteger kernelWidth,kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height strideInPixelsX:(NSUInteger)x strideInPixelsY:(NSUInteger)y;
@end
@interface MPSCNNPoolingMax:MPSCNNPooling @end
@interface MPSCNNPoolingAverage:MPSCNNPooling @end
@interface MPSNNPad:MPSCNNKernel
@property MPSImageCoordinate paddingSizeBefore,paddingSizeAfter;
@property float fillValue;
- (instancetype)initWithDevice:(id<MTLDevice>)device paddingSizeBefore:(MPSImageCoordinate)before paddingSizeAfter:(MPSImageCoordinate)after;
- (instancetype)initWithDevice:(id<MTLDevice>)device paddingSizeBefore:(MPSImageCoordinate)before paddingSizeAfter:(MPSImageCoordinate)after fillValueArray:(NSData *)values;
@end

typedef uint32_t MPSDataType,MPSCNNConvolutionWeightsLayout,MPSCNNWeightsQuantizationType;
typedef NSUInteger MPSCNNConvolutionFlags;
enum {MPSDataTypeFloat16=0x10000010u,MPSDataTypeFloat32=0x10000020u,MPSDataTypeInt32=0x20000020u,MPSCNNConvolutionWeightsLayoutOHWI=0,MPSCNNConvolutionFlagsNone=0};
typedef NSArray<NSNumber *> MPSShape;
@interface MPSNDArrayDescriptor : NSObject
+ (instancetype)descriptorWithDataType:(MPSDataType)dataType shape:(MPSShape *)shape;
@property(readonly) MPSDataType dataType;
@property(readonly) NSUInteger numberOfDimensions;
- (MPSShape *)getShape;
@end
@interface MPSNDArray : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSNDArrayDescriptor *)descriptor;
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) MPSDataType dataType;
@property(readonly) NSUInteger numberOfDimensions;
- (void)readBytes:(void *)buffer strideBytes:(NSInteger *)strideBytesPerDimension;
- (void)writeBytes:(const void *)buffer strideBytes:(NSInteger *)strideBytesPerDimension;
@end
@protocol MPSCNNConvolutionDataSource <NSObject,NSCopying>
- (MPSDataType)dataType;
- (MPSCNNConvolutionDescriptor *)descriptor;
- (void *)weights;
- (float *)biasTerms;
- (BOOL)load;
- (void)purge;
- (NSString *)label;
@optional
- (MPSDataType)kernelWeightsDataType;
- (MPSCNNConvolutionWeightsLayout)weightsLayout;
- (MPSCNNWeightsQuantizationType)weightsQuantizationType;
@end
@interface MPSCNNConvolution:MPSCNNKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device convolutionDescriptor:(MPSCNNConvolutionDescriptor *)descriptor kernelWeights:(const float *)weights biasTerms:(const float *)bias flags:(MPSCNNConvolutionFlags)flags;
- (instancetype)initWithDevice:(id<MTLDevice>)device weights:(id<MPSCNNConvolutionDataSource>)weights;
@property(readonly)NSUInteger inputFeatureChannels,outputFeatureChannels,groups,kernelWidth,kernelHeight;
@property(readonly,retain)id<MPSCNNConvolutionDataSource> dataSource;
@property(readonly,retain)MPSCNNNeuron *neuron;
- (void)reloadWeightsAndBiasesFromDataSource;
@end
@interface MPSCNNConvolutionTranspose:MPSCNNKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device weights:(id<MPSCNNConvolutionDataSource>)weights;
@property(readonly)NSUInteger inputFeatureChannels,outputFeatureChannels,groups,kernelWidth,kernelHeight;
@property(readonly,retain)id<MPSCNNConvolutionDataSource> dataSource;
@property NSInteger kernelOffsetX,kernelOffsetY;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)command sourceImage:(MPSImage *)source convolutionGradientState:(id)state destinationImage:(MPSImage *)destination;
- (void)reloadWeightsAndBiasesFromDataSource;
@end
@interface MPSImageConvolution:MPSUnaryImageKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)width kernelHeight:(NSUInteger)height weights:(const float *)weights;
@property(readonly) NSUInteger kernelWidth, kernelHeight;
@property float bias;
@end
@interface MPSMatrixDescriptor:NSObject
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns rowBytes:(NSUInteger)rowBytes dataType:(MPSDataType)dataType;
+ (instancetype)matrixDescriptorWithRows:(NSUInteger)rows columns:(NSUInteger)columns matrices:(NSUInteger)matrices rowBytes:(NSUInteger)rowBytes matrixBytes:(NSUInteger)matrixBytes dataType:(MPSDataType)dataType;
+ (size_t)rowBytesForColumns:(NSUInteger)columns dataType:(MPSDataType)dataType;
@property NSUInteger rows, columns, matrices, rowBytes, matrixBytes;
@property MPSDataType dataType;
@end
@interface MPSMatrix:NSObject
- (instancetype)initWithBuffer:(MTLBuffer *)buffer descriptor:(MPSMatrixDescriptor *)descriptor;
- (instancetype)initWithBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset descriptor:(MPSMatrixDescriptor *)descriptor;
- (instancetype)initWithDevice:(id<MTLDevice>)device descriptor:(MPSMatrixDescriptor *)descriptor;
@property(readonly,retain) id<MTLDevice> device;
@property(readonly) NSUInteger rows, columns, matrices, rowBytes, matrixBytes, offset;
@property(readonly) MPSDataType dataType;
@property(readonly,retain) MTLBuffer *data;
@end
@interface MPSMatrixMultiplication:MPSKernel
- (instancetype)initWithDevice:(id<MTLDevice>)device transposeLeft:(BOOL)transposeLeft transposeRight:(BOOL)transposeRight resultRows:(NSUInteger)resultRows resultColumns:(NSUInteger)resultColumns interiorColumns:(NSUInteger)interiorColumns alpha:(double)alpha beta:(double)beta;
- (void)encodeToCommandBuffer:(MTLCommandBuffer *)commandBuffer leftMatrix:(MPSMatrix *)leftMatrix rightMatrix:(MPSMatrix *)rightMatrix resultMatrix:(MPSMatrix *)resultMatrix;
@property MTLOrigin resultMatrixOrigin, leftMatrixOrigin, rightMatrixOrigin;
@property NSUInteger batchStart, batchSize;
@end
