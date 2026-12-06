/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#include <JavaScriptCore/JSContextRef.h>
@class JSValue, JSVirtualMachine, NSString;

@interface JSContext : NSObject
- (instancetype)initWithVirtualMachine:(JSVirtualMachine *)virtualMachine;
+ (JSContext *)contextWithJSGlobalContextRef:(JSGlobalContextRef)context;
@property(readonly) JSGlobalContextRef JSGlobalContextRef;
@property(readonly, retain) JSVirtualMachine *virtualMachine;
@property(readonly) JSValue *globalObject;
@property(copy) NSString *name;
@property(retain) JSValue *exception;
@property(copy) void (^exceptionHandler)(JSContext *, JSValue *);
- (JSValue *)evaluateScript:(NSString *)script;
- (JSValue *)objectForKeyedSubscript:(id)key;
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key;
@end
