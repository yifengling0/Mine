/* SPDX-License-Identifier: MIT */
#include <arpa/inet.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <uuid/uuid.h>

/* Native fields in the Darwin libuuid ABI used by existing clients. */
struct uuid {
    uint32_t time_low;
    uint16_t time_mid;
    uint16_t time_hi_and_version;
    uint16_t clock_seq;
    uint8_t node[6];
};

_Static_assert(sizeof(struct uuid) == sizeof(uuid_t) && offsetof(struct uuid, node) == 10,
               "Darwin UUID field layout");

void uuid_pack(const struct uuid *fields, uuid_t bytes) {
    struct uuid network_order = *fields;
    network_order.time_low = htonl(fields->time_low);
    network_order.time_mid = htons(fields->time_mid);
    network_order.time_hi_and_version = htons(fields->time_hi_and_version);
    network_order.clock_seq = htons(fields->clock_seq);
    memcpy(bytes, &network_order, sizeof(network_order));
}

void uuid_unpack(const uuid_t bytes, struct uuid *fields) {
    struct uuid network_order;
    memcpy(&network_order, bytes, sizeof(network_order));
    *fields = network_order;
    fields->time_low = ntohl(network_order.time_low);
    fields->time_mid = ntohs(network_order.time_mid);
    fields->time_hi_and_version = ntohs(network_order.time_hi_and_version);
    fields->clock_seq = ntohs(network_order.clock_seq);
}

void uuid_clear(uuid_t id) {
    if (id)
        memset(id, 0, 16);
}
void uuid_copy(uuid_t dst, const uuid_t src) {
    if (dst && src)
        memcpy(dst, src, 16);
}
int uuid_compare(const uuid_t a, const uuid_t b) {
    if (!a || !b)
        return a ? 1 : b ? -1 : 0;
    return memcmp(a, b, 16);
}
int uuid_is_null(const uuid_t id) {
    static const unsigned char zero[16];
    return !id || memcmp(id, zero, 16) == 0;
}
void uuid_generate_random(uuid_t id) {
    if (!id)
        return;
    arc4random_buf(id, 16);
    id[6] = (unsigned char)((id[6] & 0x0f) | 0x40);
    id[8] = (unsigned char)((id[8] & 0x3f) | 0x80);
}
void uuid_generate(uuid_t id) { uuid_generate_random(id); }
void uuid_generate_time(uuid_t id) { uuid_generate_random(id); }
static int hex_nibble(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}
int uuid_parse(const char *text, uuid_t id) {
    static const unsigned skip[] = {8, 13, 18, 23};
    if (!text || !id || strlen(text) != 36)
        return -1;
    unsigned byte = 0;
    for (unsigned i = 0; text[i]; ++i) {
        unsigned s;
        for (s = 0; s < 4 && skip[s] != i; ++s) {}
        if (s < 4) {
            if (text[i] != '-')
                return -1;
            continue;
        }
        int hi = hex_nibble(text[i]), lo = hex_nibble(text[i + 1]);
        if (hi < 0 || lo < 0)
            return -1;
        id[byte++] = (unsigned char)((hi << 4) | lo);
        ++i;
    }
    return byte == 16 ? 0 : -1;
}
static void uuid_format(const uuid_t id, char *out, const char *digits) {
    unsigned o = 0, b = 0;
    for (unsigned i = 0; i < 16; ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10)
            out[o++] = '-';
        out[o++] = digits[id[b] >> 4];
        out[o++] = digits[id[b] & 15];
        ++b;
    }
    out[o] = 0;
}
void uuid_unparse_lower(const uuid_t id, char *out) {
    if (id && out)
        uuid_format(id, out, "0123456789abcdef");
}
void uuid_unparse_upper(const uuid_t id, char *out) {
    if (id && out)
        uuid_format(id, out, "0123456789ABCDEF");
}
void uuid_unparse(const uuid_t id, char *out) { uuid_unparse_lower(id, out); }
