/* SPDX-License-Identifier: MIT -- public Darwin I/O return values. */
#pragma once
#include "../mach/kern_return.h"
typedef kern_return_t IOReturn;
#define kIOReturnSuccess 0
#define kIOReturnNoMemory ((IOReturn)0xe00002bd)
#define kIOReturnNoResources ((IOReturn)0xe00002be)
#define kIOReturnNoDevice ((IOReturn)0xe00002c0)
#define kIOReturnNotPrivileged ((IOReturn)0xe00002c1)
#define kIOReturnBadArgument ((IOReturn)0xe00002c2)
#define kIOReturnCannotLock ((IOReturn)0xe00002cc)
#define kIOReturnUnsupported ((IOReturn)0xe00002c7)
#define kIOReturnNotFound ((IOReturn)0xe00002f0)
