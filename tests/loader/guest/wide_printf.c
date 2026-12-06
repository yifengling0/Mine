/* SPDX-License-Identifier: MIT */
#include <locale.h>
#include <stdio.h>
#include <wchar.h>

static int print_wide(const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    const int result = vwprintf(format, args);
    va_end(args);
    return result;
}

int main(void) {
    if (!setlocale(LC_ALL, "C.UTF-8")) return 1;
    FILE *file = tmpfile();
    int count = -1;
    if (!file || fwprintf(file, L"%ls %0300d %.2Lf%n", L"\u4e2d", 7, 3.5L, &count) != 307 ||
        count != 307 || fwide(file, 0) <= 0)
        return 2;
    rewind(file);
    if (fgetwc(file) != L'\u4e2d' || fgetwc(file) != L' ') return 3;
    for (int i = 0; i < 299; ++i)
        if (fgetwc(file) != L'0') return 4;
    if (fgetwc(file) != L'7') return 5;
    wchar_t tail[12];
    if (!fgetws(tail, 12, file) || wcscmp(tail, L" 3.50") || fclose(file)) return 6;
    file = tmpfile();
    if (!file || fputc('x', file) != 'x' || fwprintf(file, L"no") >= 0 || fclose(file)) return 7;
    if (wprintf(L"%ls ", L"\u4e2d") != 2 || print_wide(L"%d\n", 7) != 2) return 8;
    return 0;
}
