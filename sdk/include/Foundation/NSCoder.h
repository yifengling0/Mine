/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSException.h>
#import <Foundation/NSGeometry.h>
#import <Foundation/NSSet.h>
@class NSCoder;
@protocol NSCoding
- (void)encodeWithCoder:(NSCoder *)coder;
- (instancetype)initWithCoder:(NSCoder *)coder;
@end
@interface NSObject (NSObjectCoderMethods)
+ (NSInteger)version;
+ (void)setVersion:(NSInteger)version;
- (id)awakeAfterUsingCoder:(NSCoder *)coder;
@end
@protocol NSSecureCoding <NSCoding>
+ (BOOL)supportsSecureCoding;
@end
@interface NSString (NSStringSecureCoding) <NSSecureCoding>
@end
FOUNDATION_EXPORT NSExceptionName const NSInvalidUnarchiveOperationException;
typedef NS_ENUM(NSInteger, NSDecodingFailurePolicy) {
    NSDecodingFailurePolicyRaiseException = 0,
    NSDecodingFailurePolicySetErrorAndReturn = 1,
};
@interface NSCoder : NSObject
@property(readonly) NSDecodingFailurePolicy decodingFailurePolicy;
@property(readonly, retain) NSError *error;
- (void)failWithError:(NSError *)error;
- (id)decodeObject;
- (NSData *)decodeDataObject;
- (void *)decodeBytesWithReturnedLength:(NSUInteger *)length;
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value;
- (void)decodeValueOfObjCType:(const char *)type at:(void *)value size:(NSUInteger)size;
- (void)decodeValuesOfObjCTypes:(const char *)types, ...;
- (void)decodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(void *)array;
- (NSInteger)versionForClassName:(NSString *)className;
- (void)encodeObject:(id)object forKey:(NSString *)key;
- (void)encodeConditionalObject:(id)object forKey:(NSString *)key;
- (void)encodeBool:(BOOL)value forKey:(NSString *)key;
- (void)encodeInt:(int)value forKey:(NSString *)key;
- (void)encodeInt32:(int32_t)value forKey:(NSString *)key;
- (void)encodeInt64:(int64_t)value forKey:(NSString *)key;
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key;
- (void)encodeFloat:(float)value forKey:(NSString *)key;
- (void)encodeDouble:(double)value forKey:(NSString *)key;
- (void)encodeBytes:(const uint8_t *)bytes length:(NSUInteger)length forKey:(NSString *)key;
- (void)encodePoint:(NSPoint)value forKey:(NSString *)key;
- (void)encodeSize:(NSSize)value forKey:(NSString *)key;
- (void)encodeRect:(NSRect)value forKey:(NSString *)key;
@property(readonly) BOOL allowsKeyedCoding, requiresSecureCoding;
- (BOOL)containsValueForKey:(NSString *)key;
- (id)decodeObjectForKey:(NSString *)key;
- (id)decodeObjectOfClass:(Class)cls forKey:(NSString *)key;
- (id)decodeObjectOfClasses:(NSSet<Class> *)classes forKey:(NSString *)key;
- (BOOL)decodeBoolForKey:(NSString *)key;
- (int)decodeIntForKey:(NSString *)key;
- (int32_t)decodeInt32ForKey:(NSString *)key;
- (int64_t)decodeInt64ForKey:(NSString *)key;
- (NSInteger)decodeIntegerForKey:(NSString *)key;
- (float)decodeFloatForKey:(NSString *)key;
- (double)decodeDoubleForKey:(NSString *)key;
- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)length;
- (NSPoint)decodePointForKey:(NSString *)key;
- (NSSize)decodeSizeForKey:(NSString *)key;
- (NSRect)decodeRectForKey:(NSString *)key;
@end
