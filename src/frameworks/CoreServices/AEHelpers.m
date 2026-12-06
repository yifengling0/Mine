/* SPDX-License-Identifier: MIT -- descriptor syntax documented in Apple TN2045. */
#import <Foundation/Foundation.h>
#include <CoreServices/AEHelpers.h>
#include <CoreServices/Resources.h>
#include <ctype.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

@interface NSAppleEventDescriptor (MineTypedRecord)
- (NSAppleEventDescriptor *)mineRecordWithDescriptorType:(DescType)type;
@end

enum { badParameter = -50, coercionFailed = -1700, syntaxError = -1740 };
typedef struct {
    const char *start, *position;
    va_list arguments;
    AEBuildError error;
    int32_t status;
} Parser;

static id fail(Parser *parser, uint32_t error) {
    if (!parser->status) {
        parser->status = syntaxError;
        parser->error = (AEBuildError){error, (uint32_t)(parser->position - parser->start)};
    }
    return nil;
}
static unsigned char token(Parser *parser) {
    while (isspace((unsigned char)*parser->position)) ++parser->position;
    return (unsigned char)*parser->position;
}
static BOOL consume(Parser *parser, unsigned char value) {
    if (token(parser) != value) return NO;
    ++parser->position;
    return YES;
}
static BOOL identifier(Parser *parser, uint32_t *value) {
    const unsigned char first = token(parser);
    if (first != '\'' && !isalpha(first)) return NO;
    uint32_t code = 0;
    unsigned count = 0;
    const BOOL quoted = first == '\'';
    if (quoted) ++parser->position;
    while (*parser->position) {
        const unsigned char next = (unsigned char)*parser->position;
        if (quoted ? next == '\'' : isspace(next) || strchr("(){}[],:@~'\"$", next)) break;
        if (count < 4) code = code << 8 | next;
        ++count;
        ++parser->position;
    }
    if (quoted) {
        if (*parser->position != '\'') { fail(parser, aeBuildSyntaxMissingQuote); return NO; }
        ++parser->position;
    }
    for (; count < 4; ++count) code = code << 8 | ' ';
    *value = code;
    return YES;
}

static NSAppleEventDescriptor *bytesDescriptor(DescType type, const void *bytes, NSUInteger length) {
    return [NSAppleEventDescriptor descriptorWithDescriptorType:type bytes:bytes length:length];
}
static NSAppleEventDescriptor *integerDescriptor(Parser *parser, DescType type, int64_t value) {
    if (!type) type = value >= INT16_MIN && value <= INT16_MAX ? typeSInt16 : typeSInt32;
    if (type == typeSInt16 && value >= INT16_MIN && value <= INT16_MAX) {
        const int16_t number = (int16_t)value;
        return bytesDescriptor(type, &number, sizeof(number));
    }
    if ((type == typeSInt32 && value >= INT32_MIN && value <= INT32_MAX) ||
        (type == typeUInt32 && value >= 0 && value <= UINT32_MAX)) {
        const uint32_t number = (uint32_t)value;
        return bytesDescriptor(type, &number, sizeof(number));
    }
    if (type == typeSInt64) return bytesDescriptor(type, &value, sizeof(value));
    if (type == typeBoolean) return [NSAppleEventDescriptor descriptorWithBoolean:value != 0];
    if (type == typeIEEE32BitFloatingPoint) {
        const float number = (float)value;
        return bytesDescriptor(type, &number, sizeof(number));
    }
    if (type == typeIEEE64BitFloatingPoint) return [NSAppleEventDescriptor descriptorWithDouble:(double)value];
    parser->status = coercionFailed;
    return nil;
}

static NSAppleEventDescriptor *substitute(Parser *parser, DescType type) {
    ++parser->position;
    if (*parser->position == '@') {
        ++parser->position;
        if (!type) return fail(parser, aeBuildSyntaxUncoercedDoubleAt);
        Handle handle = va_arg(parser->arguments, Handle);
        const Size size = handle ? GetHandleSize(handle) : 0;
        return size >= 0 ? bytesDescriptor(type, handle ? *handle : NULL, (NSUInteger)size)
                         : fail(parser, aeBuildSyntaxBadData);
    }
    switch (type) {
    case 0: {
        const AEDesc *value = va_arg(parser->arguments, const AEDesc *);
        if (!value || value->descriptorType == typeNull) return [NSAppleEventDescriptor nullDescriptor];
        return value->dataHandle ? [[(id)value->dataHandle copy] autorelease] : fail(parser, aeBuildSyntaxBadDesc);
    }
    case typeBoolean: case typeSInt16: case typeSInt32:
        return integerDescriptor(parser, type, va_arg(parser->arguments, int));
    case typeUInt32: case typeType: case typeEnumerated: {
        const uint32_t value = va_arg(parser->arguments, uint32_t);
        return bytesDescriptor(type, &value, sizeof(value));
    }
    case typeSInt64: return integerDescriptor(parser, type, va_arg(parser->arguments, int64_t));
    case typeIEEE64BitFloatingPoint: return [NSAppleEventDescriptor descriptorWithDouble:va_arg(parser->arguments, double)];
    case typeIEEE32BitFloatingPoint: {
        const float value = (float)va_arg(parser->arguments, double);
        return bytesDescriptor(type, &value, sizeof(value));
    }
    case 'TEXT': case typeUTF8Text: {
        const char *string = va_arg(parser->arguments, const char *);
        return bytesDescriptor(type, string, string ? strlen(string) : 0);
    }
    default: {
        const Size size = va_arg(parser->arguments, Size);
        const void *bytes = va_arg(parser->arguments, const void *);
        return size >= 0 && (bytes || !size) ? bytesDescriptor(type, bytes, (NSUInteger)size)
                                             : fail(parser, aeBuildSyntaxBadData);
    }
    }
}

static NSAppleEventDescriptor *parseObject(Parser *, unsigned);
static BOOL parseRecord(Parser *parser, NSAppleEventDescriptor *record, BOOL event, unsigned depth) {
    const unsigned char end = event ? '\0' : '}';
    if (token(parser) == end) return YES;
    do {
        const BOOL optional = event && consume(parser, '~');
        uint32_t key;
        if (!identifier(parser, &key)) { fail(parser, aeBuildSyntaxNoKey); return NO; }
        if (!consume(parser, ':')) { fail(parser, aeBuildSyntaxNoColon); return NO; }
        NSAppleEventDescriptor *object = parseObject(parser, depth + 1);
        if (!object) return NO;
        if (!optional || object.descriptorType != typeNull) [record setDescriptor:object forKeyword:key];
    } while (consume(parser, ','));
    if (token(parser) == end) return YES;
    fail(parser, event ? aeBuildSyntaxNoEOF : aeBuildSyntaxNoCloseBrace);
    return NO;
}

static NSAppleEventDescriptor *parseData(Parser *parser, DescType type) {
    const unsigned char head = token(parser);
    if (head == '@') return substitute(parser, type);
    if (head == '"') {
        const char *start = ++parser->position;
        const char *last = strchr(start, '"');
        if (!last) return fail(parser, aeBuildSyntaxNoCloseString);
        parser->position = last + 1;
        return bytesDescriptor(type ?: 'TEXT', start, (NSUInteger)(last - start));
    }
    if (head == '$') {
        if (!type) return fail(parser, aeBuildSyntaxUncoercedHex);
        ++parser->position;
        NSMutableData *bytes = [NSMutableData data];
        int upper = -1;
        while (token(parser) && token(parser) != '$') {
            const unsigned char digit = (unsigned char)*parser->position++;
            const int value = digit >= '0' && digit <= '9' ? digit - '0' : tolower(digit) - 'a' + 10;
            if (!isxdigit(digit)) return fail(parser, aeBuildSyntaxBadHex);
            if (upper < 0) upper = value;
            else {
                const uint8_t byte = (uint8_t)(upper * 16 + value);
                [bytes appendBytes:&byte length:1];
                upper = -1;
            }
        }
        if (!consume(parser, '$')) return fail(parser, aeBuildSyntaxNoCloseHex);
        if (upper >= 0) return fail(parser, aeBuildSyntaxOddHex);
        return [NSAppleEventDescriptor descriptorWithDescriptorType:type data:bytes];
    }
    if (head == '-' || isdigit(head)) {
        if (head == '-' && !isdigit((unsigned char)parser->position[1])) return fail(parser, aeBuildSyntaxBadNegative);
        char *end;
        errno = 0;
        const int64_t value = strtoll(parser->position, &end, 10);
        parser->position = end;
        if (errno == ERANGE) { parser->status = coercionFailed; return nil; }
        return integerDescriptor(parser, type, value);
    }
    uint32_t code;
    if (identifier(parser, &code)) return bytesDescriptor(type ?: typeEnumerated, &code, sizeof(code));
    return fail(parser, head ? aeBuildSyntaxBadToken : aeBuildSyntaxBadEOF);
}

static NSAppleEventDescriptor *parseObject(Parser *parser, unsigned depth) {
    if (depth >= 128) return fail(parser, aeBuildSyntaxBadDesc);
    DescType type = 0;
    const char *start = parser->position;
    uint32_t specified;
    if (identifier(parser, &specified)) {
        const unsigned char next = token(parser);
        if (next == '(' || next == '[' || next == '{') type = specified;
    }
    if (parser->status) return nil;
    if (!type) parser->position = start;
    if (consume(parser, '(')) {
        if (consume(parser, ')')) return bytesDescriptor(type ?: typeNull, NULL, 0);
        NSAppleEventDescriptor *data = parseData(parser, type);
        if (!data) return nil;
        return consume(parser, ')') ? data : fail(parser, aeBuildSyntaxNoCloseParen);
    }
    if (consume(parser, '[')) {
        if (type && type != typeAEList) return fail(parser, aeBuildSyntaxCoercedList);
        NSAppleEventDescriptor *list = [NSAppleEventDescriptor listDescriptor];
        if (consume(parser, ']')) return list;
        do {
            NSAppleEventDescriptor *item = parseObject(parser, depth + 1);
            if (!item) return nil;
            [list insertDescriptor:item atIndex:0];
        } while (consume(parser, ','));
        return consume(parser, ']') ? list : fail(parser, aeBuildSyntaxNoCloseBracket);
    }
    if (consume(parser, '{')) {
        NSAppleEventDescriptor *record = [NSAppleEventDescriptor recordDescriptor];
        if (!parseRecord(parser, record, NO, depth) || !consume(parser, '}')) return nil;
        return type && type != typeAERecord ? [record mineRecordWithDescriptorType:type] : record;
    }
    return parseData(parser, 0);
}

int32_t vAEBuildDesc(AEDesc *result, AEBuildError *error, const char *format, va_list arguments) {
    if (error) *error = (AEBuildError){0};
    if (!result || !format) return badParameter;
    *result = (AEDesc){typeNull, NULL};
    @autoreleasepool {
        Parser parser = {.start = format, .position = format};
        va_copy(parser.arguments, arguments);
        NSAppleEventDescriptor *object = parseObject(&parser, 0);
        if (object && token(&parser)) { fail(&parser, aeBuildSyntaxNoEOF); object = nil; }
        va_end(parser.arguments);
        if (error) *error = parser.error;
        return object ? AEDuplicateDesc(object.aeDesc, result) : parser.status ?: syntaxError;
    }
}
int32_t AEBuildDesc(AEDesc *result, AEBuildError *error, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    const int32_t status = vAEBuildDesc(result, error, format, arguments);
    va_end(arguments);
    return status;
}
int32_t vAEBuildParameters(AEDesc *event, AEBuildError *error, const char *format, va_list arguments) {
    if (error) *error = (AEBuildError){0};
    if (!event || !event->dataHandle || event->descriptorType != typeAppleEvent || !format) return badParameter;
    @autoreleasepool {
        Parser parser = {.start = format, .position = format};
        va_copy(parser.arguments, arguments);
        NSAppleEventDescriptor *parameters = [NSAppleEventDescriptor recordDescriptor];
        const BOOL valid = parseRecord(&parser, parameters, YES, 0);
        va_end(parser.arguments);
        if (error) *error = parser.error;
        if (!valid) return parser.status ?: syntaxError;
        NSAppleEventDescriptor *target = (id)event->dataHandle;
        for (NSInteger index = 1; index <= parameters.numberOfItems; ++index)
            [target setParamDescriptor:[parameters descriptorAtIndex:index]
                            forKeyword:[parameters keywordForDescriptorAtIndex:index]];
        return 0;
    }
}
int32_t AEBuildParameters(AEDesc *event, AEBuildError *error, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    const int32_t status = vAEBuildParameters(event, error, format, arguments);
    va_end(arguments);
    return status;
}
int32_t vAEBuildAppleEvent(uint32_t eventClass, uint32_t eventID, DescType addressType, const void *address,
                          Size size, int16_t returnID, int32_t transactionID, AEDesc *result,
                          AEBuildError *error, const char *format, va_list arguments) {
    if (error) *error = (AEBuildError){0};
    if (!result) return badParameter;
    *result = (AEDesc){typeNull, NULL};
    if (size < 0 || (size && !address)) return badParameter;
    @autoreleasepool {
        NSAppleEventDescriptor *destination = bytesDescriptor(addressType, address, (NSUInteger)size);
        NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:eventClass eventID:eventID
                                            targetDescriptor:destination returnID:returnID transactionID:transactionID];
        if (!event) return -108;
        AEDesc reference = *event.aeDesc;
        const int32_t status = vAEBuildParameters(&reference, error, format ?: "", arguments);
        return status ? status : AEDuplicateDesc(event.aeDesc, result);
    }
}
int32_t AEBuildAppleEvent(uint32_t eventClass, uint32_t eventID, DescType addressType, const void *address,
                         Size size, int16_t returnID, int32_t transactionID, AEDesc *result,
                         AEBuildError *error, const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    const int32_t status = vAEBuildAppleEvent(eventClass, eventID, addressType, address, size, returnID,
                                             transactionID, result, error, format, arguments);
    va_end(arguments);
    return status;
}
