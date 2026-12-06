/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CGContext.h>
@class NSBitmapImageRep, NSWindow;
typedef NSUInteger NSImageInterpolation;
@interface NSGraphicsContext : NSObject
+ (NSGraphicsContext *)currentContext;
+ (void)setCurrentContext:(NSGraphicsContext *)context;
+ (BOOL)currentContextDrawingToScreen;
+ (NSGraphicsContext *)graphicsContextWithBitmapImageRep:(NSBitmapImageRep *)bitmapRep;
+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)graphicsPort flipped:(BOOL)initialFlippedState;
+ (NSGraphicsContext *)graphicsContextWithGraphicsPort:(void *)graphicsPort flipped:(BOOL)initialFlippedState;
+ (NSGraphicsContext *)graphicsContextWithWindow:(NSWindow *)window;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;
- (void)flushGraphics;
@property(readonly, getter=isFlipped) BOOL flipped;
@property(readonly, getter=isDrawingToScreen) BOOL drawingToScreen;
@property BOOL shouldAntialias;
@property NSImageInterpolation imageInterpolation;
@property NSUInteger compositingOperation;
@property NSPoint patternPhase;
@property(readonly) CGContextRef CGContext;
@property(readonly) void *graphicsPort;
@end
