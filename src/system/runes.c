/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <locale.h>
#include <wchar.h>
extern locale_t mine_host_current_locale(void);
extern unsigned mine_host_classify(int, int, locale_t);
extern int mine_host_case(int, int, int, locale_t);
extern int mine_host_wcwidth(wchar_t, locale_t);
int wcwidth(wchar_t c) {
    return mine_host_wcwidth(c, mine_host_current_locale());
}

_RuneLocale _DefaultRuneLocale = {.__magic = "RuneMagA", .__encoding = "NONE"};
_RuneLocale *_CurrentRuneLocale = &_DefaultRuneLocale;
__attribute__((visibility("hidden"))) void mine_initialize_runes(void) {
    for (int c = 0; c < 256; ++c) {
        _DefaultRuneLocale.__runetype[c] = mine_host_classify(c, 0, LC_C_LOCALE);
        _DefaultRuneLocale.__maplower[c] = mine_host_case(c, 0, 0, LC_C_LOCALE);
        _DefaultRuneLocale.__mapupper[c] = mine_host_case(c, 0, 1, LC_C_LOCALE);
    }
}

int __tolower(int rune) {
    return mine_host_case(rune, 1, 0, mine_host_current_locale());
}
int __toupper(int rune) {
    return mine_host_case(rune, 1, 1, mine_host_current_locale());
}

// Darwin rune masks share the current locale classifier used for wide runes.
// Keep the bit result; callers test and combine individual class bits.
int __maskrune_l(int rune, unsigned long mask, locale_t locale) {
    return (int)((unsigned long)mine_host_classify(rune, 1, locale) & mask);
}
int __maskrune(int rune, unsigned long mask) {
    return __maskrune_l(rune, mask, mine_host_current_locale());
}
