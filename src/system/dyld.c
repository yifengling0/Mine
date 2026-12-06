/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/fat.h>
#include <mach-o/getsect.h>
#include <mach-o/swap.h>
#include <mine/guest_identity.h>
#include <mine/unwind_abi.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

struct __NSObjectFileImage { char *path; };
struct __NSModule { void *handle; char *path; int mode; };

static _Thread_local struct {
    NSLinkEditErrors category;
    int code;
    char file[1024], message[512];
} linkError;

static void recordLinkError(NSLinkEditErrors category, int code, const char *path, const char *message) {
    linkError.category = category;
    linkError.code = code;
    strlcpy(linkError.file, path ? path : "", sizeof(linkError.file));
    strlcpy(linkError.message, message ? message : "", sizeof(linkError.message));
}

#if defined(__arm64__)
static const int32_t bundleCPU = CPU_TYPE_ARM64;
#else
static const int32_t bundleCPU = CPU_TYPE_X86_64;
#endif

static NSObjectFileImageReturnCode inspectBundleSlice(int fd, uint64_t offset, uint64_t length) {
    struct mach_header_64 header;
    if (length < sizeof(header) || pread(fd, &header, sizeof(header), (off_t)offset) != sizeof(header))
        return NSObjectFileImageFormat;
    if (header.magic != MH_MAGIC_64 || header.sizeofcmds > length - sizeof(header))
        return NSObjectFileImageFormat;
    if (header.cputype != bundleCPU) return NSObjectFileImageArch;
    return header.filetype == MH_BUNDLE ? NSObjectFileImageSuccess : NSObjectFileImageInappropriateFile;
}

static NSObjectFileImageReturnCode inspectBundle(int fd, uint64_t length) {
    struct fat_header header;
    if (pread(fd, &header, sizeof(header), 0) != sizeof(header)) return NSObjectFileImageFormat;
    if (header.magic != FAT_CIGAM && header.magic != FAT_CIGAM_64)
        return inspectBundleSlice(fd, 0, length);
    bool wide = header.magic == FAT_CIGAM_64;
    uint64_t stride = wide ? sizeof(struct fat_arch_64) : sizeof(struct fat_arch);
    uint32_t count = OSSwapBigToHostInt32(header.nfat_arch);
    uint64_t tableEnd = sizeof(header) + count * stride;
    if (!count || tableEnd > length) return NSObjectFileImageFormat;

    int bestRank = -1;
    uint64_t sliceOffset = 0, sliceLength = 0;
    for (uint32_t index = 0; index < count; ++index) {
        union { struct fat_arch narrow; struct fat_arch_64 wide; } item;
        if (pread(fd, &item, stride, (off_t)(sizeof(header) + index * stride)) != (ssize_t)stride)
            return NSObjectFileImageFormat;
        uint32_t cpu, variant;
        uint64_t offset, size;
        if (wide) {
            swap_fat_arch_64(&item.wide, 1, NX_LittleEndian);
            cpu = item.wide.cputype;
            variant = item.wide.cpusubtype;
            offset = item.wide.offset;
            size = item.wide.size;
        } else {
            swap_fat_arch(&item.narrow, 1, NX_LittleEndian);
            cpu = item.narrow.cputype;
            variant = item.narrow.cpusubtype;
            offset = item.narrow.offset;
            size = item.narrow.size;
        }
        if (offset < tableEnd || offset > length || size > length - offset) return NSObjectFileImageFormat;
        if (cpu != (uint32_t)bundleCPU) continue;
        variant &= 0xffffff;
        int rank = cpu == CPU_TYPE_ARM64 ? (variant <= 1 ? 3 : 2) : (variant == 3 ? 4 : 1);
        if (rank <= bestRank) continue;
        bestRank = rank;
        sliceOffset = offset;
        sliceLength = size;
    }
    return bestRank < 0 ? NSObjectFileImageArch : inspectBundleSlice(fd, sliceOffset, sliceLength);
}

NSObjectFileImageReturnCode NSCreateObjectFileImageFromFile(const char *path, NSObjectFileImage *image) {
    if (!image) return NSObjectFileImageFailure;
    *image = NULL;
    if (!path || !*path) return NSObjectFileImageAccess;
    char *resolved = realpath(path, NULL);
    if (!resolved) return NSObjectFileImageAccess;
    int fd = open(resolved, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) {
        free(resolved);
        return NSObjectFileImageAccess;
    }
    struct stat info;
    NSObjectFileImageReturnCode status = fstat(fd, &info) == 0 && S_ISREG(info.st_mode) ?
        inspectBundle(fd, (uint64_t)info.st_size) : NSObjectFileImageAccess;
    close(fd);
    if (status == NSObjectFileImageSuccess) {
        NSObjectFileImage result = malloc(sizeof(*result));
        if (result) {
            result->path = resolved;
            *image = result;
            return status;
        }
        status = NSObjectFileImageFailure;
    }
    free(resolved);
    return status;
}

bool NSDestroyObjectFileImage(NSObjectFileImage image) {
    if (!image) return false;
    free(image->path);
    free(image);
    return true;
}

NSModule NSLinkModule(NSObjectFileImage image, const char *name, uint32_t options) {
    const uint32_t supported = NSLINKMODULE_OPTION_BINDNOW | NSLINKMODULE_OPTION_PRIVATE |
                               NSLINKMODULE_OPTION_RETURN_ON_ERROR;
    if (!image || (options & ~supported)) {
        recordLinkError(NSLinkEditOtherError, EINVAL, name, "Unsupported module link options or image");
        return NULL;
    }
    NSModule module = calloc(1, sizeof(*module));
    if (module) module->path = strdup(image->path);
    if (!module || !module->path) {
        free(module);
        recordLinkError(NSLinkEditUnixResourceError, ENOMEM, image->path, "Unable to allocate a module");
        return NULL;
    }
    module->mode = (options & NSLINKMODULE_OPTION_PRIVATE ? RTLD_LOCAL : RTLD_GLOBAL) | RTLD_FIRST;
    module->handle = dlopen(module->path, module->mode |
        (options & NSLINKMODULE_OPTION_BINDNOW ? RTLD_NOW : RTLD_LAZY));
    if (!module->handle) {
        recordLinkError(NSLinkEditOtherError, 0, module->path, dlerror());
        free(module->path);
        free(module);
        return NULL;
    }
    return module;
}

bool NSUnLinkModule(NSModule module, uint32_t options) {
    if (!module || (options & ~(NSUNLINKMODULE_OPTION_KEEP_MEMORY_MAPPED | NSUNLINKMODULE_OPTION_RESET_LAZY_REFERENCES)))
        return false;
    if (options & NSUNLINKMODULE_OPTION_KEEP_MEMORY_MAPPED) {
        void *pinned = dlopen(module->path, module->mode | RTLD_LAZY | RTLD_NOLOAD | RTLD_NODELETE);
        if (!pinned) return false;
        dlclose(pinned);
    }
    if (dlclose(module->handle)) return false;
    free(module->path);
    free(module);
    return true;
}

NSSymbol NSLookupSymbolInModule(NSModule module, const char *name) {
    if (!module || !name || name[0] != '_' || !name[1]) return NULL;
    void *address = dlsym(module->handle, name + 1);
    if (!address) recordLinkError(NSLinkEditUndefinedError, 0, module->path, dlerror());
    return (NSSymbol)address;
}

void *NSAddressOfSymbol(NSSymbol symbol) { return (void *)symbol; }

void NSLinkEditError(NSLinkEditErrors *category, int *error, const char **file, const char **message) {
    if (category) *category = linkError.category;
    if (error) *error = linkError.code;
    if (file) *file = linkError.file;
    if (message) *message = linkError.message;
}

#if defined(__arm64__)
#define mine_host_execute_header mine_host_arm64_execute_header
#define mine_host_image_containing mine_host_arm64_image_containing
#define mine_host_image_immutable mine_host_arm64_image_immutable
#define mine_host_program_sdk_at_least mine_host_arm64_program_sdk_at_least
#define mine_host_objc_notify_register mine_host_arm64_objc_notify_register
#define mine_host_image_count mine_host_arm64_image_count
#define mine_host_image_header mine_host_arm64_image_header
#define mine_host_image_slide mine_host_arm64_image_slide
#define mine_host_image_name mine_host_arm64_image_name
#define mine_host_dladdr mine_host_arm64_dladdr
#define mine_host_unwind_sections mine_host_arm64_unwind_sections
#define mine_host_register_add_image mine_host_arm64_register_add_image
#define mine_host_register_remove_image mine_host_arm64_register_remove_image
#endif

extern void *mine_host_execute_header(void);
extern const void *mine_host_image_containing(const void *, int);
extern bool mine_host_image_immutable(const void *, size_t);
extern bool mine_host_program_sdk_at_least(uint32_t, uint32_t);
extern void mine_host_objc_notify_register(_dyld_objc_notify_mapped, _dyld_objc_notify_init,
                                           _dyld_objc_notify_unmapped);
extern unsigned int mine_host_image_count(void);
extern const void *mine_host_image_header(unsigned int);
extern long mine_host_image_slide(unsigned int);
extern const char *mine_host_image_name(unsigned int);
extern int mine_host_dladdr(const void *, Dl_info *);
extern int mine_host_unwind_sections(void *, struct dyld_unwind_sections *);
extern void mine_host_register_add_image(void (*)(const void *, long));
extern void mine_host_register_remove_image(void (*)(const struct mach_header *, long));

unsigned int _dyld_image_count(void) {
    return mine_host_image_count();
}
const void *_dyld_get_image_header(unsigned int index) {
    return mine_host_image_header(index);
}
long _dyld_get_image_vmaddr_slide(unsigned int index) {
    return mine_host_image_slide(index);
}
const char *_dyld_get_image_name(unsigned int index) {
    return mine_host_image_name(index);
}
int dladdr(const void *address, Dl_info *info) {
    return mine_host_dladdr(address, info);
}
bool _dyld_find_unwind_sections(void *address, struct dyld_unwind_sections *info) {
    return mine_host_unwind_sections(address, info) != 0;
}
void _dyld_register_func_for_add_image(void (*callback)(const void *, long)) {
    mine_host_register_add_image(callback);
}
void _dyld_register_func_for_remove_image(void (*callback)(const struct mach_header *, long)) {
    mine_host_register_remove_image(callback);
}
struct mach_header *_NSGetMachExecuteHeader(void) {
    return mine_host_execute_header();
}
const char *dyld_image_path_containing_address(const void *address) {
    return mine_host_image_containing(address, 0);
}
const struct mach_header *dyld_image_header_containing_address(const void *address) {
    return mine_host_image_containing(address, 1);
}
bool _dyld_is_memory_immutable(const void *address, size_t length) {
    return mine_host_image_immutable(address, length);
}
/* macOS facts for the named version sets in the pinned MIT OpenSwiftUI
 * Semantic/Semantics.swift. This port admits only the actual main platform;
 * unsupported release-set queries keep the existing host error path. */
static bool mine_macos_release_set(dyld_build_version_t *version) {
    if (version->platform != UINT32_MAX) return true;
    static const struct {uint32_t set, macos;} releases[] = {
        {0x07e30901,0x000a0f00}, {0x07e31201,0x000a0f01},
        {0x07e40301,0x000a0f04}, {0x07e40901,0x000a1000},
        {0x07e41015,0x000a1000}, {0x07e50301,0x000b0300},
        {0x07e50901,0x000c0000}, {0x07e51201,0x000c0100},
        {0x07e60301,0x000c0300}, {0x07e60901,0x000d0000},
        {0x07e62300,0x000d0300}, {0x07e70901,0x000e0000},
        {0x07e70d01,0x000e0200}, {0x07e80000,0x000f0000},
        {0x07e80100,0x000f0100}, {0x07e80200,0x000f0200},
        {0x07e80400,0x000f0400}, {0x07e90000,0x001a0000}
    };
    for (size_t i=0;i<sizeof(releases)/sizeof(releases[0]);i++)
        if (version->version==releases[i].set) {
            version->platform=1;version->version=releases[i].macos;return true;
        }
    return false;
}
bool _availability_version_check(uint32_t count,const dyld_build_version_t *versions) {
    if (!versions || !count)
        return false;
    const struct mine_guest_identity *profile=mine_guest_identity_profile();
    const uint32_t current=(profile->mac_major<<16)|(profile->mac_minor<<8)|profile->mac_patch;
    for (uint32_t i=0;i<count;i++) {
        dyld_build_version_t version=versions[i];
        if (mine_macos_release_set(&version) && version.platform==PLATFORM_MACOS && version.version<=current)
            return true;
    }
    return false;
}
int __availability_version_check(uint32_t count,const dyld_build_version_t *versions) {
    return _availability_version_check(count,versions);
}
bool dyld_program_sdk_at_least(dyld_build_version_t version) {
    mine_macos_release_set(&version);
    return mine_host_program_sdk_at_least(version.platform, version.version);
}
bool dyld_program_minos_at_least(dyld_build_version_t version) {
    if (!mine_macos_release_set(&version)) {
        /* Preserve the existing explicit unsupported policy, not a true guess. */
        return mine_host_program_sdk_at_least(version.platform,version.version);
    }
    const struct mach_header_64 *header=(const void*)_NSGetMachExecuteHeader();
    if (!header||header->magic!=MH_MAGIC_64) return false;
    const unsigned char *commands=(const void*)(header+1);size_t offset=0;
    for(uint32_t i=0;i<header->ncmds;i++) {
        if(offset>header->sizeofcmds||header->sizeofcmds-offset<sizeof(struct load_command))return false;
        const struct load_command *command=(const void*)(commands+offset);
        if(command->cmdsize<sizeof(*command)||command->cmdsize>header->sizeofcmds-offset)return false;
        if(command->cmd==LC_BUILD_VERSION) {
            if(command->cmdsize<sizeof(struct build_version_command))return false;
            const struct build_version_command *build=(const void*)command;
            return build->platform==version.platform&&build->minos>=version.version;
        }
        if(command->cmd==LC_VERSION_MIN_MACOSX) {
            if(command->cmdsize<sizeof(struct version_min_command))return false;
            const struct version_min_command *build=(const void*)command;
            return version.platform==1&&build->version>=version.version;
        }
        offset+=command->cmdsize;
    }
    return false;
}
void _dyld_objc_notify_register(_dyld_objc_notify_mapped mapped, _dyld_objc_notify_init init,
                                _dyld_objc_notify_unmapped unmapped) {
    mine_host_objc_notify_register(mapped, init, unmapped);
}

/* Mine loads individual source-built images. No dyld shared cache or
 * precomputed ObjC closure tables exist. These queries describe those optional
 * optimizations, not the runtime's ordinary class/protocol/selector registries. */
const void *_dyld_get_shared_cache_range(size_t *length) {
    (void)length; /* No range: as in dyld2, the output is not written. */
    return 0;
}
bool dyld_shared_cache_some_image_overridden(void) {
    return false;
}
bool _dyld_shared_cache_contains_path(const char *path) {
    (void)path;
    return false;
}
const char *_dyld_get_objc_selector(const char *name) {
    (void)name;
    return 0;
}
void _dyld_for_each_objc_class(const char *name, void (^callback)(void *, bool, bool *)) {
    (void)name;
    (void)callback;
}
void _dyld_for_each_objc_protocol(const char *name, void (^callback)(void *, bool, bool *)) {
    (void)name;
    (void)callback;
}

/* Accept a valid, readable 64-bit header supplied by the caller, including
 * headers outside the loader's registry. Walk only the advertised commands.
 * Section addresses are VM addresses plus the slide derived from __TEXT. */
static uint8_t *image_data(const struct mach_header_64 *header, const char *segment,
                           const char *section, unsigned long *size) {
    if (!header || header->magic != MH_MAGIC_64 || !segment || !size)
        return 0;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    uintptr_t slide = 0;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (offset > header->sizeofcmds ||
            header->sizeofcmds - offset < sizeof(struct load_command))
            return 0;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize > header->sizeofcmds - offset)
            return 0;
        if (command->cmd == LC_SEGMENT_64) {
            if (command->cmdsize < sizeof(struct segment_command_64))
                return 0;
            const struct segment_command_64 *seg = (const void *)command;
            if (seg->nsects > (command->cmdsize - sizeof(*seg)) / sizeof(struct section_64))
                return 0;
            if (!strncmp(seg->segname, SEG_TEXT, 16))
                slide = (uintptr_t)header - seg->vmaddr;
            if (!strncmp(seg->segname, segment, 16)) {
                if (!section) {
                    *size = seg->vmsize;
                    return (uint8_t *)(slide + seg->vmaddr);
                }
                const struct section_64 *sections = (const void *)(seg + 1);
                for (uint32_t j = 0; j < seg->nsects; ++j)
                    if (!strncmp(sections[j].segname, segment, 16) &&
                        !strncmp(sections[j].sectname, section, 16)) {
                        *size = sections[j].size;
                        return (uint8_t *)(slide + sections[j].addr);
                    }
            }
        }
        offset += command->cmdsize;
    }
    return 0; /* A miss leaves the size output unchanged, matching libmacho. */
}
uint8_t *getsectiondata(const struct mach_header_64 *header, const char *segment,
                        const char *section, unsigned long *size) {
    return section ? image_data(header, segment, section, size) : 0;
}
uint8_t *getsegmentdata(const struct mach_header_64 *header, const char *segment,
                        unsigned long *size) {
    return image_data(header, segment, 0, size);
}
const struct section_64 *getsectbynamefromheader_64(const struct mach_header_64 *header,
                                                  const char *segment, const char *section) {
    if (!header || header->magic != MH_MAGIC_64 || !segment || !section)
        return NULL;
    const uint8_t *commands = (const uint8_t *)(header + 1);
    size_t offset = 0;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (offset > header->sizeofcmds || header->sizeofcmds - offset < sizeof(struct load_command))
            return NULL;
        const struct load_command *command = (const void *)(commands + offset);
        if (command->cmdsize < sizeof(*command) || command->cmdsize > header->sizeofcmds - offset)
            return NULL;
        if (command->cmd == LC_SEGMENT_64) {
            if (command->cmdsize < sizeof(struct segment_command_64))
                return NULL;
            const struct segment_command_64 *seg = (const void *)command;
            if (seg->nsects > (command->cmdsize - sizeof(*seg)) / sizeof(struct section_64))
                return NULL;
            const struct section_64 *sections = (const void *)(seg + 1);
            if (!strncmp(seg->segname, segment, 16))
                for (uint32_t j = 0; j < seg->nsects; ++j)
                    if (!strncmp(sections[j].segname, segment, 16) &&
                        !strncmp(sections[j].sectname, section, 16))
                        return &sections[j];
        }
        offset += command->cmdsize;
    }
    return NULL;
}

char *getsectdatafromheader_64(const struct mach_header_64 *header, const char *segment,
                               const char *section, uint64_t *size) {
    const struct section_64 *record = getsectbynamefromheader_64(header, segment, section);
    if (size) *size = record ? record->size : 0;
    return record ? (char *)(uintptr_t)record->addr : NULL;
}

void swap_fat_header(struct fat_header *header, enum NXByteOrder order) {
    (void)order;
    header->magic = __builtin_bswap32(header->magic);
    header->nfat_arch = __builtin_bswap32(header->nfat_arch);
}

void swap_fat_arch(struct fat_arch *entries, uint32_t count, enum NXByteOrder order) {
    (void)order;
    for (uint32_t i = 0; i < count; ++i) {
        struct fat_arch *entry = &entries[i];
        entry->cputype = (cpu_type_t)__builtin_bswap32((uint32_t)entry->cputype);
        entry->cpusubtype = (cpu_subtype_t)__builtin_bswap32((uint32_t)entry->cpusubtype);
        entry->offset = __builtin_bswap32(entry->offset);
        entry->size = __builtin_bswap32(entry->size);
        entry->align = __builtin_bswap32(entry->align);
    }
}

void swap_fat_arch_64(struct fat_arch_64 *entries, uint32_t count, enum NXByteOrder order) {
    (void)order;
    for (uint32_t i = 0; i < count; ++i) {
        struct fat_arch_64 *entry = &entries[i];
        entry->cputype = (cpu_type_t)__builtin_bswap32((uint32_t)entry->cputype);
        entry->cpusubtype = (cpu_subtype_t)__builtin_bswap32((uint32_t)entry->cpusubtype);
        entry->offset = __builtin_bswap64(entry->offset);
        entry->size = __builtin_bswap64(entry->size);
        entry->align = __builtin_bswap32(entry->align);
        entry->reserved = __builtin_bswap32(entry->reserved);
    }
}
