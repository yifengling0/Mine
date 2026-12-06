/* SPDX-License-Identifier: MIT */
#pragma once
#include <JavaScriptCore/JSValueRef.h>

enum {
    kJSPropertyAttributeNone = 0,
    kJSPropertyAttributeReadOnly = 1 << 1,
    kJSPropertyAttributeDontEnum = 1 << 2,
    kJSPropertyAttributeDontDelete = 1 << 3,
};
typedef unsigned JSPropertyAttributes;
typedef unsigned JSClassAttributes;
typedef struct OpaqueJSPropertyNameArray *JSPropertyNameArrayRef;
typedef struct OpaqueJSPropertyNameAccumulator *JSPropertyNameAccumulatorRef;

enum {
    kJSClassAttributeNone = 0,
    kJSClassAttributeNoAutomaticPrototype = 1 << 1,
};

typedef void (*JSObjectInitializeCallback)(JSContextRef, JSObjectRef);
typedef void (*JSObjectFinalizeCallback)(JSObjectRef);
typedef bool (*JSObjectHasPropertyCallback)(JSContextRef, JSObjectRef, JSStringRef);
typedef JSValueRef (*JSObjectGetPropertyCallback)(JSContextRef, JSObjectRef, JSStringRef, JSValueRef *);
typedef bool (*JSObjectSetPropertyCallback)(JSContextRef, JSObjectRef, JSStringRef, JSValueRef, JSValueRef *);
typedef bool (*JSObjectDeletePropertyCallback)(JSContextRef, JSObjectRef, JSStringRef, JSValueRef *);
typedef void (*JSObjectGetPropertyNamesCallback)(JSContextRef, JSObjectRef, JSPropertyNameAccumulatorRef);
typedef JSValueRef (*JSObjectCallAsFunctionCallback)(JSContextRef, JSObjectRef, JSObjectRef, size_t,
                                                     const JSValueRef [], JSValueRef *);
typedef JSObjectRef (*JSObjectCallAsConstructorCallback)(JSContextRef, JSObjectRef, size_t,
                                                        const JSValueRef [], JSValueRef *);
typedef bool (*JSObjectHasInstanceCallback)(JSContextRef, JSObjectRef, JSValueRef, JSValueRef *);
typedef JSValueRef (*JSObjectConvertToTypeCallback)(JSContextRef, JSObjectRef, JSType, JSValueRef *);

typedef struct {
    const char *name;
    JSObjectGetPropertyCallback getProperty;
    JSObjectSetPropertyCallback setProperty;
    JSPropertyAttributes attributes;
} JSStaticValue;

typedef struct {
    const char *name;
    JSObjectCallAsFunctionCallback callAsFunction;
    JSPropertyAttributes attributes;
} JSStaticFunction;

typedef struct {
    int version;
    JSClassAttributes attributes;
    const char *className;
    JSClassRef parentClass;
    const JSStaticValue *staticValues;
    const JSStaticFunction *staticFunctions;
    JSObjectInitializeCallback initialize;
    JSObjectFinalizeCallback finalize;
    JSObjectHasPropertyCallback hasProperty;
    JSObjectGetPropertyCallback getProperty;
    JSObjectSetPropertyCallback setProperty;
    JSObjectDeletePropertyCallback deleteProperty;
    JSObjectGetPropertyNamesCallback getPropertyNames;
    JSObjectCallAsFunctionCallback callAsFunction;
    JSObjectCallAsConstructorCallback callAsConstructor;
    JSObjectHasInstanceCallback hasInstance;
    JSObjectConvertToTypeCallback convertToType;
} JSClassDefinition;

#ifdef __cplusplus
extern "C" {
#endif
extern const JSClassDefinition kJSClassDefinitionEmpty;
JSClassRef JSClassCreate(const JSClassDefinition *definition);
JSClassRef JSClassRetain(JSClassRef objectClass);
void JSClassRelease(JSClassRef objectClass);
JSObjectRef JSObjectMake(JSContextRef context, JSClassRef objectClass, void *data);
JSObjectRef JSObjectMakeFunctionWithCallback(JSContextRef context, JSStringRef name,
                                             JSObjectCallAsFunctionCallback callback);
void *JSObjectGetPrivate(JSObjectRef object);
bool JSObjectSetPrivate(JSObjectRef object, void *data);
JSPropertyNameArrayRef JSObjectCopyPropertyNames(JSContextRef context, JSObjectRef object);
size_t JSPropertyNameArrayGetCount(JSPropertyNameArrayRef array);
JSStringRef JSPropertyNameArrayGetNameAtIndex(JSPropertyNameArrayRef array, size_t index);
void JSPropertyNameArrayRelease(JSPropertyNameArrayRef array);
void JSPropertyNameAccumulatorAddName(JSPropertyNameAccumulatorRef accumulator, JSStringRef name);
JSObjectRef JSObjectMakeArray(JSContextRef context, size_t count, const JSValueRef arguments[],
                              JSValueRef *exception);
JSObjectRef JSObjectMakeDate(JSContextRef context, size_t count, const JSValueRef arguments[],
                             JSValueRef *exception);
JSObjectRef JSObjectMakeError(JSContextRef context, size_t count, const JSValueRef arguments[],
                              JSValueRef *exception);
JSObjectRef JSObjectMakeRegExp(JSContextRef context, size_t count, const JSValueRef arguments[],
                               JSValueRef *exception);

JSValueRef JSObjectGetPrototype(JSContextRef context, JSObjectRef object);
void JSObjectSetPrototype(JSContextRef context, JSObjectRef object, JSValueRef prototype);
bool JSObjectHasProperty(JSContextRef context, JSObjectRef object, JSStringRef property);
JSValueRef JSObjectGetProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                               JSValueRef *exception);
void JSObjectSetProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                         JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception);
bool JSObjectDeleteProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                            JSValueRef *exception);
bool JSObjectHasPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                              JSValueRef *exception);
JSValueRef JSObjectGetPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                                     JSValueRef *exception);
void JSObjectSetPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                              JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception);
bool JSObjectDeletePropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                                 JSValueRef *exception);
JSValueRef JSObjectGetPropertyAtIndex(JSContextRef context, JSObjectRef object, unsigned index,
                                      JSValueRef *exception);
void JSObjectSetPropertyAtIndex(JSContextRef context, JSObjectRef object, unsigned index,
                               JSValueRef value, JSValueRef *exception);

bool JSObjectIsFunction(JSContextRef context, JSObjectRef object);
bool JSObjectIsConstructor(JSContextRef context, JSObjectRef object);
JSValueRef JSObjectCallAsFunction(JSContextRef context, JSObjectRef object, JSObjectRef thisObject,
                                  size_t count, const JSValueRef arguments[], JSValueRef *exception);
JSObjectRef JSObjectCallAsConstructor(JSContextRef context, JSObjectRef object, size_t count,
                                      const JSValueRef arguments[], JSValueRef *exception);
#ifdef __cplusplus
}
#endif
