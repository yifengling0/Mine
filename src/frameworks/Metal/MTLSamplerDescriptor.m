/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
#include <float.h>

@implementation MTLSamplerDescriptor
@synthesize minFilter=_minFilter, magFilter=_magFilter, mipFilter=_mipFilter,
            sAddressMode=_sAddressMode, tAddressMode=_tAddressMode, rAddressMode=_rAddressMode,
            compareFunction=_compareFunction, maxAnisotropy=_maxAnisotropy, borderColor=_borderColor,
            lodMinClamp=_lodMinClamp, lodMaxClamp=_lodMaxClamp,
            normalizedCoordinates=_normalizedCoordinates,
            supportArgumentBuffers=_supportArgumentBuffers, lodAverage=_lodAverage,
            label=_label;
- (instancetype)init {
    if ((self=[super init])) {
        _normalizedCoordinates=YES;
        _maxAnisotropy=1;
        _lodMinClamp=0.0f;
        _lodMaxClamp=FLT_MAX;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLSamplerDescriptor *copy=[[[self class] allocWithZone:zone] init];
    copy.minFilter=_minFilter; copy.magFilter=_magFilter; copy.mipFilter=_mipFilter;
    copy.sAddressMode=_sAddressMode; copy.tAddressMode=_tAddressMode; copy.rAddressMode=_rAddressMode;
    copy.compareFunction=_compareFunction; copy.maxAnisotropy=_maxAnisotropy; copy.borderColor=_borderColor;
    copy.lodMinClamp=_lodMinClamp; copy.lodMaxClamp=_lodMaxClamp;
    copy.normalizedCoordinates=_normalizedCoordinates;
    copy.supportArgumentBuffers=_supportArgumentBuffers; copy.lodAverage=_lodAverage;
    copy.label=_label;
    return copy;
}
- (void)dealloc {
    [_label release];
    [super dealloc];
}
@end
