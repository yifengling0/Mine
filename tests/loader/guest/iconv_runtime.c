/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <iconv.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static iconv_t open_pair(const char *to, const char *from) {
    iconv_t cd = iconv_open(to, from);
    if (cd == (iconv_t)-1) {
        fprintf(stderr, "open %s <- %s: %d\n", to, from, errno);
        exit(1);
    }
    return cd;
}
static void trace(const char *name, iconv_t cd, const char *bytes, size_t length, size_t capacity) {
    unsigned char buffer[64];
    memset(buffer, 0xcc, sizeof(buffer));
    char *in = (char *)bytes, *out = (char *)buffer;
    size_t left = length, space = capacity;
    errno = 0;
    size_t rc = iconv(cd, bytes ? &in : NULL, &left, &out, &space);
    int error = rc == (size_t)-1 ? errno : 0;
    if ((bytes && (size_t)(in - bytes) != length - left) ||
        out != (char *)buffer + capacity - space || space > capacity || left > length ||
        buffer[capacity] != 0xcc)
        exit(2);
    printf("%s rc=%ld errno=%d in=%zu out=", name, (long)rc, error, length - left);
    for (size_t i = 0; i < capacity - space; ++i)
        printf("%02x", buffer[i]);
    puts("");
}
static void done(iconv_t cd) {
    if (iconv_close(cd))
        exit(3);
}

static void capture_scalar(unsigned int scalar, void *context) {
    *(unsigned int *)context = scalar;
}

static void verify_controls(void) {
    iconv_allocation_t storage;
    int value = -1;
    if (iconv_open_into("UTF-8//IGNORE", "utf8", &storage)) exit(10);
    iconv_t cd = &storage;
    if (iconvctl(cd, ICONV_TRIVIALP, &value) || value != 1 ||
        iconvctl(cd, ICONV_GET_DISCARD_ILSEQ, &value) || value != 1) exit(11);
    unsigned int seen = 0;
    struct iconv_hooks hooks = {capture_scalar, NULL, &seen};
    if (iconvctl(cd, ICONV_SET_HOOKS, &hooks)) exit(12);
    char input[] = {(char)0xff, 'B'}, output[8];
    char *read = input, *write = output;
    size_t left = sizeof(input), space = sizeof(output);
    if (iconv(cd, &read, &left, &write, &space) || left ||
        write != output + 1 || output[0] != 'B' || seen != 'B') exit(13);
    if (iconvctl(cd, ICONV_SET_HOOKS, NULL)) exit(14);
    done(cd);

    cd = open_pair("ASCII", "UTF-8");
    value = 0;
    if (iconvctl(cd, ICONV_SET_ILSEQ_INVALID, &value) ||
        iconvctl(cd, ICONV_GET_ILSEQ_INVALID, &value) || value != 0) exit(15);
    char accent[] = "\xc3\xa9";
    read = accent; write = output; left = 2; space = sizeof(output);
    size_t invalid = 0;
    if (__iconv(cd, &read, &left, &write, &space, __ICONV_F_HIDE_INVALID, &invalid) != 1 ||
        left || invalid != 1 || write != output) exit(16);
    value = 1;
    if (iconvctl(cd, ICONV_SET_TRANSLITERATE, &value) ||
        iconvctl(cd, ICONV_GET_TRANSLITERATE, &value) || value != 1) exit(17);
    read = accent; write = output; left = 2; space = sizeof(output);
    if (iconv(cd, &read, &left, &write, &space) != 1 ||
        left || write != output + 1 || output[0] != 'e') exit(18);
    done(cd);
}
/* Check the Darwin names using independent scalar bytes, including NUL. */
static void verify_ucs4_aliases(void) {
    const char *names[]={"UCS-4LE","ucs4le","uCs_4lE","UCS-4BE","ucs4be","uCs_4bE"};
    const unsigned char text[]={'A',0xe4,0xb8,0xad,0xf0,0x9f,0x98,0x80,0};
    const unsigned char expected[2][16]={{0x41,0,0,0,0x2d,0x4e,0,0,0,0xf6,1,0,0,0,0,0},
                                      {0,0,0,0x41,0,0,0x4e,0x2d,0,1,0xf6,0,0,0,0,0}};
    for(unsigned i=0;i<6;i++) {
        unsigned char buffer[32];memset(buffer,0xcc,sizeof(buffer));
        iconv_t cd=open_pair(names[i],"UTF-8");
        char *in=(char *)text,*out=(char *)buffer;size_t left=sizeof(text),space=3;
        if(iconv(cd,&in,&left,&out,&space)!=(size_t)-1 || errno!=E2BIG || in!=(char *)text || out!=(char *)buffer)exit(5);
        space=16;
        if(iconv(cd,&in,&left,&out,&space) || left || space || memcmp(buffer,expected[i/3],16) || buffer[16]!=0xcc)exit(6);
        done(cd);cd=open_pair("UTF-8",names[i]);in=(char *)expected[i/3];left=16;out=(char *)buffer;space=sizeof(buffer);
        if(iconv(cd,&in,&left,&out,&space) || left || space!=sizeof(buffer)-sizeof(text) || memcmp(buffer,text,sizeof(text)))exit(7);
        done(cd);cd=open_pair("UTF-8",names[i]);in=(char *)expected[i/3];left=3;out=(char *)buffer;space=sizeof(buffer);
        if(iconv(cd,&in,&left,&out,&space)!=(size_t)-1 || errno!=EINVAL || left!=3 || out!=(char *)buffer)exit(8);
        done(cd);
        const unsigned char invalid[2][4]={{0,0,0x11,0},{0,0x11,0,0}};
        cd=open_pair("UTF-8",names[i]);in=(char *)invalid[i/3];left=4;out=(char *)buffer;space=sizeof(buffer);
        if(iconv(cd,&in,&left,&out,&space)!=(size_t)-1 || errno!=EILSEQ || left!=4 || out!=(char *)buffer)exit(9);
        done(cd);
    }
}

int main(void) {
    verify_ucs4_aliases();
    verify_controls();
    iconv_t cd = open_pair("UTF-16LE", "UTF-8");
    trace("short-out", cd, "A\xc3\xa9", 3, 3);
    trace("retry-out", cd, "\xc3\xa9", 2, 2);
    trace("short-in", cd, "A\xf0\x9f", 3, 24);
    trace("retry-in", cd, "\xf0\x9f\x98\x80", 4, 4);
    trace("invalid", cd, "A\xff", 2, 10);
    trace("nul", cd, "x\0y", 3, 6);
    done(cd);
    cd = open_pair("UTF-8", "ISO-8859-1");
    trace("latin1", cd, "\xe9", 1, 3);
    done(cd);
    cd = open_pair("UTF-8", "CP1252");
    trace("win", cd, "\x80", 1, 3);
    done(cd);
    cd = open_pair("UTF-8", "SHIFT_JIS");
    trace("sjis-short", cd, "\x93", 1, 8);
    trace("sjis", cd, "\x93\xfa", 2, 8);
    done(cd);
    cd = open_pair("ASCII", "UTF-8");
    trace("unmapped", cd, "A\xc3\xa9", 3, 8);
    done(cd);
    cd = open_pair("ISO-2022-JP", "UTF-8");
    trace("jis-first", cd, "\xe6\x97\xa5", 3, 12);
    trace("jis-second", cd, "\xe6\x9c\xac", 3, 12);
    trace("reset-small", cd, NULL, 0, 1);
    trace("reset-retry", cd, NULL, 0, 8);
    trace("jis-after-reset", cd, "A", 1, 4);
    done(cd);
    cd = open_pair("UTF-8", "ISO-2022-JP");
    trace("jis-shift", cd, "\x1b$B", 3, 12);
    trace("jis-part", cd, "\x46", 1, 12);
    trace("jis-resume", cd, "\x46\x7c", 2, 12);
    done(cd);
    cd = open_pair("UTF-16", "UTF-8");
    trace("u16-out-small", cd, "A", 1, 2);
    trace("u16-out", cd, "A", 1, 8);
    done(cd);
    cd = open_pair("UTF-8", "UTF-16");
    trace("u16-bom", cd, "\xff\xfe", 2, 8);
    trace("u16-next", cd, "A\0", 2, 8);
    done(cd);
    cd = open_pair("UTF-8", "UTF-16");
    trace("u16-nobom", cd, "A\0", 2, 8);
    done(cd);
    cd = open_pair("UTF-32", "UTF-8");
    trace("u32-out", cd, "A", 1, 10);
    done(cd);
    cd = open_pair("UTF-8", "UTF-32");
    trace("u32-nobom", cd, "\0\0\0A", 4, 8);
    done(cd);
    cd = open_pair("ISO-2022-JP", "UTF-8");
    trace("jis-first-small", cd, "\xe6\x97\xa5", 3, 3);
    trace("jis-first-retry", cd, "\xe6\x97\xa5", 3, 8);
    done(cd);
    cd = open_pair("UTF-8", "UTF-8");
    trace("invalid-no-space", cd, "\xff", 1, 0);
    trace("short-no-space", cd, "\xf0", 1, 0);
    done(cd);
    cd = open_pair("UTF-8", "");
    trace("default-input", cd, "\xc3\xa9", 2, 8);
    done(cd);
    cd = open_pair("UTF-16", "UTF-8");
    trace("u16-first", cd, "A", 1, 8);
    trace("u16-reset", cd, NULL, 0, 8);
    trace("u16-again", cd, "B", 1, 8);
    done(cd);
    errno = 0;
    cd = iconv_open("mine-invalid-codec", "UTF-8");
    printf("unknown rejected=%d errno=%d\n", cd == (iconv_t)-1, errno);
    return cd == (iconv_t)-1 ? 0 : 4;
}
