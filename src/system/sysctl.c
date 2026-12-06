/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <mine/sysctl_abi.h>
#include <mine/task_abi.h>

extern int mine_host_current_kinfo(struct kinfo_proc *);
enum { MINE_SYSCTL_MEMORY_SIZE=100 };
static int hardware_reply(int key,int legacy_frequency,void *out,size_t *length) {
    size_t bytes=0;
    uint64_t memory=0;
    uint32_t frequency32=0;
    int error;
    if(key==MINE_SYSCTL_MEMORY_SIZE) {
        memory=mine_task_physical_memory();
        if(!memory){errno=EIO;return -1;}
        bytes=sizeof(memory);
    } else {
        error=mine_host_hardware_value(key,NULL,&bytes);
        if(error){errno=error;return -1;}
        if(legacy_frequency)bytes=sizeof(frequency32);
    }
    if(!out) {
        if(length)*length=bytes;
        return 0;
    }
    // Native numeric memory handlers also accept an explicitly 32-bit request
    // when the value is representable; an overflowing request is ERANGE and
    // preserves both the buffer and its input length (Tahoe oracle).
    if(key==MINE_SYSCTL_MEMORY_SIZE && length && *length==sizeof(int32_t)) {
        if(memory>INT32_MAX){errno=ERANGE;return -1;}
        int32_t small=(int32_t)memory;memcpy(out,&small,sizeof(small));return 0;
    }
    // Tahoe's single-value HW handlers do not partially copy short values.
    // This policy differs from the existing streaming KERN_PROC reply below.
    if(!length || *length<bytes) {
        if(length)*length=0;
        errno=ENOMEM;return -1;
    }
    if(key==MINE_SYSCTL_MEMORY_SIZE)memcpy(out,&memory,bytes);
    else if(legacy_frequency) {
        uint64_t frequency=0;size_t size=sizeof(frequency);
        error=mine_host_hardware_value(key,&frequency,&size);
        if(error){errno=error;return -1;}
        // The deprecated fixed numeric OID retains its original 32-bit ABI.
        frequency32=(uint32_t)frequency;memcpy(out,&frequency32,bytes);
    } else {
        size_t available=*length;
        error=mine_host_hardware_value(key,out,&available);
        if(error) {
            if(error==ENOMEM)*length=0;
            errno=error;return -1;
        }
        bytes=available;
    }
    *length=bytes;return 0;
}
/* XNU allocates OID_AUTO identifiers for these hardware sysctls. Use a
 * stable process-local numeric namespace so a name-to-MIB reply can be
 * passed back to sysctl even when the host kernel has a different OID tree. */
enum { hardware_auto_base = 0x10000 };
static const struct {const char *name;int key;} hardware_names[]={
        {"hw.cputype",MINE_HARDWARE_CPU_TYPE},
        {"hw.cpusubtype",MINE_HARDWARE_CPU_SUBTYPE},
        {"hw.cpu64bit_capable",MINE_HARDWARE_CPU64},
#if defined(__x86_64__)
        {"hw.optional.x86_64",MINE_HARDWARE_CPU64},
#elif defined(__arm64__)
        {"hw.optional.arm64",MINE_HARDWARE_CPU64},
#endif
        {"hw.optional.64bitops",MINE_HARDWARE_CPU64},
        {"hw.ncpu",MINE_HARDWARE_NCPU},
        {"hw.activecpu",MINE_HARDWARE_ACTIVE_CPU},
        {"hw.model",MINE_HARDWARE_MODEL},
        {"hw.cpufrequency",MINE_HARDWARE_CPU_FREQUENCY},
        {"hw.memsize",MINE_SYSCTL_MEMORY_SIZE}
    };

__attribute__((visibility("hidden"))) int mine_legacy_sysctlbyname(const char *name,void *out,size_t *length,void *update,size_t n) {
    if(!name){errno=EFAULT;return -1;}
    for(size_t i=0;i<sizeof(hardware_names)/sizeof(*hardware_names);i++)if(!strcmp(name,hardware_names[i].name)) {
        // A zero newlen or NULL newp carries no write in the native request.
        if(update && n){errno=EPERM;return -1;}
        return hardware_reply(hardware_names[i].key,0,out,length);
    }
    errno=ENOENT;return -1;
}
__attribute__((visibility("hidden"))) int mine_legacy_sysctl(int *mib, unsigned int count, void *out, size_t *length, void *update, size_t n) {
    if (!mib) { errno = EFAULT; return -1; }
    if (count < 2 || count > CTL_MAXNAME) { errno = EINVAL; return -1; }
    if(mib[0]==CTL_HW) {
        int key=0,legacy_frequency=0;
        if(count==2)switch(mib[1]) {
        case HW_MODEL:key=MINE_HARDWARE_MODEL;break;
        case HW_NCPU:key=MINE_HARDWARE_NCPU;break;
        case HW_AVAILCPU:key=MINE_HARDWARE_ACTIVE_CPU;break;
        case HW_CPU_FREQ:key=MINE_HARDWARE_CPU_FREQUENCY;legacy_frequency=1;break;
        case HW_MEMSIZE:key=MINE_SYSCTL_MEMORY_SIZE;break;
        }
        if (!key && count == 2 && mib[1] >= hardware_auto_base) {
            for (size_t i = 0; i < sizeof(hardware_names)/sizeof(*hardware_names); ++i)
                if (mib[1] == hardware_auto_base + hardware_names[i].key) {
                    key = hardware_names[i].key;
                    break;
                }
        }
        if(!key){errno=ENOENT;return -1;}
        if(update && n){errno=EPERM;return -1;}
        return hardware_reply(key,legacy_frequency,out,length);
    }
    if(!length){errno=EFAULT;return -1;}
    if (count != 4 || mib[0] != CTL_KERN || mib[1] != KERN_PROC || mib[2] != KERN_PROC_PID) {
        errno = ENOTSUP;
        return -1;
    }
    if (update || n) { errno = EPERM; return -1; }
    if (mib[3] != getpid()) { errno = ENOTSUP; return -1; }
    struct kinfo_proc info;
    if (!out) {
        *length = sizeof(info);
        return 0;
    }
    int error = mine_host_current_kinfo(&info);
    if (error) { errno = error; return -1; }
    size_t copy = *length < sizeof(info) ? *length : sizeof(info);
    memcpy(out, &info, copy);
    *length = copy;
    if (copy != sizeof(info)) { errno = ENOMEM; return -1; }
    return 0;
}

int sysctlnametomib(const char *name, int *mib, size_t *sizep) {
    if (!name || !sizep) {
        errno = EFAULT;
        return -1;
    }
    static const struct {
        const char *name;
        int oid[2];
        unsigned count;
    } names[] = {
        {"kern.ostype", {CTL_KERN, KERN_OSTYPE}, 2},
        {"kern.osrelease", {CTL_KERN, KERN_OSRELEASE}, 2},
        {"kern.osrevision", {CTL_KERN, KERN_OSREV}, 2},
        {"kern.version", {CTL_KERN, KERN_VERSION}, 2},
        {"kern.hostname", {CTL_KERN, KERN_HOSTNAME}, 2},
        {"kern.osversion", {CTL_KERN, KERN_OSVERSION}, 2},
        {"hw.machine", {CTL_HW, HW_MACHINE}, 2},
        {"hw.model", {CTL_HW, HW_MODEL}, 2},
        {"hw.ncpu", {CTL_HW, HW_NCPU}, 2},
        {"hw.activecpu", {CTL_HW, HW_AVAILCPU}, 2},
        {"hw.cpufrequency", {CTL_HW, HW_CPU_FREQ}, 2},
        {"hw.memsize", {CTL_HW, HW_MEMSIZE}, 2},
    };
    int oid[2];
    unsigned count = 0;
    for (size_t i = 0; i < sizeof(names) / sizeof(*names); ++i) {
        if (!strcmp(name, names[i].name)) {
            count = names[i].count;
            memcpy(oid, names[i].oid, count * sizeof(*oid));
            break;
        }
    }
    if (!count) {
        for (size_t i = 0; i < sizeof(hardware_names) / sizeof(*hardware_names); ++i) {
            if (!strcmp(name, hardware_names[i].name)) {
                oid[0] = CTL_HW;
                oid[1] = hardware_auto_base + hardware_names[i].key;
                count = 2;
                break;
            }
        }
    }
    if (count) {
        if (*sizep < count) { errno = ENOMEM; return -1; }
        if (mib) memcpy(mib, oid, count * sizeof(*mib));
        *sizep = count;
        return 0;
    }
    errno = ENOENT;
    return -1;
}
