// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string_view>

struct kinfo_proc;
namespace mine {
int process_birth_time(uint64_t start, int64_t &seconds, int32_t &microseconds);
int current_kinfo(kinfo_proc *record, const char *name);
uint64_t process_start_ticks(const char *statPath);
int snapshot_proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize,
                          std::string_view guestName, bool secureExecution);
int snapshot_proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
int snapshot_proc_pidfdinfo(int pid, int fd, int flavor, void *buffer, int buffersize);
int snapshot_proc_regionfilename(int pid, uint64_t address, void *buffer, uint32_t buffersize);
int snapshot_self_rusage(int pid, int flavor, void *buffer);
int host_uuid(const char *machineId, unsigned char id[16]);
}
