// SPDX-License-Identifier: MIT
{"_mine_host_jsc_JSStringCreateWithCharacters", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create =
            jscFunction<void *(*)(const uint16_t *, size_t)>("JSStringCreateWithCharacters");
        const auto count = s.x[1];
        if (count > PTRDIFF_MAX / sizeof(uint16_t)) { s.x[0] = 0; return; }
        const auto *characters = count
            ? static_cast<const uint16_t *>(cpu.readable(s.x[0], count * sizeof(uint16_t))) : nullptr;
        s.x[0] = jscStringCreate(cpu, [&] { return create(characters, count); });
    });
}},
{"_mine_host_jsc_JSStringCreateWithUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create = jscFunction<void *(*)(const char *)>("JSStringCreateWithUTF8CString");
        const auto *bytes = optionalString(cpu, s.x[0]);
        s.x[0] = bytes ? jscStringCreate(cpu, [&] { return create(bytes); }) : 0;
    });
}},
{"_mine_host_jsc_JSStringRetain", [](Cpu &cpu, State &s) {
    if (auto *string = jscString(cpu, s.x[0])) ++string->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSStringRelease", [](Cpu &cpu, State &s) {
    if (auto *string = jscString(cpu, s.x[0]); string && !--string->references)
        cpu.closeAsset(s.x[0], closeJscString);
}},
{"_mine_host_jsc_JSStringGetCharactersPtr", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto characters = jscFunction<const uint16_t *(*)(void *)>("JSStringGetCharactersPtr");
        static const auto length = jscFunction<size_t (*)(void *)>("JSStringGetLength");
        auto *asset = cpu.findAsset(s.x[0], closeJscString);
        s.x[0] = 0;
        if (!asset) return;
        if (!asset->configuration) {
            const auto &string = *static_cast<JscString *>(asset->owner.get());
            const auto count = length(string.native);
            const auto *native = characters(string.native);
            if (!native || count > PTRDIFF_MAX / sizeof(uint16_t)) return;
            const auto size = count * sizeof(uint16_t);
            asset->configuration = cpu.allocate(size ? size : sizeof(uint16_t), !size);
            if (asset->configuration && size)
                cpu.write(asset->configuration, native, size);
        }
        s.x[0] = asset->configuration;
    });
}},
{"_mine_host_jsc_JSStringGetLength", [](Cpu &cpu, State &s) {
    static const auto length = jscFunction<size_t (*)(void *)>("JSStringGetLength");
    const auto *string = jscString(cpu, s.x[0]);
    s.x[0] = string ? length(string->native) : 0;
}},
{"_mine_host_jsc_JSStringGetMaximumUTF8CStringSize", [](Cpu &cpu, State &s) {
    static const auto size = jscFunction<size_t (*)(void *)>("JSStringGetMaximumUTF8CStringSize");
    const auto *string = jscString(cpu, s.x[0]);
    s.x[0] = string ? size(string->native) : 0;
}},
{"_mine_host_jsc_JSStringGetUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto copy = jscFunction<size_t (*)(void *, char *, size_t)>("JSStringGetUTF8CString");
        const auto *string = jscString(cpu, s.x[0]);
        const auto size = s.x[2];
        s.x[0] = string && size
            ? copy(string->native, static_cast<char *>(cpu.writable(s.x[1], size)), size) : 0;
    });
}},
{"_mine_host_jsc_JSStringIsEqual", [](Cpu &cpu, State &s) {
    static const auto equal = jscFunction<bool (*)(void *, void *)>("JSStringIsEqual");
    const auto *left = jscString(cpu, s.x[0]);
    const auto *right = jscString(cpu, s.x[1]);
    s.x[0] = left && right && equal(left->native, right->native);
}},
{"_mine_host_jsc_JSStringIsEqualToUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto equal = jscFunction<bool (*)(void *, const char *)>("JSStringIsEqualToUTF8CString");
        const auto *string = jscString(cpu, s.x[0]);
        const auto *bytes = optionalString(cpu, s.x[1]);
        s.x[0] = string && bytes && equal(string->native, bytes);
    });
}},
{"_mine_host_jsc_JSClassCreate", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create = jscFunction<void *(*)(const JscClassDefinition *)>("JSClassCreate");
        JscClassDefinition definition{};
        const uint64_t address = s.x[0];
        s.x[0] = 0;
        if (!address) return;
        cpu.read(address, &definition, sizeof(definition));
        const auto *parent = definition.parent ? jscClass(cpu, reinterpret_cast<uint64_t>(definition.parent)) : nullptr;
        // Native tables can call back after the originating guest has returned.
        // The supported enumeration callback is synchronous and scoped below.
        if (definition.version || (definition.attributes & ~2u) || (definition.parent && !parent) ||
            definition.staticValues || definition.staticFunctions || definition.initialize || definition.finalize ||
            definition.hasProperty || definition.getProperty || definition.setProperty || definition.deleteProperty ||
            definition.callAsFunction || definition.callAsConstructor || definition.hasInstance ||
            definition.convertToType || (definition.getPropertyNames && parent && parent->getNames)) return;
        std::unique_ptr<JscClass, decltype(&closeJscClass)> value(new JscClass, closeJscClass);
        value->getNames = definition.getPropertyNames ? reinterpret_cast<uint64_t>(definition.getPropertyNames)
                                                       : parent ? parent->getNames : 0;
        definition.getPropertyNames = definition.getPropertyNames ? jscCollectNames : nullptr;
        definition.name = optionalString(cpu, reinterpret_cast<uint64_t>(definition.name));
        definition.parent = parent ? parent->native : nullptr;
        value->native = create(&definition);
        if (value->native) s.x[0] = cpu.storeAsset(value.release(), closeJscClass);
    });
}},
{"_mine_host_jsc_JSClassRetain", [](Cpu &cpu, State &s) {
    if (auto *definition = jscClass(cpu, s.x[0])) ++definition->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSClassRelease", [](Cpu &cpu, State &s) {
    if (auto *definition = jscClass(cpu, s.x[0]); definition && !--definition->references)
        cpu.closeAsset(s.x[0], closeJscClass);
}},
{"_mine_host_jsc_JSContextGroupCreate", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { s.x[0] = jscGroupCreate(cpu, 1); });
}},
{"_mine_host_jsc_JSContextGroupRetain", [](Cpu &cpu, State &s) {
    if (auto *group = jscGroup(cpu, s.x[0])) ++group->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSContextGroupRelease", [](Cpu &cpu, State &s) {
    if (auto *group = jscGroup(cpu, s.x[0]); group && group->references &&
        !--group->references && !group->contexts)
        cpu.closeAsset(s.x[0], closeJscGroup);
}},
{"_mine_host_jsc_JSContextGetGroup", [](Cpu &cpu, State &s) {
    const auto *context = jscContext(cpu, s.x[0]);
    s.x[0] = context ? context->groupToken : 0;
}},
{"_mine_host_jsc_JSGlobalContextCreate", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        const auto *definition = s.x[0] ? jscClass(cpu, s.x[0]) : nullptr;
        s.x[0] = s.x[0] && !definition ? 0 : jscContextCreate(cpu, 0, definition);
    });
}},
{"_mine_host_jsc_JSGlobalContextCreateInGroup", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        const auto *definition = s.x[1] ? jscClass(cpu, s.x[1]) : nullptr;
        s.x[0] = s.x[1] && !definition ? 0 : jscContextCreate(cpu, s.x[0], definition);
    });
}},
{"_mine_host_jsc_JSGlobalContextRetain", [](Cpu &cpu, State &s) {
    if (auto *context = jscContext(cpu, s.x[0])) ++context->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSGlobalContextRelease", [](Cpu &cpu, State &s) {
    auto *context = jscContext(cpu, s.x[0]);
    if (!context || --context->references) return;
    const auto token = context->groupToken;
    cpu.closeAsset(s.x[0], closeJscContext);
    if (auto *group = jscGroup(cpu, token); group && !--group->contexts && !group->references)
        cpu.closeAsset(token, closeJscGroup);
}},
{"_mine_host_jsc_JSContextGetGlobalObject", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto global = jscFunction<void *(*)(void *)>("JSContextGetGlobalObject");
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(global(context->native), cpu.process_.nextHostHandle) : 0;
    });
}},
{"_mine_host_jsc_JSEvaluateScript", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto evaluate = jscFunction<const void *(*)(void *, void *, const void *, void *,
            int, const void **)>("JSEvaluateScript");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *script = jscString(cpu, s.x[1]);
        const auto *source = jscString(cpu, s.x[3]);
        const auto *receiver = context ? context->lookup(s.x[2]) : nullptr;
        if (!context || !script || (s.x[2] && !receiver) || (s.x[3] && !source)) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[5];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        const auto *value = evaluate(context->native, script->native, receiver,
                                     source ? source->native : nullptr, int(s.x[4]), &exception);
        callback.check();
        jscException(cpu, *context, output, exception);
        s.x[0] = context->remember(value, cpu.process_.nextHostHandle);
    });
}},
{"_mine_host_jsc_JSCheckScriptSyntax", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto check = jscFunction<bool (*)(void *, void *, void *, int, const void **)>(
            "JSCheckScriptSyntax");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *script = jscString(cpu, s.x[1]);
        const auto *source = jscString(cpu, s.x[2]);
        if (!context || !script || (s.x[2] && !source)) { s.x[0] = 0; return; }
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = check(context->native, script->native, source ? source->native : nullptr,
                       int(s.x[3]), &exception);
        jscException(cpu, *context, output, exception);
    });
}},
{"_mine_host_jsc_JSValueGetType", [](Cpu &cpu, State &s) {
    static const auto type = jscFunction<unsigned (*)(void *, const void *)>("JSValueGetType");
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    s.x[0] = value ? type(context->native, value) : 0;
}},
{"_mine_host_jsc_JSValueToBoolean", [](Cpu &cpu, State &s) {
    static const auto boolean = jscFunction<bool (*)(void *, const void *)>("JSValueToBoolean");
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    s.x[0] = value && boolean(context->native, value);
}},
{"_mine_host_jsc_JSValueToNumber", [](Cpu &cpu, State &s) {
    s.v[0] = {std::bit_cast<uint64_t>(std::numeric_limits<double>::quiet_NaN()), 0};
    marshal(cpu, s, 0, [&] {
        static const auto number = jscFunction<double (*)(void *, const void *, const void **)>(
            "JSValueToNumber");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) return;
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        const double result = number(context->native, value, &exception);
        callback.check();
        jscException(cpu, *context, output, exception);
        s.v[0] = {std::bit_cast<uint64_t>(result), 0};
    });
}},
{"_mine_host_jsc_JSValueToStringCopy", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto string = jscFunction<void *(*)(void *, const void *, const void **)>(
            "JSValueToStringCopy");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        s.x[0] = jscStringCreate(cpu, [&] { return string(context->native, value, &exception); });
        callback.check();
        jscException(cpu, *context, output, exception);
    });
}},

// Public scalar values need only an opaque handle. Double parameters use
// AArch64's SIMD argument registers even when preceded by a context pointer.
#define JSC_ENTRY(name) {"_mine_host_jsc_" #name, [](Cpu &cpu, State &s) {
#define JSC_END }},
#define JSC_NATIVE(name, result, ...) \
    static const auto call = jscFunction<result (*)(__VA_ARGS__)>(#name)

JSC_ENTRY(JSContextGetGlobalContext)
    // Every admitted context is the global context; callback-only context
    // handles will require their own mapping when guest callbacks are added.
    if (!jscContext(cpu, s.x[0])) s.x[0] = 0;
JSC_END
JSC_ENTRY(JSGlobalContextCopyName)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSGlobalContextCopyName, void *, void *);
        const auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? jscStringCreate(cpu, [&] { return call(context->native); }) : 0;
    });
JSC_END
JSC_ENTRY(JSGlobalContextSetName)
    JSC_NATIVE(JSGlobalContextSetName, void, void *, void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *string = jscString(cpu, s.x[1]);
    if (context && (!s.x[1] || string)) call(context->native, string ? string->native : nullptr);
JSC_END

#define JSC_MAKE_VALUE(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *); \
            auto *context = jscContext(cpu, s.x[0]); \
            s.x[0] = context ? context->remember(call(context->native), \
                                                  cpu.process_.nextHostHandle) : 0; \
        }); \
    JSC_END
JSC_MAKE_VALUE(JSValueMakeUndefined)
JSC_MAKE_VALUE(JSValueMakeNull)
#undef JSC_MAKE_VALUE
JSC_ENTRY(JSValueMakeBoolean)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueMakeBoolean, const void *, void *, bool);
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(call(context->native, bool(s.x[1] & 1)),
                                              cpu.process_.nextHostHandle) : 0;
    });
JSC_END
JSC_ENTRY(JSValueMakeNumber)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueMakeNumber, const void *, void *, double);
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(call(context->native, std::bit_cast<double>(s.v[0][0])),
                                              cpu.process_.nextHostHandle) : 0;
    });
JSC_END

#define JSC_MAKE_STRING_VALUE(name, optionalName) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *, void *); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *string = jscString(cpu, s.x[1]); \
            s.x[0] = context && (string || (optionalName && !s.x[1])) ? \
                context->remember(call(context->native, string ? string->native : nullptr), \
                                  cpu.process_.nextHostHandle) : 0; \
        }); \
    JSC_END
JSC_MAKE_STRING_VALUE(JSValueMakeString, false)
JSC_MAKE_STRING_VALUE(JSValueMakeSymbol, true)
JSC_MAKE_STRING_VALUE(JSValueMakeFromJSONString, false)
#undef JSC_MAKE_STRING_VALUE

#define JSC_VALUE_PREDICATE(name) \
    JSC_ENTRY(name) \
        JSC_NATIVE(name, bool, void *, const void *); \
        const auto *context = jscContext(cpu, s.x[0]); \
        const auto *value = context ? context->lookup(s.x[1]) : nullptr; \
        s.x[0] = value && call(context->native, value); \
    JSC_END
JSC_VALUE_PREDICATE(JSValueIsUndefined)
JSC_VALUE_PREDICATE(JSValueIsNull)
JSC_VALUE_PREDICATE(JSValueIsBoolean)
JSC_VALUE_PREDICATE(JSValueIsNumber)
JSC_VALUE_PREDICATE(JSValueIsString)
JSC_VALUE_PREDICATE(JSValueIsObject)
JSC_VALUE_PREDICATE(JSValueIsSymbol)
JSC_VALUE_PREDICATE(JSValueIsArray)
JSC_VALUE_PREDICATE(JSValueIsDate)
JSC_VALUE_PREDICATE(JSObjectIsFunction)
JSC_VALUE_PREDICATE(JSObjectIsConstructor)
#undef JSC_VALUE_PREDICATE

JSC_ENTRY(JSValueIsStrictEqual)
    JSC_NATIVE(JSValueIsStrictEqual, bool, void *, const void *, const void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *left = context ? context->lookup(s.x[1]) : nullptr;
    const auto *right = context ? context->lookup(s.x[2]) : nullptr;
    s.x[0] = left && right && call(context->native, left, right);
JSC_END
#define JSC_VALUE_COMPARISON(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, bool, void *, const void *, const void *, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *left = context ? context->lookup(s.x[1]) : nullptr; \
            const auto *right = context ? context->lookup(s.x[2]) : nullptr; \
            if (!left || !right) { s.x[0] = 0; return; } \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle); \
            s.x[0] = call(context->native, left, right, &exception); \
            callback.check(); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_VALUE_COMPARISON(JSValueIsEqual)
JSC_VALUE_COMPARISON(JSValueIsInstanceOfConstructor)
#undef JSC_VALUE_COMPARISON

JSC_ENTRY(JSValueCreateJSONString)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueCreateJSONString, void *, void *, const void *, unsigned, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[3];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        s.x[0] = jscStringCreate(cpu, [&] {
            return call(context->native, value, unsigned(s.x[2]), &exception);
        });
        callback.check();
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSValueToObject)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueToObject, const void *, void *, const void *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = context->remember(call(context->native, value, &exception),
                                   cpu.process_.nextHostHandle);
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSValueIsObjectOfClass)
    JSC_NATIVE(JSValueIsObjectOfClass, bool, void *, const void *, void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    const auto *definition = jscClass(cpu, s.x[2]);
    s.x[0] = value && definition && call(context->native, value, definition->native);
JSC_END

JSC_ENTRY(JSObjectMakeArrayBufferWithBytesNoCopy)
    marshal(cpu, s, 0, [&] {
        using Finalizer = void (*)(void *, void *);
        JSC_NATIVE(JSObjectMakeArrayBufferWithBytesNoCopy, const void *, void *, void *, size_t,
                   Finalizer, void *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto address = s.x[1], size = s.x[2], callback = s.x[3], hint = s.x[4], output = s.x[5];
        s.x[0] = 0;
        if (!context) return;
        if (output) cpu.writable(output, sizeof(uint64_t));
        auto *bytes = size ? cpu.writable(address, size) : reinterpret_cast<void *>(address);
        std::unique_ptr<JscFinalizerJob> finalizer;
        if (callback) {
            if (!cpu.process_.jscFinalizers) cpu.process_.jscFinalizers = std::make_shared<JscFinalizers>();
            finalizer = std::make_unique<JscFinalizerJob>(
                JscFinalizerJob{cpu.process_.jscFinalizers, callback, address, hint});
        }
        const void *exception = nullptr;
        const void *value = call(context->native, bytes, size, callback ? jscFinalizeBytes : nullptr,
                                 finalizer.release(), &exception);
        s.x[0] = context->remember(value, cpu.process_.nextHostHandle);
        jscException(cpu, *context, output, exception);
    });
JSC_END

JSC_ENTRY(JSObjectGetArrayBufferByteLength)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectGetArrayBufferByteLength, size_t, void *, const void *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = value ? call(context->native, value, &exception) : 0;
        if (context) jscException(cpu, *context, output, exception);
    });
JSC_END

JSC_ENTRY(JSObjectGetArrayBufferBytesPtr)
    marshal(cpu, s, 0, [&] {
        static const auto length = jscFunction<size_t (*)(void *, const void *, const void **)>(
            "JSObjectGetArrayBufferByteLength");
        JSC_NATIVE(JSObjectGetArrayBufferBytesPtr, void *, void *, const void *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = 0;
        if (!context) return;
        const size_t size = value ? length(context->native, value, &exception) : 0;
        void *bytes = value && !exception ? call(context->native, value, &exception) : nullptr;
        jscException(cpu, *context, output, exception);
        if (!bytes) return;
        const auto address = reinterpret_cast<uint64_t>(bytes);
        if (size) {
            const auto &regions = cpu.process_.memory;
            const auto upper = regions.upper_bound(address);
            const bool alreadyMapped = upper != regions.begin() &&
                std::prev(upper)->second.end > address;
            if (alreadyMapped) {
                cpu.writable(address, size);
            } else {
                cpu.addRegion(address, size, Read | Write);
                cpu.process_.jscBorrowedBuffer = address;
            }
        }
        s.x[0] = address;
    });
JSC_END

JSC_ENTRY(JSObjectGetPrivate)
    JSC_NATIVE(JSObjectGetPrivate, void *, const void *);
    const void *object = nullptr;
    for (const auto &[_, asset] : cpu.process_.assetSessions) {
        if (asset.close != closeJscContext) continue;
        if ((object = static_cast<JscContext *>(asset.owner.get())->lookup(s.x[0]))) break;
    }
    s.x[0] = object ? reinterpret_cast<uint64_t>(call(object)) : 0;
JSC_END

JSC_ENTRY(JSObjectSetPrivate)
    JSC_NATIVE(JSObjectSetPrivate, bool, const void *, void *);
    const void *object = nullptr;
    for (const auto &[_, asset] : cpu.process_.assetSessions) {
        if (asset.close != closeJscContext) continue;
        if ((object = static_cast<JscContext *>(asset.owner.get())->lookup(s.x[0]))) break;
    }
    s.x[0] = object && call(object, reinterpret_cast<void *>(s.x[1]));
JSC_END

JSC_ENTRY(JSPropertyNameAccumulatorAddName)
    JSC_NATIVE(JSPropertyNameAccumulatorAddName, void, void *, void *);
    const auto *name = jscString(cpu, s.x[1]);
    auto *frame = activeJscCallback;
    if (name && frame && &frame->cpu == &cpu && frame->accumulator && frame->accumulatorToken == s.x[0])
        call(frame->accumulator, name->native);
JSC_END

JSC_ENTRY(JSValueProtect)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueProtect, void, void *, const void *);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) return;
        ++context->handles->pins[value];
        call(context->native, value);
    });
JSC_END

JSC_ENTRY(JSValueUnprotect)
    JSC_NATIVE(JSValueUnprotect, void, void *, const void *);
    auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    if (!value) return;
    auto pin = context->handles->pins.find(value);
    if (pin == context->handles->pins.end()) return;
    call(context->native, value);
    if (!--pin->second) context->handles->pins.erase(pin);
JSC_END

JSC_ENTRY(JSObjectCopyPropertyNames)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectCopyPropertyNames, void *, void *, const void *);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        const auto token = s.x[0];
        s.x[0] = 0;
        if (!object) return;
        std::unique_ptr<JscNames, decltype(&closeJscNames)> names(new JscNames, closeJscNames);
        JscCallbackFrame callback(cpu, *context, token, cpu.process_.nextHostHandle);
        names->native = call(context->native, object);
        callback.check();
        if (names->native) s.x[0] = cpu.storeAsset(names.release(), closeJscNames);
    });
JSC_END

JSC_ENTRY(JSPropertyNameArrayGetCount)
    JSC_NATIVE(JSPropertyNameArrayGetCount, size_t, void *);
    const auto *asset = cpu.findAsset(s.x[0], closeJscNames);
    s.x[0] = asset ? call(static_cast<JscNames *>(asset->owner.get())->native) : 0;
JSC_END

JSC_ENTRY(JSPropertyNameArrayGetNameAtIndex)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSPropertyNameArrayGetNameAtIndex, void *, void *, size_t);
        static const auto count = jscFunction<size_t (*)(void *)>("JSPropertyNameArrayGetCount");
        static const auto retain = jscFunction<void *(*)(void *)>("JSStringRetain");
        const auto *asset = cpu.findAsset(s.x[0], closeJscNames);
        auto *names = asset ? static_cast<JscNames *>(asset->owner.get()) : nullptr;
        const size_t index = s.x[1];
        if (!names || index >= count(names->native)) { s.x[0] = 0; return; }
        auto slot = names->ownedTokens.find(index);
        if (slot == names->ownedTokens.end()) {
            auto *name = call(names->native, index);
            const uint64_t token = name ? jscStringCreate(cpu, [&] { return retain(name); }) : 0;
            try {
                slot = names->ownedTokens.emplace(index, token).first;
            } catch (...) {
                cpu.closeAsset(token, closeJscString);
                throw;
            }
        }
        s.x[0] = slot->second;
    });
JSC_END

JSC_ENTRY(JSPropertyNameArrayRelease)
    if (const auto *array = cpu.findAsset(s.x[0], closeJscNames)) {
        for (const auto &[_, token] : static_cast<JscNames *>(array->owner.get())->ownedTokens)
            if (auto *name = jscString(cpu, token); name && !--name->references)
                cpu.closeAsset(token, closeJscString);
        cpu.closeAsset(s.x[0], closeJscNames);
    }
JSC_END

JSC_ENTRY(JSObjectMake)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectMake, const void *, void *, void *, void *);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *definition = s.x[1] ? jscClass(cpu, s.x[1]) : nullptr;
        if (!context || (s.x[1] && !definition)) { s.x[0] = 0; return; }
        const auto *object = call(context->native, definition ? definition->native : nullptr,
                                  definition ? reinterpret_cast<void *>(s.x[2]) : nullptr);
        s.x[0] = context->remember(object, cpu.process_.nextHostHandle);
        if (object && definition && definition->getNames)
            context->handles->nameCallbacks.emplace(object, definition->getNames);
    });
JSC_END
#define JSC_MAKE_OBJECT(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *, size_t, const void *const *, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            JscArguments values; \
            if (!context || !values.read(cpu, *context, s.x[1], s.x[2])) { \
                s.x[0] = 0; return; \
            } \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            s.x[0] = context->remember(call(context->native, values.size(), values.data(), \
                                            &exception), cpu.process_.nextHostHandle); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_MAKE_OBJECT(JSObjectMakeArray)
JSC_MAKE_OBJECT(JSObjectMakeDate)
JSC_MAKE_OBJECT(JSObjectMakeError)
JSC_MAKE_OBJECT(JSObjectMakeRegExp)
#undef JSC_MAKE_OBJECT

JSC_ENTRY(JSObjectGetPrototype)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectGetPrototype, const void *, void *, const void *);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        s.x[0] = object ? context->remember(call(context->native, object),
                                             cpu.process_.nextHostHandle) : 0;
    });
JSC_END
JSC_ENTRY(JSObjectSetPrototype)
    JSC_NATIVE(JSObjectSetPrototype, void, void *, const void *, const void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *object = context ? context->lookup(s.x[1]) : nullptr;
    const auto *value = context ? context->lookup(s.x[2]) : nullptr;
    if (object && value) call(context->native, object, value);
JSC_END
JSC_ENTRY(JSObjectHasProperty)
    JSC_NATIVE(JSObjectHasProperty, bool, void *, const void *, void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *object = context ? context->lookup(s.x[1]) : nullptr;
    const auto *string = jscString(cpu, s.x[2]);
    s.x[0] = object && string && call(context->native, object, string->native);
JSC_END
#define JSC_NAMED_KEY \
    const auto *string = jscString(cpu, s.x[2]); \
    if (!string) { s.x[0] = 0; return; } \
    auto key = string->native;
#define JSC_VALUE_KEY \
    const auto *key = context->lookup(s.x[2]); \
    if (!key) { s.x[0] = 0; return; }
#define JSC_INDEX_KEY const auto key = unsigned(s.x[2]);
#define JSC_GET_PROPERTY(name, type, keySetup, result) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, result, void *, const void *, type, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *object = context ? context->lookup(s.x[1]) : nullptr; \
            if (!object) { s.x[0] = 0; return; } \
            keySetup \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle); \
            const auto value = call(context->native, object, key, &exception); \
            callback.check(); \
            s.x[0] = jscPropertyResult(*context, value, cpu.process_.nextHostHandle); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_GET_PROPERTY(JSObjectGetProperty, void *, JSC_NAMED_KEY, const void *)
JSC_GET_PROPERTY(JSObjectGetPropertyForKey, const void *, JSC_VALUE_KEY, const void *)
JSC_GET_PROPERTY(JSObjectGetPropertyAtIndex, unsigned, JSC_INDEX_KEY, const void *)
JSC_GET_PROPERTY(JSObjectDeleteProperty, void *, JSC_NAMED_KEY, bool)
JSC_GET_PROPERTY(JSObjectDeletePropertyForKey, const void *, JSC_VALUE_KEY, bool)
JSC_GET_PROPERTY(JSObjectHasPropertyForKey, const void *, JSC_VALUE_KEY, bool)
#undef JSC_GET_PROPERTY
#define JSC_SET_PROPERTY(name, type, keySetup) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, void, void *, const void *, type, const void *, unsigned, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *object = context ? context->lookup(s.x[1]) : nullptr; \
            const auto *value = context ? context->lookup(s.x[3]) : nullptr; \
            if (!object || !value) return; \
            keySetup \
            const auto output = s.x[5]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle); \
            call(context->native, object, key, value, unsigned(s.x[4]), &exception); \
            callback.check(); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_SET_PROPERTY(JSObjectSetProperty, void *, JSC_NAMED_KEY)
JSC_SET_PROPERTY(JSObjectSetPropertyForKey, const void *, JSC_VALUE_KEY)
#undef JSC_SET_PROPERTY
JSC_ENTRY(JSObjectSetPropertyAtIndex)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectSetPropertyAtIndex, void, void *, const void *, unsigned, const void *,
                   const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        const auto *value = context ? context->lookup(s.x[3]) : nullptr;
        if (!object || !value) return;
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        call(context->native, object, unsigned(s.x[2]), value, &exception);
        callback.check();
        jscException(cpu, *context, output, exception);
    });
JSC_END
#undef JSC_NAMED_KEY
#undef JSC_VALUE_KEY
#undef JSC_INDEX_KEY

JSC_ENTRY(JSObjectMakeFunctionWithCallback)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectMakeFunctionWithCallback, const void *, void *, void *, JscFunctionCallback);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *name = jscString(cpu, s.x[1]);
        const auto callback = s.x[2];
        if (!context || (s.x[1] && !name) || !callback) { s.x[0] = 0; return; }
        const auto *function = call(context->native, name ? name->native : nullptr, jscCallGuestFunction);
        if (function) context->handles->functionCallbacks.emplace(function, callback);
        s.x[0] = context->remember(function, cpu.process_.nextHostHandle);
    });
JSC_END
JSC_ENTRY(JSObjectCallAsFunction)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectCallAsFunction, const void *, void *, const void *, const void *,
                   size_t, const void *const *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        const auto *receiver = context ? context->lookup(s.x[2]) : nullptr;
        JscArguments values;
        if (!object || (s.x[2] && !receiver) ||
            !values.read(cpu, *context, s.x[3], s.x[4])) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[5];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        s.x[0] = context->remember(call(context->native, object, receiver,
                                       values.size(), values.data(), &exception),
                                   cpu.process_.nextHostHandle);
        callback.check();
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSObjectCallAsConstructor)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectCallAsConstructor, const void *, void *, const void *, size_t,
                   const void *const *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        JscArguments values;
        if (!object || !values.read(cpu, *context, s.x[2], s.x[3])) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        JscCallbackFrame callback(cpu, *context, s.x[0], cpu.process_.nextHostHandle);
        s.x[0] = context->remember(call(context->native, object, values.size(), values.data(),
                                       &exception), cpu.process_.nextHostHandle);
        callback.check();
        jscException(cpu, *context, output, exception);
    });
JSC_END
#undef JSC_NATIVE
#undef JSC_END
#undef JSC_ENTRY
