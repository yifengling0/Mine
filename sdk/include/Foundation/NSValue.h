/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSGeometry.h>
#import <Foundation/NSRange.h>
#import <Foundation/NSCoder.h>
FOUNDATION_EXPORT const char *NSGetSizeAndAlignment(const char *type, NSUInteger *size,
                                                    NSUInteger *alignment);
@interface NSValue : NSObject <NSCopying, NSSecureCoding>
@property(readonly) const char *objCType;
+ (NSValue *)valueWithBytes:(const void *)value objCType:(const char *)type;
+ (NSValue *)value:(const void *)value withObjCType:(const char *)type;
- (instancetype)initWithBytes:(const void *)value objCType:(const char *)type;
- (void)getValue:(void *)value;
- (void)getValue:(void *)value size:(NSUInteger)size;
- (BOOL)isEqualToValue:(NSValue *)value;
+ (NSValue *)valueWithPoint:(NSPoint)p;
+ (NSValue *)valueWithSize:(NSSize)s;
+ (NSValue *)valueWithRect:(NSRect)r;
+ (NSValue *)valueWithEdgeInsets:(NSEdgeInsets)insets;
+ (NSValue *)valueWithRange:(NSRange)r;
+ (NSValue *)valueWithPointer:(const void *)p;
+ (NSValue *)valueWithNonretainedObject:(id)object;
@property(readonly) NSPoint pointValue;
@property(readonly) NSSize sizeValue;
@property(readonly) NSRect rectValue;
@property(readonly) NSEdgeInsets edgeInsetsValue;
@property(readonly) NSRange rangeValue;
@property(readonly) void *pointerValue;
@property(readonly, assign) id nonretainedObjectValue;
@end
