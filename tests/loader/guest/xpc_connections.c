/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xpc/xpc.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "xpc:%d: %s\n", __LINE__, #expr); _exit(1); } } while (0)

static const int eventKey, replyKey;
static const unsigned char testUUID[16] = {0xa1, 0x82, 0x13, 0x00, 0xfe, 0x95, 0x86, 0x33,
                                           0x44, 0x65, 0xc6, 0x57, 0x28, 0x39, 0x9a, 0xff};
static int64_t timeout(int milliseconds) { return (int64_t)milliseconds * 1000000; }

static void await(dispatch_semaphore_t event) {
    CHECK(dispatch_semaphore_wait(event, dispatch_time(DISPATCH_TIME_NOW, timeout(7500))) == 0);
}

static void echo(xpc_connection_t peer, xpc_object_t message, int *sequence) {
    CHECK(xpc_get_type(message) == XPC_TYPE_DICTIONARY);
    CHECK(xpc_dictionary_get_remote_connection(message) == peer);
    const char *command = xpc_dictionary_get_string(message, "command");
    CHECK(command);
    if (!strcmp(command, "fire")) {
        CHECK(*sequence == 0);
        CHECK(xpc_dictionary_create_reply(message) == NULL);
        *sequence = 1;
        return;
    }
    if (!strcmp(command, "hold")) {
        xpc_object_t seen = xpc_dictionary_create_empty();
        xpc_dictionary_set_string(seen, "command", "seen");
        xpc_connection_send_message(peer, seen);
        xpc_release(seen);
        return;
    }

    xpc_object_t reply = xpc_dictionary_create_reply(message);
    CHECK(reply && xpc_dictionary_create_reply(message) == NULL);
    xpc_dictionary_set_int64(reply, "server-pid", getpid());
    if (!strcmp(command, "roundtrip")) {
        CHECK(*sequence == 1);
        CHECK(xpc_dictionary_get_int64(message, "client-pid") == xpc_connection_get_pid(peer));
        CHECK(xpc_connection_get_euid(peer) == geteuid() && xpc_connection_get_egid(peer) == getegid());
        CHECK(xpc_dictionary_get_uint64(message, "unsigned") == UINT64_MAX - 1);
        CHECK(xpc_dictionary_get_date(message, "date") == INT64_MIN + 117);
        CHECK(xpc_dictionary_get_double(message, "double") == -0.125);
        CHECK(xpc_dictionary_get_bool(message, "truth"));
        CHECK(!memcmp(xpc_dictionary_get_uuid(message, "uuid"), testUUID, sizeof(testUUID)));
        xpc_object_t nested = xpc_dictionary_get_dictionary(message, "nested");
        xpc_object_t values = xpc_dictionary_get_array(nested, "values");
        CHECK(xpc_array_get_count(values) == 3);
        CHECK(xpc_array_get_int64(values, 0) == INT64_MIN);
        CHECK(xpc_get_type(xpc_array_get_value(values, 1)) == XPC_TYPE_NULL);
        CHECK(!xpc_array_get_bool(values, 2));
        size_t length = 0;
        const unsigned char *payload = xpc_dictionary_get_data(message, "data", &length);
        CHECK(payload && length == 192 * 1024);
        for (size_t i = 0; i < length; i++) CHECK(payload[i] == (unsigned char)(i * 31));
        xpc_dictionary_set_value(reply, "echo", nested);
        *sequence = 2;
    } else if (strcmp(command, "ping")) {
        CHECK(!strcmp(command, "async") && *sequence == 2);
        xpc_dictionary_set_int64(reply, "sequence", ++*sequence);
    }
    xpc_connection_send_message(peer, reply);
    xpc_release(reply);
}

static int server(const char *name) {
    dispatch_queue_t target = dispatch_queue_create("xpc.fixture.server", DISPATCH_QUEUE_CONCURRENT);
    dispatch_queue_set_specific(target, &eventKey, (void *)&eventKey, NULL);
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    xpc_connection_t listener = xpc_connection_create_mach_service(name, target, XPC_CONNECTION_MACH_SERVICE_LISTENER);
    CHECK(listener && xpc_get_type(listener) == XPC_TYPE_CONNECTION);
    xpc_connection_set_event_handler(listener, ^(xpc_object_t object) {
        CHECK(dispatch_get_specific(&eventKey) == &eventKey);
        if (object == XPC_ERROR_CONNECTION_INVALID) {
            dispatch_semaphore_signal(stopped);
            return;
        }
        CHECK(xpc_get_type(object) == XPC_TYPE_CONNECTION);
        xpc_connection_t peer = object;
        CHECK(xpc_connection_get_pid(peer) > 0);
        __block int sequence = 0;
        xpc_connection_set_event_handler(peer, ^(xpc_object_t message) {
            if (message == XPC_ERROR_CONNECTION_INVALID) return;
            echo(peer, message, &sequence);
        });
        xpc_connection_activate(peer);
    });
    xpc_connection_activate(listener);
    printf("READY %d\n", getpid());
    fflush(stdout);
    (void)getchar();
    xpc_connection_cancel(listener);
    await(stopped);
    xpc_release(listener);
    dispatch_release(stopped);
    dispatch_release(target);
    return 0;
}

static void bundledServer(void) {
    xpc_main(^(xpc_connection_t peer) {
        CHECK(xpc_connection_get_pid(peer) > 0);
        __block int sequence = 0;
        xpc_connection_set_event_handler(peer, ^(xpc_object_t message) {
            if (message == XPC_ERROR_CONNECTION_INVALID) return;
            echo(peer, message, &sequence);
        });
        xpc_connection_resume(peer);
    });
}

static int bundledClient(const char *name) {
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    xpc_connection_t peer = xpc_connection_create(name, NULL);
    CHECK(peer);
    xpc_connection_set_event_handler(peer, ^(xpc_object_t object) {
        CHECK(object == XPC_ERROR_CONNECTION_INVALID);
        dispatch_semaphore_signal(stopped);
    });
    xpc_connection_resume(peer);
    xpc_object_t request = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(request, "command", "ping");
    xpc_object_t answer = xpc_connection_send_message_with_reply_sync(peer, request);
    CHECK(xpc_get_type(answer) == XPC_TYPE_DICTIONARY);
    pid_t pid = xpc_connection_get_pid(peer);
    CHECK(pid > 0 && pid != getpid() && xpc_dictionary_get_int64(answer, "server-pid") == pid);
    xpc_release(answer);
    xpc_release(request);
    xpc_connection_cancel(peer);
    await(stopped);
    xpc_release(peer);
    dispatch_release(stopped);
    return 0;
}

static int rejected(const char *name, bool listener) {
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    xpc_connection_t connection = xpc_connection_create_mach_service(name, NULL,
        listener ? XPC_CONNECTION_MACH_SERVICE_LISTENER : 0);
    CHECK(connection);
    xpc_connection_set_event_handler(connection, ^(xpc_object_t object) {
        CHECK(object == XPC_ERROR_CONNECTION_INVALID);
        CHECK(xpc_dictionary_get_string(object, XPC_ERROR_KEY_DESCRIPTION));
        dispatch_semaphore_signal(stopped);
    });
    xpc_connection_resume(connection);
    await(stopped);
    xpc_release(connection);
    dispatch_release(stopped);
    return 0;
}

static void finalize(void *context) { dispatch_semaphore_signal(context); }

static int client(const char *name, pid_t serverPID) {
    dispatch_queue_t replyQueue = dispatch_queue_create("xpc.fixture.replies", DISPATCH_QUEUE_SERIAL);
    dispatch_queue_set_specific(replyQueue, &replyKey, (void *)&replyKey, NULL);
    dispatch_semaphore_t event = dispatch_semaphore_create(0);
    dispatch_semaphore_t barrier = dispatch_semaphore_create(0);
    dispatch_semaphore_t ended = dispatch_semaphore_create(0);
    dispatch_semaphore_t finalized = dispatch_semaphore_create(0);

    xpc_connection_t conn = xpc_connection_create(name, NULL);
    CHECK(conn && !strcmp(name, xpc_connection_get_name(conn)));
    xpc_connection_set_context(conn, finalized);
    xpc_connection_set_finalizer_f(conn, finalize);
    CHECK(xpc_connection_get_context(conn) == finalized);
    xpc_connection_set_event_handler(conn, ^(xpc_object_t object) {
        CHECK(object == XPC_ERROR_CONNECTION_INVALID);
        dispatch_semaphore_signal(ended);
    });

    xpc_object_t ordinary = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(ordinary, "command", "fire");
    xpc_connection_send_message(conn, ordinary);
    xpc_dictionary_set_string(ordinary, "command", "mutated");
    xpc_release(ordinary);
    xpc_connection_send_barrier(conn, ^{ dispatch_semaphore_signal(barrier); });
    CHECK(dispatch_semaphore_wait(barrier, DISPATCH_TIME_NOW) != 0);
    xpc_connection_resume(conn);
    await(barrier);

    size_t length = 192 * 1024;
    unsigned char *data = malloc(length);
    CHECK(data);
    for (size_t i = 0; i < length; i++) data[i] = (unsigned char)(i * 31);
    xpc_object_t request = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(request, "command", "roundtrip");
    xpc_dictionary_set_int64(request, "client-pid", getpid());
    xpc_dictionary_set_uint64(request, "unsigned", UINT64_MAX - 1);
    xpc_dictionary_set_date(request, "date", INT64_MIN + 117);
    xpc_dictionary_set_double(request, "double", -0.125);
    xpc_dictionary_set_bool(request, "truth", true);
    xpc_dictionary_set_uuid(request, "uuid", testUUID);
    xpc_dictionary_set_data(request, "data", data, length);
    free(data);
    xpc_object_t items = xpc_array_create_empty();
    xpc_array_set_int64(items, XPC_ARRAY_APPEND, INT64_MIN);
    xpc_array_append_value(items, xpc_null_create());
    xpc_array_append_value(items, XPC_BOOL_FALSE);
    xpc_object_t nested = xpc_dictionary_create_empty();
    xpc_dictionary_set_value(nested, "values", items);
    xpc_release(items);
    xpc_dictionary_set_value(request, "nested", nested);

    xpc_object_t reply = xpc_connection_send_message_with_reply_sync(conn, request);
    CHECK(xpc_get_type(reply) == XPC_TYPE_DICTIONARY);
    CHECK(xpc_dictionary_get_int64(reply, "server-pid") == serverPID);
    CHECK(xpc_connection_get_pid(conn) == serverPID && xpc_connection_get_euid(conn) == geteuid());
    CHECK(xpc_dictionary_get_remote_connection(reply) == conn);
    CHECK(xpc_equal(xpc_dictionary_get_dictionary(reply, "echo"), nested));
    xpc_release(reply);
    xpc_release(nested);

    xpc_connection_suspend(conn);
    xpc_connection_suspend(conn);
    xpc_dictionary_set_string(request, "command", "async");
    xpc_connection_send_message_with_reply(conn, request, replyQueue, ^(xpc_object_t answer) {
        CHECK(dispatch_get_specific(&replyKey) == &replyKey);
        CHECK(xpc_dictionary_get_int64(answer, "sequence") == 3);
        dispatch_semaphore_signal(event);
    });
    xpc_release(request);
    xpc_connection_resume(conn);
    CHECK(dispatch_semaphore_wait(event, dispatch_time(DISPATCH_TIME_NOW, timeout(90))) != 0);
    xpc_connection_resume(conn);
    await(event);
    xpc_connection_cancel(conn);
    await(ended);
    xpc_release(conn);
    await(finalized);

    dispatch_release(finalized);
    dispatch_release(ended);
    dispatch_release(barrier);
    dispatch_release(event);
    dispatch_release(replyQueue);
    return 0;
}

static int crashClient(const char *name, bool cancelLocally) {
    dispatch_semaphore_t ended = dispatch_semaphore_create(0);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    dispatch_semaphore_t interrupted = dispatch_semaphore_create(0);
    xpc_connection_t conn = xpc_connection_create(name, NULL);
    CHECK(conn);
    xpc_connection_set_event_handler(conn, ^(xpc_object_t message) {
        if (message == XPC_ERROR_CONNECTION_INVALID) dispatch_semaphore_signal(ended);
        else if (message == XPC_ERROR_CONNECTION_INTERRUPTED) dispatch_semaphore_signal(interrupted);
        else if (xpc_get_type(message) == XPC_TYPE_DICTIONARY &&
                 !strcmp(xpc_dictionary_get_string(message, "command"), "seen")) {
            puts("SENT");
            fflush(stdout);
            if (cancelLocally) {
                xpc_connection_suspend(conn);
                xpc_connection_cancel(conn);
            }
        }
    });
    xpc_connection_activate(conn);
    xpc_object_t request = xpc_dictionary_create_empty();
    xpc_dictionary_set_string(request, "command", "hold");
    xpc_connection_send_message_with_reply(conn, request, NULL, ^(xpc_object_t result) {
        CHECK(result == (cancelLocally ? XPC_ERROR_CONNECTION_INVALID : XPC_ERROR_CONNECTION_INTERRUPTED));
        dispatch_semaphore_signal(finished);
    });
    xpc_release(request);
    await(finished);
    if (!cancelLocally) {
        await(interrupted);
        CHECK(xpc_connection_get_pid(conn) == 0);
        request = xpc_dictionary_create_empty();
        xpc_dictionary_set_string(request, "command", "ping");
        CHECK(xpc_connection_send_message_with_reply_sync(conn, request) == XPC_ERROR_CONNECTION_INVALID);
        puts("INTERRUPTED");
        fflush(stdout);
        char input[32];
        CHECK(fgets(input, sizeof(input), stdin));
        int replacementPID = atoi(input);
        CHECK(replacementPID > 0);
        xpc_object_t reply = xpc_connection_send_message_with_reply_sync(conn, request);
        CHECK(xpc_dictionary_get_int64(reply, "server-pid") == replacementPID);
        CHECK(xpc_connection_get_pid(conn) == replacementPID);
        xpc_release(reply);
        xpc_release(request);
        xpc_connection_cancel(conn);
    }
    await(ended);
    xpc_release(conn);
    dispatch_release(ended);
    dispatch_release(finished);
    dispatch_release(interrupted);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 1 || !strcmp(argv[1], "bundle-server")) bundledServer();
    CHECK(argc >= 3);
    if (!strcmp(argv[1], "bundle-client")) return bundledClient(argv[2]);
    if (!strcmp(argv[1], "server")) return server(argv[2]);
    if (!strcmp(argv[1], "absent")) return rejected(argv[2], false);
    if (!strcmp(argv[1], "duplicate")) return rejected(argv[2], true);
    if (!strcmp(argv[1], "cancel")) return crashClient(argv[2], true);
    if (!strcmp(argv[1], "crash")) return crashClient(argv[2], false);
    CHECK(!strcmp(argv[1], "client") && argc == 4);
    return client(argv[2], (pid_t)atoi(argv[3]));
}
