// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>
#include <sys/resource.h>
namespace mine {
struct DarwinUname { char fields[5][256]; };
uintptr_t kernel_identity_symbol(const std::string &name);
struct DarwinTimeval {
    int64_t seconds;
    int32_t microseconds;
    int32_t pad;
};
struct DarwinRusage {
    DarwinTimeval utime, stime;
    int64_t maxrss, ixrss, idrss, isrss, minflt, majflt, nswap, inblock, oublock, msgsnd, msgrcv,
        nsignals, nvcsw, nivcsw;
};
static_assert(sizeof(DarwinRusage) == 144);
DarwinRusage darwin_rusage(const rusage &usage);
int host_resource_limit(int operation, int resource, void *address);
int host_getrusage(int who, DarwinRusage *out);
char *process_getenv(const char *name);
int replace_translated_environment(int operation,const char *name,const char *value,int overwrite,
                                   char **guestVector);
int process_issetugid();
std::string process_exec_path();
// Inspect the image before entering the guest loader. A non-Mach-O input
// leaves the result false so execvp and posix_spawnp may try the shell.
int validate_macho_executable(const char *path, bool &is_macho);
std::vector<char *> macho_launcher_arguments(const char *path, char *const argv[]);
// Runs host /bin/sh with the authoritative guest CRT environment, under its lock.
FILE *process_popen(const char *command, const char *mode);
int process_pclose(FILE *);
FILE *process_freopen(const char *,const char *,FILE *);
uintptr_t process_symbol(const std::string &name);
} // namespace mine
