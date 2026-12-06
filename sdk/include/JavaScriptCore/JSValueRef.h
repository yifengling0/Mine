/* SPDX-License-Identifier: MIT */
#pragma once
#include <JavaScriptCore/JSBase.h>

typedef enum {
    kJSTypeUndefined,
    kJSTypeNull,
    kJSTypeBoolean,
    kJSTypeNumber,
    kJSTypeString,
    kJSTypeObject,
    kJSTypeSymbol,
    kJSTypeBigInt,
} JSType;

#ifdef __cplusplus
extern "C" {
#endif
JSType JSValueGetType(JSContextRef context, JSValueRef value);
bool JSValueIsUndefined(JSContextRef context, JSValueRef value);
bool JSValueIsNull(JSContextRef context, JSValueRef value);
bool JSValueIsBoolean(JSContextRef context, JSValueRef value);
bool JSValueIsNumber(JSContextRef context, JSValueRef value);
bool JSValueIsString(JSContextRef context, JSValueRef value);
bool JSValueIsObject(JSContextRef context, JSValueRef value);
bool JSValueIsObjectOfClass(JSContextRef context, JSValueRef value, JSClassRef objectClass);
void JSValueProtect(JSContextRef context, JSValueRef value);
void JSValueUnprotect(JSContextRef context, JSValueRef value);
bool JSValueIsSymbol(JSContextRef context, JSValueRef value);
bool JSValueIsArray(JSContextRef context, JSValueRef value);
bool JSValueIsDate(JSContextRef context, JSValueRef value);
bool JSValueIsEqual(JSContextRef context, JSValueRef left, JSValueRef right, JSValueRef *exception);
bool JSValueIsStrictEqual(JSContextRef context, JSValueRef left, JSValueRef right);
bool JSValueIsInstanceOfConstructor(JSContextRef context, JSValueRef value, JSObjectRef constructor,
                                    JSValueRef *exception);

JSValueRef JSValueMakeUndefined(JSContextRef context);
JSValueRef JSValueMakeNull(JSContextRef context);
JSValueRef JSValueMakeBoolean(JSContextRef context, bool value);
JSValueRef JSValueMakeNumber(JSContextRef context, double value);
JSValueRef JSValueMakeString(JSContextRef context, JSStringRef value);
JSValueRef JSValueMakeSymbol(JSContextRef context, JSStringRef description);
JSValueRef JSValueMakeFromJSONString(JSContextRef context, JSStringRef string);
JSStringRef JSValueCreateJSONString(JSContextRef context, JSValueRef value, unsigned indent,
                                     JSValueRef *exception);

bool JSValueToBoolean(JSContextRef context, JSValueRef value);
double JSValueToNumber(JSContextRef context, JSValueRef value, JSValueRef *exception);
JSStringRef JSValueToStringCopy(JSContextRef context, JSValueRef value, JSValueRef *exception);
JSObjectRef JSValueToObject(JSContextRef context, JSValueRef value, JSValueRef *exception);
#ifdef __cplusplus
}
#endif
