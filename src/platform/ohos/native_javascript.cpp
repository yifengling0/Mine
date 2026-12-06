// SPDX-License-Identifier: MIT
// Use the system JSVM for JavaScriptCore calls in a native Mine guest process.
#include <ark_runtime/jsvm.h>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <dlfcn.h>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace mine::ohos {
namespace {
struct String {
    std::u16string text;
    std::atomic<unsigned> references{1};
};

struct Context;
struct Group;

struct Value {
    JSVM_Ref holder = nullptr;
    Context *home = nullptr;
    unsigned protections = 0;
    bool retainedByContext = false;
};

using FunctionCallback = const Value *(*)(Context *, Value *, Value *, size_t,
                                          const Value *const *, const Value **);
struct NativeFunction {
    Context *context;
    FunctionCallback callback;
    Value *function = nullptr;
    JSVM_CallbackStruct binding{};
};

struct Context {
    Group *group;
    JSVM_Env env = nullptr;
    std::vector<std::unique_ptr<NativeFunction>> functions;
    std::u16string name;
    std::atomic<unsigned> references{1};

    explicit Context(Group *owner) : group(owner) {}
    ~Context();
};

struct Group {
    JSVM_VM vm = nullptr;
    std::recursive_mutex access;
    std::unordered_map<const Value *, std::unique_ptr<Value>> values;
    // Values and native callbacks may outlive their originating JSGlobalContextRef.
    std::vector<std::unique_ptr<Context>> contexts;
    std::atomic<unsigned> references{1};

    ~Group() {
        contexts.clear();
        if (vm) OH_JSVM_DestroyVM(vm);
    }
};

Context::~Context() {
    if (env) {
        JSVM_VMScope scope = nullptr;
        if (OH_JSVM_OpenVMScope(group->vm, &scope) == JSVM_OK) {
            OH_JSVM_DestroyEnv(env);
            OH_JSVM_CloseVMScope(group->vm, scope);
        }
    }
}

Group *retainGroup(Group *group) {
    if (group) ++group->references;
    return group;
}

void releaseGroup(Group *group) {
    if (group && !--group->references) delete group;
}

struct Scope {
    explicit Scope(Context *context)
        : lifetime(retainGroup(context ? context->group : nullptr), releaseGroup), owner(context) {
        if (!owner) return;
        if (current && current->owner == context) {
            env = current->env;
            return;
        }
        guard = std::unique_lock(owner->group->access);
        const bool sameVM = current && current->owner->group == owner->group;
        locked = !sameVM && OH_JSVM_AcquireLock(owner->env) == JSVM_OK;
        if ((!sameVM && !locked) || OH_JSVM_OpenVMScope(owner->group->vm, &vmScope) != JSVM_OK ||
            OH_JSVM_OpenEnvScope(owner->env, &envScope) != JSVM_OK) return;
        if (OH_JSVM_OpenHandleScope(owner->env, &handles) == JSVM_OK) {
            env = owner->env;
            previous = std::exchange(current, this);
        }
    }
    Scope(Context *context, JSVM_Env callbackEnv)
        : lifetime(retainGroup(context->group), releaseGroup), owner(context), env(callbackEnv),
          previous(std::exchange(current, this)) {}
    ~Scope() {
        if (current == this) current = previous;
        if (handles) {
            OH_JSVM_CloseHandleScope(owner->env, handles);
        }
        if (envScope) OH_JSVM_CloseEnvScope(owner->env, envScope);
        if (vmScope) OH_JSVM_CloseVMScope(owner->group->vm, vmScope);
        if (locked) OH_JSVM_ReleaseLock(owner->env);
    }
    Scope(const Scope &) = delete;
    Scope &operator=(const Scope &) = delete;

    JSVM_Value get(const Value *value) const {
        if (!env || !value || !owner->group->values.contains(value)) return nullptr;
        JSVM_Value holder = nullptr, result = nullptr;
        if (OH_JSVM_GetReferenceValue(env, value->holder, &holder) == JSVM_OK && holder)
            OH_JSVM_GetElement(env, holder, 0, &result);
        return result;
    }
    Value *keep(JSVM_Value value) const {
        if (!env || !value) return nullptr;
        JSVM_Value holder = nullptr;
        if (OH_JSVM_CreateArrayWithLength(env, 1, &holder) != JSVM_OK ||
            OH_JSVM_SetElement(env, holder, 0, value) != JSVM_OK) return nullptr;
        auto result = std::make_unique<Value>();
        if (OH_JSVM_CreateReference(env, holder, 1, &result->holder) != JSVM_OK) return nullptr;
        result->home = owner;
        Value *address = result.get();
        owner->group->values.emplace(address, std::move(result));
        return address;
    }
    JSVM_Value string(const String *text) const {
        JSVM_Value result = nullptr;
        if (env && text) OH_JSVM_CreateStringUtf16(env, text->text.data(), text->text.size(), &result);
        return result;
    }
    void exception(Value **output) const {
        bool pending = false;
        JSVM_Value error = nullptr;
        if (env && OH_JSVM_IsExceptionPending(env, &pending) == JSVM_OK && pending &&
            OH_JSVM_GetAndClearLastException(env, &error) == JSVM_OK && output) *output = keep(error);
    }

    std::unique_ptr<Group, decltype(&releaseGroup)> lifetime;
    Context *owner;
    JSVM_Env env = nullptr;
    JSVM_VMScope vmScope = nullptr;
    JSVM_EnvScope envScope = nullptr;
    JSVM_HandleScope handles = nullptr;
    bool locked = false;
    Scope *previous = nullptr;
    inline static thread_local Scope *current = nullptr;
    std::unique_lock<std::recursive_mutex> guard;
};

String *makeString(const char16_t *text, size_t size) {
    if (!text && size) return nullptr;
    auto result = std::make_unique<String>();
    if (size) result->text.assign(text, size);
    return result.release();
}

String *copyString(const Scope &scope, JSVM_Value value) {
    if (!scope.env || !value) return nullptr;
    size_t count = 0;
    if (OH_JSVM_GetValueStringUtf16(scope.env, value, nullptr, 0, &count) != JSVM_OK) return nullptr;
    auto text = std::make_unique<String>();
    text->text.resize(count + 1);
    if (OH_JSVM_GetValueStringUtf16(scope.env, value, text->text.data(), text->text.size(), &count) != JSVM_OK)
        return nullptr;
    text->text.resize(count);
    return text.release();
}

Group *createGroup() {
    static std::once_flag initialization;
    std::call_once(initialization, [] {
        JSVM_InitOptions options{};
        OH_JSVM_Init(&options);
    });
    auto result = std::make_unique<Group>();
    JSVM_CreateVMOptions options{};
    if (OH_JSVM_CreateVM(&options, &result->vm) != JSVM_OK) return nullptr;
    return result.release();
}

Context *globalContextCreateInGroup(Group *group, const void *objectClass) {
    if (objectClass) return nullptr;
    std::unique_ptr<Group, decltype(&releaseGroup)> implicit(group ? nullptr : createGroup(), releaseGroup);
    if (!group) group = implicit.get();
    if (!group) return nullptr;
    std::lock_guard lock(group->access);
    auto result = std::make_unique<Context>(group);
    JSVM_VMScope vmScope = nullptr;
    if (OH_JSVM_OpenVMScope(group->vm, &vmScope) != JSVM_OK) return nullptr;
    const auto status = OH_JSVM_CreateEnv(group->vm, 0, nullptr, &result->env);
    OH_JSVM_CloseVMScope(group->vm, vmScope);
    if (status != JSVM_OK) return nullptr;
    Context *context = result.get();
    group->contexts.emplace_back(std::move(result));
    retainGroup(group);
    return context;
}

Context *globalContextCreate(const void *objectClass) {
    return globalContextCreateInGroup(nullptr, objectClass);
}

Value *evaluate(Context *context, const String *script, const Value *receiver, const String *, int,
                Value **exception) {
    if (exception) *exception = nullptr;
    if (receiver) return nullptr;
    Scope scope(context);
    JSVM_Value source = scope.string(script), value = nullptr;
    JSVM_Script program = nullptr;
    if (!source) return nullptr;
    if (OH_JSVM_CompileScript(scope.env, source, nullptr, 0, false, nullptr, &program) != JSVM_OK ||
        OH_JSVM_RunScript(scope.env, program, &value) != JSVM_OK) {
        scope.exception(exception);
        return nullptr;
    }
    return scope.keep(value);
}

int typeOf(Context *context, const Value *value) {
    Scope scope(context);
    JSVM_Value target = scope.get(value);
    JSVM_ValueType type = JSVM_UNDEFINED;
    if (target) OH_JSVM_Typeof(scope.env, target, &type);
    switch (type) {
    case JSVM_NULL: return 1;
    case JSVM_BOOLEAN: return 2;
    case JSVM_NUMBER: return 3;
    case JSVM_STRING: return 4;
    case JSVM_OBJECT:
    case JSVM_FUNCTION: return 5;
    case JSVM_SYMBOL: return 6;
    case JSVM_BIGINT: return 7;
    default: return 0;
    }
}

void retainValue(Context *context, Value *value) {
    if (!context) return;
    std::lock_guard lock(context->group->access);
    if (context->group->values.contains(value)) ++value->protections;
}
void releaseValue(Context *context, Value *value) {
    if (!context) return;
    if (!context) return;
    std::lock_guard lock(context->group->access);
    if (!context->group->values.contains(value) || !value->protections) return;
    if (value->protections > 1 || value->retainedByContext) {
        --value->protections;
        return;
    }
    Scope scope(value->home);
    if (scope.env && OH_JSVM_DeleteReference(scope.env, value->holder) == JSVM_OK)
        context->group->values.erase(value);
}

template <auto Function, typename... Args>
Value *makeValue(Context *context, Args... arguments) {
    Scope scope(context);
    JSVM_Value result = nullptr;
    if (!scope.env || Function(scope.env, arguments..., &result) != JSVM_OK) return nullptr;
    return scope.keep(result);
}

Value *makeStringValue(Context *context, const String *text) {
    Scope scope(context);
    return scope.keep(scope.string(text));
}

bool arrayBufferInfo(Context *context, const Value *value, Value **exception, void **bytes, size_t *size) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(value);
    bool isBuffer = false;
    if (!target || OH_JSVM_IsArraybuffer(scope.env, target, &isBuffer) != JSVM_OK || !isBuffer)
        return false;
    if (OH_JSVM_GetArraybufferInfo(scope.env, target, bytes, size) == JSVM_OK) return true;
    scope.exception(exception);
    return false;
}

using BytesDeallocator = void (*)(void *, void *);
using FinalizeArrayBuffer = void (*)(JSVM_Env, void *, void *, bool);
using ExternalArrayBuffer = JSVM_Status (*)(JSVM_Env, void *, size_t, FinalizeArrayBuffer, void *,
                                            bool *, JSVM_Value *);

struct ExternalBytes {
    void *bytes, *hint;
    std::atomic<BytesDeallocator> deallocate;

    ExternalBytes(void *data, void *context, BytesDeallocator callback)
        : bytes(data), hint(context), deallocate(callback) {}

    void release() {
        if (auto callback = deallocate.exchange(nullptr)) callback(bytes, hint);
    }
};

void finalizeExternalBytes(JSVM_Env, void *, void *hint, bool) {
    const std::unique_ptr<std::shared_ptr<ExternalBytes>> owner(
        static_cast<std::shared_ptr<ExternalBytes> *>(hint));
    (*owner)->release();
}

Value *makeArrayBufferWithExternalBytes(Context *context, void *bytes, size_t size,
                                        BytesDeallocator deallocate, void *hint, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    if (!scope.env) {
        if (deallocate) deallocate(bytes, hint);
        return nullptr;
    }
    static const auto create = reinterpret_cast<ExternalArrayBuffer>(
        dlsym(RTLD_DEFAULT, "OH_JSVM_CreateArrayBufferFromExternalMemory"));
    auto owner = std::make_shared<ExternalBytes>(bytes, hint, deallocate);
    auto token = std::make_unique<std::shared_ptr<ExternalBytes>>(owner);
    bool copied = false;
    JSVM_Value result = nullptr;
    if (create && create(scope.env, bytes, size, finalizeExternalBytes, token.get(),
                         &copied, &result) == JSVM_OK) {
        token.release();
        if (!copied) return scope.keep(result);
    }
    owner->release();
    scope.exception(exception);
    if (exception && !*exception) {
        OH_JSVM_ThrowTypeError(scope.env, nullptr, "External ArrayBuffer storage is unavailable");
        scope.exception(exception);
    }
    return nullptr;
}

Value *parseJSON(Context *context, const String *text) {
    Scope scope(context);
    JSVM_Value source = scope.string(text), result = nullptr;
    if (!source) return nullptr;
    if (OH_JSVM_JsonParse(scope.env, source, &result) == JSVM_OK) return scope.keep(result);
    scope.exception(nullptr);
    return nullptr;
}

template <auto Function>
String *asString(Context *context, const Value *value, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(value), result = nullptr;
    if (!target) return nullptr;
    if (Function(scope.env, target, &result) == JSVM_OK) return copyString(scope, result);
    scope.exception(exception);
    return nullptr;
}

String *stringify(Context *context, const Value *value, unsigned indent, Value **exception) {
    if (indent) return nullptr;
    return asString<OH_JSVM_JsonStringify>(context, value, exception);
}

bool asBoolean(Context *context, const Value *value) {
    Scope scope(context);
    JSVM_Value target = scope.get(value), converted = nullptr;
    bool result = false;
    if (target && OH_JSVM_CoerceToBool(scope.env, target, &converted) == JSVM_OK)
        OH_JSVM_GetValueBool(scope.env, converted, &result);
    return result;
}

double asNumber(Context *context, const Value *value, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(value), converted = nullptr;
    double result = NAN;
    if (target && (OH_JSVM_CoerceToNumber(scope.env, target, &converted) != JSVM_OK ||
                   OH_JSVM_GetValueDouble(scope.env, converted, &result) != JSVM_OK)) scope.exception(exception);
    return result;
}

Value *asObject(Context *context, Value *value, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(value), converted = nullptr;
    if (!target) return nullptr;
    JSVM_ValueType type = JSVM_UNDEFINED;
    OH_JSVM_Typeof(scope.env, target, &type);
    if (type == JSVM_OBJECT || type == JSVM_FUNCTION) return value;
    if (OH_JSVM_CoerceToObject(scope.env, target, &converted) == JSVM_OK) return scope.keep(converted);
    scope.exception(exception);
    return nullptr;
}

Value *getProperty(Context *context, const Value *object, const Value *key, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(object), property = scope.get(key), result = nullptr;
    if (!target || !property) return nullptr;
    if (OH_JSVM_GetProperty(scope.env, target, property, &result) == JSVM_OK) return scope.keep(result);
    scope.exception(exception);
    return nullptr;
}

void setProperty(Context *context, const Value *object, const Value *key, const Value *value,
                 unsigned attributes, Value **exception) {
    if (exception) *exception = nullptr;
    if (attributes) return;
    Scope scope(context);
    JSVM_Value target = scope.get(object), property = scope.get(key), input = scope.get(value);
    if (target && property && input && OH_JSVM_SetProperty(scope.env, target, property, input) != JSVM_OK)
        scope.exception(exception);
}

bool isFunction(Context *context, const Value *value) {
    Scope scope(context);
    JSVM_Value target = scope.get(value);
    JSVM_ValueType type = JSVM_UNDEFINED;
    return target && OH_JSVM_Typeof(scope.env, target, &type) == JSVM_OK && type == JSVM_FUNCTION;
}

JSVM_Value invokeNativeFunction(JSVM_Env env, JSVM_CallbackInfo info) noexcept {
    try {
        void *opaque = nullptr;
        size_t count = 0;
        if (OH_JSVM_GetCbInfo(env, info, &count, nullptr, nullptr, &opaque) != JSVM_OK)
            return nullptr;
        auto &function = *static_cast<NativeFunction *>(opaque);
        std::vector<JSVM_Value> arguments(count);
        JSVM_Value receiver = nullptr;
        if (OH_JSVM_GetCbInfo(env, info, &count, arguments.data(), &receiver, nullptr) != JSVM_OK)
            return nullptr;
        Scope scope(function.context, env);
        std::vector<const Value *> values;
        values.reserve(count);
        for (size_t i = 0; i < count; ++i) {
            auto *value = scope.keep(arguments[i]);
            if (!value) return nullptr;
            values.push_back(value);
        }
        Value *object = scope.keep(receiver);
        if (!object) return nullptr;
        const Value *error = nullptr;
        const auto *result = function.callback(function.context, function.function, object,
                                                values.size(), values.data(), &error);
        if (const auto exception = scope.get(error)) {
            OH_JSVM_Throw(env, exception);
            return nullptr;
        }
        JSVM_Value output = scope.get(result);
        if (!output) OH_JSVM_GetUndefined(env, &output);
        return output;
    } catch (...) {
        OH_JSVM_ThrowError(env, nullptr, "Native JavaScript callback failed");
        return nullptr;
    }
}

Value *makeFunction(Context *context, const String *name, FunctionCallback callback) {
    Scope scope(context);
    if (!scope.env || !callback) return nullptr;
    std::string utf8;
    if (name) {
        JSVM_Value text = scope.string(name);
        size_t length = 0;
        if (!text || OH_JSVM_GetValueStringUtf8(scope.env, text, nullptr, 0, &length) != JSVM_OK)
            return nullptr;
        utf8.resize(length + 1);
        if (OH_JSVM_GetValueStringUtf8(scope.env, text, utf8.data(), utf8.size(), &length) != JSVM_OK)
            return nullptr;
        utf8.resize(length);
    }
    auto function = std::make_unique<NativeFunction>();
    function->context = context;
    function->callback = callback;
    function->binding = {invokeNativeFunction, function.get()};
    // JSVM retains the callback descriptor for the function's lifetime.
    auto &binding = *context->functions.emplace_back(std::move(function));
    JSVM_Value result = nullptr;
    if (OH_JSVM_CreateFunction(scope.env, name ? utf8.data() : nullptr, utf8.size(),
                               &binding.binding, &result) != JSVM_OK) {
        context->functions.pop_back();
        return nullptr;
    }
    binding.function = scope.keep(result);
    if (binding.function) binding.function->retainedByContext = true;
    return binding.function;
}

Value *callFunction(Context *context, const Value *function, const Value *receiver, size_t count,
                    const Value *const *arguments, Value **exception) {
    if (exception) *exception = nullptr;
    Scope scope(context);
    JSVM_Value target = scope.get(function), argumentThis = scope.get(receiver), result = nullptr;
    if (!target || (count && !arguments)) return nullptr;
    if (!receiver) OH_JSVM_GetGlobal(scope.env, &argumentThis);
    if (!argumentThis) return nullptr;
    std::vector<JSVM_Value> values;
    values.reserve(count);
    for (size_t i = 0; i < count; ++i) {
        auto value = scope.get(arguments[i]);
        if (!value) return nullptr;
        values.push_back(value);
    }
    if (OH_JSVM_CallFunction(scope.env, argumentThis, target, values.size(), values.data(), &result) == JSVM_OK)
        return scope.keep(result);
    scope.exception(exception);
    return nullptr;
}
} // namespace

uintptr_t nativeJavaScriptExport(std::string_view name) {
    using Entry = std::pair<std::string_view, uintptr_t>;
    static const Entry entries[] = {
        {"JSContextGroupCreate", reinterpret_cast<uintptr_t>(&createGroup)},
        {"JSContextGroupRetain", reinterpret_cast<uintptr_t>(&retainGroup)},
        {"JSContextGroupRelease", reinterpret_cast<uintptr_t>(&releaseGroup)},
        {"JSContextGetGroup", reinterpret_cast<uintptr_t>(+[](Context *context) -> Group * {
            return context ? context->group : nullptr;
        })},
        {"JSContextGetGlobalContext", reinterpret_cast<uintptr_t>(+[](Context *context) {
            return context;
        })},
        {"JSGlobalContextCreate", reinterpret_cast<uintptr_t>(&globalContextCreate)},
        {"JSGlobalContextCreateInGroup", reinterpret_cast<uintptr_t>(&globalContextCreateInGroup)},
        {"JSGlobalContextRetain", reinterpret_cast<uintptr_t>(+[](Context *context) {
            if (context && context->references.fetch_add(1) == 0) retainGroup(context->group);
            return context;
        })},
        {"JSGlobalContextRelease", reinterpret_cast<uintptr_t>(+[](Context *context) {
            if (context && !--context->references) releaseGroup(context->group);
        })},
        {"JSGlobalContextCopyName", reinterpret_cast<uintptr_t>(+[](Context *context) -> String * {
            if (!context) return nullptr;
            std::lock_guard lock(context->group->access);
            return makeString(context->name.data(), context->name.size());
        })},
        {"JSGlobalContextSetName", reinterpret_cast<uintptr_t>(+[](Context *context, const String *name) {
            if (!context) return;
            std::lock_guard lock(context->group->access);
            context->name = name ? name->text : std::u16string{};
        })},
        {"JSContextGetGlobalObject", reinterpret_cast<uintptr_t>(&makeValue<OH_JSVM_GetGlobal>)},
        {"JSEvaluateScript", reinterpret_cast<uintptr_t>(&evaluate)},
        {"JSStringCreateWithCharacters", reinterpret_cast<uintptr_t>(&makeString)},
        {"JSStringGetCharactersPtr", reinterpret_cast<uintptr_t>(+[](const String *value) {
            return value ? value->text.data() : nullptr;
        })},
        {"JSStringGetLength", reinterpret_cast<uintptr_t>(+[](const String *value) {
            return value ? value->text.size() : size_t{0};
        })},
        {"JSStringRetain", reinterpret_cast<uintptr_t>(+[](String *value) {
            if (value) ++value->references;
            return value;
        })},
        {"JSStringRelease", reinterpret_cast<uintptr_t>(+[](String *value) {
            if (value && !--value->references) delete value;
        })},
        {"JSValueProtect", reinterpret_cast<uintptr_t>(&retainValue)},
        {"JSValueUnprotect", reinterpret_cast<uintptr_t>(&releaseValue)},
        {"JSValueGetType", reinterpret_cast<uintptr_t>(&typeOf)},
        {"JSValueMakeUndefined", reinterpret_cast<uintptr_t>(&makeValue<OH_JSVM_GetUndefined>)},
        {"JSValueMakeNull", reinterpret_cast<uintptr_t>(&makeValue<OH_JSVM_GetNull>)},
        {"JSValueMakeBoolean", reinterpret_cast<uintptr_t>(&makeValue<OH_JSVM_GetBoolean, bool>)},
        {"JSValueMakeNumber", reinterpret_cast<uintptr_t>(&makeValue<OH_JSVM_CreateDouble, double>)},
        {"JSValueMakeString", reinterpret_cast<uintptr_t>(&makeStringValue)},
        {"JSValueMakeFromJSONString", reinterpret_cast<uintptr_t>(&parseJSON)},
        {"JSValueCreateJSONString", reinterpret_cast<uintptr_t>(&stringify)},
        {"JSValueToStringCopy", reinterpret_cast<uintptr_t>(&asString<OH_JSVM_CoerceToString>)},
        {"JSValueToBoolean", reinterpret_cast<uintptr_t>(&asBoolean)},
        {"JSValueToNumber", reinterpret_cast<uintptr_t>(&asNumber)},
        {"JSValueToObject", reinterpret_cast<uintptr_t>(&asObject)},
        {"JSObjectGetPropertyForKey", reinterpret_cast<uintptr_t>(&getProperty)},
        {"JSObjectSetPropertyForKey", reinterpret_cast<uintptr_t>(&setProperty)},
        {"JSObjectMakeArrayBufferWithBytesNoCopy", reinterpret_cast<uintptr_t>(&makeArrayBufferWithExternalBytes)},
        {"JSObjectGetArrayBufferBytesPtr", reinterpret_cast<uintptr_t>(
            +[](Context *context, const Value *value, Value **exception) -> void * {
                void *bytes = nullptr;
                return arrayBufferInfo(context, value, exception, &bytes, nullptr) ? bytes : nullptr;
            })},
        {"JSObjectGetArrayBufferByteLength", reinterpret_cast<uintptr_t>(
            +[](Context *context, const Value *value, Value **exception) -> size_t {
                size_t size = 0;
                return arrayBufferInfo(context, value, exception, nullptr, &size) ? size : 0;
            })},
        {"JSObjectMakeFunctionWithCallback", reinterpret_cast<uintptr_t>(&makeFunction)},
        {"JSObjectIsFunction", reinterpret_cast<uintptr_t>(&isFunction)},
        {"JSObjectCallAsFunction", reinterpret_cast<uintptr_t>(&callFunction)},
    };
    for (const auto &[symbol, address] : entries) if (symbol == name) return address;
    return 0;
}
} // namespace mine::ohos
