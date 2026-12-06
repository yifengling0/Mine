/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#include <JavaScriptCore/JSValueRef.h>
@class JSContext, NSString, NSNumber, NSArray;

@interface JSValue : NSObject
+ (JSValue *)valueWithJSValueRef:(JSValueRef)value inContext:(JSContext *)context;
+ (JSValue *)valueWithObject:(id)object inContext:(JSContext *)context;
@property(readonly) JSValueRef JSValueRef;
@property(readonly) JSContext *context;
@property(readonly, getter=isUndefined) BOOL undefined;
@property(readonly, getter=isNull) BOOL null;
@property(readonly, getter=isBoolean) BOOL boolean;
@property(readonly, getter=isNumber) BOOL number;
@property(readonly, getter=isString) BOOL string;
@property(readonly, getter=isObject) BOOL object;
- (BOOL)toBool;
- (double)toDouble;
- (NSNumber *)toNumber;
- (NSString *)toString;
- (id)toObject;
- (JSValue *)objectForKeyedSubscript:(id)key;
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key;
- (JSValue *)callWithArguments:(NSArray *)arguments;
- (JSValue *)invokeMethod:(NSString *)method withArguments:(NSArray *)arguments;
@end
