/* SPDX-License-Identifier: MIT -- NIBArchive v1 tables, decoded into the keyed object graph. */
#pragma once
#import "MinePlist.h"
#import "MineSerialization.hpp"
#include <algorithm>
#include <array>
namespace mine::nib {
using mine::serialization::fail;
class Reader {
    const uint8_t *bytes;
    size_t length;
    struct Section {
        uint32_t count, offset;
        size_t end;
    };
    struct Cursor {
        const uint8_t *pos, *end;
        const uint8_t *take(size_t n) {
            if (n > size_t(end - pos))
                fail("Truncated nib table");
            auto p = pos;
            pos += n;
            return p;
        }
        uint64_t integer(unsigned n) {
            const auto *p = take(n);
            uint64_t v = 0;
            for (unsigned i = 0; i < n; i++)
                v |= (uint64_t)p[i] << (8 * i);
            return v;
        }
        uint32_t varint() {
            uint32_t value = 0;
            for (unsigned shift = 0; shift <= 28; shift += 7) {
                auto c = integer(1);
                if (shift == 28 && (c & 0x70))
                    break;
                value |= uint32_t(c & 127) << shift;
                if (c & 128)
                    return value;
            }
            fail("Invalid nib integer");
        }
        NSString *string(size_t n, bool trailingNul) {
            auto p = take(n);
            if (trailingNul && n && p[n - 1] == 0)
                n--;
            if (!n || memchr(p, 0, n))
                fail("Invalid nib name");
            auto s = [[[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding]
                autorelease];
            if (!s)
                fail("Invalid nib name encoding");
            return s;
        }
    };
    std::array<Section, 4> sections;
    Cursor cursor(size_t i) {
        auto s = sections[i];
        return {bytes + s.offset, bytes + s.end};
    }
    id value(Cursor &c, const uint32_t objects) {
        auto t = c.integer(1);
        switch (t) {
        case 0:
            return @((int8_t)c.integer(1));
        case 1:
            return @((int16_t)c.integer(2));
        case 2:
            return @((int32_t)c.integer(4));
        case 3:
            return @((int64_t)c.integer(8));
        case 4:
            return @NO;
        case 5:
            return @YES;
        case 6: {
            uint32_t bits = c.integer(4);
            float v;
            memcpy(&v, &bits, 4);
            return @(v);
        }
        case 7: {
            uint64_t bits = c.integer(8);
            double v;
            memcpy(&v, &bits, 8);
            return @(v);
        }
        case 8: {
            size_t n = c.varint();
            return [NSData dataWithBytes:c.take(n) length:n];
        }
        case 9:
            return [MinePlistUID uid:0];
        case 10: {
            uint64_t index = c.integer(4);
            if (index >= objects)
                fail("Invalid nib object reference");
            return [MinePlistUID uid:index + 1];
        }
        default:
            fail("Unknown nib value type");
        }
    }

  public:
    explicit Reader(NSData *data) : bytes((const uint8_t *)data.bytes), length(data.length) {
        if (length < 50 || memcmp(bytes, "NIBArchive", 10))
            fail("Invalid nib header");
        Cursor h{bytes + 10, bytes + 50};
        if (h.integer(4) != 1)
            fail("Unsupported nib archive version");
        h.integer(4);
        for (auto &s : sections) {
            s.count = h.integer(4);
            s.offset = h.integer(4);
            s.end = length;
            if (s.offset < 50 || s.offset > length)
                fail("Invalid nib table offset");
        }
        for (auto &s : sections) {
            for (auto &other : sections)
                if (other.offset > s.offset)
                    s.end = std::min(s.end, (size_t)other.offset);
            if (s.count > s.end - s.offset)
                fail("Invalid nib table count");
        }
    }
    NSDictionary *read() {
        const auto objects = sections[0].count, keys = sections[1].count,
                   values = sections[2].count, classes = sections[3].count;
        if (!objects)
            fail("Empty nib object table");
        NSMutableArray *names = [NSMutableArray arrayWithCapacity:keys],
                       *types = [NSMutableArray arrayWithCapacity:classes];
        auto k = cursor(1);
        for (uint32_t i = 0; i < keys; i++)
            [names addObject:k.string(k.varint(), false)];
        auto ty = cursor(3);
        for (uint32_t i = 0; i < classes; i++) {
            auto n = ty.varint(), extra = ty.varint();
            ty.take((size_t)extra * 4);
            [types addObject:ty.string(n, true)];
        }
        struct Field {
            uint32_t key;
            id data;
        };
        std::vector<Field> fields;
        fields.reserve(values);
        auto v = cursor(2);
        for (uint32_t i = 0; i < values; i++) {
            uint32_t name = v.varint();
            if (name >= keys)
                fail("Invalid nib field name");
            fields.push_back({name, value(v, objects)});
        }
        NSMutableArray *table = [NSMutableArray arrayWithObject:@"$null"];
        auto obj = cursor(0);
        NSDictionary *top = nil;
        for (uint32_t i = 0; i < objects; i++) {
            auto type = obj.varint(), start = obj.varint(), count = obj.varint();
            if (type >= classes || start > values || count > values - start)
                fail("Invalid nib object fields");
            NSMutableDictionary *d = [NSMutableDictionary dictionary];
            NSMutableArray *unnamed = [NSMutableArray array];
            for (uint32_t j = 0; j < count; j++) {
                auto &f = fields[start + j];
                NSString *key = names[f.key];
                if ([key isEqual:@"UINibEncoderEmptyKey"])
                    [unnamed addObject:f.data];
                else
                    [d setObject:f.data forKey:key];
            }
            if (unnamed.count) {
                NSString *name=types[type];
                if ([name isEqual:@"NSDictionary"] || [name isEqual:@"NSMutableDictionary"]) {
                    if (unnamed.count%2) fail("Unpaired inline nib dictionary entry");
                    NSMutableArray *keys=[NSMutableArray arrayWithCapacity:unnamed.count/2];
                    NSMutableArray *values=[NSMutableArray arrayWithCapacity:unnamed.count/2];
                    for (NSUInteger n=0;n<unnamed.count;n+=2) {
                        [keys addObject:unnamed[n]];
                        [values addObject:unnamed[n+1]];
                    }
                    d[@"NS.keys"]=keys;
                    d[@"NS.objects"]=values;
                } else d[@"NS.objects"]=unnamed;
            }
            if (!i)
                top = [[d copy] autorelease];
            [d setObject:[MinePlistUID uid:(uint64_t)objects + 1 + type] forKey:@"$class"];
            [table addObject:d];
        }
        for (NSString *name in types)
            [table addObject:@{@"$classname" : name, @"$classes" : @[ name ]}];
        return @{@"$archiver" : @"NSKeyedArchiver", @"$objects" : table, @"$top" : top};
    }
};
} // namespace mine::nib
