/* SPDX-License-Identifier: MIT */
#pragma once
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CFUUID.h>

typedef struct IOCFPlugInInterfaceStruct IOCFPlugInInterface;
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t IOCreatePlugInInterfaceForService(io_service_t, CFUUIDRef pluginType,
    CFUUIDRef interfaceType, IOCFPlugInInterface ***interface, SInt32 *score);
#ifdef __cplusplus
}
#endif
