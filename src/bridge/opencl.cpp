// SPDX-License-Identifier: MIT
#include "../../sdk/include/OpenCL/opencl.h"

#include <algorithm>
#include <dlfcn.h>
#include <new>
#include <string>
#include <vector>

namespace mine {
namespace {
struct ICD {
    void *library = nullptr;
    decltype(&::clGetPlatformIDs) platformIDs = nullptr;
    decltype(&::clGetPlatformInfo) platformInfo = nullptr;
    decltype(&::clGetDeviceIDs) deviceIDs = nullptr;
    decltype(&::clGetDeviceInfo) deviceInfo = nullptr;
};

const ICD &loader() {
    static const ICD engine = [] {
        void *library = dlopen("libOpenCL.so.1", RTLD_LOCAL | RTLD_NOW);
        if (!library) return ICD{};
        ICD entries{
            library,
            reinterpret_cast<decltype(ICD::platformIDs)>(dlsym(library, "clGetPlatformIDs")),
            reinterpret_cast<decltype(ICD::platformInfo)>(dlsym(library, "clGetPlatformInfo")),
            reinterpret_cast<decltype(ICD::deviceIDs)>(dlsym(library, "clGetDeviceIDs")),
            reinterpret_cast<decltype(ICD::deviceInfo)>(dlsym(library, "clGetDeviceInfo"))
        };
        if (entries.platformIDs && entries.platformInfo && entries.deviceIDs && entries.deviceInfo)
            return entries; // Native opaque handles remain valid for the process lifetime.
        dlclose(library);
        return ICD{};
    }();
    return engine;
}

template <class Fn>
Fn resolve_icd(const char *symbol) {
    const auto &icd = loader();
    return icd.library ? reinterpret_cast<Fn>(dlsym(icd.library, symbol)) : nullptr;
}

cl_int host_clGetPlatformIDs(cl_uint count, cl_platform_id *platforms, cl_uint *total) {
    if ((platforms && !count) || (!platforms && !total)) return CL_INVALID_VALUE;
    const auto &icd = loader();
    cl_int status = icd.platformIDs ? icd.platformIDs(count, platforms, total) : CL_PLATFORM_NOT_FOUND_KHR;
    if (status == CL_PLATFORM_NOT_FOUND_KHR && total) *total = 0;
    return status;
}

cl_int readPlatforms(std::vector<cl_platform_id> &platforms) {
    cl_uint count = 0;
    const auto status = host_clGetPlatformIDs(0, nullptr, &count);
    if (status != CL_SUCCESS) return status;
    if (!count) return CL_PLATFORM_NOT_FOUND_KHR;
    platforms.resize(count);
    return host_clGetPlatformIDs(count, platforms.data(), nullptr);
}

bool hasPlatform(const std::vector<cl_platform_id> &platforms, cl_platform_id platform) {
    return std::find(platforms.begin(), platforms.end(), platform) != platforms.end();
}

cl_int host_clGetPlatformInfo(cl_platform_id platform, cl_platform_info property, size_t size,
                             void *value, size_t *actual) {
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) return CL_INVALID_PLATFORM;
        if (status != CL_SUCCESS) return status;
        if (!hasPlatform(platforms, platform)) return CL_INVALID_PLATFORM;
        return loader().platformInfo(platform, property, size, value, actual);
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}

cl_int host_clGetDeviceIDs(cl_platform_id platform, cl_device_type type, cl_uint count,
                          cl_device_id *devices, cl_uint *total) {
    if ((devices && !count) || (!devices && !total)) return CL_INVALID_VALUE;
    constexpr cl_device_type bits = CL_DEVICE_TYPE_DEFAULT | CL_DEVICE_TYPE_CPU | CL_DEVICE_TYPE_GPU |
                                   CL_DEVICE_TYPE_ACCELERATOR | CL_DEVICE_TYPE_CUSTOM;
    if (!type || (type != CL_DEVICE_TYPE_ALL && (type & ~bits))) return CL_INVALID_DEVICE_TYPE;
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) {
            if (platform) return CL_INVALID_PLATFORM;
            if (total) *total = 0;
            return CL_DEVICE_NOT_FOUND;
        }
        if (status != CL_SUCCESS) return status;
        const auto &icd = loader();
        if (platform) {
            if (!hasPlatform(platforms, platform)) return CL_INVALID_PLATFORM;
            const auto result = icd.deviceIDs(platform, type, count, devices, total);
            if (result == CL_DEVICE_NOT_FOUND && total) *total = 0;
            return result;
        }
        // NULL is implementation-defined. Choose the first real platform
        // supplying the requested type, without merging incompatible handles.
        for (cl_platform_id candidate : platforms) {
            const auto result = icd.deviceIDs(candidate, type, count, devices, total);
            if (result != CL_DEVICE_NOT_FOUND) return result;
        }
        if (total) *total = 0;
        return CL_DEVICE_NOT_FOUND;
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}

cl_int host_clGetDeviceInfo(cl_device_id device, cl_device_info property, size_t size,
                           void *value, size_t *actual) {
    if (!device) return CL_INVALID_DEVICE;
    try {
        std::vector<cl_platform_id> platforms;
        const auto status = readPlatforms(platforms);
        if (status == CL_PLATFORM_NOT_FOUND_KHR) return CL_INVALID_DEVICE;
        if (status != CL_SUCCESS) return status;
        const auto &icd = loader();
        for (cl_platform_id platform : platforms) {
            cl_uint count = 0;
            auto result = icd.deviceIDs(platform, CL_DEVICE_TYPE_ALL, 0, nullptr, &count);
            if (result == CL_DEVICE_NOT_FOUND || (result == CL_SUCCESS && !count)) continue;
            if (result != CL_SUCCESS) return result;
            std::vector<cl_device_id> devices(count);
            result = icd.deviceIDs(platform, CL_DEVICE_TYPE_ALL, count, devices.data(), nullptr);
            if (result != CL_SUCCESS) return result;
            if (std::find(devices.begin(), devices.end(), device) != devices.end())
                return icd.deviceInfo(device, property, size, value, actual);
        }
        return CL_INVALID_DEVICE;
    } catch (const std::bad_alloc &) {
        return CL_OUT_OF_HOST_MEMORY;
    }
}

cl_context host_clCreateContext(const cl_context_properties *props, cl_uint n, const cl_device_id *devs,
                                void (*cb)(const char *, const void *, size_t, void *), void *user, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clCreateContext)>("clCreateContext");
    if (fn) return fn(props, n, devs, cb, user, err);
    if (err) *err = CL_INVALID_PLATFORM;
    return nullptr;
}
cl_int host_clReleaseContext(cl_context c) {
    static const auto fn = resolve_icd<decltype(&::clReleaseContext)>("clReleaseContext");
    return fn ? fn(c) : CL_INVALID_CONTEXT;
}
cl_command_queue host_clCreateCommandQueue(cl_context c, cl_device_id d, cl_command_queue_properties p, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clCreateCommandQueue)>("clCreateCommandQueue");
    if (fn) return fn(c, d, p, err);
    if (err) *err = CL_INVALID_CONTEXT;
    return nullptr;
}
cl_int host_clReleaseCommandQueue(cl_command_queue q) {
    static const auto fn = resolve_icd<decltype(&::clReleaseCommandQueue)>("clReleaseCommandQueue");
    return fn ? fn(q) : CL_INVALID_COMMAND_QUEUE;
}
cl_mem host_clCreateBuffer(cl_context c, cl_mem_flags f, size_t sz, void *ptr, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clCreateBuffer)>("clCreateBuffer");
    if (fn) return fn(c, f, sz, ptr, err);
    if (err) *err = CL_INVALID_CONTEXT;
    return nullptr;
}
cl_int host_clReleaseMemObject(cl_mem m) {
    static const auto fn = resolve_icd<decltype(&::clReleaseMemObject)>("clReleaseMemObject");
    return fn ? fn(m) : CL_INVALID_MEM_OBJECT;
}
cl_program host_clCreateProgramWithSource(cl_context c, cl_uint n, const char **s, const size_t *l, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clCreateProgramWithSource)>("clCreateProgramWithSource");
    if (fn) return fn(c, n, s, l, err);
    if (err) *err = CL_INVALID_CONTEXT;
    return nullptr;
}
cl_int host_clBuildProgram(cl_program p, cl_uint n, const cl_device_id *d, const char *o,
                           void (*cb)(cl_program, void *), void *u) {
    static const auto fn = resolve_icd<decltype(&::clBuildProgram)>("clBuildProgram");
    return fn ? fn(p, n, d, o, cb, u) : CL_INVALID_PROGRAM;
}
cl_int host_clGetProgramBuildInfo(cl_program p, cl_device_id d, cl_program_build_info k, size_t sz, void *v, size_t *ret) {
    static const auto fn = resolve_icd<decltype(&::clGetProgramBuildInfo)>("clGetProgramBuildInfo");
    return fn ? fn(p, d, k, sz, v, ret) : CL_INVALID_PROGRAM;
}
cl_int host_clReleaseProgram(cl_program p) {
    static const auto fn = resolve_icd<decltype(&::clReleaseProgram)>("clReleaseProgram");
    return fn ? fn(p) : CL_INVALID_PROGRAM;
}
cl_kernel host_clCreateKernel(cl_program p, const char *name, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clCreateKernel)>("clCreateKernel");
    if (fn) return fn(p, name, err);
    if (err) *err = CL_INVALID_PROGRAM;
    return nullptr;
}
cl_int host_clSetKernelArg(cl_kernel k, cl_uint idx, size_t sz, const void *v) {
    static const auto fn = resolve_icd<decltype(&::clSetKernelArg)>("clSetKernelArg");
    return fn ? fn(k, idx, sz, v) : CL_INVALID_KERNEL;
}
cl_int host_clGetKernelWorkGroupInfo(cl_kernel k, cl_device_id d, cl_kernel_work_group_info p, size_t sz, void *v, size_t *ret) {
    static const auto fn = resolve_icd<decltype(&::clGetKernelWorkGroupInfo)>("clGetKernelWorkGroupInfo");
    return fn ? fn(k, d, p, sz, v, ret) : CL_INVALID_KERNEL;
}
cl_int host_clReleaseKernel(cl_kernel k) {
    static const auto fn = resolve_icd<decltype(&::clReleaseKernel)>("clReleaseKernel");
    return fn ? fn(k) : CL_INVALID_KERNEL;
}
cl_int host_clGetSupportedImageFormats(cl_context c, cl_mem_flags f, cl_mem_object_type t, cl_uint n, cl_image_format *fmt, cl_uint *ret) {
    static const auto fn = resolve_icd<decltype(&::clGetSupportedImageFormats)>("clGetSupportedImageFormats");
    return fn ? fn(c, f, t, n, fmt, ret) : CL_INVALID_CONTEXT;
}
cl_int host_clEnqueueReadBuffer(cl_command_queue q, cl_mem b, cl_bool blk, size_t off, size_t sz, void *p, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueReadBuffer)>("clEnqueueReadBuffer");
    return fn ? fn(q, b, blk, off, sz, p, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
cl_int host_clEnqueueWriteBuffer(cl_command_queue q, cl_mem b, cl_bool blk, size_t off, size_t sz, const void *p, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueWriteBuffer)>("clEnqueueWriteBuffer");
    return fn ? fn(q, b, blk, off, sz, p, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
void *host_clEnqueueMapBuffer(cl_command_queue q, cl_mem b, cl_bool blk, cl_map_flags f, size_t off, size_t sz, cl_uint nw, const cl_event *w, cl_event *e, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueMapBuffer)>("clEnqueueMapBuffer");
    if (fn) return fn(q, b, blk, f, off, sz, nw, w, e, err);
    if (err) *err = CL_INVALID_COMMAND_QUEUE;
    return nullptr;
}
cl_int host_clEnqueueReadImage(cl_command_queue q, cl_mem i, cl_bool blk, const size_t *orig, const size_t *reg, size_t rp, size_t sp, void *p, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueReadImage)>("clEnqueueReadImage");
    return fn ? fn(q, i, blk, orig, reg, rp, sp, p, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
cl_int host_clEnqueueWriteImage(cl_command_queue q, cl_mem i, cl_bool blk, const size_t *orig, const size_t *reg, size_t rp, size_t sp, const void *p, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueWriteImage)>("clEnqueueWriteImage");
    return fn ? fn(q, i, blk, orig, reg, rp, sp, p, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
void *host_clEnqueueMapImage(cl_command_queue q, cl_mem i, cl_bool blk, cl_map_flags f, const size_t *orig, const size_t *reg, size_t *rp, size_t *sp, cl_uint nw, const cl_event *w, cl_event *e, cl_int *err) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueMapImage)>("clEnqueueMapImage");
    if (fn) return fn(q, i, blk, f, orig, reg, rp, sp, nw, w, e, err);
    if (err) *err = CL_INVALID_COMMAND_QUEUE;
    return nullptr;
}
cl_int host_clEnqueueUnmapMemObject(cl_command_queue q, cl_mem m, void *p, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueUnmapMemObject)>("clEnqueueUnmapMemObject");
    return fn ? fn(q, m, p, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
cl_int host_clEnqueueNDRangeKernel(cl_command_queue q, cl_kernel k, cl_uint dim, const size_t *off, const size_t *g, const size_t *l, cl_uint nw, const cl_event *w, cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clEnqueueNDRangeKernel)>("clEnqueueNDRangeKernel");
    return fn ? fn(q, k, dim, off, g, l, nw, w, e) : CL_INVALID_COMMAND_QUEUE;
}
cl_int host_clFinish(cl_command_queue q) {
    static const auto fn = resolve_icd<decltype(&::clFinish)>("clFinish");
    return fn ? fn(q) : CL_INVALID_COMMAND_QUEUE;
}
cl_int host_clWaitForEvents(cl_uint n, const cl_event *e) {
    static const auto fn = resolve_icd<decltype(&::clWaitForEvents)>("clWaitForEvents");
    return fn ? fn(n, e) : CL_INVALID_EVENT;
}
cl_int host_clReleaseEvent(cl_event e) {
    static const auto fn = resolve_icd<decltype(&::clReleaseEvent)>("clReleaseEvent");
    return fn ? fn(e) : CL_INVALID_EVENT;
}
} // namespace

uintptr_t opencl_symbol(const std::string &name) {
#define MINE_OPENCL_EXPORT(symbol) \
    if (name == "_mine_host_opencl_" #symbol) return reinterpret_cast<uintptr_t>(&host_##symbol);
#include "../../sdk/include/mine/opencl_exports.inc"
#undef MINE_OPENCL_EXPORT
    return 0;
}
} // namespace mine
