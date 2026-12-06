/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <grp.h>
#include <pthread.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "accounts:%d: %s\n", __LINE__, #x);                                    \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int ready, released;
static struct passwd *worker_entry;
static void check_storage(const struct passwd *entry, const char *buffer, size_t size) {
    const char *fields[] = {entry->pw_name,  entry->pw_passwd, entry->pw_class,
                            entry->pw_gecos, entry->pw_dir,    entry->pw_shell};
    for (unsigned i = 0; i < sizeof(fields) / sizeof(fields[0]); ++i) {
        CHECK((uintptr_t)fields[i] >= (uintptr_t)buffer &&
              (uintptr_t)fields[i] < (uintptr_t)buffer + size);
        CHECK(memchr(fields[i], 0, size - (size_t)(fields[i] - buffer)));
    }
    CHECK(!*entry->pw_class && !entry->pw_change && !entry->pw_expire);
}
static void *lookup_worker(void *name) {
    CHECK(!pthread_mutex_lock(&mutex));
    worker_entry = getpwnam(name);
    CHECK(worker_entry && worker_entry->pw_uid == getuid());
    ready = 1;
    CHECK(!pthread_cond_signal(&changed));
    while (!released)
        CHECK(!pthread_cond_wait(&changed, &mutex));
    CHECK(!pthread_mutex_unlock(&mutex));
    return NULL;
}
int main(void) {
    struct passwd entry, *result = (void *)1;
    char buffer[16384], saved_name[1024];
    errno = EDOM;
    CHECK(!getpwuid_r(getuid(), &entry, buffer, sizeof(buffer), &result) && result == &entry);
    CHECK(errno == EDOM && entry.pw_uid == getuid());
    check_storage(&entry, buffer, sizeof(buffer));
    CHECK(strlen(entry.pw_name) < sizeof(saved_name));
    strcpy(saved_name, entry.pw_name);
    gid_t group = entry.pw_gid;
    memset(buffer, 0x5a, sizeof(buffer));
    CHECK(!getpwnam_r(saved_name, &entry, buffer, sizeof(buffer), &result) && result == &entry);
    CHECK(entry.pw_uid == getuid() && entry.pw_gid == group && !strcmp(entry.pw_name, saved_name));
    check_storage(&entry, buffer, sizeof(buffer));
    char small[3] = {'!', '?', '#'};
    CHECK(getpwuid_r(getuid(), &entry, small + 1, 1, &result) == ERANGE && !result);
    CHECK(small[0] == '!' && small[2] == '#' && errno == EDOM);
    CHECK(
        !getpwnam_r("mine-no-such-user-account-9fd1c73", &entry, buffer, sizeof(buffer), &result));
    CHECK(!result && errno == EDOM);
    struct passwd *borrowed = getpwuid(getuid());
    CHECK(borrowed && !strcmp(borrowed->pw_name, saved_name));
    CHECK(!getpwnam_r(saved_name, &entry, buffer, sizeof(buffer), &result));
    CHECK(!strcmp(borrowed->pw_name, saved_name));
    pthread_t worker;
    CHECK(!pthread_create(&worker, NULL, lookup_worker, saved_name));
    CHECK(!pthread_mutex_lock(&mutex));
    while (!ready)
        CHECK(!pthread_cond_wait(&changed, &mutex));
    CHECK(worker_entry != borrowed && worker_entry->pw_name != borrowed->pw_name);
    CHECK(!strcmp(borrowed->pw_name, saved_name) && !strcmp(worker_entry->pw_name, saved_name));
    released = 1;
    CHECK(!pthread_cond_signal(&changed) && !pthread_mutex_unlock(&mutex));
    CHECK(!pthread_join(worker, NULL));
    setgrent();
    struct group *first_group = getgrent();
    CHECK(first_group && first_group->gr_name && first_group->gr_name[0] && first_group->gr_mem);
    char first_group_name[1024];
    CHECK(strlen(first_group->gr_name) < sizeof(first_group_name));
    strcpy(first_group_name, first_group->gr_name);
    gid_t first_group_id = first_group->gr_gid;
    for (struct group *next = getgrent(); next; next = getgrent())
        CHECK(next->gr_name && next->gr_passwd && next->gr_mem);
    endgrent();
    setgrent();
    first_group = getgrent();
    CHECK(first_group && first_group->gr_gid == first_group_id &&
          !strcmp(first_group->gr_name, first_group_name));
    endgrent();
    char hostname[256], kernel_name[256];
    CHECK(!gethostname(hostname, sizeof(hostname)) && *hostname);
    FILE *stream = fopen("/proc/sys/kernel/hostname", "r");
    CHECK(stream && fgets(kernel_name, sizeof(kernel_name), stream) && !fclose(stream));
    kernel_name[strcspn(kernel_name, "\n")] = 0;
    CHECK(!strcmp(hostname, kernel_name));
    CHECK(gethostname(buffer, 1) == -1 && errno == ENAMETOOLONG);
    char path[] = "/tmp/mine-account-owner-XXXXXX";
    int fd = mkstemp(path);
    CHECK(fd >= 0 && !close(fd));
    CHECK(!chown(path, getuid(), getgid()) && !chown(path, (uid_t)-1, (gid_t)-1));
    struct stat status;
    CHECK(!stat(path, &status) && status.st_uid == getuid() && status.st_gid == getgid());
    CHECK(!unlink(path));
    CHECK(chown(path, getuid(), getgid()) == -1 && errno == ENOENT);
    puts("accounts:darwin-layout caller-storage errors concurrent-borrowed-storage group-enumeration hostname "
         "file-owner");
    return 0;
}
