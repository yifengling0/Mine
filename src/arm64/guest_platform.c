/* SPDX-License-Identifier: MIT -- typed ARM64 Foundation platform services.
 *
 * These wrappers are the guest half of Foundation's platform boundary. Every
 * function below forwards to a mine_host_arm64_* typed handler that validates
 * guest memory against the translated address space, copies any owned result
 * into guest-allocator blocks and never exposes host pointers, host errno,
 * varargs or a guest pthread. No raw x86_64 host function pointer is reachable
 * from this translation unit.
 */
#include <errno.h>
#include <limits.h>
#include <mine/distributed_abi.h>
#include <mine/http_abi.h>
#include <mine/netservice_abi.h>
#include <mine/network_state_abi.h>
#include <mine/task_abi.h>
#include <mine/workspace_abi.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

/* ---- workspace ------------------------------------------------------- */

extern int mine_host_arm64_workspace_file(const char *, struct mine_workspace_info *);
extern int mine_host_arm64_workspace_trash_item(const char *, char **);
extern int mine_host_arm64_workspace_volumes(struct mine_workspace_volume **, size_t *);

int mine_workspace_file(const char *path, struct mine_workspace_info *out) {
    return mine_host_arm64_workspace_file(path, out);
}
int mine_workspace_trash_item(const char *path, char **result) {
    return mine_host_arm64_workspace_trash_item(path, result);
}
int mine_workspace_volumes(struct mine_workspace_volume **out, size_t *count) {
    return mine_host_arm64_workspace_volumes(out, count);
}

/* ---- task ------------------------------------------------------------ */

extern int mine_host_arm64_waitpid(int32_t, int32_t *, int);
extern int mine_host_arm64_waitid(int, unsigned int, siginfo_t *, int);
extern int mine_host_arm64_task_launch(const char *, const char *const[], const char *const[],
                                       const char *, const int32_t[], struct mine_task_process *);
extern int mine_host_arm64_task_launch_service(const char *, const char *const[],
                                               const char *const[], const char *, const int32_t[],
                                               struct mine_task_process *);
extern int mine_host_arm64_task_wait(struct mine_task_process, int32_t *, int32_t *);
extern uint64_t mine_host_arm64_task_physical_memory(void);
extern size_t mine_host_arm64_task_environment(char *, size_t);

pid_t waitpid(pid_t pid, int *status, int options) {
    int32_t value = 0;
    int32_t result = mine_host_arm64_waitpid((int32_t)pid, status ? &value : NULL, options);
    if (result > 0 && status) memcpy(status, &value, sizeof(value));
    return (pid_t)result;
}
int waitid(idtype_t type, id_t id, siginfo_t *info, int options) {
    return mine_host_arm64_waitid((int)type, (unsigned int)id, info, options);
}
int mine_task_launch(const char *path, const char *const args[], const char *const env[],
                     const char *cwd, const int32_t io[3], struct mine_task_process *child) {
    return mine_host_arm64_task_launch(path, args, env, cwd, io, child);
}
int mine_task_launch_service(const char *path, const char *const args[], const char *const env[],
                             const char *cwd, const int32_t io[3], struct mine_task_process *child) {
    return mine_host_arm64_task_launch_service(path, args, env, cwd, io, child);
}
int mine_task_wait(struct mine_task_process child, int32_t *status, int32_t *signaled) {
    return mine_host_arm64_task_wait(child, status, signaled);
}
uint64_t mine_task_physical_memory(void) {
    return mine_host_arm64_task_physical_memory();
}
size_t mine_task_environment(char *out, size_t capacity) {
    return mine_host_arm64_task_environment(out, capacity);
}

/* ---- DNS-SD ---------------------------------------------------------- */

extern uintptr_t mine_host_arm64_dnssd_open(uint32_t, const char *, const char *, const char *,
                                            int32_t, uint32_t, uint32_t);
extern uintptr_t mine_host_arm64_dnssd_publish(const char *, const char *, const char *, uint16_t,
                                               const void *, uint32_t);
extern uintptr_t mine_host_arm64_dnssd_publish_with_options(const char *, const char *, const char *,
                                                            uint16_t, const void *, uint32_t, uint32_t);
extern int mine_host_arm64_dnssd_update_txt(uintptr_t, const void *, uint32_t);
extern int mine_host_arm64_dnssd_next(uintptr_t, int, mine_dnssd_event *);
extern void mine_host_arm64_dnssd_cancel(uintptr_t);
extern void mine_host_arm64_dnssd_close(uintptr_t);

uintptr_t mine_dnssd_open(uint32_t mode, const char *type, const char *domain, const char *name,
                          int32_t index, uint32_t protocol, uint32_t timeout) {
    return mine_host_arm64_dnssd_open(mode, type, domain, name, index, protocol, timeout);
}
uintptr_t mine_dnssd_publish(const char *type, const char *domain, const char *name, uint16_t port,
                             const void *txt, uint32_t length) {
    return mine_host_arm64_dnssd_publish(type, domain, name, port, txt, length);
}
uintptr_t mine_dnssd_publish_with_options(const char *type, const char *domain, const char *name,
                                         uint16_t port, const void *txt, uint32_t length, uint32_t flags) {
    return mine_host_arm64_dnssd_publish_with_options(type, domain, name, port, txt, length, flags);
}
int mine_dnssd_update_txt(uintptr_t operation, const void *txt, uint32_t length) {
    return mine_host_arm64_dnssd_update_txt(operation, txt, length);
}
int mine_dnssd_next(uintptr_t operation, int timeout, mine_dnssd_event *event) {
    return mine_host_arm64_dnssd_next(operation, timeout, event);
}
void mine_dnssd_cancel(uintptr_t operation) {
    mine_host_arm64_dnssd_cancel(operation);
}
void mine_dnssd_close(uintptr_t operation) {
    mine_host_arm64_dnssd_close(operation);
}

/* ---- text language --------------------------------------------------- */

extern int mine_host_arm64_text_language(const char *, size_t, char *, size_t);

int mine_text_language(const char *text, size_t length, char *tag, size_t capacity) {
    return mine_host_arm64_text_language(text, length, tag, capacity);
}

/* ---- distributed notification transport ------------------------------- */

extern uintptr_t mine_host_arm64_distributed_open(void);
extern int mine_host_arm64_distributed_fd(uintptr_t);
extern int mine_host_arm64_distributed_send(uintptr_t, const void *, size_t);
extern int mine_host_arm64_distributed_receive(uintptr_t, void *, size_t);
extern void mine_host_arm64_distributed_close(uintptr_t);

uintptr_t mine_distributed_open(void) {
    return mine_host_arm64_distributed_open();
}
int mine_distributed_fd(uintptr_t endpoint) {
    return mine_host_arm64_distributed_fd(endpoint);
}
int mine_distributed_send(uintptr_t endpoint, const void *bytes, size_t length) {
    return mine_host_arm64_distributed_send(endpoint, bytes, length);
}
int mine_distributed_receive(uintptr_t endpoint, void *bytes, size_t capacity) {
    return mine_host_arm64_distributed_receive(endpoint, bytes, capacity);
}
void mine_distributed_close(uintptr_t endpoint) {
    mine_host_arm64_distributed_close(endpoint);
}

/* ---- network path snapshot ------------------------------------------- */

extern int mine_host_arm64_network_path_snapshot(struct mine_network_path *,
                                                 struct mine_network_interface *, uint32_t);

/* ---- task signal ----------------------------------------------------- */

extern int mine_host_arm64_task_signal(struct mine_task_process, int32_t);

int mine_task_signal(struct mine_task_process child, int32_t signal) {
    return mine_host_arm64_task_signal(child, signal);
}

/* ---- HTTP transport -------------------------------------------------- */

extern uintptr_t mine_host_arm64_http_create(void);
extern void mine_host_arm64_http_destroy(uintptr_t);
extern void mine_host_arm64_http_cancel(uintptr_t);
extern int mine_host_arm64_http_perform(uintptr_t, const struct mine_http_request *,
                                        struct mine_http_response *);
extern int mine_host_arm64_http_perform_stream(uintptr_t, const struct mine_http_request *,
                                               struct mine_http_response *,
                                               const struct mine_http_client *);

uintptr_t mine_http_create(void) {
    return mine_host_arm64_http_create();
}
void mine_http_destroy(uintptr_t handle) {
    mine_host_arm64_http_destroy(handle);
}
void mine_http_cancel(uintptr_t handle) {
    mine_host_arm64_http_cancel(handle);
}
int mine_http_perform(uintptr_t handle, const struct mine_http_request *request,
                      struct mine_http_response *response) {
    return mine_host_arm64_http_perform(handle, request, response);
}
int mine_http_perform_stream(uintptr_t handle, const struct mine_http_request *request,
                             struct mine_http_response *response,
                             const struct mine_http_client *client) {
    return mine_host_arm64_http_perform_stream(handle, request, response, client);
}

/* ---- notify registration --------------------------------------------- */

// Notify.c owns the real registration/watch machinery: a per-name record file,
// a vnode/timer dispatch source and the actual thermal pressure sample. It is
// compiled into the ARM runtime itself rather than bridged, because it only
// needs ARM libSystem/libdispatch primitives plus the shared thermal reader.
// pthread_atfork is the single entry it needs that the ARM guest C library did
// not yet provide; it is registered here and never called, since this
// translation path has no fork.
int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void)) {
    (void)prepare;
    (void)parent;
    (void)child;
    // Darwin returns ENOMEM only when the callback table cannot grow. Nothing
    // is stored because ARM64 fork is unimplemented; reporting success would
    // claim callbacks that can never run.
    return ENOTSUP;
}

/* ---- environment mutation -------------------------------------------- */

extern char **environ;
extern int mine_host_arm64_environment(int, const char *, const char *, int, char ***);

int setenv(const char *name, const char *value, int overwrite) {
    return mine_host_arm64_environment(0, name, value, overwrite,&environ);
}
int unsetenv(const char *name) {
    return mine_host_arm64_environment(1, name, NULL, 0,&environ);
}
int putenv(char *entry) {
    return mine_host_arm64_environment(2, entry, NULL, 0,&environ);
}

#include <sys/resource.h>
extern int mine_host_arm64_getrusage(int, struct rusage *);
extern int mine_host_arm64_resource_limit(int, int, void *);
int getrusage(int who, struct rusage *usage) {
    return mine_host_arm64_getrusage(who, usage);
}
int getrlimit(int resource, struct rlimit *limit) {
    int error = mine_host_arm64_resource_limit(0, resource, limit);
    if (!error) return 0;
    errno = error;
    return -1;
}
int setrlimit(int resource, const struct rlimit *limit) {
    int error = mine_host_arm64_resource_limit(1, resource, (void *)limit);
    if (!error) return 0;
    errno = error;
    return -1;
}
