/* SPDX-License-Identifier: MIT */
#include <JavaScriptCore/JavaScript.h>
#include <stdatomic.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "JavaScriptCore check failed at line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static JSValueRef evaluate(JSContextRef context, const char *text, JSValueRef *exception) {
    JSStringRef script = JSStringCreateWithUTF8CString(text);
    JSValueRef value = JSEvaluateScript(context, script, NULL, NULL, 1, exception);
    JSStringRelease(script);
    return value;
}

static JSValueRef nativeSum(JSContextRef context, JSObjectRef function, JSObjectRef receiver,
                            size_t count, const JSValueRef values[], JSValueRef *exception) {
    if (!function || !receiver || !count) {
        JSStringRef message = JSStringCreateWithUTF8CString("missing callback arguments");
        *exception = JSValueMakeString(context, message);
        JSStringRelease(message);
        return NULL;
    }
    double sum = 0;
    for (size_t i = 0; i < count; ++i) {
        sum += JSValueToNumber(context, values[i], exception);
        if (*exception) return NULL;
    }
    return JSValueMakeNumber(context, sum);
}

static void extraPropertyNames(JSContextRef context, JSObjectRef object,
                               JSPropertyNameAccumulatorRef list) {
    (void)context;
    if (JSObjectGetPrivate(object) != (void *)2) return;
    JSStringRef key = JSStringCreateWithUTF8CString("fromCallback");
    JSPropertyNameAccumulatorAddName(list, key);
    JSStringRelease(key);
}

static int classAndGroup(void) {
    JSContextGroupRef group = JSContextGroupCreate();
    CHECK(group);
    JSGlobalContextRef first = JSGlobalContextCreateInGroup(group, NULL);
    JSGlobalContextRef second = JSGlobalContextCreateInGroup(group, NULL);
    JSContextGroupRelease(group);
    CHECK(first && second);
    CHECK(JSContextGetGroup(first) == group && JSContextGetGroup(second) == group);
    JSClassDefinition def = kJSClassDefinitionEmpty;
    def.className = "MineClassFixture";
    def.getPropertyNames = extraPropertyNames;
    JSClassRef klass = JSClassCreate(&def);
    CHECK(klass);
    JSObjectRef object = JSObjectMake(first, klass, (void *)1);
    CHECK(object && JSObjectGetPrivate(object) == (void *)1);
    CHECK(JSObjectSetPrivate(object, (void *)2));
    CHECK(JSValueIsObjectOfClass(second, object, klass));
    JSClassRelease(klass);
    JSValueProtect(first, object);
    JSGlobalContextRelease(first);
    JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(second, object);
    CHECK(names && JSPropertyNameArrayGetCount(names) == 1);
    JSStringRef name = JSPropertyNameArrayGetNameAtIndex(names, 0);
    CHECK(name && JSStringIsEqualToUTF8CString(name, "fromCallback"));
    JSStringRetain(name);
    JSPropertyNameArrayRelease(names);
    CHECK(JSStringIsEqualToUTF8CString(name, "fromCallback"));
    JSStringRelease(name);
    JSValueUnprotect(second, object);
    JSGlobalContextRelease(second);
    return 0;
}

static _Alignas(8) uint8_t externalBytes[] = {3, 5, 8, 13};
static atomic_uint externalReleases;

static void releaseExternalBytes(void *bytes, void *hint) {
    if (bytes == externalBytes && hint == &externalReleases)
        atomic_fetch_add(&externalReleases, 1);
}

static int externalArrayBuffer(void) {
    JSGlobalContextRef context = JSGlobalContextCreate(NULL);
    CHECK(context);
    JSValueRef exception = NULL;
    JSObjectRef buffer = JSObjectMakeArrayBufferWithBytesNoCopy(
        context, externalBytes, sizeof(externalBytes), releaseExternalBytes, &externalReleases, &exception);
    CHECK(buffer && !exception);
    CHECK(JSObjectGetArrayBufferByteLength(context, buffer, &exception) == sizeof(externalBytes));
    CHECK(JSObjectGetArrayBufferBytesPtr(context, buffer, &exception) == externalBytes && !exception);
    JSStringRef name = JSStringCreateWithUTF8CString("externalBuffer");
    JSObjectSetProperty(context, JSContextGetGlobalObject(context), name, buffer, 0, &exception);
    JSStringRelease(name);
    CHECK(!exception);
    externalBytes[1] = 29;
    JSValueRef result = evaluate(context, "let view = new Uint8Array(externalBuffer); view[2] = 37; view[1]", &exception);
    CHECK(result && !exception && JSValueToNumber(context, result, NULL) == 29 && externalBytes[2] == 37);
    CHECK(atomic_load(&externalReleases) == 0);
    JSGlobalContextRelease(context);
    CHECK(atomic_load(&externalReleases) == 1);
    return 0;
}

int main(void) {
    CHECK(externalArrayBuffer() == 0);
    JSGlobalContextRef context = JSGlobalContextCreate(NULL);
    CHECK(context);
    CHECK(JSContextGetGlobalContext(context) == context);
    JSContextGroupRef group = JSContextGroupRetain(JSContextGetGroup(context));
    CHECK(group);
    JSGlobalContextRef sibling = JSGlobalContextCreateInGroup(group, NULL);
    CHECK(sibling && JSContextGetGroup(sibling) == group);
    JSValueRef shared = JSValueMakeNumber(sibling, 17);
    CHECK(JSValueToNumber(context, shared, NULL) == 17);
    JSGlobalContextRelease(sibling);
    JSContextGroupRelease(group);
    JSGlobalContextRef retained = JSGlobalContextRetain(context);
    CHECK(retained == context);
    JSGlobalContextRelease(retained);

    const UniChar contextName[] = {'M', 'i', 'n', 'e', ' ', 0x5b9e, 0x73b0};
    CFStringRef cfName = CFStringCreateWithCharacters(NULL, contextName,
                                                       sizeof(contextName) / sizeof(contextName[0]));
    CHECK(cfName);
    JSStringRef name = JSStringCreateWithCFString(cfName);
    CFRelease(cfName);
    CHECK(name && JSStringGetLength(name) == 7);
    const JSChar *units = JSStringGetCharactersPtr(name);
    CHECK(units && units[5] == 0x5b9e && units[6] == 0x73b0);
    JSGlobalContextSetName(context, name);
    JSStringRef copiedName = JSGlobalContextCopyName(context);
    CHECK(JSStringIsEqual(name, copiedName));
    JSStringRelease(copiedName);
    JSStringRelease(name);

    JSValueRef number = JSValueMakeNumber(context, -4.25);
    JSValueRef boolean = JSValueMakeBoolean(context, true);
    CHECK(JSValueGetType(context, number) == kJSTypeNumber);
    CHECK(JSValueToNumber(context, number, NULL) == -4.25);
    CHECK(JSValueIsBoolean(context, boolean) && JSValueToBoolean(context, boolean));
    CHECK(JSValueIsUndefined(context, JSValueMakeUndefined(context)));
    CHECK(JSValueIsNull(context, JSValueMakeNull(context)));

    JSValueRef exception = NULL;
    JSObjectRef buffer = (JSObjectRef)evaluate(context,
        "globalThis.fixture = new Uint8Array([3, 5, 8]); fixture.buffer", &exception);
    CHECK(buffer && !exception && JSObjectGetArrayBufferByteLength(context, buffer, &exception) == 3 && !exception);
    uint8_t *bytes = JSObjectGetArrayBufferBytesPtr(context, buffer, &exception);
    CHECK(bytes && !exception && bytes[0] == 3 && bytes[2] == 8);
    bytes[1] = 42;
    CHECK(JSValueToNumber(context, evaluate(context, "fixture[1]", &exception), NULL) == 42 && !exception);

    JSValueRef args[] = {number, boolean};
    JSObjectRef array = JSObjectMakeArray(context, 2, args, &exception);
    CHECK(array && !exception && JSValueIsArray(context, array));
    CHECK(JSValueIsStrictEqual(context, JSObjectGetPropertyAtIndex(context, array, 0, &exception),
                               number) && !exception);
    JSObjectSetPropertyAtIndex(context, array, 1, number, &exception);
    CHECK(JSValueIsStrictEqual(context, JSObjectGetPropertyAtIndex(context, array, 1, &exception),
                               number) && !exception);

    JSStringRef json = JSValueCreateJSONString(context, array, 0, &exception);
    CHECK(json && !exception && JSStringIsEqualToUTF8CString(json, "[-4.25,-4.25]"));
    JSValueRef parsed = JSValueMakeFromJSONString(context, json);
    CHECK(parsed && JSValueIsArray(context, parsed));
    JSStringRelease(json);
    json = JSStringCreateWithUTF8CString("{{ invalid");
    CHECK(!JSValueMakeFromJSONString(context, json));
    JSStringRelease(json);

    JSObjectRef object = JSObjectMake(context, NULL, NULL);
    JSObjectRef prototype = JSObjectMake(context, NULL, NULL);
    JSObjectSetPrototype(context, object, prototype);
    CHECK(JSObjectGetPrototype(context, object) == prototype);
    JSStringRef key = JSStringCreateWithUTF8CString("visible");
    JSObjectSetProperty(context, prototype, key, number, kJSPropertyAttributeDontDelete, &exception);
    CHECK(!exception && JSObjectHasProperty(context, object, key));
    CHECK(!JSObjectDeleteProperty(context, prototype, key, &exception) && !exception);
    CHECK(JSValueToNumber(context, JSObjectGetProperty(context, object, key, &exception), NULL) ==
          -4.25 && !exception);

    JSValueRef symbol = JSValueMakeSymbol(context, key);
    CHECK(JSValueIsSymbol(context, symbol));
    JSObjectSetPropertyForKey(context, object, symbol, array, kJSPropertyAttributeNone, &exception);
    CHECK(!exception && JSObjectHasPropertyForKey(context, object, symbol, &exception));
    CHECK(JSObjectGetPropertyForKey(context, object, symbol, &exception) == array && !exception);
    CHECK(JSObjectDeletePropertyForKey(context, object, symbol, &exception) && !exception);
    CHECK(!JSObjectHasPropertyForKey(context, object, symbol, &exception) && !exception);
    JSStringRelease(key);

    JSValueRef callable = evaluate(context,
        "(function (...values) { return this.visible + values.reduce((a,b) => a+b, 0); })",
        &exception);
    JSObjectRef function = JSValueToObject(context, callable, &exception);
    CHECK(function && !exception && JSObjectIsFunction(context, function));
    JSValueRef numbers[12];
    for (size_t i = 0; i < sizeof(numbers) / sizeof(numbers[0]); ++i)
        numbers[i] = JSValueMakeNumber(context, (double)i);
    JSValueRef total = JSObjectCallAsFunction(context, function, object,
                                              sizeof(numbers) / sizeof(numbers[0]), numbers, &exception);
    CHECK(total && !exception && JSValueToNumber(context, total, NULL) == 61.75);

    key = JSStringCreateWithUTF8CString("nativeSum");
    function = JSObjectMakeFunctionWithCallback(context, key, nativeSum);
    CHECK(function && JSObjectIsFunction(context, function));
    JSObjectSetProperty(context, JSContextGetGlobalObject(context), key, function, 0, &exception);
    JSStringRelease(key);
    total = evaluate(context, "nativeSum(3, 4, 5)", &exception);
    CHECK(total && !exception && JSValueToNumber(context, total, NULL) == 12);
    CHECK(!evaluate(context, "nativeSum()", &exception) && exception);
    JSStringRef nativeMessage = JSValueToStringCopy(context, exception, NULL);
    CHECK(nativeMessage && JSStringIsEqualToUTF8CString(nativeMessage, "missing callback arguments"));
    JSStringRelease(nativeMessage);
    exception = NULL;

    JSObjectRef constructor = JSValueToObject(context,
        evaluate(context, "(class { constructor(v) { this.v = v; } })", &exception), &exception);
    CHECK(constructor && !exception && JSObjectIsConstructor(context, constructor));
    JSObjectRef instance = JSObjectCallAsConstructor(context, constructor, 1, &number, &exception);
    CHECK(instance && !exception);
    CHECK(JSValueIsInstanceOfConstructor(context, instance, constructor, &exception) && !exception);

    function = JSValueToObject(context,
        evaluate(context, "(() => { throw new Error('guest-marker'); })", &exception), &exception);
    CHECK(function && !exception && !JSObjectCallAsFunction(context, function, NULL, 0, NULL, &exception));
    CHECK(exception);
    JSStringRef message = JSValueToStringCopy(context, exception, NULL);
    CHECK(message && JSStringIsEqualToUTF8CString(message, "Error: guest-marker"));
    JSStringRelease(message);

    exception = NULL;
    JSObjectRef getter = JSValueToObject(context,
        evaluate(context, "({ get value() { throw 'property-error'; } })", &exception), &exception);
    CHECK(getter && !exception);
    key = JSStringCreateWithUTF8CString("value");
    CHECK(!JSObjectGetProperty(context, getter, key, &exception) && exception);
    message = JSValueToStringCopy(context, exception, NULL);
    CHECK(message && JSStringIsEqualToUTF8CString(message, "property-error"));
    JSStringRelease(message);
    JSStringRelease(key);

    JSGlobalContextRelease(context);
    CHECK(classAndGroup() == 0);
    puts("JavaScriptCore values, JSON, object properties, calls and exceptions passed");
    return 0;
}
