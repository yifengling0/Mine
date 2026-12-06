/* SPDX-License-Identifier: MIT */
#pragma once
#include <JavaScriptCore/JSBase.h>

#ifdef __cplusplus
extern "C" {
#endif
JSContextGroupRef JSContextGroupCreate(void);
JSContextGroupRef JSContextGroupRetain(JSContextGroupRef group);
void JSContextGroupRelease(JSContextGroupRef group);
JSContextGroupRef JSContextGetGroup(JSContextRef context);
JSGlobalContextRef JSGlobalContextCreate(JSClassRef globalObjectClass);
JSGlobalContextRef JSGlobalContextCreateInGroup(JSContextGroupRef group, JSClassRef globalObjectClass);
JSGlobalContextRef JSGlobalContextRetain(JSGlobalContextRef context);
void JSGlobalContextRelease(JSGlobalContextRef context);
JSObjectRef JSContextGetGlobalObject(JSContextRef context);
JSGlobalContextRef JSContextGetGlobalContext(JSContextRef context);
JSStringRef JSGlobalContextCopyName(JSGlobalContextRef context);
void JSGlobalContextSetName(JSGlobalContextRef context, JSStringRef name);
#ifdef __cplusplus
}
#endif
