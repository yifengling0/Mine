/* SPDX-License-Identifier: MIT */
#pragma once
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>

typedef NSUInteger MPSGraphPaddingStyle, MPSGraphTensorNamedDataLayout, MPSGraphOptimization;
enum { MPSGraphPaddingStyleExplicit=0, MPSGraphPaddingStyleTF_VALID=1 };
enum { MPSGraphTensorNamedDataLayoutNCHW=0, MPSGraphTensorNamedDataLayoutOIHW=2,
       MPSGraphTensorNamedDataLayoutHWIO=3 };
enum { MPSGraphOptimizationLevel0=0, MPSGraphOptimizationLevel1=1 };

@interface MPSGraphObject : NSObject
@end
@interface MPSGraphType : MPSGraphObject
@end
@interface MPSGraphShapedType : MPSGraphType
- (instancetype)initWithShape:(MPSShape *)shape dataType:(MPSDataType)dataType;
@property(readonly,copy) MPSShape *shape;
@property(readonly) MPSDataType dataType;
- (BOOL)isEqualTo:(MPSGraphShapedType *)type;
@end
@interface MPSGraphDevice : MPSGraphObject
+ (instancetype)deviceWithMTLDevice:(id<MTLDevice>)device;
@property(readonly,retain) id<MTLDevice> metalDevice;
@end
@interface MPSGraphCompilationDescriptor : MPSGraphObject <NSCopying>
@property MPSGraphOptimization optimizationLevel;
@property BOOL waitForCompilationCompletion;
@end
@interface MPSGraphTensor : MPSGraphObject <NSCopying>
@property(readonly,copy) MPSShape *shape;
@property(readonly) MPSDataType dataType;
@property(readonly,copy) NSString *name;
@end
@interface MPSGraphTensorData : MPSGraphObject
- (instancetype)initWithMPSNDArray:(MPSNDArray *)array;
- (MPSNDArray *)mpsndarray;
@property(readonly,copy) MPSShape *shape;
@property(readonly) MPSDataType dataType;
@end
@interface MPSGraphConvolution2DOpDescriptor : MPSGraphObject <NSCopying>
+ (instancetype)descriptorWithStrideInX:(NSUInteger)x strideInY:(NSUInteger)y
    dilationRateInX:(NSUInteger)dx dilationRateInY:(NSUInteger)dy groups:(NSUInteger)groups
    paddingLeft:(NSUInteger)left paddingRight:(NSUInteger)right paddingTop:(NSUInteger)top paddingBottom:(NSUInteger)bottom
    paddingStyle:(MPSGraphPaddingStyle)padding dataLayout:(MPSGraphTensorNamedDataLayout)data
    weightsLayout:(MPSGraphTensorNamedDataLayout)weights;
@property NSUInteger strideInX,strideInY,dilationRateInX,dilationRateInY,groups;
@property NSUInteger paddingLeft,paddingRight,paddingTop,paddingBottom;
@property MPSGraphPaddingStyle paddingStyle;
@property MPSGraphTensorNamedDataLayout dataLayout,weightsLayout;
@end
@interface MPSGraphPooling4DOpDescriptor : MPSGraphObject <NSCopying>
+ (instancetype)descriptorWithKernelSizes:(NSArray<NSNumber *> *)kernelSizes strides:(NSArray<NSNumber *> *)strides
    dilationRates:(NSArray<NSNumber *> *)dilationRates paddingValues:(NSArray<NSNumber *> *)paddingValues
    paddingStyle:(MPSGraphPaddingStyle)paddingStyle;
@property(copy) NSArray<NSNumber *> *kernelSizes,*strides,*dilationRates,*paddingValues;
@property MPSGraphPaddingStyle paddingStyle;
@property BOOL ceilMode,includeZeroPadToAverage;
@end
@interface MPSGraphDepthwiseConvolution2DOpDescriptor : MPSGraphObject <NSCopying>
+ (instancetype)descriptorWithDataLayout:(MPSGraphTensorNamedDataLayout)dataLayout weightsLayout:(MPSGraphTensorNamedDataLayout)weightsLayout;
@property NSUInteger strideInX,strideInY,dilationRateInX,dilationRateInY;
@property NSUInteger paddingLeft,paddingRight,paddingTop,paddingBottom;
@property MPSGraphPaddingStyle paddingStyle;
@property MPSGraphTensorNamedDataLayout dataLayout,weightsLayout;
@property NSUInteger channelMultiplier;
@end
@interface MPSGraphPooling2DOpDescriptor : MPSGraphObject <NSCopying>
+ (instancetype)descriptorWithKernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight
    strideInX:(NSUInteger)strideInX strideInY:(NSUInteger)strideInY
    dilationRateInX:(NSUInteger)dilationRateInX dilationRateInY:(NSUInteger)dilationRateInY
    paddingLeft:(NSUInteger)paddingLeft paddingRight:(NSUInteger)paddingRight
    paddingTop:(NSUInteger)paddingTop paddingBottom:(NSUInteger)paddingBottom
    paddingStyle:(MPSGraphPaddingStyle)paddingStyle dataLayout:(MPSGraphTensorNamedDataLayout)dataLayout;
@property NSUInteger kernelWidth,kernelHeight,strideInX,strideInY,dilationRateInX,dilationRateInY;
@property NSUInteger paddingLeft,paddingRight,paddingTop,paddingBottom;
@property MPSGraphPaddingStyle paddingStyle;
@property MPSGraphTensorNamedDataLayout dataLayout;
@property BOOL ceilMode,includeZeroPadToAverage;
@end
@interface MPSGraphExecutionDescriptor : MPSGraphObject <NSCopying>
@property(copy) id scheduledHandler;
@property(copy) id completionHandler;
@property BOOL waitUntilCompleted;
@property(copy) MPSGraphCompilationDescriptor *compilationDescriptor;
@end

@class MPSGraphOperation, MPSGraphExecutableExecutionDescriptor;
@interface MPSGraphExecutable : MPSGraphObject
@property(readonly,copy) NSArray<MPSGraphTensor *> *feedTensors,*targetTensors;
- (NSArray<MPSGraphTensorData *> *)runWithMTLCommandQueue:(id<MTLCommandQueue>)queue
    inputsArray:(NSArray<MPSGraphTensorData *> *)inputs resultsArray:(NSArray<MPSGraphTensorData *> *)results
    executionDescriptor:(MPSGraphExecutableExecutionDescriptor *)descriptor;
@end
@interface MPSGraph : MPSGraphObject
@property(readonly,copy) NSArray<MPSGraphTensor *> *placeholderTensors;
- (MPSGraphTensor *)placeholderWithShape:(MPSShape *)shape dataType:(MPSDataType)type name:(NSString *)name;
- (MPSGraphTensor *)constantWithData:(NSData *)data shape:(MPSShape *)shape dataType:(MPSDataType)type;
- (MPSGraphTensor *)constantWithScalar:(double)scalar shape:(MPSShape *)shape dataType:(MPSDataType)type;
- (MPSGraphTensor *)reshapeTensor:(MPSGraphTensor *)tensor withShape:(MPSShape *)shape name:(NSString *)name;
- (MPSGraphTensor *)reshapeTensor:(MPSGraphTensor *)tensor withShapeTensor:(MPSGraphTensor *)shapeTensor name:(NSString *)name;
- (MPSGraphTensor *)transposeTensor:(MPSGraphTensor *)tensor dimension:(NSInteger)first
    withDimension:(NSInteger)second name:(NSString *)name;
- (MPSGraphTensor *)additionWithPrimaryTensor:(MPSGraphTensor *)primary secondaryTensor:(MPSGraphTensor *)secondary name:(NSString *)name;
- (MPSGraphTensor *)multiplicationWithPrimaryTensor:(MPSGraphTensor *)primary secondaryTensor:(MPSGraphTensor *)secondary name:(NSString *)name;
- (MPSGraphTensor *)matrixMultiplicationWithPrimaryTensor:(MPSGraphTensor *)primary
    secondaryTensor:(MPSGraphTensor *)secondary name:(NSString *)name;
- (MPSGraphTensor *)castTensor:(MPSGraphTensor *)tensor toType:(MPSDataType)type name:(NSString *)name;
- (MPSGraphTensor *)reLUWithTensor:(MPSGraphTensor *)tensor name:(NSString *)name;
- (MPSGraphTensor *)sigmoidWithTensor:(MPSGraphTensor *)tensor name:(NSString *)name;
- (MPSGraphTensor *)convolution2DWithSourceTensor:(MPSGraphTensor *)source weightsTensor:(MPSGraphTensor *)weights
    descriptor:(MPSGraphConvolution2DOpDescriptor *)descriptor name:(NSString *)name;
- (MPSGraphTensor *)maxPooling4DWithSourceTensor:(MPSGraphTensor *)source
    descriptor:(MPSGraphPooling4DOpDescriptor *)descriptor name:(NSString *)name;
- (MPSGraphExecutable *)compileWithDevice:(MPSGraphDevice *)device
    feeds:(NSDictionary<MPSGraphTensor *,MPSGraphShapedType *> *)feeds targetTensors:(NSArray<MPSGraphTensor *> *)targets
    targetOperations:(NSArray<MPSGraphOperation *> *)operations compilationDescriptor:(MPSGraphCompilationDescriptor *)descriptor;
@end
