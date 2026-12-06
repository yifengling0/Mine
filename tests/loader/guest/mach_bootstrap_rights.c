/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
#include <mach/task.h>
#include <servers/bootstrap.h>
#include <sys/fileport.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "line %d: %s\n", __LINE__, #x); return 1; } } while (0)

struct Packet {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t ports[3];
    uint32_t payload;
};
struct Small {
    mach_msg_header_t header;
    uint32_t payload;
};
struct FilePacket {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t file;
};

static mach_msg_return_t sendSmall(mach_port_t destination, unsigned right, int id, uint32_t payload) {
    struct Small message = {{MACH_MSGH_BITS(right, 0), sizeof(message), destination, 0, 0, id}, payload};
    return mach_msg_send(&message.header);
}

static mach_msg_return_t receive(mach_port_t port, mach_msg_header_t *message, unsigned capacity, int options) {
    return mach_msg(message, MACH_RCV_MSG | MACH_RCV_TIMEOUT | options, 0, capacity, port, 4000, 0);
}

static int checkSmall(mach_port_t port, int id, uint32_t payload) {
    struct Small message;
    CHECK(!receive(port, &message.header, sizeof(message), 0));
    CHECK(message.header.msgh_id == id && message.header.msgh_local_port == port && message.payload == payload);
    return 0;
}

static int rightIs(mach_port_t name, mach_port_right_t right, mach_port_type_t type) {
    mach_port_type_t actual = 0;
    mach_port_urefs_t refs = 0;
    return mach_port_type(mach_task_self(), name, &actual) == KERN_SUCCESS && actual == type &&
           mach_port_get_refs(mach_task_self(), name, right, &refs) == KERN_SUCCESS && refs == 1;
}

static int receiveFile(mach_port_t destination, int id, char expected) {
    struct FilePacket packet;
    CHECK(!receive(destination, &packet.header, sizeof(packet), 0));
    CHECK(packet.header.msgh_id == id && packet.body.msgh_descriptor_count == 1);
    CHECK(packet.file.disposition == MACH_MSG_TYPE_MOVE_SEND &&
          rightIs(packet.file.name, MACH_PORT_RIGHT_SEND, MACH_PORT_TYPE_SEND));
    int fd = fileport_makefd(packet.file.name);
    CHECK(fd >= 0 && (fcntl(fd, F_GETFD) & FD_CLOEXEC));
    mach_port_t name = packet.file.name;
    mach_msg_destroy(&packet.header);
    CHECK(fileport_makefd(name) == -1 && errno == EINVAL);
    char value = 0;
    CHECK(read(fd, &value, 1) == 1 && value == expected && !close(fd));
    return 0;
}

static int exerciseFilePort(mach_port_t local, mach_port_t remote) {
    int channel[2];
    fileport_t port = FILEPORT_NULL;
    CHECK(fileport_makeport(-1, &port) == -1 && errno == EBADF);
    CHECK(!pipe(channel) && !fileport_makeport(channel[0], &port));
    CHECK(write(channel[1], "abc", 3) == 3 && !close(channel[0]) && !close(channel[1]));
    CHECK(!mach_port_insert_right(mach_task_self(), local, local, MACH_MSG_TYPE_MAKE_SEND));
    struct FilePacket packet = {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0),
                                 sizeof(packet), local, 0, 0, 32},
                                {1}, {.name = port, .disposition = MACH_MSG_TYPE_COPY_SEND}};
    CHECK(!mach_msg_send(&packet.header));
    CHECK(!receiveFile(local, 32, 'a'));
    packet.header.msgh_remote_port = remote;
    packet.header.msgh_id = 33;
    CHECK(!mach_msg_send(&packet.header));
    CHECK(rightIs(port, MACH_PORT_RIGHT_SEND, MACH_PORT_TYPE_SEND));
    packet.header.msgh_id = 34;
    packet.file.disposition = MACH_MSG_TYPE_MOVE_SEND;
    CHECK(!mach_msg_send(&packet.header));
    CHECK(fileport_makefd(port) == -1 && errno == EINVAL);
    return 0;
}

static int server(mach_port_t bootstrap, const char *name) {
    mach_port_t service;
    CHECK(!bootstrap_check_in(bootstrap, name, &service));
    char alias[BOOTSTRAP_MAX_NAME_LEN];
    snprintf(alias, sizeof(alias), "%s.alias", name);
    CHECK(!mach_port_insert_right(mach_task_self(), service, service, MACH_MSG_TYPE_MAKE_SEND));
    CHECK(!bootstrap_register(bootstrap, alias, service));
    puts("READY");
    fflush(stdout);

    struct Packet request;
    mach_msg_header_t small;
    CHECK(receive(service, &small, sizeof(small), MACH_RCV_LARGE) == MACH_RCV_TOO_LARGE);
    CHECK(small.msgh_size == sizeof(request));
    CHECK(!receive(service, &request.header, sizeof(request), 0));
    CHECK(request.header.msgh_id == 10 && request.header.msgh_local_port == service &&
          request.header.msgh_bits == (MACH_MSGH_BITS_COMPLEX |
                                      MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, MACH_MSG_TYPE_MOVE_SEND)));
    CHECK(request.payload == 0x12345678 && request.body.msgh_descriptor_count == 3);
    CHECK(request.ports[0].disposition == MACH_MSG_TYPE_MOVE_SEND);
    CHECK(request.ports[1].disposition == MACH_MSG_TYPE_MOVE_SEND_ONCE);
    CHECK(request.ports[2].name == MACH_PORT_NULL && request.ports[2].disposition == MACH_MSG_TYPE_MOVE_SEND);
    CHECK(rightIs(request.header.msgh_remote_port, MACH_PORT_RIGHT_SEND_ONCE, MACH_PORT_TYPE_SEND_ONCE));
    CHECK(rightIs(request.ports[0].name, MACH_PORT_RIGHT_SEND, MACH_PORT_TYPE_SEND));
    CHECK(rightIs(request.ports[1].name, MACH_PORT_RIGHT_SEND_ONCE, MACH_PORT_TYPE_SEND_ONCE));

    // Drop a queued request containing two rights, then read the following
    // request. The first request's reply capability still belongs to us.
    CHECK(receive(service, &small, sizeof(small), 0) == MACH_RCV_TOO_LARGE);
    struct Small next;
    CHECK(!receive(service, &next.header, sizeof(next), 0));
    CHECK(next.header.msgh_id == 12 && next.payload == 999);

    mach_port_t once = request.ports[1].name;
    CHECK(sendSmall(once, MACH_MSG_TYPE_COPY_SEND, 20, 1) == MACH_SEND_INVALID_RIGHT);
    CHECK(!sendSmall(once, MACH_MSG_TYPE_MOVE_SEND_ONCE, 20, 1));
    CHECK(!rightIs(once, MACH_PORT_RIGHT_SEND_ONCE, MACH_PORT_TYPE_SEND_ONCE));
    request.ports[1].name = MACH_PORT_NULL;

    mach_port_t sender = request.ports[0].name;
    CHECK(!sendSmall(sender, MACH_MSG_TYPE_COPY_SEND, 21, 2));
    CHECK(!sendSmall(sender, MACH_MSG_TYPE_COPY_SEND, 22, 3));

    // Forward an imported send right through the other reply capability.
    struct Packet response = {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0),
                               sizeof(response), next.header.msgh_remote_port, 0, 0, 31}, {3},
                             {{.name = sender, .disposition = MACH_MSG_TYPE_COPY_SEND},
                              {.disposition = MACH_MSG_TYPE_COPY_SEND},
                              {.disposition = MACH_MSG_TYPE_MAKE_SEND_ONCE}}, 5};
    CHECK(!mach_msg_send(&response.header));
    CHECK(!sendSmall(request.header.msgh_remote_port, MACH_MSG_TYPE_MOVE_SEND_ONCE, 30, 4));
    request.header.msgh_remote_port = MACH_PORT_NULL;
    mach_msg_destroy(&request.header);
    mach_port_type_t type;
    CHECK(mach_port_type(mach_task_self(), sender, &type) == KERN_INVALID_NAME);
    CHECK(!receiveFile(service, 33, 'b') && !receiveFile(service, 34, 'c'));
    CHECK(!checkSmall(service, 99, 0));
    CHECK(!mach_port_destroy(mach_task_self(), service));
    return 0;
}

static int client(mach_port_t bootstrap, const char *name) {
    mach_port_t service, alternate, inbox, reply;
    mach_port_t task = mach_task_self();
    CHECK(!bootstrap_look_up(bootstrap, name, &service));
    char alias[BOOTSTRAP_MAX_NAME_LEN];
    snprintf(alias, sizeof(alias), "%s.alias", name);
    CHECK(!bootstrap_look_up(bootstrap, alias, &alternate));
    CHECK(!mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &inbox));
    CHECK(!mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &reply));
    CHECK(!mach_port_insert_right(task, inbox, inbox, MACH_MSG_TYPE_MAKE_SEND));
    struct Packet request = {{MACH_MSGH_BITS_COMPLEX | MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE),
                              sizeof(request), service, reply, 0, 10}, {3},
                            {{.name = inbox, .disposition = MACH_MSG_TYPE_COPY_SEND},
                             {.name = inbox, .disposition = MACH_MSG_TYPE_MAKE_SEND_ONCE},
                             {.disposition = MACH_MSG_TYPE_MAKE_SEND}}, 0x12345678};
    request.ports[0].type = MACH_MSG_OOL_PORTS_DESCRIPTOR;
    CHECK(mach_msg_send(&request.header) == MACH_SEND_INVALID_TYPE);
    request.ports[0].type = MACH_MSG_PORT_DESCRIPTOR;
    request.body.msgh_descriptor_count = 65535;
    CHECK(mach_msg_send(&request.header) == MACH_SEND_INVALID_HEADER);
    request.body.msgh_descriptor_count = 3;
    CHECK(!mach_msg_send(&request.header));
    request.header.msgh_id = 11;
    CHECK(!mach_msg_send(&request.header));
    struct Small next = {{MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE),
                         sizeof(next), service, reply, 0, 12}, 999};
    CHECK(!mach_msg_send(&next.header));

    CHECK(!checkSmall(inbox, 20, 1));
    CHECK(!checkSmall(inbox, 21, 2));
    CHECK(!checkSmall(inbox, 22, 3));

    struct Packet response;
    CHECK(!receive(reply, &response.header, sizeof(response), 0));
    CHECK(response.header.msgh_id == 31 && response.payload == 5 &&
          response.ports[0].disposition == MACH_MSG_TYPE_MOVE_SEND);
    mach_port_t forwarded = response.ports[0].name;
    CHECK(rightIs(forwarded, MACH_PORT_RIGHT_SEND, MACH_PORT_TYPE_SEND));
    CHECK(!sendSmall(forwarded, MACH_MSG_TYPE_COPY_SEND, 23, 7));
    CHECK(!checkSmall(inbox, 23, 7));
    CHECK(!checkSmall(reply, 30, 4));
    CHECK(!mach_port_destroy(task, inbox));
    CHECK(sendSmall(forwarded, MACH_MSG_TYPE_COPY_SEND, 24, 8) == MACH_SEND_INVALID_DEST);
    mach_msg_destroy(&response.header);
    CHECK(!exerciseFilePort(reply, service));
    CHECK(!sendSmall(alternate, MACH_MSG_TYPE_MOVE_SEND, 99, 0));
    CHECK(!mach_port_deallocate(task, service));
    CHECK(!mach_port_destroy(task, reply));
    return 0;
}

int main(int argc, char **argv) {
    mach_port_t bootstrap;
    CHECK(argc == 3 && !task_get_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, &bootstrap));
    return !strcmp(argv[1], "server") ? server(bootstrap, argv[2]) : client(bootstrap, argv[2]);
}
