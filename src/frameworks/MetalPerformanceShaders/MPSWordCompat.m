/* SPDX-License-Identifier: MIT -- MPSImageAreaMax, MPSImageAreaMin & MPSImageBox compat classes. */
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>

@interface MPSImageAreaMax : MPSUnaryImageKernel {
    NSUInteger _kernelWidth, _kernelHeight;
}
@property (readonly) NSUInteger kernelWidth;
@property (readonly) NSUInteger kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight;
@end
@implementation MPSImageAreaMax
@synthesize kernelWidth = _kernelWidth, kernelHeight = _kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kw kernelHeight:(NSUInteger)kh {
    if ((self = [super initWithDevice:device])) { _kernelWidth = kw; _kernelHeight = kh; }
    return self;
}
@end

@interface MPSImageAreaMin : MPSImageAreaMax
@end
@implementation MPSImageAreaMin
@end

@interface MPSImageBox : MPSUnaryImageKernel {
    NSUInteger _kernelWidth, _kernelHeight;
}
@property (readonly) NSUInteger kernelWidth;
@property (readonly) NSUInteger kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kernelWidth kernelHeight:(NSUInteger)kernelHeight;
@end
@implementation MPSImageBox
@synthesize kernelWidth = _kernelWidth, kernelHeight = _kernelHeight;
- (instancetype)initWithDevice:(id<MTLDevice>)device kernelWidth:(NSUInteger)kw kernelHeight:(NSUInteger)kh {
    if ((self = [super initWithDevice:device])) { _kernelWidth = kw; _kernelHeight = kh; }
    return self;
}
@end
