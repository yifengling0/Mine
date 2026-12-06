/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include <ApplicationServices/Processes.h>
#include <ApplicationServices/AXUIElement.h>
#include <ApplicationServices/Icons.h>
#include <ApplicationServices/Pasteboard.h>
#ifdef __cplusplus
extern "C" {
#endif
CGWindowID CoreDragGetDragWindow(uintptr_t sequence);
int32_t CoreDragChangeBehaviors(uintptr_t sequence,uint32_t set,uint32_t clear);
#ifdef __cplusplus
}
#endif
