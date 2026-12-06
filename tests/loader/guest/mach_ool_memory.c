/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <servers/bootstrap.h>
#include <sys/event.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)
enum { mainBytes = 2 * 1024 * 1024 + 173, moveBytes = 17039 };
static const uint32_t cookie = 0xf32d9a71;
struct Request {
    mach_msg_base_t base;
    mach_msg_ool_descriptor_t copied;
    mach_msg_port_descriptor_t notify;
    mach_msg_ool_descriptor_t moved;
    mach_msg_ool_descriptor_t empty;
    uint32_t cookie;
};
struct Reply {
    mach_msg_base_t base;
    mach_msg_ool_descriptor_t memory;
    uint32_t cookie;
};
_Static_assert(sizeof(struct Request) == 92 && sizeof(struct Reply) == 48, "LP64 Mach descriptor layout");
_Static_assert(offsetof(mach_msg_ool_descriptor_t, type) == 11, "LP64 Mach type offset");

static unsigned char pattern(size_t index, unsigned seed) {
    return (index * 17 ^ index / 257 ^ seed) & 255;
}
static void fill(void *buffer, size_t bytes, unsigned seed) {
    unsigned char *data = buffer;
    for (size_t i = 0; i < bytes; ++i) data[i] = pattern(i, seed);
}
static int verify(const void *buffer, size_t bytes, unsigned seed) {
    const unsigned char *data = buffer;
    for (size_t i = 0; i < bytes; ++i)
        if (data[i] != pattern(i, seed)) return 0;
    return 1;
}
static unsigned char *allocate(size_t bytes) {
    mach_vm_address_t value = 0;
    if (mach_vm_allocate(mach_task_self(), &value, bytes, VM_FLAGS_ANYWHERE)) return NULL;
    return (unsigned char *)value;
}
static kern_return_t protection(const void *address, size_t bytes) {
    return mach_vm_protect(mach_task_self(), (mach_vm_address_t)address, bytes, FALSE, VM_PROT_READ);
}
static mach_msg_return_t send_control(mach_port_t port, unsigned disposition, int id) {
    mach_msg_header_t msg = {MACH_MSGH_BITS(disposition, 0), sizeof(msg), port, 0, 0, id};
    return mach_msg_send(&msg);
}
static mach_msg_return_t receive(mach_port_t port, mach_msg_header_t *message, unsigned size, int options) {
    return mach_msg(message, MACH_RCV_MSG | MACH_RCV_TIMEOUT | options, 0, size, port, 4000, 0);
}

static int server(const char *name) {
    mach_port_t port;
    CHECK(!bootstrap_check_in(bootstrap_port, name, &port));
    puts("READY");
    fflush(stdout);

    struct Request request;
    mach_msg_header_t small;
    CHECK(receive(port, &small, sizeof(small), MACH_RCV_LARGE) == MACH_RCV_TOO_LARGE);
    CHECK(small.msgh_size == sizeof(request));
    CHECK(!receive(port, &request.base.header, sizeof(request), 0));
    CHECK(!receive(port, &small, sizeof(small), 0) && small.msgh_id == 12);
    CHECK(request.base.header.msgh_id == 10 && request.cookie == cookie);
    CHECK(request.base.header.msgh_bits & MACH_MSGH_BITS_COMPLEX);
    CHECK(request.notify.name && request.notify.disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE);
    CHECK(request.copied.address && request.copied.size == mainBytes && request.copied.deallocate);
    CHECK(request.moved.address && request.moved.size == moveBytes && request.moved.deallocate);
    CHECK(!request.empty.address && !request.empty.size);
    CHECK(!((uintptr_t)request.copied.address & vm_page_mask));
    CHECK(!((uintptr_t)request.moved.address & vm_page_mask));
    CHECK(verify(request.copied.address, mainBytes, 61));
    CHECK(verify(request.moved.address, moveBytes, 73));
    CHECK(!((const unsigned char *)request.moved.address)[moveBytes]);
    CHECK(!send_control(request.notify.name, MACH_MSG_TYPE_MOVE_SEND_ONCE, 13));
    request.notify.name = MACH_PORT_NULL;

    // A received copy is writable and may itself transfer ownership on reply.
    unsigned char *copied = request.copied.address;
    copied[0] = 0x5a;
    struct Reply response = {
        {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0),
          sizeof(response), request.base.header.msgh_remote_port, 0, 0, 14}, {1}},
        {copied, 1, MACH_MSG_VIRTUAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, mainBytes}, cookie
    };
    CHECK(!mach_msg_send(&response.base.header));
    CHECK(protection(copied, mainBytes) != KERN_SUCCESS);
    request.copied.address = NULL;
    request.base.header.msgh_remote_port = MACH_PORT_NULL;
    void *moved = request.moved.address;
    mach_msg_destroy(&request.base.header);
    CHECK(protection(moved, moveBytes) != KERN_SUCCESS);
    CHECK(!mach_port_destroy(mach_task_self(), port));
    return 0;
}

static int client(const char *name) {
    mach_port_t service, reply, notify;
    CHECK(!bootstrap_look_up(bootstrap_port, name, &service));
    CHECK(!mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &reply));
    CHECK(!mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &notify));
    unsigned char *base = allocate(mainBytes + 5);
    unsigned char *move = allocate(moveBytes + 27);
    CHECK(base && move);
    fill(base + 5, mainBytes, 61);
    fill(move + 27, moveBytes, 73);
    struct Request request = {
        {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE),
          sizeof(request), service, reply, 0, 10}, {4}},
        {base + 5, 0, MACH_MSG_PHYSICAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, mainBytes},
        {.name = notify, .disposition = MACH_MSG_TYPE_MAKE_SEND_ONCE},
        {move + 27, 1, MACH_MSG_VIRTUAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, moveBytes},
        {(void *)1, 0, MACH_MSG_VIRTUAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, 0}, cookie
    };
    request.copied.size = 64 * 1024 * 1024 + 1u;
    CHECK(mach_msg_send(&request.base.header) == MACH_SEND_TOO_LARGE);
    request.copied.size = mainBytes;
    request.copied.address = (void *)1;
    CHECK(mach_msg_send(&request.base.header) == MACH_SEND_INVALID_MEMORY);
    request.copied.address = base + 5;
    request.moved.copy = 7;
    CHECK(mach_msg_send(&request.base.header) == MACH_SEND_INVALID_TYPE);
    request.moved.copy = MACH_MSG_VIRTUAL_COPY;
    CHECK(verify(move + 27, moveBytes, 73));
    CHECK(!mach_msg_send(&request.base.header));
    CHECK(protection(move, moveBytes) != KERN_SUCCESS);
    base[5] = 0xc3;
    CHECK(!send_control(service, MACH_MSG_TYPE_COPY_SEND, 12));

    mach_msg_header_t small;
    CHECK(!receive(notify, &small, sizeof(small), 0) && small.msgh_id == 13);
    struct Reply response;
    CHECK(!receive(reply, &response.base.header, sizeof(response), 0));
    CHECK(response.base.header.msgh_id == 14 && response.cookie == cookie);
    CHECK(response.memory.size == mainBytes && response.memory.deallocate);
    unsigned char *copied = response.memory.address;
    CHECK(copied && copied[0] == 0x5a && base[5] == 0xc3);
    CHECK(copied[mainBytes - 1] == pattern(mainBytes - 1, 61));
    mach_msg_destroy(&response.base.header);
    CHECK(protection(copied, mainBytes) != KERN_SUCCESS);
    CHECK(!mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)base, mainBytes + 5));
    CHECK(!mach_port_destroy(mach_task_self(), reply));
    CHECK(!mach_port_destroy(mach_task_self(), notify));
    CHECK(!mach_port_deallocate(mach_task_self(), service));
    return 0;
}

static int protect_copy(void) {
    const task_t task = mach_task_self();
    const vm_size_t size = vm_page_size;
    mach_vm_address_t source = (mach_vm_address_t)allocate(size), alias = 0;
    vm_prot_t current, maximum;
    CHECK(source);
    *(volatile unsigned char *)source = 42;
    CHECK(!mach_vm_remap(task, &alias, size, 0, VM_FLAGS_ANYWHERE, task, source,
                         FALSE, &current, &maximum, VM_INHERIT_SHARE));
    CHECK(!mach_vm_protect(task, source, size, TRUE, VM_PROT_READ));
    CHECK(!vm_protect(task, source, 0, FALSE, VM_PROT_DEFAULT | VM_PROT_COPY));
    CHECK(mach_vm_protect(task, source, size, FALSE, VM_PROT_DEFAULT) == KERN_PROTECTION_FAILURE);
    CHECK(mach_vm_protect(task, source, 0, FALSE, VM_PROT_IS_MASK) == KERN_INVALID_ARGUMENT);
    CHECK(!mach_vm_protect(task, source + 1, 1, FALSE, VM_PROT_DEFAULT | VM_PROT_COPY));
    CHECK(*(volatile unsigned char *)source == 42);
    *(volatile unsigned char *)source = 100;
    CHECK(*(volatile unsigned char *)alias == 42);
    CHECK(!mach_vm_deallocate(task, source, size));
    CHECK(!mach_vm_deallocate(task, alias, size));
    return 0;
}

static int local(void) {
    CHECK(!protect_copy());
    mach_port_t port;
    CHECK(!mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port));
    unsigned char *source = allocate(moveBytes);
    CHECK(source);
    fill(source, moveBytes, 82);
    struct Reply frame = {
        {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_MAKE_SEND, 0),
          sizeof(frame), port, 0, 0, 15}, {1}},
        {source, 1, MACH_MSG_VIRTUAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, moveBytes}, cookie
    };

    struct Reply delivery;
    int fd = kqueue();
    CHECK(fd >= 0);
    struct kevent64_s change, event;
    struct timespec timeout = {4, 0};
#if defined(__arm64__)
    unsigned char *readonly = allocate(moveBytes);
    CHECK(readonly && !protection(readonly, moveBytes));
    EV_SET64(&change, port, EVFILT_MACHPORT, EV_ADD | EV_RECEIPT, MACH_RCV_MSG, 0, 0,
             (uintptr_t)readonly, sizeof(delivery));
    CHECK(kevent64(fd, &change, 1, &event, 1, 0, NULL) == 1);
    CHECK((event.flags & EV_ERROR) && event.data == EFAULT);
    CHECK(!vm_deallocate(mach_task_self(), (vm_address_t)readonly, moveBytes));
#endif
    EV_SET64(&change, port, EVFILT_MACHPORT, EV_ADD, MACH_RCV_MSG, 0, 0,
             (uintptr_t)&delivery, sizeof(delivery));
    CHECK(!kevent64(fd, &change, 1, NULL, 0, 0, NULL));
    CHECK(!mach_msg_send(&frame.base.header));
    CHECK(protection(source, moveBytes) != KERN_SUCCESS);
    CHECK(kevent64(fd, NULL, 0, &event, 1, 0, &timeout) == 1);
    CHECK(event.filter == EVFILT_MACHPORT && event.fflags == MACH_MSG_SUCCESS);
    CHECK(delivery.cookie == cookie && delivery.memory.deallocate &&
          !((uintptr_t)delivery.memory.address & vm_page_mask));
    CHECK(verify(delivery.memory.address, moveBytes, 82));
    void *delivered = delivery.memory.address;
    mach_msg_destroy(&delivery.base.header);
    CHECK(protection(delivered, moveBytes) != KERN_SUCCESS);

    // The page was writable at registration, then revoked before delivery.
    unsigned char *stale = allocate(moveBytes);
    source = allocate(moveBytes);
    CHECK(stale && source);
    EV_SET64(&change, port, EVFILT_MACHPORT, EV_ADD, MACH_RCV_MSG, 0, 0,
             (uintptr_t)stale, sizeof(delivery));
    CHECK(!kevent64(fd, &change, 1, NULL, 0, 0, NULL));
    CHECK(!protection(stale, moveBytes));
    frame.memory.address = source;
    CHECK(!mach_msg_send(&frame.base.header));
    CHECK(kevent64(fd, NULL, 0, &event, 1, 0, &timeout) == 1);
    CHECK(event.fflags == MACH_RCV_INVALID_DATA);
    CHECK(!vm_deallocate(mach_task_self(), (vm_address_t)stale, moveBytes));

    // The default receiver queue holds five messages. A nonblocking failed
    // sixth send must leave the transferred source mapping owned by us.
    for (int i = 0; i < MACH_PORT_QLIMIT_DEFAULT; ++i)
        CHECK(!send_control(port, MACH_MSG_TYPE_MAKE_SEND, i));
    source = allocate(moveBytes);
    CHECK(source);
    frame.memory.address = source;
    CHECK(mach_msg(&frame.base.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(frame), 0, 0, 0, 0)
          == MACH_SEND_TIMED_OUT);
    CHECK(!protection(source, moveBytes));
    CHECK(!vm_deallocate(mach_task_self(), (vm_address_t)source, moveBytes));
    CHECK(!close(fd));
    CHECK(!mach_port_destroy(mach_task_self(), port));
    return 0;
}

static int cancelled_server(const char *name) {
    mach_port_t port;
    CHECK(!bootstrap_check_in(bootstrap_port, name, &port));
    puts("READY");
    fflush(stdout);
    CHECK(getchar() == 'r');
    struct Reply delivery;
    CHECK(mach_msg(&delivery.base.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT,
                  0, sizeof(delivery), port, 350, 0) == MACH_RCV_TIMED_OUT);
    return 0;
}

static int cancelled_client(const char *name) {
    mach_port_t port;
    CHECK(!bootstrap_look_up(bootstrap_port, name, &port));
    unsigned char *source = allocate(moveBytes);
    CHECK(source);
    source[0] = 42;
    struct Reply request = {
        {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND, 0),
          sizeof(request), port, 0, 0, 16}, {1}},
        {source, 1, MACH_MSG_VIRTUAL_COPY, 0, MACH_MSG_OOL_DESCRIPTOR, moveBytes}, cookie
    };
    CHECK(mach_msg(&request.base.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(request),
                  0, 0, 30, 0) == MACH_SEND_TIMED_OUT);
    CHECK(source[0] == 42 && !protection(source, moveBytes));
    CHECK(!vm_deallocate(mach_task_self(), (vm_address_t)source, moveBytes));
    CHECK(!mach_port_deallocate(mach_task_self(), port)); // The failed move kept its right.
    return 0;
}

int main(int argc, char **argv) {
    mach_port_t bootstrap;
    CHECK(!task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &bootstrap));
    bootstrap_port = bootstrap; // Arm libSystem does not initialize this exported variable.
    CHECK(argc == 3);
    if (!strcmp(argv[1], "local")) return local();
    if (!strcmp(argv[1], "cancelled-server")) return cancelled_server(argv[2]);
    if (!strcmp(argv[1], "cancelled-client")) return cancelled_client(argv[2]);
    return !strcmp(argv[1], "server") ? server(argv[2]) : client(argv[2]);
}
