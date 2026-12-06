/* SPDX-License-Identifier: MIT -- Darwin process information ABI. */
#pragma once
#include <stdint.h>
#include <sys/types.h>
#include "sys/proc_info.h"
#ifdef __cplusplus
extern "C" {
#endif
int proc_name(int pid, void *buffer, uint32_t buffersize);
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize);
int proc_pidfdinfo(int pid, int fd, int flavor, void *buffer, int buffersize);
int proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t buffersize);
typedef void *rusage_info_t;
int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);
int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
int proc_listallpids(void *buffer, int buffersize);
int proc_listpgrppids(pid_t pgrpid, void *buffer, int buffersize);
int proc_listchildpids(pid_t ppid, void *buffer, int buffersize);
#ifdef __cplusplus
}
#endif
