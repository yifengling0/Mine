/* SPDX-License-Identifier: MIT -- opaque locale handles, guest ABI varargs. */
#include <errno.h>
#include <ctype.h>
#include <fnmatch.h>
#include <locale.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xlocale.h>
#define mine_host_current_locale mine_host_arm64_current_locale
#define mine_host_classify mine_host_arm64_classify
#define mine_host_case mine_host_arm64_case
#include "../system/wide_ctype.inc"
#undef mine_host_current_locale
#undef mine_host_classify
#undef mine_host_case
extern locale_t mine_host_arm64_newlocale(int,const char *,locale_t);
extern locale_t mine_host_arm64_duplocale(locale_t);
extern int mine_host_arm64_freelocale(locale_t);
extern locale_t mine_host_arm64_uselocale(locale_t);
extern uint64_t mine_host_arm64_strtod_l(const char *,char **,locale_t);
extern uint32_t mine_host_arm64_strtof_l(const char *,char **,locale_t);
extern uint64_t mine_host_arm64_locale_integer(const char *,char **,int,locale_t,int);
extern unsigned mine_host_arm64_classify(int,int,locale_t);
extern int mine_host_arm64_case(int,int,int,locale_t);
extern size_t mine_host_arm64_strxfrm(char *,const char *,size_t,locale_t);
extern int mine_host_arm64_wcscoll(const wchar_t *, const wchar_t *, locale_t);
extern size_t mine_host_arm64_wcsxfrm(wchar_t *, const wchar_t *, size_t, locale_t);
extern int mine_host_arm64_locale_printf_check(locale_t);
extern char *mine_host_arm64_setlocale(int, const char *);
extern int mine_host_arm64_mb_cur_max(locale_t);
extern int mine_host_arm64_fnmatch(const char *, const char *, int);
int fnmatch(const char *pattern, const char *text, int flags) {
    return mine_host_arm64_fnmatch(pattern, text, flags);
}
const locale_t _c_locale=(locale_t)1;
int wcscoll_l(const wchar_t *left, const wchar_t *right, locale_t locale) {
    return mine_host_arm64_wcscoll(left, right, locale);
}
int wcscoll(const wchar_t *left, const wchar_t *right) {
    return wcscoll_l(left, right, mine_host_arm64_current_locale());
}
size_t wcsxfrm_l(wchar_t *output, const wchar_t *input, size_t capacity, locale_t locale) {
    return mine_host_arm64_wcsxfrm(output, input, capacity, locale);
}
size_t wcsxfrm(wchar_t *output, const wchar_t *input, size_t capacity) {
    return wcsxfrm_l(output, input, capacity, mine_host_arm64_current_locale());
}
// The legacy Darwin data export follows the process locale. Extended locale
// queries continue to use the current thread's locale through locale_queries.c.
int __mb_cur_max=1;
char *setlocale(int category,const char *name) {
    char *result=mine_host_arm64_setlocale(category,name);
    if(result && name && (category==LC_ALL || category==LC_CTYPE))
        __mb_cur_max=mine_host_arm64_mb_cur_max(LC_GLOBAL_LOCALE);
    return result;
}
locale_t newlocale(int mask,const char *name,locale_t base){return mine_host_arm64_newlocale(mask,name,base);}
locale_t duplocale(locale_t locale){return mine_host_arm64_duplocale(locale);}
int freelocale(locale_t locale){return mine_host_arm64_freelocale(locale);}
locale_t uselocale(locale_t locale){return mine_host_arm64_uselocale(locale);}
double strtod_l(const char *text,char **end,locale_t locale){
    uint64_t bits=mine_host_arm64_strtod_l(text,end,locale);double value;memcpy(&value,&bits,sizeof(value));return value;
}
float strtof_l(const char *text,char **end,locale_t locale) {
    return __builtin_bit_cast(float,mine_host_arm64_strtof_l(text,end,locale));
}
long double strtold_l(const char *text,char **end,locale_t locale) { return strtod_l(text,end,locale); }
long strtol_l(const char *text,char **end,int base,locale_t locale) {
    return (long)mine_host_arm64_locale_integer(text,end,base,locale,1);
}
unsigned long strtoul_l(const char *text,char **end,int base,locale_t locale) {
    return mine_host_arm64_locale_integer(text,end,base,locale,0);
}
long long strtoll_l(const char *text,char **end,int base,locale_t locale) { return strtol_l(text,end,base,locale); }
unsigned long long strtoull_l(const char *text,char **end,int base,locale_t locale) { return strtoul_l(text,end,base,locale); }
int isdigit_l(int c,locale_t locale) { return mine_host_arm64_classify(c,0,locale)&_CTYPE_D; }
int isxdigit_l(int c,locale_t locale) { return mine_host_arm64_classify(c,0,locale)&_CTYPE_X; }
int toupper_l(int c,locale_t locale) { return mine_host_arm64_case(c,0,1,locale); }
int tolower_l(int c,locale_t locale) { return mine_host_arm64_case(c,0,0,locale); }
size_t strxfrm_l(char *out,const char *text,size_t count,locale_t locale) {
    return mine_host_arm64_strxfrm(out,text,count,locale);
}
static const char *digits(const char *p){while(*p>='0'&&*p<='9')++p;return p;}
static const char *position(const char *p){const char *end=digits(p);return *end=='$'?end+1:p;}
static int supported_format(const char *format){
    if(!format){errno=EINVAL;return 0;}
    const char *p=format;
    while(*p){
        if(*p++!='%')continue;
        if(*p=='%'){++p;continue;}
        p=position(p);
        while(*p&&strchr("-+ #0'I",*p)){if(*p=='\''||*p=='I'){errno=ENOTSUP;return 0;}++p;}
        if(*p=='*')p=position(p+1);else p=digits(p);
        if(*p=='.'){++p;if(*p=='*')p=position(p+1);else p=digits(p);}
        int wide=0;
        if(*p=='l'){wide=1;++p;if(*p=='l'){wide=0;++p;}}
        else if(*p&&strchr("hjztLq",*p)){char previous=*p++;if(previous=='h'&&*p=='h')++p;}
        if((wide&&(*p=='s'||*p=='c'))||*p=='m'||*p=='S'||*p=='C'){errno=ENOTSUP;return 0;}
        if(*p)++p;
    }
    return 1;
}
int vsnprintf_l(char *out,size_t size,locale_t locale,const char *format,va_list args){
    if(mine_host_arm64_locale_printf_check(locale)<0||!supported_format(format))return -1;
    return vsnprintf(out,size,format,args);
}
int snprintf_l(char *out,size_t size,locale_t locale,const char *format,...){
    va_list args;va_start(args,format);int count=vsnprintf_l(out,size,locale,format,args);va_end(args);return count;
}
int vasprintf_l(char **out,locale_t locale,const char *format,va_list args) {
    if (mine_host_arm64_locale_printf_check(locale)<0 || !supported_format(format)) {
        *out=NULL;
        return -1;
    }
    return vasprintf(out,format,args);
}
int asprintf_l(char **out,locale_t locale,const char *format,...) {
    va_list args;va_start(args,format);
    int count=vasprintf_l(out,locale,format,args);
    va_end(args);return count;
}
int vsscanf_l(const char *text,locale_t locale,const char *format,va_list args) {
    if (mine_host_arm64_locale_printf_check(locale)<0) return EOF;
    return vsscanf(text,format,args);
}
int sscanf_l(const char *text,locale_t locale,const char *format,...) {
    va_list args;va_start(args,format);
    int count=vsscanf_l(text,locale,format,args);
    va_end(args);return count;
}
