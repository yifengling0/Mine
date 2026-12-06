/* SPDX-License-Identifier: MIT -- ImageIO incremental source & data consumer compat. */
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CGResources.h>

void CGImageSourceRemoveCacheAtIndex(CGImageSourceRef isrc, size_t index) {
    (void)isrc; (void)index;
}
CGImageDestinationRef CGImageDestinationCreateWithDataConsumer(CGDataConsumerRef consumer, CFStringRef type,
                                                               size_t count, CFDictionaryRef options) {
    (void)consumer;
    NSMutableData *buf = [NSMutableData data];
    return CGImageDestinationCreateWithData((CFMutableDataRef)buf, type, count, options);
}
