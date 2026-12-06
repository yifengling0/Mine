/* SPDX-License-Identifier: MIT */
#ifdef MINE_MODULE_FIXTURE
int mine_module_fixture(void) { return 73; }
#else
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <string.h>

#define CHECK(value) do { if (!(value)) { fprintf(stderr, "dyld-modules:%d: %s\n", __LINE__, #value); return 1; } } while (0)

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "./libraries/module-fixture.bundle";
    NSObjectFileImage image = NULL;
    CHECK(NSCreateObjectFileImageFromFile("missing-module.bundle", &image) == NSObjectFileImageAccess && !image);
    CHECK(NSCreateObjectFileImageFromFile(argv[0], &image) == NSObjectFileImageInappropriateFile && !image);
    CHECK(NSCreateObjectFileImageFromFile(path, &image) == NSObjectFileImageSuccess && image);
    uint32_t flags = NSLINKMODULE_OPTION_PRIVATE | NSLINKMODULE_OPTION_BINDNOW | NSLINKMODULE_OPTION_RETURN_ON_ERROR;
    CHECK(!NSLinkModule(image, "fixture", flags | NSLINKMODULE_OPTION_DONT_CALL_MOD_INIT_ROUTINES));
    NSModule module = NSLinkModule(image, "fixture", flags);
    CHECK(module && NSDestroyObjectFileImage(image));
    NSSymbol symbol = NSLookupSymbolInModule(module, "_mine_module_fixture");
    int (*value)(void) = NSAddressOfSymbol(symbol);
    CHECK(value && value() == 73);
    CHECK(!dlsym(RTLD_DEFAULT, "mine_module_fixture") && dlerror());
    CHECK(!NSLookupSymbolInModule(module, "_missing") && !NSAddressOfSymbol(NULL));
    NSLinkEditErrors category;
    const char *file, *message;
    NSLinkEditError(&category, NULL, &file, &message);
    CHECK(category == NSLinkEditUndefinedError && strstr(file, "module-fixture") && *message);
    CHECK(NSUnLinkModule(module, NSUNLINKMODULE_OPTION_NONE));
    CHECK(!dlopen(path, RTLD_NOLOAD | RTLD_NOW) && dlerror());
    CHECK(NSCreateObjectFileImageFromFile(path, &image) == NSObjectFileImageSuccess);
    module = NSLinkModule(image, "fixture", flags);
    CHECK(module && NSDestroyObjectFileImage(image));
    int (*pinned)(void) = NSAddressOfSymbol(NSLookupSymbolInModule(module, "_mine_module_fixture"));
    CHECK(NSUnLinkModule(module, NSUNLINKMODULE_OPTION_KEEP_MEMORY_MAPPED) && pinned && pinned() == 73);
    puts("dyld-modules:bundle link private lookup error unload and pin");
    return 0;
}
#endif
