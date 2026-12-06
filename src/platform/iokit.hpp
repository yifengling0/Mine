// SPDX-License-Identifier: MIT
#pragma once
#include "../../sdk/include/mine/iokit_abi.h"
#include <filesystem>
#include <vector>
namespace mine {
uintptr_t iokit_symbol(const std::string &symbol);
#if defined(__OHOS__)
void iokit_set_machine_id_path(std::filesystem::path path);
#endif
std::vector<struct mine_iokit_info> iokit_scan(const std::filesystem::path &sysfs);
int iokit_iterator(const std::vector<struct mine_iokit_info> &,const char *provider,const char *bsd_name,uint32_t *out,
                   const std::filesystem::path &sysfs = {}, const char *name = nullptr, const uint64_t *entry_id = nullptr);
bool display_registry_lookup(uint32_t display, mine_iokit_display_info &, std::filesystem::path &connector);
}
