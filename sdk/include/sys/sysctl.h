/* SPDX-License-Identifier: MIT */
#pragma once
#include <mine/kinfo_abi.h>
#include <sys/types.h>
#define CTL_KERN 1
#define CTL_HW 6
#define CTL_MAXNAME 12
#define HW_MODEL 2
#define HW_NCPU 3
#define HW_CPU_FREQ 15
#define HW_MEMSIZE 24
#define HW_AVAILCPU 25
#define KERN_PROC 14
#define KERN_PROC_PID 1
#define KERN_OSTYPE 1
#define KERN_OSRELEASE 2
#define KERN_OSREV 3
#define KERN_VERSION 4
#define KERN_HOSTNAME 10
#define KERN_OSVERSION 65
#define HW_MACHINE 1
#define P_TRACED 0x800
#ifdef __cplusplus
extern "C" {
#endif
int sysctl(int *, unsigned int, void *, size_t *, void *, size_t);
int sysctlbyname(const char *, void *, size_t *, void *, size_t);
int sysctlnametomib(const char *, int *, size_t *);
#ifdef __cplusplus
}
#endif
