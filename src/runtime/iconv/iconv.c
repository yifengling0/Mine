/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <iconv.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>
#include <unicode/utf16.h>
#include <unicode/utrans.h>

typedef struct {
    UConverter *icu;
    char name[UCNV_MAX_CONVERTER_NAME_LENGTH + 1];
    int stateful;
    size_t bom_size;
    int needs_bom;
    int wide;
} Encoding;

typedef struct {
    Encoding from, to;
    UTransliterator *latin_ascii;
    struct iconv_hooks hooks;
    int discard, transliterate, strict_unmapped, caller_owned;
} Descriptor;

_Static_assert(sizeof(Descriptor) <= sizeof(iconv_allocation_t), "iconv descriptor must fit user storage");
_Static_assert(_Alignof(Descriptor) <= _Alignof(iconv_allocation_t), "iconv descriptor alignment");
int _libiconv_version = 0x010B;

static int icu_errno(UErrorCode status) {
    if (status == U_MEMORY_ALLOCATION_ERROR)
        return ENOMEM;
    if (status == U_TRUNCATED_CHAR_FOUND)
        return EINVAL;
    return EILSEQ;
}

static int open_encoding(Encoding *enc, const char *name, int output) {
    if (!name || strpbrk(name, "/,"))
        return EINVAL;
    if (!*name)
        name = "UTF-8";
    if (!ucnv_compareNames(name, "WCHAR_T")) {
        name = "UTF-32LE";
        enc->wide = 1;
    }
    // Darwin iconv accepts these UCS-4 names; ICU calls the same encodings UTF-32.
    if (!ucnv_compareNames(name, "UCS-4LE")) name = "UTF-32LE";
    else if (!ucnv_compareNames(name, "UCS-4BE")) name = "UTF-32BE";
    UErrorCode status = U_ZERO_ERROR;
    enc->icu = ucnv_open(name, &status);
    if (U_FAILURE(status))
        return status == U_MEMORY_ALLOCATION_ERROR ? ENOMEM : EINVAL;
    const char *canonical = ucnv_getName(enc->icu, &status);
    if (U_FAILURE(status))
        return icu_errno(status);
    strlcpy(enc->name, canonical, sizeof(enc->name));
    UConverterType type = ucnv_getType(enc->icu);
    if (output && (type == UCNV_UTF16 || type == UCNV_UTF32)) {
        // Generic Darwin encoders start with a big-endian BOM on Intel too.
        ucnv_close(enc->icu);
        enc->bom_size = type == UCNV_UTF16 ? 2 : 4;
        enc->needs_bom = 1;
        enc->icu = ucnv_open(type == UCNV_UTF16 ? "UTF-16BE" : "UTF-32BE", &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        type = ucnv_getType(enc->icu);
    }
    switch (type) {
    case UCNV_UTF8:
    case UCNV_US_ASCII:
    case UCNV_LATIN_1:
    case UCNV_SBCS:
    case UCNV_UTF16_LittleEndian:
    case UCNV_UTF16_BigEndian:
    case UCNV_UTF32_LittleEndian:
    case UCNV_UTF32_BigEndian:
        break;
    case UCNV_DBCS:
    case UCNV_MBCS:
    case UCNV_ISO_2022:
    case UCNV_UTF16:
    case UCNV_UTF32:
        enc->stateful = 1;
        break;
    default:
        return EINVAL;
    }
    return 0;
}

static void output_options(Descriptor *d, const char *suffix) {
    while (suffix) {
        const char *option = suffix + 2;
        suffix = strstr(option, "//");
        const size_t length = suffix ? (size_t)(suffix - option) : strlen(option);
        if (length == 6 && !strncasecmp(option, "IGNORE", length))
            d->discard = 1;
        else if (length == 8 && !strncasecmp(option, "TRANSLIT", length))
            d->transliterate = 1;
    }
}

static int open_descriptor(Descriptor *d, const char *to, const char *from) {
    d->strict_unmapped = 1;
    const char *suffix = to ? strstr(to, "//") : NULL;
    output_options(d, suffix);
    const int saved_errno = errno;
    int error = 0;
    char *name = NULL;
    if (!error && suffix) {
        name = strndup(to, (size_t)(suffix - to));
        if (!name) error = ENOMEM;
    }
    if (!error)
        error = open_encoding(&d->from, from, 0);
    if (!error)
        error = open_encoding(&d->to, name ? name : to, 1);
    free(name);
    if (!error) {
        UErrorCode status = U_ZERO_ERROR;
        ucnv_setToUCallBack(d->from.icu, UCNV_TO_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        ucnv_setFromUCallBack(d->to.icu, UCNV_FROM_U_CALLBACK_STOP, NULL, NULL, NULL, &status);
        ucnv_setFallback(d->to.icu, d->transliterate);
        if (U_SUCCESS(status)) {
            errno = saved_errno;
            return 0;
        }
        error = icu_errno(status);
    }
    ucnv_close(d->from.icu);
    ucnv_close(d->to.icu);
    memset(d, 0, sizeof(*d));
    errno = error;
    return -1;
}

iconv_t iconv_open(const char *to, const char *from) {
    Descriptor *d = calloc(1, sizeof(*d));
    if (!d) {
        errno = ENOMEM;
        return (iconv_t)-1;
    }
    if (!open_descriptor(d, to, from)) return d;
    free(d);
    return (iconv_t)-1;
}

int iconv_open_into(const char *to, const char *from, iconv_allocation_t *allocation) {
    if (!allocation) { errno = EINVAL; return -1; }
    Descriptor *d = (void *)allocation;
    memset(d, 0, sizeof(*d));
    d->caller_owned = 1;
    return open_descriptor(d, to, from);
}

/* A failed conversion must leave both the source character and any shift
 * state available for retry. Fixed encodings can simply reset on failure. */
static UConverter *trial(const Encoding *enc, UErrorCode *status) {
    return enc->stateful ? ucnv_safeClone(enc->icu, NULL, NULL, status) : enc->icu;
}
static void finish(Encoding *enc, UConverter *attempt, int success) {
    if (enc->stateful) {
        if (success) {
            ucnv_close(enc->icu);
            enc->icu = attempt;
        } else {
            ucnv_close(attempt);
        }
    } else if (!success) {
        ucnv_reset(enc->icu);
    }
}

/* Leave input at the end of a complete character or a complete input-only
 * shift sequence. Feeding one byte at a time here exposes shift boundaries
 * that would be lost by converting a whole chunk into ICU's pivot buffer. */
enum { UNIT_CAPACITY = 32 };
static int decode(const Encoding *enc, UConverter *attempt, const char **cursor, const char *end,
                  UChar *unit, int *length) {
    UErrorCode status = U_ZERO_ERROR;
    if (!enc->stateful) {
        UChar32 c = ucnv_getNextUChar(attempt, cursor, end, &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        U16_APPEND_UNSAFE(unit, *length, c);
        return 0;
    }
    UChar *out = unit;
    while (*cursor < end) {
        const char *limit = *cursor + 1;
        ucnv_toUnicode(attempt, &out, unit + UNIT_CAPACITY, cursor, limit, NULL, 0, &status);
        if (U_FAILURE(status))
            return icu_errno(status);
        if (out != unit || !ucnv_toUCountPending(attempt, &status)) {
            *length = (int)(out - unit);
            return 0;
        }
    }
    return EINVAL;
}

/* Stage the encoded bytes as well as converter state. ICU may write a
 * partial character or escape sequence before reporting a short buffer. */
static int emit(Encoding *enc, const UChar *unit, int count, int flush, char **out, size_t *space) {
    UErrorCode status = U_ZERO_ERROR;
    UConverter *attempt = trial(enc, &status);
    if (U_FAILURE(status))
        return icu_errno(status);
    char bytes[UCNV_GET_MAX_BYTES_FOR_STRING(UNIT_CAPACITY, 16)];
    char *next = bytes;
    if (enc->needs_bom && count) {
        static const unsigned char bom[] = {0, 0, 0xfe, 0xff};
        memcpy(next, bom + sizeof(bom) - enc->bom_size, enc->bom_size);
        next += enc->bom_size;
    }
    const UChar *in = unit;
    ucnv_fromUnicode(attempt, &next, bytes + sizeof(bytes), &in, unit + count, NULL, flush,
                     &status);
    size_t n = (size_t)(next - bytes);
    int error = U_FAILURE(status) ? icu_errno(status) : n > *space ? E2BIG : 0;
    if (!error) {
        if (count)
            enc->needs_bom = 0;
        if (n) memcpy(*out, bytes, n);
        *out += n;
        *space -= n;
    }
    finish(enc, attempt, !error);
    return error;
}

static int emit_transliterated(Descriptor *d, const UChar *unit, int count, char **out, size_t *space) {
    UErrorCode status = U_ZERO_ERROR;
    if (!d->latin_ascii) {
        static const UChar transform[] = {'L','a','t','i','n','-','A','S','C','I','I',0};
        d->latin_ascii = utrans_openU(transform, -1, UTRANS_FORWARD, NULL, 0, NULL, &status);
        if (U_FAILURE(status)) return icu_errno(status);
    }
    UChar text[UNIT_CAPACITY];
    memcpy(text, unit, (size_t)count * sizeof(UChar));
    int32_t length = count, limit = count;
    utrans_transUChars(d->latin_ascii, text, &length, UNIT_CAPACITY, 0, &limit, &status);
    if (U_FAILURE(status) || (length == count && !memcmp(text, unit, (size_t)count * sizeof(UChar))))
        return EILSEQ;
    return emit(&d->to, text, length, 0, out, space);
}

static void report_hooks(const Descriptor *d, const UChar *unit, int count) {
    const int wide = d->from.wide || d->to.wide;
    if (!(wide ? d->hooks.wc_hook != NULL : d->hooks.uc_hook != NULL)) return;
    for (int index = 0; index < count;) {
        UChar32 value;
        U16_NEXT(unit, index, count, value);
        if (wide)
            d->hooks.wc_hook((wchar_t)value, d->hooks.data);
        else
            d->hooks.uc_hook((unsigned int)value, d->hooks.data);
    }
}

size_t __iconv(iconv_t cd, char **input, size_t *left, char **output, size_t *space,
               uint32_t flags, size_t *invalid) {
    Descriptor *d = cd;
    int error = 0;
    size_t irreversible = 0;
    if (!d || cd == (iconv_t)-1 || !d->from.icu) {
        error = EBADF;
    } else if (!input || !*input) {
        if (output && *output && space) {
            const UChar empty = 0;
            error = emit(&d->to, &empty, 0, 1, output, space);
        }
        if (!error) {
            ucnv_reset(d->from.icu);
            ucnv_reset(d->to.icu);
            /* Reset shift state; the stream signature is emitted only once per open. */
        }
    } else if (!left || !output || !*output || !space) {
        error = EINVAL;
    } else {
        const char *end = *input + *left;
        while (*left) {
            UErrorCode status = U_ZERO_ERROR;
            UConverter *attempt = trial(&d->from, &status);
            if (U_FAILURE(status)) {
                error = icu_errno(status);
                break;
            }
            const char *next = *input;
            UChar unit[UNIT_CAPACITY];
            int count = 0;
            error = decode(&d->from, attempt, &next, end, unit, &count);
            if (error == EILSEQ && d->discard) {
                finish(&d->from, attempt, 0);
                ucnv_resetToUnicode(d->from.icu);
                size_t step = (size_t)ucnv_getMinCharSize(d->from.icu);
                if (step > *left) step = *left;
                *input += step;
                *left -= step;
                error = 0;
                continue;
            }
            int unmapped = 0;
            if (!error && count) {
                error = emit(&d->to, unit, count, 0, output, space);
                if (error == EILSEQ && d->transliterate) {
                    error = emit_transliterated(d, unit, count, output, space);
                    unmapped = !error;
                }
                if (error == EILSEQ && (d->discard || !d->strict_unmapped)) {
                    const UChar replacement = '?';
                    error = d->discard || (flags & __ICONV_F_HIDE_INVALID) ? 0 :
                        emit(&d->to, &replacement, 1, 0, output, space);
                    unmapped = !error;
                }
            }
            finish(&d->from, attempt, !error);
            if (error)
                break;
            *left -= (size_t)(next - *input);
            *input = (char *)next;
            irreversible += (size_t)unmapped;
            if (!unmapped) report_hooks(d, unit, count);
        }
    }
    if (invalid) *invalid = irreversible;
    if (error) {
        errno = error;
        return (size_t)-1;
    }
    return irreversible;
}

size_t iconv(iconv_t cd, char **input, size_t *left, char **output, size_t *space) {
    return __iconv(cd, input, left, output, space, 0, NULL);
}

int iconvctl(iconv_t cd, int request, void *argument) {
    Descriptor *d = cd;
    if (!d || cd == (iconv_t)-1 || !d->from.icu) { errno = EBADF; return -1; }
    if (request == ICONV_SET_HOOKS) {
        d->hooks = argument ? *(struct iconv_hooks *)argument : (struct iconv_hooks){0};
        return 0;
    }
    if (request == ICONV_SET_FALLBACKS) {
        if (!argument) return 0;
        errno = EOPNOTSUPP;
        return -1;
    }
    if (!argument) { errno = EINVAL; return -1; }
    int *value = argument;
    switch (request) {
    case ICONV_TRIVIALP: *value = !strcmp(d->from.name, d->to.name); break;
    case ICONV_GET_TRANSLITERATE: *value = d->transliterate; break;
    case ICONV_SET_TRANSLITERATE:
        d->transliterate = *value != 0;
        ucnv_setFallback(d->to.icu, d->transliterate);
        break;
    case ICONV_GET_DISCARD_ILSEQ: *value = d->discard; break;
    case ICONV_SET_DISCARD_ILSEQ: d->discard = *value != 0; break;
    case ICONV_GET_ILSEQ_INVALID: *value = d->strict_unmapped; break;
    case ICONV_SET_ILSEQ_INVALID: d->strict_unmapped = *value != 0; break;
    default: errno = EINVAL; return -1;
    }
    return 0;
}

int iconv_close(iconv_t cd) {
    Descriptor *d = cd;
    if (!d || cd == (iconv_t)-1 || !d->from.icu) {
        errno = EBADF;
        return -1;
    }
    ucnv_close(d->from.icu);
    ucnv_close(d->to.icu);
    if (d->latin_ascii) utrans_close(d->latin_ascii);
    if (d->caller_owned) memset(d, 0, sizeof(*d));
    else free(d);
    return 0;
}
