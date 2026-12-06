/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
#include <mine/varargs_abi.h>
#include <stdio.h>
#include <xlocale.h>
#include <limits.h>
#include <errno.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>

_Static_assert(sizeof(FILE) == 152, "Darwin FILE size");
_Static_assert(offsetof(FILE, _file) == 18, "Darwin FILE descriptor offset");
_Static_assert(offsetof(FILE, _offset) == 144, "Darwin FILE seek offset");
_Static_assert(sizeof(va_list) == sizeof(struct mine_va_list), "Darwin x86_64 va_list");
extern locale_t mine_host_current_locale(void);
extern int mine_host_vsnprintf(char *, size_t, const char *, unsigned, unsigned, void *, void *,
                               locale_t);
extern int mine_host_vformat(char **, const char *, unsigned, unsigned, void *, void *, locale_t);
extern int mine_host_vsprintf(char *, const char *, unsigned, unsigned, void *, void *, locale_t);
extern int mine_host_vsscanf(const char *, const char *, unsigned, unsigned, void *, void *,
                             locale_t);
extern int mine_host_vfscanf(FILE *,const char *,unsigned,unsigned,void *,void *,locale_t);
extern int mine_host_vswprintf(wchar_t *, size_t, const wchar_t *, unsigned, unsigned, void *,
                               void *, locale_t);

int vsnprintf_l(char *out, size_t size, locale_t locale, const char *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    int result = mine_host_vsnprintf(out, size, format, layout.gp_offset, layout.fp_offset,
                                     layout.overflow_arg_area, layout.reg_save_area, locale);
    if (result < 0) {
        errno = -result;
        return -1;
    }
    return result;
}
int vsnprintf(char *out, size_t size, const char *format, va_list args) {
    return vsnprintf_l(out, size, mine_host_current_locale(), format, args);
}
int snprintf_l(char *out, size_t size, locale_t locale, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vsnprintf_l(out, size, locale, format, args);
    va_end(args);
    return result;
}
int snprintf(char *out, size_t size, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vsnprintf(out, size, format, args);
    va_end(args);
    return result;
}
int vfprintf_l(FILE *file, locale_t locale, const char *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    char *text = NULL;
    int length = mine_host_vformat(&text, format, layout.gp_offset, layout.fp_offset,
                                   layout.overflow_arg_area, layout.reg_save_area,
                                   locale);
    if (length < 0) {
        errno = -length;
        return -1;
    }
    size_t written = fwrite(text, 1, (size_t)length, file);
    free(text);
    return written == (size_t)length ? length : -1;
}
int vfprintf(FILE *file, const char *format, va_list args) {
    return vfprintf_l(file, mine_host_current_locale(), format, args);
}
int fprintf_l(FILE *file, locale_t locale, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vfprintf_l(file, locale, format, args);
    va_end(args);
    return result;
}
int fprintf(FILE *file, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vfprintf(file, format, args);
    va_end(args);
    return result;
}
int vprintf(const char *format, va_list args) {
    return vfprintf(stdout, format, args);
}
int printf(const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vprintf(format, args);
    va_end(args);
    return result;
}
void __assert_rtn(const char *function, const char *file, int line, const char *expression) {
    fprintf(stderr, "Assertion failed: (%s), function %s, file %s, line %d.\n", expression,
            function ? function : "?", file, line);
    abort();
}
int vsprintf(char *out, const char *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    int result = mine_host_vsprintf(out, format, layout.gp_offset, layout.fp_offset,
                                    layout.overflow_arg_area, layout.reg_save_area,
                                    mine_host_current_locale());
    if (result < 0) {
        errno = -result;
        return -1;
    }
    return result;
}
int sprintf(char *out, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vsprintf(out, format, args);
    va_end(args);
    return result;
}
int vasprintf_l(char **out, locale_t locale, const char *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    int result = mine_host_vformat(out, format, layout.gp_offset, layout.fp_offset,
                                   layout.overflow_arg_area, layout.reg_save_area, locale);
    if (result < 0) {
        errno = -result;
        return -1;
    }
    return result;
}
int vasprintf(char **out, const char *format, va_list args) {
    return vasprintf_l(out, mine_host_current_locale(), format, args);
}
int asprintf_l(char **out, locale_t locale, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vasprintf_l(out, locale, format, args);
    va_end(args);
    return result;
}
int asprintf(char **out, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vasprintf(out, format, args);
    va_end(args);
    return result;
}
int vfscanf_l(FILE *file,locale_t locale,const char *format,va_list args) {
    struct mine_va_list layout;memcpy(&layout,args,sizeof(layout));
    flockfile(file);
    int result=mine_host_vfscanf(file,format,layout.gp_offset,layout.fp_offset,
                               layout.overflow_arg_area,layout.reg_save_area,locale);
    funlockfile(file);
    return result;
}
int vfscanf(FILE *file,const char *format,va_list args) {
    return vfscanf_l(file,mine_host_current_locale(),format,args);
}
int fscanf_l(FILE *file,locale_t locale,const char *format,...) {
    va_list args;va_start(args,format);int result=vfscanf_l(file,locale,format,args);va_end(args);return result;
}
int fscanf(FILE *file,const char *format,...) {
    va_list args;va_start(args,format);int result=vfscanf(file,format,args);va_end(args);return result;
}
int vsscanf_l(const char *text, locale_t locale, const char *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    return mine_host_vsscanf(text, format, layout.gp_offset, layout.fp_offset,
                             layout.overflow_arg_area, layout.reg_save_area, locale);
}
int vsscanf(const char *text, const char *format, va_list args) {
    return vsscanf_l(text, mine_host_current_locale(), format, args);
}
int sscanf_l(const char *text, locale_t locale, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vsscanf_l(text, locale, format, args);
    va_end(args);
    return result;
}
int sscanf(const char *text, const char *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vsscanf(text, format, args);
    va_end(args);
    return result;
}
int vswprintf_l(wchar_t *out, size_t count, locale_t locale, const wchar_t *format, va_list args) {
    struct mine_va_list layout;
    memcpy(&layout, args, sizeof(layout));
    return mine_host_vswprintf(out, count, format, layout.gp_offset, layout.fp_offset,
                               layout.overflow_arg_area, layout.reg_save_area, locale);
}
int vswprintf(wchar_t *out, size_t count, const wchar_t *format, va_list args) {
    return vswprintf_l(out, count, mine_host_current_locale(), format, args);
}
int swprintf_l(wchar_t *out, size_t count, locale_t locale, const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vswprintf_l(out, count, locale, format, args);
    va_end(args);
    return result;
}
int swprintf(wchar_t *out, size_t count, const wchar_t *format, ...) {
    va_list args;
    va_start(args, format);
    int result = vswprintf(out, count, format, args);
    va_end(args);
    return result;
}

/* SPDX-License-Identifier: MIT
 * Darwin x86_64 tempnam: select an uncreated malloc-owned pathname. Directory
 * ordering follows the public Libc UNIX03 format facts; no upstream code used.
 */
static char *mine_temporary_name_in(const char *directory,const char *prefix) {
    if(!directory || !*directory){errno=ENOENT;return NULL;}
    size_t d=strnlen(directory,PATH_MAX),p=strnlen(prefix,PATH_MAX);
    unsigned slash=d && directory[d-1]!='/'?1:0;
    if(d>=PATH_MAX || p>=PATH_MAX || d+slash+p+7>PATH_MAX){errno=ENAMETOOLONG;return NULL;}
    size_t end=d+slash+p;
    char *name=malloc(end+7);if(!name)return NULL;
    memcpy(name,directory,d);if(slash)name[d]='/';memcpy(name+d+slash,prefix,p);
    memset(name+end,'A',6);name[end+6]=0;
    char *leaf=strrchr(name,'/');
    if(!leaf || strlen(leaf+1)>NAME_MAX){free(name);errno=ENAMETOOLONG;return NULL;}
    char saved=*leaf;*leaf=0;struct stat info;
    int ok=stat(*name?name:"/",&info);
    if(!ok && !S_ISDIR(info.st_mode)){errno=ENOTDIR;ok=-1;}
    if(!ok)ok=access(*name?name:"/",W_OK|X_OK);
    *leaf=saved;
    if(ok){int error=errno;free(name);errno=error;return NULL;}
    static const char alphabet[]="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    for(unsigned attempt=0;attempt<128;attempt++) {
        for(unsigned i=0;i<6;i++)name[end+i]=alphabet[arc4random_uniform(sizeof(alphabet)-1)];
        if(lstat(name,&info)) {
            if(errno==ENOENT)return name;
            int error=errno;free(name);errno=error;return NULL;
        }
    }
    free(name);errno=EEXIST;return NULL;
}
char *tempnam(const char *directory,const char *prefix) {
    if(!prefix)prefix="tmp.";
    const char *environment=issetugid()?NULL:getenv("TMPDIR");
    const char *candidates[]={directory,P_tmpdir,environment,"/tmp/"};
    for(unsigned i=0;i<sizeof(candidates)/sizeof(candidates[0]);i++) {
        if(!candidates[i])continue;
        char *name=mine_temporary_name_in(candidates[i],prefix);
        if(name)return name;
        if(errno==ENOMEM)return NULL;
    }
    return NULL;
}
