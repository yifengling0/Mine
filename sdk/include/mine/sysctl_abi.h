/* SPDX-License-Identifier: MIT -- private hardware facts, independent of Darwin OIDs. */
#pragma once
#include <stdint.h>
#include <stddef.h>
enum mine_hardware_key {
    MINE_HARDWARE_CPU_TYPE=1,
    MINE_HARDWARE_CPU_SUBTYPE=2,
    MINE_HARDWARE_CPU64=3,
    MINE_HARDWARE_NCPU=4,
    MINE_HARDWARE_MODEL=5,
    MINE_HARDWARE_CPU_FREQUENCY=6,
    /* Physical package/core count from host topology, distinct from the
     * configured processor count (hw.ncpu on Darwin counts physical cores). */
    MINE_HARDWARE_PHYSICAL_CPU=7,
    /* Online schedulable processor count. */
    MINE_HARDWARE_LOGICAL_CPU=8,
    /* Real host ISA capabilities. A feature reports 1 only when the CPUID
     * extension and the state enablement it depends on are both present. */
    MINE_HARDWARE_AVX1=9,
    MINE_HARDWARE_AVX2=10,
    /* Host CPU brand string (machdep.cpu.brand_string). */
    MINE_HARDWARE_CPU_BRAND=11,
    /* Nonzero when the CPU reports a hypervisor vendor leaf. */
    MINE_HARDWARE_HYPERVISOR=12,
    /* Individual hw.optional.* ISA capabilities. Every vector feature also
     * requires the OS state enablement its instructions depend on, so a host
     * whose firmware disabled AVX state reports 0 rather than the raw leaf bit. */
    MINE_HARDWARE_SSE4_1=13,
    MINE_HARDWARE_SSE4_2=14,
    MINE_HARDWARE_FMA=15,
    MINE_HARDWARE_POPCNT=16,
    MINE_HARDWARE_BMI1=17,
    MINE_HARDWARE_BMI2=18,
    MINE_HARDWARE_AVX512F=19,
    MINE_HARDWARE_AES=20,
    /* Seconds since the epoch at kernel boot, as a signed 64-bit count. */
    MINE_HARDWARE_BOOTTIME=21,
    MINE_HARDWARE_ACTIVE_CPU=22,
    MINE_HARDWARE_ARM_I8MM=23,
    MINE_HARDWARE_ARM_AES=24,
    MINE_HARDWARE_ARM_DOTPROD=25,
    MINE_HARDWARE_ARM_BF16=26,
    MINE_HARDWARE_ARM_CRC32=27
};
/* The host service returns Darwin errno (0 on success), and always reports the
 * payload's required byte count through length. NULL output queries the size;
 * insufficient host-service capacity returns ENOMEM without a partial copy.
 * The guest wrapper separately implements the observed public sysctl policy.
 * Memory size reuses mine_task_physical_memory rather than a second backend. */
#ifdef __cplusplus
extern "C" {
#endif
int mine_host_hardware_value(int32_t key,void *output,size_t *length);
#ifdef __cplusplus
}
#endif
