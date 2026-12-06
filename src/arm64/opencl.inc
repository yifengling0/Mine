// SPDX-License-Identifier: MIT -- ARM64 OpenCL host ICD bridge.
{"_mine_host_opencl_clGetPlatformIDs", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1001, [&] {
        using Fn = int32_t (*)(uint32_t, uint64_t *, uint32_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetPlatformIDs"));
        if (!call) { s.x[0] = uint64_t(int64_t(-1001)); return; }
        const uint32_t numEntries = uint32_t(s.x[0]);
        auto *platforms = s.x[1] ? static_cast<uint64_t *>(cpu.writable(s.x[1], size_t(numEntries) * sizeof(uint64_t))) : nullptr;
        auto *numPlatforms = outputPointer<uint32_t>(cpu, s.x[2]);
        s.x[0] = uint64_t(int64_t(call(numEntries, platforms, numPlatforms)));
    });
}},
{"_mine_host_opencl_clGetPlatformInfo", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -30, [&] {
        using Fn = int32_t (*)(uint64_t, uint32_t, size_t, void *, size_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetPlatformInfo"));
        if (!call) { s.x[0] = uint64_t(int64_t(-32)); return; }
        const size_t valueSize = size_t(s.x[2]);
        void *value = (s.x[3] && valueSize) ? cpu.writable(s.x[3], valueSize) : nullptr;
        auto *retSize = outputPointer<size_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), valueSize, value, retSize)));
    });
}},
{"_mine_host_opencl_clGetDeviceIDs", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        using Fn = int32_t (*)(uint64_t, uint64_t, uint32_t, uint64_t *, uint32_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetDeviceIDs"));
        if (!call) { s.x[0] = uint64_t(int64_t(-1)); return; }
        const uint32_t numEntries = uint32_t(s.x[2]);
        auto *devices = s.x[3] ? static_cast<uint64_t *>(cpu.writable(s.x[3], size_t(numEntries) * sizeof(uint64_t))) : nullptr;
        auto *numDevices = outputPointer<uint32_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], s.x[1], numEntries, devices, numDevices)));
    });
}},
{"_mine_host_opencl_clGetDeviceInfo", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -30, [&] {
        using Fn = int32_t (*)(uint64_t, uint32_t, size_t, void *, size_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetDeviceInfo"));
        if (!call) { s.x[0] = uint64_t(int64_t(-33)); return; }
        const size_t valueSize = size_t(s.x[2]);
        void *value = (s.x[3] && valueSize) ? cpu.writable(s.x[3], valueSize) : nullptr;
        auto *retSize = outputPointer<size_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), valueSize, value, retSize)));
    });
}},
{"_mine_host_opencl_clCreateContext", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { if (auto *err = outputPointer<int32_t>(cpu, s.x[5])) *err = -32; s.x[0] = 0; });
}},
{"_mine_host_opencl_clCreateCommandQueue", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { if (auto *err = outputPointer<int32_t>(cpu, s.x[3])) *err = -34; s.x[0] = 0; });
}},
{"_mine_host_opencl_clCreateBuffer", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { if (auto *err = outputPointer<int32_t>(cpu, s.x[4])) *err = -34; s.x[0] = 0; });
}},
{"_mine_host_opencl_clCreateProgramWithSource", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { if (auto *err = outputPointer<int32_t>(cpu, s.x[4])) *err = -34; s.x[0] = 0; });
}},
{"_mine_host_opencl_clCreateKernel", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { if (auto *err = outputPointer<int32_t>(cpu, s.x[2])) *err = -44; s.x[0] = 0; });
}},
{"_mine_host_opencl_clEnqueueMapBuffer", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { s.x[0] = 0; });
}},
{"_mine_host_opencl_clEnqueueMapImage", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { s.x[0] = 0; });
}},
{"_mine_host_opencl_clBuildProgram", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-44)); }},
{"_mine_host_opencl_clEnqueueNDRangeKernel", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clEnqueueReadBuffer", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clEnqueueReadImage", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clEnqueueUnmapMemObject", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clEnqueueWriteBuffer", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clEnqueueWriteImage", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clFinish", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clGetKernelWorkGroupInfo", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-48)); }},
{"_mine_host_opencl_clGetProgramBuildInfo", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-44)); }},
{"_mine_host_opencl_clGetSupportedImageFormats", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-34)); }},
{"_mine_host_opencl_clReleaseCommandQueue", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-36)); }},
{"_mine_host_opencl_clReleaseContext", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-34)); }},
{"_mine_host_opencl_clReleaseEvent", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-58)); }},
{"_mine_host_opencl_clReleaseKernel", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-48)); }},
{"_mine_host_opencl_clReleaseMemObject", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-38)); }},
{"_mine_host_opencl_clReleaseProgram", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-44)); }},
{"_mine_host_opencl_clSetKernelArg", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-48)); }},
{"_mine_host_opencl_clWaitForEvents", [](Cpu &, State &s) { s.x[0] = uint64_t(int64_t(-58)); }},
