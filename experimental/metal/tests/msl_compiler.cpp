// SPDX-License-Identifier: MIT -- authored compiler/ownership/negative tests.
#include "../include/mine_msl.h"
#include <atomic>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <thread>
#include <vector>
static unsigned checks;
static void need(bool b, const char *m) {
    if (!b)
        throw std::runtime_error(m);
    checks++;
}
static std::string read(const char *p) {
    std::ifstream f(p);
    return {std::istreambuf_iterator<char>(f), {}};
}
static char diagnostic[4096];
static mine_msl_module *compile(mine_msl_library *l, const char *entry, unsigned stage) {
    mine_msl_module *m = nullptr;
    mine_msl_options o{sizeof(o), stage, 0, 0};
    auto rc = mine_msl_compile_stage(l, entry, &o, &m, diagnostic, sizeof diagnostic);
    if (rc)
        throw std::runtime_error(diagnostic);
    need(m, "missing module");
    return m;
}
static const char *minimal =
    R"(struct I {float4 v [[attribute(3)]];}; struct O {float4 p [[position]];}; vertex O renamed(I x [[stage_in]]) {O y={}; y.p=x.v;return y;})";
static void conditionalInterface() {
    const char source[] = R"(
        constant bool useTint [[function_constant(4)]];
        struct Interpolants {
            float4 position [[position]];
            float2 uv [[function_constant(useTint)]];
        };
        vertex Interpolants vertexMain(const device float2 *points [[buffer(0)]],
                                      uint index [[vertex_id]]) {
            Interpolants result;
            result.position = float4(points[index], 0, 1);
            if (useTint) result.uv = points[index];
            return result;
        }
        fragment float4 fragmentMain(Interpolants input [[stage_in]],
                                     constant float &tint [[buffer(3), function_constant(useTint)]]) {
            if (useTint) return float4(input.uv, tint, 1);
            return float4(1);
        }
    )";
    mine_msl_library *library = nullptr;
    need(!mine_msl_parse_library(source, sizeof(source)-1, &library, diagnostic, sizeof(diagnostic)), diagnostic);
    mine_shader_constant constant{};
    constant.struct_size = sizeof(constant);
    constant.abi_version = MINE_SHADER_CONSTANT_ABI;
    constant.data_type = 53; // MTLDataTypeBool
    constant.index = 4;
    constant.byte_count = 1;
    const char *entries[] = {"vertexMain", "fragmentMain"};
    for (const unsigned stage : {MINE_MSL_VERTEX, MINE_MSL_FRAGMENT}) {
        const bool vertex = stage == MINE_MSL_VERTEX;
        mine_msl_options options{sizeof(options), stage, 0, 0};
        for (const uint8_t enabled : {0, 1}) {
            constant.value[0] = enabled;
            mine_msl_module *module = nullptr;
            need(!mine_msl_compile_stage_with_constants(library, entries[!vertex], &options,
                &constant, 1, &module, diagnostic, sizeof(diagnostic)), diagnostic);
            size_t varyingCount = 0, argumentCount = 0;
            mine_msl_module_varyings(module, &varyingCount);
            auto *arguments = mine_msl_module_arguments(module, &argumentCount);
            need(varyingCount == enabled, "specialized varying reflection");
            need(argumentCount == (vertex ? 1u : unsigned(enabled)), "specialized resource reflection");
            if (vertex)
                need(arguments[0].kind == MINE_MSL_DEVICE_STORAGE_BUFFER && arguments[0].active,
                     "vertex storage reflection");
            mine_msl_module_destroy(module);
        }
    }
    mine_msl_library_destroy(library);
}
static void negatives() {
    std::vector<std::string> bad = {
        "/*",
        "#define V 2\n",
        "using namespace other;",
        "struct X {half4 v;};",
        "template<class T> T same(T a, T b){return a;} struct O {float4 p [[position]];}; "
        "vertex O f(){O o={};o.p=same(float4(1),1.0);return o;}",
        "template<class T> T bad(T value){return missing;} struct O {float4 p [[position]];}; "
        "vertex O f(){O o={};o.p=bad(float4(1));return o;}",
        "float readConstant(constant float& value){return value;} struct O {float4 p [[position]];}; "
        "vertex O f(){O o={};float x=1.0;o.p=float4(readConstant(x));return o;}",
        "struct I {float4 v [[attribute(0)]];float4 a [[attribute(0)]];}; struct O {float4 p "
        "[[position]];}; vertex O f(I x [[stage_in]]){O y={};return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1,2);return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=missing;return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};if(1){}return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=texture.sample();return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1);}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1);return y;} trailing",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1);return y;} vertex O "
        "f(){O y={};return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=1;return y;}",
        "struct B {float a;}; struct O {float4 p [[position]];}; vertex O f(constant B& a "
        "[[buffer(0)]], constant B& b [[buffer(0)]]){O y={};return y;}",
        "struct I {float4 v [[attribute(0)]];}; struct O {float4 p [[position]];}; vertex O "
        "f(I x [[stage_in]]){O y={};x.v=float4(1);return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1e1000);return y;}",
        "struct O {float4 p [[position]];}; vertex O f(){O y={};y.p=float4(1);return y;}\0garbage"};
    bad.back().push_back(0);
    bad.back() += "garbage";
    for (auto &s : bad) {
        mine_msl_library *l = (mine_msl_library *)1;
        int c = mine_msl_parse_library(s.data(), s.size(), &l, diagnostic, sizeof diagnostic);
        if (c == 0 || l != nullptr || !diagnostic[0]) {
            std::cerr << "accepted negative: " << s << "\n";
            throw std::runtime_error("invalid program accepted");
        }
        checks++;
    }
}
int main(int argc, char **argv) {
    try {
        if (argc == 5) {
            auto s = read(argv[1]);
            mine_msl_library *l{};
            int c = mine_msl_parse_library(s.data(), s.size(), &l, diagnostic, sizeof diagnostic);
            if (c)
                throw std::runtime_error(diagnostic);
            auto *m = compile(l, argv[2], unsigned(std::stoul(argv[3])));
            size_t n;
            auto *w = mine_msl_module_words(m, &n);
            std::ofstream out(argv[4], std::ios::binary);
            out.write((const char *)w, n * 4);
            std::cout << "{\"words\":" << n << ",\"entries\":" << mine_msl_library_entry_count(l)
                      << "}\n";
            mine_msl_library_destroy(l);
            mine_msl_module_destroy(m);
            return 0;
        }
        need(argc == 2, "usage compiler-test authored.metal OR source entry stage output.spv");
        auto source = read(argv[1]);
        mine_msl_library *l{};
        need(mine_msl_parse_library(source.data(), source.size(), &l, diagnostic,
                                    sizeof diagnostic) == 0,
             diagnostic);
        source.assign(source.size(), '!');
        need(mine_msl_library_entry_count(l) == 2, "entry enumeration");
        need(!strcmp(mine_msl_library_entry_name(l, 0), "placeShape") &&
                 mine_msl_library_entry_stage(l, 0) == MINE_MSL_VERTEX,
             "vertex discovery");
        need(!strcmp(mine_msl_library_entry_name(l, 1), "paintShape") &&
                 mine_msl_library_entry_stage(l, 1) == MINE_MSL_FRAGMENT,
             "fragment discovery");
        need(mine_msl_library_entry_name(l, 2) == nullptr &&
                 mine_msl_library_entry_stage(l, 2) == -1,
             "entry bounds");
        auto *v = compile(l, "placeShape", MINE_MSL_VERTEX);
        auto *f = compile(l, "paintShape", MINE_MSL_FRAGMENT);
        auto *cache = compile(l, "placeShape", MINE_MSL_VERTEX);
        auto coldMetrics = mine_msl_module_metrics(v);
        auto warmMetrics = mine_msl_module_metrics(cache);
        need(coldMetrics.parse_ns && coldMetrics.lower_emit_ns && coldMetrics.validate_ns &&
                 !warmMetrics.lower_emit_ns && !warmMetrics.validate_ns &&
                 warmMetrics.parse_ns == coldMetrics.parse_ns,
             "phase metrics reflect one parse / no lowering or validation on cache hit");
        size_t n, m;
        need(mine_msl_module_words(v, &n) == mine_msl_module_words(cache, &m) && n == m,
             "immutable shared cache");
        need(mine_msl_module_metrics(cache).cache_hit == 1 &&
                 mine_msl_module_metrics(v).cache_hit == 0,
             "cache metrics");
        for (auto *module : {v, f}) {
            size_t count;
            const auto *r = mine_msl_module_resources(module, &count);
            unsigned fields = 0;
            for (size_t i = 0; i < count; i++) {
                if (r[i].kind == MINE_MSL_BUFFER) {
                    need(r[i].slot == 0 && r[i].descriptor_set == unsigned(module == f),
                         "independent stage namespace");
                    need(r[i].byte_size == unsigned(module == v ? 96 : 48), "Metal block extent");
                }
                if (r[i].kind == MINE_MSL_BUFFER_FIELD) {
                    unsigned expected = module == v ? (r[i].member == 0   ? 0
                                                       : r[i].member == 1 ? 16
                                                                          : 32)
                                                    : (r[i].member == 0   ? 0
                                                       : r[i].member == 1 ? 16
                                                                          : 32);
                    need(r[i].byte_offset == expected, "Metal natural member offset");
                    fields++;
                }
            }
            need(fields == 3, "field reflection");
        }
        std::atomic<unsigned> ok{};
        std::vector<std::thread> threads;
        for (int i = 0; i < 6; i++)
            threads.emplace_back([&]() {
                mine_msl_options o{sizeof(o), MINE_MSL_FRAGMENT, 0, 0};
                mine_msl_module *x{};
                char d[128];
                if (mine_msl_compile_stage(l, "paintShape", &o, &x, d, sizeof d) == 0 &&
                    mine_msl_module_metrics(x).cache_hit)
                    ok++;
                mine_msl_module_destroy(x);
            });
        for (auto &t : threads)
            t.join();
        need(ok == 6, "concurrent cached compilation");
        mine_msl_options bad{sizeof(bad), MINE_MSL_FRAGMENT, 0, 0};
        mine_msl_module *x = (mine_msl_module *)1;
        need(mine_msl_compile_stage(l, "placeShape", &bad, &x, diagnostic, sizeof diagnostic) ==
                     MINE_MSL_INVALID &&
                 x == nullptr,
             "stage mismatch");
        bad.stage = MINE_MSL_VERTEX;
        need(mine_msl_compile_stage(l, "missing", &bad, &x, diagnostic, sizeof diagnostic) ==
                     MINE_MSL_INVALID &&
                 x == nullptr,
             "missing entry");
        mine_msl_library_destroy(l);
        need(mine_msl_module_words(v, &n) && n > 20 &&
                 !strcmp(mine_msl_module_entry(v), "placeShape"),
             "module lifetime after library release");
        mine_msl_module_destroy(v);
        mine_msl_module_destroy(f);
        mine_msl_module_destroy(cache);
        need(mine_msl_parse_library(minimal, strlen(minimal), &l, diagnostic, sizeof diagnostic) ==
                 0,
             diagnostic);
        v = compile(l, "renamed", MINE_MSL_VERTEX);
        mine_msl_library_destroy(l);
        mine_msl_module_destroy(v);
        conditionalInterface();
        negatives();
        std::cout << "{\"checks\":" << checks << ",\"parse_ns\":" << coldMetrics.parse_ns
                  << ",\"lower_emit_ns\":" << coldMetrics.lower_emit_ns
                  << ",\"validate_ns\":" << coldMetrics.validate_ns
                  << ",\"cache_hit\":" << warmMetrics.cache_hit
                  << ",\"compiler\":\"own typed AST/binary SPIR-V; no translator\"}\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
