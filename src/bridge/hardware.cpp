// SPDX-License-Identifier: MIT
#include "hardware.hpp"
#include "darwin_errno.hpp"
#include "../../sdk/include/mine/sysctl_abi.h"
#include <cerrno>
#include <cstring>
#include <ctime>
#include <fstream>
#include <limits>
#include <sched.h>
#include <set>
#include <string>
#include <utility>
#include <sys/sysinfo.h>
#include <unistd.h>
#if defined(__OHOS__) && defined(__aarch64__)
#include <asm/hwcap.h>
#include <sys/auxv.h>
#endif
#if defined(__i386__) || defined(__x86_64__)
#include <cpuid.h>
#endif

namespace mine {
uint64_t host_physical_memory() {
    struct sysinfo info{};
    return sysinfo(&info) == 0 ? uint64_t(info.totalram) * info.mem_unit : 0;
}

#if defined(__OHOS__)
long host_active_processors() {
    cpu_set_t allowed{};
    if (!sched_getaffinity(0, sizeof(allowed), &allowed)) {
        const auto count = CPU_COUNT(&allowed);
        if (count > 0) return count;
    }
    return sysconf(_SC_NPROCESSORS_ONLN);
}
#endif

#if defined(__i386__) || defined(__x86_64__)
namespace {
// __get_cpuid cannot be used for leaf 7: the compiler builtin decides from the
// leaf number alone whether to report success, and its behaviour for
// subleaf-indexed leaves differs between compilers. Query the max basic leaf
// once, then execute CPUID explicitly so every leaf decides on its own output.
bool cpuid_count_checked(unsigned leaf,unsigned subleaf,unsigned *eax,unsigned *ebx,
                         unsigned *ecx,unsigned *edx) {
    static const unsigned max_leaf=[] {
        unsigned a=0,b=0,c=0,d=0;
        __cpuid(0,a,b,c,d);
        return a;
    }();
    if(leaf>max_leaf)return false;
    __cpuid_count(leaf,subleaf,*eax,*ebx,*ecx,*edx);
    return true;
}
}
#endif
int host_hardware_value(int32_t key,void *output,size_t *length) {
    if(!length)return darwin_errno(EFAULT);
    int32_t integer=0;
    uint64_t frequency=0;
    int64_t boot_seconds=0;
    std::string model;
    const void *value=&integer;
    size_t bytes=sizeof(integer);
    switch(key) {
    case MINE_HARDWARE_CPU_TYPE:
#if defined(__i386__) || defined(__x86_64__)
        // hw.cputype describes the x86 hardware family, independently of the
        // Mach-O CPU_ARCH_ABI64 flag used by a 64-bit executable's load command.
        integer=7;
#else
        return darwin_errno(ENOENT);
#endif
        break;
    case MINE_HARDWARE_CPU_SUBTYPE:
#if defined(__i386__) || defined(__x86_64__)
        integer=3; // Generic x86 subtype; Mine's executable ABI is x86_64-all.
#else
        return darwin_errno(ENOENT);
#endif
        break;
    case MINE_HARDWARE_CPU64:
#if defined(__i386__) || defined(__x86_64__)
        {
            unsigned eax,ebx,ecx,edx;
            integer=__get_cpuid(0x80000001,&eax,&ebx,&ecx,&edx) && (edx&(1u<<29)) ? 1 : 0;
        }
#endif
        break;
    case MINE_HARDWARE_NCPU: {
        errno=0;long count=::sysconf(_SC_NPROCESSORS_CONF);
        if(count<=0)return darwin_errno(errno ? errno : EIO);
        if(count>std::numeric_limits<int32_t>::max())return darwin_errno(EOVERFLOW);
        integer=(int32_t)count;break;
    }
    case MINE_HARDWARE_LOGICAL_CPU: {
        errno=0;long count=::sysconf(_SC_NPROCESSORS_ONLN);
        if(count<=0)return darwin_errno(errno ? errno : EIO);
        if(count>std::numeric_limits<int32_t>::max())return darwin_errno(EOVERFLOW);
        integer=(int32_t)count;break;
    }
    case MINE_HARDWARE_ACTIVE_CPU: {
        errno = 0;
#if defined(__OHOS__)
        const long count = host_active_processors();
#else
        const long count = sysconf(_SC_NPROCESSORS_ONLN);
#endif
        if (count <= 0) return darwin_errno(errno ? errno : EIO);
        if (count > INT32_MAX) return darwin_errno(EOVERFLOW);
        integer = int32_t(count);
        break;
    }
    case MINE_HARDWARE_PHYSICAL_CPU: {
        // Darwin separates physical cores from the number of schedulable
        // threads. Derive the real host core count from the topology instead
        // of repeating the logical processor count.
        std::ifstream file("/proc/cpuinfo");
        std::set<std::pair<std::string,std::string>> cores;
        std::string line,physical,core;
        bool saw_topology=false;
        auto flush=[&] {
            if(!physical.empty()&&!core.empty()){cores.emplace(physical,core);saw_topology=true;}
            physical.clear();core.clear();
        };
        while(std::getline(file,line)) {
            if(line.empty()){flush();continue;}
            size_t colon=line.find(':');
            if(colon==std::string::npos)continue;
            auto field=[&](const char *name) {
                size_t start=line.find(name);
                return start!=std::string::npos && start<colon;
            };
            if(field("physical id"))physical=line.substr(colon+1);
            else if(field("core id"))core=line.substr(colon+1);
        }
        flush();
        if (!saw_topology || cores.empty()) {
#if defined(__OHOS__)
            // HSM reports the actual eligible CPUs when this host exposes no
            // package/core IDs. Keep the separate configured logical count.
            const long count = host_active_processors();
            if (count <= 0 || count > INT32_MAX) return darwin_errno(ENOTSUP);
            integer = int32_t(count);
            break;
#else
            return darwin_errno(file.is_open() ? ENOTSUP : (errno ? errno : ENOENT));
#endif
        }
        if(cores.size()>static_cast<size_t>(std::numeric_limits<int32_t>::max()))
            return darwin_errno(EOVERFLOW);
        integer=static_cast<int32_t>(cores.size());break;
    }
    case MINE_HARDWARE_MODEL: {
        errno=0;
        for (const char *path : {"/sys/class/dmi/id/product_name", "/proc/device-tree/model"}) {
            std::ifstream file(path);
            if (file && std::getline(file, model)) {
                while (!model.empty() && (model.back()=='\r' || model.back()=='\0')) model.pop_back();
                if (!model.empty()) break;
            }
            model.clear();
        }
        if (model.empty()) {
#if defined(__aarch64__)
            model = "Mac14,2";
#else
            model = "MacPro7,1";
#endif
        }
        value=model.c_str();bytes=model.size()+1;break;
    }
    case MINE_HARDWARE_CPU_BRAND: {
#if defined(__i386__) || defined(__x86_64__)
        // CPUID 0x80000002..0x80000004 carry 48 bytes of the brand string.
        unsigned eax,ebx,ecx,edx;
        if(!__get_cpuid(0x80000000,&eax,&ebx,&ecx,&edx)||eax<0x80000004u)
            return darwin_errno(ENOENT);
        char brand[49]{};
        for(unsigned leaf=0;leaf<3;leaf++) {
            if(!__get_cpuid(0x80000002u+leaf,&eax,&ebx,&ecx,&edx))return darwin_errno(ENOENT);
            std::memcpy(brand+leaf*16,&eax,4);std::memcpy(brand+leaf*16+4,&ebx,4);
            std::memcpy(brand+leaf*16+8,&ecx,4);std::memcpy(brand+leaf*16+12,&edx,4);
        }
        std::string text(brand);
        while(!text.empty()&&text.front()==' ')text.erase(text.begin());
        while(!text.empty()&&text.back()==' ')text.pop_back();
        if(text.empty())return darwin_errno(ENOENT);
        model=std::move(text);value=model.c_str();bytes=model.size()+1;break;
#else
        return darwin_errno(ENOENT);
#endif
    }
    case MINE_HARDWARE_AVX1:
    case MINE_HARDWARE_AVX2:
    case MINE_HARDWARE_SSE4_1:
    case MINE_HARDWARE_SSE4_2:
    case MINE_HARDWARE_FMA:
    case MINE_HARDWARE_POPCNT:
    case MINE_HARDWARE_BMI1:
    case MINE_HARDWARE_BMI2:
    case MINE_HARDWARE_AVX512F:
    case MINE_HARDWARE_AES: {
#if defined(__i386__) || defined(__x86_64__)
        unsigned a1,b1,c1,d1;
        if(!cpuid_count_checked(1,0,&a1,&b1,&c1,&d1))return darwin_errno(ENOENT);
        // Vector extensions require the OS to have enabled their XSAVE state,
        // which is exactly what CPUID.1:ECX.OSXSAVE plus XCR0 report. Firmware
        // that withholds XCR0 must not be advertised as vector-capable.
        unsigned lo=0,hi=0;
        bool xsave=(c1&(1u<<27))!=0;
        if(xsave) {
            __asm__ __volatile__("xgetbv":"=a"(lo),"=d"(hi):"c"(0));
        }
        const bool sse_state=xsave&&(lo&0x2u);
        const bool avx_state=xsave&&(lo&0x6u)==0x6u;
        const bool avx512_state=xsave&&(lo&0xe6u)==0xe6u;
        switch(key) {
        case MINE_HARDWARE_SSE4_1: integer=(c1&(1u<<19))&&sse_state?1:0;break;
        case MINE_HARDWARE_SSE4_2: integer=(c1&(1u<<20))&&sse_state?1:0;break;
        case MINE_HARDWARE_POPCNT: integer=(c1&(1u<<23))?1:0;break;
        case MINE_HARDWARE_AES: integer=(c1&(1u<<25))?1:0;break;
        case MINE_HARDWARE_AVX1: integer=(avx_state&&(c1&(1u<<28)))?1:0;break;
        case MINE_HARDWARE_FMA: integer=(avx_state&&(c1&(1u<<12)))?1:0;break;
        default: {
            unsigned a7=0,b7=0,c7=0,d7=0;
            // Leaf 7 is subleaf-indexed; ask for subleaf 0 explicitly because a
            // plain leaf query is compiler-dependent and can report zeros.
            if(!cpuid_count_checked(7,0,&a7,&b7,&c7,&d7)){integer=0;break;}
            switch(key) {
            case MINE_HARDWARE_AVX2: integer=(avx_state&&(b7&(1u<<5)))?1:0;break;
            case MINE_HARDWARE_BMI1: integer=(b7&(1u<<3))?1:0;break;
            case MINE_HARDWARE_BMI2: integer=(b7&(1u<<8))?1:0;break;
            case MINE_HARDWARE_AVX512F: integer=(avx512_state&&(b7&(1u<<16)))?1:0;break;
            default: integer=0;break;
            }
            break;
        }
        }
#else
        return darwin_errno(ENOENT);
#endif
        break;
    }
    case MINE_HARDWARE_HYPERVISOR: {
#if defined(__i386__) || defined(__x86_64__)
        unsigned eax,ebx,ecx,edx;
        integer=__get_cpuid(1,&eax,&ebx,&ecx,&edx) && (ecx&(1u<<31)) ? 1 : 0;
#else
        return darwin_errno(ENOENT);
#endif
        break;
    }
    case MINE_HARDWARE_BOOTTIME: {
        // Boot time is derived from the host uptime, which is the same clock
        // the guest already reads through the monotonic services.
        errno=0;
        std::ifstream file("/proc/uptime");
        double uptime=0;
        if(!(file>>uptime))return darwin_errno(errno ? errno : ENOENT);
        time_t now=::time(nullptr);
        if(now==(time_t)-1)return darwin_errno(errno ? errno : EIO);
        double boot=static_cast<double>(now)-uptime;
        boot_seconds=static_cast<int64_t>(boot);
        value=&boot_seconds;bytes=sizeof(boot_seconds);break;
    }
#if defined(__OHOS__) && defined(__aarch64__)
    case MINE_HARDWARE_ARM_I8MM: integer = (getauxval(AT_HWCAP2) & HWCAP2_I8MM) != 0; break;
    case MINE_HARDWARE_ARM_AES: integer = (getauxval(AT_HWCAP) & HWCAP_AES) != 0; break;
    case MINE_HARDWARE_ARM_DOTPROD: integer = (getauxval(AT_HWCAP) & HWCAP_ASIMDDP) != 0; break;
    case MINE_HARDWARE_ARM_BF16: integer = (getauxval(AT_HWCAP2) & HWCAP2_BF16) != 0; break;
    case MINE_HARDWARE_ARM_CRC32: integer = (getauxval(AT_HWCAP) & HWCAP_CRC32) != 0; break;
#endif
    case MINE_HARDWARE_CPU_FREQUENCY:
        // Prefer nominal/base frequency over a dynamic operating frequency.
        // All three sysfs interfaces express their actual values in kHz.
        for(const char *path:{"/sys/devices/system/cpu/cpu0/cpufreq/base_frequency",
                              "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq",
                              "/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq"}) {
            uint64_t khz=0;std::ifstream file(path);
            if(file>>khz && khz && khz<=std::numeric_limits<uint64_t>::max()/1000) {
                frequency=khz*1000;break;
            }
        }
        if(!frequency)return darwin_errno(ENOENT);
        value=&frequency;bytes=sizeof(frequency);break;
    default:return darwin_errno(ENOENT);
    }
    size_t capacity=*length;*length=bytes;
    if(!output)return 0;
    if(capacity<bytes)return darwin_errno(ENOMEM);
    std::memcpy(output,value,bytes);return 0;
}
} // namespace mine
