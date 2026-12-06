/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@interface NSImageRep : NSObject
+ (instancetype)imageRepWithContentsOfFile:(NSString *)path;
+ (instancetype)imageRepWithContentsOfURL:(NSURL *)url;
+ (NSArray<NSImageRep *> *)imageRepsWithContentsOfFile:(NSString *)path;
+ (NSArray<NSImageRep *> *)imageRepsWithContentsOfURL:(NSURL *)url;
@property(nonatomic) NSSize size;
@property(readonly) NSInteger pixelsWide,pixelsHigh;
- (BOOL)draw;
- (BOOL)drawInRect:(NSRect)rect;
- (BOOL)drawAtPoint:(NSPoint)point;
@end

@interface NSEPSImageRep : NSImageRep
+ (instancetype)imageRepWithData:(NSData *)data;
- (instancetype)initWithData:(NSData *)data;
@property(readonly, copy) NSData *EPSRepresentation;
@property(readonly) NSRect boundingBox;
@end

@interface NSCustomImageRep : NSImageRep
- (instancetype)initWithDrawSelector:(SEL)selector delegate:(id)delegate;
- (instancetype)initWithSize:(NSSize)size flipped:(BOOL)flipped
              drawingHandler:(BOOL (^)(NSRect))handler;
@property(readonly) SEL drawSelector;
@property(readonly, assign) id delegate;
@end
