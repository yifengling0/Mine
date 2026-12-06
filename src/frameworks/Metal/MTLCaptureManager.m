/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>

MTLCommonCounter MTLCommonCounterTimestamp = @"timestamp";
MTLCommonCounterSet MTLCommonCounterSetTimestamp = @"timestamp";
NSErrorDomain const MTLCounterErrorDomain = @"MTLCounterErrorDomain";
NSErrorDomain const MTLCaptureErrorDomain = @"MTLCaptureErrorDomain";

@implementation MTLCounterSampleBufferDescriptor
- (id)copyWithZone:(NSZone *)zone {
    MTLCounterSampleBufferDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.counterSet = self.counterSet;
    copy.label = self.label;
    copy.storageMode = self.storageMode;
    copy.sampleCount = self.sampleCount;
    return copy;
}
- (void)dealloc {
    [_counterSet release];
    [_label release];
    [super dealloc];
}
@end

@implementation MTLCaptureDescriptor
- (instancetype)init {
    if ((self = [super init])) _destination = MTLCaptureDestinationDeveloperTools;
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    MTLCaptureDescriptor *copy = [[[self class] allocWithZone:zone] init];
    copy.captureObject = self.captureObject;
    copy.destination = self.destination;
    copy.outputURL = self.outputURL;
    return copy;
}
- (void)dealloc {
    [_captureObject release];
    [_outputURL release];
    [super dealloc];
}
@end

@implementation MTLCaptureManager
+ (instancetype)sharedCaptureManager { static MTLCaptureManager *manager; @synchronized(self) { if (!manager) manager = [self new]; } return manager; }
- (id)newCaptureScopeWithCommandQueue:(id)queue { (void)queue; return nil; }
- (BOOL)supportsDestination:(MTLCaptureDestination)destination { (void)destination; return NO; }
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)descriptor error:(NSError **)error {
    const BOOL valid = descriptor.captureObject &&
        (descriptor.destination == MTLCaptureDestinationDeveloperTools ||
         (descriptor.destination == MTLCaptureDestinationGPUTraceDocument && descriptor.outputURL.isFileURL));
    if (error) *error = [NSError errorWithDomain:MTLCaptureErrorDomain
                                           code:valid ? MTLCaptureErrorNotSupported : MTLCaptureErrorInvalidDescriptor
                                       userInfo:nil];
    return NO;
}
- (BOOL)isCapturing { return NO; }
- (void)stopCapture {}
@end
