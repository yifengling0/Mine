/* SPDX-License-Identifier: MIT -- Foundation objects backed by the JavaScriptCore C interface. */
#import <JavaScriptCore/JavaScript.h>
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <Block.h>
#include <math.h>
#include <stdlib.h>

@interface JSVirtualMachine ()
- (instancetype)mineInitWithGroup:(JSContextGroupRef)group;
+ (JSVirtualMachine *)mineVirtualMachineForGroup:(JSContextGroupRef)group;
@property(readonly) JSContextGroupRef mineContextGroup;
@end

static NSMapTable *virtualMachines;

@implementation JSVirtualMachine {
    JSContextGroupRef _group;
}
- (instancetype)init {
    return [self mineInitWithGroup:JSContextGroupCreate()];
}
- (instancetype)mineInitWithGroup:(JSContextGroupRef)group {
    if (!(self = [super init])) {
        if (group) JSContextGroupRelease(group);
        return nil;
    }
    if (!group) {
        [self release];
        return nil;
    }
    _group = group;
    @synchronized (JSVirtualMachine.class) {
        if (!virtualMachines) virtualMachines = [[NSMapTable strongToWeakObjectsMapTable] retain];
        [virtualMachines setObject:self forKey:[NSValue valueWithPointer:_group]];
    }
    return self;
}
+ (JSVirtualMachine *)mineVirtualMachineForGroup:(JSContextGroupRef)group {
    if (!group) return nil;
    @synchronized (JSVirtualMachine.class) {
        JSVirtualMachine *machine = [virtualMachines objectForKey:[NSValue valueWithPointer:group]];
        if (machine) return [[machine retain] autorelease];
        return [[[self alloc] mineInitWithGroup:JSContextGroupRetain(group)] autorelease];
    }
}
- (JSContextGroupRef)mineContextGroup { return _group; }
- (void)dealloc {
    if (_group) JSContextGroupRelease(_group);
    [super dealloc];
}
@end

@interface JSContext ()
- (instancetype)mineInitWithContext:(JSGlobalContextRef)context virtualMachine:(JSVirtualMachine *)machine;
- (void)mineHandleException:(JSValueRef)exception;
@end

@interface JSValue ()
- (instancetype)mineInitWithValue:(JSValueRef)value context:(JSContext *)context;
- (JSValue *)mineCall:(JSObjectRef)function receiver:(JSObjectRef)receiver arguments:(NSArray *)arguments;
@end

static NSString *stringAndRelease(JSStringRef value) {
    if (!value) return nil;
    NSString *result = [[[NSString alloc] initWithCharacters:JSStringGetCharactersPtr(value)
        length:JSStringGetLength(value)] autorelease];
    JSStringRelease(value);
    return result;
}
static JSStringRef makeString(NSString *string) {
    return JSStringCreateWithCFString((CFStringRef)string);
}

@implementation JSContext {
    JSGlobalContextRef _global;
    JSVirtualMachine *_virtualMachine;
    JSValueRef _exception;
    void (^_exceptionHandler)(JSContext *, JSValue *);
}
- (instancetype)init {
    JSVirtualMachine *machine = [[JSVirtualMachine alloc] init];
    self = [self initWithVirtualMachine:machine];
    [machine release];
    return self;
}
- (instancetype)initWithVirtualMachine:(JSVirtualMachine *)machine {
    JSGlobalContextRef context = machine ? JSGlobalContextCreateInGroup(machine.mineContextGroup, NULL) : NULL;
    return [self mineInitWithContext:context virtualMachine:machine];
}
- (instancetype)mineInitWithContext:(JSGlobalContextRef)context virtualMachine:(JSVirtualMachine *)machine {
    if (!(self = [super init])) {
        if (context) JSGlobalContextRelease(context);
        return nil;
    }
    if (!context) {
        [self release];
        return nil;
    }
    _global = context;
    _virtualMachine = [(machine ?: [JSVirtualMachine mineVirtualMachineForGroup:JSContextGetGroup(context)]) retain];
    return self;
}
+ (JSContext *)contextWithJSGlobalContextRef:(JSGlobalContextRef)context {
    return context ? [[[self alloc] mineInitWithContext:JSGlobalContextRetain(context) virtualMachine:nil] autorelease] : nil;
}
- (void)dealloc {
    if (_exception) JSValueUnprotect(_global, _exception);
    if (_exceptionHandler) Block_release(_exceptionHandler);
    if (_global) JSGlobalContextRelease(_global);
    [_virtualMachine release];
    [super dealloc];
}
- (JSGlobalContextRef)JSGlobalContextRef { return _global; }
- (JSVirtualMachine *)virtualMachine { return _virtualMachine; }
- (NSString *)name { return stringAndRelease(JSGlobalContextCopyName(_global)); }
- (void)setName:(NSString *)name {
    JSStringRef value = name ? makeString(name) : NULL;
    JSGlobalContextSetName(_global, value);
    if (value) JSStringRelease(value);
}
- (JSValue *)globalObject {
    return [JSValue valueWithJSValueRef:JSContextGetGlobalObject(_global) inContext:self];
}
- (JSValue *)exception { return [JSValue valueWithJSValueRef:_exception inContext:self]; }
- (void)setException:(JSValue *)exception {
    if (exception && JSContextGetGroup(exception.context.JSGlobalContextRef) != JSContextGetGroup(_global)) return;
    JSValueRef value = exception.JSValueRef;
    if (value) JSValueProtect(_global, value);
    if (_exception) JSValueUnprotect(_global, _exception);
    _exception = value;
}
- (void (^)(JSContext *, JSValue *))exceptionHandler { return _exceptionHandler; }
- (void)setExceptionHandler:(void (^)(JSContext *, JSValue *))handler {
    void (^saved)(JSContext *, JSValue *) = handler ? Block_copy(handler) : NULL;
    if (_exceptionHandler) Block_release(_exceptionHandler);
    _exceptionHandler = saved;
}
- (void)mineHandleException:(JSValueRef)exception {
    if (!exception) return;
    JSValue *value = [JSValue valueWithJSValueRef:exception inContext:self];
    void (^handler)(JSContext *, JSValue *) = _exceptionHandler ? Block_copy(_exceptionHandler) : NULL;
    if (!handler) {
        self.exception = value;
        return;
    }
    @try { handler(self, value); }
    @finally { Block_release(handler); }
}
- (JSValue *)evaluateScript:(NSString *)script {
    if (![script isKindOfClass:NSString.class]) return nil;
    JSStringRef source = makeString(script);
    if (!source) return nil;
    JSValueRef exception = NULL;
    JSValueRef result = JSEvaluateScript(_global, source, NULL, NULL, 1, &exception);
    JSStringRelease(source);
    [self mineHandleException:exception];
    return [JSValue valueWithJSValueRef:result ?: JSValueMakeUndefined(_global) inContext:self];
}
- (JSValue *)objectForKeyedSubscript:(id)key { return [self.globalObject objectForKeyedSubscript:key]; }
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key {
    [self.globalObject setObject:object forKeyedSubscript:key];
}
@end

@implementation JSValue {
    JSValueRef _value;
    JSContext *_context;
}
- (instancetype)init { [self release]; return nil; }
- (instancetype)mineInitWithValue:(JSValueRef)value context:(JSContext *)context {
    if ((self = [super init])) {
        _value = value;
        _context = [context retain];
        JSValueProtect(_context.JSGlobalContextRef, value);
    }
    return self;
}
+ (JSValue *)valueWithJSValueRef:(JSValueRef)value inContext:(JSContext *)context {
    if (!value || !context.JSGlobalContextRef) return nil;
    return [[[self alloc] mineInitWithValue:value context:context] autorelease];
}
+ (JSValue *)valueWithObject:(id)object inContext:(JSContext *)context {
    JSGlobalContextRef global = context.JSGlobalContextRef;
    if (!global) return nil;
    JSValueRef result = NULL;
    if (!object) result = JSValueMakeUndefined(global);
    else if (object == NSNull.null) result = JSValueMakeNull(global);
    else if ([object isKindOfClass:JSValue.class]) {
        JSValue *wrapped = object;
        if (wrapped.context == context) return wrapped;
        if (JSContextGetGroup(wrapped.context.JSGlobalContextRef) != JSContextGetGroup(global)) return nil;
        return [self valueWithJSValueRef:wrapped.JSValueRef inContext:context];
    } else if ([object isKindOfClass:NSString.class]) {
        JSStringRef string = makeString(object);
        if (string) {
            result = JSValueMakeString(global, string);
            JSStringRelease(string);
        }
    } else if ([object isKindOfClass:NSNumber.class]) {
        if (CFGetTypeID((CFTypeRef)object) == CFBooleanGetTypeID()) result = JSValueMakeBoolean(global, [object boolValue]);
        else result = JSValueMakeNumber(global, [object doubleValue]);
    } else if ([NSJSONSerialization isValidJSONObject:object]) {
        NSData *encoded = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
        NSString *text = [[[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding] autorelease];
        JSStringRef json = text ? makeString(text) : NULL;
        if (json) {
            result = JSValueMakeFromJSONString(global, json);
            JSStringRelease(json);
        }
    }
    return [self valueWithJSValueRef:result inContext:context];
}
- (void)dealloc {
    JSValueUnprotect(_context.JSGlobalContextRef, _value);
    [_context release];
    [super dealloc];
}
- (JSValueRef)JSValueRef { return _value; }
- (JSContext *)context { return _context; }
- (BOOL)isUndefined { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeUndefined; }
- (BOOL)isNull { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeNull; }
- (BOOL)isBoolean { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeBoolean; }
- (BOOL)isNumber { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeNumber; }
- (BOOL)isString { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeString; }
- (BOOL)isObject { return JSValueGetType(_context.JSGlobalContextRef, _value) == kJSTypeObject; }
- (BOOL)toBool { return JSValueToBoolean(_context.JSGlobalContextRef, _value); }
- (double)toDouble {
    JSValueRef exception = NULL;
    double result = JSValueToNumber(_context.JSGlobalContextRef, _value, &exception);
    [_context mineHandleException:exception];
    return exception ? NAN : result;
}
- (NSNumber *)toNumber { return self.isBoolean ? @(self.toBool) : @(self.toDouble); }
- (NSString *)toString {
    JSValueRef exception = NULL;
    NSString *result = stringAndRelease(JSValueToStringCopy(_context.JSGlobalContextRef, _value, &exception));
    [_context mineHandleException:exception];
    return result;
}
- (id)toObject {
    if (self.isUndefined) return nil;
    if (self.isNull) return NSNull.null;
    if (self.isBoolean || self.isNumber) return self.toNumber;
    if (self.isString) return self.toString;
    JSValueRef exception = NULL;
    NSString *json = stringAndRelease(JSValueCreateJSONString(_context.JSGlobalContextRef, _value, 0, &exception));
    [_context mineHandleException:exception];
    return json ? [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
        options:NSJSONReadingFragmentsAllowed error:NULL] : nil;
}
- (JSValue *)objectForKeyedSubscript:(id)key {
    JSContextRef global = _context.JSGlobalContextRef;
    JSValue *property = [JSValue valueWithObject:key inContext:_context];
    if (!property) return nil;
    JSValueRef exception = NULL;
    JSObjectRef object = JSValueToObject(global, _value, &exception);
    if (object) JSValueProtect(global, object);
    JSValueRef value = object ? JSObjectGetPropertyForKey(global, object, property.JSValueRef, &exception) : NULL;
    if (object) JSValueUnprotect(global, object);
    [_context mineHandleException:exception];
    return [JSValue valueWithJSValueRef:value ?: JSValueMakeUndefined(global) inContext:_context];
}
- (void)setObject:(id)object forKeyedSubscript:(id<NSCopying>)key {
    JSContextRef global = _context.JSGlobalContextRef;
    JSValue *property = [JSValue valueWithObject:key inContext:_context];
    JSValue *value = [JSValue valueWithObject:object inContext:_context];
    if (!property || !value) return;
    JSValueRef exception = NULL;
    JSObjectRef receiver = JSValueToObject(global, _value, &exception);
    if (receiver) {
        JSValueProtect(global, receiver);
        JSObjectSetPropertyForKey(global, receiver, property.JSValueRef, value.JSValueRef, 0, &exception);
        JSValueUnprotect(global, receiver);
    }
    [_context mineHandleException:exception];
}
- (JSValue *)mineCall:(JSObjectRef)function receiver:(JSObjectRef)receiver arguments:(NSArray *)arguments {
    JSContextRef global = _context.JSGlobalContextRef;
    if (!function || !JSObjectIsFunction(global, function)) return nil;
    NSMutableArray *wrapped = [NSMutableArray arrayWithCapacity:arguments.count];
    for (id argument in arguments) {
        JSValue *value = [JSValue valueWithObject:argument inContext:_context];
        if (!value) return nil;
        [wrapped addObject:value];
    }
    JSValueRef *raw = wrapped.count ? calloc(wrapped.count, sizeof(*raw)) : NULL;
    if (wrapped.count && !raw) return nil;
    for (NSUInteger i = 0; i < wrapped.count; ++i) raw[i] = [(JSValue *)wrapped[i] JSValueRef];
    JSValueRef exception = NULL;
    JSValueRef result = JSObjectCallAsFunction(global, function, receiver, wrapped.count, raw, &exception);
    free(raw);
    [_context mineHandleException:exception];
    return [JSValue valueWithJSValueRef:result ?: JSValueMakeUndefined(global) inContext:_context];
}
- (JSValue *)callWithArguments:(NSArray *)arguments {
    return self.isObject ? [self mineCall:(JSObjectRef)_value receiver:NULL arguments:arguments] : nil;
}
- (JSValue *)invokeMethod:(NSString *)method withArguments:(NSArray *)arguments {
    if (!self.isObject) return nil;
    JSValue *function = [self objectForKeyedSubscript:method];
    return function.isObject ? [self mineCall:(JSObjectRef)function.JSValueRef
        receiver:(JSObjectRef)_value arguments:arguments] : nil;
}
@end
