// SPDX-License-Identifier: MIT
void translatedWideFormat(Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        const auto format = wideString(cpu, s.x[2]);
        std::vector<WideArg> arguments;
        if (!wideFormatArguments(format, arguments)) {
            setError(cpu, EINVAL);
            s.x[0] = UINT64_MAX;
            return;
        }
        const auto capacity = s.x[1];
        if (capacity > PTRDIFF_MAX / sizeof(wchar_t)) {
            setError(cpu, EOVERFLOW);
            s.x[0] = UINT64_MAX;
            return;
        }
        auto *output = capacity ? static_cast<wchar_t *>(cpu.writable(s.x[0], capacity * sizeof(wchar_t))) : nullptr;
        struct alignas(16) WidePair { uint64_t words[2]; };
        std::vector<WidePair> native(arguments.size());
        auto *overflow = reinterpret_cast<char *>(native.data());
        size_t offset = 0;
        if (!arguments.empty()) cpu.readable(s.x[3], arguments.size() * sizeof(uint64_t));
        for (size_t index = 0; index < arguments.size(); ++index) {
            const auto argument = arguments[index];
            uint64_t value;
            cpu.read(s.x[3] + index * sizeof(value), &value, sizeof(value));
            switch (argument) {
            case WideArg::NarrowString:
                if (value) cpu.cString(value);
                break;
            case WideArg::WideString:
                if (value) wideString(cpu, value);
                break;
            case WideArg::CountByte: cpu.writable(value, 1); break;
            case WideArg::CountShort: cpu.writable(value, 2); break;
            case WideArg::CountInt: cpu.writable(value, 4); break;
            case WideArg::CountLong: cpu.writable(value, 8); break;
            default: break;
            }
            if (argument == WideArg::LongDouble) {
                static_assert(alignof(long double) == 16 && sizeof(long double) == 16);
                const long double widened = std::bit_cast<double>(value);
                offset = (offset + 15) & ~size_t{15};
                std::memcpy(overflow + offset, &widened, sizeof(widened));
                offset += sizeof(widened);
            } else {
                std::memcpy(overflow + offset, &value, sizeof(value));
                offset += sizeof(value);
            }
        }
        using Print = int (*)(wchar_t *, size_t, const wchar_t *, unsigned, unsigned, void *, void *, void *);
        static const auto print = reinterpret_cast<Print>(format_symbol("_mine_host_vswprintf"));
        s.x[0] = withDarwinErrno(cpu, [&] {
            // All SysV GP and FP registers are exhausted, so glibc consumes
            // the aligned overflow area built above.
            return print(output, capacity, format.data(), 48, 304, overflow, nullptr,
                         reinterpret_cast<void *>(s.x[4]));
        });
    });
}
