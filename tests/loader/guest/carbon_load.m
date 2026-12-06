/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <Carbon/Carbon.h>
#include <dlfcn.h>

int main(void) {
    /* NOLOAD makes the fixture depend on the framework's real load command. */
    void *carbon = dlopen("/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
                          RTLD_NOW | RTLD_NOLOAD | RTLD_FIRST);
    CHECK(carbon);
    CHECK(!dlsym(carbon, "MineNonexistentCarbonFunction") && dlerror());
    CHECK(dlclose(carbon) == 0);
    CHECK(LMGetKbdLast() == LMGetKbdType());
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllEnabled);
    void *disabled = PushSymbolicHotKeyMode(kHIHotKeyModeAllDisabled);
    void *access = PushSymbolicHotKeyMode(kHIHotKeyModeAllDisabledExceptUniversalAccess);
    void *enabled = PushSymbolicHotKeyMode(kHIHotKeyModeAllEnabled);
    CHECK(disabled && access && enabled && disabled != access && access != enabled);
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllEnabled);
    PopSymbolicHotKeyMode(access);
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllEnabled);
    PopSymbolicHotKeyMode(enabled);
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllDisabled);
    PopSymbolicHotKeyMode(access);
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllDisabled);
    PopSymbolicHotKeyMode(disabled);
    CHECK(GetSymbolicHotKeyMode() == kHIHotKeyModeAllEnabled);
    puts("carbon:strong dependency loaded; unknown symbol rejected");
    return 0;
}
