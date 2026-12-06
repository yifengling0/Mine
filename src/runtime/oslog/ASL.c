/* SPDX-License-Identifier: MIT */
#include <asl.h>
#include <errno.h>
#include <pthread.h>
#include <regex.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <unistd.h>

typedef struct ASLAttribute {
    struct ASLAttribute *next;
    char *key, *value;
    uint32_t operation;
} ASLAttribute;

struct mine_asl_object {
    ASLAttribute *attributes;
    unsigned references;
    uint32_t type, options;
    int filter;
    asl_object_t *messages;
    size_t count, cursor;
};

enum { StoredMessages = 128, StoredFieldBytes = 8192 };
static pthread_mutex_t storeLock = PTHREAD_MUTEX_INITIALIZER;
static asl_object_t store[StoredMessages];
static size_t storeHead, storeCount;

asl_object_t asl_new(uint32_t type) {
    if (type != ASL_TYPE_MSG && type != ASL_TYPE_QUERY && type != ASL_TYPE_CLIENT && type != ASL_TYPE_LIST) {
        errno = EINVAL;
        return NULL;
    }
    asl_object_t object = calloc(1, sizeof(*object));
    if (object) {
        object->type = type;
        object->references = 1;
        object->filter = ASL_FILTER_MASK_UPTO(ASL_LEVEL_NOTICE);
    }
    return object;
}
asl_object_t asl_retain(asl_object_t object) {
    if (object) __atomic_add_fetch(&object->references, 1, __ATOMIC_RELAXED);
    return object;
}
void asl_release(asl_object_t object) {
    if (!object || __atomic_sub_fetch(&object->references, 1, __ATOMIC_ACQ_REL)) return;
    ASLAttribute *attribute = object->attributes;
    while (attribute) {
        ASLAttribute *next = attribute->next;
        free(attribute->key); free(attribute->value); free(attribute);
        attribute = next;
    }
    for (size_t index = 0; index < object->count; ++index) asl_release(object->messages[index]);
    free(object->messages);
    free(object);
}
void asl_free(asl_object_t object) { asl_release(object); }
uint32_t asl_get_type(asl_object_t object) { return object ? object->type : ASL_TYPE_UNDEF; }

static ASLAttribute **findAttribute(asl_object_t object, const char *key) {
    ASLAttribute **slot = &object->attributes;
    while (*slot && strcmp((*slot)->key, key)) slot = &(*slot)->next;
    return slot;
}
static int setAttribute(asl_object_t object, const char *key, const char *value,
                        uint32_t operation, bool append) {
    if (!object || !key || !*key || object->type == ASL_TYPE_LIST) { errno = EINVAL; return -1; }
    char *owned = value ? strdup(value) : NULL;
    if (value && !owned) return -1;
    ASLAttribute **slot = findAttribute(object, key);
    if (append)
        while (*slot) slot = &(*slot)->next;
    ASLAttribute *attribute = *slot;
    if (!attribute) {
        attribute = calloc(1, sizeof(*attribute));
        if (!attribute || !(attribute->key = strdup(key))) { free(owned); free(attribute); return -1; }
        *slot = attribute;
    }
    free(attribute->value);
    attribute->value = owned;
    attribute->operation = operation;
    return 0;
}
int asl_set(asl_object_t object, const char *key, const char *value) {
    return setAttribute(object, key, value, ASL_QUERY_OP_EQUAL, false);
}
int asl_set_query(asl_object_t object, const char *key, const char *value, uint32_t operation) {
    const uint32_t modifiers = ASL_QUERY_OP_CASEFOLD | ASL_QUERY_OP_SUBSTRING |
                               ASL_QUERY_OP_NUMERIC | ASL_QUERY_OP_REGEX;
    unsigned comparison = operation & 0xf;
    if (!object || object->type != ASL_TYPE_QUERY || !comparison ||
        comparison > ASL_QUERY_OP_TRUE || (operation & ~(modifiers | 0xf))) {
        errno = EINVAL;
        return -1;
    }
    return setAttribute(object, key, value, operation, true);
}
int asl_unset(asl_object_t object, const char *key) {
    if (!object || !key || !*key) { errno = EINVAL; return -1; }
    ASLAttribute **slot = findAttribute(object, key), *attribute = *slot;
    if (attribute) {
        *slot = attribute->next;
        free(attribute->key); free(attribute->value); free(attribute);
    }
    return 0;
}
const char *asl_get(asl_object_t object, const char *key) {
    ASLAttribute *attribute = object && key ? *findAttribute(object, key) : NULL;
    return attribute ? attribute->value : NULL;
}
const char *asl_key(asl_object_t object, uint32_t index) {
    ASLAttribute *attribute = object ? object->attributes : NULL;
    while (attribute && index--) attribute = attribute->next;
    return attribute ? attribute->key : NULL;
}

static bool compareValue(const ASLAttribute *test, const ASLAttribute *actual) {
    const unsigned op = test->operation, comparison = op & 0xf;
    if (comparison == ASL_QUERY_OP_TRUE) return actual != NULL;
    const char *expected = test->value, *value = actual ? actual->value : NULL;
    if (!value || !expected) {
        return (comparison == ASL_QUERY_OP_EQUAL && actual && value == expected) ||
               (comparison == ASL_QUERY_OP_NOT_EQUAL && value != expected);
    }
    int order;
    if (op & ASL_QUERY_OP_REGEX) {
        regex_t expression;
        if (regcomp(&expression, expected, REG_EXTENDED | REG_NOSUB | (op & ASL_QUERY_OP_CASEFOLD ? REG_ICASE : 0)))
            return false;
        order = regexec(&expression, value, 0, NULL, 0) != 0;
        regfree(&expression);
    } else if (op & ASL_QUERY_OP_NUMERIC) {
        char *endValue, *endExpected;
        int oldError = errno;
        errno = 0;
        long long left = strtoll(value, &endValue, 10), right = strtoll(expected, &endExpected, 10);
        bool valid = !errno && endValue != value && endExpected != expected && !*endValue && !*endExpected;
        errno = oldError;
        if (!valid) return false;
        order = (left > right) - (left < right);
    } else {
        bool folded = op & ASL_QUERY_OP_CASEFOLD;
        unsigned side = op & ASL_QUERY_OP_SUBSTRING;
        size_t length = strlen(expected);
        if (side == ASL_QUERY_OP_SUBSTRING)
            order = !(folded ? strcasestr(value, expected) : strstr(value, expected));
        else if (side == ASL_QUERY_OP_PREFIX || side == ASL_QUERY_OP_SUFFIX) {
            size_t size = strlen(value);
            if (size < length) order = -1;
            else {
                const char *part = side == ASL_QUERY_OP_SUFFIX ? value + size - length : value;
                order = folded ? strncasecmp(part, expected, length) : strncmp(part, expected, length);
            }
        } else order = folded ? strcasecmp(value, expected) : strcmp(value, expected);
    }
    switch (comparison) {
        case ASL_QUERY_OP_EQUAL: return order == 0;
        case ASL_QUERY_OP_GREATER: return order > 0;
        case ASL_QUERY_OP_GREATER_EQUAL: return order >= 0;
        case ASL_QUERY_OP_LESS: return order < 0;
        case ASL_QUERY_OP_LESS_EQUAL: return order <= 0;
        case ASL_QUERY_OP_NOT_EQUAL: return order != 0;
        default: return false;
    }
}

static bool matches(asl_object_t entry, asl_object_t query) {
    for (const ASLAttribute *field = query ? query->attributes : NULL; field; field = field->next)
        if (!compareValue(field, *findAttribute(entry, field->key))) return false;
    return true;
}

static asl_object_t copyMessage(asl_object_t source, size_t remaining) {
    asl_object_t copy = asl_new(ASL_TYPE_MSG);
    if (!copy) return NULL;
    for (const ASLAttribute *field = source ? source->attributes : NULL; field; field = field->next) {
        size_t bytes = strlen(field->key) + 1 + (field->value ? strlen(field->value) + 1 : 0);
        if (bytes > remaining || asl_set(copy, field->key, field->value)) {
            asl_release(copy);
            return NULL;
        }
        remaining -= bytes;
    }
    return copy;
}

asl_object_t asl_search(asl_object_t source, asl_object_t query) {
    if ((query && query->type != ASL_TYPE_QUERY && query->type != ASL_TYPE_MSG) ||
        (source && source->type != ASL_TYPE_CLIENT && source->type != ASL_TYPE_LIST &&
         source->type != ASL_TYPE_MSG)) {
        errno = EINVAL;
        return NULL;
    }
    asl_object_t result = asl_new(ASL_TYPE_LIST);
    if (!result) return NULL;
    bool global = !source || source->type == ASL_TYPE_CLIENT;
    asl_object_t snapshot[StoredMessages];
    size_t count;
    if (global) {
        pthread_mutex_lock(&storeLock);
        count = storeCount;
        for (size_t index = 0; index < count; ++index)
            snapshot[index] = asl_retain(store[(storeHead + index) % StoredMessages]);
        pthread_mutex_unlock(&storeLock);
    } else {
        count = source->type == ASL_TYPE_LIST ? source->count : 1;
    }
    if (count) result->messages = calloc(count, sizeof(*result->messages));
    for (size_t index = 0; index < count; ++index) {
        asl_object_t entry = global ? snapshot[index] : source->type == ASL_TYPE_LIST ? source->messages[index] : source;
        if (result->messages && matches(entry, query)) {
            asl_object_t item = global ? copyMessage(entry, SIZE_MAX) : asl_retain(entry);
            if (item) result->messages[result->count++] = item;
        }
        if (global) asl_release(entry);
    }
    if (result->count) return result;
    asl_release(result);
    return NULL;
}

asl_object_t asl_next(asl_object_t list) {
    if (!list || list->type != ASL_TYPE_LIST || list->cursor >= list->count) return NULL;
    return list->messages[list->cursor++];
}
asl_object_t aslresponse_next(asl_object_t response) { return asl_next(response); }
void aslresponse_free(asl_object_t response) { asl_release(response); }
aslclient asl_open(const char *identity, const char *facility, uint32_t options) {
    aslclient client = asl_new(ASL_TYPE_CLIENT);
    if (!client) return NULL;
    if ((identity && asl_set(client, ASL_KEY_SENDER, identity)) ||
        (facility && asl_set(client, ASL_KEY_FACILITY, facility))) { asl_release(client); return NULL; }
    client->options = options;
    return client;
}
void asl_close(aslclient client) { asl_release(client); }
int asl_set_filter(aslclient client, int filter) {
    if (!client || client->type != ASL_TYPE_CLIENT) { errno = EINVAL; return -1; }
    return __atomic_exchange_n(&client->filter, filter, __ATOMIC_RELAXED);
}

static const char *messageAttribute(asl_object_t client, asl_object_t message, const char *key) {
    const char *attribute = asl_get(message, key);
    return attribute ? attribute : asl_get(client, key);
}
static void storeMessage(asl_object_t client, asl_object_t message, int level, const char *text) {
    size_t maxText = StoredFieldBytes / 2;
    if (text && strnlen(text, maxText + 1) > maxText) return;
    asl_object_t entry = copyMessage(message, StoredFieldBytes);
    if (!entry) return;
    const char *sender = messageAttribute(client, message, ASL_KEY_SENDER);
    const char *facility = messageAttribute(client, message, ASL_KEY_FACILITY);
    if ((sender && strnlen(sender, 513) > 512) || (facility && strnlen(facility, 513) > 512)) {
        asl_release(entry);
        return;
    }
    struct timespec now = {0};
    clock_gettime(CLOCK_REALTIME, &now);
    char seconds[32], nanoseconds[32], pid[32], priority[] = {(char)('0' + level), 0};
    snprintf(seconds, sizeof(seconds), "%lld", (long long)now.tv_sec);
    snprintf(nanoseconds, sizeof(nanoseconds), "%ld", now.tv_nsec);
    snprintf(pid, sizeof(pid), "%d", getpid());
    if (asl_set(entry, ASL_KEY_SENDER, sender ?: "app") ||
        asl_set(entry, ASL_KEY_FACILITY, facility ?: "user") ||
        asl_set(entry, ASL_KEY_MSG, text ?: "") || asl_set(entry, ASL_KEY_LEVEL, priority) ||
        asl_set(entry, ASL_KEY_TIME, seconds) || asl_set(entry, ASL_KEY_TIME_NSEC, nanoseconds) ||
        asl_set(entry, ASL_KEY_PID, pid)) {
        asl_release(entry);
        return;
    }
    pthread_mutex_lock(&storeLock);
    size_t slot = (storeHead + storeCount) % StoredMessages;
    asl_object_t replaced = store[slot];
    store[slot] = entry;
    if (storeCount == StoredMessages) storeHead = (storeHead + 1) % StoredMessages;
    else ++storeCount;
    pthread_mutex_unlock(&storeLock);
    asl_release(replaced);
}
static void formatASL(char *entry, size_t capacity, asl_object_t client, asl_object_t message, int level, const char *text) {
    const char *sender = messageAttribute(client, message, ASL_KEY_SENDER);
    const char *facility = messageAttribute(client, message, ASL_KEY_FACILITY);
    int written = snprintf(entry, capacity, "[mine.asl %s/%s level=%d] %s",
                           sender ?: "app", facility ?: "user", level, text ?: "");
    if (written < 0) { entry[0] = 0; return; }
    size_t length = (size_t)written;
    for (ASLAttribute *a = message ? message->attributes : NULL; a && length < capacity - 1; a = a->next) {
        if (strcmp(a->key, ASL_KEY_MSG) && strcmp(a->key, ASL_KEY_LEVEL) && strcmp(a->key, ASL_KEY_SENDER) &&
            strcmp(a->key, ASL_KEY_FACILITY) && strcmp(a->key, ASL_KEY_READ_UID) && strcmp(a->key, ASL_KEY_READ_GID)) {
            written = snprintf(entry + length, capacity - length, " %s=%s", a->key, a->value ?: "");
            if (written < 0) break;
            length += (size_t)written;
        }
    }
}
static int sendASL(asl_object_t client, asl_object_t message, int level, const char *text) {
    if (level < 0 || level > 7 || (client && client->type != ASL_TYPE_CLIENT) ||
        (message && message->type != ASL_TYPE_MSG)) { errno = EINVAL; return -1; }
    int filter = client ? __atomic_load_n(&client->filter, __ATOMIC_RELAXED) : ASL_FILTER_MASK_UPTO(ASL_LEVEL_NOTICE);
    bool localOutput = client && (client->options & ASL_OPT_STDERR);
    bool systemOutput = (filter & ASL_FILTER_MASK(level)) && !(client && (client->options & ASL_OPT_NO_REMOTE));
    const char *readUID = asl_get(message, ASL_KEY_READ_UID), *readGID = asl_get(message, ASL_KEY_READ_GID);
    if ((readUID && strcmp(readUID, "-1")) || (readGID && strcmp(readGID, "-1"))) {
        if (systemOutput && !localOutput) { errno = ENOTSUP; return -1; }
        systemOutput = false;
    }
    if (!localOutput && !systemOutput) return 0;
    char entry[8192];
    formatASL(entry, sizeof(entry), client, message, level, text);
    if (localOutput && fprintf(stderr, "%s\n", entry) < 0) return -1;
    if (systemOutput) {
        syslog(LOG_USER | level, "%s", entry);
        int saved = errno;
        storeMessage(client, message, level, text);
        errno = saved;
    }
    return 0;
}
int asl_send(asl_object_t client, asl_object_t message) {
    const char *priority = asl_get(message, ASL_KEY_LEVEL);
    int level = priority && priority[0] >= '0' && priority[0] <= '7' && !priority[1] ? priority[0] - '0' : ASL_LEVEL_NOTICE;
    if (!message) { errno = EINVAL; return -1; }
    return sendASL(client, message, level, asl_get(message, ASL_KEY_MSG));
}
int asl_vlog(asl_object_t client, asl_object_t message, int level, const char *format, va_list arguments) {
    if (!format) return sendASL(client, message, level, asl_get(message, ASL_KEY_MSG));
    char *text = NULL;
    if (vasprintf(&text, format, arguments) < 0) return -1;
    int result = sendASL(client, message, level, text);
    free(text);
    return result;
}
int asl_log(asl_object_t client, asl_object_t message, int level, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    int result = asl_vlog(client, message, level, format, arguments);
    va_end(arguments);
    return result;
}
