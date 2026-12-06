/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdio.h>

extern int32_t PMCreatePrintSettings(void **);
extern int32_t PMCopyPrintSettings(void *, void *);
extern int32_t PMGetPageRange(void *, uint32_t *, uint32_t *);
extern int32_t PMSetPageRange(void *, uint32_t, uint32_t);
extern int32_t PMGetFirstPage(void *, uint32_t *);
extern int32_t PMGetLastPage(void *, uint32_t *);
extern int32_t PMSetFirstPage(void *, uint32_t, Boolean);
extern int32_t PMSetLastPage(void *, uint32_t, Boolean);
extern int32_t PMCreatePageFormat(void **);
extern int32_t PMGetPageFormatPaper(void *, void **);
extern int32_t PMPaperGetPPDPaperName(void *, CFStringRef *);
extern int32_t PMPaperCreateCustom(void *, CFStringRef, CFStringRef, double, double, const void *, void **);
extern int32_t PMRelease(void *);

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "Print Manager line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

int main(void) {
    @autoreleasepool {
        void *settings = NULL, *copy = NULL;
        uint32_t minimum, maximum, first, last;
        CHECK(PMCreatePrintSettings(&settings) == 0);
        CHECK(PMGetPageRange(settings, &minimum, &maximum) == 0 && minimum == 1 && maximum == UINT32_MAX);
        CHECK(PMSetPageRange(settings, 3, 10) == 0);
        CHECK(PMGetFirstPage(settings, &first) == 0 && first == 3);
        CHECK(PMGetLastPage(settings, &last) == 0 && last == 10);
        CHECK(PMSetFirstPage(settings, 4, false) == 0);
        CHECK(PMSetLastPage(settings, 8, false) == 0);
        CHECK(PMSetPageRange(settings, 10, 3) != 0);
        CHECK(PMCreatePrintSettings(&copy) == 0 && PMCopyPrintSettings(settings, copy) == 0);
        CHECK(PMCopyPrintSettings(copy, copy) == 0);
        CHECK(PMGetPageRange(copy, &minimum, &maximum) == 0 && minimum == 3 && maximum == 10);
        CHECK(PMGetFirstPage(copy, &first) == 0 && first == 4);
        CHECK(PMGetLastPage(copy, &last) == 0 && last == 8);
        CHECK(PMRelease(settings) == 0 && PMRelease(copy) == 0);

        void *format = NULL, *paper = NULL, *custom = NULL;
        CFStringRef name = NULL;
        CHECK(PMCreatePageFormat(&format) == 0 && PMGetPageFormatPaper(format, &paper) == 0);
        CHECK(PMPaperGetPPDPaperName(paper, &name) == 0 && [(NSString *)name isEqualToString:@"Letter"]);
        CHECK(PMPaperCreateCustom(NULL, CFSTR("custom"), CFSTR("Custom"), 122, 144, NULL, &custom) == 0);
        CHECK(PMPaperGetPPDPaperName(custom, &name) == 0 && name == NULL);
        CHECK(PMRelease(custom) == 0 && PMRelease(format) == 0);
        puts("Print Manager page ranges and PPD paper names passed");
    }
    return 0;
}
