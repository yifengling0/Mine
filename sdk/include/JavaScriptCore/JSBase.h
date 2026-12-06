/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef const struct OpaqueJSContext *JSContextRef;
typedef struct OpaqueJSContext *JSGlobalContextRef;
typedef const struct OpaqueJSContextGroup *JSContextGroupRef;
typedef struct OpaqueJSClass *JSClassRef;
typedef struct OpaqueJSString *JSStringRef;
typedef const struct OpaqueJSValue *JSValueRef;
typedef struct OpaqueJSValue *JSObjectRef;

#ifdef __cplusplus
extern "C" {
#endif
JSValueRef JSEvaluateScript(JSContextRef context, JSStringRef script, JSObjectRef thisObject,
                            JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception);
bool JSCheckScriptSyntax(JSContextRef context, JSStringRef script, JSStringRef sourceURL,
                         int startingLineNumber, JSValueRef *exception);
#ifdef __cplusplus
}
#endif
