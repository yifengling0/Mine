// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <locale.h>
#include <memory>
#include <string>
namespace mine {
enum class LocaleEncoding { bytes, utf8, native };
void *current_locale_token();
char *guest_setlocale(int, const char *);
void *guest_newlocale(int, const char *, void *);
void *guest_duplocale(void *);
int guest_freelocale(void *);
void *guest_uselocale(void *);
double guest_strtod_l(const char *,char **,void *);
int copy_guest_locale_conventions(void *locale, void *output);
// The current guest LLVM formatter supports a dot radix. Unsupported locale
// profiles fail ENOTSUP; locale lifetime/selection still use the common backend.
int guest_locale_printf_check(void *);
// Host thread locale is restored before returning to guest code. An explicit
// handle owner keeps all native locale data alive for the duration of a call.
class LocaleScope {
    std::shared_ptr<void> owner;
    locale_t previous = nullptr;

  public:
    explicit LocaleScope(void *token);
    ~LocaleScope();
    explicit operator bool() const {
        return previous != nullptr;
    }
    LocaleEncoding encoding() const;
    const char *category_name(unsigned category) const;
    void *conversion_state(unsigned slot) const;
    LocaleScope(const LocaleScope &) = delete;
    LocaleScope &operator=(const LocaleScope &) = delete;
};
uintptr_t locale_symbol(const std::string &);
uintptr_t character_symbol(const std::string &);
uintptr_t multibyte_symbol(const std::string &);
} // namespace mine
