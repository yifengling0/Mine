// SPDX-License-Identifier: MIT
#include "../loader/common.hpp"
#include "cpu.hpp"
#include <EGL/egl.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <algorithm>
#include <cstring>
#include <limits>
#include <tuple>
#include <type_traits>

namespace mine {
uintptr_t opengl_symbol(const std::string &);
}
namespace mine::arm64 {
namespace {
// Apple uses independent integer and FP register banks and naturally aligned,
// tightly packed stack arguments once either bank overflows.
struct Arguments {
    Cpu &cpu;
    State &state;
    unsigned integer = 0, vector = 0;
    uint64_t stack = state.sp;

    template <class T> T next() {
        static_assert(std::is_arithmetic_v<T>);
        if constexpr (std::is_floating_point_v<T>) {
            if (vector < 8) {
                T value;
                std::memcpy(&value, &state.v[vector++][0], sizeof(value));
                return value;
            }
        } else if (integer < 8)
            return static_cast<T>(state.x[integer++]);
        T value;
        stack = (stack + alignof(T) - 1) & ~(uint64_t(alignof(T)) - 1);
        cpu.read(stack, &value, sizeof(value));
        stack += sizeof(value);
        return value;
    }
};

enum class Entry {
#define MINE_GL(ret, name, params, args) name,
#include "../../sdk/include/mine/gl_functions.def"
#undef MINE_GL
};
template <Entry> struct Signature;
#define MINE_GL(ret, name, params, args)                                                           \
    template <> struct Signature<Entry::name> {                                                    \
        using Fn = ret(*) params;                                                                  \
        static constexpr const char *symbol = #name;                                               \
    };
#include "../../sdk/include/mine/gl_functions.def"
#undef MINE_GL

template <Entry id> auto native() {
    using Lookup = void *(*)(const char *);
    static const auto lookup = reinterpret_cast<Lookup>(opengl_symbol("_mine_host_gl_proc"));
    auto fn = reinterpret_cast<typename Signature<id>::Fn>(lookup(Signature<id>::symbol));
    if (!fn)
        throw Error("arm64_gl_context",
                    std::string("OpenGL entry unavailable: ") + Signature<id>::symbol);
    return fn;
}

template <class R, class... T> constexpr bool scalar(R (*)(T...)) {
    return (std::is_void_v<R> || std::is_arithmetic_v<R>) && (std::is_arithmetic_v<T> && ...);
}
template <class R, class... T> void invoke(R (*fn)(T...), Cpu &cpu, State &s) {
    [[maybe_unused]] Arguments args{cpu, s};
    std::tuple<T...> values{args.next<T>()...};
    if constexpr (std::is_void_v<R>)
        std::apply(fn, values);
    else
        s.x[0] = static_cast<uint64_t>(std::apply(fn, values));
}

template <class T> T *array(Cpu &cpu, uint64_t address, uint64_t count) {
    if (!count || !address)
        return nullptr;
    if (count > SIZE_MAX / sizeof(T))
        throw Error("arm64_gl_range", "OpenGL array size overflow", "runtime");
    if constexpr (std::is_const_v<T>)
        return static_cast<T *>(cpu.readable(address, size_t(count) * sizeof(T)));
    else
        return static_cast<T *>(cpu.writable(address, size_t(count) * sizeof(T)));
}
GLint stateInteger(GLenum name) {
    // The public dispatch entry already made the current CGL context active.
    // These internal state reads must not trigger another video command.
    static auto get =
        reinterpret_cast<void (*)(GLenum, GLint *)>(eglGetProcAddress("glGetIntegerv"));
    GLint value = 0;
    get(name, &value);
    return value;
}
size_t stateElements(GLenum name) {
    switch (name) {
    case GL_MODELVIEW_MATRIX:
    case GL_PROJECTION_MATRIX:
    case GL_TEXTURE_MATRIX:
    case GL_COLOR_MATRIX:
    case GL_TRANSPOSE_MODELVIEW_MATRIX:
    case GL_TRANSPOSE_PROJECTION_MATRIX:
    case GL_TRANSPOSE_TEXTURE_MATRIX:
    case GL_TRANSPOSE_COLOR_MATRIX:
        return 16;
    case GL_VIEWPORT:
    case GL_SCISSOR_BOX:
    case GL_COLOR_CLEAR_VALUE:
    case GL_COLOR_WRITEMASK:
    case GL_CURRENT_COLOR:
    case GL_CURRENT_RASTER_COLOR:
    case GL_CURRENT_RASTER_POSITION:
    case GL_CURRENT_RASTER_TEXTURE_COORDS:
    case GL_CURRENT_TEXTURE_COORDS:
    case GL_BLEND_COLOR:
    case GL_FOG_COLOR:
    case GL_LIGHT_MODEL_AMBIENT:
    case GL_ACCUM_CLEAR_VALUE:
    case GL_MAP2_GRID_DOMAIN:
        return 4;
    case GL_CURRENT_NORMAL:
    case GL_POINT_DISTANCE_ATTENUATION:
        return 3;
    case GL_MAX_VIEWPORT_DIMS:
    case GL_DEPTH_RANGE:
    case GL_POLYGON_MODE:
    case GL_ALIASED_POINT_SIZE_RANGE:
    case GL_ALIASED_LINE_WIDTH_RANGE:
    case GL_LINE_WIDTH_RANGE:
    case GL_POINT_SIZE_RANGE:
    case GL_MAP1_GRID_DOMAIN:
    case GL_MAP2_GRID_SEGMENTS:
        return 2;
    case GL_COMPRESSED_TEXTURE_FORMATS:
        return std::max(0, stateInteger(GL_NUM_COMPRESSED_TEXTURE_FORMATS));
    case GL_PROGRAM_BINARY_FORMATS:
        return std::max(0, stateInteger(GL_NUM_PROGRAM_BINARY_FORMATS));
    case GL_SHADER_BINARY_FORMATS:
        return std::max(0, stateInteger(GL_NUM_SHADER_BINARY_FORMATS));
    default:
        return 1;
    }
}
template <class T> void readState(Cpu &cpu, State &s, void (*fn)(GLenum, T *)) {
    const GLenum name = s.x[0];
    size_t count = stateElements(name);
    if (!count || !s.x[1])
        return;
    auto *dest = array<T>(cpu, s.x[1], count);
    // Extended state tokens may produce a vector. Keep native output isolated
    // from the guest allocation even for a token currently treated as scalar.
    if (count <= 16) {
        std::array<T, 16> values{};
        std::copy_n(dest, count, values.data());
        fn(name, values.data());
        std::copy_n(values.data(), count, dest);
    } else
        fn(name, dest);
}

size_t product(size_t a, size_t b) {
    if (a && b > SIZE_MAX / a)
        throw Error("arm64_gl_range", "OpenGL image dimensions overflow", "runtime");
    return a * b;
}
size_t sum(size_t a, size_t b) {
    if (b > SIZE_MAX - a)
        throw Error("arm64_gl_range", "OpenGL image stride overflow", "runtime");
    return a + b;
}
size_t texelBytes(GLenum format, GLenum type) {
    unsigned components;
    switch (format) {
    case GL_RED:
    case GL_GREEN:
    case GL_BLUE:
    case GL_ALPHA:
    case GL_RED_INTEGER:
    case GL_LUMINANCE:
    case GL_DEPTH_COMPONENT:
    case GL_STENCIL_INDEX:
        components = 1;
        break;
    case GL_RG:
    case GL_RG_INTEGER:
    case GL_LUMINANCE_ALPHA:
        components = 2;
        break;
    case GL_RGB:
    case GL_BGR:
    case GL_RGB_INTEGER:
    case GL_BGR_INTEGER:
        components = 3;
        break;
    case GL_RGBA:
    case GL_BGRA:
    case GL_RGBA_INTEGER:
    case GL_BGRA_INTEGER:
        components = 4;
        break;
    case GL_DEPTH_STENCIL:
        components = 1;
        break;
    default:
        return 0;
    }
    switch (type) {
    case GL_BYTE:
    case GL_UNSIGNED_BYTE:
        return components;
    case GL_SHORT:
    case GL_UNSIGNED_SHORT:
    case GL_HALF_FLOAT:
        return components * 2;
    case GL_INT:
    case GL_UNSIGNED_INT:
    case GL_FLOAT:
        return components * 4;
    case GL_UNSIGNED_BYTE_3_3_2:
    case GL_UNSIGNED_BYTE_2_3_3_REV:
        return 1;
    case GL_UNSIGNED_SHORT_5_6_5:
    case GL_UNSIGNED_SHORT_5_6_5_REV:
    case GL_UNSIGNED_SHORT_4_4_4_4:
    case GL_UNSIGNED_SHORT_4_4_4_4_REV:
    case GL_UNSIGNED_SHORT_5_5_5_1:
    case GL_UNSIGNED_SHORT_1_5_5_5_REV:
        return 2;
    case GL_UNSIGNED_INT_8_8_8_8:
    case GL_UNSIGNED_INT_8_8_8_8_REV:
    case GL_UNSIGNED_INT_10_10_10_2:
    case GL_UNSIGNED_INT_2_10_10_10_REV:
    case GL_UNSIGNED_INT_24_8:
    case GL_UNSIGNED_INT_10F_11F_11F_REV:
    case GL_UNSIGNED_INT_5_9_9_9_REV:
        return 4;
    case GL_FLOAT_32_UNSIGNED_INT_24_8_REV:
        return 8;
    default:
        return 0;
    }
}
void *pixels(Cpu &cpu, bool pack, uint64_t address, GLsizei w, GLsizei h, GLenum format,
             GLenum type) {
    if (stateInteger(pack ? GL_PIXEL_PACK_BUFFER_BINDING : GL_PIXEL_UNPACK_BUFFER_BINDING))
        return reinterpret_cast<void *>(address); // byte offset into the bound GL buffer
    if (!address || w <= 0 || h <= 0)
        return nullptr;
    const auto element = texelBytes(format, type);
    if (!element)
        throw Error("arm64_gl_pixel_format", "Unsupported OpenGL client pixel format or type");
    auto alignment = std::max(1, stateInteger(pack ? GL_PACK_ALIGNMENT : GL_UNPACK_ALIGNMENT));
    auto rowLength = stateInteger(pack ? GL_PACK_ROW_LENGTH : GL_UNPACK_ROW_LENGTH);
    auto rows = std::max(0, stateInteger(pack ? GL_PACK_SKIP_ROWS : GL_UNPACK_SKIP_ROWS));
    auto columns = std::max(0, stateInteger(pack ? GL_PACK_SKIP_PIXELS : GL_UNPACK_SKIP_PIXELS));
    size_t row = product(rowLength > 0 ? rowLength : w, element);
    size_t stride = sum(row, alignment - 1) & ~(size_t(alignment) - 1);
    size_t size = sum(product(sum(rows, h - 1), stride), product(sum(columns, w), element));
    return pack ? cpu.writable(address, size) : const_cast<void *>(cpu.readable(address, size));
}
void shaderSource(Cpu &cpu, State &s,
                  void (*fn)(GLuint, GLsizei, const GLchar *const *, const GLint *)) {
    GLsizei count = s.x[1];
    if (count <= 0) {
        fn(s.x[0], count, nullptr, nullptr);
        return;
    }
    auto pointers = array<const uint64_t>(cpu, s.x[2], count);
    if (!pointers)
        return;
    auto lengths = array<const GLint>(cpu, s.x[3], count);
    std::vector<const GLchar *> strings(count);
    for (int i = 0; i < count; ++i) {
        if (!pointers[i])
            return;
        strings[i] = lengths && lengths[i] >= 0
                         ? array<const GLchar>(cpu, pointers[i], std::max(1, lengths[i]))
                         : cpu.cString(pointers[i]).data();
    }
    fn(s.x[0], count, strings.data(), lengths);
}

template <class T>
void uniforms(Cpu &cpu, State &s, unsigned values, void (*fn)(GLint, GLsizei, const T *)) {
    const GLsizei count = s.x[1];
    fn(s.x[0], count, array<const T>(cpu, s.x[2], uint64_t(std::max(0, count)) * values));
}
void matrix(Cpu &cpu, State &s, unsigned values,
            void (*fn)(GLint, GLsizei, GLboolean, const GLfloat *)) {
    const GLsizei count = s.x[1];
    fn(s.x[0], count, s.x[2],
       array<const GLfloat>(cpu, s.x[3], uint64_t(std::max(0, count)) * values));
}
const void *indices(Cpu &cpu, uint64_t address, GLsizei count, GLenum type) {
    if (stateInteger(GL_ELEMENT_ARRAY_BUFFER_BINDING))
        return reinterpret_cast<const void *>(address);
    size_t bytes = type == GL_UNSIGNED_BYTE    ? 1
                   : type == GL_UNSIGNED_SHORT ? 2
                   : type == GL_UNSIGNED_INT   ? 4
                                               : 0;
    return count > 0 ? array<const GLubyte>(cpu, address, uint64_t(count) * bytes) : nullptr;
}
const void *vertexOffset(uint64_t address) {
    if (!address || stateInteger(GL_ARRAY_BUFFER_BINDING))
        return reinterpret_cast<const void *>(address);
    throw Error("arm64_gl_array",
                "Unbuffered OpenGL vertex array requires a draw-time client range");
}

template <Entry id> Cpu::HostCall entry() {
    using enum Entry;
    using Fn = typename Signature<id>::Fn;
    if constexpr (id == glFenceSync)
        return [](Cpu &cpu, State &s) {
            auto fence = native<id>()(s.x[0], s.x[1]);
            s.x[0] = cpu.storeGraphicsSync(reinterpret_cast<uintptr_t>(fence));
        };
    else if constexpr (id == glDeleteSync || id == glWaitSync || id == glClientWaitSync ||
                       id == glGetSynciv)
        return [](Cpu &cpu, State &s) {
            auto sync = reinterpret_cast<GLsync>(cpu.graphicsSync(s.x[0], id == glDeleteSync));
            if constexpr (id == glDeleteSync)
                native<id>()(sync);
            else if constexpr (id == glWaitSync)
                native<id>()(sync, s.x[1], s.x[2]);
            else if constexpr (id == glClientWaitSync)
                s.x[0] = native<id>()(sync, s.x[1], s.x[2]);
            else {
                GLsizei n = s.x[2];
                native<id>()(sync, s.x[1], n, array<GLsizei>(cpu, s.x[3], 1),
                             array<GLint>(cpu, s.x[4], std::max(0, n)));
            }
        };
    else if constexpr (scalar(Fn{}))
        return [](Cpu &cpu, State &s) { invoke(native<id>(), cpu, s); };
    else if constexpr (id == glGetString || id == glGetStringi)
        return [](Cpu &cpu, State &s) {
            const GLubyte *result;
            if constexpr (id == glGetString)
                result = native<id>()(s.x[0]);
            else
                result = native<id>()(s.x[0], s.x[1]);
            s.x[0] = result ? cpu.internImageString(reinterpret_cast<const char *>(result)) : 0;
        };
    else if constexpr (id == glGetIntegerv || id == glGetFloatv || id == glGetDoublev ||
                       id == glGetBooleanv)
        return [](Cpu &cpu, State &s) { readState(cpu, s, native<id>()); };
    else if constexpr (id == glGetInternalformativ)
        return [](Cpu &cpu, State &s) {
            GLsizei count=s.x[3];
            native<id>()(s.x[0],s.x[1],s.x[2],count,array<GLint>(cpu,s.x[4],std::max(0,count)));
        };
    else if constexpr (id == glGenTextures || id == glGenFramebuffers || id == glGenBuffers ||
                       id == glGenProgramsARB || id == glGenRenderbuffers ||
                       id == glGenVertexArrays || id == glGenSamplers)
        return [](Cpu &cpu, State &s) {
            GLsizei n = s.x[0];
            native<id>()(n, array<GLuint>(cpu, s.x[1], std::max(0, n)));
        };
    else if constexpr (id == glDeleteTextures || id == glDeleteFramebuffers ||
                       id == glDeleteBuffers || id == glDeleteProgramsARB ||
                       id == glDeleteRenderbuffers || id == glDeleteVertexArrays ||
                       id == glDeleteSamplers || id == glDrawBuffers)
        return [](Cpu &cpu, State &s) {
            GLsizei n = s.x[0];
            native<id>()(n, array<const GLuint>(cpu, s.x[1], std::max(0, n)));
        };
    else if constexpr (id == glShaderSource || id == glShaderSourceARB)
        return [](Cpu &cpu, State &s) { shaderSource(cpu, s, native<id>()); };
    else if constexpr (id == glGetUniformLocation || id == glGetUniformLocationARB ||
                       id == glGetAttribLocation || id == glGetUniformBlockIndex)
        return
            [](Cpu &cpu, State &s) { s.x[0] = native<id>()(s.x[0], cpu.cString(s.x[1]).data()); };
    else if constexpr (id == glGetUniformIndices || id == glTransformFeedbackVaryings)
        return [](Cpu &cpu, State &s) {
            const GLsizei count = s.x[1];
            const auto pointers = array<const uint64_t>(cpu, s.x[2], std::max(0, count));
            std::vector<const GLchar *> names;
            if (pointers) {
                names.reserve(count);
                for (GLsizei index = 0; index < count; ++index) {
                    if (!pointers[index]) return;
                    names.push_back(cpu.cString(pointers[index]).data());
                }
            } else if (count > 0) {
                return;
            }
            if constexpr (id == glGetUniformIndices)
                native<id>()(s.x[0], count, names.data(), array<GLuint>(cpu, s.x[3], std::max(0, count)));
            else
                native<id>()(s.x[0], count, names.data(), s.x[3]);
        };
    else if constexpr (id == glBindAttribLocation || id == glBindAttribLocationARB)
        return [](Cpu &cpu, State &s) { native<id>()(s.x[0], s.x[1], cpu.cString(s.x[2]).data()); };
    else if constexpr (id == glGetProgramInfoLog || id == glGetShaderInfoLog ||
                       id == glGetInfoLogARB)
        return [](Cpu &cpu, State &s) {
            GLsizei n = s.x[1];
            native<id>()(s.x[0], n, array<GLsizei>(cpu, s.x[2], 1),
                         array<GLchar>(cpu, s.x[3], std::max(0, n)));
        };
    else if constexpr (id == glGetShaderiv || id == glGetObjectParameterivARB ||
                       id == glGetProgramiv || id == glGetProgramivARB)
        return [](Cpu &cpu, State &s) {
            unsigned n = id == glGetProgramiv && s.x[1] == GL_COMPUTE_WORK_GROUP_SIZE ? 3 : 1;
            native<id>()(s.x[0], s.x[1], array<GLint>(cpu, s.x[2], n));
        };
    else if constexpr (id == glGetTexLevelParameteriv ||
                       id == glGetFramebufferAttachmentParameteriv)
        return [](Cpu &cpu, State &s) {
            native<id>()(s.x[0], s.x[1], s.x[2], array<GLint>(cpu, s.x[3], 1));
        };
    else if constexpr (id == glGetTexParameteriv)
        return [](Cpu &cpu, State &s) {
            unsigned n =
                (s.x[1] == GL_TEXTURE_BORDER_COLOR || s.x[1] == GL_TEXTURE_SWIZZLE_RGBA) ? 4 : 1;
            native<id>()(s.x[0], s.x[1], array<GLint>(cpu, s.x[2], n));
        };
    else if constexpr (id == glGetAttachedShaders || id == glGetAttachedObjectsARB)
        return [](Cpu &cpu, State &s) {
            GLsizei n = s.x[1];
            native<id>()(s.x[0], n, array<GLsizei>(cpu, s.x[2], 1),
                         array<GLuint>(cpu, s.x[3], std::max(0, n)));
        };
    else if constexpr (id == glGetActiveAttrib || id == glGetActiveUniform)
        return [](Cpu &cpu, State &s) {
            GLsizei n = s.x[2];
            native<id>()(s.x[0], s.x[1], n, array<GLsizei>(cpu, s.x[3], 1),
                         array<GLint>(cpu, s.x[4], 1), array<GLenum>(cpu, s.x[5], 1),
                         array<GLchar>(cpu, s.x[6], std::max(0, n)));
        };
    else if constexpr (id == glUniform1fv || id == glUniform1iv || id == glUniform1uiv)
        return [](Cpu &cpu, State &s) { uniforms(cpu, s, 1, native<id>()); };
    else if constexpr (id == glUniform2fv || id == glUniform2iv || id == glUniform2uiv)
        return [](Cpu &cpu, State &s) { uniforms(cpu, s, 2, native<id>()); };
    else if constexpr (id == glUniform3fv || id == glUniform3iv || id == glUniform3uiv)
        return [](Cpu &cpu, State &s) { uniforms(cpu, s, 3, native<id>()); };
    else if constexpr (id == glUniform4fv || id == glUniform4iv || id == glUniform4uiv)
        return [](Cpu &cpu, State &s) { uniforms(cpu, s, 4, native<id>()); };
    else if constexpr (id == glUniformMatrix2fv || id == glUniformMatrix3fv ||
                       id == glUniformMatrix4fv || id == glUniformMatrix2x3fv)
        return [](Cpu &cpu, State &s) {
            matrix(cpu, s,
                   id == glUniformMatrix2fv   ? 4
                   : id == glUniformMatrix3fv ? 9
                   : id == glUniformMatrix4fv ? 16
                                              : 6,
                   native<id>());
        };
    else if constexpr (id == glBufferData || id == glBufferStorage)
        return [](Cpu &cpu, State &s) {
            GLsizeiptr size = s.x[1];
            native<id>()(s.x[0], size,
                         array<const GLubyte>(cpu, s.x[2], std::max<GLsizeiptr>(0, size)), s.x[3]);
        };
    else if constexpr (id == glBufferSubData || id == glProgramStringARB || id == glProgramBinary)
        return [](Cpu &cpu, State &s) {
            if constexpr (id == glProgramBinary) {
                GLsizei size = s.x[3];
                native<id>()(s.x[0], s.x[1], array<const GLubyte>(cpu, s.x[2], std::max(0, size)),
                             size);
            } else {
                GLsizeiptr size = id == glProgramStringARB ? int32_t(s.x[2]) : GLsizeiptr(s.x[2]);
                native<id>()(s.x[0], s.x[1], size,
                             array<const GLubyte>(cpu, s.x[3], std::max<GLsizeiptr>(0, size)));
            }
        };
    else if constexpr (id == glReadPixels)
        return [](Cpu &cpu, State &s) {
            auto fn = native<id>();
            fn(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5],
               pixels(cpu, true, s.x[6], s.x[2], s.x[3], s.x[4], s.x[5]));
        };
    else if constexpr (id == glTexImage2D || id == glTexSubImage2D)
        return [](Cpu &cpu, State &s) {
            uint64_t address;
            cpu.read(s.sp, &address, sizeof(address));
            auto fn = native<id>();
            auto data = pixels(cpu, false, address, s.x[id == glTexImage2D ? 3 : 4],
                               s.x[id == glTexImage2D ? 4 : 5], s.x[6], s.x[7]);
            fn(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], s.x[5], s.x[6], s.x[7], data);
        };
    else if constexpr (id == glDrawElements || id == glDrawElementsInstanced)
        return [](Cpu &cpu, State &s) {
            auto fn = native<id>();
            auto data = indices(cpu, s.x[3], s.x[1], s.x[2]);
            if constexpr (id == glDrawElements)
                fn(s.x[0], s.x[1], s.x[2], data);
            else
                fn(s.x[0], s.x[1], s.x[2], data, s.x[4]);
        };
    else if constexpr (id == glVertexAttribPointer || id == glVertexAttribIPointer)
        return [](Cpu &, State &s) {
            auto fn = native<id>();
            if constexpr (id == glVertexAttribPointer)
                fn(s.x[0], s.x[1], s.x[2], s.x[3], s.x[4], vertexOffset(s.x[5]));
            else
                fn(s.x[0], s.x[1], s.x[2], s.x[3], vertexOffset(s.x[4]));
        };
    else if constexpr (id == glVertexPointer || id == glTexCoordPointer || id == glColorPointer)
        return [](Cpu &, State &s) {
            auto fn = native<id>();
            fn(s.x[0], s.x[1], s.x[2], vertexOffset(s.x[3]));
        };
    else if constexpr (id == glColor4fv)
        return [](Cpu &cpu, State &s) { native<id>()(array<const GLfloat>(cpu, s.x[0], 4)); };
    else if constexpr (id == glVertex3dv)
        return [](Cpu &cpu, State &s) { native<id>()(array<const GLdouble>(cpu, s.x[0], 3)); };
    else if constexpr (id == glLoadMatrixd || id == glMultMatrixd || id == glMultTransposeMatrixd)
        return [](Cpu &cpu, State &s) { native<id>()(array<const GLdouble>(cpu, s.x[0], 16)); };
    else if constexpr (id == glMultMatrixf || id == glLoadMatrixf)
        return [](Cpu &cpu, State &s) { native<id>()(array<const GLfloat>(cpu, s.x[0], 16)); };
    else if constexpr (id == glProgramEnvParameter4fvARB || id == glProgramLocalParameter4fvARB)
        return [](Cpu &cpu, State &s) {
            native<id>()(s.x[0], s.x[1], array<const GLfloat>(cpu, s.x[2], 4));
        };
    else if constexpr (id == glDebugMessageInsert || id == glPushDebugGroup)
        return [](Cpu &cpu, State &s) {
            constexpr unsigned arg = id == glDebugMessageInsert ? 4 : 2;
            GLsizei n = s.x[arg];
            uint64_t p = s.x[arg + 1];
            auto text =
                n < 0 && p ? cpu.cString(p).data() : array<const GLchar>(cpu, p, std::max(0, n));
            if constexpr (id == glDebugMessageInsert)
                native<id>()(s.x[0], s.x[1], s.x[2], s.x[3], n, text);
            else
                native<id>()(s.x[0], s.x[1], n, text);
        };
    else
        return nullptr;
}
} // namespace

uint64_t Cpu::storeGraphicsSync(uintptr_t sync) {
    if (!sync)
        return 0;
    uint64_t token = process_.nextHostHandle++;
    process_.graphicsSyncs.emplace(token, sync);
    return token;
}
uintptr_t Cpu::graphicsSync(uint64_t token, bool remove) {
    auto it = process_.graphicsSyncs.find(token);
    if (it == process_.graphicsSyncs.end())
        return 0;
    uintptr_t sync = it->second;
    if (remove)
        process_.graphicsSyncs.erase(it);
    return sync;
}
Cpu::HostCall graphicsProc(std::string_view name) {
    static const std::unordered_map<std::string_view, Cpu::HostCall> entries = {
#define MINE_GL(ret, name, params, args) {#name, entry<Entry::name>()},
#include "../../sdk/include/mine/gl_functions.def"
#undef MINE_GL
    };
    auto it = entries.find(name);
    return it == entries.end() ? nullptr : it->second;
}
} // namespace mine::arm64
