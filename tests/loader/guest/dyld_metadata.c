/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <mach-o/swap.h>
#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__arm64__)
#define PROBE_PAGE_ALIGNMENT 16384
#else
#define PROBE_PAGE_ALIGNMENT 4096
#endif
__attribute__((section("__TEXT,__mine_ro"), aligned(PROBE_PAGE_ALIGNMENT),
               used)) static const char readonly_data[4096] = "image metadata";
__attribute__((section("__DATA,__mine_rw"),
               aligned(PROBE_PAGE_ALIGNMENT))) static volatile unsigned char mutable_page[4096];
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "metadata:%d\n", __LINE__);                                            \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "release-set")) {
        dyld_program_sdk_at_least((dyld_build_version_t){0xffffffff, 1});
        return 99;
    }
    const struct mach_header_64 *header = (const void *)_NSGetMachExecuteHeader();
    CHECK((const void *)header == _dyld_get_image_header(0));
    CHECK(header->magic == MH_MAGIC_64);
    const uint32_t version_command = argc > 1 && !strcmp(argv[1], "modern") ?
        LC_BUILD_VERSION : LC_VERSION_MIN_MACOSX;
    uint32_t sdk = 0;
    const struct load_command *version = (const void *)(header + 1);
    for (unsigned i = 0; i < header->ncmds; ++i) {
        if (version->cmd == version_command) {
            if (version_command == LC_BUILD_VERSION)
                sdk = ((const struct build_version_command *)version)->sdk;
            else
                sdk = ((const struct version_min_command *)version)->sdk;
            break;
        }
        version = (const void *)((const char *)version + version->cmdsize);
    }
    CHECK(sdk);
    CHECK(dyld_image_header_containing_address((const void *)main) == (const void *)header);
    CHECK(dyld_image_header_containing_address((const void *)mutable_page) == (const void *)header);
    CHECK(!strcmp(dyld_image_path_containing_address((const void *)main), _dyld_get_image_name(0)));
    CHECK(!dyld_image_header_containing_address(&header));
    CHECK(!dyld_image_path_containing_address(0));
    CHECK(!_dyld_shared_cache_contains_path("/usr/lib/libSystem.B.dylib"));
    unsigned long size = 99;
    CHECK(getsectiondata(header, "__TEXT", "__mine_ro", &size) == (const void *)readonly_data);
    CHECK(size == sizeof(readonly_data));
    CHECK(getsegmentdata(header, "__TEXT", &size) == (const void *)header);
    CHECK(size >= sizeof(*header) + header->sizeofcmds);
    CHECK(!_dyld_is_memory_immutable(header, size + 1));
    size = 99;
    CHECK(!getsectiondata(header, "__TEXT", "__absent", &size) && size == 99);
    CHECK(!getsegmentdata(header, "__absent", &size) && size == 99);
    CHECK(_dyld_is_memory_immutable(readonly_data, sizeof(readonly_data)));
    CHECK(vm_protect(mach_task_self(), (vm_address_t)readonly_data, 4096, 0, VM_PROT_NONE) == 0);
    CHECK(!_dyld_is_memory_immutable(readonly_data, sizeof(readonly_data)));
    CHECK(vm_protect(mach_task_self(), (vm_address_t)readonly_data, 4096, 0, VM_PROT_READ) == 0);
    CHECK(_dyld_is_memory_immutable(readonly_data, sizeof(readonly_data)));
    CHECK(_dyld_is_memory_immutable((const void *)main, 1));
    CHECK(!_dyld_is_memory_immutable((const void *)mutable_page, 4096));
    CHECK(!_dyld_is_memory_immutable(&header, sizeof(header)));
    CHECK(!_dyld_is_memory_immutable(readonly_data, SIZE_MAX));
    CHECK(vm_protect(mach_task_self(), (vm_address_t)mutable_page, 4096, 0, VM_PROT_READ) == 0);
    CHECK(!_dyld_is_memory_immutable((const void *)mutable_page, 4096));
    CHECK(vm_protect(mach_task_self(), (vm_address_t)mutable_page, 4096, 0,
                     VM_PROT_READ | VM_PROT_WRITE) == 0);
    mutable_page[0] = 17;
    CHECK(!_dyld_is_memory_immutable((const void *)mutable_page, 1));
    vm_address_t memory = 0;
    CHECK(vm_allocate(mach_task_self(), &memory, 4096, VM_FLAGS_ANYWHERE) == 0);
    CHECK(vm_protect(mach_task_self(), memory, 4096, 0, VM_PROT_READ) == 0);
    CHECK(!_dyld_is_memory_immutable((void *)memory, 1));
    CHECK(!dyld_image_header_containing_address((void *)memory));
    CHECK(vm_deallocate(mach_task_self(), memory, 4096) == 0);
    if (argc > 1 && !strcmp(argv[1], "gap")) {
        const struct load_command *command = (const void *)(header + 1);
        int checked = 0;
        for (unsigned i = 0; i < header->ncmds; ++i) {
            if (command->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *segment = (const void *)command;
                if (!strcmp(segment->segname, "__LINKEDIT")) {
                    void *gap = (void *)(segment->vmaddr + _dyld_get_image_vmaddr_slide(0) - 4096);
                    Dl_info info;
                    CHECK(!dyld_image_header_containing_address(gap));
                    CHECK(!dyld_image_path_containing_address(gap));
                    CHECK(!_dyld_is_memory_immutable(gap, 1) && !dladdr(gap, &info));
                    checked = 1;
                }
            }
            command = (const void *)((const char *)command + command->cmdsize);
        }
        CHECK(checked);
    }

    /* A readable caller-owned header must also work; no loaded-image lookup. */
    struct {
        struct mach_header_64 header;
        struct segment_command_64 text;
        struct section_64 section;
        char bytes[13];
    } synthetic = {0};
    synthetic.header.magic = MH_MAGIC_64;
    synthetic.header.ncmds = 1;
    synthetic.header.sizeofcmds = sizeof(synthetic.text) + sizeof(synthetic.section);
    synthetic.text.cmd = LC_SEGMENT_64;
    synthetic.text.cmdsize = synthetic.header.sizeofcmds;
    strcpy(synthetic.text.segname, "__TEXT");
    synthetic.text.vmaddr = 0x1000000;
    synthetic.text.vmsize = sizeof(synthetic);
    synthetic.text.nsects = 1;
    strcpy(synthetic.section.segname, "__TEXT");
    memcpy(synthetic.section.sectname, "abcdefghijklmnop", 16);
    synthetic.section.addr =
        synthetic.text.vmaddr + (uintptr_t)synthetic.bytes - (uintptr_t)&synthetic;
    synthetic.section.size = sizeof(synthetic.bytes);
    CHECK(getsectiondata(&synthetic.header, "__TEXT", "abcdefghijklmnop", &size) ==
          (void *)synthetic.bytes);
    CHECK(size == sizeof(synthetic.bytes));
    uint64_t preferredSize = 0;
    CHECK((uintptr_t)getsectdatafromheader_64(&synthetic.header, "__TEXT", "abcdefghijklmnop", &preferredSize) ==
          synthetic.section.addr);
    CHECK(preferredSize == sizeof(synthetic.bytes));
    CHECK(!getsectdatafromheader_64(&synthetic.header, "__TEXT", "__absent", &preferredSize) && !preferredSize);
    struct fat_header fat = {FAT_CIGAM_64, 0x02000000};
    swap_fat_header(&fat, NX_LittleEndian);
    CHECK(fat.magic == FAT_MAGIC_64 && fat.nfat_arch == 2);
    struct fat_arch arch = {0x07000001, 0x03000000, 0x10000000, 0x20000000, 0x04000000};
    swap_fat_arch(&arch, 1, NX_LittleEndian);
    CHECK(arch.cputype == CPU_TYPE_X86_64 && arch.cpusubtype == 3 &&
          arch.offset == 16 && arch.size == 32 && arch.align == 4);
    struct fat_arch_64 wide = {0x07000001, 0x03000000, UINT64_C(0x0100000001000000),
                               UINT64_C(0x0200000000000000), 0x05000000, 0};
    swap_fat_arch_64(&wide, 1, NX_LittleEndian);
    CHECK(wide.cputype == CPU_TYPE_X86_64 && wide.cpusubtype == 3 &&
          wide.offset == UINT64_C(0x100000001) && wide.size == 2 && wide.align == 5);
    synthetic.text.nsects = 2;
    CHECK(!getsectiondata(&synthetic.header, "__TEXT", "abcdefghijklmnop", &size));
    synthetic.text.cmdsize = 0;
    CHECK(!getsegmentdata(&synthetic.header, "__TEXT", &size));
    CHECK(dyld_program_sdk_at_least((dyld_build_version_t){1, sdk}));
    CHECK(!dyld_program_sdk_at_least((dyld_build_version_t){1, sdk + 1}));
    CHECK(!dyld_program_sdk_at_least((dyld_build_version_t){2, 0xa0000}));
    CHECK(dyld_program_sdk_at_least(dyld_fall_2018_os_versions) == (sdk >= 0xa0e00));
    CHECK(dyld_program_sdk_at_least(dyld_fall_2020_os_versions) == (sdk >= 0xa1000));
    size = 99;
    CHECK(!_dyld_get_shared_cache_range(&size) && size == 99);
    CHECK(!dyld_shared_cache_some_image_overridden());
    CHECK(!_dyld_get_objc_selector("description"));
    /* No precomputed closures: an invalid callback must never be invoked. */
    _dyld_for_each_objc_class("NSObject", (void (^)(void *, bool, bool *))(uintptr_t)1);
    _dyld_for_each_objc_protocol("NSObject", (void (^)(void *, bool, bool *))(uintptr_t)1);
    puts("dyld:sections slide address-ownership readonly-vm sdk no-shared-cache");
    return 0;
}
