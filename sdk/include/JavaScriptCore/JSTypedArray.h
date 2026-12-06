/* SPDX-License-Identifier: MIT */
#pragma once
#include <JavaScriptCore/JSBase.h>

#ifdef __cplusplus
extern "C" {
#endif
typedef void (*JSTypedArrayBytesDeallocator)(void *bytes, void *context);
JSObjectRef JSObjectMakeArrayBufferWithBytesNoCopy(JSContextRef, void *, size_t,
                                                 JSTypedArrayBytesDeallocator, void *, JSValueRef *);
void *JSObjectGetArrayBufferBytesPtr(JSContextRef, JSObjectRef, JSValueRef *);
size_t JSObjectGetArrayBufferByteLength(JSContextRef, JSObjectRef, JSValueRef *);
#ifdef __cplusplus
}
#endif
