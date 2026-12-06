/* SPDX-License-Identifier: MIT */
#ifndef MINE_DYLD_H
#define MINE_DYLD_H
#include <mine/system.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct __NSObjectFileImage *NSObjectFileImage;
typedef struct __NSModule *NSModule;
typedef struct __NSSymbol *NSSymbol;
typedef enum {
    NSObjectFileImageFailure, NSObjectFileImageSuccess, NSObjectFileImageInappropriateFile,
    NSObjectFileImageArch, NSObjectFileImageFormat, NSObjectFileImageAccess
} NSObjectFileImageReturnCode;
typedef enum {
    NSLinkEditFileAccessError, NSLinkEditFileFormatError, NSLinkEditMachResourceError,
    NSLinkEditUnixResourceError, NSLinkEditOtherError, NSLinkEditWarningError,
    NSLinkEditMultiplyDefinedError, NSLinkEditUndefinedError
} NSLinkEditErrors;
#define NSLINKMODULE_OPTION_NONE 0
#define NSLINKMODULE_OPTION_BINDNOW 1
#define NSLINKMODULE_OPTION_PRIVATE 2
#define NSLINKMODULE_OPTION_RETURN_ON_ERROR 4
#define NSLINKMODULE_OPTION_DONT_CALL_MOD_INIT_ROUTINES 8
#define NSLINKMODULE_OPTION_TRAILING_PHYS_NAME 16
#define NSUNLINKMODULE_OPTION_NONE 0
#define NSUNLINKMODULE_OPTION_KEEP_MEMORY_MAPPED 1
#define NSUNLINKMODULE_OPTION_RESET_LAZY_REFERENCES 2

#ifdef __cplusplus
extern "C" {
#endif
NSObjectFileImageReturnCode NSCreateObjectFileImageFromFile(const char *, NSObjectFileImage *);
bool NSDestroyObjectFileImage(NSObjectFileImage);
NSModule NSLinkModule(NSObjectFileImage, const char *, uint32_t);
bool NSUnLinkModule(NSModule, uint32_t);
NSSymbol NSLookupSymbolInModule(NSModule, const char *);
void *NSAddressOfSymbol(NSSymbol);
void NSLinkEditError(NSLinkEditErrors *, int *, const char **, const char **);
#ifdef __cplusplus
}
#endif
#endif
