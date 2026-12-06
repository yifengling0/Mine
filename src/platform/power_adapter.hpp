// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/power_abi.h"
#include <climits>
#include <filesystem>
#include <fstream>
#include <string>

namespace mine {
inline int powerAdapterFromSysfs(mine_power_adapter *adapter) {
    if (!adapter) return -1;
    *adapter = {-1, -1};
    namespace fs = std::filesystem;
    try {
        std::error_code error;
        fs::directory_iterator entry("/sys/class/power_supply", error);
        if (error) return error == std::errc::no_such_file_or_directory ? 0 : -1;
        auto readPositive = [](const fs::path &path) {
            std::ifstream input(path);
            long long value;
            return input >> value && value > 0 ? value : -1LL;
        };
        bool attached = false;
        for (; entry != fs::directory_iterator(); entry.increment(error)) {
            const auto &path = entry->path();
            std::ifstream typeFile(path / "type"), scopeFile(path / "scope");
            std::string type, scope;
            std::getline(typeFile, type);
            std::getline(scopeFile, scope);
            if (error || scope == "Device" ||
                (type != "Mains" && type != "Wireless" && !type.starts_with("USB")) ||
                readPositive(path / "online") != 1) continue;
            attached = true;
            auto current = readPositive(path / "current_max");
            if (current < 0) current = readPositive(path / "input_current_limit");
            auto power = readPositive(path / "power_max");
            if (power < 0) power = readPositive(path / "input_power_limit");
            if (power < 0 && current > 0) {
                auto voltage = readPositive(path / "voltage_max");
                if (voltage > 0 && current <= LLONG_MAX / voltage)
                    power = current * voltage / 1000000;
            }
            int32_t watts = power > 0 && power / 1000000 <= INT_MAX ? int32_t(power / 1000000) : -1;
            int32_t milliamps = current > 0 && current / 1000 <= INT_MAX ? int32_t(current / 1000) : -1;
            if (watts > adapter->watts || (watts == adapter->watts && milliamps > adapter->milliamps))
                *adapter = {watts, milliamps};
        }
        return attached ? 1 : error ? -1 : 0;
    } catch (const std::exception &) {
        return -1;
    }
}
} // namespace mine
