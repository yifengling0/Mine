/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <net/ethernet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int hex_digit(unsigned char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static const char *parse_address(const char *text, struct ether_addr *address) {
    while (isspace((unsigned char)*text)) ++text;
    for (size_t i = 0; i < ETHER_ADDR_LEN; ++i) {
        int value = hex_digit((unsigned char)*text);
        if (value < 0) return NULL;
        ++text;
        int second = hex_digit((unsigned char)*text);
        if (second >= 0) {
            value = value * 16 + second;
            ++text;
        }
        address->ether_addr_octet[i] = (uint8_t)value;
        if (i + 1 < ETHER_ADDR_LEN && *text++ != ':') return NULL;
    }
    return text;
}

static const char *parse_line(const char *text, struct ether_addr *address, size_t *length) {
    const char *host = parse_address(text, address);
    if (!host || !isspace((unsigned char)*host)) return NULL;
    while (isspace((unsigned char)*host)) ++host;
    const char *end = host;
    while (*end && *end != '#' && !isspace((unsigned char)*end)) ++end;
    *length = (size_t)(end - host);
    return *length ? host : NULL;
}

char *ether_ntoa(const struct ether_addr *address) {
    static _Thread_local char representation[18];
    if (!address) { errno = EINVAL; return NULL; }
    const uint8_t *octet = address->ether_addr_octet;
    snprintf(representation, sizeof representation, "%x:%x:%x:%x:%x:%x",
             (unsigned)octet[0], (unsigned)octet[1], (unsigned)octet[2],
             (unsigned)octet[3], (unsigned)octet[4], (unsigned)octet[5]);
    return representation;
}

struct ether_addr *ether_aton(const char *text) {
    static _Thread_local struct ether_addr address;
    struct ether_addr parsed;
    const char *end = text ? parse_address(text, &parsed) : NULL;
    if (end) while (isspace((unsigned char)*end)) ++end;
    if (!end || *end) { errno = EINVAL; return NULL; }
    address = parsed;
    return &address;
}

int ether_line(const char *text, struct ether_addr *address, char *hostname) {
    if (!text || !address || !hostname) return 1;
    struct ether_addr parsed;
    size_t length;
    const char *name = parse_line(text, &parsed, &length);
    if (!name) return 1;
    memcpy(hostname, name, length);
    hostname[length] = '\0';
    *address = parsed;
    return 0;
}

static int lookup_ether(const char *hostname, const struct ether_addr *address,
                        char *found_name, struct ether_addr *found_address) {
    FILE *database = fopen("/etc/ethers", "r");
    if (!database) return 1;
    char *line = NULL;
    size_t capacity = 0;
    int status = 1;
    size_t hostname_length = hostname ? strlen(hostname) : 0;
    while (getline(&line, &capacity, database) >= 0) {
        struct ether_addr parsed;
        size_t length;
        const char *name = parse_line(line, &parsed, &length);
        if (!name) continue;
        if (hostname) {
            if (length != hostname_length || memcmp(name, hostname, length)) continue;
            *found_address = parsed;
        } else {
            if (memcmp(address, &parsed, sizeof parsed)) continue;
            memcpy(found_name, name, length);
            found_name[length] = '\0';
        }
        status = 0;
        break;
    }
    free(line);
    fclose(database);
    return status;
}

int ether_hostton(const char *hostname, struct ether_addr *address) {
    if (!hostname || !address) return 1;
    return lookup_ether(hostname, NULL, NULL, address);
}

int ether_ntohost(char *hostname, const struct ether_addr *address) {
    if (!hostname || !address) return 1;
    return lookup_ether(NULL, address, hostname, NULL);
}
