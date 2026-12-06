/* SPDX-License-Identifier: MIT -- own lexer, typed AST and binary SPIR-V emitter.
 * MSL is parsed as a language; no source substitution or shader-name cases. */
#include "../include/mine_msl.h"
#include "../include/mine_air.h"
#include "msl_tokens.hpp"
#include <algorithm>
#include <bit>
#include <cctype>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <glslang/SPIRV/spirv.hpp11>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <unordered_map>
#include <spirv-tools/libspirv.h>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>
namespace {
using mine::msl::Error;
using mine::msl::Token;
[[noreturn]] void bad(const Token &t, const std::string &s, int code = MINE_MSL_UNSUPPORTED) {
    throw Error(code, "line " + std::to_string(t.line) + ":" + std::to_string(t.column) + ": " + s);
}
std::vector<Token> lex(const char *p, size_t n,uint32_t language) {
    std::vector<Token> out;
    size_t i = 0, line = 1, col = 1;
    auto advance = [&]() {
        if (p[i++] == '\n') {
            line++;
            col = 1;
        } else
            col++;
    };
    while (i < n) {
        if (std::isspace((unsigned char)p[i])) {
            advance();
            continue;
        }
        Token t{"", line, col};
        if (p[i] == '/' && i + 1 < n && p[i + 1] == '/') {
            while (i < n && p[i] != '\n')
                advance();
            continue;
        }
        if (p[i] == '/' && i + 1 < n && p[i + 1] == '*') {
            advance();
            advance();
            while (i + 1 < n && !(p[i] == '*' && p[i + 1] == '/'))
                advance();
            if (i + 1 >= n)
                bad(t, "unterminated comment", MINE_MSL_INVALID);
            advance();
            advance();
            continue;
        }
        if (p[i] == '#') {
            size_t b = i;
            while (i < n && p[i] != '\n')
                advance();
            std::string s(p + b, i - b), compact;
            for (char c : s)
                if (!std::isspace((unsigned char)c))
                    compact += c;
            if (compact != "#include<metal_stdlib>" && compact != "#include<simd/simd.h>")
                bad(t, "unsupported preprocessing directive");
            continue;
        }
        size_t b = i;
        if (std::isalpha((unsigned char)p[i]) || p[i] == '_') {
            do {
                advance();
            } while (i < n && (std::isalnum((unsigned char)p[i]) || p[i] == '_'));
        } else if (std::isdigit((unsigned char)p[i]) ||
                   (p[i] == '.' && i + 1 < n && std::isdigit((unsigned char)p[i + 1]))) {
            if (p[i] == '0' && i + 1 < n && (p[i + 1] == 'x' || p[i + 1] == 'X')) {
                advance();
                advance();
                size_t digits = i;
                while (i < n && std::isxdigit((unsigned char)p[i]))
                    advance();
                if (digits == i)
                    bad(t, "hexadecimal literal without digits", MINE_MSL_INVALID);
            } else {
                while (i < n && std::isdigit((unsigned char)p[i]))
                    advance();
                if (i < n && p[i] == '.') {
                    advance();
                    while (i < n && std::isdigit((unsigned char)p[i]))
                        advance();
                }
                if (i < n && (p[i] == 'e' || p[i] == 'E')) {
                    advance();
                    if (i < n && (p[i] == '+' || p[i] == '-'))
                        advance();
                    size_t start = i;
                    while (i < n && std::isdigit((unsigned char)p[i]))
                        advance();
                    if (start == i)
                        bad(t, "bad exponent", MINE_MSL_INVALID);
                }
            }
            if (i < n && (p[i] == 'f' || p[i] == 'F' || p[i] == 'u' || p[i] == 'U'))
                advance();
        } else if ((i + 1 < n &&
                   ((p[i] == '=' && p[i + 1] == '=') || (p[i] == '!' && p[i + 1] == '=') ||
                    (p[i] == '<' && p[i + 1] == '=') || (p[i] == '>' && p[i + 1] == '=') ||
                    (p[i] == '+' && p[i + 1] == '=') || (p[i] == '-' && p[i + 1] == '=') ||
                    (p[i] == '*' && p[i + 1] == '=') || (p[i] == '/' && p[i + 1] == '=') ||
                    (p[i] == '%' && p[i + 1] == '=') || (p[i] == '&' && p[i + 1] == '=') ||
                    (p[i] == '|' && p[i + 1] == '=') || (p[i] == '^' && p[i + 1] == '=') ||
                    (p[i] == '<' && p[i + 1] == '<') || (p[i] == '>' && p[i + 1] == '>') ||
                    (p[i] == '+' && p[i + 1] == '+') || (p[i] == '-' && p[i + 1] == '-') ||
                    (p[i] == ':' && p[i + 1] == ':') ||
                    (p[i] == '&' && p[i + 1] == '&') || (p[i] == '|' && p[i + 1] == '|'))) ||
                   (i + 2 < n && ((p[i] == '<' && p[i + 1] == '<' && p[i + 2] == '=') ||
                                  (p[i] == '>' && p[i + 1] == '>' && p[i + 2] == '=')))) {
            advance();
            advance();
            if (p[i - 1] == p[i - 2] && (p[i - 1] == '<' || p[i - 1] == '>') && i < n && p[i] == '=')
                advance();
            else if ((p[i - 1] == '%' || p[i - 1] == '&' || p[i - 1] == '|' || p[i - 1] == '^') &&
                     i < n && p[i] == '=')
                advance();
        } else if (strchr("{}[]();,.&=+-*/<>!:?%~^|", p[i]))
            advance();
        else
            bad(t, "unsupported character", MINE_MSL_INVALID);
        t.text.assign(p + b, i - b);
        if(t.text=="__METAL_VERSION__")t.text=language==MINE_MSL_LANGUAGE_2_0?"200":"120";
        out.push_back(t);
        if (out.size() > 65536)
            bad(t, "token limit exceeded", MINE_MSL_INVALID);
    }
    out.push_back({"<end>", line, col});
    return out;
}
struct Attr {
    std::string name;
    unsigned index = 0;
    std::string semantic;
    bool fixedLocation = false;
    bool flat = false;
    std::string condition{};
};
struct Field {
    Token token;
    std::string name;
    int type = 0;
    Attr attr;
    unsigned offset = 0;
};
struct Structure {
    std::string name;
    std::vector<Field> fields;
    unsigned size = 0, align = 1;
};
struct Symbol {
    enum Role { Input, Buffer, Local, ReadOnlyLocal, Texture, Sampler, ConstexprSampler, Constant,
                GridPosition, VertexIndex, DeviceBuffer } role;
    int type;
    unsigned binding = 0;
    bool constantReference = false;
    std::string condition{};
};
/* Metal constexpr sampler state, captured from the source declaration. */
struct SamplerOptions {
    unsigned mag = 0, min = 0, addressS = 0, addressT = 0, addressR = 0;
    unsigned mip = 0, pixel = 0, compare = 0;
};
struct Helper;
struct Expr {
    enum Kind { Literal, Variable, Member, MatrixColumn, Swizzle, Subscript, DeviceElement, Construct, Convert, Negate, Not, Binary,
                Call, HelperCall, Conditional, FunctionConstantDefined, ImageSize, ImageRead, ImageWrite } kind;
    Token token;
    int type = 0;
    std::string text;
    float number = 0;
    int32_t integer = 0;
    unsigned member = 0;
    std::vector<unsigned> components;
    std::vector<std::unique_ptr<Expr>> operands;
    std::shared_ptr<const Helper> helper;
};
struct GlobalConstant {
    int type;
    std::optional<unsigned> index;
    std::shared_ptr<const Expr> initializer;
};
using FunctionConstants = std::map<std::string, uint32_t>;
struct Stmt {
    enum Kind { Declare, Assign, Return, If, For, While, DoWhile, Switch, Break, Continue, Discard, Expression } kind;
    struct Case {
        Token token;
        std::unique_ptr<Expr> value; /* null is default. */
        std::vector<Stmt> body;
    };
    Token token;
    std::string name;
    int type = 0;
    unsigned member = 0;
    int containerType = 0;
    char compound = 0;
    bool uninitialized = false;
    std::vector<unsigned> components;
    std::unique_ptr<Expr> expression;  /* condition / returned value / switch selector */
    std::unique_ptr<Stmt> init, step;  /* for-loop initializer and increment */
    std::vector<Stmt> thenBody, elseBody, body;
    std::vector<Case> cases;
};
struct Helper {
    struct Parameter {
        std::string name;
        int type;
        bool readOnly;
        bool reference;
        bool constantReference;
    };
    Token name;
    int result;
    bool inlineHint = false;
    bool writableReferences = false;
    bool memoryLocals = false;
    std::vector<Parameter> arguments;
    std::vector<Stmt> body;
};
constexpr int voidResult = -1;
constexpr int boolType=5;
constexpr int intType=MINE_MSL_I32;   /* MTLDataTypeInt-compatible scalar id. */
constexpr int int2Type=10,int3Type=11,int4Type=12;
constexpr int float2x2Type=14,float3x3Type=15,float4x4Type=MINE_MSL_F32X4X4;
constexpr int uintScalarType=20,uint2Type=21,uint3Type=22,uint4Type=23;
constexpr int ushortType=24,halfType=28;
constexpr int texture2DType=50,samplerType=51,texture2DArrayType=52,texture3DType=53,textureCubeType=54;
constexpr int floatReadTextureType=55,halfReadTextureType=56,floatWriteTextureType=57,halfWriteTextureType=58;
bool booleanType(int type) { return type>=boolType && type<=boolType+3; }
bool floatType(int type) { return type>=1 && type<=4; }
bool halfValueType(int type) { return type>=halfType && type<halfType+4; }
bool floatingType(int type) { return floatType(type) || halfValueType(type); }
bool intVectorType(int type) { return type>=int2Type && type<=int4Type; }
bool uintVectorType(int type) { return type>=uintScalarType && type<=uint4Type; }
bool ushortValueType(int type) { return type>=ushortType && type<ushortType+4; }
bool unsignedIntegerType(int type) { return uintVectorType(type) || ushortValueType(type); }
bool integerType(int type) { return type==intType || intVectorType(type) || unsignedIntegerType(type); }
bool scalarOrVectorNumeric(int type) { return floatingType(type)||integerType(type); }
bool broadcastsFloatScalar(std::string_view name) {
    return name == "min" || name == "max" || name == "fmin" || name == "fmax" ||
           name == "clamp" || name == "mix" || name == "step" || name == "smoothstep" ||
           name == "fma" || name == "pow";
}
int matrixWidth(int type) {
    return type >= float2x2Type && type <= float4x4Type ? type - float2x2Type + 2 : 0;
}
bool localValueType(int type) {
    return scalarOrVectorNumeric(type) || booleanType(type) || matrixWidth(type);
}
bool sampledTextureType(int type) {
    return type == texture2DType || (type >= texture2DArrayType && type <= textureCubeType);
}
uint32_t sampledImageKind(int type) {
    switch(type) {
    case texture2DArrayType: return MINE_MSL_SAMPLED_IMAGE_2D_ARRAY;
    case textureCubeType: return MINE_MSL_SAMPLED_IMAGE_CUBE;
    case texture3DType: return MINE_MSL_SAMPLED_IMAGE_3D;
    default: return MINE_MSL_SAMPLED_IMAGE_2D;
    }
}
bool opaqueResourceType(int type) {
    return type == samplerType || sampledTextureType(type);
}
bool computeTextureType(int type) {
    return type >= floatReadTextureType && type <= halfWriteTextureType;
}
bool writableImageType(int type) {
    return type == floatWriteTextureType || type == halfWriteTextureType;
}
int imageValueType(int type) {
    return type == halfReadTextureType || type == halfWriteTextureType ? halfType+3 : 4;
}
int vectorWidth(int type) {
    if (floatType(type)) return type;
    if (halfValueType(type)) return type-halfType+1;
    if (ushortValueType(type)) return type-ushortType+1;
    if (booleanType(type)) return type-boolType+1;
    if (intVectorType(type)) return type==int2Type?2:type==int4Type?4:3;
    if (uintVectorType(type)) return type-uintScalarType+1;
    return 1;
}
int withWidth(int type, int width) {
    if (floatType(type)) return width;
    if (halfValueType(type)) return halfType+width-1;
    if (ushortValueType(type)) return ushortType+width-1;
    if (uintVectorType(type)) return uintScalarType+width-1;
    if (booleanType(type)) return boolType+width-1;
    return width == 1 ? intType : int2Type+width-2;
}
bool canConvertNumeric(int source, int target) {
    return scalarOrVectorNumeric(source) && scalarOrVectorNumeric(target) &&
           vectorWidth(source) == vectorWidth(target);
}
uint32_t metalDataType(int type) {
    if (type==intType) return 29; // MTLDataTypeInt.
    if (intVectorType(type)) return 29u+unsigned(vectorWidth(type)-1);
    if (uintVectorType(type)) return 33u+(type-uintScalarType);
    if (const int width = matrixWidth(type)) return 7u + 4u*unsigned(width-2);
    return type+2;
}
struct Program {
    std::vector<Structure> structures;
    std::map<std::string, int> types{
        {"float", 1}, {"float2", 2}, {"float3", 3}, {"float4", 4}, {"int",intType},
        {"float2x2",float2x2Type}, {"float3x3",float3x3Type}, {"float4x4",float4x4Type},
        {"int2",int2Type},{"int3",int3Type},{"int4",int4Type},
        {"uint",uintScalarType},{"uint2",uint2Type},{"uint3",uint3Type},{"uint4",uint4Type},
        {"bool", boolType}, {"bool2", boolType+1}, {"bool3", boolType+2}, {"bool4", boolType+3}};
    std::map<std::string, Symbol> symbols;
    std::map<std::string, GlobalConstant> constants;
    std::vector<std::string> arguments;
    std::vector<Stmt> statements;
    unsigned stage = 0;
    int resultType = 0;
    std::string entry;
    bool fastMathEnabled=true;
    /* Loops, switch, early return and discard make SSA slot merging ambiguous;
     * those functions use Function-storage locals instead of flat SSA values. */
    bool memoryLocals=false;
    const Structure &structure(int type) const {
        return structures.at(size_t(type - 100));
    }
};
unsigned sizeOf(int t) {
    if (integerType(t)) return 4u * unsigned(vectorWidth(t));
    if (const int width = matrixWidth(t)) return unsigned(width) * (width == 2 ? 8u : 16u);
    return t == 3 ? 16 : unsigned(t) * 4;
}
unsigned alignOf(int t) {
    if (integerType(t)) return vectorWidth(t) == 1 ? 4 : vectorWidth(t) == 2 ? 8 : 16;
    if (t == 1) return 4;
    return t == 2 || t == float2x2Type ? 8 : 16;
}
class Parser {
    std::vector<Token> tokens;
    size_t pos = 0;
    Program p;
    using Overloads = std::vector<std::shared_ptr<const Helper>>;
    std::map<std::string, Overloads> helpers;
    struct TemplateHelper {
        std::vector<std::string> parameters;
        std::shared_ptr<Helper> signature;
        size_t body;
        std::map<std::vector<int>, std::shared_ptr<const Helper>> instances;
        std::set<std::vector<int>> active;
    };
    std::map<std::string, std::vector<TemplateHelper>> templates;
    std::map<std::string, int> typeParameters;
    int helperResult = 0;
    unsigned depth = 0;
    bool fastMath;
    const Token &tok() const {
        return tokens.at(pos);
    }
    bool take(const char *s) {
        if (tok().text == s) {
            pos++;
            return true;
        }
        return false;
    }
    Token consume() {
        return tokens.at(pos++);
    }
    Token require(const char *s) {
        if (tok().text != s)
            bad(tok(), "expected '" + std::string(s) + "'", MINE_MSL_INVALID);
        return consume();
    }
    Token identifier() {
        auto t = consume();
        if (t.text.empty() || !(std::isalpha((unsigned char)t.text[0]) || t.text[0] == '_'))
            bad(t, "expected identifier", MINE_MSL_INVALID);
        return t;
    }
    int namedType(const std::string &name) const {
        if (auto t = typeParameters.find(name); t != typeParameters.end()) return t->second;
        if (auto type = p.types.find(name); type != p.types.end()) return type->second;
        constexpr std::string_view narrowTypes[]{"ushort","ushort2","ushort3","ushort4",
                                                 "half","half2","half3","half4"};
        for (int i = 0; i < 8; ++i)
            if (name == narrowTypes[i] && (i >= 4 || p.stage == MINE_MSL_COMPUTE)) return ushortType + i;
        return 0;
    }
    int type() {
        auto t = identifier();
        if (t.text == "texture2d" || t.text == "texture2d_array" || t.text == "texture3d" ||
            t.text == "texturecube") {
            require("<");
            auto inner = identifier();
            std::string accessMode = "sample";
            if (take(",")) {
                auto access = identifier();
                if (access.text == "access") {
                    require("::");
                    access = identifier();
                }
                accessMode=std::move(access.text);
            }
            require(">");
            if (p.stage == MINE_MSL_COMPUTE && t.text == "texture2d" &&
                (inner.text == "float" || inner.text == "half")) {
                if (accessMode == "read")
                    return inner.text == "half" ? halfReadTextureType : floatReadTextureType;
                if (accessMode == "write")
                    return inner.text == "half" ? halfWriteTextureType : floatWriteTextureType;
            }
            if (inner.text != "float" || accessMode != "sample")
                bad(inner, "unsupported texture component type or access mode");
            return t.text == "texture2d" ? texture2DType : t.text == "texture2d_array" ? texture2DArrayType :
                   t.text == "texture3d" ? texture3DType : textureCubeType;
        }
        if (t.text == "sampler")
            return samplerType;
        const int value = namedType(t.text);
        if (!value)
            bad(t, "unsupported or unknown type '" + t.text + "'");
        return value;
    }
    unsigned numberIndex(const Token &t, const std::string &s, unsigned limit = 31) {
        unsigned v = 0;
        auto r = std::from_chars(s.data(), s.data() + s.size(), v);
        if (r.ec != std::errc{} || r.ptr != s.data() + s.size())
            bad(t, "invalid attribute index", MINE_MSL_INVALID);
        if (v > limit)
            bad(t, "attribute index exceeds slice limit");
        return v;
    }
    unsigned index(unsigned limit = 31) {
        Token t = consume();
        if (t.text.empty() ||
            !std::all_of(t.text.begin(), t.text.end(), [](char c) { return c >= '0' && c <= '9'; }))
            bad(t, "expected integer attribute index", MINE_MSL_INVALID);
        return numberIndex(t, t.text, limit);
    }
    void parseAttribute(Attr &a, bool field) {
        const auto token = identifier();
        if (token.text == "flat") {
            if (!field || a.flat)
                bad(token, "flat requires a single varying qualifier", MINE_MSL_INVALID);
            a.flat = true;
            return;
        }
        if (token.text == "function_constant" && tok().text == "(" &&
            !tokens.at(pos + 1).text.empty() && !std::isdigit(static_cast<unsigned char>(tokens.at(pos + 1).text[0]))) {
            require("(");
            const auto name = identifier();
            const auto found = p.constants.find(name.text);
            if (!a.condition.empty() || found == p.constants.end() ||
                found->second.type != boolType || !found->second.index)
                bad(name, "conditional interface requires one Boolean function constant", MINE_MSL_INVALID);
            a.condition = name.text;
            require(")");
            return;
        }
        if (!a.name.empty())
            bad(token, "multiple binding or stage attributes", MINE_MSL_INVALID);
        a.name = token.text;
        if (a.name == "attribute" || a.name == "buffer" || a.name == "color" ||
            a.name == "texture" || a.name == "sampler" || a.name == "function_constant") {
            require("(");
            a.index = index(a.name == "function_constant" ? 65535 :
                            a.name == "texture" && p.stage == MINE_MSL_COMPUTE ? 127 : 31);
            require(")");
        } else if (a.name == "depth") {
            require("(");
            const auto qualifier=identifier();
            if (qualifier.text!="any" && qualifier.text!="greater" && qualifier.text!="less")
                bad(qualifier,"unknown fragment depth qualifier",MINE_MSL_INVALID);
            a.semantic=qualifier.text;
            require(")");
        } else if (a.name == "user") {
            require("(");
            auto t = identifier();
            a.semantic=t.text;
            if (t.text.starts_with("locn") && t.text.size()>4 &&
                std::all_of(t.text.begin()+4,t.text.end(),[](char c){return c>='0'&&c<='9';})) {
                a.index=numberIndex(t,t.text.substr(4));
                a.fixedLocation=true;
            }
            require(")");
        } else if (a.name != "position" && a.name != "stage_in" && a.name != "thread_position_in_grid" &&
                   a.name != "vertex_id")
            bad(tok(), "unsupported attribute '" + a.name + "'");
    }
    Attr attribute(bool field = false) {
        Attr a;
        while (tok().text == "[" && tokens.at(pos + 1).text == "[") {
            pos += 2;
            do { parseAttribute(a, field); } while (take(","));
            require("]");
            require("]");
        }
        return a;
    }
    void convertScalar(std::unique_ptr<Expr> &value,int target) {
        if (value->type == target || !canConvertNumeric(value->type, target)) return;
        auto conversion=std::make_unique<Expr>();
        conversion->kind=Expr::Convert;
        conversion->token=value->token;
        conversion->type=target;
        conversion->operands.push_back(std::move(value));
        value=std::move(conversion);
    }
    bool hasHelper(const std::string &name) const {
        return helpers.contains(name) || templates.contains(name);
    }
    void resolveHelper(const Token &name, Expr &call) {
        Overloads overloads;
        if (auto it = helpers.find(name.text); it != helpers.end()) overloads = it->second;
        struct Deduction {
            TemplateHelper *definition;
            std::vector<int> types;
        };
        std::map<const Helper *, Deduction> deductions;
        if (auto it = templates.find(name.text); it != templates.end()) {
            for (auto &definition : it->second) {
                const auto &pattern = *definition.signature;
                if (pattern.arguments.size() != call.operands.size()) continue;
                std::vector<int> types(definition.parameters.size());
                auto candidate = std::make_shared<Helper>();
                candidate->arguments = pattern.arguments;
                bool matches = true;
                for (size_t i = 0; i < candidate->arguments.size(); ++i) {
                    int &formal = candidate->arguments[i].type;
                    if (formal >= voidResult) continue;
                    int &deduced = types.at(size_t(-2 - formal));
                    const int actual = call.operands[i]->type;
                    if (deduced && deduced != actual) { matches = false; break; }
                    formal = deduced = actual;
                }
                if (!matches || std::find(types.begin(), types.end(), 0) != types.end()) continue;
                deductions.emplace(candidate.get(), Deduction{&definition, std::move(types)});
                overloads.push_back(std::move(candidate));
            }
        }
        std::vector<std::pair<std::shared_ptr<const Helper>, uint32_t>> viable;
        uint32_t requiredConversions = ~uint32_t{0};
        for (const auto &helper : overloads) {
            if (helper->arguments.size() != call.operands.size()) continue;
            uint32_t conversions = 0;
            bool matches = true;
            for (size_t i = 0; i < call.operands.size(); ++i) {
                const int source = call.operands[i]->type;
                const int target = helper->arguments[i].type;
                if (helper->arguments[i].constantReference) {
                    const Expr *base = call.operands[i].get();
                    while (base->kind == Expr::Member || base->kind == Expr::Subscript ||
                           base->kind == Expr::MatrixColumn) base = base->operands[0].get();
                    const auto it = p.symbols.find(base->text);
                    if (source != target || base->kind != Expr::Variable || it == p.symbols.end() ||
                        (it->second.role != Symbol::Buffer && it->second.role != Symbol::Constant &&
                         !it->second.constantReference)) {
                        matches = false;
                        break;
                    }
                }
                if (helper->arguments[i].reference && !helper->arguments[i].readOnly) {
                    const Expr &argument = *call.operands[i];
                    const Expr &base = argument.kind == Expr::Member ? *argument.operands[0] : argument;
                    const auto it = p.symbols.find(base.text);
                    if (source != target || base.kind != Expr::Variable || it == p.symbols.end() ||
                        (it->second.role != Symbol::Local && it->second.role != Symbol::GridPosition)) {
                        matches = false;
                        break;
                    }
                }
                if (source == target) continue;
                if (!canConvertNumeric(source, target)) {
                    matches = false;
                    break;
                }
                conversions |= uint32_t{1} << i;
            }
            if (matches) {
                viable.emplace_back(helper, conversions);
                requiredConversions &= conversions;
            }
        }
        if (viable.empty())
            bad(name, "no matching Metal helper overload", MINE_MSL_INVALID);
        // The best overload must be at least as good for every argument.
        const bool exactNonTemplate = std::any_of(viable.begin(), viable.end(), [&](const auto &item) {
            return item.second == requiredConversions && !deductions.contains(item.first.get());
        });
        for (const auto &[helper, conversions] : viable) {
            if (conversions != requiredConversions || (exactNonTemplate && deductions.contains(helper.get()))) continue;
            if (call.helper) bad(name, "ambiguous Metal helper overload", MINE_MSL_INVALID);
            call.helper = helper;
        }
        if (!call.helper) bad(name, "ambiguous Metal helper overload", MINE_MSL_INVALID);
        if (auto it = deductions.find(call.helper.get()); it != deductions.end()) {
            auto &definition = *it->second.definition;
            const auto &types = it->second.types;
            if (auto cached = definition.instances.find(types); cached != definition.instances.end()) {
                call.helper = cached->second;
            } else {
                if (!definition.active.insert(types).second) bad(name, "recursive Metal helper template");
                const auto &pattern = *definition.signature;
                auto instance = std::make_shared<Helper>();
                instance->name = pattern.name;
                instance->inlineHint = pattern.inlineHint;
                instance->writableReferences = pattern.writableReferences;
                instance->arguments = call.helper->arguments;
                instance->result = pattern.result < voidResult ? types.at(size_t(-2 - pattern.result)) : pattern.result;
                auto outerParameters = std::move(typeParameters);
                typeParameters.clear();
                for (size_t i = 0; i < types.size(); ++i) typeParameters.emplace(definition.parameters[i], types[i]);
                const size_t resume = pos;
                pos = definition.body;
                parseHelperBody(*instance);
                pos = resume;
                typeParameters = std::move(outerParameters);
                definition.active.erase(types);
                definition.instances.emplace(types, instance);
                call.helper = std::move(instance);
            }
        }
        call.kind = Expr::HelperCall;
        call.type = call.helper->result;
        if (call.helper->writableReferences) p.memoryLocals = true;
        for (size_t i = 0; i < call.operands.size(); ++i)
            convertScalar(call.operands[i], call.helper->arguments[i].type);
    }
    unsigned fieldIndex(int type, const Token &t) {
        if (type < 100)
            bad(t, "member access requires a structure in this slice");
        const auto &s = p.structure(type);
        for (unsigned i = 0; i < s.fields.size(); i++)
            if (s.fields[i].name == t.text)
                return i;
        bad(t, "unknown member '" + t.text + "'");
    }
    std::vector<unsigned> componentIndices(int type, const Token &t, bool writable) {
        if (vectorWidth(type) < 2 || type >= 100)
            bad(t, "component selection requires a vector");
        if (t.text.empty() || t.text.size() > 4)
            bad(t, "swizzle must contain one to four components");
        const char *alphabet = strchr("xyzw", t.text[0]) ? "xyzw" : "rgba";
        std::vector<unsigned> result;
        std::set<unsigned> seen;
        for (char c : t.text) {
            const char *found = strchr(alphabet, c);
            if (!found || unsigned(found - alphabet) >= unsigned(vectorWidth(type)))
                bad(t, "invalid, mixed-family or out-of-range vector component");
            unsigned index = unsigned(found - alphabet);
            if (writable && !seen.insert(index).second)
                bad(t, "a component may appear only once in an assignment swizzle");
            result.push_back(index);
        }
        return result;
    }
    void computeTextureMethod(Expr &e) {
        const auto textureType=e.operands[0]->type;
        const bool write=e.text == "write" && writableImageType(textureType);
        if (!write && (e.text != "read" || writableImageType(textureType)))
            bad(e.token, "texture method does not match its access mode");
        if (write) {
            auto value=expression();
            convertScalar(value,imageValueType(textureType));
            if (value->type != imageValueType(textureType))
                bad(e.token, "texture write requires a four-component color");
            e.operands.push_back(std::move(value));
            require(",");
        }
        auto coordinate=expression();
        if (!unsignedIntegerType(coordinate->type) || vectorWidth(coordinate->type)!=2)
            bad(e.token, "texture read or write requires an unsigned two-component coordinate");
        convertScalar(coordinate,uint2Type);
        e.operands.push_back(std::move(coordinate));
        require(")");
        e.kind=write ? Expr::ImageWrite : Expr::ImageRead;
        e.type=write ? 0 : imageValueType(textureType);
    }
    std::unique_ptr<Expr> primary() {
        if (++depth > 128)
            bad(tok(), "expression nesting limit");
        std::unique_ptr<Expr> e;
        if (take("(")) {
            e = expression();
            require(")");
        } else if (take("-")) {
            e = std::make_unique<Expr>();
            e->kind = Expr::Negate;
            e->token = tokens[pos - 1];
            e->operands.push_back(primary());
            e->type = e->operands[0]->type;
            if (!floatingType(e->type) && e->type!=intType)
                bad(e->token, "negation requires scalar/vector");
        } else if (take("!")) {
            e = std::make_unique<Expr>();
            e->kind = Expr::Negate;
            e->token = tokens[pos - 1];
            e->operands.push_back(primary());
            e->type = e->operands[0]->type;
            if (!booleanType(e->type))
                bad(e->token, "! requires a boolean scalar or vector");
        } else if (take("~")) {
            e = std::make_unique<Expr>();
            e->kind = Expr::Not;
            e->token = tokens[pos - 1];
            e->operands.push_back(primary());
            e->type = e->operands[0]->type;
            if (!integerType(e->type))
                bad(e->token, "~ requires an integer scalar or vector");
        } else {
            auto t = consume();
            bool qualified = take("::");
            if (qualified) {
                if (t.text != "fast" && t.text != "precise" && t.text != "metal")
                    bad(t, "unsupported namespace");
                t = identifier();
                if (tok().text != "(")
                    bad(t, "expected a qualified intrinsic call");
            }
            e = std::make_unique<Expr>();
            e->token = t;
            e->text = t.text;
            if (t.text == "false" || t.text == "true") {
                e->kind = Expr::Literal;
                e->type = boolType;
                e->integer = t.text == "true";
            } else if (std::isdigit((unsigned char)t.text[0]) || t.text[0] == '.') {
                e->kind = Expr::Literal;
                std::string number = t.text;
                bool suffixUnsigned = !number.empty() && (number.back()=='u' || number.back()=='U');
                if (suffixUnsigned) number.pop_back();
                if (number.size()>2 && number[0]=='0' && (number[1]=='x'||number[1]=='X')) {
                    e->type = suffixUnsigned ? uintScalarType : intType;
                    uint64_t value = 0;
                    auto r = std::from_chars(number.data()+2,number.data()+number.size(),value,16);
                    if (r.ec!=std::errc{} || r.ptr!=number.data()+number.size() || value>UINT32_MAX)
                        bad(t,"hexadecimal literal outside 32-bit range",MINE_MSL_INVALID);
                    e->integer=int32_t(uint32_t(value));
                } else if (number.find_first_of(".eEfF")==std::string::npos) {
                    e->type=suffixUnsigned ? uintScalarType : intType;
                    uint32_t value=0;
                    auto r=std::from_chars(number.data(),number.data()+number.size(),value);
                    if (r.ec!=std::errc{} || r.ptr!=number.data()+number.size())
                        bad(t,"integer literal outside 32-bit range",MINE_MSL_INVALID);
                    if (!suffixUnsigned && value>INT32_MAX)
                        bad(t,"integer literal outside signed 32-bit range",MINE_MSL_INVALID);
                    e->integer=std::bit_cast<int32_t>(value);
                } else {
                    e->type=1;
                    if (number.back()=='f' || number.back()=='F') number.pop_back();
                    auto r=std::from_chars(number.data(),number.data()+number.size(),e->number);
                    if (r.ec!=std::errc{} || r.ptr!=number.data()+number.size() || !std::isfinite(e->number))
                        bad(t,"invalid finite float literal",MINE_MSL_INVALID);
                }
            } else if (const int valueType=namedType(t.text); valueType && take("(")) {
                e->kind = Expr::Construct;
                e->type = valueType;
                const int columns = matrixWidth(e->type);
                if (!scalarOrVectorNumeric(e->type) && e->type != boolType && !columns)
                    bad(t, "only numeric scalar, vector, and square matrix constructors are supported");
                if (!take(")")) {
                    do {
                        e->operands.push_back(expression());
                    } while (take(","));
                    require(")");
                }
                if (columns) {
                    if (e->operands.size() == 1) {
                        auto &value = e->operands[0];
                        convertScalar(value, 1);
                        if (value->type != 1 && value->type != e->type)
                            bad(t, "matrix constructor requires a scalar diagonal or a matching matrix");
                    } else if (e->operands.size() != size_t(columns) ||
                               !std::all_of(e->operands.begin(), e->operands.end(),
                                           [columns](const auto &value) { return value->type == columns; })) {
                        bad(t, "matrix constructor requires one vector for each column");
                    }
                } else if (vectorWidth(e->type) == 1) {
                    if (e->operands.size() != 1)
                        bad(t, "scalar constructor requires one scalar");
                    const int source = e->operands[0]->type;
                    if (vectorWidth(source) != 1 || !(source == boolType || scalarOrVectorNumeric(source)))
                        bad(t, "scalar constructor requires a boolean or numeric scalar");
                    if (source == e->type) e = std::move(e->operands[0]);
                    else e->kind = Expr::Convert;
                } else {
                    unsigned n = 0;
                    for (auto &a : e->operands) {
                        if (scalarOrVectorNumeric(a->type))
                            convertScalar(a,withWidth(e->type,vectorWidth(a->type)));
                        if (!scalarOrVectorNumeric(a->type))
                            bad(t, "constructor arguments must be scalar/vector");
                        n += unsigned(vectorWidth(a->type));
                    }
                    if (!(e->operands.size() == 1 && vectorWidth(e->operands[0]->type) == 1) &&
                        n != unsigned(vectorWidth(e->type)))
                        bad(t, "constructor component count mismatch");
                }
            } else if (take("(")) {
                e->kind = Expr::Call;
                if (!take(")")) {
                    do { e->operands.push_back(expression()); } while (take(","));
                    require(")");
                }
                if (t.text == "is_function_constant_defined") {
                    if (e->operands.size() != 1 || e->operands[0]->kind != Expr::Variable)
                        bad(t, "is_function_constant_defined requires a declared function constant");
                    auto constant = p.constants.find(e->operands[0]->text);
                    if (constant == p.constants.end() || !constant->second.index)
                        bad(t, "is_function_constant_defined requires a declared function constant");
                    e->kind = Expr::FunctionConstantDefined;
                    e->type = boolType;
                    e->text = constant->first;
                    e->operands.clear();
                } else if (!qualified && hasHelper(t.text)) {
                    resolveHelper(t, *e);
                } else {
                static const std::map<std::string,unsigned> arity{{"dot",2},{"normalize",1},{"sqrt",1},{"fabs",1},
                    {"floor",1},{"isunordered",2},{"any",1},{"all",1},{"abs",1},{"ceil",1},{"trunc",1},
                    {"round",1},{"fract",1},{"sin",1},{"cos",1},{"tan",1},{"atan2",2},{"exp",1},{"log",1},
                    {"saturate",1},{"sign",1},{"sinh",1},{"cosh",1},{"tanh",1},{"exp2",1},{"log2",1},
                    {"radians",1},{"degrees",1},{"inverseSqrt",1},{"rsqrt",1},{"fmax",2},{"fmin",2},
                    {"smoothstep",3},{"fma",3},{"select",3},{"saturate",1},
                    {"pow",2},{"min",2},{"max",2},{"clamp",3},{"mix",3},{"step",2},{"faceforward",3},
                    {"length",1},{"distance",2},{"cross",2},{"reflect",2},{"refract",3},
                    {"fwidth",1},{"dfdx",1},{"dfdy",1},{"fwidthFine",1},{"dfdxFine",1},{"dfdyFine",1}};
                auto f = arity.find(t.text);
                if (f == arity.end() || e->operands.size() != f->second)
                    bad(t, "unknown intrinsic or incorrect argument count");
                for (auto &operand:e->operands)
                    if (floatType(operand->type)||integerType(operand->type))
                        convertScalar(operand,floatType(operand->type)||
                                      (unsignedIntegerType(operand->type))?operand->type:1);
                int type = e->operands[0]->type;
                if (t.text == "isunordered" || t.text == "select") {
                    if (t.text=="select") {
                        if (!booleanType(e->operands[0]->type) ||
                            e->operands[1]->type!=e->operands[2]->type ||
                            !scalarOrVectorNumeric(e->operands[1]->type))
                            bad(t,"select requires a boolean mask and two matching numeric values");
                        e->type=e->operands[1]->type;
                    } else {
                        if (type<1 || type>4 || e->operands[1]->type!=type)
                            bad(t, "isunordered requires matching floats or float vectors");
                        e->type = boolType+type-1;
                    }
                } else if (t.text == "any" || t.text == "all") {
                    if (!booleanType(type)) bad(t, "boolean reduction requires a boolean value");
                    e->type = boolType;
                } else if (t.text == "length") {
                    if (type < 2 || type > 4) bad(t, "length requires a float vector");
                    e->type = 1;
                } else if (t.text == "distance") {
                    if (type < 2 || type > 4 || e->operands[1]->type != type)
                        bad(t, "distance requires matching float vectors");
                    e->type = 1;
                } else if (t.text == "cross") {
                    if (type != 3 || e->operands[1]->type != 3) bad(t, "cross requires float3");
                    e->type = 3;
                } else if (t.text == "reflect") {
                    if (type < 2 || type > 4 || e->operands[1]->type != type)
                        bad(t, "reflect requires matching float vectors");
                    e->type = type;
                } else if (t.text == "refract") {
                    if (type < 2 || type > 4 || e->operands[1]->type != type || e->operands[2]->type != 1)
                        bad(t, "refract requires matching float vectors and a scalar eta");
                    e->type = type;
                } else if (t.text == "smoothstep") {
                    if ((type<2||type>4) && type!=1)
                        bad(t,"smoothstep requires float scalars or vectors");
                    for (const auto &a:e->operands)
                        if (a->type!=type && !(a->type==1&&type>1))
                            bad(t,"smoothstep arguments must be float scalars or matching vectors");
                    e->type=type;
                } else {
                    if (type < 1 || type > 4) bad(t, "intrinsics require float scalar/vector");
                    for (const auto &a : e->operands)
                        if (a->type != type && !(a->type == 1 && broadcastsFloatScalar(t.text)))
                            bad(t, "intrinsic '" + t.text + "' requires matching argument types");
                    if ((t.text == "dot" || t.text == "normalize" || t.text == "faceforward") && type == 1)
                        bad(t, "geometric intrinsic requires a float vector");
                    e->type = t.text == "dot" ? 1 : type;
                }
                }
            } else {
                e->kind = Expr::Variable;
                auto s = p.symbols.find(t.text);
                if (s == p.symbols.end())
                    bad(t, "unknown value '" + t.text + "'");
                e->type = s->second.type;
            }
        }
        while (tok().text == "[" || tok().text == ".") {
            if (take("[")) {
                if (e->kind == Expr::Variable && p.symbols.at(e->text).role == Symbol::DeviceBuffer) {
                    auto index = expression();
                    if (!integerType(index->type) || vectorWidth(index->type) != 1)
                        bad(index->token, "device buffer subscript requires a scalar integer");
                    require("]");
                    auto element = std::make_unique<Expr>();
                    element->kind = Expr::DeviceElement;
                    element->token = e->token;
                    element->text = e->text;
                    element->type = e->type;
                    element->operands.push_back(std::move(index));
                    e = std::move(element);
                    continue;
                }
                if (const int columns = matrixWidth(e->type)) {
                    auto index = consume();
                    unsigned column = 0;
                    const auto end = index.text.data() + index.text.size();
                    auto result = std::from_chars(index.text.data(), end, column);
                    if (result.ec != std::errc{} || result.ptr != end || column >= unsigned(columns))
                        bad(index, "matrix subscript requires a constant column within its bounds");
                    require("]");
                    auto m = std::make_unique<Expr>();
                    m->kind = Expr::MatrixColumn;
                    m->token = index;
                    m->type = columns;
                    m->member = column;
                    m->operands.push_back(std::move(e));
                    e = std::move(m);
                    continue;
                }
                auto subscript = std::make_unique<Expr>();
                subscript->kind = Expr::Subscript;
                subscript->token = tok();
                int width = vectorWidth(e->type);
                auto index = expression();
                if (!integerType(index->type) || vectorWidth(index->type) != 1)
                    bad(subscript->token, "vector subscript requires a scalar integer");
                require("]");
                if (width < 2)
                    bad(subscript->token, "subscript requires a vector");
                if (booleanType(e->type))
                    bad(subscript->token, "boolean vector subscript is unsupported");
                subscript->type = withWidth(e->type,1);
                subscript->operands.push_back(std::move(e));
                subscript->operands.push_back(std::move(index));
                e = std::move(subscript);
                continue;
            }
            require(".");
            auto t = identifier();
            auto m = std::make_unique<Expr>();
            m->token = t;
            if (take("(")) {
                m->kind = Expr::Call;
                m->text = t.text;
                m->operands.push_back(std::move(e));
                const int resourceType=m->operands[0]->type;
                if ((resourceType==texture2DType || computeTextureType(resourceType)) &&
                    (m->text=="get_width" || m->text=="get_height")) {
                    require(")");
                    m->kind=Expr::ImageSize;
                    m->type=uintScalarType;
                    m->member=m->text=="get_height" ? 1 : 0;
                    e=std::move(m);
                    continue;
                }
                if (computeTextureType(m->operands[0]->type)) {
                    computeTextureMethod(*m);
                    e=std::move(m);
                    continue;
                }
                if (m->text != "sample")
                    bad(t, "unknown method");
                if (!sampledTextureType(m->operands[0]->type))
                    bad(t, "sample requires a sampled texture");
                m->operands.push_back(expression());
                require(",");
                m->operands.push_back(expression());
                if (m->operands[1]->type != samplerType)
                    bad(t, "sample requires a sampler");
                const int textureType=m->operands[0]->type;
                auto &coordinate=m->operands[2];
                if (textureType==texture2DArrayType && coordinate->type==2) {
                    require(",");
                    auto layer=expression();
                    if (!integerType(layer->type) || vectorWidth(layer->type)!=1)
                        bad(t, "texture array layer requires an integer scalar");
                    convertScalar(layer,1);
                    auto packed=std::make_unique<Expr>();
                    packed->kind=Expr::Construct;
                    packed->token=t;
                    packed->type=3;
                    packed->operands.push_back(std::move(coordinate));
                    packed->operands.push_back(std::move(layer));
                    coordinate=std::move(packed);
                }
                if (coordinate->type!=(textureType==texture2DType?2:3) &&
                    !(textureType==texture3DType && coordinate->type==4))
                    bad(t, "sample coordinate does not match the texture type");
                if (take(",")) {
                    if (take("metal"))require("::");
                    require("level");
                    require("(");
                    auto level=expression();
                    require(")");
                    convertScalar(level,1);
                    if (level->type!=1)
                        bad(t, "sample level requires a numeric scalar");
                    m->operands.push_back(std::move(level));
                }
                require(")");
                m->type = 4;
            } else if (e->type >= 100) {
                m->kind = Expr::Member;
                m->member = fieldIndex(e->type, t);
                m->type = p.structure(e->type).fields[m->member].type;
                m->operands.push_back(std::move(e));
            } else {
                m->kind = Expr::Swizzle;
                m->components = componentIndices(e->type, t, false);
                m->type = withWidth(e->type,int(m->components.size()));
                m->operands.push_back(std::move(e));
            }
            e = std::move(m);
        }
        depth--;
        return e;
    }
    /* Precedence climbing over explicit levels so integer, bitwise, shift and
     * logical operators keep their C/MSL precedence in one typed tree. */
    static int levelOf(const std::string &op) {
        if (op == "||") return 1;
        if (op == "&&") return 2;
        if (op == "|") return 3;
        if (op == "^") return 4;
        if (op == "&") return 5;
        if (op == "==" || op == "!=") return 6;
        if (op == "<" || op == ">" || op == "<=" || op == ">=") return 7;
        if (op == "<<" || op == ">>") return 8;
        if (op == "+" || op == "-") return 9;
        if (op == "*" || op == "/" || op == "%") return 10;
        return 0;
    }
    std::unique_ptr<Expr> binary(unsigned minimum) {
        auto lhs = primary();
        for (;;) {
            int level = levelOf(tok().text);
            if (level == 0 || level < int(minimum)) break;
            Token op = consume();
            /* Left-associative: recurse one level deeper. */
            auto rhs = binary(unsigned(level) + 1);
            auto combined = combine(op, std::move(lhs), std::move(rhs));
            lhs = std::move(combined);
        }
        return lhs;
    }
    std::unique_ptr<Expr> combine(const Token &op,std::unique_ptr<Expr> lhs,std::unique_ptr<Expr> rhs) {
        auto e = std::make_unique<Expr>();
        e->kind = Expr::Binary;
        e->token = op;
        e->text = op.text;
        if (op.text == "&&" || op.text == "||") {
            if (!booleanType(lhs->type) || rhs->type!=lhs->type)
                bad(op, op.text + " requires matching boolean operands");
            e->type = lhs->type;
            e->operands.push_back(std::move(lhs));
            e->operands.push_back(std::move(rhs));
            return e;
        }
        if (integerType(lhs->type) && integerType(rhs->type) &&
            vectorWidth(lhs->type)==1 && vectorWidth(rhs->type)==1) {
            if (lhs->type==ushortType) convertScalar(lhs,intType);
            if (rhs->type==ushortType) convertScalar(rhs,intType);
            if (lhs->type==uintScalarType || rhs->type==uintScalarType) {
                convertScalar(lhs,uintScalarType);
                convertScalar(rhs,uintScalarType);
            }
        }
        if (integerType(lhs->type) && floatingType(rhs->type))
            convertScalar(lhs,rhs->type);
        if (floatingType(lhs->type) && integerType(rhs->type))
            convertScalar(rhs,lhs->type);
        if (integerType(lhs->type)||integerType(rhs->type)) {
            if (lhs->type!=rhs->type) {
                if (integerType(lhs->type)&&integerType(rhs->type)) {
                    /* C integer promotion: a literal or the narrower operand
                     * adopts the wider/more explicit integer type. */
                    if (vectorWidth(lhs->type)==vectorWidth(rhs->type)) {
                        if (rhs->kind==Expr::Literal) convertScalar(rhs,lhs->type);
                        else if (lhs->kind==Expr::Literal) convertScalar(lhs,rhs->type);
                        else if (unsignedIntegerType(rhs->type)) convertScalar(lhs,rhs->type);
                        else if (unsignedIntegerType(lhs->type)) convertScalar(rhs,lhs->type);
                        else convertScalar(rhs,lhs->type);
                    }
                }
            }
            if (!integerType(lhs->type)||lhs->type!=rhs->type)
                bad(op,"integer operands must have the same scalar/vector type");
            int width=vectorWidth(lhs->type);
            bool compare=op.text=="<"||op.text==">"||op.text=="<="||op.text==">="||
                         op.text=="=="||op.text=="!=";
            if (op.text=="%" && (lhs->type!=intType && !unsignedIntegerType(lhs->type)))
                bad(op,"vector remainder requires integer vectors");
            if ((op.text=="<<"||op.text==">>"||op.text=="&"||op.text=="^"||op.text=="|") &&
                !integerType(rhs->type))
                bad(op,"bitwise operands must be integers");
            e->type = compare ? boolType+width-1 : lhs->type;
            e->operands.push_back(std::move(lhs));
            e->operands.push_back(std::move(rhs));
            return e;
        }
        if (floatType(lhs->type) && halfValueType(rhs->type))
            convertScalar(rhs, vectorWidth(rhs->type));
        if (halfValueType(lhs->type) && floatType(rhs->type))
            convertScalar(lhs, vectorWidth(lhs->type));
        if (lhs->type!=rhs->type) {
            if (floatType(rhs->type)) convertScalar(lhs,1);
            if (floatType(lhs->type)) convertScalar(rhs,1);
        }
        int a = lhs->type, b = rhs->type;
        if (op.text=="<"||op.text==">"||op.text=="<="||op.text==">="||op.text=="=="||op.text=="!=") {
            if (!floatingType(a) || b!=a)
                bad(op, "comparison requires compatible numeric operands");
            e->type = withWidth(boolType,vectorWidth(a));
            e->operands.push_back(std::move(lhs));
            e->operands.push_back(std::move(rhs));
            return e;
        }
        e->type = a;
        if (op.text == "*" && ((matrixWidth(a) == b && floatType(b)) ||
                                     (matrixWidth(b) == a && floatType(a))))
            e->type = std::min(a, b);
        else if (floatType(a) && floatType(b) && (a == 1 || b == 1) &&
                 (op.text == "+" || op.text == "-" || op.text == "*" || op.text == "/"))
            e->type = std::max(a, b);
        else if (a != b || !floatingType(a))
            bad(op, "unsupported operand types");
        e->operands.push_back(std::move(lhs));
        e->operands.push_back(std::move(rhs));
        return e;
    }
    std::unique_ptr<Expr> conditional() {
        auto condition = binary(1);
        if (!take("?")) return condition;
        Token token = tokens[pos - 1];
        if (condition->type != boolType)
            bad(token, "conditional operator requires a scalar boolean condition");
        auto yes = expression();
        require(":");
        auto no = conditional();
        if (yes->type != no->type)
            bad(token, "conditional branches require the same type");
        auto e = std::make_unique<Expr>();
        e->kind = Expr::Conditional;
        e->token = token;
        e->type = yes->type;
        e->operands.push_back(std::move(condition));
        e->operands.push_back(std::move(yes));
        e->operands.push_back(std::move(no));
        return e;
    }
    std::unique_ptr<Expr> expression() { return conditional(); }
    void structure() {
        Token name = identifier();
        if (p.types.count(name.text))
            bad(name, "duplicate type", MINE_MSL_INVALID);
        Structure s;
        s.name = name.text;
        require("{");
        while (!take("}")) {
            Field f;
            f.type = type();
            if (f.type >= 100)
                bad(tok(), "nested structs unsupported");
            if (!floatType(f.type) && matrixWidth(f.type) < 3 &&
                (!integerType(f.type) || booleanType(f.type) || ushortValueType(f.type)))
                bad(tok(), "struct fields require 32-bit integer, float, vector or matrix");
            f.token = identifier();
            f.name = f.token.text;
            f.attr = attribute(true);
            require(";");
            for (auto &old : s.fields)
                if (old.name == f.name)
                    bad(f.token, "duplicate field", MINE_MSL_INVALID);
            unsigned align = alignOf(f.type);
            s.align = std::max(s.align, align);
            f.offset = (s.size + align - 1) / align * align;
            s.size = f.offset + sizeOf(f.type);
            s.fields.push_back(f);
            if (s.fields.size() > 128)
                bad(name, "too many fields");
        }
        require(";");
        s.size = (s.size + s.align - 1) / s.align * s.align;
        if (s.fields.empty())
            bad(name, "empty struct unsupported");
        p.types[name.text] = 100 + int(p.structures.size());
        p.structures.push_back(s);
    }
    void block(std::vector<Stmt> &body, bool allowSingle = true) {
        auto saved = p.symbols;
        if (allowSingle && tok().text != "{") {
            body.push_back(statement());
        } else {
            require("{");
            while (!take("}")) body.push_back(statement());
        }
        p.symbols = std::move(saved);
    }
    bool declaresType() const {
        return namedType(tok().text == "const" ? tokens.at(pos+1).text : tok().text)!=0;
    }
    std::unique_ptr<Expr> conditionExpr(const Token &token) {
        auto value = expression();
        if (!booleanType(value->type) || vectorWidth(value->type) != 1)
            bad(token, "control-flow condition requires a scalar boolean");
        return value;
    }
    Stmt declaration() {
        Stmt st;
        st.token = tok();
        st.kind = Stmt::Declare;
        const bool readOnly = take("const");
        st.type = type();
        auto n = identifier();
        st.name = n.text;
        if (p.symbols.count(n.text))
            bad(n, "duplicate local", MINE_MSL_INVALID);
        const bool initialized = take("=");
        st.uninitialized = !initialized;
        if (!initialized && (readOnly || (st.type < 100 && !localValueType(st.type))))
            bad(n, "local declaration requires an initializer", MINE_MSL_INVALID);
        if (st.type >= 100 && initialized) {
            if (!take("{"))
                bad(tok(), "struct locals require a {} initializer");
            auto saved = p.symbols;
            while (!take("}")) {
                auto field = identifier();
                require("=");
                auto value = expression();
                auto index = fieldIndex(st.type, field);
                auto &member = p.structure(st.type).fields[index];
                convertScalar(value, member.type);
                if (value->type != member.type)
                    bad(field, "struct field initializer type mismatch");
                Stmt assignment;
                assignment.kind = Stmt::Assign;
                assignment.token = field;
                assignment.name = st.name;
                assignment.member = index;
                assignment.type = member.type;
                assignment.containerType = member.type;
                assignment.expression = std::move(value);
                st.body.push_back(std::move(assignment));
            }
            (void)saved;
        } else if (initialized) {
            st.expression = expression();
            convertScalar(st.expression,st.type);
            if (st.expression->type != st.type)
                bad(n, "initializer type mismatch");
        }
        p.symbols[n.text] = {readOnly ? Symbol::ReadOnlyLocal : Symbol::Local, st.type, 0};
        require(";");
        return st;
    }
    Stmt assignmentOrExpression(bool semicolon=true) {
        Stmt st;
        st.token = tok();
        st.kind = Stmt::Assign;
        /* Prefix ++/-- on a local, as used by for-loop steps. */
        bool prefix = tok().text=="++" || tok().text=="--";
        char prefixOp = prefix ? tok().text[0] : 0;
        if (prefix) consume();
        auto n = identifier();
        st.name = n.text;
        auto s = p.symbols.find(n.text);
        if (s == p.symbols.end())
            bad(n, "unknown value '" + n.text + "'");
        if (s->second.role != Symbol::Local && s->second.role != Symbol::GridPosition)
            bad(n, "assignment requires a local value");
        st.member = ~0u;
        st.type = s->second.type;
        if (st.type >= 100 && take(".")) {
            auto f = identifier();
            st.member = fieldIndex(s->second.type, f);
            st.type = p.structure(s->second.type).fields[st.member].type;
        }
        /* In-place increment/decrement of a local scalar or vector. */
        if (prefix || tok().text == "++" || tok().text == "--") {
            Token op = prefix ? st.token : consume();
            if (prefix) op.text = std::string(2,prefixOp);
            if (!scalarOrVectorNumeric(st.type) || st.type >= 100)
                bad(op, "increment/decrement requires a numeric local");
            auto one = std::make_unique<Expr>();
            one->kind = Expr::Literal;
            one->token = op;
            one->type = st.type;
            one->number = 1;
            one->integer = 1;
            auto target = std::make_unique<Expr>();
            target->kind = Expr::Variable;
            target->token = n;
            target->text = n.text;
            target->type = st.type;
            st.compound = op.text == "++" ? '+' : '-';
            st.containerType = st.type;
            st.expression = std::move(one);
            if(semicolon)require(";");
            return st;
        }
        if (st.type >= 100)
            bad(n, "whole struct assignment is unsupported");
        st.containerType = st.type;
        if (take(".")) {
            auto components = identifier();
            st.components = componentIndices(st.type, components, true);
            st.type = withWidth(st.type,int(st.components.size()));
            if (tok().text == ".")
                bad(tok(), "chained assignment swizzles are outside this slice");
        }
        if (tok().text == "+=" || tok().text == "-=" || tok().text == "*=" || tok().text == "/=") {
            auto op = consume();
            if (!scalarOrVectorNumeric(st.type))
                bad(op, "compound assignment requires numeric scalars or vectors");
            st.compound = op.text[0];
        } else {
            require("=");
        }
        st.expression = expression();
        const bool floatVector = floatType(st.type) && st.type > 1;
        const bool scale = floatVector && (st.compound == '*' || st.compound == '/');
        if (scale && vectorWidth(st.expression->type) == 1)
            convertScalar(st.expression, 1);
        convertScalar(st.expression,st.type);
        const int rhs = st.expression->type;
        if (rhs != st.type && !(scale && rhs == 1) &&
            !(floatVector && st.compound == '*' && matrixWidth(rhs) == st.type))
            bad(n, "assignment type mismatch");
        if(semicolon)require(";");
        return st;
    }
    Stmt statement() {
        Stmt st;
        st.token = tok();
        if (take("if")) {
            st.kind = Stmt::If;
            p.memoryLocals = true;
            require("(");
            st.expression = conditionExpr(st.token);
            require(")");
            block(st.thenBody);
            if (take("else"))
                block(st.elseBody);
            return st;
        }
        if (take("for")) {
            st.kind = Stmt::For;
            p.memoryLocals = true;
            require("(");
            if (declaresType())
                st.init = std::make_unique<Stmt>(declaration());
            else {
                auto saved = p.symbols;
                st.init = std::make_unique<Stmt>(assignmentOrExpression());
                p.symbols = saved;
            }
            if (!take(";")) {
                st.expression = conditionExpr(st.token);
                require(";");
            }
            if (!take(")")) {
                if (declaresType()) {
                    auto saved = p.symbols;
                    st.step = std::make_unique<Stmt>(declaration());
                    p.symbols = saved;
                } else st.step = std::make_unique<Stmt>(assignmentOrExpression(false));
                require(")");
            }
            block(st.body);
            return st;
        }
        if (take("while")) {
            st.kind = Stmt::While;
            p.memoryLocals = true;
            require("(");
            st.expression = conditionExpr(st.token);
            require(")");
            block(st.body);
            return st;
        }
        if (take("do")) {
            st.kind = Stmt::DoWhile;
            p.memoryLocals = true;
            block(st.body);
            require("while");
            require("(");
            st.expression = conditionExpr(st.token);
            require(")");
            require(";");
            return st;
        }
        if (take("break")) {
            st.kind = Stmt::Break;
            require(";");
            return st;
        }
        if (take("continue")) {
            st.kind = Stmt::Continue;
            require(";");
            return st;
        }
        if (take("discard_fragment")) {
            st.kind = Stmt::Discard;
            require("(");
            require(")");
            require(";");
            if (!helperResult && p.stage != MINE_MSL_FRAGMENT)
                bad(st.token, "discard_fragment is only valid in a fragment function");
            p.memoryLocals = true;
            return st;
        }
        if (take("switch")) {
            st.kind = Stmt::Switch;
            p.memoryLocals = true;
            require("(");
            auto selector = expression();
            if (!integerType(selector->type) || vectorWidth(selector->type) != 1)
                bad(st.token, "switch selector requires a scalar integer");
            require(")");
            require("{");
            std::set<int32_t> seen;
            bool hasDefault = false;
            while (!take("}")) {
                Stmt::Case section;
                section.token = tok();
                if (take("default")) {
                    if (hasDefault)
                        bad(section.token, "duplicate default label", MINE_MSL_INVALID);
                    hasDefault = true;
                    require(":");
                } else {
                    require("case");
                    auto value = expression();
                    if (!integerType(value->type) || value->kind != Expr::Literal)
                        bad(section.token, "case labels require integer literals");
                    if (!seen.insert(value->integer).second)
                        bad(section.token, "duplicate case label", MINE_MSL_INVALID);
                    section.value = std::move(value);
                    require(":");
                }
                while (tok().text != "case" && tok().text != "default" && tok().text != "}")
                    section.body.push_back(statement());
                st.cases.push_back(std::move(section));
            }
            st.expression = std::move(selector);
            return st;
        }
        if (take("return")) {
            st.kind = Stmt::Return;
            if (helperResult == voidResult || (!helperResult && p.stage == MINE_MSL_COMPUTE)) {
                require(";");
                return st;
            }
            if (tok().text == ";") bad(st.token, "return requires a value", MINE_MSL_INVALID);
            st.expression = expression();
            if (helperResult) {
                convertScalar(st.expression, helperResult);
                if (st.expression->type != helperResult)
                    bad(st.token, "Metal helper return type mismatch", MINE_MSL_INVALID);
            } else if (p.resultType < 100) {
                convertScalar(st.expression, p.resultType);
                if (st.expression->type != p.resultType)
                    bad(st.token, "fragment return type mismatch", MINE_MSL_INVALID);
            } else {
                if (st.expression->type != p.resultType || st.expression->kind != Expr::Variable)
                    bad(st.token, "return requires a local result struct");
                if (p.symbols.at(st.expression->text).role != Symbol::Local)
                    bad(st.token, "cannot return input directly");
            }
            require(";");
            return st;
        }
        if (declaresType())
            return declaration();
        if (hasHelper(tok().text) && tokens.at(pos+1).text == "(") {
            st.kind = Stmt::Expression;
            st.expression = expression();
            require(";");
            return st;
        }
        if (p.stage == MINE_MSL_COMPUTE && tokens.at(pos+1).text == ".") {
            const auto texture=p.symbols.find(tok().text);
            if (texture!=p.symbols.end() && computeTextureType(texture->second.type)) {
                st.kind=Stmt::Expression;
                st.expression=expression();
                if (st.expression->kind!=Expr::ImageWrite)
                    bad(st.token, "expected a texture write");
                require(";");
                return st;
            }
        }
        return assignmentOrExpression();
    }

  public:
    Parser(std::vector<Token> sourceTokens, bool fast) : tokens(std::move(sourceTokens)), fastMath(fast) {}
    Program function() {
        Token function = consume();
        const bool compute=function.text == "kernel";
        if (!compute && function.text != "vertex" && function.text != "fragment")
            bad(function, "expected a vertex, fragment, or kernel entry");
        const unsigned stage=p.stage=compute ? MINE_MSL_COMPUTE :
                                      function.text == "vertex" ? MINE_MSL_VERTEX : MINE_MSL_FRAGMENT;
        if (compute) {
            require("void");
        } else {
            p.resultType=type();
            if (p.resultType < 100 &&
                (stage != MINE_MSL_FRAGMENT || (!floatType(p.resultType) && !halfValueType(p.resultType))))
                bad(tok(), "graphics entry must return a stage structure or a fragment color");
        }
        auto name = identifier();
        p.entry = name.text;
        require("(");
        std::set<unsigned> bufferIndices, textureIndices, samplerIndices;
        std::vector<Token> implicitBuffers, implicitTextures, implicitSamplers;
        auto binding = [](const Token &parameter, const Attr &a, const char *expected,
                          std::set<unsigned> &used, std::vector<Token> &implicit) {
            if (a.name.empty()) {
                implicit.push_back(parameter);
                return 0u;
            }
            if (a.name != expected) bad(parameter, "resource requires a " + std::string(expected) + " binding");
            if (!used.insert(a.index).second)
                bad(parameter, "duplicate " + std::string(expected) + " binding", MINE_MSL_INVALID);
            return a.index;
        };
        unsigned inputs = 0;
        bool vertexIndex = false;
        if (!take(")")) {
            do {
                const bool leadingConst = take("const");
                const bool device = take("device");
                const bool readOnly = leadingConst || (device && take("const"));
                bool constant = take("constant");
                int t = type();
                if (constant)
                    require("&");
                if (device) require("*");
                auto n = identifier();
                auto a = attribute();
                if (p.symbols.count(n.text))
                    bad(n, "duplicate argument", MINE_MSL_INVALID);
                p.arguments.push_back(n.text);
                if (device) {
                    if (compute || constant || !readOnly || (!floatType(t) && !integerType(t)) || booleanType(t))
                        bad(n, "device argument requires a read-only graphics buffer of 32-bit elements");
                    p.symbols[n.text] = {Symbol::DeviceBuffer, t, binding(n, a, "buffer", bufferIndices, implicitBuffers)};
                } else if (readOnly) {
                    bad(n, "const entry arguments require device storage");
                } else if (compute) {
                    if (!constant && computeTextureType(t)) {
                        p.symbols[n.text]={Symbol::Texture,t,
                            binding(n,a,"texture",textureIndices,implicitTextures)};
                    } else if (!constant && unsignedIntegerType(t) && vectorWidth(t)<=3 &&
                               a.name=="thread_position_in_grid" && !inputs++) {
                        p.symbols[n.text]={Symbol::GridPosition,t,0};
                    } else {
                        bad(n,"compute entry requires a 2D read/write texture or one unsigned grid-position argument");
                    }
                } else if (opaqueResourceType(t)) {
                    if (constant || stage != MINE_MSL_FRAGMENT)
                        bad(n, "sampled textures and samplers are fragment arguments");
                    if (t == samplerType) {
                        p.symbols[n.text] = {Symbol::Sampler, t, binding(n, a, "sampler", samplerIndices, implicitSamplers)};
                    } else {
                        p.symbols[n.text] = {Symbol::Texture, t, binding(n, a, "texture", textureIndices, implicitTextures)};
                    }
                } else if (constant) {
                    if (t>=100) {
                        for (auto &f : p.structure(t).fields)
                            if (!f.attr.name.empty() || f.attr.flat || !f.attr.condition.empty())
                                bad(f.token, "buffer field cannot have stage attribute");
                    } else if (!floatType(t) && matrixWidth(t) < 3 && !integerType(t)) {
                        bad(n,"unsupported constant buffer type");
                    }
                    p.symbols[n.text] = {Symbol::Buffer, t, binding(n, a, "buffer", bufferIndices, implicitBuffers)};
                } else if (a.name == "vertex_id") {
                    if (stage != MINE_MSL_VERTEX || vertexIndex || t != uintScalarType)
                        bad(n, "vertex_id requires one unsigned scalar vertex argument");
                    vertexIndex = true;
                    p.symbols[n.text] = {Symbol::VertexIndex, t, 0};
                } else {
                    if (a.name != "stage_in" || t<100 || inputs++)
                        bad(n, "one structured stage_in argument supported");
                    p.symbols[n.text] = {Symbol::Input, t, 0};
                }
                auto &symbol = p.symbols.at(n.text);
                if (!a.condition.empty() && symbol.role != Symbol::Buffer &&
                    symbol.role != Symbol::Texture && symbol.role != Symbol::Sampler &&
                    symbol.role != Symbol::DeviceBuffer)
                    bad(n, "conditional attribute requires a shader resource binding");
                symbol.condition = std::move(a.condition);
            } while (take(","));
            require(")");
        }
        auto assignImplicit = [&](const std::vector<Token> &parameters, const std::set<unsigned> &used,
                                  unsigned last=31) {
            unsigned next = 0;
            for (const auto &parameter : parameters) {
                while (used.contains(next)) ++next;
                if (next > last) bad(parameter, "no resource binding available");
                p.symbols.at(parameter.text).binding = next++;
            }
        };
        assignImplicit(implicitBuffers, bufferIndices);
        assignImplicit(implicitTextures, textureIndices, compute ? 127 : 31);
        assignImplicit(implicitSamplers, samplerIndices);
        auto validateFields = [&](int t, bool output) {
            auto &fields=p.structures.at(size_t(t-100)).fields;
            bool varyings=output?stage==MINE_MSL_VERTEX:stage==MINE_MSL_FRAGMENT;
            std::set<unsigned> locations;
            std::set<std::string> semantics;
            if (varyings)
                for (auto &field:fields)
                    if (field.attr.fixedLocation && !locations.insert(field.attr.index).second)
                        bad(field.token,"duplicate stage location",MINE_MSL_INVALID);
            bool position = false, depth = false;
            for (auto &f : fields) {
                auto &a = f.attr;
                if (!a.condition.empty() && (!varyings || (!a.name.empty() && a.name != "user")))
                    bad(f.token, "conditional attribute requires a user-defined stage varying");
                if (a.flat && (!varyings || (!a.name.empty() && a.name != "user")))
                    bad(f.token, "flat requires a user-defined stage varying", MINE_MSL_INVALID);
                if ((output == (stage == MINE_MSL_VERTEX)) && a.name == "position") {
                    if (position || f.type != 4)
                        bad(f.token, "position must be unique float4");
                    position = true;
                } else if (a.name=="depth") {
                    if (!output || stage!=MINE_MSL_FRAGMENT || depth || f.type!=MINE_MSL_F32)
                        bad(f.token,"depth must be a single float fragment output",MINE_MSL_INVALID);
                    depth=true;
                } else {
                    if (!floatType(f.type))
                        bad(f.token, "unsupported stage field semantic/type");
                    if (varyings) {
                        if (a.name.empty()) { a.name="user"; a.semantic=f.name; }
                        if (a.name!="user" || !semantics.insert(a.semantic).second)
                            bad(f.token,"unsupported or duplicate varying semantic");
                        if (!a.fixedLocation) {
                            a.index=0;
                            while (locations.contains(a.index)) ++a.index;
                            if (a.index>=32) bad(f.token,"too many varying locations");
                            locations.insert(a.index);
                        }
                    } else {
                        if (a.name!=(output?"color":"attribute"))
                            bad(f.token,"unsupported stage field semantic");
                        if (!locations.insert(a.index).second)
                            bad(f.token,"duplicate stage location",MINE_MSL_INVALID);
                    }
                }
            }
            if (output && stage == MINE_MSL_VERTEX && !position)
                bad(name, "vertex has no position output");
        };
        if (!compute) {
            if (p.resultType >= 100) validateFields(p.resultType, true);
            for (auto &s : p.symbols)
                if (s.second.role == Symbol::Input)
                    validateFields(s.second.type, false);
        }
        require("{");
        bool returned = false;
        while (!take("}")) {
            if (returned)
                bad(tok(), "statements after return unsupported");
            auto st = statement();
            if (st.kind == Stmt::Return)
                returned = true;
            p.statements.push_back(std::move(st));
        }
        if (!returned && !compute)
            bad(name, "missing return", MINE_MSL_INVALID);
        return std::move(p);
    }
    std::vector<Program> parse() {
        std::vector<Program> entries;
        std::set<std::string> names;
        while (tok().text != "<end>") {
            if (take("using")) {
                require("namespace");
                require("metal");
                require(";");
                continue;
            }
            if (take("constant")) {
                globalConstant();
                continue;
            }
            if (take("struct")) {
                structure();
                continue;
            }
            if (take("template")) {
                parseTemplate();
                continue;
            }
            if (tok().text == "void" || declaresType() || tok().text == "static" || tok().text == "inline" ||
                tok().text == "__attribute__") {
                parseHelper();
                continue;
            }
            p.fastMathEnabled = fastMath;
            auto f = function();
            if (!names.insert(f.entry).second)
                bad(tok(), "duplicate/overloaded entry unsupported", MINE_MSL_INVALID);
            // Each entry retains the declarations visible at its definition.
            // Reset local state while keeping those types for the next declaration.
            p = Program{};
            p.structures = f.structures;
            p.types = f.types;
            p.constants = f.constants;
            for (const auto &[name, constant] : p.constants)
                p.symbols[name] = {Symbol::Constant, constant.type, 0};
            entries.push_back(std::move(f));
        }
        if (entries.empty())
            bad(tok(), "no entry functions", MINE_MSL_INVALID);
        return entries;
    }
  private:
    void globalConstant() {
        const int valueType = type();
        auto name = identifier();
        if (valueType != 1 && valueType != boolType && valueType != intType && valueType != uintScalarType)
            bad(name, "global constants require a supported scalar type");
        if (p.symbols.contains(name.text))
            bad(name, "duplicate global constant", MINE_MSL_INVALID);
        const auto attr = attribute();
        if (!attr.condition.empty())
            bad(name, "function constant declaration requires a numeric index", MINE_MSL_INVALID);
        GlobalConstant value{valueType, {}, {}};
        if (attr.name == "function_constant") {
            if (std::any_of(p.constants.begin(), p.constants.end(), [&](const auto &entry) {
                return entry.second.index && *entry.second.index == attr.index;
            }))
                bad(name, "duplicate function constant index", MINE_MSL_INVALID);
            value.index = attr.index;
        } else {
            if (!attr.name.empty()) bad(name, "unsupported global constant attribute");
            require("=");
            auto initializer = expression();
            convertScalar(initializer, valueType);
            if (initializer->type != valueType) bad(name, "global constant initializer type mismatch");
            value.initializer = std::move(initializer);
        }
        require(";");
        p.symbols.emplace(name.text, Symbol{Symbol::Constant, valueType, 0});
        p.constants.emplace(std::move(name.text), std::move(value));
    }
    std::shared_ptr<Helper> helperSignature() {
        auto helper = std::make_shared<Helper>();
        while (tok().text == "static" || tok().text == "inline") {
            if (consume().text == "inline") helper->inlineHint = true;
        }
        if(take("__attribute__")) {
            require("(");require("(");require("always_inline");require(")");require(")");
            helper->inlineHint = true;
        }
        helper->result = take("void") ? voidResult : type();
        helper->name = identifier();
        if (helper->result > voidResult && !localValueType(helper->result))
            bad(helper->name, "unsupported Metal helper return type");
        std::set<std::string> parameters;
        require("(");
        if(!take(")")) {
            do {
                bool readOnly = take("const");
                const bool constantStorage = take("constant");
                const bool threadStorage = !constantStorage && take("thread");
                if (!readOnly) readOnly = take("const");
                const int parameterType = type();
                const bool reference = take("&");
                if (reference && !threadStorage && !constantStorage)
                    bad(tok(), "a helper reference requires an address space");
                if (constantStorage && !reference) bad(tok(), "constant helper parameter requires a reference");
                auto parameter = identifier();
                const bool resource = opaqueResourceType(parameterType);
                if ((parameterType > voidResult && !localValueType(parameterType) && !resource) || (resource && reference) ||
                    helper->arguments.size() >= 16 || !parameters.insert(parameter.text).second)
                    bad(parameter, "unsupported or duplicate Metal helper parameter");
                // Shader resources are passed as immutable opaque SPIR-V values.
                const bool immutable = readOnly || resource || constantStorage;
                helper->arguments.push_back({std::move(parameter.text), parameterType, immutable, reference, constantStorage});
                if (reference && !immutable) helper->writableReferences = true;
            } while(take(","));
            require(")");
        }
        return helper;
    }
    void parseTemplate() {
        TemplateHelper definition{};
        require("<");
        do {
            if (!(take("typename") || take("class"))) bad(tok(), "expected a template type parameter");
            auto t = identifier();
            const int placeholder = -2 - int(definition.parameters.size());
            if (!typeParameters.emplace(t.text, placeholder).second)
                bad(t, "duplicate template type parameter", MINE_MSL_INVALID);
            definition.parameters.push_back(t.text);
        } while (take(","));
        require(">");
        definition.signature = helperSignature();
        typeParameters.clear();
        definition.body = pos;
        require("{");
        unsigned braces = 1;
        while (braces) {
            if (tok().text == "<end>") bad(tok(), "unterminated template body", MINE_MSL_INVALID);
            if (take("{")) ++braces;
            else if (take("}")) --braces;
            else consume();
        }
        templates[definition.signature->name.text].push_back(std::move(definition));
    }
    void parseHelper() {
        auto helper = helperSignature();
        auto &overloads = helpers[helper->name.text];
        for (const auto &other : overloads) {
            if (std::equal(helper->arguments.begin(), helper->arguments.end(), other->arguments.begin(),
                           other->arguments.end(), [](const auto &a, const auto &b) { return a.type == b.type; }))
                bad(helper->name, "duplicate Metal helper signature", MINE_MSL_INVALID);
        }
        parseHelperBody(*helper);
        overloads.push_back(std::move(helper));
    }
    void parseHelperBody(Helper &helper) {
        auto outerSymbols = std::move(p.symbols);
        p.symbols.clear();
        for (const auto &[name, constant] : p.constants) p.symbols.emplace(name, Symbol{Symbol::Constant, constant.type});
        for (const auto &parameter : helper.arguments)
            p.symbols[parameter.name] = {parameter.readOnly ? Symbol::ReadOnlyLocal : Symbol::Local,
                                         parameter.type, 0, parameter.constantReference};
        const bool previousMemoryLocals = p.memoryLocals;
        const int previousResult = helperResult;
        p.memoryLocals = helper.writableReferences;
        helperResult = helper.result;
        block(helper.body, false);
        helperResult = previousResult;
        helper.memoryLocals = p.memoryLocals;
        p.memoryLocals = previousMemoryLocals;
        p.symbols = std::move(outerSymbols);
    }
};
struct Words {
    std::vector<uint32_t> imports, types, debug, annotations, entries, body;
    uint32_t bound = 1;
    uint32_t id() {
        return bound++;
    }
    static void op(std::vector<uint32_t> &v, spv::Op code, const std::vector<uint32_t> &a) {
        v.push_back(uint32_t((a.size() + 1) << 16) | uint32_t(code));
        v.insert(v.end(), a.begin(), a.end());
    }
    static void op(std::vector<uint32_t> &v, spv::Op code, std::initializer_list<uint32_t> a) {
        op(v, code, std::vector<uint32_t>(a));
    }
    static void string(std::vector<uint32_t> &a, const std::string &s) {
        size_t start = a.size();
        a.resize(start + (s.size() + 4) / 4);
        memcpy(a.data() + start, s.c_str(), s.size() + 1);
    }
};
struct Emitted {
    std::vector<uint32_t> words;
    std::vector<mine_msl_resource> resources;
    std::vector<mine_shader_input_attribute> attributes;
    std::vector<mine_msl_varying> varyings;
    std::vector<mine_shader_argument> arguments;
    std::vector<std::vector<mine_shader_member>> argumentMembers;
    std::vector<mine_air_resource> computeResources;
    uint32_t computeRequirements=0;
};
class Emitter {
    const Program &p;
    const FunctionConstants &bindings;
    Words w;
    std::map<int, uint32_t> types;
    std::map<std::pair<uint32_t, uint32_t>, uint32_t> pointers;
    std::map<uint32_t, uint32_t> floats, indices;
    std::map<int32_t, uint32_t> integers;
    std::map<int, uint32_t> nulls;
    uint32_t booleans[2]{};
    using ReferenceShape = std::pair<int, unsigned>; // Root type and optional struct member.
    struct Reference {
        uint32_t root = 0;
        ReferenceShape shape{0, ~0u};
    };
    struct LocalValue {
        int type;
        std::vector<uint32_t> slots;
        /* Memory locals carry one Function-storage variable, enabling stores,
         * loops, switch and discard without ambiguous SSA rewriting. */
        uint32_t variable = 0;
        Reference reference{};
    };
    std::map<std::string, std::vector<uint32_t>> stageInputs;
    std::map<std::string, LocalValue> locals;
    std::map<std::string, uint32_t> buffers, resourceVariables;
    std::map<std::string, uint32_t> deviceBuffers;
    uint32_t deviceOffsets = 0, vertexIndexInput = 0;
    std::map<std::string, SamplerOptions> constexprSamplers;
    std::vector<uint32_t> outputs, interfaces;
    uint32_t defaultPointSize=0;
    uint32_t currentLabel = 0;
    bool usesImageQuery=false;
    bool writesStorageImage=false;
    const Helper *currentHelper = nullptr;
    using ReferenceShapes = std::vector<ReferenceShape>;
    struct HelperInstance {
        const Helper *helper;
        ReferenceShapes shapes;
        uint32_t function;
    };
    std::map<const Helper *, std::map<ReferenceShapes, uint32_t>> helperFunctions;
    std::vector<HelperInstance> referencedHelpers;
    std::map<std::vector<uint32_t>, uint32_t> functionTypes;
    /* Sampled-image types are unique per image type. */
    std::map<uint32_t,uint32_t> sampledImageTypes;
    std::vector<mine_msl_resource> resources;
    std::vector<mine_msl_varying> varyings;
    std::set<unsigned> usedInputs;
    std::set<std::string> usedResources;
    uint32_t type(int t) {
        // Coordinates preserve Metal's ushort narrowing while SPIR-V image
        // coordinates and GlobalInvocationId use unsigned 32-bit components.
        if (ushortValueType(t)) return type(withWidth(uintScalarType,vectorWidth(t)));
        if (t==floatReadTextureType || t==halfReadTextureType) return type(texture2DType);
        if (t==halfWriteTextureType) return type(floatWriteTextureType);
        if (types.count(t))
            return types[t];
        uint32_t id = w.id();
        types[t] = id;
        if (t == voidResult)
            Words::op(w.types, spv::Op::OpTypeVoid, {id});
        else if (t == 1)
            Words::op(w.types, spv::Op::OpTypeFloat, {id, 32});
        else if (t >= 2 && t <= 4) {
            auto f = type(1);
            Words::op(w.types, spv::Op::OpTypeVector, {id, f, uint32_t(t)});
        } else if (t==halfType) {
            Words::op(w.types,spv::Op::OpTypeFloat,{id,16});
        } else if (halfValueType(t)) {
            const auto scalar=type(halfType);
            Words::op(w.types,spv::Op::OpTypeVector,{id,scalar,uint32_t(vectorWidth(t))});
        } else if (t == boolType)
            Words::op(w.types, spv::Op::OpTypeBool, {id});
        else if (t==intType)
            Words::op(w.types,spv::Op::OpTypeInt,{id,32,1});
        else if (t==uintScalarType)
            Words::op(w.types,spv::Op::OpTypeInt,{id,32,0});
        else if (booleanType(t)) {
            auto scalar=type(boolType);
            Words::op(w.types, spv::Op::OpTypeVector, {id, scalar, uint32_t(t-boolType+1)});
        } else if (intVectorType(t)) {
            auto scalar=type(intType);
            Words::op(w.types,spv::Op::OpTypeVector,{id,scalar,uint32_t(t-int2Type+2)});
        } else if (uintVectorType(t)) {
            auto scalar=type(uintScalarType);
            Words::op(w.types,spv::Op::OpTypeVector,{id,scalar,uint32_t(t-uintScalarType+1)});
        } else if (t == samplerType) {
            Words::op(w.types, spv::Op::OpTypeSampler, {id});
        } else if (sampledTextureType(t) || writableImageType(t)) {
            const auto dim = t == texture3DType ? spv::Dim::Dim3D :
                             t == textureCubeType ? spv::Dim::Cube : spv::Dim::Dim2D;
            Words::op(w.types, spv::Op::OpTypeImage,
                      {id, type(1), uint32_t(dim), 0, t == texture2DArrayType ? 1u : 0u, 0,
                       writableImageType(t) ? 2u : 1u,
                       uint32_t(spv::ImageFormat::Unknown)});
        } else if (const int columns = matrixWidth(t)) {
            auto columnType = type(columns);
            Words::op(w.types, spv::Op::OpTypeMatrix, {id, columnType, unsigned(columns)});
        } else if (t >= 100) {
            const auto &structure=p.structure(t);
            std::vector<uint32_t> members{id};
            for(const auto &field:structure.fields)members.push_back(type(field.type));
            Words::op(w.types,spv::Op::OpTypeStruct,members);
        } else
            throw Error(MINE_MSL_INTERNAL, "invalid emitter type " + std::to_string(t));
        return id;
    }
    uint32_t ptr(uint32_t storage, uint32_t t) {
        auto key = std::make_pair(storage, t);
        if (pointers.count(key))
            return pointers[key];
        uint32_t id = w.id();
        Words::op(w.types, spv::Op::OpTypePointer, {id, storage, t});
        return pointers[key] = id;
    }
    void decorate(uint32_t id, spv::Decoration d, uint32_t value) {
        Words::op(w.annotations, spv::Op::OpDecorate, {id, uint32_t(d), value});
    }
    uint32_t constant(float f) {
        auto bits = std::bit_cast<uint32_t>(f);
        if (floats.count(bits))
            return floats[bits];
        uint32_t id = w.id(), t = type(1);
        Words::op(w.types, spv::Op::OpConstant, {t, id, bits});
        return floats[bits] = id;
    }
    uint32_t unsignedConstant(uint32_t i) {
        auto found = indices.find(i);
        if (found != indices.end()) return found->second;
        uint32_t id = w.id();
        Words::op(w.types, spv::Op::OpConstant, {type(uintScalarType), id, i});
        return indices[i] = id;
    }
    uint32_t index(unsigned i) {
        if (i >= 4096) throw Error(MINE_MSL_UNSUPPORTED, "indexable slot beyond the admitted bound");
        return unsignedConstant(i);
    }
    uint32_t signedConstant(int32_t value) {
        if (integers.count(value)) return integers[value];
        uint32_t id=w.id();
        Words::op(w.types,spv::Op::OpConstant,{type(intType),id,std::bit_cast<uint32_t>(value)});
        return integers[value]=id;
    }
    uint32_t zero(int t) {
        if (nulls.count(t))
            return nulls[t];
        auto ty = type(t);
        uint32_t id = w.id();
        Words::op(w.types, spv::Op::OpConstantNull, {ty, id});
        return nulls[t] = id;
    }
    uint32_t glsl = 0;
    uint32_t extended(int type, unsigned operation, const std::vector<uint32_t> &values) {
        if (!glsl) {
            glsl = w.id();
            std::vector<uint32_t> words{glsl};
            Words::string(words, "GLSL.std.450");
            Words::op(w.imports, spv::Op::OpExtInstImport, words);
        }
        std::vector<uint32_t> args{glsl,operation};
        args.insert(args.end(),values.begin(),values.end());
        return valueOp(spv::Op::OpExtInst,type,args);
    }
    uint32_t valueOp(spv::Op op, int t, std::vector<uint32_t> a) {
        uint32_t ty = type(t), id = w.id();
        a.insert(a.begin(), {ty, id});
        Words::op(w.body, op, a);
        if(!p.fastMathEnabled)switch(op){
            case spv::Op::OpFAdd:case spv::Op::OpFSub:case spv::Op::OpFMul:case spv::Op::OpFDiv:
            case spv::Op::OpVectorTimesScalar:case spv::Op::OpMatrixTimesVector:
            case spv::Op::OpVectorTimesMatrix:case spv::Op::OpDot:
                Words::op(w.annotations,spv::Op::OpDecorate,{id,uint32_t(spv::Decoration::NoContraction)});break;
            default:break;
        }
        return id;
    }
    uint32_t load(int t, uint32_t pointer) {
        return valueOp(spv::Op::OpLoad, t, {pointer});
    }
    uint32_t swizzle(int resultType, uint32_t source, const std::vector<unsigned> &components) {
        if (components.size() == 1)
            return valueOp(spv::Op::OpCompositeExtract, resultType, {source, components[0]});
        std::vector<uint32_t> arguments{source, source};
        arguments.insert(arguments.end(), components.begin(), components.end());
        return valueOp(spv::Op::OpVectorShuffle, resultType, arguments);
    }
    uint32_t uniform(const std::string &name,int valueType,unsigned member) {
        usedResources.insert(name);
        uint32_t pointer=w.id();
        Words::op(w.body,spv::Op::OpAccessChain,
            {ptr(uint32_t(spv::StorageClass::Uniform),type(valueType)),pointer,buffers.at(name),index(member)});
        return load(valueType,pointer);
    }
    /* Load a whole struct member chain through a Function-storage local. */
    uint32_t localMember(const std::string &name,unsigned member,int memberType) {
        auto &value=locals.at(name);
        uint32_t pointer=w.id();
        Words::op(w.body,spv::Op::OpAccessChain,
            {ptr(uint32_t(spv::StorageClass::Function),type(memberType)),pointer,value.variable,index(member)});
        return load(memberType,pointer);
    }
    uint32_t interp(uint32_t value,int fromWidth,int toWidth,uint32_t element) {
        if (fromWidth==toWidth) return value;
        std::vector<uint32_t> parts(toWidth,element);
        return valueOp(spv::Op::OpCompositeConstruct,toWidth,parts);
    }
    uint32_t splatBool(uint32_t value,int width) {
        if (width==1) return value;
        std::vector<uint32_t> parts(unsigned(width),value);
        return valueOp(spv::Op::OpCompositeConstruct,boolType+width-1,parts);
    }
    uint32_t multiply(int result, int leftType, int rightType, uint32_t left, uint32_t right) {
        if (matrixWidth(leftType))
            return valueOp(spv::Op::OpMatrixTimesVector, result, {left, right});
        if (matrixWidth(rightType))
            return valueOp(spv::Op::OpVectorTimesMatrix, result, {left, right});
        if (vectorWidth(leftType)==1 && vectorWidth(rightType)>1)
            return valueOp(spv::Op::OpVectorTimesScalar, result, {right, left});
        if (vectorWidth(rightType)==1 && vectorWidth(leftType)>1)
            return valueOp(spv::Op::OpVectorTimesScalar, result, {left, right});
        return valueOp(spv::Op::OpFMul, result, {left, right});
    }
    uint32_t booleanConstant(bool value) {
        uint32_t &id = booleans[value];
        if (!id) {
            id = w.id();
            Words::op(w.types, value ? spv::Op::OpConstantTrue : spv::Op::OpConstantFalse,
                      {type(boolType), id});
        }
        return id;
    }
    std::optional<bool> booleanValue(const Expr &e) const {
        if (e.type != boolType) return {};
        if (e.kind == Expr::Literal) return e.integer != 0;
        if (e.kind == Expr::FunctionConstantDefined) return bindings.contains(e.text);
        if (e.kind == Expr::Variable) {
            auto value = p.constants.find(e.text);
            if (value == p.constants.end()) return {};
            if (value->second.initializer) return booleanValue(*value->second.initializer);
            auto supplied = bindings.find(e.text);
            if (supplied != bindings.end()) return supplied->second != 0;
        }
        if (e.kind == Expr::Negate) {
            if (auto operand = booleanValue(*e.operands[0])) return !*operand;
        }
        if (e.kind == Expr::Conditional) {
            if (auto condition = booleanValue(*e.operands[0]))
                return booleanValue(*e.operands[*condition ? 1 : 2]);
        }
        if (e.kind == Expr::Binary && (e.text == "&&" || e.text == "||")) {
            if (auto left = booleanValue(*e.operands[0])) {
                if (*left == (e.text == "||")) return *left;
                return booleanValue(*e.operands[1]);
            }
        }
        return {};
    }
    uint32_t globalValue(const Expr &e, const GlobalConstant &definition) {
        if (definition.initializer) return expr(*definition.initializer);
        auto supplied = bindings.find(e.text);
        if (supplied == bindings.end()) bad(e.token, "missing function constant '" + e.text + "'", MINE_MSL_INVALID);
        const uint32_t value = supplied->second;
        if (e.type == boolType) return booleanConstant(value != 0);
        if (e.type == 1) return constant(std::bit_cast<float>(value));
        if (e.type == intType) return signedConstant(std::bit_cast<int32_t>(value));
        return unsignedConstant(value);
    }
    bool interfaceEnabled(const std::string &condition) const {
        if (condition.empty()) return true;
        const auto supplied = bindings.find(condition);
        if (supplied == bindings.end())
            throw Error(MINE_MSL_INVALID, "missing function constant '" + condition + "'");
        return supplied->second != 0;
    }
    uint32_t convertValue(uint32_t source,int from,int to) {
        if (from==to) return source;
        if (vectorWidth(from)!=vectorWidth(to))
            throw Error(MINE_MSL_INTERNAL, "invalid numeric conversion width");
        if (from == boolType) {
            const uint32_t one = convertValue(signedConstant(1), intType, to);
            return valueOp(spv::Op::OpSelect, to, {source, one, zero(to)});
        }
        if (to == boolType)
            return valueOp(floatingType(from) ? spv::Op::OpFUnordNotEqual : spv::Op::OpINotEqual,
                           boolType, {source, zero(from)});
        if (type(from)!=type(to)) {
            using Op=spv::Op;
            const bool fromFloat=floatingType(from), toFloat=floatingType(to);
            Op operation=Op::OpBitcast;
            if (fromFloat && toFloat) operation=Op::OpFConvert;
            else if (fromFloat) operation=unsignedIntegerType(to) ? Op::OpConvertFToU : Op::OpConvertFToS;
            else if (toFloat) operation=unsignedIntegerType(from) ? Op::OpConvertUToF : Op::OpConvertSToF;
            source=valueOp(operation,to,{source});
        }
        return narrowUshort(source,to);
    }
    uint32_t narrowUshort(uint32_t value,int valueType) {
        if (!ushortValueType(valueType)) return value;
        const auto mask=unsignedConstant(UINT16_MAX);
        uint32_t maskValue=mask;
        if (const auto width=vectorWidth(valueType); width>1)
            maskValue=valueOp(spv::Op::OpCompositeConstruct,valueType,std::vector<uint32_t>(width,mask));
        return valueOp(spv::Op::OpBitwiseAnd,valueType,{value,maskValue});
    }
    // Vulkan's logical addressing permits Function memory objects as call
    // operands. Pass the root object and select a struct field in the callee,
    // preserving aliases without requiring the variable-pointers feature.
    Reference referenceArgument(const Expr &argument, bool readOnly) {
        const bool member = argument.kind == Expr::Member;
        const Expr &base = member ? *argument.operands[0] : argument;
        if (base.kind == Expr::Variable) {
            auto it = locals.find(base.text);
            if (it != locals.end() && it->second.variable) {
                const LocalValue &local = it->second;
                if (local.reference.root) return local.reference;
                return {local.variable, {local.type, member ? argument.member : ~0u}};
            }
        }
        if (!readOnly) bad(argument.token, "writable thread reference requires a local lvalue");
        uint32_t value = expr(argument);
        uint32_t temporary = functionVariable(argument.type);
        Words::op(w.body, spv::Op::OpStore, {temporary, value});
        return {temporary, {argument.type, ~0u}};
    }
    static bool mayHaveSideEffects(const Expr &value) {
        if (value.kind == Expr::HelperCall || value.kind == Expr::ImageWrite) return true;
        return std::any_of(value.operands.begin(), value.operands.end(),
                           [](const auto &operand) { return mayHaveSideEffects(*operand); });
    }
    uint32_t conditionalValue(uint32_t condition, int resultType, const Expr *yes, const Expr *no) {
        const auto trueLabel = w.id(), falseLabel = w.id(), merge = w.id();
        Words::op(w.body, spv::Op::OpSelectionMerge, {merge, 0});
        Words::op(w.body, spv::Op::OpBranchConditional, {condition, trueLabel, falseLabel});
        Words::op(w.body, spv::Op::OpLabel, {trueLabel});
        currentLabel = trueLabel;
        uint32_t trueValue = yes ? expr(*yes) : booleanConstant(true);
        uint32_t trueEnd = currentLabel;
        Words::op(w.body, spv::Op::OpBranch, {merge});
        Words::op(w.body, spv::Op::OpLabel, {falseLabel});
        currentLabel = falseLabel;
        uint32_t falseValue = no ? expr(*no) : booleanConstant(false);
        uint32_t falseEnd = currentLabel;
        Words::op(w.body, spv::Op::OpBranch, {merge});
        Words::op(w.body, spv::Op::OpLabel, {merge});
        currentLabel = merge;
        return valueOp(spv::Op::OpPhi, resultType, {trueValue, trueEnd, falseValue, falseEnd});
    }
    uint32_t expr(const Expr &e) {
        if (auto value = booleanValue(e)) return booleanConstant(*value);
        if (e.kind == Expr::Literal) {
            const auto width=vectorWidth(e.type);
            const auto scalarType=withWidth(e.type,1);
            uint32_t value;
            if (floatingType(scalarType)) value=convertValue(constant(e.number),1,scalarType);
            else if (unsignedIntegerType(scalarType)) value=unsignedConstant(uint32_t(e.integer));
            else value=signedConstant(e.integer);
            if (width==1) return value;
            return valueOp(spv::Op::OpCompositeConstruct,e.type,std::vector<uint32_t>(width,value));
        }
        if (e.kind == Expr::Variable) {
            if (auto definition = p.constants.find(e.text); definition != p.constants.end())
                return globalValue(e, definition->second);
            if (auto symbol = p.symbols.find(e.text); symbol != p.symbols.end() &&
                !interfaceEnabled(symbol->second.condition))
                bad(e.token, "resource is disabled by a function constant", MINE_MSL_INVALID);
            if (auto symbol = p.symbols.find(e.text); symbol != p.symbols.end() &&
                symbol->second.role == Symbol::VertexIndex)
                return load(e.type, vertexIndexInput);
            auto i = locals.find(e.text);
            if(e.type<100) {
                if(i!=locals.end())
                    return i->second.variable ? load(e.type,i->second.variable) : i->second.slots[0];
                if(buffers.contains(e.text))return uniform(e.text,e.type,0);
                if (auto resource = resourceVariables.find(e.text); resource != resourceVariables.end()) {
                    usedResources.insert(e.text);
                    return load(e.type, resource->second);
                }
            }
            bad(e.token,"whole struct expression unsupported");
        }
        if (e.kind == Expr::Member) {
            const Expr &base = *e.operands[0];
            if (base.kind != Expr::Variable)
                bad(e.token, "nested struct member unsupported");
            auto local = locals.find(base.text);
            if (local != locals.end()) {
                if (local->second.variable)
                    return localMember(base.text,e.member,e.type);
                return local->second.slots.at(e.member);
            }
            const auto &sym = p.symbols.at(base.text);
            if (sym.role == Symbol::Input) {
                const auto id = stageInputs.at(base.text).at(e.member);
                if (!id) bad(e.token, "varying is disabled by a function constant", MINE_MSL_INVALID);
                usedInputs.insert(p.structure(sym.type).fields.at(e.member).attr.index);
                return load(e.type, id);
            }
            if (!interfaceEnabled(sym.condition))
                bad(e.token, "resource is disabled by a function constant", MINE_MSL_INVALID);
            return uniform(base.text,e.type,e.member);
        }
        if (e.kind == Expr::DeviceElement) {
            if (!deviceBuffers.contains(e.text))
                bad(e.token, "device buffer is disabled by a function constant", MINE_MSL_INVALID);
            return readDeviceElement(e);
        }
        if (e.kind == Expr::Subscript) {
            uint32_t container=expr(*e.operands[0]);
            int width=vectorWidth(e.operands[0]->type);
            uint32_t indexValue;
            if (e.operands[1]->kind==Expr::Literal) {
                indexValue=e.operands[1]->type==uintScalarType?index(uint32_t(e.operands[1]->integer)):
                    signedConstant(e.operands[1]->integer);
                auto constantIndex=uint32_t(e.operands[1]->integer);
                if (constantIndex>=uint32_t(width)) bad(e.token,"vector subscript out of range");
            } else {
                indexValue=expr(*e.operands[1]);
                if (indexValue==0) bad(e.token,"invalid dynamic vector index");
            }
            return valueOp(spv::Op::OpVectorExtractDynamic,e.type,{container,indexValue});
        }
        if (e.kind == Expr::MatrixColumn)
            return valueOp(spv::Op::OpCompositeExtract, e.type, {expr(*e.operands[0]), e.member});
        if (e.kind == Expr::Swizzle)
            return swizzle(e.type,expr(*e.operands[0]),e.components);
        if (e.kind==Expr::Convert) {
            const auto &source=*e.operands[0];
            if (source.kind==Expr::Literal && integerType(source.type) && vectorWidth(source.type)==1) {
                if(e.type==1)
                    return constant(unsignedIntegerType(source.type) ? float(uint32_t(source.integer)) :
                                                                      float(source.integer));
                if(e.type==uintScalarType) return unsignedConstant(uint32_t(source.integer));
                if(e.type==intType) return signedConstant(source.integer);
            }
            return convertValue(expr(source),source.type,e.type);
        }
        if (e.kind == Expr::Construct) {
            std::vector<uint32_t> parts;
            if (const int columns = matrixWidth(e.type)) {
                if (e.operands.size() == 1) {
                    const auto &operand = *e.operands[0];
                    const uint32_t value = expr(operand);
                    if (operand.type == e.type) return value;
                    std::vector<uint32_t> column(unsigned(columns), constant(0));
                    for (int i = 0; i < columns; ++i) {
                        column[i] = value;
                        parts.push_back(valueOp(spv::Op::OpCompositeConstruct, columns, column));
                        column[i] = constant(0);
                    }
                } else {
                    for (const auto &column : e.operands)
                        parts.push_back(expr(*column));
                }
                return valueOp(spv::Op::OpCompositeConstruct, e.type, parts);
            }
            for (const auto &a : e.operands) {
                uint32_t v = expr(*a);
                int width=vectorWidth(a->type);
                if (width==1)
                    parts.push_back(v);
                else
                    for (int i = 0; i < width; i++)
                        parts.push_back(valueOp(spv::Op::OpCompositeExtract,withWidth(a->type,1),{v,uint32_t(i)}));
            }
            if (parts.size() == 1 && vectorWidth(e.type) > 1)
                parts.resize(unsigned(vectorWidth(e.type)), parts[0]);
            if (vectorWidth(e.type) == 1)
                return parts[0];
            return valueOp(spv::Op::OpCompositeConstruct, e.type, parts);
        }
        if (e.kind == Expr::HelperCall) {
            const auto *helper = e.helper.get();
            ReferenceShapes shapes(helper->arguments.size(), {0, ~0u});
            std::vector<uint32_t> arguments{0};
            for (size_t i = 0; i < e.operands.size(); ++i) {
                const auto &parameter = helper->arguments[i];
                if (helper->writableReferences && parameter.reference) {
                    Reference ref = referenceArgument(*e.operands[i], parameter.readOnly);
                    shapes[i] = ref.shape;
                    arguments.push_back(ref.root);
                } else {
                    arguments.push_back(expr(*e.operands[i]));
                }
            }
            auto [function, inserted] = helperFunctions[helper].try_emplace(shapes, 0);
            if (inserted) {
                function->second = w.id();
                referencedHelpers.push_back({helper, std::move(shapes), function->second});
            }
            arguments.front() = function->second;
            return valueOp(spv::Op::OpFunctionCall, e.type, std::move(arguments));
        }
        if (e.kind==Expr::Conditional) {
            if (auto condition = booleanValue(*e.operands[0]))
                return expr(*e.operands[*condition ? 1 : 2]);
            uint32_t condition=expr(*e.operands[0]);
            if (mayHaveSideEffects(*e.operands[1]) || mayHaveSideEffects(*e.operands[2]))
                return conditionalValue(condition,e.type,e.operands[1].get(),e.operands[2].get());
            uint32_t yes=expr(*e.operands[1]);
            uint32_t no=expr(*e.operands[2]);
            int width=vectorWidth(e.type);
            uint32_t mask=splatBool(condition,width);
            return valueOp(spv::Op::OpSelect,e.type,{mask,yes,no});
        }
        if (e.kind==Expr::ImageSize) {
            usesImageQuery=true;
            const auto image=expr(*e.operands[0]);
            const auto size=writableImageType(e.operands[0]->type) ?
                valueOp(spv::Op::OpImageQuerySize,uint2Type,{image}) :
                valueOp(spv::Op::OpImageQuerySizeLod,uint2Type,{image,index(0)});
            return valueOp(spv::Op::OpCompositeExtract,uintScalarType,{size,e.member});
        }
        if (e.kind==Expr::ImageRead) {
            const auto image=expr(*e.operands[0]);
            const auto coordinate=expr(*e.operands[1]);
            const auto color=valueOp(spv::Op::OpImageFetch,4,
                {image,coordinate,uint32_t(spv::ImageOperandsMask::Lod),index(0)});
            return convertValue(color,4,e.type);
        }
        if (e.kind==Expr::ImageWrite) {
            writesStorageImage=true;
            const auto image=expr(*e.operands[0]);
            const auto color=convertValue(expr(*e.operands[1]),e.operands[1]->type,4);
            const auto coordinate=expr(*e.operands[2]);
            Words::op(w.body,spv::Op::OpImageWrite,{image,coordinate,color});
            return 0;
        }
        if (e.kind == Expr::Call) {
            if (e.text == "sample") {
                const Expr &tex = *e.operands[0], &smp = *e.operands[1];
                if (tex.kind != Expr::Variable || smp.kind != Expr::Variable)
                    bad(e.token, "sample requires bound texture and sampler");
                const auto imageType = type(tex.type);
                const auto img = expr(tex), sm = expr(smp);
                uint32_t &sampled=sampledImageTypes[imageType];
                if(!sampled) {
                    sampled=w.id();
                    Words::op(w.types,spv::Op::OpTypeSampledImage,{sampled,imageType});
                }
                uint32_t combined = w.id();
                Words::op(w.body, spv::Op::OpSampledImage, {sampled, combined, img, sm});
                uint32_t coordinate=expr(*e.operands[2]);
                if (e.operands.size()==4)
                    return valueOp(spv::Op::OpImageSampleExplicitLod,4,
                        {combined,coordinate,uint32_t(spv::ImageOperandsMask::Lod),expr(*e.operands[3])});
                return valueOp(spv::Op::OpImageSampleImplicitLod,4,{combined,coordinate});
            }
            std::vector<uint32_t> args;
            for (const auto &operand : e.operands) {
                uint32_t value=expr(*operand);
                if (e.type>1 && vectorWidth(operand->type)==1 &&
                    (broadcastsFloatScalar(e.text) || e.text=="select"))
                    value=interp(value,1,vectorWidth(e.type),value);
                args.push_back(value);
            }
            if (e.text == "dot") return valueOp(spv::Op::OpDot,1,args);
            if (e.text == "isunordered") {
                auto leftNaN = valueOp(spv::Op::OpIsNan, e.type, {args[0]});
                auto rightNaN = valueOp(spv::Op::OpIsNan, e.type, {args[1]});
                return valueOp(spv::Op::OpLogicalOr, e.type, {leftNaN, rightNaN});
            }
            if (e.text == "any" || e.text == "all")
                return e.operands[0]->type==boolType ? args[0] :
                    valueOp(e.text=="any" ? spv::Op::OpAny : spv::Op::OpAll, boolType, args);
            if (e.text == "select") {
                int width=vectorWidth(e.type);
                return valueOp(spv::Op::OpSelect,e.type,
                    {interp(args[0],1,width,args[0]),args[1],args[2]});
            }
            if (e.text == "saturate")
                return extended(e.type,43,{args[0],constant(0),constant(1)});
            if (e.text == "dfdx" || e.text == "dfdxFine" || e.text == "dfdxCoarse")
                return valueOp(e.text=="dfdx"?spv::Op::OpDPdx:e.text=="dfdxFine"?spv::Op::OpDPdxFine:
                               spv::Op::OpDPdxCoarse,e.type,args);
            if (e.text == "dfdy" || e.text == "dfdyFine" || e.text == "dfdyCoarse")
                return valueOp(e.text=="dfdy"?spv::Op::OpDPdy:e.text=="dfdyFine"?spv::Op::OpDPdyFine:
                               spv::Op::OpDPdyCoarse,e.type,args);
            if (e.text == "fwidth" || e.text == "fwidthFine" || e.text == "fwidthCoarse")
                return valueOp(e.text=="fwidth"?spv::Op::OpFwidth:e.text=="fwidthFine"?spv::Op::OpFwidthFine:
                               spv::Op::OpFwidthCoarse,e.type,args);
            if (e.text == "rsqrt" || e.text == "inverseSqrt")
                return extended(e.type,32,args);
            // GLSL.std.450 enumerants are public Khronos specification facts.
            static const std::map<std::string,unsigned> operations{{"fabs",4},{"abs",4},{"sign",6},
                {"floor",8},{"ceil",9},{"fract",10},{"round",1},{"trunc",3},
                {"sin",13},{"cos",14},{"tan",15},{"sinh",19},{"cosh",20},{"tanh",21},{"atan2",25},
                {"pow",26},{"exp",27},{"log",28},{"exp2",29},{"log2",30},{"sqrt",31},
                {"fmin",37},{"min",37},{"fmax",40},{"max",40},{"clamp",43},{"mix",46},
                {"step",48},{"smoothstep",49},{"fma",50},
                {"length",66},{"distance",67},{"cross",68},{"normalize",69},{"faceforward",70},
                {"reflect",71},{"refract",72}};
            auto found=operations.find(e.text);
            if(found==operations.end()) bad(e.token,"unsupported intrinsic");
            return extended(e.type,found->second,args);
        }
        uint32_t a = expr(*e.operands[0]);
        if (e.kind == Expr::Negate) {
            if (booleanType(e.type))
                return valueOp(spv::Op::OpLogicalNot,e.type,{a});
            if (e.type==uintScalarType||uintVectorType(e.type))
                return valueOp(spv::Op::OpSNegate,e.type,{a});
            return valueOp(floatingType(e.type)?spv::Op::OpFNegate:spv::Op::OpSNegate,e.type,{a});
        }
        if (e.kind == Expr::Not)
            return narrowUshort(valueOp(spv::Op::OpNot,e.type,{a}),e.type);
        if (e.type == boolType && (e.text == "&&" || e.text == "||") && mayHaveSideEffects(*e.operands[1]))
            return e.text == "&&" ? conditionalValue(a,boolType,e.operands[1].get(),nullptr)
                                  : conditionalValue(a,boolType,nullptr,e.operands[1].get());
        uint32_t b = expr(*e.operands[1]);
        int at = e.operands[0]->type, bt = e.operands[1]->type;
        if (integerType(at)) {
            bool u=unsignedIntegerType(at);
            static const std::map<std::string,spv::Op> signedOps{{"+",spv::Op::OpIAdd},{"-",spv::Op::OpISub},
                {"*",spv::Op::OpIMul},{"/",spv::Op::OpSDiv},{"%",spv::Op::OpSRem},
                {"==",spv::Op::OpIEqual},{"!=",spv::Op::OpINotEqual},
                {"<",spv::Op::OpSLessThan},{">",spv::Op::OpSGreaterThan},
                {"<=",spv::Op::OpSLessThanEqual},{">=",spv::Op::OpSGreaterThanEqual},
                {"&",spv::Op::OpBitwiseAnd},{"|",spv::Op::OpBitwiseOr},{"^",spv::Op::OpBitwiseXor},
                {"<<",spv::Op::OpShiftLeftLogical},{">>",spv::Op::OpShiftRightArithmetic}};
            static const std::map<std::string,spv::Op> unsignedOps{{"+",spv::Op::OpIAdd},{"-",spv::Op::OpISub},
                {"*",spv::Op::OpIMul},{"/",spv::Op::OpUDiv},{"%",spv::Op::OpUMod},
                {"==",spv::Op::OpIEqual},{"!=",spv::Op::OpINotEqual},
                {"<",spv::Op::OpULessThan},{">",spv::Op::OpUGreaterThan},
                {"<=",spv::Op::OpULessThanEqual},{">=",spv::Op::OpUGreaterThanEqual},
                {"&",spv::Op::OpBitwiseAnd},{"|",spv::Op::OpBitwiseOr},{"^",spv::Op::OpBitwiseXor},
                {"<<",spv::Op::OpShiftLeftLogical},{">>",spv::Op::OpShiftRightLogical}};
            const auto &table=u?unsignedOps:signedOps;
            auto found=table.find(e.text);
            if(found==table.end()) bad(e.token,"unsupported integer operator");
            return narrowUshort(valueOp(found->second,e.type,{a,b}),e.type);
        }
        if (e.text == "<") return valueOp(spv::Op::OpFOrdLessThan, e.type, {a, b});
        if (e.text == ">") return valueOp(spv::Op::OpFOrdGreaterThan, e.type, {a, b});
        if (e.text == "<=") return valueOp(spv::Op::OpFOrdLessThanEqual, e.type, {a, b});
        if (e.text == ">=") return valueOp(spv::Op::OpFOrdGreaterThanEqual, e.type, {a, b});
        if (e.text == "==") return valueOp(spv::Op::OpFOrdEqual, e.type, {a, b});
        if (e.text == "!=") return valueOp(spv::Op::OpFUnordNotEqual, e.type, {a, b});
        if (e.text == "&&") return valueOp(spv::Op::OpLogicalAnd, e.type, {a, b});
        if (e.text == "||") return valueOp(spv::Op::OpLogicalOr, e.type, {a, b});
        if (e.text == "/" || e.text == "+" || e.text == "-") {
            if (vectorWidth(at)==1 && vectorWidth(e.type)>1)
                a=valueOp(spv::Op::OpCompositeConstruct,e.type,std::vector<uint32_t>(vectorWidth(e.type),a));
            if (vectorWidth(bt)==1 && vectorWidth(e.type)>1)
                b=valueOp(spv::Op::OpCompositeConstruct,e.type,std::vector<uint32_t>(vectorWidth(e.type),b));
            using Op=spv::Op;
            const auto operation=e.text=="/" ? Op::OpFDiv : e.text=="+" ? Op::OpFAdd : Op::OpFSub;
            return valueOp(operation,e.type,{a,b});
        }
        return multiply(e.type, at, bt, a, b);
    }
    uint32_t variable(int t, spv::StorageClass storage) {
        uint32_t pointer = ptr(uint32_t(storage), type(t)), id = w.id();
        Words::op(w.types, spv::Op::OpVariable, {pointer, id, uint32_t(storage)});
        interfaces.push_back(id);
        return id;
    }
    void varying(const Field &field,uint32_t id) {
        if (field.attr.flat)
            Words::op(w.annotations, spv::Op::OpDecorate, {id, uint32_t(spv::Decoration::Flat)});
        mine_msl_varying result{field.attr.index,uint32_t(field.type),id,{}};
        if (field.attr.semantic.size()>=sizeof(result.semantic)) bad(field.token,"varying semantic is too long");
        memcpy(result.semantic,field.attr.semantic.data(),field.attr.semantic.size());
        varyings.push_back(result);
    }
    void input(const std::string &name, const Symbol &s) {
        for (const auto &f : p.structure(s.type).fields) {
            if (!interfaceEnabled(f.attr.condition)) {
                stageInputs[name].push_back(0);
                continue;
            }
            uint32_t id = variable(f.type, spv::StorageClass::Input);
            if (f.attr.name == "position") {
                decorate(id, spv::Decoration::BuiltIn, uint32_t(spv::BuiltIn::FragCoord));
                stageInputs[name].push_back(id);
                continue;
            }
            decorate(id, spv::Decoration::Location, f.attr.index);
            stageInputs[name].push_back(id);
            if (p.stage==MINE_MSL_FRAGMENT) varying(f,id);
            resources.push_back(
                {MINE_MSL_INPUT, f.attr.index, ~0u, uint32_t(f.type), 0, sizeOf(f.type)});
        }
    }
    void buffer(const std::string &name, const Symbol &s) {
        const auto *structure=s.type>=100?&p.structure(s.type):nullptr;
        const size_t fields=structure?structure->fields.size():1;
        uint32_t block = w.id();
        std::vector<uint32_t> members{block};
        for (unsigned i=0;i<fields;++i) members.push_back(type(structure?structure->fields[i].type:s.type));
        Words::op(w.types, spv::Op::OpTypeStruct, members);
        Words::op(w.annotations, spv::Op::OpDecorate, {block, uint32_t(spv::Decoration::Block)});
        resources.push_back({MINE_MSL_BUFFER,s.binding,~0u,0,0,structure?structure->size:sizeOf(s.type)});
        for (unsigned i=0;i<fields;++i) {
            int memberType=structure?structure->fields[i].type:s.type;
            unsigned offset=structure?structure->fields[i].offset:0;
            Words::op(w.annotations, spv::Op::OpMemberDecorate,
                      {block, i, uint32_t(spv::Decoration::Offset), offset});
            if (matrixWidth(memberType) >= 3) {
                Words::op(w.annotations, spv::Op::OpMemberDecorate,
                          {block, i, uint32_t(spv::Decoration::ColMajor)});
                Words::op(w.annotations, spv::Op::OpMemberDecorate,
                          {block, i, uint32_t(spv::Decoration::MatrixStride), 16});
            }
            resources.push_back({MINE_MSL_BUFFER_FIELD,s.binding,i,uint32_t(memberType),offset,sizeOf(memberType)});
        }
        uint32_t pointer = ptr(uint32_t(spv::StorageClass::Uniform), block), id = w.id();
        Words::op(w.types, spv::Op::OpVariable,
                  {pointer, id, uint32_t(spv::StorageClass::Uniform)});
        decorate(id, spv::Decoration::DescriptorSet, p.stage == MINE_MSL_VERTEX ? 0 : 1);
        decorate(id, spv::Decoration::Binding, s.binding);
        buffers[name] = id;
    }
    void deviceBuffer(const std::string &name, const Symbol &symbol) {
        using Op = spv::Op;
        const uint32_t set = p.stage == MINE_MSL_VERTEX ? 0 : 1;
        const uint32_t word = type(uintScalarType);
        const uint32_t array = w.id(), block = w.id(), buffer = w.id();
        Words::op(w.types, Op::OpTypeRuntimeArray, {array, word});
        decorate(array, spv::Decoration::ArrayStride, 4);
        Words::op(w.types, Op::OpTypeStruct, {block, array});
        Words::op(w.annotations, Op::OpDecorate, {block, uint32_t(spv::Decoration::BufferBlock)});
        Words::op(w.annotations, Op::OpMemberDecorate, {block, 0, uint32_t(spv::Decoration::Offset), 0});
        Words::op(w.annotations, Op::OpMemberDecorate, {block, 0, uint32_t(spv::Decoration::NonWritable)});
        const uint32_t storage = uint32_t(spv::StorageClass::Uniform);
        Words::op(w.types, Op::OpVariable, {ptr(storage, block), buffer, storage});
        decorate(buffer, spv::Decoration::DescriptorSet, set);
        decorate(buffer, spv::Decoration::Binding, symbol.binding);
        deviceBuffers.emplace(name, buffer);
        resources.push_back({MINE_MSL_DEVICE_STORAGE_BUFFER, symbol.binding, 0, 0, 0,
                             sizeOf(symbol.type), set, MINE_MSL_DEVICE_WORD_ALIGNED});
        if (deviceOffsets) return;
        const uint32_t offsetsArray = w.id(), offsetsBlock = w.id();
        Words::op(w.types, Op::OpTypeArray, {offsetsArray, word, index(MINE_MSL_DEVICE_OFFSET_WORDS)});
        decorate(offsetsArray, spv::Decoration::ArrayStride, 4);
        Words::op(w.types, Op::OpTypeStruct, {offsetsBlock, offsetsArray});
        Words::op(w.annotations, Op::OpDecorate, {offsetsBlock, uint32_t(spv::Decoration::Block)});
        Words::op(w.annotations, Op::OpMemberDecorate,
                  {offsetsBlock, 0, uint32_t(spv::Decoration::Offset), set * 4 * MINE_MSL_DEVICE_OFFSET_WORDS});
        const uint32_t push = uint32_t(spv::StorageClass::PushConstant);
        deviceOffsets = w.id();
        Words::op(w.types, Op::OpVariable, {ptr(push, offsetsBlock), deviceOffsets, push});
    }
    uint32_t readDeviceElement(const Expr &expression) {
        using Op = spv::Op;
        const auto &symbol = p.symbols.at(expression.text);
        const uint32_t word = type(uintScalarType);
        const uint32_t packedAddress = w.id();
        Words::op(w.body, Op::OpAccessChain,
                  {ptr(uint32_t(spv::StorageClass::PushConstant), word), packedAddress, deviceOffsets,
                   index(0), index(symbol.binding / 4)});
        const uint32_t offset = valueOp(Op::OpBitFieldUExtract, uintScalarType,
            {load(uintScalarType, packedAddress), index((symbol.binding % 4) * 8 + 2), index(6)});
        const auto &subscript = *expression.operands.front();
        const uint32_t element = convertValue(expr(subscript), subscript.type, uintScalarType);
        const uint32_t first = valueOp(Op::OpIAdd, uintScalarType,
            {offset, valueOp(Op::OpIMul, uintScalarType, {element, index(sizeOf(symbol.type) / 4)})});
        usedResources.insert(expression.text);
        const uint32_t buffer = deviceBuffers.at(expression.text);
        const int scalarType = withWidth(expression.type, 1);
        std::vector<uint32_t> lanes;
        for (int lane = 0; lane < vectorWidth(expression.type); ++lane) {
            const uint32_t address = w.id();
            const uint32_t wordIndex = lane ? valueOp(Op::OpIAdd, uintScalarType, {first, index(lane)}) : first;
            Words::op(w.body, Op::OpAccessChain,
                      {ptr(uint32_t(spv::StorageClass::Uniform), word), address, buffer, index(0), wordIndex});
            const uint32_t bits = load(uintScalarType, address);
            lanes.push_back(scalarType == uintScalarType ? bits : valueOp(Op::OpBitcast, scalarType, {bits}));
        }
        return lanes.size() == 1 ? lanes.front() : valueOp(Op::OpCompositeConstruct, expression.type, lanes);
    }
    void bindResource(const std::string &name, const Symbol &s) {
        const bool isSampler = s.role == Symbol::Sampler;
        const uint32_t storage = uint32_t(spv::StorageClass::UniformConstant);
        const uint32_t pointer = ptr(storage, type(s.type)), id = w.id();
        Words::op(w.types, spv::Op::OpVariable, {pointer, id, storage});
        decorate(id, spv::Decoration::DescriptorSet, 1);
        const bool compute=p.stage==MINE_MSL_COMPUTE;
        const uint32_t base=compute ? 0 :
            isSampler ? MINE_MSL_FRAGMENT_SAMPLER_BASE : MINE_MSL_FRAGMENT_TEXTURE_BASE;
        decorate(id, spv::Decoration::Binding, s.binding + base);
        resourceVariables[name]=id;
        if (compute) {
            if (writableImageType(s.type))
                Words::op(w.annotations,spv::Op::OpDecorate,{id,uint32_t(spv::Decoration::NonReadable)});
            return;
        }
        const uint32_t kind=isSampler?uint32_t(MINE_MSL_SAMPLER):sampledImageKind(s.type);
        resources.push_back({kind, s.binding, ~0u, 0, 0, 0, 1, 0});
    }
    int localType(int ty, size_t slot) const {
        return ty >= 100 ? p.structure(ty).fields[slot].type : ty;
    }
    /* Labels of enclosing breakable/continuable constructs, innermost last. */
    std::vector<std::pair<uint32_t,uint32_t>> loopLabels;
    /* Function-scope OpVariable must precede every other instruction in the
     * function's first block, so declarations buffer their encodings. */
    std::vector<uint32_t> functionVariables;
    bool terminated = false;
    bool memoryLocals() const {
        return currentHelper ? currentHelper->memoryLocals : p.memoryLocals;
    }
    uint32_t functionVariable(int valueType) {
        const auto storage = uint32_t(spv::StorageClass::Function);
        const auto pointer = ptr(storage, type(valueType));
        const auto id = w.id();
        Words::op(functionVariables, spv::Op::OpVariable, {pointer, id, storage});
        return id;
    }
    void emitDeclare(const Stmt &s) {
        LocalValue value{s.type, {}, 0};
        if (memoryLocals()) {
            const uint32_t id = functionVariable(s.type);
            value.variable=id;
            if (s.type>=100 && !s.uninitialized) {
                Words::op(w.body, spv::Op::OpStore, {id, zero(s.type)});
                for (const auto &assignment:s.body) {
                    uint32_t memberPointer=w.id();
                    Words::op(w.body,spv::Op::OpAccessChain,
                        {ptr(uint32_t(spv::StorageClass::Function),
                             type(p.structure(s.type).fields[assignment.member].type)),memberPointer,id,
                         index(assignment.member)});
                    Words::op(w.body,spv::Op::OpStore,{memberPointer,expr(*assignment.expression)});
                }
            } else if (s.expression) {
                Words::op(w.body,spv::Op::OpStore,{id,expr(*s.expression)});
            }
        } else if (s.type >= 100) {
            for (const auto &f : p.structure(s.type).fields) {
                if (s.uninitialized) {
                    const uint32_t id = w.id();
                    Words::op(w.types, spv::Op::OpUndef, {type(f.type), id});
                    value.slots.push_back(id);
                } else {
                    value.slots.push_back(zero(f.type));
                }
            }
            for (const auto &assignment:s.body) {
                auto &slot=value.slots.at(assignment.member);
                uint32_t rhs=expr(*assignment.expression);
                if (assignment.components.empty()) slot=rhs;
                else {
                    uint32_t updated=slot;
                    for(unsigned i=0;i<assignment.components.size();i++)
                        updated=valueOp(spv::Op::OpCompositeInsert,assignment.containerType,
                            {assignment.type==1?rhs:valueOp(spv::Op::OpCompositeExtract,1,{rhs,i}),
                             updated,assignment.components[i]});
                    slot=updated;
                }
            }
        } else if (s.expression) {
            value.slots.push_back(expr(*s.expression));
        } else {
            const uint32_t id = w.id();
            Words::op(w.types, spv::Op::OpUndef, {type(s.type), id});
            value.slots.push_back(id);
        }
        locals[s.name]=std::move(value);
    }
    uint32_t compoundValue(const Stmt &s, uint32_t left, uint32_t right) {
        using Op = spv::Op;
        if (floatingType(s.type)) {
            if (s.compound == '*')
                return multiply(s.type, s.type, s.expression->type, left, right);
            if (s.compound == '/' && s.expression->type == 1 && s.type != 1)
                right = interp(right, 1, s.type, right);
            const Op operation = s.compound == '+' ? Op::OpFAdd : s.compound == '-' ? Op::OpFSub : Op::OpFDiv;
            return valueOp(operation, s.type, {left, right});
        }
        const Op division = unsignedIntegerType(s.type) ? Op::OpUDiv : Op::OpSDiv;
        const Op operation = s.compound == '+' ? Op::OpIAdd : s.compound == '-' ? Op::OpISub :
                             s.compound == '*' ? Op::OpIMul : division;
        return narrowUshort(valueOp(operation, s.type, {left, right}),s.type);
    }
    void storeAssignment(const Stmt &s) {
        uint32_t rhs;
        if (memoryLocals()) {
            auto &local=locals.at(s.name);
            uint32_t pointer=local.variable;
            if (s.member!=~0u) {
                pointer=w.id();
                Words::op(w.body,spv::Op::OpAccessChain,
                    {ptr(uint32_t(spv::StorageClass::Function),type(s.containerType)),pointer,local.variable,
                     index(s.member)});
            }
            if (s.compound) {
                uint32_t lhs=s.components.empty()?load(s.containerType,pointer):
                    swizzle(s.type,load(s.containerType,pointer),s.components);
                rhs=compoundValue(s,lhs,expr(*s.expression));
            } else rhs=expr(*s.expression);
            if (s.components.empty()) {
                Words::op(w.body,spv::Op::OpStore,{pointer,rhs});
            } else {
                uint32_t updated=load(s.containerType,pointer);
                for(unsigned i=0;i<s.components.size();i++)
                    updated=valueOp(spv::Op::OpCompositeInsert,s.containerType,
                        {vectorWidth(s.type)==1?rhs:valueOp(spv::Op::OpCompositeExtract,withWidth(s.type,1),{rhs,i}),updated,
                         s.components[i]});
                Words::op(w.body,spv::Op::OpStore,{pointer,updated});
            }
            return;
        }
        rhs = expr(*s.expression);
        auto &destination = locals.at(s.name).slots.at(s.member == ~0u ? 0 : s.member);
        if (s.compound) {
            uint32_t lhs = s.components.empty() ? destination : swizzle(s.type,destination,s.components);
            rhs = compoundValue(s, lhs, rhs);
        }
        if (s.components.empty()) {
            destination = rhs;
        } else {
            uint32_t updated = destination;
            for (unsigned i = 0; i < s.components.size(); i++) {
                uint32_t lane =
                    vectorWidth(s.type)==1 ? rhs : valueOp(spv::Op::OpCompositeExtract,withWidth(s.type,1),{rhs,i});
                updated = valueOp(spv::Op::OpCompositeInsert, s.containerType,
                                  {lane, updated, s.components[i]});
            }
            destination = updated;
        }
    }
    void writeOutputs(const std::string &name) {
        auto &local=locals.at(name);
        for(unsigned i=0;i<outputs.size();i++) {
            if (!outputs[i]) continue;
            int fieldType=p.structure(p.resultType).fields[i].type;
            uint32_t v;
            if(local.variable) {
                uint32_t memberPointer=w.id();
                Words::op(w.body,spv::Op::OpAccessChain,
                    {ptr(uint32_t(spv::StorageClass::Function),type(fieldType)),memberPointer,
                     local.variable,index(i)});
                v=load(fieldType,memberPointer);
            } else v=local.slots.at(i);
            if (p.structure(p.resultType).fields[i].attr.name=="position") {
                auto y=valueOp(spv::Op::OpCompositeExtract,1,{v,1});
                auto neg=valueOp(spv::Op::OpFNegate,1,{y});
                v=valueOp(spv::Op::OpCompositeInsert,4,{neg,v,1});
            }
            Words::op(w.body,spv::Op::OpStore,{outputs[i],v});
        }
        if (defaultPointSize)
            Words::op(w.body,spv::Op::OpStore,{defaultPointSize,constant(1)});
        Words::op(w.body,spv::Op::OpReturn,{});
        terminated=true;
    }
    void emitBlock(const std::vector<Stmt> &body) {
        auto saved=locals;
        for (const auto &s:body) {
            if (terminated) break;
            emitStmt(s);
        }
        locals=saved;
    }
    void emitLoopBody(const std::vector<Stmt> &body,uint32_t breakLabel,uint32_t continueLabel) {
        loopLabels.push_back({breakLabel,continueLabel});
        auto saved=locals;
        for (const auto &s:body) {
            if (terminated) break;
            emitStmt(s);
        }
        locals=saved;
        loopLabels.pop_back();
    }
    void emitStmt(const Stmt &s) {
        if (terminated) return;
        if (s.kind == Stmt::If) {
            if (auto condition = booleanValue(*s.expression)) {
                emitBlock(*condition ? s.thenBody : s.elseBody);
                return;
            }
            uint32_t cond = expr(*s.expression);
            uint32_t thenL = w.id(), elseL = w.id(), mergeL = w.id();
            bool hasElse = !s.elseBody.empty();
            Words::op(w.body, spv::Op::OpSelectionMerge, {mergeL, 0});
            Words::op(w.body, spv::Op::OpBranchConditional, {cond, thenL, hasElse ? elseL : mergeL});
            Words::op(w.body, spv::Op::OpLabel, {thenL});
            currentLabel = thenL;
            emitBlock(s.thenBody);
            bool thenTerminated=terminated;
            if(!thenTerminated)Words::op(w.body, spv::Op::OpBranch, {mergeL});
            terminated=false;
            /* Without an else block the false path falls straight through to the
             * merge, so only an explicit terminating else can end the function. */
            bool elseTerminated=false;
            if (hasElse) {
                Words::op(w.body, spv::Op::OpLabel, {elseL});
                currentLabel = elseL;
                emitBlock(s.elseBody);
                elseTerminated=terminated;
                if(!elseTerminated)Words::op(w.body, spv::Op::OpBranch, {mergeL});
                terminated=false;
            }
            Words::op(w.body, spv::Op::OpLabel, {mergeL});
            currentLabel = mergeL;
            if(thenTerminated&&elseTerminated) {
                /* Every path left the function; the merge block still needs a
                 * terminator, so it becomes explicitly unreachable. */
                Words::op(w.body,spv::Op::OpUnreachable,{});
                terminated=true;
            }
            return;
        }
        if (s.kind == Stmt::For || s.kind == Stmt::While || s.kind == Stmt::DoWhile) {
            if (s.init) emitStmt(*s.init);
            const bool postTest = s.kind == Stmt::DoWhile;
            const uint32_t header = w.id(), body = w.id(), step = w.id(), mergeL = w.id();
            const uint32_t test = postTest ? body : w.id();
            Words::op(w.body, spv::Op::OpBranch, {header});
            Words::op(w.body, spv::Op::OpLabel, {header});
            // Keep the loop header intact when a short-circuit test introduces its own blocks.
            Words::op(w.body, spv::Op::OpLoopMerge, {mergeL, step, 0});
            Words::op(w.body, spv::Op::OpBranch, {test});
            if (!postTest) {
                Words::op(w.body, spv::Op::OpLabel, {test});
                currentLabel = test;
                const uint32_t condition = expr(*s.expression);
                Words::op(w.body, spv::Op::OpBranchConditional, {condition, body, mergeL});
            }
            Words::op(w.body, spv::Op::OpLabel, {body});
            currentLabel = body;
            emitLoopBody(s.body, mergeL, step);
            if (!terminated) Words::op(w.body, spv::Op::OpBranch, {step});
            terminated = false;
            Words::op(w.body, spv::Op::OpLabel, {step});
            currentLabel = step;
            if (postTest) {
                const uint32_t again = expr(*s.expression);
                Words::op(w.body, spv::Op::OpBranchConditional, {again, header, mergeL});
            } else {
                if (s.step) emitStmt(*s.step);
                Words::op(w.body, spv::Op::OpBranch, {header});
            }
            Words::op(w.body,spv::Op::OpLabel,{mergeL});
            currentLabel=mergeL;
            return;
        }
        if (s.kind == Stmt::Break) {
            if(loopLabels.empty())bad(s.token,"break outside a loop or switch");
            Words::op(w.body,spv::Op::OpBranch,{loopLabels.back().first});
            terminated=true;
            return;
        }
        if (s.kind == Stmt::Continue) {
            if(loopLabels.empty())bad(s.token,"continue outside a loop");
            Words::op(w.body,spv::Op::OpBranch,{loopLabels.back().second});
            terminated=true;
            return;
        }
        if (s.kind == Stmt::Discard) {
            if (p.stage != MINE_MSL_FRAGMENT)
                bad(s.token, "discard_fragment is only valid in a fragment function");
            Words::op(w.body,spv::Op::OpKill,{});
            terminated=true;
            return;
        }
        if (s.kind == Stmt::Switch) {
            uint32_t selector=expr(*s.expression);
            uint32_t merge=w.id();
            std::vector<uint32_t> labels;
            for(size_t i=0;i<s.cases.size();i++)labels.push_back(w.id());
            uint32_t defaultLabel=merge;
            for(size_t i=0;i<s.cases.size();i++)
                if(!s.cases[i].value)defaultLabel=labels[i];
            std::vector<uint32_t> caseValues,caseLabels;
            for(size_t i=0;i<s.cases.size();i++) {
                if(!s.cases[i].value)continue;
                /* OpSwitch literals are raw 32-bit words, not constants. */
                caseValues.push_back(uint32_t(s.cases[i].value->integer));
                caseLabels.push_back(labels[i]);
            }
            Words::op(w.body,spv::Op::OpSelectionMerge,{merge,0});
            /* Binary OpSwitch carries no pair-count word: selector, default,
             * then repeated literal/label pairs. */
            std::vector<uint32_t> select{selector,defaultLabel};
            for(size_t i=0;i<caseLabels.size();i++) {
                select.push_back(caseValues[i]);
                select.push_back(caseLabels[i]);
            }
            Words::op(w.body,spv::Op::OpSwitch,select);
            bool allTerminated=true;
            for(size_t i=0;i<s.cases.size();i++) {
                Words::op(w.body,spv::Op::OpLabel,{labels[i]});
                currentLabel=labels[i];
                loopLabels.push_back({merge,merge});
                for(const auto &inner:s.cases[i].body) {
                    if(terminated)break;
                    emitStmt(inner);
                }
                loopLabels.pop_back();
                /* An explicit break already branched to the merge and leaves the
                 * section terminated; otherwise the section falls through to the
                 * next label like MSL/C switch. */
                if(!terminated) {
                    allTerminated=false;
                    Words::op(w.body,spv::Op::OpBranch,
                              {i+1<s.cases.size()?labels[i+1]:merge});
                }
                terminated=false;
            }
            Words::op(w.body,spv::Op::OpLabel,{merge});
            currentLabel=merge;
            /* A switch whose every section broke still reaches this block, so it
             * must stay a normal reachable block. */
            (void)allTerminated;
            return;
        }
        if (s.kind == Stmt::Declare) {
            emitDeclare(s);
            return;
        }
        if (s.kind == Stmt::Assign) {
            storeAssignment(s);
            return;
        }
        if (s.kind == Stmt::Expression) {
            expr(*s.expression);
            return;
        }
        if (currentHelper) {
            if (currentHelper->result == voidResult) Words::op(w.body, spv::Op::OpReturn, {});
            else Words::op(w.body, spv::Op::OpReturnValue, {expr(*s.expression)});
            terminated = true;
        } else if (p.stage==MINE_MSL_COMPUTE) {
            Words::op(w.body,spv::Op::OpReturn,{});
            terminated=true;
        } else if (p.resultType < 100) {
            const uint32_t result = convertValue(expr(*s.expression), p.resultType, vectorWidth(p.resultType));
            Words::op(w.body, spv::Op::OpStore, {outputs.front(), result});
            Words::op(w.body, spv::Op::OpReturn, {});
            terminated = true;
        } else {
            writeOutputs(s.expression->text);
        }
    }
    uint32_t functionType(const std::vector<uint32_t> &signature) {
        auto [it, inserted] = functionTypes.try_emplace(signature, 0);
        if (inserted) {
            it->second = w.id();
            std::vector<uint32_t> operands{it->second};
            operands.insert(operands.end(), signature.begin(), signature.end());
            Words::op(w.types, spv::Op::OpTypeFunction, operands);
        }
        return it->second;
    }
    size_t beginFunctionBody() {
        locals.clear();
        functionVariables.clear();
        terminated = false;
        currentLabel = w.id();
        Words::op(w.body, spv::Op::OpLabel, {currentLabel});
        return w.body.size();
    }
    void endFunctionBody(size_t variablePosition) {
        // SPIR-V requires Function variables at the start of the first block.
        w.body.insert(w.body.begin() + variablePosition, functionVariables.begin(), functionVariables.end());
        Words::op(w.body, spv::Op::OpFunctionEnd, {});
    }
    void guardGrid(uint32_t positionInput) {
        using Op=spv::Op;
        const auto storage=uint32_t(spv::StorageClass::PushConstant);
        const auto block=w.id(), gridVar=w.id(), extentPtr=w.id();
        Words::op(w.types,Op::OpTypeStruct,{block,type(uint3Type)});
        Words::op(w.annotations,Op::OpDecorate,{block,uint32_t(spv::Decoration::Block)});
        Words::op(w.annotations,Op::OpMemberDecorate,{block,0,uint32_t(spv::Decoration::Offset),0});
        Words::op(w.types,Op::OpVariable,{ptr(storage,block),gridVar,storage});
        Words::op(w.body,Op::OpAccessChain,{ptr(storage,type(uint3Type)),extentPtr,gridVar,index(0)});
        const auto position=load(uint3Type,positionInput);
        const auto extent=load(uint3Type,extentPtr);
        const auto outside=valueOp(Op::OpUGreaterThanEqual,boolType+2,{position,extent});
        const auto skip=valueOp(Op::OpAny,boolType,{outside});
        const auto exitLabel=w.id(), bodyLabel=w.id();
        Words::op(w.body,Op::OpSelectionMerge,{bodyLabel,0});
        Words::op(w.body,Op::OpBranchConditional,{skip,exitLabel,bodyLabel});
        Words::op(w.body,Op::OpLabel,{exitLabel});
        Words::op(w.body,Op::OpReturn,{});
        Words::op(w.body,Op::OpLabel,{bodyLabel});
        currentLabel=bodyLabel;
        for (const auto &[name,symbol]:p.symbols) {
            if (symbol.role!=Symbol::GridPosition) continue;
            const auto width=vectorWidth(symbol.type);
            uint32_t value=position;
            if (width==1) value=swizzle(uintScalarType,position,{0});
            if (width==2) value=swizzle(uint2Type,position,{0,1});
            value=narrowUshort(value,symbol.type);
            LocalValue local{symbol.type,{}};
            if (memoryLocals()) {
                local.variable=functionVariable(symbol.type);
                Words::op(w.body,Op::OpStore,{local.variable,value});
            } else {
                local.slots.push_back(value);
            }
            locals.emplace(name,std::move(local));
        }
    }
    void emitHelper(HelperInstance instance) {
        const Helper &helper = *instance.helper;
        currentHelper = &helper;
        const uint32_t resultType = type(helper.result);
        std::vector<uint32_t> signature{resultType};
        const uint32_t storage = uint32_t(spv::StorageClass::Function);
        for (size_t i = 0; i < helper.arguments.size(); ++i) {
            const int root = instance.shapes[i].first;
            signature.push_back(root ? ptr(storage, type(root)) : type(helper.arguments[i].type));
        }
        const auto control = helper.inlineHint ? uint32_t(spv::FunctionControlMask::Inline) : 0;
        Words::op(w.body, spv::Op::OpFunction,
                  {resultType, instance.function, control, functionType(signature)});
        std::vector<uint32_t> parameters;
        for (size_t i = 0; i < helper.arguments.size(); ++i) {
            const auto id = w.id();
            Words::op(w.body, spv::Op::OpFunctionParameter, {signature[i + 1], id});
            parameters.push_back(id);
        }
        const auto variablePosition = beginFunctionBody();
        for (size_t i = 0; i < parameters.size(); ++i) {
            const auto &parameter = helper.arguments[i];
            LocalValue local{parameter.type, {}, 0};
            if (instance.shapes[i].first) {
                local.reference = {parameters[i], instance.shapes[i]};
                local.variable = parameters[i];
                if (instance.shapes[i].second != ~0u) {
                    local.variable = w.id();
                    Words::op(w.body, spv::Op::OpAccessChain,
                              {ptr(storage, type(parameter.type)), local.variable, parameters[i],
                               index(instance.shapes[i].second)});
                }
            } else if (helper.memoryLocals && !parameter.readOnly) {
                local.variable = functionVariable(parameter.type);
                Words::op(w.body, spv::Op::OpStore, {local.variable, parameters[i]});
            } else {
                local.slots.push_back(parameters[i]);
            }
            locals.emplace(parameter.name, std::move(local));
        }
        for (const auto &statement : helper.body)
            emitStmt(statement);
        if (!terminated) {
            if (helper.result != voidResult)
                bad(helper.name, "Metal helper may reach its end without returning a value", MINE_MSL_INVALID);
            Words::op(w.body, spv::Op::OpReturn, {});
        }
        endFunctionBody(variablePosition);
        currentHelper = nullptr;
    }

  public:
    Emitter(const Program &program, const FunctionConstants &functionConstants)
        : p(program), bindings(functionConstants) {}
    Emitted emit() {
        const bool compute=p.stage==MINE_MSL_COMPUTE;
        uint32_t positionInput=0;
        if (compute) {
            positionInput=variable(uint3Type,spv::StorageClass::Input);
            decorate(positionInput,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::GlobalInvocationId));
        }
        for (const auto &s : p.symbols) {
            if (!interfaceEnabled(s.second.condition)) continue;
            if (s.second.role == Symbol::Input)
                input(s.first, s.second);
            else if (s.second.role == Symbol::Buffer)
                buffer(s.first, s.second);
            else if (s.second.role == Symbol::DeviceBuffer)
                deviceBuffer(s.first, s.second);
            else if (s.second.role == Symbol::VertexIndex) {
                vertexIndexInput = variable(s.second.type, spv::StorageClass::Input);
                decorate(vertexIndexInput, spv::Decoration::BuiltIn, uint32_t(spv::BuiltIn::VertexIndex));
            }
            else if (s.second.role == Symbol::Texture || s.second.role == Symbol::Sampler)
                bindResource(s.first, s.second);
        }
        std::string depthQualifier;
        if (p.stage == MINE_MSL_FRAGMENT && p.resultType < 100) {
            const int colorType = vectorWidth(p.resultType);
            const uint32_t id = variable(colorType, spv::StorageClass::Output);
            decorate(id, spv::Decoration::Location, 0);
            outputs.push_back(id);
            resources.push_back({MINE_MSL_OUTPUT, 0, ~0u, uint32_t(colorType), 0, sizeOf(colorType)});
        } else if (!compute) {
            for (const auto &f : p.structure(p.resultType).fields) {
                if (!interfaceEnabled(f.attr.condition)) {
                    outputs.push_back(0);
                    continue;
                }
                uint32_t id = variable(f.type, spv::StorageClass::Output);
                outputs.push_back(id);
                if (f.attr.name == "position") {
                    decorate(id, spv::Decoration::BuiltIn, uint32_t(spv::BuiltIn::Position));
                    resources.push_back({MINE_MSL_POSITION, 0, ~0u, 4, 0, 16});
                } else if (f.attr.name=="depth") {
                    decorate(id,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::FragDepth));
                    depthQualifier=f.attr.semantic;
                    resources.push_back({MINE_MSL_FRAGMENT_DEPTH,0,~0u,MINE_MSL_F32,0,4});
                } else {
                    decorate(id, spv::Decoration::Location, f.attr.index);
                    if (p.stage==MINE_MSL_VERTEX) varying(f,id);
                    resources.push_back(
                        {MINE_MSL_OUTPUT, f.attr.index, ~0u, uint32_t(f.type), 0, sizeOf(f.type)});
                }
            }
        }
        if (p.stage==MINE_MSL_VERTEX) {
            defaultPointSize=variable(MINE_MSL_F32,spv::StorageClass::Output);
            decorate(defaultPointSize,spv::Decoration::BuiltIn,uint32_t(spv::BuiltIn::PointSize));
            resources.push_back({MINE_MSL_POINT_SIZE,0,0,MINE_MSL_F32,0,0,0,MINE_MSL_POINT_SIZE_DEFAULT});
        }
        const uint32_t voidType = type(voidResult);
        const uint32_t fnType = functionType({voidType}), fn = w.id();
        std::vector<uint32_t> entry{p.stage,fn};
        Words::string(entry, p.entry);
        entry.insert(entry.end(), interfaces.begin(), interfaces.end());
        Words::op(w.entries, spv::Op::OpEntryPoint, entry);
        if (p.stage == MINE_MSL_FRAGMENT)
            Words::op(w.entries, spv::Op::OpExecutionMode,
                      {fn, uint32_t(spv::ExecutionMode::OriginUpperLeft)});
        if (!depthQualifier.empty()) {
            Words::op(w.entries,spv::Op::OpExecutionMode,{fn,uint32_t(spv::ExecutionMode::DepthReplacing)});
            if (depthQualifier!="any") {
                const auto mode=depthQualifier=="greater"?spv::ExecutionMode::DepthGreater:spv::ExecutionMode::DepthLess;
                Words::op(w.entries,spv::Op::OpExecutionMode,{fn,uint32_t(mode)});
            }
        }
        if (compute)
            Words::op(w.entries,spv::Op::OpExecutionMode,
                      {fn,uint32_t(spv::ExecutionMode::LocalSize),1,1,1});
        Words::op(w.body, spv::Op::OpFunction, {voidType, fn, 0, fnType});
        const auto variablePosition = beginFunctionBody();
        if (compute) guardGrid(positionInput);
        for (const auto &s : p.statements)
            emitStmt(s);
        if (compute && !terminated) Words::op(w.body,spv::Op::OpReturn,{});
        endFunctionBody(variablePosition);
        for (size_t i = 0; i < referencedHelpers.size(); ++i)
            emitHelper(referencedHelpers[i]);
        std::vector<uint32_t> result{0x07230203, 0x00010000, 0, w.bound, 0};
        Words::op(result, spv::Op::OpCapability, {uint32_t(spv::Capability::Shader)});
        if (usesImageQuery)
            Words::op(result,spv::Op::OpCapability,{uint32_t(spv::Capability::ImageQuery)});
        if (writesStorageImage)
            Words::op(result,spv::Op::OpCapability,{uint32_t(spv::Capability::StorageImageWriteWithoutFormat)});
        uint32_t computeRequirements=0;
        if (types.contains(halfType)) {
            if (compute) {
                computeRequirements=MINE_AIR_REQUIRE_FLOAT16_IEEE;
                if (!p.fastMathEnabled)
                    computeRequirements|=MINE_AIR_REQUIRE_FLOAT32_DENORM;
            }
            for (const auto capability:{spv::Capability::Float16,spv::Capability::DenormPreserve,
                                      spv::Capability::SignedZeroInfNanPreserve,spv::Capability::RoundingModeRTE})
                Words::op(result,spv::Op::OpCapability,{uint32_t(capability)});
            std::vector<uint32_t> extension;
            Words::string(extension,"SPV_KHR_float_controls");
            Words::op(result,spv::Op::OpExtension,extension);
            for (const uint32_t width:{16u,32u})
                for (const auto mode:{spv::ExecutionMode::DenormPreserve,spv::ExecutionMode::SignedZeroInfNanPreserve,
                                     spv::ExecutionMode::RoundingModeRTE})
                    Words::op(w.entries,spv::Op::OpExecutionMode,{fn,uint32_t(mode),width});
        }
        result.insert(result.end(),w.imports.begin(),w.imports.end());
        Words::op(result, spv::Op::OpMemoryModel,
                  {uint32_t(spv::AddressingModel::Logical), uint32_t(spv::MemoryModel::GLSL450)});
        for (auto *section : {&w.entries, &w.debug, &w.annotations, &w.types, &w.body})
            result.insert(result.end(), section->begin(), section->end());
        for (auto &r : resources)
            if (r.kind == MINE_MSL_BUFFER || r.kind == MINE_MSL_BUFFER_FIELD)
                r.descriptor_set = p.stage == MINE_MSL_VERTEX ? 0 : 1;
        std::vector<mine_shader_input_attribute> attributes;
        for (const auto &[name, symbol] : p.symbols) {
            if (symbol.role != Symbol::Input) continue;
            for (const auto &field : p.structure(symbol.type).fields) {
                if (field.attr.name == "position" || !interfaceEnabled(field.attr.condition)) continue;
                mine_shader_input_attribute attribute{};
                attribute.index=field.attr.index;
                attribute.data_type=field.type+2; // MTLDataTypeFloat through Float4.
                attribute.active=usedInputs.contains(field.attr.index);
                if (field.name.size()>=sizeof(attribute.name))
                    bad(field.token,"stage input name is too long");
                memcpy(attribute.name,field.name.data(),field.name.size());
                attributes.push_back(attribute);
            }
        }
        std::vector<mine_shader_argument> arguments;
        std::vector<std::vector<mine_shader_member>> members;
        std::vector<mine_air_resource> computeResources;
        for (const auto &name : p.arguments) {
            const auto &symbol=p.symbols.at(name);
            if (symbol.role==Symbol::Input || symbol.role==Symbol::GridPosition || symbol.role==Symbol::VertexIndex) continue;
            if (!interfaceEnabled(symbol.condition)) continue;
            mine_shader_argument argument{};
            argument.index=symbol.binding;
            argument.active=usedResources.contains(name);
            if (name.size()>=sizeof(argument.name))
                throw Error(MINE_MSL_UNSUPPORTED,"shader argument name is too long");
            memcpy(argument.name,name.data(),name.size());
            auto &fields=members.emplace_back();
            if (symbol.role==Symbol::DeviceBuffer) {
                argument.kind=MINE_MSL_DEVICE_STORAGE_BUFFER;
                argument.data_type=metalDataType(symbol.type);
                argument.byte_size=sizeOf(symbol.type);
                argument.alignment=alignOf(symbol.type);
            } else if (symbol.role==Symbol::Buffer) {
                argument.kind=MINE_MSL_BUFFER;
                if (symbol.type>=100) {
                    const auto &structure=p.structure(symbol.type);
                    argument.data_type=1; // MTLDataTypeStruct.
                    argument.byte_size=structure.size;
                    argument.alignment=structure.align;
                    for (const auto &field : structure.fields) {
                        mine_shader_member member{};
                        member.data_type=metalDataType(field.type);
                        member.offset=field.offset;
                        if (field.name.size()>=sizeof(member.name)) bad(field.token,"buffer member name is too long");
                        memcpy(member.name,field.name.data(),field.name.size());
                        fields.push_back(member);
                    }
                } else {
                    argument.data_type=metalDataType(symbol.type);
                    argument.byte_size=sizeOf(symbol.type);
                    argument.alignment=alignOf(symbol.type);
                }
            } else if (symbol.role==Symbol::Texture) {
                argument.kind=sampledImageKind(symbol.type);
                argument.data_type=3; // MTLDataTypeFloat.
                if (compute) {
                    const bool write=writableImageType(symbol.type);
                    if (write) argument.kind=MINE_MSL_WRITE_ONLY_IMAGE_2D;
                    if (halfValueType(imageValueType(symbol.type))) argument.data_type=16; // MTLDataTypeHalf.
                    if (argument.active) {
                        computeResources.push_back({symbol.binding,1,symbol.binding,
                            write ? MINE_AIR_RESOURCE_IMAGE_2D : MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D,
                            write ? MINE_AIR_WRITE : MINE_AIR_READ,MINE_AIR_F32,4,0,
                            write ? MINE_AIR_IMAGE_NONE : MINE_AIR_IMAGE_RGBA32_FLOAT,0});
                    }
                }
            } else {
                argument.kind=MINE_MSL_SAMPLER;
            }
            argument.member_count=fields.size();
            arguments.push_back(argument);
        }
        return {std::move(result), std::move(resources), std::move(attributes),std::move(varyings),
                std::move(arguments),std::move(members),std::move(computeResources),computeRequirements};
    }
};
} // namespace
using Clock = std::chrono::steady_clock;
static uint64_t elapsed(Clock::time_point start) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
}
struct Payload {
    std::vector<uint32_t> words;
    std::vector<mine_msl_resource> resources;
    std::vector<mine_shader_input_attribute> attributes;
    std::vector<mine_msl_varying> varyings;
    std::vector<mine_shader_argument> arguments;
    std::vector<std::vector<mine_shader_member>> argumentMembers;
    std::vector<mine_air_resource> computeResources;
    uint32_t computeRequirements=0;
    std::string entry;
};
struct mine_msl_module {
    std::shared_ptr<const Payload> data;
    mine_msl_metrics metrics{};
};
struct MslFingerprint {
    uint64_t a = 0, b = 0, size = 0;
    uint32_t language = 0, fast_math = 0;
    bool operator==(const MslFingerprint &o) const {
        return a == o.a && b == o.b && size == o.size && language == o.language && fast_math == o.fast_math;
    }
};
static MslFingerprint hash_msl(const void *p, size_t n, uint32_t language, uint32_t fast_math) {
    auto *s = static_cast<const unsigned char *>(p);
    uint64_t a = 14695981039346656037ull, b = 0x9ae16a3b2f90404full;
    size_t i = 0;
    for (; i + 16 <= n; i += 16) {
        uint64_t w0 = 0, w1 = 0;
        memcpy(&w0, s + i, 8);
        memcpy(&w1, s + i + 8, 8);
        a = (a ^ w0) * 1099511628211ull;
        b = (b ^ w1) * 0x100000001b3ull;
    }
    for (; i < n; i++) {
        a = (a ^ s[i]) * 1099511628211ull;
        b = (b ^ s[i]) * 0x100000001b3ull;
    }
    a ^= n;
    b ^= n * 0x9e3779b97f4a7c15ull;
    return {a, b, n, language, fast_math};
}
struct MslFingerprintHash {
    size_t operator()(const MslFingerprint &k) const {
        return size_t(k.a ^ k.b ^ k.size ^ k.language ^ k.fast_math);
    }
};
struct MslTemplateKey {
    MslFingerprint fp;
    std::string entry;
    bool operator==(const MslTemplateKey &o) const { return fp == o.fp && entry == o.entry; }
};
struct MslTemplateKeyHash {
    size_t operator()(const MslTemplateKey &k) const {
        size_t h = MslFingerprintHash{}(k.fp);
        h ^= std::hash<std::string>{}(k.entry);
        return h;
    }
};
struct CachedMsl {
    std::shared_ptr<const Payload> data;
    uint64_t lastUse = 0;
};
struct CachedMslParse {
    std::shared_ptr<const std::vector<Program>> entries;
    uint64_t lastUse = 0;
};
constexpr size_t maxMslTemplates = 1024;
constexpr size_t maxMslParses = 256;
static std::mutex globalMslMutex;
static std::unordered_map<MslTemplateKey, CachedMsl, MslTemplateKeyHash> globalMslTemplates;
static uint64_t globalMslClock = 0;
static std::mutex globalMslParseMutex;
static std::unordered_map<MslFingerprint, CachedMslParse, MslFingerprintHash> globalMslParses;
static uint64_t globalMslParseClock = 0;
/* Validation dominates cold translation. Emitting the same module for different
 * source bytes is normal (comments, formatting), so a previously validated
 * module is remembered and reused. A hash bucket never decides by itself: the
 * candidate words are compared byte for byte before a result is reused, so a
 * hash collision cannot admit an unvalidated module. */
struct ValidatedModule {
    std::vector<uint32_t> words;
    spv_result_t status = SPV_ERROR_INTERNAL;
};
static uint64_t mslDigest(const uint32_t *words, size_t count) {
    uint64_t hash = 14695981039346656037ull;
    for (size_t i = 0; i < count; i++) hash = (hash ^ words[i]) * 1099511628211ull;
    return hash ^ (count * 0x9e3779b97f4a7c15ull);
}
static std::mutex validatedMutex;
static std::unordered_map<uint64_t, std::vector<ValidatedModule>> validatedModules;
static size_t validatedModuleCount = 0;
constexpr size_t maxValidatedModules = 512;
/* Returns true only for an exactly identical, previously validated module. */
static bool reuseValidation(const uint32_t *words, size_t count) {
    std::lock_guard lock(validatedMutex);
    auto found = validatedModules.find(mslDigest(words, count));
    if (found == validatedModules.end()) return false;
    for (const auto &entry : found->second)
        if (entry.words.size() == count && !memcmp(entry.words.data(), words, count * 4))
            return entry.status == SPV_SUCCESS;
    return false;
}
static void rememberValidation(const uint32_t *words, size_t count, spv_result_t status) {
    std::lock_guard lock(validatedMutex);
    if (validatedModuleCount >= maxValidatedModules) {
        validatedModules.clear();
        validatedModuleCount = 0;
    }
    validatedModules[mslDigest(words, count)].push_back(
        ValidatedModule{std::vector<uint32_t>(words, words + count), status});
    validatedModuleCount++;
}
static spv_result_t validateMsl(const uint32_t *words, size_t count, std::string *error,
                                uint32_t *reused = nullptr) {
    /* Contexts are pooled rather than created per call or per thread: creation
     * is expensive, and a shared pool keeps concurrent validation parallel
     * without paying that cost for every worker thread. */
    static std::mutex contextMutex;
    static std::vector<spv_context> contextPool;
    spv_context context = nullptr;
    {
        std::lock_guard lock(contextMutex);
        if (!contextPool.empty()) {
            context = contextPool.back();
            contextPool.pop_back();
        } else {
            context = spvContextCreate(SPV_ENV_VULKAN_1_0);
        }
    }
    if (!context) {
        if (error)
            *error = "SPIR-V validator context unavailable";
        return SPV_ERROR_INTERNAL;
    }
    struct Release {
        spv_context value;
        ~Release() {
            std::lock_guard lock(contextMutex);
            contextPool.push_back(value);
        }
    } release{context};
    if (reused) *reused = 0;
    if (count && reuseValidation(words, count)) {
        if (reused) *reused = 1;
        return SPV_SUCCESS;
    }
    spv_diagnostic d = nullptr;
    spv_const_binary_t binary{words, count};
    auto status = spvValidate(context, &binary, &d);
    if (error)
        *error = d ? d->error : "SPIR-V validation failed";
    if (d)
        spvDiagnosticDestroy(d);
    if (count) rememberValidation(words, count, status);
    return status;
}
struct mine_msl_library {
    uint32_t language=MINE_MSL_LANGUAGE_1_2;
    std::shared_ptr<const std::vector<Program>> entries;
    mine_msl_metrics metrics{};
    std::mutex mutex;
    std::map<std::string, std::shared_ptr<const Payload>> cache;
    MslFingerprint fingerprint;
};
extern "C" int mine_msl_parse_library_options(const void *source,size_t length,const mine_msl_source_options *options,
                                              mine_msl_library **out,char *diagnostic,size_t capacity) {
    if (diagnostic && capacity)
        diagnostic[0] = 0;
    if (out)
        *out = nullptr;
    try {
        if (!source || !length || length > 1024 * 1024 || !out)
            throw Error(MINE_MSL_INVALID, "invalid source/output");
        if(!options||options->struct_size!=sizeof(*options)||options->reserved||options->fast_math_enabled>1)
            throw Error(MINE_MSL_INVALID,"invalid source compile-options ABI");
        if(options->language_version!=MINE_MSL_LANGUAGE_1_2&&options->language_version!=MINE_MSL_LANGUAGE_2_0)
            throw Error(MINE_MSL_UNSUPPORTED,"unsupported MSL language version; implemented contexts are 1.2 and 2.0");
        auto start = Clock::now();
        auto lib = std::make_unique<mine_msl_library>();
        lib->language=options->language_version;
        // Keyed by complete source bytes plus language/fast-math options, matching
        // AIR fingerprints. AST and SPIR-V payloads only; no device objects.
        lib->fingerprint=hash_msl(source,length,options->language_version,options->fast_math_enabled);
        {
            std::lock_guard<std::mutex> parsed(globalMslParseMutex);
            auto hit = globalMslParses.find(lib->fingerprint);
            if (hit != globalMslParses.end()) {
                hit->second.lastUse = ++globalMslParseClock;
                lib->entries = hit->second.entries;
                lib->metrics.parse_ns = elapsed(start);
                lib->metrics.cache_hit = 1;
                *out = lib.release();
                return MINE_MSL_OK;
            }
        }
        const char *text = static_cast<const char *>(source);
        if (std::memchr(text, 0, length)) throw Error(MINE_MSL_INVALID, "embedded NUL in Metal source");
        // Programs without directives use the same typed parser without initializing Clang.
        // Backslashes can introduce line splices, and %: is the alternate spelling of #.
        auto tokens = std::memchr(text, '#', length) || std::memchr(text, '\\', length) ||
                      std::string_view(text, length).find("%:") != std::string_view::npos
            ? mine::msl::preprocess(text, length, options->language_version)
            : lex(text, length, options->language_version);
        auto entries = std::make_shared<std::vector<Program>>(
            Parser(std::move(tokens), options->fast_math_enabled).parse());
        lib->entries = entries;
        lib->metrics.parse_ns = elapsed(start);
        {
            std::lock_guard<std::mutex> parsed(globalMslParseMutex);
            auto found = globalMslParses.find(lib->fingerprint);
            if (found != globalMslParses.end()) {
                found->second.lastUse = ++globalMslParseClock;
            } else {
                while (globalMslParses.size() >= maxMslParses) {
                    auto oldest = std::min_element(globalMslParses.begin(), globalMslParses.end(),
                                                   [](const auto &a, const auto &b) { return a.second.lastUse < b.second.lastUse; });
                    globalMslParses.erase(oldest);
                }
                globalMslParses.emplace(lib->fingerprint, CachedMslParse{entries, ++globalMslParseClock});
            }
        }
        *out = lib.release();
        return MINE_MSL_OK;
    } catch (const Error &e) {
        if (diagnostic && capacity)
            snprintf(diagnostic, capacity, "%s", e.what());
        return e.code;
    } catch (const std::exception &e) {
        if (diagnostic && capacity)
            snprintf(diagnostic, capacity, "%s", e.what());
        return MINE_MSL_INTERNAL;
    }
}
extern "C" int mine_msl_parse_library(const void *source,size_t length,mine_msl_library **out,char *diagnostic,size_t capacity) {
    mine_msl_source_options options{sizeof(options),MINE_MSL_LANGUAGE_1_2,1,0};
    return mine_msl_parse_library_options(source,length,&options,out,diagnostic,capacity);
}
extern "C" uint32_t mine_msl_library_language_version(const mine_msl_library *library) {
    return library?library->language:0;
}
static FunctionConstants bindFunctionConstants(const Program &program, const mine_shader_constant *values, size_t count) {
    std::map<uint32_t, const mine_shader_constant *> byIndex;
    std::map<std::string, const mine_shader_constant *, std::less<>> byName;
    for (size_t i = 0; i < count; ++i) {
        const auto &value = values[i];
        const auto size = mine_shader_constant_type_size(value.data_type);
        const bool named = value.flags & MINE_SHADER_CONSTANT_NAMED;
        if (value.struct_size != sizeof(value) || value.abi_version != MINE_SHADER_CONSTANT_ABI ||
            (value.flags & ~MINE_SHADER_CONSTANT_NAMED) || value.reserved[0] || value.reserved[1] ||
            !size || value.byte_count != size ||
            (named && (!value.name[0] || !std::memchr(value.name, 0, sizeof(value.name)))) ||
            (!named && value.index > 65535))
            throw Error(MINE_MSL_INVALID, "invalid typed function constant");
        if (named) byName[value.name] = &value;
        else byIndex[value.index] = &value;
    }
    FunctionConstants result;
    for (const auto &[name, declared] : program.constants) {
        if (!declared.index) continue;
        const mine_shader_constant *supplied = nullptr;
        if (auto indexed = byIndex.find(*declared.index); indexed != byIndex.end())
            supplied = indexed->second;
        else if (auto named = byName.find(name); named != byName.end())
            supplied = named->second;
        if (!supplied) continue;
        const uint32_t expected = declared.type == boolType ? 53 : metalDataType(declared.type);
        if (supplied->data_type != expected)
            throw Error(MINE_MSL_INVALID, "function constant type mismatch for '" + name + "'");
        uint32_t word = 0;
        std::memcpy(&word, supplied->value, supplied->byte_count);
        result.emplace(name, declared.type == boolType ? uint32_t(word != 0) : word);
    }
    return result;
}
extern "C" int mine_msl_compile_stage_with_constants(
    mine_msl_library *lib, const char *entry, const mine_msl_options *o,
    const mine_shader_constant *values, size_t count, mine_msl_module **out, char *diagnostic, size_t capacity) {
    if (diagnostic && capacity)
        diagnostic[0] = 0;
    if (out)
        *out = nullptr;
    try {
        if (!lib || !entry || !o || o->struct_size != sizeof(*o) || o->flags || o->reserved || !out ||
            (count && !values) || count > SIZE_MAX / sizeof(*values))
            throw Error(MINE_MSL_INVALID, "invalid library/entry/options/output");
        const Program *ast = nullptr;
        for (auto &f : *lib->entries)
            if (f.entry == entry)
                ast = &f;
        if (!ast || o->stage != ast->stage)
            throw Error(MINE_MSL_INVALID, "entry missing or stage mismatch");
        auto bindings = bindFunctionConstants(*ast, values, count);
        MslTemplateKey key{lib->fingerprint, entry};
        const bool localCache = bindings.empty();
        if (!localCache) {
            key.entry.push_back('\0');
            for (const auto &[name, word] : bindings) {
                uint32_t index = *ast->constants.at(name).index;
                key.entry.append(reinterpret_cast<const char *>(&index), sizeof(index));
                key.entry.append(reinterpret_cast<const char *>(&word), sizeof(word));
            }
        }
        auto m = std::make_unique<mine_msl_module>();
        m->metrics.parse_ns = lib->metrics.parse_ns;
        /* Cache lookup holds the library lock only for the map operation. Code
         * generation and SPIR-V validation run outside it, so translations of
         * different entries of one library proceed in parallel. The immutable
         * AST is read-only and shared. */
        {
            std::lock_guard<std::mutex> lock(lib->mutex);
            std::shared_ptr<const Payload> cached;
            if (localCache) {
                auto hit = lib->cache.find(entry);
                if (hit != lib->cache.end()) cached = hit->second;
            }
            if (!cached) {
                std::lock_guard<std::mutex> global(globalMslMutex);
                auto shared = globalMslTemplates.find(key);
                if (shared != globalMslTemplates.end()) {
                    shared->second.lastUse = ++globalMslClock;
                    cached = shared->second.data;
                    if (localCache) lib->cache.emplace(entry, cached);
                }
            }
            if (cached) {
                m->data = std::move(cached);
                m->metrics.cache_hit = 1;
                *out = m.release();
                return MINE_MSL_OK;
            }
        }
        auto start = Clock::now();
        auto emitted = Emitter(*ast, bindings).emit();
        m->metrics.lower_emit_ns = elapsed(start);
        start = Clock::now();
        std::string error;
        uint32_t reusedValidation = 0;
        auto status = validateMsl(emitted.words.data(), emitted.words.size(), &error, &reusedValidation);
        if (status != SPV_SUCCESS)
            throw Error(MINE_MSL_SPIRV_INVALID, error);
        /* Reused-validation time is reported honestly in the same field. */
        m->metrics.validate_ns = elapsed(start);
        m->metrics.reserved = reusedValidation;
        auto data = std::make_shared<Payload>();
        data->words = std::move(emitted.words);
        data->resources = std::move(emitted.resources);
        data->attributes = std::move(emitted.attributes);
        data->varyings = std::move(emitted.varyings);
        data->arguments=std::move(emitted.arguments);
        data->argumentMembers=std::move(emitted.argumentMembers);
        data->computeResources=std::move(emitted.computeResources);
        data->computeRequirements=emitted.computeRequirements;
        data->entry = entry;
        m->data = data;
        {
            /* Publish one immutable module per effective set of constants.
             * Specializations use the bounded global cache. */
            std::lock_guard<std::mutex> lock(lib->mutex);
            if (localCache) {
                auto cached = lib->cache.find(entry);
                if (cached != lib->cache.end()) {
                    m->data = cached->second;
                    m->metrics.cache_hit = 1;
                    *out = m.release();
                    return MINE_MSL_OK;
                }
            }
            std::lock_guard<std::mutex> global(globalMslMutex);
            auto found = globalMslTemplates.find(key);
            if (found != globalMslTemplates.end()) {
                found->second.lastUse = ++globalMslClock;
                m->data = found->second.data;
                m->metrics.cache_hit = 1;
            } else {
                while (globalMslTemplates.size() >= maxMslTemplates) {
                    auto oldest = std::min_element(globalMslTemplates.begin(), globalMslTemplates.end(),
                                                   [](const auto &a, const auto &b) { return a.second.lastUse < b.second.lastUse; });
                    globalMslTemplates.erase(oldest);
                }
                globalMslTemplates.emplace(std::move(key), CachedMsl{data, ++globalMslClock});
            }
            if (localCache) lib->cache.emplace(entry, m->data);
        }
        *out = m.release();
        return MINE_MSL_OK;
    } catch (const Error &e) {
        if (diagnostic && capacity)
            snprintf(diagnostic, capacity, "%s", e.what());
        return e.code;
    } catch (const std::exception &e) {
        if (diagnostic && capacity)
            snprintf(diagnostic, capacity, "%s", e.what());
        return MINE_MSL_INTERNAL;
    }
}
extern "C" int mine_msl_compile_stage(mine_msl_library *lib, const char *entry,
                                      const mine_msl_options *options, mine_msl_module **out,
                                      char *diagnostic, size_t capacity) {
    return mine_msl_compile_stage_with_constants(lib, entry, options, nullptr, 0, out, diagnostic, capacity);
}
extern "C" size_t mine_msl_library_entry_count(const mine_msl_library *l) {
    return l && l->entries ? l->entries->size() : 0;
}
extern "C" const char *mine_msl_library_entry_name(const mine_msl_library *l, size_t i) {
    return l && l->entries && i < l->entries->size() ? (*l->entries)[i].entry.c_str() : nullptr;
}
extern "C" int mine_msl_library_entry_stage(const mine_msl_library *l, size_t i) {
    return l && l->entries && i < l->entries->size() ? int((*l->entries)[i].stage) : -1;
}
extern "C" int mine_msl_library_entry_has_function_constants(const mine_msl_library *library, size_t entry) {
    if (!library || !library->entries || entry >= library->entries->size()) return 0;
    const auto &constants = (*library->entries)[entry].constants;
    return std::any_of(constants.begin(), constants.end(), [](const auto &constant) { return constant.second.index.has_value(); });
}
extern "C" mine_msl_metrics mine_msl_library_metrics(const mine_msl_library *l) {
    return l ? l->metrics : mine_msl_metrics{};
}
extern "C" void mine_msl_library_destroy(mine_msl_library *l) {
    delete l;
}
extern "C" const uint32_t *mine_msl_module_words(const mine_msl_module *m, size_t *n) {
    if (n)
        *n = m ? m->data->words.size() : 0;
    return m ? m->data->words.data() : nullptr;
}
extern "C" const mine_msl_resource *mine_msl_module_resources(const mine_msl_module *m, size_t *n) {
    if (n)
        *n = m ? m->data->resources.size() : 0;
    return m ? m->data->resources.data() : nullptr;
}
extern "C" const mine_air_resource *mine_msl_module_compute_resources(const mine_msl_module *m,size_t *n) {
    if (n) *n=m ? m->data->computeResources.size() : 0;
    return m ? m->data->computeResources.data() : nullptr;
}
extern "C" uint32_t mine_msl_module_compute_requirements(const mine_msl_module *m) {
    return m ? m->data->computeRequirements : 0;
}
extern "C" const mine_shader_input_attribute *mine_msl_module_input_attributes(const mine_msl_module *m, size_t *n) {
    if (n)
        *n=m?m->data->attributes.size():0;
    return m?m->data->attributes.data():nullptr;
}
extern "C" const mine_msl_varying *mine_msl_module_varyings(const mine_msl_module *m,size_t *n) {
    if (n) *n=m?m->data->varyings.size():0;
    return m?m->data->varyings.data():nullptr;
}
extern "C" const mine_shader_argument *mine_msl_module_arguments(const mine_msl_module *m,size_t *n) {
    if (n) *n=m?m->data->arguments.size():0;
    return m?m->data->arguments.data():nullptr;
}
extern "C" const mine_shader_member *mine_msl_module_argument_members(const mine_msl_module *m,size_t index,size_t *n) {
    const auto *members=m&&index<m->data->argumentMembers.size()?&m->data->argumentMembers[index]:nullptr;
    if (n) *n=members?members->size():0;
    return members?members->data():nullptr;
}
extern "C" const char *mine_msl_module_entry(const mine_msl_module *m) {
    return m ? m->data->entry.c_str() : nullptr;
}
extern "C" mine_msl_metrics mine_msl_module_metrics(const mine_msl_module *m) {
    return m ? m->metrics : mine_msl_metrics{};
}
extern "C" void mine_msl_module_destroy(mine_msl_module *m) {
    delete m;
}
