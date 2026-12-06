/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "NSBundleLocalizationPrivate.h"
#import <Foundation/MineValueShims.h>
#import <Foundation/NSLocale.h>
#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdio>
#import <objc/message.h>
#include <string>
#include <vector>

namespace {
enum class Kind {
    None,
    Int,
    UInt,
    Long,
    ULong,
    LongLong,
    ULongLong,
    Double,
    LongDouble,
    Object,
    Pointer,
    CString,
    UTF16
};
union Argument {
    int i;
    unsigned u;
    long l;
    unsigned long ul;
    long long ll;
    unsigned long long ull;
    double d;
    long double ld;
    id object;
    void *pointer;
    const char *bytes;
    const unichar *units;
};
struct Spec {
    NSUInteger start, end;
    size_t argument = 0, widthArgument = 0, precisionArgument = 0;
    int width = 0, precision = -1;
    std::string flags, length;
    char conversion;
    NSDictionary *pluralRule = nil;
};
[[noreturn]] void invalid() {
    mineRaise(NSInvalidArgumentException, @"Invalid string format or argument position");
}
int decimal(NSString *fmt, NSUInteger &i) {
    int n = 0;
    while (i < fmt.length) {
        unichar c = [fmt characterAtIndex:i];
        if (c < '0' || c > '9')
            break;
        if (n > (INT_MAX - (c - '0')) / 10)
            invalid();
        n = n * 10 + c - '0';
        ++i;
    }
    return n;
}
size_t position(NSString *fmt, NSUInteger &i) {
    NSUInteger start = i;
    int n = decimal(fmt, i);
    if (start != i && i < fmt.length && [fmt characterAtIndex:i] == '$') {
        ++i;
        if (!n)
            invalid();
        return (size_t)n;
    }
    i = start;
    return 0;
}
Kind argumentKind(const Spec &s) {
    char c = s.conversion;
    if (c == '@')
        return Kind::Object;
    if (c == 's')
        return Kind::CString;
    if (c == 'S')
        return Kind::UTF16;
    if (c == 'p')
        return Kind::Pointer;
    if (c == 'c' || c == 'C')
        return Kind::Int;
    if (strchr("aAeEfFgG", c))
        return s.length == "L" ? Kind::LongDouble : Kind::Double;
    bool sign = c == 'd' || c == 'i';
    if (!sign && !strchr("uoxX", c))
        invalid();
    bool wide = s.length == "ll" || s.length == "q";
    if (wide)
        return sign ? Kind::LongLong : Kind::ULongLong;
    if (s.length == "l" || s.length == "z" || s.length == "t" || s.length == "j")
        return sign ? Kind::Long : Kind::ULong;
    return sign ? Kind::Int : Kind::UInt;
}
void record(std::vector<Kind> &types, size_t index, Kind kind, NSUInteger formatLength) {
    if (!index || index > formatLength)
        invalid();
    if (index >= types.size())
        types.resize(index + 1, Kind::None);
    if (types[index] != Kind::None && types[index] != kind)
        invalid();
    types[index] = kind;
}
std::vector<Spec> parse(NSString *fmt, std::vector<Kind> &types) {
    std::vector<Spec> specs;
    NSDictionary *localizedRules = mineLocalizedFormatRules(fmt);
    size_t sequential = 1;
    NSUInteger length = fmt.length;
    for (NSUInteger i = 0; i < length;) {
        if ([fmt characterAtIndex:i++] != '%')
            continue;
        Spec s{};
        s.start = i - 1;
        s.precision = -1;
        if (i < length && [fmt characterAtIndex:i] == '%') {
            s.conversion = '%';
            s.end = ++i;
            specs.push_back(s);
            continue;
        }
        size_t arg = position(fmt, i);
        while (i < length) {
            unichar c = [fmt characterAtIndex:i];
            if (c > 127 || !c || !strchr("-+ #0'", c))
                break;
            s.flags.push_back((char)c);
            i++;
        }
        if (i < length && [fmt characterAtIndex:i] == '*') {
            i++;
            s.widthArgument = position(fmt, i);
            if (!s.widthArgument)
                s.widthArgument = sequential++;
            record(types, s.widthArgument, Kind::Int, length);
        } else
            s.width = decimal(fmt, i);
        if (i < length && [fmt characterAtIndex:i] == '.') {
            i++;
            if (i < length && [fmt characterAtIndex:i] == '*') {
                i++;
                s.precisionArgument = position(fmt, i);
                if (!s.precisionArgument)
                    s.precisionArgument = sequential++;
                record(types, s.precisionArgument, Kind::Int, length);
            } else
                s.precision = decimal(fmt, i);
        }
        if (i < length) {
            unichar c = [fmt characterAtIndex:i];
            if (c && c < 128 && strchr("hlqztjL", c)) {
                s.length.push_back((char)c);
                i++;
                if (i < length && (c == 'h' || c == 'l') && [fmt characterAtIndex:i] == c) {
                    s.length.push_back((char)c);
                    i++;
                }
            }
        }
        if (i >= length)
            invalid();
        unichar c = [fmt characterAtIndex:i++];
        if (c == 0 || c > 127)
            invalid();
        s.conversion = (char)c;
        if (c == 'D')
            s.conversion = 'd';
        if (c == 'O')
            s.conversion = 'o';
        if (c == 'U')
            s.conversion = 'u';
        if (s.conversion == '@' && s.flags.find('#') != std::string::npos) {
            // A named plural consumes its declared numeric argument. Metadata
            // belongs to the source NSString, not its equal textual contents.
            if (!localizedRules || s.flags != "#" || !s.length.empty() || s.width ||
                s.widthArgument || s.precisionArgument || s.precision >= 0)
                invalid();
            NSUInteger start = i;
            while (i < length && [fmt characterAtIndex:i] != '@') ++i;
            if (i == start || i == length) invalid();
            NSString *name = [fmt substringWithRange:NSMakeRange(start, i++ - start)];
            id rule = localizedRules[name];
            if (![rule isKindOfClass:NSDictionary.class]) invalid();
            NSString *valueType = rule[@"NSStringFormatValueTypeKey"];
            if (![valueType isKindOfClass:NSString.class]) invalid();
            NSString *typeFormat = [@"%" stringByAppendingString:valueType];
            std::vector<Kind> typeKinds(1, Kind::None);
            auto typeSpecs = parse(typeFormat, typeKinds);
            if (typeSpecs.size() != 1 || typeSpecs[0].start != 0 ||
                typeSpecs[0].end != typeFormat.length || typeSpecs[0].argument != 1 ||
                !typeSpecs[0].flags.empty() || typeSpecs[0].width || typeSpecs[0].widthArgument ||
                typeSpecs[0].precision >= 0 || typeSpecs[0].precisionArgument ||
                typeSpecs[0].conversion == '%') invalid();
            Kind kind = argumentKind(typeSpecs[0]);
            if (kind < Kind::Int || kind > Kind::LongDouble) invalid();
            s.length = typeSpecs[0].length;
            s.conversion = typeSpecs[0].conversion;
            s.pluralRule = rule;
        }
        s.argument = arg ? arg : sequential++;
        record(types, s.argument, argumentKind(s), length);
        s.end = i;
        specs.push_back(s);
    }
    return specs;
}
template <class T> NSString *render(const std::string &format, T value) {
    char local[128];
    int size = snprintf(local, sizeof(local), format.c_str(), value);
    if (size < 0)
        invalid();
    std::vector<char> full;
    const char *p = local;
    if ((size_t)size >= sizeof(local)) {
        full.resize((size_t)size + 1);
        snprintf(full.data(), full.size(), format.c_str(), value);
        p = full.data();
    }
    NSString *s = [[[NSString alloc] initWithBytes:p length:size
                                          encoding:NSUTF8StringEncoding] autorelease];
    return s
               ?: [[[NSString alloc] initWithBytes:p length:size
                                          encoding:NSISOLatin1StringEncoding] autorelease];
}
void appendSpaces(NSMutableString *out, NSUInteger n) {
    static const unichar spaces[32] = {' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ',
                                       ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ',
                                       ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' '};
    while (n) {
        NSUInteger count = std::min<NSUInteger>(32, n);
        [out appendString:[NSString stringWithCharacters:spaces length:count]];
        n -= count;
    }
}
// ICU 53 takes binary64 operands. Reject integers beyond its exact range;
// never silently choose the wrong Russian/Arabic category for a rounded Int64.
double pluralNumber(Kind kind, const std::string &length, Argument &value) {
    constexpr long long exact = 9007199254740992LL;
    switch (kind) {
    case Kind::Int:
        if (length == "hh") value.i = (signed char)value.i;
        else if (length == "h") value.i = (short)value.i;
        return value.i;
    case Kind::UInt:
        if (length == "hh") value.u = (unsigned char)value.u;
        else if (length == "h") value.u = (unsigned short)value.u;
        return value.u;
    case Kind::Long: if (value.l >= -exact && value.l <= exact) return (double)value.l; break;
    case Kind::ULong: if (value.ul <= (unsigned long long)exact) return (double)value.ul; break;
    case Kind::LongLong: if (value.ll >= -exact && value.ll <= exact) return (double)value.ll; break;
    case Kind::ULongLong: if (value.ull <= (unsigned long long)exact) return (double)value.ull; break;
    case Kind::Double: return value.d;
    case Kind::LongDouble:
        if (std::isfinite(value.ld) && (long double)(double)value.ld == value.ld)
            return (double)value.ld;
        break;
    default: invalid();
    }
    mineRaise(NSInvalidArgumentException, @"Plural selection requires an exactly representable binary64 operand");
}
NSString *renderValues(NSString *format, id locale, const std::vector<Spec> &specs,
                       const std::vector<Kind> &kinds, const std::vector<Argument> &values,
                       NSMutableArray *replacements = nil) {
    NSMutableString *out = [NSMutableString stringWithCapacity:format.length];
    NSString *decimalSeparator = [locale respondsToSelector:@selector(objectForKey:)] ?
        [locale objectForKey:NSLocaleDecimalSeparator] : nil;
    bool localDecimal = [decimalSeparator isKindOfClass:NSString.class] && ![decimalSeparator isEqualToString:@"."];
    NSUInteger last = 0;
    for (Spec s : specs) {
        if (s.start > last)
            [out appendString:[format substringWithRange:NSMakeRange(last, s.start - last)]];
        last = s.end;
        if (s.conversion == '%') {
            [out appendString:@"%"];
            continue;
        }
        const NSUInteger start = out.length;
        auto recordReplacement = [&] {
            if (replacements && out.length != start)
                [replacements addObject:@[@(s.argument), @(start), @(out.length - start)]];
        };
        if (s.pluralRule) {
            Argument value = values[s.argument];
            double number = pluralNumber(kinds[s.argument], s.length, value);
            NSString *category = mineLocalizedPluralCategory(format, number);
            NSString *variant = s.pluralRule[category] ?: s.pluralRule[@"other"];
            if (![variant isKindOfClass:NSString.class]) invalid();
            std::vector<Kind> branchKinds(1, Kind::None);
            auto branchSpecs = parse(variant, branchKinds);
            if (branchKinds.size() > 2 || (branchKinds.size() == 2 &&
                branchKinds[1] != kinds[s.argument]))
                mineRaise(NSInvalidArgumentException, @"A plural branch may format only its declared numeric argument");
            for (const Spec &part : branchSpecs)
                if (part.widthArgument || part.precisionArgument || part.argument > 1)
                    mineRaise(NSInvalidArgumentException, @"A plural branch cannot consume additional arguments");
            std::vector<Argument> branchValues(branchKinds.size());
            if (branchValues.size() > 1) branchValues[1] = value;
            [out appendString:renderValues(variant, locale, branchSpecs, branchKinds, branchValues)];
            recordReplacement();
            continue;
        }
        int width = s.widthArgument ? values[s.widthArgument].i : s.width,
            precision = s.precisionArgument ? values[s.precisionArgument].i : s.precision;
        if (width == INT_MIN)
            invalid();
        if (width < 0) {
            s.flags += '-';
            width = -width;
        }
        Argument a = values[s.argument];
        if (s.conversion == '@' || s.conversion == 'S' || s.conversion == 'C') {
            NSString *text = @"(null)";
            if (s.conversion == '@' && a.object) {
                SEL withLocale = @selector(descriptionWithLocale:);
                NSString *description =
                    [a.object respondsToSelector:withLocale]
                        ? ((id (*)(id, SEL, id))objc_msgSend)(a.object, withLocale, locale)
                        : [a.object description];
                text = description ?: @"(null)";
            } else if (s.conversion == 'C') {
                unichar unit = (unichar)a.i;
                text = [NSString stringWithCharacters:&unit length:1];
            } else if (s.conversion == 'S' && a.units) {
                NSUInteger n = 0;
                while ((precision < 0 || n < (NSUInteger)precision) && a.units[n])
                    n++;
                text = [NSString stringWithCharacters:a.units length:n];
            }
            if (precision >= 0 && text.length > (NSUInteger)precision)
                text = [text substringToIndex:precision];
            NSUInteger pad = (NSUInteger)width > text.length ? (NSUInteger)width - text.length : 0;
            bool left = s.flags.find('-') != std::string::npos;
            if (!left)
                appendSpaces(out, pad);
            [out appendString:text];
            if (left)
                appendSpaces(out, pad);
            recordReplacement();
            continue;
        }
        std::string spec = "%" + s.flags;
        if (width)
            spec += std::to_string(width);
        if (precision >= 0)
            spec += "." + std::to_string(precision);
        spec += s.length == "q" ? "ll" : s.length;
        spec += s.conversion;
        NSString *text;
#define FORMAT(K, F)                                                                               \
    case Kind::K:                                                                                  \
        text = render(spec, a.F);                                                                  \
        break
        switch (kinds[s.argument]) {
            FORMAT(Int, i);
            FORMAT(UInt, u);
            FORMAT(Long, l);
            FORMAT(ULong, ul);
            FORMAT(LongLong, ll);
            FORMAT(ULongLong, ull);
            FORMAT(Double, d);
            FORMAT(LongDouble, ld);
            FORMAT(Pointer, pointer);
        case Kind::CString:
            text = render(spec, a.bytes ? a.bytes : "(null)");
            break;
        default:
            invalid();
        }
#undef FORMAT
        if (localDecimal && (kinds[s.argument] == Kind::Double || kinds[s.argument] == Kind::LongDouble))
            text = [text stringByReplacingOccurrencesOfString:@"." withString:decimalSeparator
                options:NSLiteralSearch range:NSMakeRange(0, text.length)];
        [out appendString:text];
        recordReplacement();
    }
    if (last < format.length)
        [out appendString:[format substringFromIndex:last]];
    return [[out copy] autorelease];
}
Kind compatibleKind(Kind kind) {
    if (kind == Kind::Long) return Kind::LongLong;
    if (kind == Kind::ULong) return Kind::ULongLong;
    return kind;
}

NSString *formatted(NSString *format, id locale, va_list input, NSArray<NSString *> *argumentTypes = nil,
                    NSMutableArray *replacements = nil) {
    if (!format)
        mineRaise(NSInvalidArgumentException, @"Missing format string");
    std::vector<Kind> kinds(1, Kind::None);
    auto specs = parse(format, kinds);
    if (argumentTypes) {
        if (kinds.size() - 1 > argumentTypes.count) return nil;
        for (size_t index = 1; index < kinds.size(); ++index) {
            std::vector<Kind> expected(1, Kind::None);
            parse(argumentTypes[index - 1], expected);
            if (expected.size() != 2 || compatibleKind(expected[1]) != compatibleKind(kinds[index]))
                return nil;
        }
    }
    std::vector<Argument> values(kinds.size());
    va_list args;
    va_copy(args, input);
    @try {
        for (size_t i = 1; i < kinds.size(); i++) {
#define ARG(K, F, T)                                                                               \
    case Kind::K:                                                                                  \
        values[i].F = va_arg(args, T);                                                             \
        break
            switch (kinds[i]) {
                ARG(Int, i, int);
                ARG(UInt, u, unsigned);
                ARG(Long, l, long);
                ARG(ULong, ul, unsigned long);
                ARG(LongLong, ll, long long);
                ARG(ULongLong, ull, unsigned long long);
                ARG(Double, d, double);
                ARG(LongDouble, ld, long double);
                ARG(Object, object, id);
                ARG(Pointer, pointer, void *);
                ARG(CString, bytes, const char *);
                ARG(UTF16, units, const unichar *);
            default:
                invalid();
            }
#undef ARG
        }
    } @finally {
        va_end(args);
    }
    return renderValues(format, locale, specs, kinds, values, replacements);
}

} // namespace

NSString *MineFormatLocalizedString(NSString *format, NSLocale *locale, va_list arguments,
                                    NSArray<NSString *> *argumentTypes, NSMutableArray *replacements) {
    @try {
        return formatted(format, locale, arguments, argumentTypes, replacements);
    } @catch (NSException *exception) {
        if ([exception.name isEqualToString:NSInvalidArgumentException]) return nil;
        @throw;
    }
}

@implementation NSString (MineFormatting)
+ (instancetype)stringWithFormat:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    @try {
        return [[[self alloc] initWithFormat:fmt arguments:args] autorelease];
    } @finally {
        va_end(args);
    }
}
+ (instancetype)localizedStringWithFormat:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    @try {
        return [[[self alloc] initWithFormat:fmt locale:NSLocale.currentLocale
                                   arguments:args] autorelease];
    } @finally {
        va_end(args);
    }
}
- (instancetype)initWithFormat:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    @try {
        return [self initWithFormat:fmt arguments:args];
    } @finally {
        va_end(args);
    }
}
- (instancetype)initWithFormat:(NSString *)fmt arguments:(va_list)args {
    return [self initWithFormat:fmt locale:nil arguments:args];
}
- (instancetype)initWithFormat:(NSString *)fmt locale:(id)locale arguments:(va_list)args {
    NSString *text;
    @try {
        text = formatted(fmt, locale, args);
    } @catch (id e) {
        [self release];
        @throw;
    }
    return [self initWithString:text];
}
- (NSString *)stringByAppendingFormat:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    @try {
        return [self stringByAppendingString:formatted(fmt, nil, args)];
    } @finally {
        va_end(args);
    }
}
@end
@implementation NSMutableString (MineFormatAppend)
- (void)appendFormat:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    @try {
        [self appendString:formatted(fmt, nil, args)];
    } @finally {
        va_end(args);
    }
}
@end
void NSLogv(NSString *format, va_list args) {
    NSString *text = formatted(format, nil, args);
    fprintf(stderr, "%s\n", text.UTF8String);
}
void NSLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    @try {
        NSLogv(format, args);
    } @finally {
        va_end(args);
    }
}
