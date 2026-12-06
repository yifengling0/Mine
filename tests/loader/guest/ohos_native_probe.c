/* SPDX-License-Identifier: MIT */
#include "../../../sdk/include/mine/file_abi.h"
#include "../../../sdk/include/mine/unwind_abi.h"
#include <mach/mach.h>
extern int mine_probe_library_value(void);
extern int mine_probe_tls_next(void);
extern int mine_host_arm64_thread_create(void **, void *(*)(void *), void *, __SIZE_TYPE__, __SIZE_TYPE__, int);
extern int mine_host_arm64_thread_join(void *, void **);
extern void *mine_host_arm64_main_thread(void);
extern int *mine_host_arm64_error(void);
extern int mine_host_arm64_close(int);
extern void *mine_host_arm64_calloc(__SIZE_TYPE__, __SIZE_TYPE__);
extern void *mine_host_arm64_realloc(void *, __SIZE_TYPE__);
extern __SIZE_TYPE__ mine_host_arm64_malloc_size(const void *);
extern void mine_host_arm64_free(void *);
extern int mine_host_arm64_getpid(void);
extern int mine_host_arm64_clock(int, long *, long *);
extern int mine_host_arm64_mutex(int, void *, int);
extern int mine_host_arm64_openat(int, const char *, int, unsigned);
extern int mine_host_arm64_stat_at(int, const char *, struct mine_stat64 *, int);
extern int mine_host_arm64_unlinkat(int, const char *, int);
extern long mine_host_arm64_write(int, const void *, __SIZE_TYPE__);
extern const void *mine_host_arm64_execute_header(void);
extern const void *mine_host_arm64_image_header(unsigned);
extern unsigned mine_host_arm64_image_count(void);
extern const void *mine_host_arm64_image_containing(uintptr_t, _Bool);
extern _Bool mine_host_arm64_unwind_sections(uintptr_t, struct dyld_unwind_sections *);
extern void *mine_host_arm64_dlopen(const char *, int);
extern void *mine_host_arm64_dlsym(void *, const char *, int);
extern char *mine_host_arm64_dlerror(void);
extern int mine_host_arm64_dlclose(void *);
extern void mine_host_arm64_register_add_image(void (*)(const void *, long));
extern void mine_host_arm64_register_remove_image(void (*)(const void *, long));
extern kern_return_t mine_host_arm64_vm_allocate(task_t, vm_address_t *, vm_size_t, int);
extern kern_return_t mine_host_arm64_vm_deallocate(task_t, vm_address_t, vm_size_t);
extern kern_return_t mine_host_arm64_task_get_special_port(task_t, int, mach_port_t *);
extern kern_return_t mine_host_arm64_mach_port_allocate(task_t, mach_port_right_t, mach_port_t *);
extern kern_return_t mine_host_arm64_mach_port_insert_right(task_t, mach_port_t, mach_port_t, unsigned);
extern kern_return_t mine_host_arm64_mach_port_destroy(task_t, mach_port_t);
extern mach_msg_return_t mine_host_arm64_mach_msg(mach_msg_header_t *, int, unsigned, unsigned,
                                               mach_port_t, unsigned, mach_port_t);

static unsigned adds, removes;
static const void *latest;
static void added(const void *header, long slide) {
    if (header && slide) {
        ++adds;
        latest = header;
    }
}
static void image_removed(const void *header, long slide) {
    if (header == latest && slide) ++removes;
}

static int check_mach(void) {
    const task_t task = 0x101;
    vm_address_t region = 0;
    if (mine_host_arm64_vm_allocate(task, &region, 16384, 1) || !region || (region & 16383))
        return 29;
    volatile char *bytes = (volatile char *)region;
    bytes[0] = 'M';
    bytes[16383] = bytes[0];
    if (bytes[16383] != 'M' || mine_host_arm64_vm_deallocate(task, region, 16384)) return 30;
    mach_port_t bootstrap = MACH_PORT_NULL, port = MACH_PORT_NULL;
    if (mine_host_arm64_task_get_special_port(task, TASK_BOOTSTRAP_PORT, &bootstrap) || !bootstrap ||
        mine_host_arm64_mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &port) ||
        mine_host_arm64_mach_port_insert_right(task, port, port, MACH_MSG_TYPE_MAKE_SEND))
        return 31;
    union {
        mach_msg_header_t header;
        unsigned char storage[128];
    } packet = {0};
    packet.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    packet.header.msgh_size = sizeof(mach_msg_header_t);
    packet.header.msgh_remote_port = port;
    packet.header.msgh_id = 1229;
    if (mine_host_arm64_mach_msg(&packet.header, MACH_SEND_MSG, sizeof(mach_msg_header_t), 0, 0, 0, 0))
        return 32;
    if (mine_host_arm64_mach_msg(&packet.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(packet),
                               port, 1000, 0) || packet.header.msgh_id != 1229 ||
        mine_host_arm64_mach_port_destroy(task, port))
        return 33;
    return 0;
}

static long darwin_call(long number, long argument, unsigned *carry) {
    register long x0 __asm__("x0") = argument;
    register long x16 __asm__("x16") = number;
    __asm__ volatile("svc #0x80\n\tcset %w2, cs"
                     : "+r"(x0), "+r"(x16), "=r"(*carry) : : "x1", "cc", "memory");
    return x0;
}

static void **guest_tsd(void) {
    __UINTPTR_TYPE__ pointer;
    __asm__ volatile("mrs %0, tpidrro_el0" : "=r"(pointer));
    return (void **)(pointer & ~(__UINTPTR_TYPE__)7);
}

static void *check_worker(void *main_tsd) {
    void **slots = guest_tsd();
    if (!slots || slots == main_tsd || slots[0] == mine_host_arm64_main_thread() || !slots[1] || !slots[3])
        return 0;
    if (slots[1] != mine_host_arm64_error() || *mine_host_arm64_error() != 0) return 0;
    if (mine_probe_tls_next() != 5 || mine_probe_tls_next() != 6) return 0;
    return slots[0];
}

int main(int argc, char **argv, char **environment) {
    if (argc != 1 || !argv || !argv[0] || argv[1] || !environment || environment[0]) return 1;
    if (mine_probe_library_value() != 54) return 2;
    if (mine_probe_tls_next() != 5 || mine_probe_tls_next() != 6) return 3;
    void **slots = guest_tsd();
    if (!slots || slots[0] != mine_host_arm64_main_thread() || !slots[1] || !slots[3]) return 4;
    if (slots[1] != mine_host_arm64_error() || mine_host_arm64_close(-1) != -1 ||
        *mine_host_arm64_error() != 9) return 8;
    void *worker = 0;
    void *result = 0;
    if (mine_host_arm64_thread_create(&worker, check_worker, slots, 0, 4096, 0)) return 5;
    if (mine_host_arm64_thread_join(worker, &result) || !result || result != worker) return 6;
    if (mine_probe_tls_next() != 7 || guest_tsd() != slots) return 7;
    char *buffer = mine_host_arm64_calloc(3, 5);
    if (!buffer || buffer[14] || mine_host_arm64_malloc_size(buffer) < 15) return 9;
    buffer[14] = 42;
    buffer = mine_host_arm64_realloc(buffer, 257);
    if (!buffer || buffer[14] != 42 || mine_host_arm64_malloc_size(buffer) < 257) return 10;
    mine_host_arm64_free(buffer);
    long seconds, nanoseconds;
    if (mine_host_arm64_clock(6, &seconds, &nanoseconds) || seconds <= 0) return 11;
    unsigned long mutex[8] = {0};
    if (mine_host_arm64_mutex(0, mutex, 0) || mine_host_arm64_mutex(2, mutex, 0) ||
        mine_host_arm64_mutex(4, mutex, 0) || mine_host_arm64_mutex(1, mutex, 0)) return 12;
    unsigned carry;
    if (darwin_call(20, 0, &carry) != mine_host_arm64_getpid() || carry) return 13;
    if (darwin_call(6, -1, &carry) != 9 || !carry) return 14;
    if (darwin_call(65535, 0, &carry) != 78 || !carry) return 15;
    const char *name = "/Applications/.mine-abi-probe";
    const int fd = mine_host_arm64_openat(-2, name, 2 | 0x200 | 0x400, 0600);
    if (fd < 0) return 16;
    struct mine_stat64 by_fd, by_path;
    const int file_ok = mine_host_arm64_write(fd, "M", 1) == 1 &&
        !mine_host_arm64_stat_at(fd, 0, &by_fd, 0) && by_fd.size == 1 &&
        !mine_host_arm64_stat_at(-2, name, &by_path, 0) && by_path.inode == by_fd.inode;
    const int closed = mine_host_arm64_close(fd);
    const int removed = mine_host_arm64_unlinkat(-2, name, 0);
    if (!file_ok || closed || removed) return 17;
    const void *header = mine_host_arm64_execute_header();
    if (!header || mine_host_arm64_image_count() != 2 || mine_host_arm64_image_header(0) != header ||
        !mine_host_arm64_image_header(1) || mine_host_arm64_image_header(2)) return 18;
    if (mine_host_arm64_image_containing((uintptr_t)check_worker, 1) != header) return 19;
    struct dyld_unwind_sections unwind;
    if (!mine_host_arm64_unwind_sections((uintptr_t)check_worker, &unwind) || unwind.mh != header) return 20;
    mine_host_arm64_register_add_image(added);
    mine_host_arm64_register_remove_image(image_removed);
    if (adds != 2 || removes) return 28;
    if (mine_host_arm64_dlopen("@rpath/missing.dylib", 2) || !mine_host_arm64_dlerror() ||
        mine_host_arm64_dlerror()) return 21;
    void *plugin = mine_host_arm64_dlopen("@rpath/libMineDynamic.dylib", 2 | 4);
    if (!plugin || mine_host_arm64_image_count() != 3 || adds != 3) return 22;
    uintptr_t (*plugin_tsd)(void) = mine_host_arm64_dlsym(plugin, "mine_probe_plugin_tsd", 0);
    if (!plugin_tsd || plugin_tsd() != (uintptr_t)slots ||
        mine_host_arm64_dlsym((void *)-2, "mine_probe_plugin_tsd", 0)) return 23;
    void *second = mine_host_arm64_dlopen("libMineDynamic.dylib", 0x10 | 8);
    if (!second ||
        mine_host_arm64_dlsym((void *)-2, "mine_probe_plugin_tsd", 0) != (void *)plugin_tsd) return 24;
    int flag = 0;
    int (*register_finish)(int *) = mine_host_arm64_dlsym(plugin, "mine_probe_add_finalizer", 0);
    if (!register_finish || register_finish(&flag) || mine_host_arm64_dlclose(second) || flag ||
        mine_host_arm64_image_count() != 3) return 25;
    if (mine_host_arm64_dlclose(plugin) || flag != 73 || mine_host_arm64_image_count() != 2 || removes != 1 ||
        mine_host_arm64_dlopen("libMineDynamic.dylib", 0x10) || !mine_host_arm64_dlerror()) return 26;
    plugin = mine_host_arm64_dlopen("libMineDynamic.dylib", 2 | 4);
    plugin_tsd = plugin ? mine_host_arm64_dlsym(plugin, "mine_probe_plugin_tsd", 0) : 0;
    if (!plugin_tsd || plugin_tsd() != (uintptr_t)slots || adds != 4 ||
        mine_host_arm64_dlclose(plugin) || removes != 2) return 27;
    return check_mach();
}
