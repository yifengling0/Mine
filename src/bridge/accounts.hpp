// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
struct mine_passwd;
struct group;
namespace mine {
int guest_getpasswd_r(uint32_t, const char *, mine_passwd *, char *, size_t, int *);
mine_passwd *guest_copy_next_passwd();
void guest_setpwent();
void guest_endpwent();
int guest_getgroup_r(uint32_t, const char *, group *, char *, size_t, group **);
int guest_getgrent_r(group *, char *, size_t, group **);
void guest_setgrent();
void guest_endgrent();
}
