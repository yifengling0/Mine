/* SPDX-License-Identifier: MIT */
#import "MineBinaryPlist.hpp"
#import <Foundation/NSPropertyList.h>
#include <ctime>

@implementation MinePlistUID
@synthesize value = _value;
+ (instancetype)uid:(uint64_t)n {
    MinePlistUID *u = [[[self alloc] init] autorelease];
    u->_value = n;
    return u;
}
@end
namespace {
using namespace mine::serialization;
bool whitespace(char16_t c) {
    return c == ' ' || c == '\n' || c == '\t' || c == '\r';
}
bool leap(int y) {
    return !(y % 4) && ((y % 100) != 0 || (y % 400) == 0);
}
int64_t daysBefore(int y) {
    int64_t n = y - 1;
    return n * 365 + n / 4 - n / 100 + n / 400;
}
NSDate *parseDate(NSString *date) {
    const char *s = date.UTF8String;
    size_t n = strlen(s);
    if (n < 20 || s[4] != '-' || s[7] != '-' || s[10] != 'T' || s[13] != ':' || s[16] != ':' ||
        s[n - 1] != 'Z')
        fail("Invalid XML property-list date");
    auto numberAt = [&](int start, int count) {
        int v = 0;
        for (int i = 0; i < count; i++) {
            char c = s[start + i];
            if (c < '0' || c > '9')
                fail("Invalid date digit");
            v = v * 10 + c - '0';
        }
        return v;
    };
    int y = numberAt(0, 4), m = numberAt(5, 2), d = numberAt(8, 2), h = numberAt(11, 2),
        minute = numberAt(14, 2), second = numberAt(17, 2);
    int months[] = {31, leap(y) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (y < 1 || m < 1 || m > 12 || d < 1 || d > months[m - 1] || h > 23 || minute > 59 ||
        second > 59)
        fail("Invalid calendar date");
    int64_t days = daysBefore(y) - daysBefore(1970) + d - 1;
    for (int i = 1; i < m; i++)
        days += months[i - 1];
    double fraction = 0, scale = .1;
    if (n != 20) {
        if (n < 22 || s[19] != '.')
            fail("Invalid fractional seconds");
        for (size_t i = 20; i < n - 1; i++) {
            if (s[i] < '0' || s[i] > '9')
                fail("Invalid fraction");
            fraction += (s[i] - '0') * scale;
            scale *= .1;
        }
    }
    return [NSDate
        dateWithTimeIntervalSince1970:days * 86400 + h * 3600 + minute * 60 + second + fraction];
}
std::string dateText(NSDate *date) {
    double seconds = date.timeIntervalSince1970;
    if (!std::isfinite(seconds) || seconds < -62135596800. || seconds >= 253402300800.)
        fail("Date exceeds the XML year range");
    time_t t = (time_t)std::floor(seconds);
    struct tm tm{};
    if (!gmtime_r(&t, &tm))
        fail("Cannot format property-list date");
    char buf[40];
    snprintf(buf, sizeof(buf), "%04d-%02d-%02dT%02d:%02d:%02dZ", tm.tm_year + 1900, tm.tm_mon + 1,
             tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec);
    return buf;
}
class XMLReader {
    std::u16string src;
    size_t pos = 0;
    NSUInteger options;
    bool begins(std::u16string_view prefix) const {
        return src.compare(pos, prefix.size(), prefix) == 0;
    }
    void through(std::u16string_view suffix) {
        auto after = src.find(suffix, pos);
        if (after == src.npos)
            fail("Unterminated XML markup");
        pos = after + suffix.size();
    }
    void skip() {
        for (;;) {
            while (pos < src.size() && whitespace(src[pos]))
                pos++;
            if (begins(u"<!--"))
                through(u"-->");
            else if (begins(u"<?"))
                through(u"?>");
            else if (begins(u"<!DOCTYPE")) {
                auto end = src.find(u'>', pos);
                if (end == src.npos || src.find(u'[', pos) < end)
                    fail("Unsupported XML declaration");
                pos = end + 1;
            } else
                break;
        }
    }
    struct Tag {
        std::u16string name;
        bool empty;
    };
    Tag open() {
        skip();
        if (pos >= src.size() || src[pos++] != '<' || pos >= src.size() || src[pos] == '/')
            fail("Expected an XML element");
        size_t start = pos;
        while (pos < src.size() &&
               ((src[pos] >= 'a' && src[pos] <= 'z') || (src[pos] >= 'A' && src[pos] <= 'Z')))
            pos++;
        if (pos == start)
            fail("Invalid element name");
        Tag tag{src.substr(start, pos - start), false};
        char16_t quote = 0;
        while (pos < src.size()) {
            char16_t c = src[pos++];
            if (quote) {
                if (c == quote)
                    quote = 0;
                continue;
            }
            if (c == '"' || c == '\'') {
                quote = c;
                continue;
            }
            if (c == '>') {
                tag.empty = pos >= 2 && src[pos - 2] == '/';
                return tag;
            }
            if (c == '<')
                fail("Malformed XML element");
        }
        fail("Unterminated XML element");
    }
    void close(const std::u16string &name) {
        skip();
        std::u16string tag = u"</" + name + u">";
        if (!begins(tag))
            fail("Mismatched XML closing tag");
        pos += tag.size();
    }
    NSString *content(const Tag &tag) {
        std::u16string out;
        if (!tag.empty) {
            while (pos < src.size() && !begins(u"</")) {
                if (begins(u"<![CDATA[")) {
                    pos += 9;
                    auto end = src.find(u"]]>", pos);
                    if (end == src.npos)
                        fail("Unterminated CDATA");
                    out.append(src, pos, end - pos);
                    pos = end + 3;
                    continue;
                }
                if (begins(u"<!--")) {
                    through(u"-->");
                    continue;
                }
                char16_t c = src[pos++];
                if (c == '<')
                    fail("Nested content in property-list scalar");
                if (c != '&') {
                    out.push_back(c);
                    continue;
                }
                auto stop = src.find(u';', pos);
                if (stop == src.npos)
                    fail("Unterminated XML entity");
                auto entity = src.substr(pos, stop - pos);
                pos = stop + 1;
                if (entity == u"amp")
                    out.push_back('&');
                else if (entity == u"lt")
                    out.push_back('<');
                else if (entity == u"gt")
                    out.push_back('>');
                else if (entity == u"quot")
                    out.push_back('"');
                else if (entity == u"apos")
                    out.push_back('\'');
                else if (entity.size() > 1 && entity[0] == '#') {
                    unsigned base = entity[1] == 'x' ? 16 : 10;
                    size_t i = base == 16 ? 2 : 1;
                    uint32_t value = 0;
                    if (i == entity.size())
                        fail("Empty character reference");
                    for (; i < entity.size(); i++) {
                        int d = hex(entity[i]);
                        if (d < 0 || (unsigned)d >= base || value > 0x10ffff / base)
                            fail("Invalid character reference");
                        value = value * base + d;
                    }
                    scalar(out, value);
                } else
                    fail("Unknown XML entity");
            }
            close(tag.name);
        }
        return string(out);
    }
    id element(unsigned depth) {
        if (depth > 512)
            fail("Property-list nesting limit exceeded");
        auto tag = open();
        if (tag.name == u"dict") {
            NSMutableDictionary *d = [NSMutableDictionary dictionary];
            if (!tag.empty) {
                for (;;) {
                    skip();
                    if (begins(u"</"))
                        break;
                    auto key = open();
                    if (key.name != u"key")
                        fail("Expected property-list key");
                    NSString *name = content(key);
                    d[name] = element(depth + 1);
                }
                close(tag.name);
            }
            return dictResult(d, options);
        }
        if (tag.name == u"array") {
            NSMutableArray *a = [NSMutableArray array];
            if (!tag.empty) {
                for (;;) {
                    skip();
                    if (begins(u"</"))
                        break;
                    [a addObject:element(depth + 1)];
                }
                close(tag.name);
            }
            return arrayResult(a, options);
        }
        NSString *s = content(tag);
        if (tag.name == u"string")
            return leaf(s, options == 2);
        if (tag.name == u"data") {
            NSMutableString *encoded = [NSMutableString string];
            for (unichar c : units(s))
                if (!whitespace(c))
                    [encoded appendString:[NSString stringWithCharacters:&c length:1]];
            NSData *d = [[[NSData alloc] initWithBase64EncodedString:encoded
                                                             options:(NSDataBase64DecodingOptions)0] autorelease];
            if (!d)
                fail("Invalid plist Base64");
            return options == 2 ? [[d mutableCopy] autorelease] : d;
        }
        if (tag.name == u"true" || tag.name == u"false") {
            if (s.length)
                fail("Invalid boolean");
            return tag.name == u"true" ? @YES : @NO;
        }
        if (tag.name == u"date")
            return parseDate(s);
        if (tag.name == u"integer" || tag.name == u"real") {
            std::u16string u = units(s);
            size_t a = u.find_first_not_of(u" \t\n\r"), z = u.find_last_not_of(u" \t\n\r");
            if (a == u.npos)
                fail("Empty number");
            std::string numeric(u.begin() + a, u.begin() + z + 1);
            if (tag.name == u"integer") {
                size_t i = numeric[0] == '-' || numeric[0] == '+';
                if (i == numeric.size())
                    fail("Invalid integer");
                for (; i < numeric.size(); i++)
                    if (numeric[i] < '0' || numeric[i] > '9')
                        fail("Invalid integer");
            }
            if (tag.name == u"real" && numeric == "nan")
                return @(NAN);
            if (tag.name == u"real" && (numeric == "+infinity" || numeric == "infinity"))
                return @(INFINITY);
            if (tag.name == u"real" && numeric == "-infinity")
                return @(-INFINITY);
            return number(numeric, tag.name == u"real");
        }
        fail("Unsupported XML property-list tag");
    }

  public:
    XMLReader(NSString *text, NSUInteger opts) : src(units(text)), options(opts) {}
    id read() {
        skip();
        id value;
        if (begins(u"<plist")) {
            Tag wrapper = open();
            if (wrapper.empty || wrapper.name != u"plist")
                fail("Invalid plist wrapper");
            value = element(0);
            close(wrapper.name);
        } else
            value = element(0);
        skip();
        if (pos != src.size())
            fail("Extra XML content");
        return value;
    }
};
class XMLWriter {
    std::u16string out;
    std::unordered_set<id> path;
    void ascii(const std::string &s) {
        out.append(s.begin(), s.end());
    }
    void escaped(NSString *s) {
        for (char16_t c : units(s)) {
            if (c == '&')
                out += u"&amp;";
            else if (c == '<')
                out += u"&lt;";
            else if (c == '>')
                out += u"&gt;";
            else if (c == '\r')
                out += u"&#13;";
            else if (c < 32 && c != '\t' && c != '\n')
                fail("Control character cannot be represented in XML");
            else
                out.push_back(c);
        }
    }
    void value(id o) {
        if ([o isKindOfClass:NSString.class]) {
            out += u"<string>";
            escaped(o);
            out += u"</string>";
        } else if ([o isKindOfClass:NSNumber.class]) {
            NSNumber *n = o;
            if ([n mineIsBoolean]) {
                out += n.boolValue ? u"<true/>" : u"<false/>";
                return;
            }
            bool real = n.objCType[0] == 'f' || n.objCType[0] == 'd';
            out += real ? u"<real>" : u"<integer>";
            if (real && !std::isfinite(n.doubleValue))
                ascii(std::isnan(n.doubleValue) ? "nan"
                      : n.doubleValue < 0       ? "-infinity"
                                                : "+infinity");
            else
                ascii(numericText(n, real));
            out += real ? u"</real>" : u"</integer>";
        } else if ([o isKindOfClass:NSDate.class]) {
            out += u"<date>";
            ascii(dateText(o));
            out += u"</date>";
        } else if ([o isKindOfClass:NSData.class]) {
            out += u"<data>";
            out += units([o base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)0]);
            out += u"</data>";
        } else if ([o isKindOfClass:NSArray.class]) {
            OnPath visit(path, o);
            out += u"<array>";
            for (id item in o)
                value(item);
            out += u"</array>";
        } else if ([o isKindOfClass:NSDictionary.class]) {
            OnPath visit(path, o);
            out += u"<dict>";
            NSArray *keys = [o allKeys];
            for (id key in keys)
                if (![key isKindOfClass:NSString.class])
                    fail("Keys must be strings");
            for (NSString *key in [keys sortedArrayUsingSelector:@selector(compare:)]) {
                out += u"<key>";
                escaped(key);
                out += u"</key>";
                value([o objectForKey:key]);
            }
            out += u"</dict>";
        } else if ([o isKindOfClass:MinePlistUID.class])
            value(@{@"CF$UID" : @([(MinePlistUID *)o value])});
        else
            fail("Unsupported property-list object");
    }

  public:
    NSData *write(id root) {
        out = u"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD "
              u"PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist "
              u"version=\"1.0\">\n";
        value(root);
        out += u"\n</plist>\n";
        NSData *d = [string(out) dataUsingEncoding:NSUTF8StringEncoding];
        if (!d)
            fail("Invalid Unicode string");
        return d;
    }
};
class OpenStep {
    std::u16string text;
    size_t at = 0;
    NSUInteger options;
    bool has(std::u16string_view s) const {
        return text.compare(at, s.size(), s) == 0;
    }
    void skip() {
        for (;;) {
            while (at < text.size() && whitespace(text[at]))
                at++;
            if (has(u"//")) {
                auto e = text.find_first_of(u"\r\n", at);
                at = e == text.npos ? text.size() : e;
            } else if (has(u"/*")) {
                auto e = text.find(u"*/", at + 2);
                if (e == text.npos)
                    fail("Unterminated property-list comment");
                at = e + 2;
            } else
                break;
        }
    }
    bool take(char16_t c) {
        skip();
        if (at < text.size() && text[at] == c) {
            at++;
            return true;
        }
        return false;
    }
    void need(char16_t c) {
        if (!take(c))
            fail("Unexpected OpenStep property-list token");
    }
    NSString *token() {
        skip();
        std::u16string s;
        if (take('"')) {
            bool end = false;
            while (at < text.size()) {
                char16_t c = text[at++];
                if (c == '"') {
                    end = true;
                    break;
                }
                if (c == '\\') {
                    if (at == text.size())
                        fail("Truncated string escape");
                    c = text[at++];
                    if (c == 'n')
                        c = '\n';
                    else if (c == 't')
                        c = '\t';
                    else if (c == 'r')
                        c = '\r';
                    else if (c == 'U' || c == 'u') {
                        unsigned value = 0;
                        for (int k = 0; k < 4; k++) {
                            if (at == text.size())
                                fail("Truncated Unicode escape");
                            int d = hex(text[at++]);
                            if (d < 0)
                                fail("Invalid Unicode escape");
                            value = value * 16 + d;
                        }
                        c = value;
                    } else if (c >= '0' && c <= '7') {
                        unsigned v = c - '0';
                        for (int k = 1;
                             k < 3 && at < text.size() && text[at] >= '0' && text[at] <= '7'; k++)
                            v = v * 8 + text[at++] - '0';
                        c = v;
                    }
                }
                s.push_back(c);
            }
            if (!end)
                fail("Unterminated OpenStep string");
        } else {
            size_t start = at;
            while (at < text.size() && !whitespace(text[at]) &&
                   std::u16string_view(u"(){}=;,<>").find(text[at]) == std::u16string_view::npos)
                at++;
            if (at == start)
                fail("Expected OpenStep token");
            s = text.substr(start, at - start);
        }
        return leaf(string(s), options == 2);
    }
    id value(unsigned depth) {
        if (depth > 512)
            fail("Property-list nesting limit exceeded");
        if (take('{')) {
            auto *d = [NSMutableDictionary dictionary];
            while (!take('}')) {
                NSString *key = token();
                need('=');
                d[key] = value(depth + 1);
                need(';');
            }
            return dictResult(d, options);
        }
        if (take('(')) {
            auto *list = [NSMutableArray array];
            while (!take(')')) {
                [list addObject:value(depth + 1)];
                if (!take(',')) {
                    need(')');
                    break;
                }
            }
            return arrayResult(list, options);
        }
        if (take('<')) {
            std::vector<uint8_t> bytes;
            int high = -1;
            while (!take('>')) {
                if (at == text.size())
                    fail("Unterminated hex data");
                int d = hex(text[at++]);
                if (d < 0)
                    fail("Invalid hex data");
                if (high < 0)
                    high = d;
                else {
                    bytes.push_back(high * 16 + d);
                    high = -1;
                }
            }
            if (high >= 0)
                fail("Odd number of hex digits");
            return [(options == 2 ? NSMutableData.class : NSData.class) dataWithBytes:bytes.data()
                                                                               length:bytes.size()];
        }
        return token();
    }

  public:
    OpenStep(NSString *s, NSUInteger opts) : text(units(s)), options(opts) {}
    id read() {
        skip();
        if (at == text.size())
            return dictResult([NSMutableDictionary dictionary], options);
        id first = value(0);
        skip();
        if (at == text.size())
            return first;
        if (![first isKindOfClass:NSString.class])
            fail("Extra OpenStep content");
        auto *d = [NSMutableDictionary dictionary];
        id key = first;
        for (;;) {
            need('=');
            d[key] = value(0);
            need(';');
            skip();
            if (at == text.size())
                break;
            key = token();
        }
        return dictResult(d, options);
    }
};
bool xmlDocument(NSString *s) {
    auto u = units(s);
    size_t i = u.find_first_not_of(u" \t\r\n");
    if (i == u.npos || u[i] != '<' || i + 1 == u.size())
        return false;
    for (auto prefix : {u"<?", u"<!", u"<plist", u"<array", u"<dict", u"<string", u"<integer",
                        u"<real", u"<date", u"<data", u"<true", u"<false"})
        if (!u.compare(i, std::char_traits<char16_t>::length(prefix), prefix))
            return true;
    return false;
}
} // namespace
@implementation NSPropertyListSerialization
+ (id)propertyListWithData:(NSData *)data
                   options:(NSUInteger)opts
                    format:(NSPropertyListFormat *)format
                     error:(NSError **)error {
    if (!data)
        mineRaise(NSInvalidArgumentException, @"Missing property-list data");
    try {
        NSPropertyListFormat kind;
        id result;
        if (data.length >= 8 && !memcmp(data.bytes, "bplist00", 8)) {
            kind = NSPropertyListBinaryFormat_v1_0;
            result = BinaryReader(data, opts).read();
        } else {
            NSString *text = decoded(data);
            if (xmlDocument(text)) {
                kind = NSPropertyListXMLFormat_v1_0;
                // Native XML decoding retains mutable containers for option 0.
                // Binary and OpenStep decoders have separate mutability rules.
                result = XMLReader(text, opts == NSPropertyListImmutable
                    ? NSPropertyListMutableContainers : opts).read();
            } else {
                kind = NSPropertyListOpenStepFormat;
                result = OpenStep(text, opts).read();
            }
        }
        if (format)
            *format = kind;
        return result;
    } catch (const Failure &e) {
        report(error, e, 3840);
        return nil;
    }
}
+ (NSData *)dataWithPropertyList:(id)root
                          format:(NSPropertyListFormat)kind
                         options:(NSUInteger)opts
                           error:(NSError **)error {
    try {
        if (kind == NSPropertyListBinaryFormat_v1_0)
            return BinaryWriter().write(root);
        if (kind == NSPropertyListXMLFormat_v1_0)
            return XMLWriter().write(root);
        fail("Unsupported property-list output format");
    } catch (const Failure &e) {
        report(error, e, 3851);
        return nil;
    }
}
+ (BOOL)propertyList:(id)plist isValidForFormat:(NSPropertyListFormat)kind {
    return [self dataWithPropertyList:plist format:kind options:0 error:NULL] != nil;
}
+ (NSData *)dataFromPropertyList:(id)root
                          format:(NSPropertyListFormat)kind
                errorDescription:(NSString **)desc {
    NSError *error = nil;
    NSData *d = [self dataWithPropertyList:root format:kind options:0 error:&error];
    if (!d && desc)
        *desc = [error.localizedDescription copy];
    return d;
}
+ (id)propertyListFromData:(NSData *)data
          mutabilityOption:(NSUInteger)opts
                    format:(NSPropertyListFormat *)kind
          errorDescription:(NSString **)desc {
    NSError *error = nil;
    id result = [self propertyListWithData:data options:opts format:kind error:&error];
    if (!result && desc)
        *desc = [error.localizedDescription copy];
    return result;
}
@end
