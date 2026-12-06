/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
@implementation MTLDepthStencilDescriptor
@synthesize depthCompareFunction=_depthCompareFunction, depthWriteEnabled=_depthWriteEnabled,
            frontFaceStencil=_frontFaceStencil, backFaceStencil=_backFaceStencil, label=_label;
- (instancetype)init {
    if ((self=[super init])) {
        _depthCompareFunction=7;
        _depthWriteEnabled=NO;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLDepthStencilDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.depthCompareFunction=_depthCompareFunction;
    copy.depthWriteEnabled=_depthWriteEnabled;
    copy.frontFaceStencil=_frontFaceStencil;
    copy.backFaceStencil=_backFaceStencil;
    copy.label=_label;
    return copy;
}
- (void)dealloc {
    [_frontFaceStencil release];
    [_backFaceStencil release];
    [_label release];
    [super dealloc];
}
@end
