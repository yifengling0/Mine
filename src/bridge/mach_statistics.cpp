// SPDX-License-Identifier: MIT
#include "vm.hpp"
#include "ipc.hpp"
#include "../system/threads.hpp"
#include <algorithm>
#include <atomic>
#include <cctype>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <fstream>
#include <map>
#include <sched.h>
#include <set>
#include <sstream>
#include <string>
#include <string_view>
#include <unistd.h>

namespace mine {
namespace {
using Counters = std::map<std::string, uint64_t>;
uint64_t page_size() { return static_cast<uint64_t>(sysconf(_SC_PAGESIZE)); }
Counters read_counters(const char *path) {
    std::ifstream input(path);
    Counters values;
    std::string line;
    while (std::getline(input, line)) {
        const auto delimiter = line.find_first_of(": \t");
        if (!delimiter || delimiter == std::string::npos) continue;
        const auto number = line.find_first_not_of(": \t", delimiter);
        if (number == std::string::npos) continue;
        uint64_t value = 0;
        if (std::from_chars(line.data() + number, line.data() + line.size(), value).ec == std::errc{})
            values.emplace(line.substr(0, delimiter), value);
    }
    return values;
}
kern_return_t hostPageSize(host_t host, vm_size_t *size) {
    if (!guest_host_port_valid(host)) return KERN_INVALID_HOST;
    if (!size) return KERN_INVALID_ARGUMENT;
    *size = page_size();
    return KERN_SUCCESS;
}
template <class T>
kern_return_t copy_info(const T &data, unsigned written, integer_t *out, mach_msg_type_number_t *count) {
    if (*count < written) return KERN_FAILURE;
    std::memcpy(out, &data, written * sizeof(integer_t));
    *count = written;
    return KERN_SUCCESS;
}
void physicalCpuCounts(int logical, int maximum, integer_t &available, integer_t &configured) {
    constexpr const char *path = "/sys/devices/system/cpu";
    DIR *cpus = opendir(path);
    if (!cpus) {
        available = logical;
        configured = maximum;
        return;
    }
    std::set<std::string> allCores, onlineCores;
    int namedCpus = 0, namedOnline = 0;
    while (const auto *entry = readdir(cpus)) {
        std::string_view name(entry->d_name);
        if (!name.starts_with("cpu") || name.size() == 3 ||
            !std::all_of(name.begin() + 3, name.end(), [](char ch) { return ch >= '0' && ch <= '9'; })) continue;
        std::string base = std::string(path) + "/" + std::string(name);
        std::string siblings;
        std::ifstream topology(base + "/topology/thread_siblings_list");
        if (!(topology >> siblings) || siblings.empty()) continue;
        allCores.insert(siblings);
        ++namedCpus;
        int online = 1;
        std::ifstream state(base + "/online");
        if (state) state >> online;
        if (online) {
            onlineCores.insert(std::move(siblings));
            ++namedOnline;
        }
    }
    closedir(cpus);
    available = std::clamp(static_cast<int>(onlineCores.size()) + std::max(0, logical - namedOnline), 1, logical);
    configured = std::clamp(static_cast<int>(allCores.size()) + std::max(0, maximum - namedCpus), available, maximum);
}
kern_return_t hostInformation(host_t host, host_flavor_t flavor, host_info_t out,
                              mach_msg_type_number_t *count, cpu_type_t cpu, cpu_subtype_t subtype) {
    if (!guest_host_port_valid(host)) return KERN_INVALID_ARGUMENT;
    if (!out || !count) return KERN_INVALID_ARGUMENT;
    if (flavor == HOST_PREFERRED_USER_ARCH) {
        const host_preferred_user_arch_data_t info{cpu | CPU_ARCH_ABI64, subtype};
        return copy_info(info, HOST_PREFERRED_USER_ARCH_COUNT, out, count);
    }
    if (flavor != HOST_BASIC_INFO) return KERN_INVALID_ARGUMENT;
    constexpr unsigned legacyWords = 5;
    if (*count < legacyWords) return KERN_FAILURE;
    const long configured = sysconf(_SC_NPROCESSORS_CONF);
    const long online = sysconf(_SC_NPROCESSORS_ONLN);
    const long pages = sysconf(_SC_PHYS_PAGES);
    if (configured <= 0 || online <= 0 || pages <= 0) return KERN_FAILURE;
    host_basic_info_data_t info{};
    info.max_cpus = std::min<long>(std::max(configured, online), INT32_MAX);
    info.avail_cpus = std::min<long>(online, INT32_MAX);
    info.max_mem = static_cast<uint64_t>(pages) * page_size();
    info.memory_size = std::min<uint64_t>(info.max_mem, UINT64_C(2) << 30);
    info.cpu_type = cpu;
    info.cpu_subtype = subtype;
    info.cpu_threadtype = CPU_THREADTYPE_NONE;
    if (*count < HOST_BASIC_INFO_COUNT) return copy_info(info, legacyWords, out, count);
    info.logical_cpu = info.avail_cpus;
    info.logical_cpu_max = info.max_cpus;
    physicalCpuCounts(info.logical_cpu, info.logical_cpu_max, info.physical_cpu, info.physical_cpu_max);
    return copy_info(info, HOST_BASIC_INFO_COUNT, out, count);
}
uint32_t narrowCounter(uint64_t value) { return std::min<uint64_t>(value, UINT32_MAX); }

bool vmSnapshot(uint64_t guestPage, vm_statistics64_data_t &result) {
    auto mem = read_counters("/proc/meminfo");
    auto vm = read_counters("/proc/vmstat");
    const auto hostPage = page_size();
    if (guestPage < 1024 || hostPage < 1024 || !mem.count("MemFree") || !vm.count("pgfault")) return false;
    const auto pagesFromKb = [guestPage](uint64_t value) { return value / (guestPage / 1024); };
    const auto pagesFromHost = [guestPage, hostPage](uint64_t count) {
        return guestPage >= hostPage ? count / (guestPage / hostPage) : count * (hostPage / guestPage);
    };
    result.free_count = narrowCounter(pagesFromKb(mem["MemFree"]));
    result.active_count = narrowCounter(pagesFromKb(mem["Active"]));
    result.inactive_count = narrowCounter(pagesFromKb(mem["Inactive"]));
    result.wire_count = narrowCounter(pagesFromKb(mem["Unevictable"]));
    result.reactivations = pagesFromHost(vm["pgactivate"]);
    result.pageins = pagesFromKb(vm["pgpgin"]);
    result.pageouts = pagesFromKb(vm["pgpgout"]);
    result.faults = vm["pgfault"];
    result.purges = pagesFromHost(vm["pglazyfreed"]);
    result.swapins = pagesFromHost(vm["pswpin"]);
    result.swapouts = pagesFromHost(vm["pswpout"]);
    result.decompressions = pagesFromHost(vm["zswpin"]);
    result.compressions = pagesFromHost(vm["zswpout"]);
    result.compressor_page_count = narrowCounter(pagesFromKb(mem["Zswap"]));
    result.total_uncompressed_pages_in_compressor = pagesFromKb(mem["Zswapped"]);
    result.external_page_count = narrowCounter(pagesFromKb(mem["Active(file)"] + mem["Inactive(file)"]));
    result.internal_page_count = narrowCounter(pagesFromKb(mem["AnonPages"] + mem["Shmem"]));
    const auto swapUsedKb = mem["SwapTotal"] - std::min(mem["SwapTotal"], mem["SwapFree"]);
    result.swapped_count = pagesFromKb(swapUsedKb - std::min(swapUsedKb, mem["Zswapped"]));
    // Linux has no direct counters for XNU's object-cache and speculative pages.
    return true;
}

kern_return_t hostStatisticsForPageSize(host_t host, host_flavor_t flavor, host_info_t out,
                                        mach_msg_type_number_t *count, uint64_t guestPage, bool wide) {
    if (!guest_host_port_valid(host)) return KERN_INVALID_HOST;
    if (!out || !count) return KERN_INVALID_ARGUMENT;
    if (flavor == HOST_CPU_LOAD_INFO) {
        std::ifstream input("/proc/stat");
        std::string label;
        uint64_t user, nice, system, idle, io, irq, softirq;
        if (!(input >> label >> user >> nice >> system >> idle >> io >> irq >> softirq) || label != "cpu")
            return KERN_FAILURE;
        host_cpu_load_info_data_t result{};
        result.cpu_ticks[CPU_STATE_USER] = user;
        result.cpu_ticks[CPU_STATE_NICE] = nice;
        result.cpu_ticks[CPU_STATE_SYSTEM] = system + irq + softirq;
        result.cpu_ticks[CPU_STATE_IDLE] = idle + io;
        return copy_info(result, HOST_CPU_LOAD_INFO_COUNT, out, count);
    }
    if (flavor == HOST_VM_INFO64 && wide) {
        if (*count < HOST_VM_INFO64_REV0_COUNT) return KERN_FAILURE;
        vm_statistics64_data_t result{};
        if (!vmSnapshot(guestPage, result)) return KERN_FAILURE;
        const auto words = *count >= HOST_VM_INFO64_REV2_COUNT ? HOST_VM_INFO64_REV2_COUNT :
                           *count >= HOST_VM_INFO64_REV1_COUNT ? HOST_VM_INFO64_REV1_COUNT :
                           HOST_VM_INFO64_REV0_COUNT;
        return copy_info(result, words, out, count);
    }
    if (flavor == HOST_VM_INFO) {
        if (*count < HOST_VM_INFO_REV0_COUNT) return KERN_FAILURE;
        vm_statistics64_data_t result{};
        if (!vmSnapshot(guestPage, result)) return KERN_FAILURE;
        const vm_statistics_data_t legacy{
            result.free_count, result.active_count, result.inactive_count, result.wire_count,
            narrowCounter(result.zero_fill_count), narrowCounter(result.reactivations),
            narrowCounter(result.pageins), narrowCounter(result.pageouts), narrowCounter(result.faults),
            narrowCounter(result.cow_faults), narrowCounter(result.lookups), narrowCounter(result.hits),
            result.purgeable_count, narrowCounter(result.purges), result.speculative_count,
        };
        const auto words = *count >= HOST_VM_INFO_REV2_COUNT ? HOST_VM_INFO_REV2_COUNT :
                           *count >= HOST_VM_INFO_REV1_COUNT ? HOST_VM_INFO_REV1_COUNT :
                           HOST_VM_INFO_REV0_COUNT;
        return copy_info(legacy, words, out, count);
    }
    return KERN_INVALID_ARGUMENT;
}

kern_return_t hostStatistics(host_t host, host_flavor_t flavor, host_info_t out,
                             mach_msg_type_number_t *count) {
    return hostStatisticsForPageSize(host, flavor, out, count, page_size(), false);
}
kern_return_t hostStatistics64(host_t host, host_flavor_t flavor, host_info64_t out,
                               mach_msg_type_number_t *count) {
    return hostStatisticsForPageSize(host, flavor, out, count, page_size(), true);
}
kern_return_t hostProcessorInfo(host_t host, int flavor, cpu_type_t cpu, cpu_subtype_t subtype,
                                natural_t *outCpus, integer_t *outBuffer, mach_msg_type_number_t *outWords) {
    if (!guest_host_port_valid(host)) return KERN_INVALID_HOST;
    if (!outCpus || !outWords) return KERN_INVALID_ARGUMENT;
    if (flavor != 1 && flavor != 2) return KERN_INVALID_ARGUMENT; // PROCESSOR_BASIC_INFO=1, PROCESSOR_CPU_LOAD_INFO=2
    const long online = std::max<long>(1, sysconf(_SC_NPROCESSORS_ONLN));
    const unsigned stride = flavor == 2 ? 4u : 5u;
    if (!outBuffer) {
        *outCpus = static_cast<natural_t>(online);
        *outWords = static_cast<mach_msg_type_number_t>(online * stride);
        return KERN_SUCCESS;
    }
    const unsigned maxCpus = std::min<unsigned>(static_cast<unsigned>(online), *outWords / stride);
    std::memset(outBuffer, 0, maxCpus * stride * sizeof(integer_t));
    if (flavor == 1) {
        for (unsigned i = 0; i < maxCpus; ++i) {
            integer_t *slot = outBuffer + i * 5;
            slot[0] = cpu;
            slot[1] = subtype;
            slot[2] = 1; // running
            slot[3] = static_cast<integer_t>(i);
            slot[4] = i == 0 ? 1 : 0; // is_master
        }
    } else {
        std::ifstream input("/proc/stat");
        std::string line;
        while (std::getline(input, line)) {
            if (line.size() < 4 || line.compare(0, 3, "cpu") != 0 || !std::isdigit(static_cast<unsigned char>(line[3])))
                continue;
            std::istringstream ss(line);
            std::string label;
            uint64_t user = 0, nice = 0, system = 0, idle = 0, io = 0, irq = 0, softirq = 0;
            if (!(ss >> label >> user >> nice >> system >> idle)) continue;
            ss >> io >> irq >> softirq;
            unsigned idx = 0;
            if (std::from_chars(label.data() + 3, label.data() + label.size(), idx).ec != std::errc{} || idx >= maxCpus)
                continue;
            auto *ticks = reinterpret_cast<natural_t *>(outBuffer + idx * 4);
            ticks[CPU_STATE_USER] = narrowCounter(user);
            ticks[CPU_STATE_SYSTEM] = narrowCounter(system + irq + softirq);
            ticks[CPU_STATE_IDLE] = narrowCounter(idle + io);
            ticks[CPU_STATE_NICE] = narrowCounter(nice);
        }
    }
    *outCpus = maxCpus;
    *outWords = maxCpus * stride;
    return KERN_SUCCESS;
}
struct CpuTimes { uint64_t user = 0, system = 0; };
bool read_times(const std::string &path, CpuTimes &times) {
    std::ifstream input(path);
    std::string line;
    if (!std::getline(input, line)) return false;
    auto name_end = line.rfind(')');
    if (name_end == std::string::npos) return false;
    std::istringstream fields(line.substr(name_end + 1));
    std::string ignored;
    for (unsigned number = 3; number < 14; ++number)
        if (!(fields >> ignored)) return false;
    return bool(fields >> times.user >> times.system);
}
bool task_times(bool live, time_value_t &user, time_value_t &system) {
    auto *dir = opendir("/proc/self/task");
    if (!dir) return false;
    CpuTimes total{};
    while (auto *entry = readdir(dir)) {
        if (!std::isdigit(static_cast<unsigned char>(*entry->d_name))) continue;
        CpuTimes thread{};
        if (read_times(std::string("/proc/self/task/") + entry->d_name + "/stat", thread)) {
            total.user += thread.user; total.system += thread.system;
        }
    }
    closedir(dir);
    if (!live) {
        CpuTimes process{};
        if (!read_times("/proc/self/stat", process)) return false;
        total.user = process.user - std::min(process.user, total.user);
        total.system = process.system - std::min(process.system, total.system);
    }
    auto hz = static_cast<uint64_t>(sysconf(_SC_CLK_TCK));
    auto value = [hz](uint64_t ticks) -> time_value_t {
        return {static_cast<int>(ticks / hz), static_cast<int>((ticks % hz) * 1000000 / hz)};
    };
    user = value(total.user); system = value(total.system);
    return true;
}
uint64_t peak(std::atomic<uint64_t> &observed, uint64_t now) {
    auto value = observed.load(std::memory_order_relaxed);
    while (value < now && !observed.compare_exchange_weak(value, now, std::memory_order_relaxed)) {}
    return std::max(value, now);
}
kern_return_t taskInfo(task_t task, task_flavor_t flavor, task_info_t out, mach_msg_type_number_t *count) {
    if (task != current_task_port) return KERN_INVALID_TASK;
    if (!out || !count) return KERN_INVALID_ARGUMENT;
    if (flavor == TASK_AUDIT_TOKEN)
        return copy_info(ipc_self_audit_token(), TASK_AUDIT_TOKEN_COUNT, out, count);
    if (flavor == TASK_THREAD_TIMES_INFO) {
        task_thread_times_info_data_t value{};
        if (!task_times(true, value.user_time, value.system_time)) return KERN_FAILURE;
        return copy_info(value, TASK_THREAD_TIMES_INFO_COUNT, out, count);
    }
    if (flavor != TASK_BASIC_INFO_64 && flavor != MACH_TASK_BASIC_INFO && flavor != TASK_VM_INFO)
        return KERN_INVALID_ARGUMENT;
    auto status = read_counters("/proc/self/status");
    if (!status.count("VmSize") || !status.count("VmRSS")) return KERN_FAILURE;
    uint64_t virtual_bytes = status["VmSize"] * 1024, resident = status["VmRSS"] * 1024;
    if (flavor == TASK_VM_INFO) {
        if (*count < TASK_VM_INFO_REV0_COUNT) return KERN_FAILURE;
        auto rollup = read_counters("/proc/self/smaps_rollup");
        if (!rollup.count("Rss") || !rollup.count("Pss")) return KERN_FAILURE;
        std::ifstream maps("/proc/self/maps");
        std::string line;
        task_vm_info_data_t value{};
        while (std::getline(maps, line)) ++value.region_count;
        if (!value.region_count) return KERN_FAILURE;
        value.page_size = page_size(); value.virtual_size = virtual_bytes;
        value.resident_size = rollup["Rss"] * 1024;
        value.resident_size_peak = std::max<uint64_t>(status["VmHWM"] * 1024, value.resident_size);
        value.internal = (rollup["Anonymous"] + status["RssShmem"]) * 1024;
        value.internal = std::min(value.internal, value.resident_size);
        value.external = value.resident_size - value.internal;
        value.reusable = rollup["LazyFree"] * 1024;
        // Proportional set size accounts shared pages once and includes the task's swap proportion.
        value.phys_footprint = (rollup["Pss"] + rollup["SwapPss"]) * 1024;
        static std::atomic<uint64_t> internal_peak{}, external_peak{}, reusable_peak{};
        value.internal_peak = peak(internal_peak, value.internal);
        value.external_peak = peak(external_peak, value.external);
        value.reusable_peak = peak(reusable_peak, value.reusable);
        // Linux does not expose XNU's per-task memory ledger or the task's VM map limits.
        return copy_info(value, *count >= TASK_VM_INFO_REV1_COUNT ? TASK_VM_INFO_REV1_COUNT :
                         TASK_VM_INFO_REV0_COUNT, out, count);
    }
    time_value_t user{}, system{};
    if (!task_times(false, user, system)) return KERN_FAILURE;
    int scheduler = sched_getscheduler(0);
    int policy = scheduler == SCHED_RR ? 4 : scheduler == SCHED_FIFO ? 2 : 1;
    if (flavor == TASK_BASIC_INFO_64) {
        task_basic_info_64_data_t value{0, virtual_bytes, resident, user, system, policy};
        return copy_info(value, TASK_BASIC_INFO_64_COUNT, out, count);
    }
    mach_task_basic_info_data_t value{virtual_bytes, resident, status["VmHWM"] * 1024, user, system, policy, 0};
    return copy_info(value, MACH_TASK_BASIC_INFO_COUNT, out, count);
}
} // namespace
uintptr_t mach_statistics_symbol(const std::string &name) {
    if (name == "_mine_host_host_info") return reinterpret_cast<uintptr_t>(&hostInformation);
    if (name == "_mine_host_host_page_size") return reinterpret_cast<uintptr_t>(&hostPageSize);
    if (name == "_mine_host_host_statistics") return reinterpret_cast<uintptr_t>(&hostStatistics);
    if (name == "_mine_host_host_statistics64") return reinterpret_cast<uintptr_t>(&hostStatistics64);
    if (name == "_mine_host_host_statistics_for_page_size")
        return reinterpret_cast<uintptr_t>(&hostStatisticsForPageSize);
    if (name == "_mine_host_task_info") return reinterpret_cast<uintptr_t>(&taskInfo);
    if (name == "_mine_host_host_processor_info") return reinterpret_cast<uintptr_t>(&hostProcessorInfo);
    return 0;
}
} // namespace mine
