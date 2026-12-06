// SPDX-License-Identifier: MIT
#include "locale.hpp"
#include "process.hpp"
#include "../launcher/supervisor.hpp"
#include <array>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <fnmatch.h>
#include <langinfo.h>
#include <mutex>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace mine {
extern thread_local int guest_errno;
namespace {
struct Locale {
    locale_t native = nullptr;
    std::array<std::string, 6> names;
    struct alignas(8) State {
        unsigned char bytes[128] = {};
    } conversions[10];
    ~Locale() {
        if (native)
            ::freelocale(native);
    }
};
constexpr int categories[6] = {LC_COLLATE, LC_CTYPE, LC_MONETARY, LC_NUMERIC, LC_TIME, LC_MESSAGES};
constexpr int guest_masks[6] = {1, 2, 8, 16, 32, 4};
constexpr const char *environment_names[6] = {"LC_COLLATE", "LC_CTYPE", "LC_MONETARY",
                                              "LC_NUMERIC", "LC_TIME",  "LC_MESSAGES"};
void *const global_token = reinterpret_cast<void *>(-1);
void *const c_token = reinterpret_cast<void *>(1);
std::mutex locale_mutex;
std::mutex localeconv_mutex;
std::shared_ptr<Locale> make_c_locale() {
    auto value = std::make_shared<Locale>();
    value->native = ::newlocale(LC_ALL_MASK, "C", nullptr);
    if (!value->native)
        throw std::bad_alloc();
    value->names.fill("C");
    return value;
}
struct Locales {
    std::shared_ptr<Locale> c = make_c_locale(), global = c;
    std::unordered_map<void *, std::shared_ptr<Locale>> handles;
};
Locales &state() {
    static Locales value;
    return value;
}
thread_local void *thread_token = global_token;
thread_local std::shared_ptr<Locale> thread_owner;
std::shared_ptr<Locale> resolve_locked(void *token) {
    auto &locales = state();
    if (!token || token == c_token)
        return locales.c;
    if (token == global_token)
        return locales.global;
    if (token == thread_token && thread_owner)
        return thread_owner;
    auto found = locales.handles.find(token);
    return found == locales.handles.end() ? nullptr : found->second;
}
std::string environment_locale(int index) {
    for (auto name : {"LC_ALL", environment_names[index], "LANG"})
#if defined(__OHOS__)
        if (auto value = std::getenv(name); value && *value)
#else
        if (auto value = process_getenv(name); value && *value)
#endif
            return value;
    return "C";
}
std::shared_ptr<Locale> make_locale(int mask, const char *name,
                                    const std::shared_ptr<Locale> &base) {
    if ((mask & ~63) || !name || !base) {
        guest_errno = 22;
        return nullptr;
    }
    auto result = std::make_shared<Locale>();
    result->native = ::duplocale(base->native);
    if (!result->native) {
        guest_errno = darwin_errno(errno);
        return nullptr;
    }
    result->names = base->names;
    // Darwin's composite LC_ALL string orders the six categories with '/'.
    std::vector<std::string> composite;
    std::string input(name);
    size_t begin = 0;
    for (size_t end; (end = input.find('/', begin)) != std::string::npos;) {
        composite.push_back(input.substr(begin, end - begin));
        begin = end + 1;
    }
    if (!composite.empty()) {
        composite.push_back(input.substr(begin));
        if (mask != 63 || composite.size() != 6) {
            guest_errno = 22;
            return nullptr;
        }
    }
    for (int i = 0; i < 6; ++i) {
        if (!(mask & guest_masks[i]))
            continue;
        std::string selected = composite.empty() ? input : composite[i];
        if (selected.empty())
            selected = environment_locale(i);
        auto next = ::newlocale(1 << categories[i], selected.c_str(), result->native);
        if (!next) {
            guest_errno = darwin_errno(errno);
            return nullptr;
        }
        result->native = next;
        result->names[i] = selected == "POSIX" ? "C" : selected;
    }
    return result;
}
void *host_newlocale(int mask, const char *name, void *base_token) {
    try {
        std::lock_guard lock(locale_mutex);
        if (name && std::strchr(name, '/')) {
            guest_errno = 22;
            return nullptr;
        }
        mask &= 63;
        auto base = resolve_locked(mask == 63 ? c_token : base_token ? base_token : thread_token);
        auto locale = make_locale(mask, name ? name : "C", base);
        if (!locale)
            return nullptr;
        void *token = locale.get();
        state().handles.emplace(token, locale);
        // Darwin's newlocale duplicates its base and leaves the original valid.
        return token;
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
void *host_duplocale(void *token) {
    try {
        std::lock_guard lock(locale_mutex);
        auto locale = make_locale(0, "C", resolve_locked(token ? token : thread_token));
        if (!locale)
            return nullptr;
        void *result = locale.get();
        state().handles.emplace(result, std::move(locale));
        return result;
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
int host_freelocale(void *token) {
    std::lock_guard lock(locale_mutex);
    if (!token || token == c_token || token == global_token || !state().handles.erase(token)) {
        guest_errno = 22;
        return -1;
    }
    return 0;
}
char *host_langinfo(int item, void *token) {
    static char empty[] = "";
    static char ascii[] = "US-ASCII";
    static constexpr nl_item items[] = {
        CODESET, D_T_FMT, D_FMT, T_FMT, T_FMT_AMPM, AM_STR, PM_STR,
        DAY_1, DAY_2, DAY_3, DAY_4, DAY_5, DAY_6, DAY_7,
        ABDAY_1, ABDAY_2, ABDAY_3, ABDAY_4, ABDAY_5, ABDAY_6, ABDAY_7,
        MON_1, MON_2, MON_3, MON_4, MON_5, MON_6, MON_7, MON_8, MON_9, MON_10, MON_11, MON_12,
        ABMON_1, ABMON_2, ABMON_3, ABMON_4, ABMON_5, ABMON_6, ABMON_7, ABMON_8, ABMON_9,
        ABMON_10, ABMON_11, ABMON_12, ERA, ERA_D_FMT, ERA_D_T_FMT, ERA_T_FMT, ALT_DIGITS,
        RADIXCHAR, THOUSEP, YESEXPR, NOEXPR, YESSTR, NOSTR, CRNCYSTR
    };
    constexpr int monthDayOrder = 57;
    static_assert(std::size(items) == monthDayOrder);
    if (item < 0 || item > monthDayOrder)
        return empty;
    std::lock_guard lock(locale_mutex);
    auto locale = resolve_locked(token ? token : thread_token);
    if (!locale) {
        guest_errno = 22;
        return empty;
    }
    if (item == 0 && locale->names[1] == "C")
        return ascii;
    if (item == monthDayOrder) {
        std::string_view format = ::nl_langinfo_l(D_FMT, locale->native);
        auto month = format.find("%m"), day = format.find("%d");
        if (day == std::string_view::npos)
            day = format.find("%e");
        static char md[] = "md", dm[] = "dm";
        if (month == std::string_view::npos || day == std::string_view::npos)
            return empty;
        return month < day ? md : dm;
    }
    char *value = ::nl_langinfo_l(items[item], locale->native);
    if (!*value && item != 0 && locale != state().c)
        value = ::nl_langinfo_l(items[item], state().c->native);
    // Retain the native locale while returning its internal string, including
    // when another thread changes the process-global locale.
    thread_local std::shared_ptr<Locale> lastLocale;
    lastLocale = std::move(locale);
    return value;
}
void *host_uselocale(void *token) {
    auto old = thread_token;
    if (!token)
        return old;
    std::lock_guard lock(locale_mutex);
    auto locale = resolve_locked(token);
    if (!locale) {
        guest_errno = 22;
        return nullptr;
    }
    thread_owner = token == global_token ? nullptr : std::move(locale);
    thread_token = token;
    return old;
}
char *host_setlocale(int category, const char *name) {
    if (category < 0 || category > 6) {
        guest_errno = 22;
        return nullptr;
    }
    try {
        std::lock_guard lock(locale_mutex);
        auto &global = state().global;
        if (name) {
            auto updated = make_locale(category ? guest_masks[category - 1] : 63, name, global);
            if (!updated)
                return nullptr;
            global = std::move(updated);
        }
        thread_local std::string answer;
        answer = global->names[category ? category - 1 : 0];
        if (!category) {
            bool equal = true;
            for (auto &part : global->names)
                equal &= part == global->names[0];
            if (!equal)
                for (int i = 1; i < 6; ++i)
                    answer += "/" + global->names[i];
        }
        return answer.data();
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
const char *host_querylocale(int mask, void *token) {
    if (!(mask & 63)) {
        guest_errno = 22;
        return nullptr;
    }
    try {
        std::lock_guard lock(locale_mutex);
        auto locale = resolve_locked(token ? token : thread_token);
        if (!locale) {
            guest_errno = 22;
            return nullptr;
        }
        // querylocale selects the least significant requested mask bit.
        int bit = mask & -mask;
        thread_local std::string answer;
        for (int i = 0; i < 6; ++i)
            if (guest_masks[i] == bit) {
                answer = locale->names[i];
                break;
            }
        return answer.c_str();
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
struct DarwinLconv {
    char *decimal_point, *thousands_sep, *grouping, *int_curr_symbol, *currency_symbol;
    char *mon_decimal_point, *mon_thousands_sep, *mon_grouping, *positive_sign, *negative_sign;
    char int_frac_digits, frac_digits, p_cs_precedes, p_sep_by_space, n_cs_precedes, n_sep_by_space;
    char p_sign_posn, n_sign_posn, int_p_cs_precedes, int_n_cs_precedes;
    char int_p_sep_by_space, int_n_sep_by_space, int_p_sign_posn, int_n_sign_posn;
};
static_assert(sizeof(DarwinLconv) == 96);
DarwinLconv *host_localeconv(void *token) {
    try {
        LocaleScope selected(token);
        if (!selected)
            return nullptr;
        std::lock_guard lock(localeconv_mutex);
        auto *native = ::localeconv();
        thread_local std::array<std::string, 10> strings;
        thread_local DarwinLconv result;
        const char *values[] = {native->decimal_point,     native->thousands_sep,
                                native->grouping,          native->int_curr_symbol,
                                native->currency_symbol,   native->mon_decimal_point,
                                native->mon_thousands_sep, native->mon_grouping,
                                native->positive_sign,     native->negative_sign};
        for (size_t i = 0; i < strings.size(); ++i)
            strings[i] = values[i];
        result = {strings[0].data(),          strings[1].data(),         strings[2].data(),
                  strings[3].data(),          strings[4].data(),         strings[5].data(),
                  strings[6].data(),          strings[7].data(),         strings[8].data(),
                  strings[9].data(),          native->int_frac_digits,   native->frac_digits,
                  native->p_cs_precedes,      native->p_sep_by_space,    native->n_cs_precedes,
                  native->n_sep_by_space,     native->p_sign_posn,       native->n_sign_posn,
                  native->int_p_cs_precedes,  native->int_n_cs_precedes, native->int_p_sep_by_space,
                  native->int_n_sep_by_space, native->int_p_sign_posn,   native->int_n_sign_posn};
        return &result;
    } catch (const std::bad_alloc &) {
        guest_errno = 12;
        return nullptr;
    }
}
int host_mb_cur_max(void *token) {
    LocaleScope selected(token);
    if (!selected)
        return 0;
    switch (selected.encoding()) {
    case LocaleEncoding::bytes:
        return 1;
    case LocaleEncoding::utf8:
        return 4;
    case LocaleEncoding::native:
        return MB_CUR_MAX;
    }
    return 0;
}
int host_fnmatch(const char *pattern, const char *string, int flags) {
    if (!pattern || !string) return 1;
    int native_flags=0;
    if (flags&0x01) native_flags|=FNM_NOESCAPE;
    if (flags&0x02) native_flags|=FNM_PATHNAME;
    if (flags&0x04) native_flags|=FNM_PERIOD;
    if (flags&0x08) native_flags|=FNM_LEADING_DIR;
    if (flags&0x10) native_flags|=FNM_CASEFOLD;
    LocaleScope locale(current_locale_token());
    return locale && ::fnmatch(pattern,string,native_flags)==0 ? 0 : 1;
}
} // namespace
int copy_guest_locale_conventions(void *token, void *output) {
    if (!output) { guest_errno = EINVAL; return -1; }
    auto *conventions = host_localeconv(token);
    if (!conventions) return -1;
    // The native ARM64 guest supplies a Darwin lconv in its own TLS. The
    // referenced strings live in the host thread's locale snapshot.
    std::memcpy(output, conventions, sizeof(*conventions));
    return 0;
}
void *current_locale_token() {
    return thread_token;
}
char *guest_setlocale(int category, const char *name) { return host_setlocale(category, name); }
namespace {
struct PreserveNativeErrno {
    int saved = errno;
    ~PreserveNativeErrno() { errno = saved; }
};
} // namespace
void *guest_newlocale(int mask, const char *name, void *base) {
    PreserveNativeErrno saved;
    return host_newlocale(mask, name, base);
}
void *guest_duplocale(void *locale) {
    PreserveNativeErrno saved;
    return host_duplocale(locale);
}
int guest_freelocale(void *locale) {
    PreserveNativeErrno saved;
    return host_freelocale(locale);
}
void *guest_uselocale(void *locale) {
    PreserveNativeErrno saved;
    return host_uselocale(locale);
}
int guest_locale_printf_check(void *token) {
    PreserveNativeErrno saved;
    LocaleScope selected(token);
    if (!selected)
        return -1;
    const char *radix = ::nl_langinfo(RADIXCHAR);
    if (!radix || std::strcmp(radix, ".")) {
        guest_errno = 45;
        return -1;
    }
    return 0;
}
LocaleScope::LocaleScope(void *token) {
    std::lock_guard lock(locale_mutex);
    auto locale = resolve_locked(token);
    if (!locale) {
        guest_errno = 22;
        return;
    }
    previous = ::uselocale(locale->native);
    owner = std::move(locale);
}
LocaleScope::~LocaleScope() {
    if (previous)
        ::uselocale(previous);
}
LocaleEncoding LocaleScope::encoding() const {
    auto *locale = static_cast<Locale *>(owner.get());
    if (locale->names[1] == "C")
        return LocaleEncoding::bytes;
    return !std::strcmp(::nl_langinfo(CODESET), "UTF-8") ? LocaleEncoding::utf8
                                                         : LocaleEncoding::native;
}
const char *LocaleScope::category_name(unsigned category) const {
    return static_cast<Locale *>(owner.get())->names[category - 1].c_str();
}
void *LocaleScope::conversion_state(unsigned slot) const {
    return static_cast<Locale *>(owner.get())->conversions[slot].bytes;
}
uintptr_t locale_symbol(const std::string &name) {
#define LOCALE(symbol, function)                                                                   \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&function)
    LOCALE("newlocale", host_newlocale);
    LOCALE("duplocale", host_duplocale);
    LOCALE("freelocale", host_freelocale);
    LOCALE("uselocale", host_uselocale);
    LOCALE("setlocale", host_setlocale);
    LOCALE("querylocale", host_querylocale);
    LOCALE("localeconv", host_localeconv);
    LOCALE("langinfo", host_langinfo);
    LOCALE("mb_cur_max", host_mb_cur_max);
    LOCALE("fnmatch", host_fnmatch);
    LOCALE("current_locale", current_locale_token);
#undef LOCALE
    return 0;
}
} // namespace mine
