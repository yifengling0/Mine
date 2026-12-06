// SPDX-License-Identifier: MIT
// Command renderer for a dedicated host EGL/OpenGL context. Geometry coverage,
// image/glyph composition, paths and backdrop groups stay in GPU attachments.
#include "ui_gpu.hpp"
#include "ui_color_effect.hpp"
#include <EGL/egl.h>
#ifdef MINE_UI_GLES
#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>
#else
#include <GL/glcorearb.h>
#endif
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>
#ifdef __OHOS__
#include <hilog/log.h>
#endif

namespace {
#ifdef MINE_UI_GLES
uint32_t swapRedBlue(uint32_t pixel) {
    return (pixel & 0xff00ff00u) | ((pixel & 0x00ff0000u) >> 16) | ((pixel & 0x000000ffu) << 16);
}
#endif

#define UI_GL_FUNCTIONS(X)                                                                         \
    X(PFNGLGETSTRINGPROC, GetString)                                                               \
    X(PFNGLGETINTEGERVPROC, GetIntegerv)                                                           \
    X(PFNGLGETERRORPROC, GetError)                                                                 \
    X(PFNGLGENFRAMEBUFFERSPROC, GenFramebuffers)                                                   \
    X(PFNGLDELETEFRAMEBUFFERSPROC, DeleteFramebuffers)                                             \
    X(PFNGLBINDFRAMEBUFFERPROC, BindFramebuffer)                                                   \
    X(PFNGLCHECKFRAMEBUFFERSTATUSPROC, CheckFramebufferStatus)                                     \
    X(PFNGLFRAMEBUFFERTEXTURE2DPROC, FramebufferTexture2D)                                         \
    X(PFNGLFRAMEBUFFERRENDERBUFFERPROC, FramebufferRenderbuffer)                                   \
    X(PFNGLBLITFRAMEBUFFERPROC, BlitFramebuffer)                                                   \
    X(PFNGLGENRENDERBUFFERSPROC, GenRenderbuffers)                                                 \
    X(PFNGLDELETERENDERBUFFERSPROC, DeleteRenderbuffers) X(                                        \
        PFNGLBINDRENDERBUFFERPROC,                                                                 \
        BindRenderbuffer) X(PFNGLRENDERBUFFERSTORAGEPROC,                                          \
                            RenderbufferStorage) X(PFNGLRENDERBUFFERSTORAGEMULTISAMPLEPROC,        \
                                                   RenderbufferStorageMultisample)                 \
        X(PFNGLGENTEXTURESPROC, GenTextures) X(PFNGLDELETETEXTURESPROC, DeleteTextures) X(         \
            PFNGLBINDTEXTUREPROC,                                                                  \
            BindTexture) X(PFNGLTEXIMAGE2DPROC,                                                    \
                           TexImage2D) X(PFNGLTEXSUBIMAGE2DPROC,                                   \
                                         TexSubImage2D) X(PFNGLTEXPARAMETERIPROC, TexParameteri)   \
            X(PFNGLPIXELSTOREIPROC, PixelStorei) X(PFNGLACTIVETEXTUREPROC, ActiveTexture) X(       \
                PFNGLCREATESHADERPROC, CreateShader) X(PFNGLDELETESHADERPROC, DeleteShader)        \
                X(PFNGLSHADERSOURCEPROC, ShaderSource) X(PFNGLCOMPILESHADERPROC, CompileShader) X( \
                    PFNGLGETSHADERIVPROC,                                                          \
                    GetShaderiv) X(PFNGLGETSHADERINFOLOGPROC,                                      \
                                   GetShaderInfoLog) X(PFNGLCREATEPROGRAMPROC,                     \
                                                       CreateProgram) X(PFNGLDELETEPROGRAMPROC,    \
                                                                        DeleteProgram)             \
                    X(PFNGLATTACHSHADERPROC, AttachShader) X(PFNGLLINKPROGRAMPROC, LinkProgram) X( \
                        PFNGLGETPROGRAMIVPROC, GetProgramiv) X(PFNGLUSEPROGRAMPROC, UseProgram)    \
                        X(PFNGLGETUNIFORMLOCATIONPROC, GetUniformLocation) X(                      \
                            PFNGLUNIFORM1IPROC, Uniform1i) X(PFNGLUNIFORM1FPROC,                   \
                                                             Uniform1f) X(PFNGLUNIFORM2FPROC,      \
                                                                          Uniform2f)               \
                            X(PFNGLUNIFORM3FPROC, Uniform3f) X(PFNGLUNIFORM4FPROC, Uniform4f) X(   \
                                PFNGLGENVERTEXARRAYSPROC,                                          \
                                GenVertexArrays) X(PFNGLDELETEVERTEXARRAYSPROC,                    \
                                                   DeleteVertexArrays) X(PFNGLBINDVERTEXARRAYPROC, \
                                                                         BindVertexArray)          \
                                X(PFNGLGENBUFFERSPROC,                                             \
                                  GenBuffers) X(PFNGLDELETEBUFFERSPROC,                            \
                                                DeleteBuffers) X(PFNGLBINDBUFFERPROC, BindBuffer)  \
                                    X(PFNGLBUFFERDATAPROC, BufferData) X(                          \
                                        PFNGLENABLEVERTEXATTRIBARRAYPROC, EnableVertexAttribArray) \
                                        X(PFNGLVERTEXATTRIBPOINTERPROC, VertexAttribPointer) X(    \
                                            PFNGLDRAWARRAYSPROC,                                   \
                                            DrawArrays) X(PFNGLVIEWPORTPROC,                       \
                                                          Viewport) X(PFNGLSCISSORPROC, Scissor)   \
                                            X(PFNGLENABLEPROC,                                     \
                                              Enable) X(PFNGLDISABLEPROC,                          \
                                                        Disable) X(PFNGLBLENDFUNCPROC, BlendFunc)  \
                                                X(PFNGLBLENDEQUATIONPROC,                          \
                                                  BlendEquation) X(PFNGLCOLORMASKPROC, ColorMask)  \
                                                    X(PFNGLSTENCILMASKPROC, StencilMask) X(        \
                                                        PFNGLSTENCILFUNCPROC, StencilFunc)         \
                                                        X(PFNGLSTENCILOPPROC,                      \
                                                          StencilOp) X(PFNGLSTENCILOPSEPARATEPROC, \
                                                                       StencilOpSeparate)          \
                                                            X(PFNGLCLEARSTENCILPROC, ClearStencil) \
                                                                X(PFNGLCLEARCOLORPROC, ClearColor) \
                                                                    X(PFNGLCLEARPROC, Clear)       \
                                                                        X(PFNGLREADPIXELSPROC,     \
                                                                          ReadPixels)
struct GL {
#ifdef MINE_UI_GLES
    PFNGLMULTIDRAWARRAYSEXTPROC MultiDrawArrays = nullptr;
    using UniformDouble = void (*)(GLint, GLsizei, const double *);
    UniformDouble Uniform3dv = nullptr;
    UniformDouble Uniform2dv = nullptr;
#else
    PFNGLMULTIDRAWARRAYSPROC MultiDrawArrays = nullptr;
    PFNGLUNIFORM3DVPROC Uniform3dv = nullptr;
    PFNGLUNIFORM2DVPROC Uniform2dv = nullptr;
#endif
    PFNGLTEXBUFFERPROC TexBuffer = nullptr;
#define DECLARE(type, name) type name = nullptr;
    UI_GL_FUNCTIONS(DECLARE)
#undef DECLARE
    bool load() {
#ifndef MINE_UI_GLES
        MultiDrawArrays = reinterpret_cast<PFNGLMULTIDRAWARRAYSPROC>(eglGetProcAddress("glMultiDrawArrays"));
        Uniform3dv = reinterpret_cast<PFNGLUNIFORM3DVPROC>(eglGetProcAddress("glUniform3dv"));
        Uniform2dv = reinterpret_cast<PFNGLUNIFORM2DVPROC>(eglGetProcAddress("glUniform2dv"));
#endif
        TexBuffer = reinterpret_cast<PFNGLTEXBUFFERPROC>(eglGetProcAddress("glTexBuffer"));
#define LOAD(type, name)                                                                           \
    name = reinterpret_cast<type>(eglGetProcAddress("gl" #name));                                  \
    if (!name)                                                                                     \
        return false;
        UI_GL_FUNCTIONS(LOAD)
#undef LOAD
        return true;
    }
};
struct Target {
    GLuint fbo = 0, color = 0, stencil = 0, resolve = 0, texture = 0;
    bool isolated = false;
};
struct Image {
    GLuint texture = 0;
    uint32_t width = 0, height = 0;
    uint64_t version = 0;
    uint32_t transfer = MINE_UI_IMAGE_DISPLAY_ENCODED;
    bool external = false;
};
struct Mask {
    GLuint texture;
    float left, top, right, bottom;
};
struct Atlas {
    GLuint texture = 0;
    uint32_t x = 1, y = 1, row = 0;
};
struct Clip {
    std::unique_ptr<Target> target;
    uint32_t width, height;
};
struct Vertex {
    float x, y, u, v;
};
struct KeyLess {
    bool operator()(const mine_ui_gpu_glyph_key &a, const mine_ui_gpu_glyph_key &b) const {
        return std::tie(a.font_owner, a.glyph, a.ppem_x, a.ppem_y, a.xx, a.xy, a.yx, a.yy,
                        a.phase_x, a.phase_y) < std::tie(b.font_owner, b.glyph, b.ppem_x, b.ppem_y,
                                                         b.xx, b.xy, b.yx, b.yy, b.phase_x,
                                                         b.phase_y);
    }
};
constexpr uint32_t atlasSize = 1024;
const char *vertexSource = R"(#version 330 core
layout(location=0) in vec2 position;
layout(location=1) in vec2 texcoord;
uniform vec3 xaxis,yaxis;
uniform vec2 viewport;
out vec2 uv;
void main(){vec3 p=vec3(position,1);vec2 d=vec2(dot(xaxis,p),dot(yaxis,p));
 gl_Position=vec4(d.x*2.0/viewport.x-1.0,1.0-d.y*2.0/viewport.y,0,1);uv=texcoord;}
)";
const char *fragmentSource = R"(#version 330 core
#ifdef UI_GLES
#ifndef UI_SINGLE_SOURCE
#extension GL_EXT_blend_func_extended : require
#endif
#ifdef UI_EXTERNAL_IMAGE
#extension GL_OES_EGL_image_external_essl3 : require
precision highp samplerExternalOES;
#endif
precision highp float;
precision highp int;
precision highp sampler2D;
precision highp usamplerBuffer;
#else
#ifdef UI_EXTERNAL_IMAGE
#extension GL_OES_EGL_image_external : require
#endif
#ifndef UI_BASE_PROGRAM
#extension GL_ARB_gpu_shader_fp64 : enable
#extension GL_ARB_gpu_shader5 : enable
#endif
#endif
#ifdef UI_EXTERNAL_IMAGE
uniform samplerExternalOES externalImage;
#endif
in vec2 uv;
uniform sampler2D image,before,clipMask;
uniform usamplerBuffer gradientStops;
uniform vec2 viewport;
uniform vec4 color;
uniform vec4 sampleClamp;
uniform vec4 sliceSizes,sliceCaps;
uniform vec4 sliceSource;
uniform vec3 sliceUnitX,sliceUnitY;
uniform vec2 sourceImageSize;
uniform int mode,operation,hasClip,sliceTile,sliceInvert,sliceEnabled,sliceLinear;
uniform int gradientCount,gradientRadial,gradientStrict,gradientOptions;
#if defined(UI_GLES) && defined(UI_GRADIENT_PROGRAM)
uniform vec3 gradientMapX,gradientMapY,gradientAxis;
uniform vec2 gradientCenter;
vec4 mobileGradient(float position) {
 int lo=0,hi=gradientCount;
 while(lo<hi) {
  int mid=lo+(hi-lo)/2;
  if(position<uintBitsToFloat(texelFetch(gradientStops,2*mid).x))hi=mid;else lo=mid+1;
 }
 int a=max(lo-1,0),b=min(lo,gradientCount-1);
 vec4 first=uintBitsToFloat(texelFetch(gradientStops,2*a+1));
 vec4 last=uintBitsToFloat(texelFetch(gradientStops,2*b+1));
 float start=uintBitsToFloat(texelFetch(gradientStops,2*a).x);
 float end=uintBitsToFloat(texelFetch(gradientStops,2*b).x);
 vec4 c=a==b?first:mix(first,last,(position-start)/(end-start));
 uvec4 bytes=uvec4(floor(clamp(c,0.0,1.0)*255.0+.5));
 return vec4(vec3((bytes.rgb*bytes.a+127u)/255u),float(bytes.a))/255.0;
}
#endif
#if !defined(UI_BASE_PROGRAM) && defined(GL_ARB_gpu_shader_fp64) && defined(GL_ARB_gpu_shader5)
uniform dvec3 gradientMapX,gradientMapY,gradientAxis;
uniform dvec2 gradientCenter;
double angularPosition(dvec2 point) {
 const float turn=6.283185307179586;
 float angle=mod(atan(float(point.y),float(point.x))-float(gradientAxis.x),turn);
 float sweep=float(gradientAxis.z);
 if(sweep<0)angle=mod(-angle,turn);
 float span=abs(sweep);
 if(angle>span)return angle>(turn+span)*.5?0.0lf:1.0lf;
 return double(angle/max(span,1e-12));
}
#endif
uniform float opacity;
#ifdef UI_SINGLE_SOURCE
layout(location=0) out vec4 result;
vec4 coverage;
#else
layout(location=0,index=0) out vec4 result;
layout(location=0,index=1) out vec4 coverage;
#endif
// Match Mine's existing fixed-eight-bit bilinear image semantics. Hardware
// GL_LINEAR may round the two interpolation stages independently on some
// devices; a single integer-weight result keeps sliced caps/crops consistent.
#ifndef UI_GRADIENT_PROGRAM
vec4 slicedSample(vec2 coordinate){
 if(sliceLinear==0)return texture(image,coordinate);
 ivec2 extent=textureSize(image,0);
 vec2 position=clamp(coordinate*vec2(extent)-.5,vec2(0),vec2(extent-1));
 ivec2 lo=ivec2(floor(position)),hi=min(lo+1,extent-1);
 uvec2 weight=uvec2(floor(fract(position)*256.0+.5));
 uvec4 a=uvec4(floor(texelFetch(image,lo,0)*255.0+.5));
 uvec4 b=uvec4(floor(texelFetch(image,ivec2(hi.x,lo.y),0)*255.0+.5));
 uvec4 c=uvec4(floor(texelFetch(image,ivec2(lo.x,hi.y),0)*255.0+.5));
 uvec4 d=uvec4(floor(texelFetch(image,hi,0)*255.0+.5));
 uvec4 up=a*(256u-weight.x)+b*weight.x,down=c*(256u-weight.x)+d*weight.x;
 return vec4((up*(256u-weight.y)+down*weight.y+32768u)>>16)/255.0;
}
float capCoordinate(float x,float destination,float source,float first,float last,float texel){
 first=clamp(first,0.0,source);last=clamp(last,0.0,source-first);
 float a=first,b=last;
 if(a+b>destination){float scale=destination/(a+b);a*=scale;b*=scale;}
 float start,length,mapped;
 if(a>0.0 && x<a){start=0.0;length=first;mapped=x*first/a;}
 else if(b>0.0 && x>=destination-b){start=source-last;length=last;mapped=start+(x-destination+b)*last/b;}
 else {start=first;length=source-first-last;
  float offset=x-a;
  if(sliceTile!=0 && length>0.0){float period=sign(offset)*mod(abs(offset),length);
   mapped=start+period;
  } else mapped=start+(destination>a+b?offset*length/(destination-a-b):0.0);
 }
 float margin=min(texel*.5,length*.5);
 return clamp(mapped,start+margin,start+length-margin);
}
#endif
#if !defined(UI_BASE_PROGRAM) && defined(GL_ARB_gpu_shader_fp64) && defined(GL_ARB_gpu_shader5)
#ifdef UI_STRICT_PROGRAM
// Iris Xe rounds an exact product midpoint upward; that changes
// which side of a repeated stop is selected after cancellation. Compute the
// normal-number significand product in integer limbs and round ties to even.
double exactMultiply(double a,double b){
 uvec2 x=unpackDouble2x32(a),y=unpackDouble2x32(b);
 uint ex=(x.y>>20)&2047u,ey=(y.y>>20)&2047u;
 if(ex==0u||ey==0u||ex==2047u||ey==2047u)return a*b;
 uint xh=(x.y&1048575u)|1048576u,yh=(y.y&1048575u)|1048576u;
 uint p0,p1,p2=0u,p3=0u,lo,hi,old,carry;
 umulExtended(x.x,y.x,p1,p0);
 umulExtended(x.x,yh,hi,lo);old=p1;p1+=lo;carry=uint(p1<old);p2=hi+carry;
 umulExtended(xh,y.x,hi,lo);old=p1;p1+=lo;carry=uint(p1<old);
 old=p2;p2+=hi;p3+=uint(p2<old);old=p2;p2+=carry;p3+=uint(p2<old);
 umulExtended(xh,yh,hi,lo);old=p2;p2+=lo;p3+=hi+uint(p2<old);
 uint shift=(p3&512u)!=0u?21u:20u;
 uint ml=(p1>>shift)|(p2<<(32u-shift)),mh=(p2>>shift)|(p3<<(32u-shift));
 uint guard=(p1>>(shift-1u))&1u;
 bool sticky=p0!=0u||(p1&((1u<<(shift-1u))-1u))!=0u;
 if(guard!=0u&&(sticky||(ml&1u)!=0u)){ml++;if(ml==0u)mh++;}
 int exponent=int(ex)+int(ey)-1023+int(shift==21u);
 if((mh&2097152u)!=0u){ml=(ml>>1)|(mh<<31);mh>>=1;exponent++;}
 if(exponent<=0||exponent>=2047)return a*b;
 return packDouble2x32(uvec2(ml,((x.y^y.y)&2147483648u)|(uint(exponent)<<20)|(mh&1048575u)));
}
uvec2 wideAdd(uvec2 a,uvec2 b){uint lo=a.x+b.x;return uvec2(lo,a.y+b.y+uint(lo<a.x));}
uvec2 wideSubtract(uvec2 a,uvec2 b){return uvec2(a.x-b.x,a.y-b.y-uint(a.x<b.x));}
bool wideLess(uvec2 a,uvec2 b){return a.y<b.y||(a.y==b.y&&a.x<b.x);}
uvec2 wideLeft(uvec2 a){return uvec2(a.x<<1,(a.y<<1)|(a.x>>31));}
uvec2 shiftSticky(uvec2 a,uint shift){
 if(shift==0u)return a;
 if(shift>=64u)return uvec2(uint(any(notEqual(a,uvec2(0)))),0);
 if(shift>=32u){uint s=shift-32u;uint lost=a.x|(s==0u?0u:a.y&((1u<<s)-1u));
  return uvec2((a.y>>s)|uint(lost!=0u),0);}
 return uvec2((a.x>>shift)|(a.y<<(32u-shift))|uint((a.x&((1u<<shift)-1u))!=0u),a.y>>shift);
}
double exactAdd(double a,double b){
 uvec2 x=unpackDouble2x32(a),y=unpackDouble2x32(b);
 uint ex=(x.y>>20)&2047u,ey=(y.y>>20)&2047u;
 if(ex==0u||ey==0u||ex==2047u||ey==2047u)return a+b;
 if((x.y&2147483647u)<(y.y&2147483647u)||
    ((x.y&2147483647u)==(y.y&2147483647u)&&x.x<y.x)){uvec2 t=x;x=y;y=t;uint e=ex;ex=ey;ey=e;}
 uint sign=x.y&2147483648u;
 uvec2 mx=uvec2(x.x,(x.y&1048575u)|1048576u),my=uvec2(y.x,(y.y&1048575u)|1048576u);
 mx=uvec2(mx.x<<3,(mx.y<<3)|(mx.x>>29));my=uvec2(my.x<<3,(my.y<<3)|(my.x>>29));
 my=shiftSticky(my,ex-ey);
 uvec2 sum=((x.y^y.y)&2147483648u)==0u?wideAdd(mx,my):wideSubtract(mx,my);
 if(all(equal(sum,uvec2(0))))return 0.0lf;
 int exponent=int(ex);
 if((sum.y&16777216u)!=0u){sum=shiftSticky(sum,1u);exponent++;}
 while((sum.y&8388608u)==0u){sum=wideLeft(sum);exponent--;}
 bool round=(sum.x&4u)!=0u&&((sum.x&3u)!=0u||(sum.x&8u)!=0u);
 sum=uvec2((sum.x>>3)|(sum.y<<29),sum.y>>3);
 if(round)sum=wideAdd(sum,uvec2(1,0));
 if((sum.y&2097152u)!=0u){sum=uvec2((sum.x>>1)|(sum.y<<31),sum.y>>1);exponent++;}
 if(exponent<=0||exponent>=2047)return a+b;
 return packDouble2x32(uvec2(sum.x,sign|(uint(exponent)<<20)|(sum.y&1048575u)));
}
double gradientRatio(double a,double b){
 uvec2 x=unpackDouble2x32(a),y=unpackDouble2x32(b);
 uint ex=(x.y>>20)&2047u,ey=(y.y>>20)&2047u;
 // Identical normal significands divide to an exact signed power of two.
 // Iris Xe's reciprocal-based division can place even this exact result on
 // the preceding double, changing upper_bound at a repeated gradient stop.
 if(ex!=0u&&ey!=0u&&ex<2047u&&ey<2047u&&x.x==y.x&&(x.y&1048575u)==(y.y&1048575u)){
  int power=int(ex)-int(ey);uint sign=(x.y^y.y)&2147483648u;
  if(power>1023)return packDouble2x32(uvec2(0,sign|2146435072u));
  if(power>=-1022)return packDouble2x32(uvec2(0,sign|(uint(power+1023)<<20)));
  if(power< -1074)return packDouble2x32(uvec2(0,sign));
  uint bit=uint(power+1074);
  return packDouble2x32(bit<32u?uvec2(1u<<bit,sign):uvec2(0,sign|(1u<<(bit-32u))));
 }
 return a/b;
}
// Correctly rounded square root for positive normal binary64 inputs. Work
// on the 106-bit scaled significand using 53 restoring two-bit steps; this
// avoids a permitted one-ULP hardware sqrt error crossing duplicate stops.
double exactSqrt(double value){
 uvec2 bits=unpackDouble2x32(value);uint exponent=(bits.y>>20)&2047u;
 if(exponent==0u||exponent==2047u||(bits.y&2147483648u)!=0u)return sqrt(value);
 uvec2 mantissa=uvec2(bits.x,(bits.y&1048575u)|1048576u);
 int power=int(exponent)-1023,shift=52+(power&1);
 uvec2 root=uvec2(0),remainder=uvec2(0);
 for(int i=52;i>=0;--i){
  int offset=2*i-shift;uint pair=0u;
  if(offset>=32)pair=(mantissa.y>>uint(offset-32))&3u;
  else if(offset==31)pair=((mantissa.x>>31)|(mantissa.y<<1))&3u;
  else if(offset>=0)pair=(mantissa.x>>uint(offset))&3u;
  else if(offset== -1)pair=(mantissa.x&1u)<<1;
  remainder=wideLeft(wideLeft(remainder));remainder.x|=pair;
  root=wideLeft(root);uvec2 trial=wideLeft(root);trial.x|=1u;
  if(!wideLess(remainder,trial)){remainder=wideSubtract(remainder,trial);root=wideAdd(root,uvec2(1,0));}
 }
 if(wideLess(root,remainder))root=wideAdd(root,uvec2(1,0));
 int resultExponent=(power-(power&1))/2+1023;
 if((root.y&2097152u)!=0u){root=uvec2((root.x>>1)|(root.y<<31),root.y>>1);resultExponent++;}
 return packDouble2x32(uvec2(root.x,(uint(resultExponent)<<20)|(root.y&1048575u)));
}
#endif
double stopValue(int i,int component){uvec4 bits=texelFetch(gradientStops,3*i+component/2);
 return packDouble2x32((component&1)==0?bits.xy:bits.zw);}
dvec4 stopColor(int i){return dvec4(stopValue(i,1),stopValue(i,2),stopValue(i,3),stopValue(i,4));}
#ifndef UI_SIMPLE_PROGRAM
vec4 gradientColor(double position){
 if((gradientOptions&2)!=0){position-=2*floor(position*.5);if(position>1)position=2-position;}
 else if((gradientOptions&1)!=0)position-=floor(position);
 int low=0,high=gradientCount;
 while(low<high){int mid=low+(high-low)/2;
  if(position<stopValue(mid,0))high=mid;else low=mid+1;}
 precise dvec4 c;
 if(low==0)c=stopColor(0);
 else if(low==gradientCount)c=stopColor(low-1);
 else {double a=stopValue(low-1,0),b=stopValue(low,0);
  double fraction=(position-a)/(b-a);dvec4 first=stopColor(low-1),last=stopColor(low);
  c=first+(last-first)*fraction;
  if((gradientOptions&4)!=0) {
   vec3 f=vec3(first.rgb),l=vec3(last.rgb);
   f=mix(pow(max((f+.055)/1.055,0),vec3(2.4)),f/12.92,lessThanEqual(f,vec3(.04045)));
   l=mix(pow(max((l+.055)/1.055,0),vec3(2.4)),l/12.92,lessThanEqual(l,vec3(.04045)));
   vec3 rgb=mix(f,l,float(fraction));
   c.rgb=dvec3(mix(1.055*pow(max(rgb,0),vec3(1./2.4))-.055,12.92*rgb,lessThanEqual(rgb,vec3(.0031308))));
  }
 }
 uvec4 bytes=uvec4(floor(clamp(c,0,1)*255+.5));
 uvec3 premult=(bytes.rgb*bytes.a+uvec3(127))/255u;
 return vec4(vec3(premult),float(bytes.a))/255;
}
// Ordinary gradients retain FP32 evaluation except where its conservative
// arithmetic bound crosses a stop or an eight-bit color rounding boundary.
// Those fragments reuse the precise path; no CPU rasterization is involved.
vec4 gradientColorFast(float position,float positionError,out bool ambiguous){
 const float epsilon=1.9073486328125e-6; // 16 binary32 machine epsilons
 int low=0,high=gradientCount;
 while(low<high){int mid=low+(high-low)/2;
  if(position<float(stopValue(mid,0)))high=mid;else low=mid+1;}
 ambiguous=isnan(position)||isinf(position)||isnan(positionError)||isinf(positionError);
 if(low>0)ambiguous=ambiguous||abs(position-float(stopValue(low-1,0)))<=positionError+epsilon;
 if(low<gradientCount)ambiguous=ambiguous||abs(position-float(stopValue(low,0)))<=positionError+epsilon;
 vec4 c,error;
 if(low==0){c=vec4(stopColor(0));error=epsilon*max(abs(c),vec4(1));}
 else if(low==gradientCount){c=vec4(stopColor(low-1));error=epsilon*max(abs(c),vec4(1));}
 else {float a=float(stopValue(low-1,0)),b=float(stopValue(low,0));
  vec4 first=vec4(stopColor(low-1)),last=vec4(stopColor(low));
  float fraction=(position-a)/(b-a);
  c=first+(last-first)*fraction;
  float fractionError=(positionError+epsilon*(1+abs(fraction)))/(b-a)+epsilon*abs(fraction);
  error=abs(last-first)*fractionError+epsilon*(abs(first)+abs(last)+abs(c)+vec4(1));}
 vec4 scaled=clamp(c,0,1)*255;
 ambiguous=ambiguous||any(isnan(c))||any(isinf(c))||any(lessThanEqual(abs(fract(scaled)-.5),error*255+epsilon));
 uvec4 bytes=uvec4(floor(scaled+.5));
 uvec3 premult=(bytes.rgb*bytes.a+uvec3(127))/255u;
 return vec4(vec3(premult),float(bytes.a))/255;
}
double gradientPositionExact(){
#ifdef UI_STRICT_PROGRAM
 dvec2 pixel=dvec2(gl_FragCoord.x,viewport.y-gl_FragCoord.y);
 precise dvec2 p=dvec2(exactAdd(exactAdd(exactAdd(exactMultiply(gradientMapX.x,pixel.x),exactMultiply(gradientMapX.y,pixel.y)),gradientMapX.z),-gradientCenter.x),
                      exactAdd(exactAdd(exactAdd(exactMultiply(gradientMapY.x,pixel.x),exactMultiply(gradientMapY.y,pixel.y)),gradientMapY.z),-gradientCenter.y));
 if(gradientRadial==3)return angularPosition(p);
 if(gradientRadial==2)return gradientRatio(exactAdd(exactSqrt(exactAdd(exactMultiply(p.x,p.x),exactMultiply(p.y,p.y))),-gradientAxis.x),gradientAxis.z);
 precise double projection=exactAdd(exactMultiply(p.x,gradientAxis.x),exactMultiply(p.y,gradientAxis.y));
 precise double quadratic=exactAdd(exactMultiply(projection,projection),exactMultiply(gradientAxis.z,exactAdd(exactMultiply(p.x,p.x),exactMultiply(p.y,p.y))));
 precise double position=gradientRadial!=0?gradientRatio(exactAdd(exactSqrt(quadratic),-projection),gradientAxis.z):
                                          exactAdd(.5lf,gradientRatio(projection,gradientAxis.z));
 return position;
#else
 dvec2 pixel=dvec2(gl_FragCoord.x,viewport.y-gl_FragCoord.y);
 precise dvec2 p=dvec2(gradientMapX.x*pixel.x+gradientMapX.y*pixel.y+gradientMapX.z-gradientCenter.x,
                      gradientMapY.x*pixel.x+gradientMapY.y*pixel.y+gradientMapY.z-gradientCenter.y);
 if(gradientRadial==3)return angularPosition(p);
 if(gradientRadial==2)return (sqrt(dot(p,p))-gradientAxis.x)/gradientAxis.z;
 precise double projection=p.x*gradientAxis.x+p.y*gradientAxis.y;
 precise double quadratic=projection*projection+gradientAxis.z*(p.x*p.x+p.y*p.y);
 precise double position=gradientRadial!=0?(sqrt(quadratic)-projection)/gradientAxis.z:.5lf+projection/gradientAxis.z;
 return position;
#endif
}
#endif
#ifdef UI_SIMPLE_PROGRAM
vec4 gradientColorSimple(float position){
 int low=0,high=gradientCount;
 while(low<high){int mid=low+(high-low)/2;
  if(position<float(stopValue(mid,0)))high=mid;else low=mid+1;}
 vec4 c;
 if(low==0)c=vec4(stopColor(0));
 else if(low==gradientCount)c=vec4(stopColor(low-1));
 else {float a=float(stopValue(low-1,0)),b=float(stopValue(low,0));
  c=vec4(stopColor(low-1))+(vec4(stopColor(low))-vec4(stopColor(low-1)))*((position-a)/(b-a));}
 uvec4 bytes=uvec4(floor(clamp(c,0,1)*255+.5));
 uvec3 premult=(bytes.rgb*bytes.a+uvec3(127))/255u;
 return vec4(vec3(premult),float(bytes.a))/255;
}
#endif
#endif
void main(){
#ifndef UI_GRADIENT_PROGRAM
 if(mode==3){vec2 p=vec2(uv.x,1.0-uv.y);result=mix(texture(before,p),texture(image,p),opacity);coverage=vec4(0,0,0,1);return;}

#endif
 float c=opacity;vec4 source=color;
#ifndef UI_GRADIENT_PROGRAM
 if(mode==1 || mode==6){
#ifdef UI_EXTERNAL_IMAGE
  source=texture2D(externalImage,clamp(uv,sampleClamp.xy,sampleClamp.zw));
#else
  source=texture(image,clamp(uv,sampleClamp.xy,sampleClamp.zw));
#endif
  if(mode==6){
   float a=clamp(source.a,0.0,1.0);
   vec3 linear=clamp(source.rgb/max(a,1e-8),0.0,1.0);
   vec3 encoded=mix(1.055*pow(linear,vec3(1.0/2.4))-.055,12.92*linear,lessThanEqual(linear,vec3(.0031308)));
   source=vec4(encoded*a,a);
  }
 }
 if(mode==4){vec3 pixel=vec3(gl_FragCoord.x,viewport.y-gl_FragCoord.y,1);
  vec2 distance=vec2(dot(sliceUnitX,pixel),dot(sliceUnitY,pixel));
  if(sliceInvert!=0)distance.y=sliceSizes.w-distance.y;
  float x,y;
  if(sliceEnabled!=0){
   x=capCoordinate(distance.x,sliceSizes.z,sliceSizes.x,sliceCaps.x,sliceCaps.z,sliceSizes.x/sourceImageSize.x);
   y=capCoordinate(distance.y,sliceSizes.w,sliceSizes.y,sliceCaps.y,sliceCaps.w,sliceSizes.y/sourceImageSize.y);
  }else {
   // Classify valid source bounds before division: GPU reciprocal rounding at
   // distance==destination could otherwise turn an excluded far edge into an
   // in-range coordinate just below image_width/height.
   vec2 numerator=sliceSource.xy*sliceSizes.zw+distance*sliceSource.zw;
   vec2 limit=sliceSizes.xy*sliceSizes.zw;
   if(numerator.x<0.0 || numerator.x>=limit.x || numerator.y<0.0 || numerator.y>=limit.y)discard;
   x=numerator.x/sliceSizes.z;y=numerator.y/sliceSizes.w;
  }
  if(x<0.0 || x>=sliceSizes.x || y<0.0 || y>=sliceSizes.y)discard;
  source=slicedSample(vec2(x/sliceSizes.x,1.0-y/sliceSizes.y));}
#endif
#if !defined(UI_BASE_PROGRAM) && defined(GL_ARB_gpu_shader_fp64) && defined(GL_ARB_gpu_shader5)
#ifdef UI_GRADIENT_PROGRAM
 {
#else
 if(mode==5){
#endif
#if defined(UI_SIMPLE_PROGRAM)
 {vec3 pixel=vec3(gl_FragCoord.x,viewport.y-gl_FragCoord.y,1);
  vec2 p=vec2(dot(vec3(gradientMapX),pixel),dot(vec3(gradientMapY),pixel))-vec2(gradientCenter);
  vec3 axis=vec3(gradientAxis);float projection=dot(p,axis.xy);
  source=gradientColorSimple(.5+projection/axis.z);
 }
#elif !defined(UI_STRICT_PROGRAM)
 if(gradientRadial>=2 || gradientOptions!=0){source=gradientColor(gradientPositionExact());}
 else {const float epsilon=1.9073486328125e-6;
  vec3 pixel=vec3(gl_FragCoord.x,viewport.y-gl_FragCoord.y,1);
  vec3 mapX=vec3(gradientMapX),mapY=vec3(gradientMapY);
  vec2 center=vec2(gradientCenter);
  vec2 p=vec2(dot(mapX,pixel),dot(mapY,pixel))-center;
  vec2 pError=epsilon*(vec2(dot(abs(mapX),abs(pixel)),dot(abs(mapY),abs(pixel)))+abs(center)+abs(p)+vec2(1));
  vec3 axis=vec3(gradientAxis);float projection=dot(p,axis.xy);
  float projectionError=dot(abs(axis.xy),pError)+epsilon*(dot(abs(p*axis.xy),vec2(1))+abs(projection));
  float position,positionError;
  if(gradientRadial!=0){
   float norm=dot(p,p),root=sqrt(projection*projection+axis.z*norm);
   float normError=dot(2*abs(p),pError)+epsilon*norm;
   float radicandError=2*abs(projection)*projectionError+abs(axis.z)*normError+epsilon*(abs(projection*projection)+abs(axis.z*norm));
   position=(root-projection)/axis.z;
   positionError=(radicandError/max(root,1e-30)+projectionError+epsilon*(abs(root)+abs(projection)))/abs(axis.z)+epsilon*abs(position);
  }else {position=.5+projection/axis.z;positionError=projectionError/abs(axis.z)+epsilon*(1+abs(position));}
  bool ambiguous=false;source=gradientColorFast(position,positionError,ambiguous);
  if(ambiguous)source=gradientColor(gradientPositionExact());
 }
#else
 {source=gradientColor(gradientPositionExact());}
#endif
 }
#endif
#if defined(UI_GLES) && defined(UI_GRADIENT_PROGRAM)
 {
  vec3 pixel=vec3(gl_FragCoord.x,viewport.y-gl_FragCoord.y,1);
  vec2 point=vec2(dot(gradientMapX,pixel),dot(gradientMapY,pixel))-gradientCenter;
  source=mobileGradient(.5+dot(point,gradientAxis.xy)/gradientAxis.z);
 }
#endif
#ifndef UI_GRADIENT_PROGRAM
 if(mode==2)c*=texture(image,uv).r;
#endif
 if(hasClip!=0)c*=texture(clipMask,gl_FragCoord.xy/viewport).r;
 coverage=vec4(0,0,0,c);
#ifdef UI_SINGLE_SOURCE
 result=operation==2?coverage:source*c;
#else
 result=operation==2?vec4(0):source*c;
#endif
}
)";
const char *effectVertexSource = R"(#version 330 core
void main() {
 vec2 corner=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
 gl_Position=vec4(corner*2.0-1.0,0,1);
}
)";
const char *effectFragmentSource = R"(#version 330 core
#ifdef UI_GLES
precision highp float;
precision highp int;
precision highp sampler2D;
#endif
uniform sampler2D source,filtered,clipMask;
uniform vec3 inverseRow0,inverseRow1,inverseRow2;
uniform vec2 viewport,axis,offset;
uniform vec4 color;
uniform float stride;
uniform int operation,hasClip,options;
layout(location=0) out vec4 result;
vec4 sampleZero(sampler2D image,vec2 point) {
 // Clamp-to-edge samples are corrected for the missing border texel.
 vec2 weight=clamp(min(point+.5,viewport+.5-point),0.0,1.0);
 return texture(image,point/viewport)*weight.x*weight.y;
}
void main() {
 vec2 point=gl_FragCoord.xy;
 if(operation==5) {
  vec2 step=axis*stride;
  result=sampleZero(source,point)*.2270270270;
  result+=(sampleZero(source,point+step*1.3846153846)+sampleZero(source,point-step*1.3846153846))*.3162162162;
  result+=(sampleZero(source,point+step*3.2307692308)+sampleZero(source,point-step*3.2307692308))*.0702702703;
  return;
 }
 vec4 original=texture(source,point/viewport);
 if(operation==0) result=texture(filtered,point/viewport);
 else if(operation==4) {
  vec4 blurred=texture(filtered,point/viewport);
  result=vec4(blurred.rgb/max(blurred.a,1e-8),1);
 }
 else if(operation==3) result=original*texture(filtered,point/viewport).a;
 else if(operation==7) {
  if((options&1)!=0)original.a=1.0;
  bool linear=(options&2)!=0,parentLinear=(options&4)!=0;
  if((options&8)!=0 && linear!=parentLinear && original.a>0.0) {
   vec3 rgb=original.rgb/original.a;
   rgb=linear?mix(12.92*rgb,1.055*pow(rgb,vec3(1./2.4))-.055,greaterThan(rgb,vec3(.0031308))):
              mix(rgb/12.92,pow((rgb+.055)/1.055,vec3(2.4)),greaterThan(rgb,vec3(.04045)));
   original.rgb=rgb*original.a;
  }
  result=original*color.a;
 }
 else if(operation==8) {
  vec3 pixel=vec3(point,1);
  float w=dot(inverseRow2,pixel);
  result=w>0.0 ? sampleZero(source,vec2(dot(inverseRow0,pixel),dot(inverseRow1,pixel))/w) : vec4(0);
 }
 else {
  if(operation==1) {
   float alpha=sampleZero(filtered,point-offset).a;
   if((options&4)!=0)alpha=1.0-alpha;
   vec4 shadow=color*alpha;
   if((options&1)!=0)result=shadow;
   else if((options&2)!=0)result=shadow+original*(1.0-shadow.a);
   else result=original+shadow*(1.0-original.a);
  }
  else {
   vec4 shade=color*(1.0-sampleZero(filtered,point+offset).a);
   result=vec4(shade.rgb*original.a+original.rgb*(1.0-shade.a),original.a);
  }
 }
 if(hasClip!=0) result*=texture(clipMask,point/viewport).r;
}
)";
const char *blendFragmentSource = R"(#version 330 core
#ifdef UI_GLES
precision highp float;
precision highp int;
precision highp sampler2D;
#endif
uniform sampler2D source,backdrop,clipMask;
uniform vec2 viewport;
uniform int mode,hasClip;
layout(location=0) out vec4 result;
float luminance(vec3 c) { return dot(c,vec3(.3,.59,.11)); }
float saturation(vec3 c) { return max(c.r,max(c.g,c.b))-min(c.r,min(c.g,c.b)); }
vec3 setSaturation(vec3 c,float value) {
 float span=saturation(c);
 return span>0.0 ? (c-min(c.r,min(c.g,c.b)))*(value/span) : vec3(0);
}
vec3 setLuminance(vec3 c,float value) {
 c+=value-luminance(c);
 float low=min(c.r,min(c.g,c.b)),high=max(c.r,max(c.g,c.b));
 if(low<0.0 && value!=low)c=value+(c-value)*value/(value-low);
 if(high>1.0 && high!=value)c=value+(c-value)*(1.0-value)/(high-value);
 return c;
}
// mode is CGBlendMode. The input colors carry associated alpha.
float blendChannel(float d,float s) {
 switch(mode) {
  case 1:return d*s;
  case 2:return d+s-d*s;
  case 3:return d<=.5 ? 2.0*d*s : 1.0-2.0*(1.0-s)*(1.0-d);
  case 4:return min(d,s);
  case 5:return max(d,s);
  case 6:return d==0.0 ? 0.0 : s>=1.0 ? 1.0 : min(1.0,d/(1.0-s));
  case 7:return d>=1.0 ? 1.0 : s==0.0 ? 0.0 : 1.0-min(1.0,(1.0-d)/s);
  case 8:return s<=.5 ? d-(1.0-2.0*s)*d*(1.0-d) : d+(2.0*s-1.0)*((d<=.25?((16.0*d-12.0)*d+4.0)*d:sqrt(d))-d);
  case 9:return s<=.5 ? 2.0*d*s : 1.0-2.0*(1.0-s)*(1.0-d);
  case 10:return abs(d-s);
  case 11:return d+s-2.0*d*s;
  default:return s;
 }
}
vec4 composite(vec4 s,vec4 d) {
 if(mode>=1 && mode<=15) {
  vec3 src=s.rgb/max(s.a,1e-8),dst=d.rgb/max(d.a,1e-8),color;
  if(mode==12)color=setLuminance(setSaturation(src,saturation(dst)),luminance(dst));
  else if(mode==13)color=setLuminance(setSaturation(dst,saturation(src)),luminance(dst));
  else if(mode==14)color=setLuminance(src,luminance(dst));
  else if(mode==15)color=setLuminance(dst,luminance(src));
  else color=vec3(blendChannel(dst.r,src.r),blendChannel(dst.g,src.g),blendChannel(dst.b,src.b));
  return vec4(color*s.a*d.a+s.rgb*(1.0-d.a)+d.rgb*(1.0-s.a),s.a+d.a*(1.0-s.a));
 }
 switch(mode) {
  case 16:return vec4(0);
  case 17:return s;
  case 18:return s*d.a;
  case 19:return s*(1.0-d.a);
  case 20:return s*d.a+d*(1.0-s.a);
  case 21:return s*(1.0-d.a)+d;
  case 22:return d*s.a;
  case 23:return d*(1.0-s.a);
  case 24:return s*(1.0-d.a)+d*s.a;
  case 25:return s*(1.0-d.a)+d*(1.0-s.a);
  case 26:return clamp(s+d-1.0,0.0,1.0);
  case 27:return min(s+d,1.0);
  default:return s+d*(1.0-s.a);
 }
}
void main() {
 vec2 uv=gl_FragCoord.xy/viewport;
 vec4 s=texture(source,uv);
 if(s.a==0.0)discard;
 vec4 d=texture(backdrop,uv);
 float coverage=hasClip!=0 ? texture(clipMask,uv).r : 1.0;
 result=mix(d,composite(s,d),coverage);
}
)";
struct EffectShaderBindings {
    GLuint program = 0, framebuffer = 0;
    std::array<GLuint, 2> scratch{};
    GLint inverseRows[3]{-1,-1,-1};
    uint32_t width = 0, height = 0;
    GLint viewport = -1, axis = -1, offset = -1, color = -1, stride = -1,
          operation = -1, hasClip = -1, options = -1;
};
struct BlendShaderBindings {
    GLuint program = 0;
    GLint viewport = -1, mode = -1, hasClip = -1;
};
struct ShaderBindings {
    GLuint program = 0;
    GLint xaxis = -1, yaxis = -1, viewport = -1, color = -1, sampleClamp = -1, mode = -1,
          opacity = -1, operation = -1, hasClip = -1, sliceSizes = -1, sliceCaps = -1,
          imageSize = -1, sliceTile = -1, sliceInvert = -1, sliceSource = -1, sliceUnitX = -1,
          sliceUnitY = -1, sliceEnabled = -1, sliceLinear = -1;
    GLint gradientCount = -1, gradientRadial = -1, gradientStrict = -1, gradientOptions = -1, gradientMapX = -1,
          gradientMapY = -1, gradientAxis = -1, gradientCenter = -1;
};
struct Renderer : ShaderBindings {
    bool dualSource = true;
    GL gl;
    EGLContext context = eglGetCurrentContext();
    std::thread::id thread = std::this_thread::get_id();
    uint32_t width = 0, height = 0, samples = 1;
    GLuint vao = 0, vbo = 0;
    ShaderBindings fastBindings, gradientBindings, strictBindings, externalBindings;
    EffectShaderBindings effect;
    BlendShaderBindings blendEffect;
    GLuint gradientTexture = 0, gradientBuffer = 0;
    std::unique_ptr<Target> root;
    struct Scissor { int left, top, right, bottom; };
    Scissor frameDamage{};
    bool partialFrame = false;
    Scissor scissor(int left, int top, int right, int bottom) const {
        const Scissor bounds = partialFrame && groups.empty() && !clipTarget
            ? frameDamage : Scissor{0, 0, int(width), int(height)};
        left = std::clamp(left, bounds.left, bounds.right);
        top = std::clamp(top, bounds.top, bounds.bottom);
        return {left, top, std::clamp(right, left, bounds.right), std::clamp(bottom, top, bounds.bottom)};
    }
    std::vector<std::unique_ptr<Target>> groups;
    struct Raster {
        std::unique_ptr<Target> target;
        uint32_t width=0,height=0;
        bool ready=false;
    };
    struct RasterScope {
        uint64_t handle;
        Target *parent;
        uint32_t width,height;
        bool partial;
        Scissor damage;
        std::vector<std::unique_ptr<Target>> groups;
    };
    std::unordered_map<uint64_t,Raster> rasters;
    std::vector<RasterScope> rasterScopes;
    Target *rasterTarget=nullptr;
    mine_ui_gpu_raster_stats rasterStats{};
    std::vector<std::unique_ptr<Target>> temporaryTargets;
    struct ColorPipeline {
        GLuint program{};
        GLint row0,row1,hasClip;
        std::array<GLint,MINE_COLOR_UNIFORMS> args{};
    };
    std::map<std::string,ColorPipeline> colorPipelines;
    Target *clipTarget = nullptr;
    std::unordered_map<uint64_t, Clip> clips;
    std::unordered_map<uint64_t, Image> images;
    std::unordered_map<uint64_t, Mask> masks;
    std::map<mine_ui_gpu_glyph_key, uint64_t, KeyLess> glyphCache;
    std::vector<Atlas> atlases;
    uint64_t serial = 0;
    mine_ui_gpu_stats stats{};
    bool current() const {
        return context != EGL_NO_CONTEXT && context == eglGetCurrentContext() &&
               thread == std::this_thread::get_id();
    }
    Target &target() {
        return clipTarget ? *clipTarget : !groups.empty() ? *groups.back() : rasterTarget ? *rasterTarget : *root;
    }
    bool validMask(uint64_t mask) const {
        if (!mask)
            return true;
        auto it = clips.find(mask);
        return it != clips.end() && it->second.width == width && it->second.height == height;
    }
    bool error() {
        const GLenum result = gl.GetError();
#ifdef __OHOS__
        if (result != GL_NO_ERROR && std::getenv("MINE_TRACE_GPU_UI"))
            OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineGPU", "GL error 0x%{public}04x", result);
#endif
        if (result != GL_NO_ERROR && std::getenv("MINE_TRACE_GPU_UI"))
            std::fprintf(stderr, "mine: GPU UI GL error 0x%04x\n", result);
        return result != GL_NO_ERROR;
    }
    bool drawError();
    GLuint shader(GLenum type, const char *source) {
#ifdef MINE_UI_GLES
        std::string glesSource(source);
        glesSource.replace(0, glesSource.find('\n'), "#version 320 es\n#define UI_GLES 1\n#define UI_BASE_PROGRAM 1");
        if (!dualSource) glesSource.insert(glesSource.find('\n') + 1, "#define UI_SINGLE_SOURCE 1\n");
        source = glesSource.c_str();
#endif
        GLuint shader = gl.CreateShader(type);
        gl.ShaderSource(shader, 1, &source, nullptr);
        gl.CompileShader(shader);
        GLint ok = 0;
        gl.GetShaderiv(shader, GL_COMPILE_STATUS, &ok);
        if (!ok) {
            char log[1024] {};
            gl.GetShaderInfoLog(shader, sizeof(log), nullptr, log);
#ifdef __OHOS__
            if (std::getenv("MINE_TRACE_GPU_UI"))
                OH_LOG_Print(LOG_APP, LOG_WARN, 0x1200, "MineGPU", "Shader compilation: %{public}s", log);
#endif
            std::fprintf(stderr, "Mine UI: shader compilation failed: %s\n", log);
            gl.DeleteShader(shader);
            return 0;
        }
        return shader;
    }
    void textureParameters(bool linear = false, GLenum target=GL_TEXTURE_2D) {
        gl.TexParameteri(target, GL_TEXTURE_MIN_FILTER, linear ? GL_LINEAR : GL_NEAREST);
        gl.TexParameteri(target, GL_TEXTURE_MAG_FILTER, linear ? GL_LINEAR : GL_NEAREST);
        gl.TexParameteri(target, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        gl.TexParameteri(target, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }
    void discard(Target &t) {
        if (t.fbo)
            gl.DeleteFramebuffers(1, &t.fbo);
        if (t.resolve)
            gl.DeleteFramebuffers(1, &t.resolve);
        if (t.color)
            gl.DeleteRenderbuffers(1, &t.color);
        if (t.stencil)
            gl.DeleteRenderbuffers(1, &t.stencil);
        if (t.texture)
            gl.DeleteTextures(1, &t.texture);
        t = {};
    }
    std::unique_ptr<Target> makeTarget(uint32_t w, uint32_t h) {
        auto t = std::make_unique<Target>();
        gl.GenFramebuffers(1, &t->fbo);
        gl.BindFramebuffer(GL_FRAMEBUFFER, t->fbo);
        gl.GenRenderbuffers(1, &t->color);
        gl.BindRenderbuffer(GL_RENDERBUFFER, t->color);
        if (samples > 1)
            gl.RenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_RGBA8, w, h);
        else
            gl.RenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, w, h);
        gl.FramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, t->color);
        gl.GenRenderbuffers(1, &t->stencil);
        gl.BindRenderbuffer(GL_RENDERBUFFER, t->stencil);
        if (samples > 1)
            gl.RenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_STENCIL_INDEX8, w, h);
        else
            gl.RenderbufferStorage(GL_RENDERBUFFER, GL_STENCIL_INDEX8, w, h);
        gl.FramebufferRenderbuffer(GL_FRAMEBUFFER, GL_STENCIL_ATTACHMENT, GL_RENDERBUFFER,
                                   t->stencil);
        if (gl.CheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
            discard(*t);
            return nullptr;
        }
        gl.GenTextures(1, &t->texture);
        gl.BindTexture(GL_TEXTURE_2D, t->texture);
        textureParameters();
        gl.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        gl.GenFramebuffers(1, &t->resolve);
        gl.BindFramebuffer(GL_FRAMEBUFFER, t->resolve);
        gl.FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t->texture, 0);
        if (gl.CheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE || error()) {
            discard(*t);
            return nullptr;
        }
        return t;
    }
    bool compileProgram(bool strict, ShaderBindings &b, bool gradient=false, bool external=false) {
        std::string source(fragmentSource);
        if(external)source.insert(source.find('\n')+1,"#define UI_EXTERNAL_IMAGE 1\n");
        source.insert(source.find('\n')+1,gradient?"#define UI_GRADIENT_PROGRAM 1\n":"#define UI_SIMPLE_PROGRAM 1\n");
        if (strict)
            source.insert(source.find('\n') + 1, "#define UI_STRICT_PROGRAM 1\n");
        GLuint vs = shader(GL_VERTEX_SHADER, vertexSource),
               fs = shader(GL_FRAGMENT_SHADER, source.c_str());
        if (!vs || !fs) {
            if (vs)
                gl.DeleteShader(vs);
            if (fs)
                gl.DeleteShader(fs);
            return false;
        }
        b.program = gl.CreateProgram();
        gl.AttachShader(b.program, vs);
        gl.AttachShader(b.program, fs);
        gl.LinkProgram(b.program);
        gl.DeleteShader(vs);
        gl.DeleteShader(fs);
        GLint ok = 0;
        gl.GetProgramiv(b.program, GL_LINK_STATUS, &ok);
        if (!ok) {
            gl.DeleteProgram(b.program);
            b.program = 0;
            return false;
        }
        gl.UseProgram(b.program);
        b.xaxis = gl.GetUniformLocation(b.program, "xaxis");
        b.yaxis = gl.GetUniformLocation(b.program, "yaxis");
        b.viewport = gl.GetUniformLocation(b.program, "viewport");
        b.color = gl.GetUniformLocation(b.program, "color");
        b.sampleClamp = gl.GetUniformLocation(b.program, "sampleClamp");
        b.sliceSizes = gl.GetUniformLocation(b.program, "sliceSizes");
        b.sliceCaps = gl.GetUniformLocation(b.program, "sliceCaps");
        b.imageSize = gl.GetUniformLocation(b.program, "sourceImageSize");
        b.sliceTile = gl.GetUniformLocation(b.program, "sliceTile");
        b.sliceInvert = gl.GetUniformLocation(b.program, "sliceInvert");
        b.sliceSource = gl.GetUniformLocation(b.program, "sliceSource");
        b.sliceUnitX = gl.GetUniformLocation(b.program, "sliceUnitX");
        b.sliceUnitY = gl.GetUniformLocation(b.program, "sliceUnitY");
        b.sliceEnabled = gl.GetUniformLocation(b.program, "sliceEnabled");
        b.sliceLinear = gl.GetUniformLocation(b.program, "sliceLinear");
        b.gradientCount = gl.GetUniformLocation(b.program, "gradientCount");
        b.gradientRadial = gl.GetUniformLocation(b.program, "gradientRadial");
        b.gradientStrict = gl.GetUniformLocation(b.program, "gradientStrict");
        b.gradientOptions = gl.GetUniformLocation(b.program, "gradientOptions");
        b.gradientMapX = gl.GetUniformLocation(b.program, "gradientMapX");
        b.gradientMapY = gl.GetUniformLocation(b.program, "gradientMapY");
        b.gradientAxis = gl.GetUniformLocation(b.program, "gradientAxis");
        b.gradientCenter = gl.GetUniformLocation(b.program, "gradientCenter");
        b.mode = gl.GetUniformLocation(b.program, "mode");
        b.opacity = gl.GetUniformLocation(b.program, "opacity");
        b.operation = gl.GetUniformLocation(b.program, "operation");
        b.hasClip = gl.GetUniformLocation(b.program, "hasClip");
        gl.Uniform1i(gl.GetUniformLocation(b.program, "image"), 0);
        if(external)gl.Uniform1i(gl.GetUniformLocation(b.program,"externalImage"),4);
        gl.Uniform1i(gl.GetUniformLocation(b.program, "before"), 1);
        gl.Uniform1i(gl.GetUniformLocation(b.program, "clipMask"), 2);
        gl.Uniform1i(gl.GetUniformLocation(b.program, "gradientStops"), 3);
        return true;
    }
    bool ensureGradientProgram() {
        return gradientBindings.program || compileProgram(false,gradientBindings,true);
    }
    bool ensureStrictProgram() {
        return strictBindings.program || compileProgram(true, strictBindings,true);
    }
    GLuint linkEffectProgram(const char *fragment) {
        GLuint vs = shader(GL_VERTEX_SHADER, effectVertexSource);
        GLuint fs = shader(GL_FRAGMENT_SHADER, fragment);
        GLuint program = 0;
        if (vs && fs) {
            program = gl.CreateProgram();
            gl.AttachShader(program, vs);
            gl.AttachShader(program, fs);
            gl.LinkProgram(program);
            GLint ok = 0;
            gl.GetProgramiv(program, GL_LINK_STATUS, &ok);
            if (!ok) { gl.DeleteProgram(program); program = 0; }
        }
        if (vs) gl.DeleteShader(vs);
        if (fs) gl.DeleteShader(fs);
        return program;
    }
    bool prepareEffect() {
        if (effect.program) return true;
        effect.program = linkEffectProgram(effectFragmentSource);
        if (!effect.program) return false;
        gl.UseProgram(effect.program);
        effect.viewport = gl.GetUniformLocation(effect.program, "viewport");
        effect.axis = gl.GetUniformLocation(effect.program, "axis");
        effect.offset = gl.GetUniformLocation(effect.program, "offset");
        effect.color = gl.GetUniformLocation(effect.program, "color");
        effect.stride = gl.GetUniformLocation(effect.program, "stride");
        effect.inverseRows[0] = gl.GetUniformLocation(effect.program, "inverseRow0");
        effect.inverseRows[1] = gl.GetUniformLocation(effect.program, "inverseRow1");
        effect.inverseRows[2] = gl.GetUniformLocation(effect.program, "inverseRow2");
        effect.operation = gl.GetUniformLocation(effect.program, "operation");
        effect.hasClip = gl.GetUniformLocation(effect.program, "hasClip");
        effect.options = gl.GetUniformLocation(effect.program, "options");
        gl.Uniform1i(gl.GetUniformLocation(effect.program, "source"), 0);
        gl.Uniform1i(gl.GetUniformLocation(effect.program, "filtered"), 1);
        gl.Uniform1i(gl.GetUniformLocation(effect.program, "clipMask"), 2);
        return !error();
    }
    bool prepareBlendEffect() {
        if (blendEffect.program) return true;
        blendEffect.program = linkEffectProgram(blendFragmentSource);
        if (!blendEffect.program) return false;
        gl.UseProgram(blendEffect.program);
        blendEffect.viewport = gl.GetUniformLocation(blendEffect.program, "viewport");
        blendEffect.mode = gl.GetUniformLocation(blendEffect.program, "mode");
        blendEffect.hasClip = gl.GetUniformLocation(blendEffect.program, "hasClip");
        gl.Uniform1i(gl.GetUniformLocation(blendEffect.program, "source"), 0);
        gl.Uniform1i(gl.GetUniformLocation(blendEffect.program, "backdrop"), 1);
        gl.Uniform1i(gl.GetUniformLocation(blendEffect.program, "clipMask"), 2);
        return !error();
    }
    const ColorPipeline *colorPipeline(const mine_color_program &program) {
        if (!validColorProgram(program)) return nullptr;
        size_t length=offsetof(mine_color_program,code)+program.count*sizeof(mine_color_instruction);
        std::string key(reinterpret_cast<const char *>(&program),length);
        if (auto stored=colorPipelines.find(key);stored!=colorPipelines.end()) return &stored->second;
        ColorPipeline pipeline{};
        pipeline.program=linkEffectProgram(colorShader(program).c_str());
        if (!pipeline.program) return nullptr;
        gl.UseProgram(pipeline.program);
        gl.Uniform1i(gl.GetUniformLocation(pipeline.program,"source"),0);
        gl.Uniform1i(gl.GetUniformLocation(pipeline.program,"clipMask"),2);
        pipeline.row0=gl.GetUniformLocation(pipeline.program,"position0");
        pipeline.row1=gl.GetUniformLocation(pipeline.program,"position1");
        pipeline.hasClip=gl.GetUniformLocation(pipeline.program,"hasClip");
        for (unsigned i=0;i<program.uniform_count;++i)
            pipeline.args[i]=gl.GetUniformLocation(pipeline.program,("args["+std::to_string(i)+"]").c_str());
        if (colorPipelines.size()>=64) {
            auto first=colorPipelines.begin();
            gl.DeleteProgram(first->second.program);
            colorPipelines.erase(first);
        }
        return &colorPipelines.emplace(std::move(key),pipeline).first->second;
    }
    bool prepareEffectScratch() {
        if (effect.width == width && effect.height == height) return true;
        if (!effect.framebuffer) gl.GenFramebuffers(1, &effect.framebuffer);
        if (!effect.scratch[0]) gl.GenTextures(effect.scratch.size(), effect.scratch.data());
        gl.ActiveTexture(GL_TEXTURE0);
        gl.BindFramebuffer(GL_FRAMEBUFFER, effect.framebuffer);
        for (GLuint texture : effect.scratch) {
            gl.BindTexture(GL_TEXTURE_2D, texture);
            textureParameters(true);
            gl.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
            gl.FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
            if (gl.CheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE || error()) return false;
        }
        effect.width = width;
        effect.height = height;
        return true;
    }
    void useEffect(GLuint program, GLint viewport) {
        gl.Viewport(0, 0, width, height);
        gl.Disable(GL_DEPTH_TEST);
        gl.Disable(GL_CULL_FACE);
        gl.Disable(GL_DITHER);
#ifndef MINE_UI_GLES
        gl.Disable(GL_FRAMEBUFFER_SRGB);
#endif
        gl.Disable(GL_STENCIL_TEST);
        gl.Disable(GL_SAMPLE_ALPHA_TO_COVERAGE);
        gl.Disable(GL_SAMPLE_COVERAGE);
        gl.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        gl.BindVertexArray(vao);
        gl.UseProgram(program);
        gl.Uniform2f(viewport, width, height);
    }
    void drawEffect() {
        gl.DrawArrays(GL_TRIANGLES, 0, 3);
        stats.draw_calls++;
    }
    void blurEffect(GLuint source, double radius, const mine_ui_gpu_state &clip,
                    double offsetX, double offsetY) {
        gl.BindFramebuffer(GL_FRAMEBUFFER, effect.framebuffer);
        useEffect(effect.program, effect.viewport);
        gl.Enable(GL_SCISSOR_TEST);
        const int margin = int(std::ceil(radius * 2)) + 1;
        auto lower = [](double x, uint32_t extent) { return int(std::clamp(std::floor(x) - 1, 0., double(extent))); };
        auto upper = [](double x, uint32_t extent) { return int(std::clamp(std::ceil(x) + 1, 0., double(extent))); };
        int left = lower(clip.left + offsetX, width), right = upper(clip.right + offsetX, width);
        int finalTop = lower(clip.top + offsetY, height), finalBottom = upper(clip.bottom + offsetY, height);
        int top = std::max(0, finalTop - margin), bottom = std::min(int(height), finalBottom + margin);
        gl.Scissor(left, height-bottom, right-left, bottom-top);
        gl.Disable(GL_BLEND);
        gl.ActiveTexture(GL_TEXTURE0);
        gl.Uniform1i(effect.operation, 5);
        // The fixed nine-tap Gaussian has sigma 1.7. Fractional linear
        // samples scale it with the requested radius using five taps.
        gl.Uniform1f(effect.stride, radius / 1.7);
        gl.FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, effect.scratch[0], 0);
        gl.BindTexture(GL_TEXTURE_2D, source);
        textureParameters(true);
        gl.Uniform2f(effect.axis, 1, 0);
        drawEffect();
        gl.FramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, effect.scratch[1], 0);
        gl.BindTexture(GL_TEXTURE_2D, effect.scratch[0]);
        gl.Scissor(left, height-finalBottom, right-left, finalBottom-finalTop);
        gl.Uniform2f(effect.axis, 0, 1);
        drawEffect();
    }
    // Offscreen effects and coverage clips use the same full-size attachments.
    // Retain a bounded pool so ordinary clipping need not recreate MSAA buffers.
    std::unique_ptr<Target> temporaryTarget() {
        if (temporaryTargets.empty()) return makeTarget(width, height);
        auto target = std::move(temporaryTargets.back());
        temporaryTargets.pop_back();
        target->isolated = false;
        return target;
    }
    void cacheTemporaryTarget(std::unique_ptr<Target> layer) {
        size_t capacity = std::clamp<size_t>((64u << 20) / (size_t(width) * height * (5 * samples + 4)), 1, 4);
        if (temporaryTargets.size() < capacity) temporaryTargets.push_back(std::move(layer));
        else discard(*layer);
    }
    void clearTemporaryTargets() {
        for (auto &layer : temporaryTargets) discard(*layer);
        temporaryTargets.clear();
    }
    bool initialize(uint32_t w, uint32_t h, uint32_t requested) {
        if (!current() || !gl.load())
            return false;
        GLint major = 0, minor = 0, maxSamples = 0, dual = 0;
        gl.GetIntegerv(GL_MAJOR_VERSION, &major);
        gl.GetIntegerv(GL_MINOR_VERSION, &minor);
        gl.GetIntegerv(GL_MAX_SAMPLES, &maxSamples);
#ifdef MINE_UI_GLES
        constexpr GLint minimumMinor = 2;
        const auto *extensions = reinterpret_cast<const char *>(gl.GetString(GL_EXTENSIONS));
        if (extensions && std::strstr(extensions, "GL_EXT_blend_func_extended"))
            gl.GetIntegerv(GL_MAX_DUAL_SOURCE_DRAW_BUFFERS_EXT, &dual);
        dualSource = dual > 0;
#else
        constexpr GLint minimumMinor = 3;
        gl.GetIntegerv(GL_MAX_DUAL_SOURCE_DRAW_BUFFERS, &dual);
        if (!dual) return false;
#endif
        if (major < 3 || (major == 3 && minor < minimumMinor) || !requested ||
            requested > uint32_t(maxSamples))
            return false;
        samples = requested;
        if (!compileProgram(false, fastBindings))
            return false;
        static_cast<ShaderBindings &>(*this) = fastBindings;
        gl.GenTextures(1, &gradientTexture);
        gl.GenBuffers(1, &gradientBuffer);
        gl.GenVertexArrays(1, &vao);
        gl.GenBuffers(1, &vbo);
        gl.BindVertexArray(vao);
        gl.BindBuffer(GL_ARRAY_BUFFER, vbo);
        gl.EnableVertexAttribArray(0);
        gl.VertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex), nullptr);
        gl.EnableVertexAttribArray(1);
        gl.VertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex),
                               reinterpret_cast<void *>(2 * sizeof(float)));
        root = makeTarget(w, h);
        if (!root)
            return false;
        width = w;
        height = h;
        return !error();
    }
    ~Renderer() {
        if (!gl.DeleteProgram)
            return;
        for (auto &t : groups)
            discard(*t);
        for (auto &scope : rasterScopes)
            for (auto &t : scope.groups) discard(*t);
        for (auto &[key,raster] : rasters) discard(*raster.target);
        if (root)
            discard(*root);
        clearTemporaryTargets();
        if (effect.framebuffer) gl.DeleteFramebuffers(1, &effect.framebuffer);
        if (effect.scratch[0]) gl.DeleteTextures(effect.scratch.size(), effect.scratch.data());
        if (effect.program) gl.DeleteProgram(effect.program);
        for (const auto &entry:colorPipelines) gl.DeleteProgram(entry.second.program);
        if (blendEffect.program) gl.DeleteProgram(blendEffect.program);
        for (auto &[key, clip] : clips)
            discard(*clip.target);
        for (auto &[key, i] : images)
            gl.DeleteTextures(1, &i.texture);
        for (auto &a : atlases)
            gl.DeleteTextures(1, &a.texture);
        if (gradientTexture)
            gl.DeleteTextures(1, &gradientTexture);
        if (gradientBuffer)
            gl.DeleteBuffers(1, &gradientBuffer);
        if (vbo)
            gl.DeleteBuffers(1, &vbo);
        if (vao)
            gl.DeleteVertexArrays(1, &vao);
        if (fastBindings.program)
            gl.DeleteProgram(fastBindings.program);
        if (externalBindings.program)
            gl.DeleteProgram(externalBindings.program);
        if (strictBindings.program)
            gl.DeleteProgram(strictBindings.program);
        if (gradientBindings.program)gl.DeleteProgram(gradientBindings.program);
    }
    void resolve(Target &t, int left, int bottom, int right, int top) {
        gl.Disable(GL_SCISSOR_TEST);
        gl.BindFramebuffer(GL_READ_FRAMEBUFFER, t.fbo);
        gl.BindFramebuffer(GL_DRAW_FRAMEBUFFER, t.resolve);
        gl.BlitFramebuffer(left, bottom, right, top, left, bottom, right, top, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        stats.resolves++;
    }
    void resolve(Target &t) { resolve(t, 0, 0, width, height); }
    void setColor(uint32_t argb) {
        gl.Uniform4f(color, ((argb >> 16) & 255) / 255.f, ((argb >> 8) & 255) / 255.f,
                     (argb & 255) / 255.f, (argb >> 24) / 255.f);
    }
    void state(const mine_ui_gpu_state &s, int shaderMode, float alpha = 1, bool strict = false, bool adaptive=false, bool external=false) {
        const auto &bindings = external ? externalBindings : shaderMode==5 ? (strict ? strictBindings : adaptive ? gradientBindings : fastBindings) : fastBindings;
        if (program != bindings.program)
            static_cast<ShaderBindings &>(*this) = bindings;
        gl.BindFramebuffer(GL_FRAMEBUFFER, target().fbo);
        gl.Viewport(0, 0, width, height);
        gl.Disable(GL_DEPTH_TEST);
        gl.Disable(GL_CULL_FACE);
        gl.Disable(GL_DITHER);
#ifndef MINE_UI_GLES
        gl.Disable(GL_FRAMEBUFFER_SRGB);
        gl.Enable(GL_MULTISAMPLE);
#endif
        gl.Disable(GL_SAMPLE_ALPHA_TO_COVERAGE);
        gl.Disable(GL_SAMPLE_COVERAGE);
        gl.Enable(GL_SCISSOR_TEST);
        auto [left, top, right, bottom] = scissor(s.left, s.top, s.right, s.bottom);
        gl.Scissor(left, height - bottom, right - left, bottom - top);
        gl.UseProgram(program);
        gl.Uniform2f(viewport, width, height);
        gl.Uniform3f(xaxis, s.xx, s.xy, s.tx);
        gl.Uniform3f(yaxis, s.yx, s.yy, s.ty);
        gl.Uniform1i(mode, shaderMode);
        gl.Uniform1i(operation, s.blend);
        gl.Uniform1f(opacity, alpha);
        setColor(s.color);
        gl.Uniform1i(hasClip, s.mask != 0);
        if (s.mask) {
            gl.ActiveTexture(GL_TEXTURE2);
            gl.BindTexture(GL_TEXTURE_2D, clips.at(s.mask).target->texture);
        }
        gl.Enable(GL_BLEND);
        gl.BlendEquation(GL_FUNC_ADD);
#ifdef MINE_UI_GLES
        constexpr GLenum inverseCoverage = GL_ONE_MINUS_SRC1_ALPHA_EXT;
#else
        constexpr GLenum inverseCoverage = GL_ONE_MINUS_SRC1_ALPHA;
#endif
        if (!dualSource && s.blend == MINE_UI_CLEAR) {
            gl.BlendFunc(GL_ZERO, GL_ONE_MINUS_SRC_ALPHA);
        } else {
            gl.BlendFunc(GL_ONE, dualSource && s.blend != MINE_UI_SOURCE_OVER ? inverseCoverage :
                                                                              GL_ONE_MINUS_SRC_ALPHA);
        }
        gl.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        gl.BindVertexArray(vao);
        gl.BindBuffer(GL_ARRAY_BUFFER, vbo);
    }
    void vertices(GLenum primitive, const Vertex *data, size_t count) {
        gl.BufferData(GL_ARRAY_BUFFER, count * sizeof(Vertex), data, GL_STREAM_DRAW);
        gl.DrawArrays(primitive, 0, count);
        stats.draw_calls++;
    }
    void quad(const struct mine_ui_gpu_rect &r, float u0 = 0, float v0 = 0, float u1 = 1,
              float v1 = 1) {
        float x = r.x, y = r.y, X = r.x + r.width, Y = r.y + r.height;
        Vertex v[] = {{x, y, u0, v0}, {X, y, u1, v0}, {X, Y, u1, v1},
                      {x, y, u0, v0}, {X, Y, u1, v1}, {x, Y, u0, v1}};
        vertices(GL_TRIANGLES, v, 6);
    }
};
std::mutex handlesMutex;
std::unordered_map<uint64_t, std::unique_ptr<Renderer>> handles;
uint64_t rendererSerial = 0;
thread_local mine::UIReplayScope *replayScope = nullptr;
bool Renderer::drawError() {
    return !(replayScope && replayScope->deferDrawErrorCheck(this)) && error();
}
Renderer *get(uint64_t h) {
    std::lock_guard lock(handlesMutex);
    auto it = handles.find(h);
    if (it == handles.end())
        return nullptr;
    auto *renderer = it->second.get();
    if (replayScope && replayScope->matches(h, renderer))
        return renderer;
    return renderer->current() ? renderer : nullptr;
}
bool size(uint32_t w, uint32_t h) {
    return w && h && w <= 16384 && h <= 16384;
}
bool coordinate(double x) {
    return std::isfinite(x) && std::abs(x) < 1e8;
}
bool valid(const mine_ui_gpu_state *s) {
    return s && coordinate(s->xx) && coordinate(s->xy) && coordinate(s->yx) && coordinate(s->yy) &&
           coordinate(s->tx) && coordinate(s->ty) && s->right >= s->left && s->bottom >= s->top &&
           s->blend <= MINE_UI_CLEAR;
}
bool valid(const struct mine_ui_gpu_rect *r) {
    return r && coordinate(r->x) && coordinate(r->y) && coordinate(r->width) &&
           coordinate(r->height) && r->width >= 0 && r->height >= 0;
}
bool validDrawState(const Renderer &r, const mine_ui_gpu_state *s) {
    // A translucent source copy needs independent alpha and coverage. Let
    // the caller repaint on the CPU when the driver only has one output.
    return valid(s) && r.validMask(s->mask) && (r.dualSource || s->blend != MINE_UI_COPY);
}
bool validImageDraw(const Renderer &r, const mine_ui_gpu_state *s,
                    const struct mine_ui_gpu_rect *source,
                    const struct mine_ui_gpu_rect *destination, float alpha) {
    return validDrawState(r, s) && valid(source) && valid(destination) &&
           std::isfinite(alpha) && alpha >= 0 && alpha <= 1;
}
mine_ui_gpu_state full(Renderer &r) {
    return {1, 0, 0, 1, 0, 0, 0, 0, int(r.width), int(r.height), 0xffffffff, MINE_UI_COPY, 0};
}
} // namespace

namespace mine {
bool ui_gpu_image_is_clipped(uint64_t h, const mine_ui_gpu_state *state,
                            const struct mine_ui_gpu_rect *source,
                            const struct mine_ui_gpu_rect *destination, float alpha) {
    std::lock_guard lock(handlesMutex);
    auto it = handles.find(h);
    if (it == handles.end())
        return false;
    const auto &renderer = *it->second;
    if (renderer.thread != std::this_thread::get_id() ||
        !validImageDraw(renderer, state, source, destination, alpha))
        return false;
    // This is the same device-pixel scissor used for drawing, including the
    // current render target's damage. It can be checked with any EGL context.
    auto [left, top, right, bottom] =
        renderer.scissor(state->left, state->top, state->right, state->bottom);
    return left == right || top == bottom;
}

int ui_gpu_destroy_renderer(uint64_t handle,EGLDisplay display,EGLSurface surface) {
    std::lock_guard lock(handlesMutex);
    auto it = handles.find(handle);
    if (it == handles.end() || !it->second->current())
        return -1;
    // EGL defers destruction while this validated renderer's context is
    // current. No handle is consumed on failure.
    if(surface!=EGL_NO_SURFACE && !eglDestroySurface(display,surface))return -1;
    handles.erase(it);
    return 0;
}
UIReplayScope::UIReplayScope(uint64_t h, ErrorChecks checks)
    : owner_(std::this_thread::get_id()), errorChecks_(checks) {
    std::lock_guard lock(handlesMutex);
    auto it = handles.find(h);
    // Deliberately do not call get(): even nested scopes independently verify
    // the current EGL context before reusing it for their own closed interval.
    if (it == handles.end() || !it->second->current())
        return;
    renderer_ = it->second.get();
    handle_ = h;
    previous_ = replayScope;
    replayScope = this;
}
bool UIReplayScope::deferDrawErrorCheck(const void *renderer) noexcept {
    if (errorChecks_ != ErrorChecks::AtReplayEnd || renderer_ != renderer) return false;
    deferredDrawErrors_ = true;
    return true;
}
bool UIReplayScope::checkDrawErrors() noexcept {
    if (!deferredDrawErrors_) return false;
    deferredDrawErrors_ = false;
    return static_cast<Renderer *>(renderer_)->error();
}
UIReplayScope::~UIReplayScope() noexcept {
    if (active()) {
        checkDrawErrors();
        replayScope = previous_;
    }
}
} // namespace mine

extern "C" {
uint64_t mine_ui_gpu_create(uint32_t w, uint32_t h, uint32_t samples) {
    if (!size(w, h))
        return 0;
    auto renderer = std::make_unique<Renderer>();
    if (!renderer->initialize(w, h, samples))
        return 0;
    std::lock_guard lock(handlesMutex);
    auto handle = ++rendererSerial;
    handles.emplace(handle, std::move(renderer));
    return handle;
}
int mine_ui_gpu_destroy(uint64_t handle) {
    return mine::ui_gpu_destroy_renderer(handle,EGL_NO_DISPLAY,EGL_NO_SURFACE);
}
int mine_ui_gpu_resize(uint64_t h, uint32_t w, uint32_t height) {
    auto *r = get(h);
    if (!r || !size(w, height) || !r->groups.empty() || !r->rasterScopes.empty())
        return -1;
    if (r->width == w && r->height == height)
        return 0;
    auto target = r->makeTarget(w, height);
    if (!target)
        return -1;
    r->discard(*r->root);
    r->clearTemporaryTargets();
    r->root = std::move(target);
    r->width = w;
    r->height = height;
    r->partialFrame = false;
    return 0;
}
int mine_ui_gpu_begin(uint64_t h, uint32_t color) {
    return mine_ui_gpu_begin_region(h, color, 0, 0, INT32_MAX, INT32_MAX);
}
int mine_ui_gpu_begin_region(uint64_t h, uint32_t color, int left, int top, int right, int bottom) {
    auto *r = get(h);
    if (!r || right < left || bottom < top || !r->rasterScopes.empty())
        return -1;
    for (auto &group : r->groups)
        r->discard(*group);
    r->groups.clear();
    auto &g = r->gl;
    g.BindFramebuffer(GL_FRAMEBUFFER, r->root->fbo);
    r->partialFrame = false;
    r->frameDamage = r->scissor(left, top, right, bottom);
    auto bounds = r->frameDamage;
    r->partialFrame = bounds.left || bounds.top || bounds.right != int(r->width) || bounds.bottom != int(r->height);
    if (r->partialFrame) {
        g.Enable(GL_SCISSOR_TEST);
        g.Scissor(bounds.left, r->height - bounds.bottom, bounds.right - bounds.left, bounds.bottom - bounds.top);
    } else g.Disable(GL_SCISSOR_TEST);
    g.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    g.StencilMask(255);
    g.ClearStencil(0);
    g.ClearColor(((color >> 16) & 255) / 255.f, ((color >> 8) & 255) / 255.f, (color & 255) / 255.f,
                 (color >> 24) / 255.f);
    g.Clear(GL_COLOR_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    g.Disable(GL_STENCIL_TEST);
    return r->error() ? -1 : 0;
}
int mine_ui_gpu_rect(uint64_t h, const mine_ui_gpu_state *s, const struct mine_ui_gpu_rect *rect) {
    auto *r = get(h);
    if (!r || !valid(s) || !valid(rect) || !r->validMask(s->mask))
        return -1;
    // An opaque solid fill writes the same result with either blend mode,
    // including where the GPU clip applies fractional coverage.
    mine_ui_gpu_state state = *s;
    if (!r->dualSource && state.blend == MINE_UI_COPY && (state.color >> 24) == 255)
        state.blend = MINE_UI_SOURCE_OVER;
    r->state(state, 0);
    r->gl.Disable(GL_STENCIL_TEST);
    if (!r->dualSource && state.blend == MINE_UI_COPY) {
        r->gl.Uniform1i(r->operation, MINE_UI_CLEAR);
        r->gl.BlendFunc(GL_ZERO, GL_ONE_MINUS_SRC_ALPHA);
        r->quad(*rect);
        r->gl.Uniform1i(r->operation, MINE_UI_COPY);
        r->gl.BlendFunc(GL_ONE, GL_ONE);
    }
    r->quad(*rect);
    r->stats.rects++;
    return r->drawError() ? -1 : 0;
}
uint64_t mine_ui_gpu_image_texture(uint64_t h,uint32_t texture,uint32_t width,uint32_t height,uint32_t transfer,bool external) {
    auto*r=get(h);if(!r||!texture||!size(width,height)||transfer>MINE_UI_IMAGE_LINEAR_SRGB)return 0;
    if(external&&!r->externalBindings.program&&!r->compileProgram(false,r->externalBindings,false,true))return 0;
    uint64_t image=++r->serial;
    try{r->images.emplace(image,Image{texture,width,height,0,transfer,external});}catch(...){return 0;}
    return image;
}
uint64_t mine_ui_gpu_image_upload(uint64_t h, uint64_t image, uint64_t version, uint32_t w,
                                  uint32_t height, uint32_t stride, const uint32_t *pixels) {
    auto *r = get(h);
    if (!r || !size(w, height) || !pixels || stride < uint64_t(w) * 4 || stride % 4)
        return 0;
    if (image && !r->images.count(image))
        return 0;
    if (!image)
        image = ++r->serial;
    auto &i = r->images[image];
    if (i.texture && i.version == version && i.width == w && i.height == height)
        return image;
    auto &g = r->gl;
    if (!i.texture)
        g.GenTextures(1, &i.texture);
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, i.texture);
    r->textureParameters();
    g.BindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    g.PixelStorei(GL_UNPACK_ALIGNMENT, 4);
#ifdef MINE_UI_GLES
    std::vector<uint32_t> rgba(size_t(w) * height);
    for (uint32_t row = 0; row < height; ++row) {
        const auto *start = pixels + size_t(row) * (stride / 4);
        std::transform(start, start + w, rgba.data() + size_t(row) * w, swapRedBlue);
    }
    g.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    g.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba.data());
#else
    g.PixelStorei(GL_UNPACK_ROW_LENGTH, stride / 4);
    g.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, height, 0, GL_BGRA, GL_UNSIGNED_BYTE, pixels);
    g.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
#endif
    if (r->error()) {
        mine_ui_gpu_image_release(h, image);
        return 0;
    }
    i.width = w;
    i.height = height;
    i.version = version;
    r->stats.upload_bytes += uint64_t(w) * height * 4;
    return image;
}
int mine_ui_gpu_image_release(uint64_t h, uint64_t image) {
    auto *r = get(h);
    if (!r)
        return -1;
    auto it = r->images.find(image);
    if (it == r->images.end())
        return -1;
    r->gl.DeleteTextures(1, &it->second.texture);
    r->images.erase(it);
    return 0;
}
int mine_ui_gpu_image(uint64_t h, const mine_ui_gpu_state *s, uint64_t image,
                      const struct mine_ui_gpu_rect *source,
                      const struct mine_ui_gpu_rect *destination, float alpha, int flip,
                      int linear) {
    return mine_ui_gpu_image_clamped(h, s, image, source, destination, alpha, flip, linear,
                                     nullptr);
}
int mine_ui_gpu_image_clamped(uint64_t h, const mine_ui_gpu_state *s, uint64_t image,
                              const struct mine_ui_gpu_rect *source,
                              const struct mine_ui_gpu_rect *destination, float alpha, int flip,
                              int linear, const struct mine_ui_gpu_rect *clampRect) {
    auto *r = get(h);
    if (!r || !validImageDraw(*r, s, source, destination, alpha))
        return -1;
    auto it = r->images.find(image);
    if (it == r->images.end())
        return -1;
    const auto &i = it->second;
    struct mine_ui_gpu_rect bounds{0, 0, double(i.width), double(i.height)};
    if (clampRect) {
        if (!valid(clampRect))
            return -1;
        double left = std::clamp(clampRect->x, 0., double(i.width)),
               top = std::clamp(clampRect->y, 0., double(i.height));
        double right = std::clamp(clampRect->x + clampRect->width, left, double(i.width));
        double bottom = std::clamp(clampRect->y + clampRect->height, top, double(i.height));
        bounds = {left, top, right - left, bottom - top};
    }
    r->state(*s,i.transfer==MINE_UI_IMAGE_LINEAR_SRGB ? 6 : 1,alpha,false,false,i.external);
    r->gl.Disable(GL_STENCIL_TEST);
    const GLenum target=i.external?mine::uiExternalTexture:GL_TEXTURE_2D;
    r->gl.ActiveTexture(i.external?GL_TEXTURE4:GL_TEXTURE0);
    r->gl.BindTexture(target, i.texture);
    r->textureParameters(linear != 0,target);
    double insetX = std::min(.5, bounds.width * .5), insetY = std::min(.5, bounds.height * .5);
    r->gl.Uniform4f(r->sampleClamp, (bounds.x + insetX) / i.width, (bounds.y + insetY) / i.height,
                    (bounds.x + bounds.width - insetX) / i.width,
                    (bounds.y + bounds.height - insetY) / i.height);
    float x = source->x / i.width, X = (source->x + source->width) / i.width,
          y = source->y / i.height, Y = (source->y + source->height) / i.height;
    r->quad(*destination, x, flip ? Y : y, X, flip ? y : Y);
    r->stats.images++;
    return r->drawError() ? -1 : 0;
}
int mine_ui_gpu_image_sliced(uint64_t h, const mine_ui_gpu_state *s, uint64_t image,
                             const struct mine_ui_gpu_rect *destination, float alpha, int invert,
                             int linear, const mine_ui_gpu_slices *slices) {
    auto *r = get(h);
    if (!r || !valid(s) || !r->validMask(s->mask) || !valid(destination) || !slices ||
        !coordinate(slices->image_width) || !coordinate(slices->image_height) ||
        slices->image_width <= 0 || slices->image_height <= 0 || !coordinate(slices->left) ||
        !coordinate(slices->bottom) || !coordinate(slices->right) || !coordinate(slices->top) ||
        !valid(&slices->source) || !std::isfinite(alpha) || alpha < 0 || alpha > 1)
        return -1;
    auto it = r->images.find(image);
    if (it == r->images.end())
        return -1;
    if (!destination->width || !destination->height)
        return 0;
    double determinant = s->xx * s->yy - s->xy * s->yx;
    if (!std::isfinite(determinant) || determinant == 0)
        return 0;
    double invXX = s->yy / determinant, invXY = -s->xy / determinant;
    double invYX = -s->yx / determinant, invYY = s->xx / determinant;
    double invTX = -(invXX * s->tx + invXY * s->ty), invTY = -(invYX * s->tx + invYY * s->ty);
    double left = 0, top = 0, right = 0, bottom = 0;
    bool first = true;
    for (double x : {destination->x, destination->x + destination->width})
        for (double y : {destination->y, destination->y + destination->height}) {
            double px = s->xx * x + s->xy * y + s->tx, py = s->yx * x + s->yy * y + s->ty;
            if (!coordinate(px) || !coordinate(py))
                return -1;
            if (first) {
                left = right = px;
                top = bottom = py;
                first = false;
            } else {
                left = std::min(left, px);
                right = std::max(right, px);
                top = std::min(top, py);
                bottom = std::max(bottom, py);
            }
        }
    left = std::max(std::floor(left), double(s->left));
    right = std::min(std::ceil(right), double(s->right));
    top = std::max(std::floor(top), double(s->top));
    bottom = std::min(std::ceil(bottom), double(s->bottom));
    if (right <= left || bottom <= top)
        return 0;
    auto cover = *s;
    cover.xx = cover.yy = 1;
    cover.xy = cover.yx = cover.tx = cover.ty = 0;
    r->state(cover, 4, alpha);
    auto &g = r->gl;
    g.Disable(GL_STENCIL_TEST);
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, it->second.texture);
    r->textureParameters(linear != 0);
    g.Uniform4f(r->sliceSizes, slices->image_width, slices->image_height, destination->width,
                destination->height);
    g.Uniform4f(r->sliceCaps, slices->left, slices->bottom, slices->right, slices->top);
    g.Uniform2f(r->imageSize, it->second.width, it->second.height);
    g.Uniform1i(r->sliceTile, slices->tile != 0);
    g.Uniform1i(r->sliceInvert, invert != 0);
    g.Uniform1i(r->sliceEnabled, slices->sliced != 0);
    g.Uniform1i(r->sliceLinear, linear != 0);
    g.Uniform4f(r->sliceSource, slices->source.x, slices->source.y, slices->source.width,
                slices->source.height);
    g.Uniform3f(r->sliceUnitX, invXX, invXY, invTX - destination->x);
    g.Uniform3f(r->sliceUnitY, invYX, invYY, invTY - destination->y);
    const struct mine_ui_gpu_rect quad = {left, top, right - left, bottom - top};
    if (!r->dualSource && s->blend == MINE_UI_COPY) {
        // Source copy needs the image alpha and geometric coverage separately.
        // Attenuate the destination, then add the premultiplied source using
        // the same coverage, clip and sampling coordinates on both passes.
        g.Uniform1i(r->operation, MINE_UI_CLEAR);
        g.BlendFunc(GL_ZERO, GL_ONE_MINUS_SRC_ALPHA);
        r->quad(quad);
        g.Uniform1i(r->operation, MINE_UI_COPY);
        g.BlendFunc(GL_ONE, GL_ONE);
    }
    r->quad(quad);
    r->stats.images++;
    return r->drawError() ? -1 : 0;
}
int mine_ui_gpu_gradient(uint64_t h, const mine_ui_gpu_state *s,
                         const struct mine_ui_gpu_rect *bounds,
                         const struct mine_ui_gpu_gradient *gradient,
                         const mine_ui_gpu_gradient_stop *stops, uint32_t count) {
    auto *r = get(h);
    if (!r || !validDrawState(*r, s) || !valid(bounds) || !gradient || !stops ||
        !count || !coordinate(gradient->center_x) || !coordinate(gradient->center_y) ||
        !coordinate(gradient->axis_x) || !coordinate(gradient->axis_y) ||
        gradient->radial > MINE_UI_GRADIENT_ANGULAR ||
        !std::isfinite(gradient->denominator) || std::abs(gradient->denominator) > 1e30)
        return -1;
    // Exact duplicate-stop comparisons need the same double precision as the
    // AppKit sampler. Other primitives remain available on OpenGL 3.3 contexts
    // without FP64/precise shader support; the caller can repaint that frame.
    if (!r->gl.TexBuffer)
        return -1;
#ifndef MINE_UI_GLES
    if (!r->gl.Uniform3dv || !r->gl.Uniform2dv) return -1;
#endif
    if ((gradient->radial == MINE_UI_GRADIENT_ANGULAR ? gradient->denominator == 0 : gradient->denominator <= 0) ||
        !bounds->width || !bounds->height)
        return 0;
    GLint maxTexels = 0;
    auto &g = r->gl;
    g.GetIntegerv(GL_MAX_TEXTURE_BUFFER_SIZE, &maxTexels);
    if (count > INT32_MAX / 3 || uint64_t(count) * 3 > uint32_t(maxTexels))
        return -1;
    std::vector<std::array<double, 6>> data;
    data.reserve(count);
    bool strict = false, simpleStops = true;
    double maxSlope=0;
    for (uint32_t i = 0; i < count; i++) {
        const auto &stop = stops[i];
        if (!std::isfinite(stop.location) || stop.location < 0 || stop.location > 1 ||
            (i && stop.location < stops[i - 1].location) || !std::isfinite(stop.red) ||
            !std::isfinite(stop.green) || !std::isfinite(stop.blue) || !std::isfinite(stop.alpha))
            return -1;
        data.push_back({stop.location, stop.red, stop.green, stop.blue, stop.alpha, 0});
        strict |= i && float(stop.location) <= float(stops[i - 1].location);
        simpleStops &= stop.red >= 0 && stop.red <= 1 && stop.green >= 0 && stop.green <= 1 &&
                       stop.blue >= 0 && stop.blue <= 1 && stop.alpha >= 0 && stop.alpha <= 1;
#ifndef MINE_UI_GLES
        simpleStops &= stop.alpha == 1;
#endif
        if(i && stop.location>stops[i-1].location){
            double gap=stop.location-stops[i-1].location;
            maxSlope=std::max({maxSlope,std::abs(stop.red-stops[i-1].red)/gap,std::abs(stop.green-stops[i-1].green)/gap,std::abs(stop.blue-stops[i-1].blue)/gap});
            maxSlope=std::max(maxSlope,std::abs(stop.alpha-stops[i-1].alpha)/gap);
        }
    }
    double determinant = s->xx * s->yy - s->xy * s->yx;
    if (!std::isfinite(determinant) || determinant == 0)
        return 0;
    double invXX = s->yy / determinant, invXY = -s->xy / determinant;
    double invYX = -s->yx / determinant, invYY = s->xx / determinant;
    double invTX = (s->xy * s->ty - s->yy * s->tx) / determinant;
    double invTY = (s->yx * s->tx - s->xx * s->ty) / determinant;
    double left = 0, top = 0, right = 0, bottom = 0;
    bool first = true;
    for (double x : {bounds->x, bounds->x + bounds->width})
        for (double y : {bounds->y, bounds->y + bounds->height}) {
            double px = s->xx * x + s->xy * y + s->tx, py = s->yx * x + s->yy * y + s->ty;
            if (!coordinate(px) || !coordinate(py))
                return -1;
            if (first) {
                left = right = px;
                top = bottom = py;
                first = false;
            } else {
                left = std::min(left, px);
                right = std::max(right, px);
                top = std::min(top, py);
                bottom = std::max(bottom, py);
            }
        }
    left = std::max(std::floor(left), double(s->left));
    right = std::min(std::ceil(right), double(s->right));
    top = std::max(std::floor(top), double(s->top));
    bottom = std::min(std::ceil(bottom), double(s->bottom));
    if (right <= left || bottom <= top)
        return 0;
    auto cover = *s;
    cover.xx = cover.yy = 1;
    cover.xy = cover.yx = cover.tx = cover.ty = 0;
    // The light program is safe for fully opaque linear gradients only when
    // a conservative binary32 error budget bounds color error below 1/4 byte.
    // Other data retains the adaptive/strict precision programs; no vendor or
    // application identity influences the selection.
    bool simple=simpleStops&&!gradient->radial&&!strict&&!gradient->reserved;
    auto normalOrZero=[](double v){double a=std::abs(v);return v==0 || (a>=0x1p-126 && a<=0x1.fffffep127);};
    for(double v:{invXX,invXY,invYX,invYY,invTX,invTY,gradient->center_x,gradient->center_y,gradient->axis_x,gradient->axis_y,gradient->denominator})simple&=normalOrZero(v);
    for(const auto&stop: data)for(double v:stop)simple&=normalOrZero(v);
    if(simple){
        constexpr double epsilon=0x1p-19; // 16 binary32 machine epsilons
        double maxX=std::max(std::abs(left+.5),std::abs(right-.5));
        double maxY=std::max(std::abs(top+.5),std::abs(bottom-.5));
        double px=0,py=0;
        for(double x:{left+.5,right-.5})for(double y:{top+.5,bottom-.5}){
            px=std::max(px,std::abs(invXX*x+invXY*y+invTX-gradient->center_x));
            py=std::max(py,std::abs(invYX*x+invYY*y+invTY-gradient->center_y));
        }
        double errorX=epsilon*(std::abs(invXX)*maxX+std::abs(invXY)*maxY+std::abs(invTX)+std::abs(gradient->center_x)+px+1);
        double errorY=epsilon*(std::abs(invYX)*maxX+std::abs(invYY)*maxY+std::abs(invTY)+std::abs(gradient->center_y)+py+1);
        double projection=std::abs(gradient->axis_x)*px+std::abs(gradient->axis_y)*py;
        double projectionError=std::abs(gradient->axis_x)*errorX+std::abs(gradient->axis_y)*errorY+2*epsilon*projection;
        double positionError=projectionError/gradient->denominator+epsilon*(1.5+projection/gradient->denominator);
        constexpr double maxNormal=0x1p125; // leave headroom for binary32 sums/products
        simple&=std::abs(invXX)*maxX+std::abs(invXY)*maxY+std::abs(invTX)+std::abs(gradient->center_x)<maxNormal;
        simple&=std::abs(invYX)*maxX+std::abs(invYY)*maxY+std::abs(invTY)+std::abs(gradient->center_y)<maxNormal;
        simple&=projection<maxNormal;
        double colorError=(positionError+4*epsilon)*maxSlope+8*epsilon;
        simple&=std::isfinite(colorError)&&colorError<.25/255;
    }
#ifdef MINE_UI_GLES
    // Keep the buffer sampler out of ordinary fills, masks and images. A new
    // window can draw all of these before it uploads its first gradient.
    if (!simple || !r->ensureGradientProgram()) return -1;
    r->state(cover,5,1,false,true);
#else
    if(strict ? !r->ensureStrictProgram() : (!simple&&!r->ensureGradientProgram()))return -1;
    if ((strict?r->strictBindings:simple?r->fastBindings:r->gradientBindings).gradientCenter<0)return -1;
    r->state(cover,5,1,strict,!simple);
#endif
    g.Disable(GL_STENCIL_TEST);
    g.ActiveTexture(GL_TEXTURE3);
    g.BindTexture(GL_TEXTURE_BUFFER, r->gradientTexture);
    g.BindBuffer(GL_TEXTURE_BUFFER, r->gradientBuffer);
#ifdef MINE_UI_GLES
    std::vector<std::array<float,8>> mobileStops;
    mobileStops.reserve(count);
    for (const auto &stop : data)
        mobileStops.push_back({float(stop[0]),0,0,0,float(stop[1]),float(stop[2]),float(stop[3]),float(stop[4])});
    g.BufferData(GL_TEXTURE_BUFFER, mobileStops.size()*sizeof(mobileStops[0]), mobileStops.data(), GL_STREAM_DRAW);
#else
    g.BufferData(GL_TEXTURE_BUFFER, data.size() * sizeof(data[0]), data.data(), GL_STREAM_DRAW);
#endif
    g.TexBuffer(GL_TEXTURE_BUFFER, GL_RGBA32UI, r->gradientBuffer);
    g.Uniform1i(r->gradientCount, count);
    g.Uniform1i(r->gradientRadial, gradient->radial);
    g.Uniform1i(r->gradientStrict, strict);
    g.Uniform1i(r->gradientOptions, gradient->reserved);
#ifdef MINE_UI_GLES
    g.Uniform3f(r->gradientMapX, invXX, invXY, invTX);
    g.Uniform3f(r->gradientMapY, invYX, invYY, invTY);
    g.Uniform3f(r->gradientAxis, gradient->axis_x, gradient->axis_y, gradient->denominator);
    g.Uniform2f(r->gradientCenter, gradient->center_x, gradient->center_y);
#else
    const double mapX[] = {invXX, invXY, invTX}, mapY[] = {invYX, invYY, invTY};
    const double axis[] = {gradient->axis_x, gradient->axis_y, gradient->denominator};
    const double center[] = {gradient->center_x, gradient->center_y};
    g.Uniform3dv(r->gradientMapX, 1, mapX);
    g.Uniform3dv(r->gradientMapY, 1, mapY);
    g.Uniform3dv(r->gradientAxis, 1, axis);
    g.Uniform2dv(r->gradientCenter, 1, center);
#endif
    r->quad({left, top, right - left, bottom - top});
    r->stats.rects++;
    r->stats.upload_bytes += data.size() * sizeof(data[0]);
    return r->drawError() ? -1 : 0;
}
int mine_ui_gpu_path(uint64_t h, const mine_ui_gpu_state *s, const mine_ui_gpu_point *points,
                     uint32_t n, const uint32_t *ends, uint32_t contours, uint32_t rule) {
    auto *r = get(h);
    if (!r || !validDrawState(*r, s) || (n && !points) || (contours && !ends) ||
        rule > MINE_UI_EVEN_ODD || n > INT32_MAX)
        return -1;
    if (!n && !contours)
        return 0;
    if (!contours || ends[contours - 1] != n)
        return -1;
    double left = 0, top = 0, right = 0, bottom = 0;
    bool first = true;
    uint32_t start = 0;
    for (uint32_t i = 0; i < contours; i++) {
        if (ends[i] < start || ends[i] > n)
            return -1;
        start = ends[i];
    }
    std::vector<Vertex> vertices;
    vertices.reserve(n);
    for (uint32_t i = 0; i < n; i++) {
        if (!coordinate(points[i].x) || !coordinate(points[i].y))
            return -1;
        double x = s->xx * points[i].x + s->xy * points[i].y + s->tx,
               y = s->yx * points[i].x + s->yy * points[i].y + s->ty;
        if (!coordinate(x) || !coordinate(y))
            return -1;
        if (first) {
            left = right = x;
            top = bottom = y;
            first = false;
        } else {
            left = std::min(left, x);
            right = std::max(right, x);
            top = std::min(top, y);
            bottom = std::max(bottom, y);
        }
        vertices.push_back({float(points[i].x), float(points[i].y), 0, 0});
    }
    // Only the cover quad consumes this path's stencil values. Bound the
    // clear and both passes to that quad, including a pixel of AA margin.
    auto bounds = *s;
    bounds.left = std::max(bounds.left, int(std::floor(left)) - 1);
    bounds.top = std::max(bounds.top, int(std::floor(top)) - 1);
    bounds.right = std::max(bounds.left, std::min(bounds.right, int(std::ceil(right)) + 1));
    bounds.bottom = std::max(bounds.top, std::min(bounds.bottom, int(std::ceil(bottom)) + 1));
    auto &g = r->gl;
    r->state(bounds, 0);
    g.Enable(GL_STENCIL_TEST);
    g.StencilMask(255);
    g.ClearStencil(0);
    g.Clear(GL_STENCIL_BUFFER_BIT);
    g.ColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE);
    g.StencilFunc(GL_ALWAYS, 0, 255);
    if (rule == MINE_UI_EVEN_ODD)
        g.StencilOp(GL_KEEP, GL_KEEP, GL_INVERT);
    else {
        g.StencilOpSeparate(GL_FRONT, GL_KEEP, GL_KEEP, GL_INCR_WRAP);
        g.StencilOpSeparate(GL_BACK, GL_KEEP, GL_KEEP, GL_DECR_WRAP);
    }
    // Preserve independent triangle fans and their order while uploading the
    // immutable path vertices once. Bound only the submission scratch arrays.
    std::array<GLint, 256> firsts;
    std::array<GLsizei, 256> counts;
    size_t used = 0;
    bool uploaded = false;
    auto submit = [&] {
        if (!used) return;
        if (!uploaded) {
            g.BufferData(GL_ARRAY_BUFFER, vertices.size() * sizeof(Vertex), vertices.data(), GL_STREAM_DRAW);
            uploaded = true;
        }
        if (g.MultiDrawArrays) {
            g.MultiDrawArrays(GL_TRIANGLE_FAN, firsts.data(), counts.data(), GLsizei(used));
        } else {
            for (size_t i = 0; i < used; ++i) g.DrawArrays(GL_TRIANGLE_FAN, firsts[i], counts[i]);
        }
        // Count the logical draw ranges, as with the original separate fans.
        r->stats.draw_calls += used;
        used = 0;
    };
    start = 0;
    for (uint32_t i = 0; i < contours; ++i) {
        uint32_t end = ends[i];
        if (end - start >= 3) {
            firsts[used] = GLint(start);
            counts[used++] = GLsizei(end - start);
            if (used == firsts.size()) submit();
        }
        start = end;
    }
    submit();
    g.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    g.StencilMask(0);
    g.StencilFunc(GL_NOTEQUAL, 0, 255);
    g.StencilOp(GL_KEEP, GL_KEEP, GL_KEEP);
    auto cover = bounds;
    cover.xx = cover.yy = 1;
    cover.xy = cover.yx = cover.tx = cover.ty = 0;
    r->state(cover, 0);
    r->quad({left, top, right - left, bottom - top});
    g.Disable(GL_STENCIL_TEST);
    g.StencilMask(255);
    r->stats.paths++;
    return r->drawError() ? -1 : 0;
}
uint64_t mine_ui_gpu_clip_path(uint64_t h, const mine_ui_gpu_state *s,
                               const mine_ui_gpu_point *points, uint32_t n, const uint32_t *ends,
                               uint32_t contours, uint32_t rule) {
    auto *r = get(h);
    if (!r || !valid(s) || !r->validMask(s->mask) || r->clipTarget)
        return 0;
    auto target = r->temporaryTarget();
    if (!target)
        return 0;
    auto &g = r->gl;
    g.BindFramebuffer(GL_FRAMEBUFFER, target->fbo);
    g.Disable(GL_SCISSOR_TEST);
    g.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    g.ClearColor(0, 0, 0, 0);
    g.StencilMask(255);
    g.ClearStencil(0);
    g.Clear(GL_COLOR_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    r->clipTarget = target.get();
    auto maskState = *s;
    maskState.color = 0xffffffff;
    // The new mask starts at zero and paints white into stencil coverage.
    maskState.blend = MINE_UI_SOURCE_OVER;
    int result = mine_ui_gpu_path(h, &maskState, points, n, ends, contours, rule);
    r->clipTarget = nullptr;
    if (result) {
        r->discard(*target);
        return 0;
    }
    r->resolve(*target);
    uint64_t id = ++r->serial;
    r->clips.emplace(id, Clip{std::move(target), r->width, r->height});
    return id;
}
int mine_ui_gpu_clip_release(uint64_t h, uint64_t mask) {
    auto *r = get(h);
    if (!r)
        return -1;
    auto it = r->clips.find(mask);
    if (it == r->clips.end())
        return -1;
    auto &clip = it->second;
    if (clip.width == r->width && clip.height == r->height)
        r->cacheTemporaryTarget(std::move(clip.target));
    else
        r->discard(*clip.target);
    r->clips.erase(it);
    return 0;
}
uint64_t mine_ui_gpu_glyph_mask(uint64_t h, const mine_ui_gpu_glyph_key *key, uint32_t w,
                                uint32_t height, uint32_t stride, const uint8_t *coverage) {
    auto *r = get(h);
    if (!r || !key || !key->font_owner || !w || !height || w > atlasSize - 2 ||
        height > atlasSize - 2 || stride < w || !coverage)
        return 0;
    auto cached = r->glyphCache.find(*key);
    if (cached != r->glyphCache.end())
        return cached->second;
    Atlas *atlas = nullptr;
    for (auto &a : r->atlases) {
        if (a.x + w + 1 > atlasSize) {
            a.x = 1;
            a.y += a.row + 1;
            a.row = 0;
        }
        if (a.y + height + 1 <= atlasSize) {
            atlas = &a;
            break;
        }
    }
    auto &g = r->gl;
    if (!atlas) {
        if (r->atlases.size() >= 8)
            return 0;
        Atlas a;
        g.GenTextures(1, &a.texture);
        g.ActiveTexture(GL_TEXTURE0);
        g.BindTexture(GL_TEXTURE_2D, a.texture);
        r->textureParameters(true);
        std::vector<uint8_t> zero(size_t(atlasSize) * atlasSize);
        g.BindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        g.PixelStorei(GL_UNPACK_ALIGNMENT, 1);
        g.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        g.TexImage2D(GL_TEXTURE_2D, 0, GL_R8, atlasSize, atlasSize, 0, GL_RED, GL_UNSIGNED_BYTE,
                     zero.data());
        r->atlases.push_back(a);
        atlas = &r->atlases.back();
    }
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, atlas->texture);
    g.BindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    g.PixelStorei(GL_UNPACK_ALIGNMENT, 1);
    g.PixelStorei(GL_UNPACK_ROW_LENGTH, stride);
    g.TexSubImage2D(GL_TEXTURE_2D, 0, atlas->x, atlas->y, w, height, GL_RED, GL_UNSIGNED_BYTE,
                    coverage);
    g.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    if (r->error())
        return 0;
    uint64_t id = ++r->serial;
    r->masks.emplace(id,
                     Mask{atlas->texture, float(atlas->x) / atlasSize, float(atlas->y) / atlasSize,
                          float(atlas->x + w) / atlasSize, float(atlas->y + height) / atlasSize});
    r->glyphCache.emplace(*key, id);
    atlas->x += w + 1;
    atlas->row = std::max(atlas->row, height);
    r->stats.upload_bytes += uint64_t(w) * height;
    return id;
}
uint64_t mine_ui_gpu_glyph_lookup(uint64_t h, const mine_ui_gpu_glyph_key *key) {
    auto *r = get(h);
    if (!r || !key)
        return 0;
    auto it = r->glyphCache.find(*key);
    return it == r->glyphCache.end() ? 0 : it->second;
}
int mine_ui_gpu_glyphs(uint64_t h, const mine_ui_gpu_state *s, const mine_ui_gpu_glyph_quad *quads,
                       uint32_t count) {
    auto *r = get(h);
    if (!r || !validDrawState(*r, s) || (count && !quads))
        return -1;
    for (uint32_t i = 0; i < count; i++)
        if (!valid(&quads[i].destination) || !r->masks.count(quads[i].mask))
            return -1;
    // Keep every glyph's original triangle order. A texture change or a
    // bounded chunk ends a draw, without imposing a limit on the input run.
    constexpr size_t chunkQuads = 1024;
    const size_t capacity = std::min<size_t>(count, chunkQuads) * 6;
    std::unique_ptr<Vertex[]> vertices(capacity ? new (std::nothrow) Vertex[capacity] : nullptr);
    if (capacity && !vertices) return -1;
    r->state(*s, 2);
    r->gl.Disable(GL_STENCIL_TEST);
    size_t used = 0;
    GLuint texture = 0;
    auto flush = [&] {
        if (!used) return;
        r->gl.ActiveTexture(GL_TEXTURE0);
        r->gl.BindTexture(GL_TEXTURE_2D, texture);
        r->vertices(GL_TRIANGLES, vertices.get(), used);
        used = 0;
    };
    for (uint32_t i = 0; i < count; i++) {
        const auto &m = r->masks.at(quads[i].mask);
        if (used && (m.texture != texture || used == capacity)) flush();
        texture = m.texture;
        const auto &q = quads[i].destination;
        // Use the same conversion and six vertices as Renderer::quad.
        float x = q.x, y = q.y, X = q.x + q.width, Y = q.y + q.height;
        Vertex v[] = {{x, y, m.left, m.top}, {X, y, m.right, m.top},
                      {X, Y, m.right, m.bottom}, {x, y, m.left, m.top},
                      {X, Y, m.right, m.bottom}, {x, Y, m.left, m.bottom}};
        std::copy(std::begin(v), std::end(v), vertices.get() + used);
        used += 6;
    }
    flush();
    r->stats.glyphs += count;
    return r->drawError() ? -1 : 0;
}
uint64_t mine_ui_gpu_raster_begin(uint64_t h,uint64_t handle,uint32_t width,uint32_t height) {
    auto *r=get(h);
    bool created=!handle;
    if(!r || !size(width,height) || r->clipTarget || r->rasterScopes.size()>=16) return 0;
    for(const auto &scope:r->rasterScopes)if(scope.handle==handle)return 0;
    auto it=r->rasters.find(handle);
    if(handle && it==r->rasters.end())return 0;
    if(!handle) {
        auto target=r->makeTarget(width,height);if(!target)return 0;
        handle=++r->serial;
        it=r->rasters.emplace(handle,Renderer::Raster{std::move(target),width,height,false}).first;
        ++r->rasterStats.creates;++r->rasterStats.live;
        r->rasterStats.pixels+=uint64_t(width)*height;
    } else if(it->second.width!=width || it->second.height!=height) {
        auto target=r->makeTarget(width,height);if(!target)return 0;
        r->rasterStats.pixels-=uint64_t(it->second.width)*it->second.height;
        r->discard(*it->second.target);it->second={std::move(target),width,height,false};
        r->rasterStats.pixels+=uint64_t(width)*height;
    }
    r->rasterScopes.push_back({handle,r->rasterTarget,r->width,r->height,r->partialFrame,r->frameDamage,std::move(r->groups)});
    r->rasterTarget=it->second.target.get();r->width=width;r->height=height;r->partialFrame=false;
    it->second.ready=false;r->groups.clear();
    auto &g=r->gl;g.BindFramebuffer(GL_FRAMEBUFFER,r->rasterTarget->fbo);
    g.Disable(GL_SCISSOR_TEST);g.ColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
    g.StencilMask(255);g.ClearStencil(0);g.ClearColor(0,0,0,0);g.Clear(GL_COLOR_BUFFER_BIT|GL_STENCIL_BUFFER_BIT);
    ++r->rasterStats.builds;
    if(r->error()){mine_ui_gpu_raster_end(h,handle,0);if(created)mine_ui_gpu_raster_release(h,handle);return 0;}
    return handle;
}
int mine_ui_gpu_raster_end(uint64_t h,uint64_t handle,int commit) {
    auto *r=get(h);
    if(!r || r->rasterScopes.empty() || r->rasterScopes.back().handle!=handle)return -1;
    auto it=r->rasters.find(handle);if(it==r->rasters.end())return -1;
    bool success=commit && r->groups.empty() && !r->clipTarget;
    if(success){r->resolve(*it->second.target);success=!r->error();}
    for(auto &group:r->groups)r->discard(*group);
    auto scope=std::move(r->rasterScopes.back());r->rasterScopes.pop_back();
    r->rasterTarget=scope.parent;r->width=scope.width;r->height=scope.height;
    r->partialFrame=scope.partial;r->frameDamage=scope.damage;r->groups=std::move(scope.groups);
    it->second.ready=success;
    r->gl.BindFramebuffer(GL_FRAMEBUFFER,r->target().fbo);
    return commit && !success ? -1 : 0;
}
int mine_ui_gpu_raster_release(uint64_t h,uint64_t handle) {
    auto *r=get(h);if(!r)return -1;
    for(const auto &scope:r->rasterScopes)if(scope.handle==handle)return -1;
    auto it=r->rasters.find(handle);if(it==r->rasters.end())return -1;
    r->rasterStats.pixels-=uint64_t(it->second.width)*it->second.height;
    r->discard(*it->second.target);r->rasters.erase(it);
    --r->rasterStats.live;++r->rasterStats.releases;return 0;
}
int mine_ui_gpu_raster_get_stats(uint64_t h,mine_ui_gpu_raster_stats *stats) {
    auto *r=get(h);if(!r||!stats)return -1;*stats=r->rasterStats;return 0;
}
int mine_ui_gpu_raster_draw(uint64_t h,const mine_ui_gpu_state *s,uint64_t handle,
                            const struct mine_ui_gpu_rect *destination,float alpha,int flip,int linear) {
    auto *r=get(h);
    if (!r || !validDrawState(*r, s) || !valid(destination) || !std::isfinite(alpha) || alpha < 0 || alpha > 1)
        return -1;
    auto it=r->rasters.find(handle);if(it==r->rasters.end()||!it->second.ready)return -1;
    for(const auto &scope:r->rasterScopes)if(scope.handle==handle)return -1;
    const auto &cache=it->second;auto &g=r->gl;
    r->state(*s,1,alpha);g.Disable(GL_STENCIL_TEST);g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D,cache.target->texture);r->textureParameters(linear!=0);
    g.Uniform4f(r->sampleClamp,.5f/cache.width,.5f/cache.height,1-.5f/cache.width,1-.5f/cache.height);
    r->quad(*destination,0,flip?1:0,1,flip?0:1);
    ++r->stats.images;++r->rasterStats.draws;return r->drawError()?-1:0;
}
int mine_ui_gpu_group_begin(uint64_t h) {
    auto *r = get(h);
    if (!r || r->groups.size() >= 16)
        return -1;
    auto next = r->makeTarget(r->width, r->height);
    if (!next)
        return -1;
    auto &g = r->gl;
    auto &parent = r->target();
    r->resolve(parent);
#ifdef MINE_UI_GLES
    // GLES cannot blit into a multisampled framebuffer. Draw the resolved
    // backdrop into the new group so its later draws retain multisampling.
    r->groups.push_back(std::move(next));
    r->state(full(*r), 3);
    g.Disable(GL_STENCIL_TEST);
    g.Disable(GL_BLEND);
    g.ActiveTexture(GL_TEXTURE1);
    g.BindTexture(GL_TEXTURE_2D, parent.texture);
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, parent.texture);
    r->quad({0, 0, double(r->width), double(r->height)});
    if (r->error()) {
        r->discard(*r->groups.back());
        r->groups.pop_back();
        return -1;
    }
#else
    g.BindFramebuffer(GL_READ_FRAMEBUFFER, parent.fbo);
    g.BindFramebuffer(GL_DRAW_FRAMEBUFFER, next->fbo);
    g.BlitFramebuffer(0, 0, r->width, r->height, 0, 0, r->width, r->height, GL_COLOR_BUFFER_BIT,
                      GL_NEAREST);
    if (r->error()) {
        r->discard(*next);
        return -1;
    }
    r->groups.push_back(std::move(next));
#endif
    return 0;
}
int mine_ui_gpu_group_end(uint64_t h, float alpha) {
    auto *r = get(h);
    if (!r || r->groups.empty() || r->groups.back()->isolated || !std::isfinite(alpha) || alpha < 0 || alpha > 1)
        return -1;
    auto after = std::move(r->groups.back());
    r->groups.pop_back();
    r->resolve(*after);
    auto &g = r->gl;
    r->state(full(*r), 3, alpha);
    g.Disable(GL_STENCIL_TEST);
    g.Disable(GL_BLEND);
    g.ActiveTexture(GL_TEXTURE1);
    g.BindTexture(GL_TEXTURE_2D, r->target().texture);
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, after->texture);
    r->quad({0, 0, double(r->width), double(r->height)});
    r->discard(*after);
    r->stats.groups++;
    return r->error() ? -1 : 0;
}
int mine_ui_gpu_effect_begin(uint64_t h) {
    auto *r = get(h);
    if (!r || r->groups.size() >= 16) return -1;
    auto layer = r->temporaryTarget();
    if (!layer) return -1;
    auto &g = r->gl;
    g.BindFramebuffer(GL_FRAMEBUFFER, layer->fbo);
    g.Disable(GL_SCISSOR_TEST);
    g.ColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    g.StencilMask(255);
    g.ClearColor(0, 0, 0, 0);
    g.ClearStencil(0);
    g.Clear(GL_COLOR_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    if (r->error()) {
        r->discard(*layer);
        return -1;
    }
    layer->isolated = true;
    r->groups.push_back(std::move(layer));
    return 0;
}
int mine_ui_gpu_effect_cancel(uint64_t h) {
    auto *r = get(h);
    if (!r || r->groups.empty() || !r->groups.back()->isolated) return -1;
    r->cacheTemporaryTarget(std::move(r->groups.back()));
    r->groups.pop_back();
    return 0;
}
int mine_ui_gpu_effect_end(uint64_t h, const mine_ui_gpu_state *s, const mine_ui_gpu_effect *e) {
    auto *r = get(h);
    if (!r || !valid(s) || !r->validMask(s->mask) || !e ||
        e->kind == 5 || e->kind > MINE_UI_EFFECT_COLOR ||
        !coordinate(e->radius) || e->radius < 0 || !coordinate(e->offset_x) || !coordinate(e->offset_y) ||
        r->groups.empty() || !r->groups.back()->isolated) return -1;
    const auto *projection = e->kind == MINE_UI_EFFECT_PROJECTIVE
        ? reinterpret_cast<const mine_ui_gpu_projective_effect *>(e) : nullptr;
    if (projection) for (const auto &row : projection->inverse)
        for (double value : row) if (!std::isfinite(value)) return -1;
    const bool masked = e->kind == MINE_UI_EFFECT_ALPHA_MASK;
    if (masked && (r->groups.size() < 2 || !r->groups[r->groups.size()-2]->isolated)) return -1;
    const double radius = std::min(e->radius, double(std::max(r->width, r->height)));
    const bool blurred = !masked && radius > 0;

    auto source = std::move(r->groups.back());
    r->groups.pop_back();
    std::unique_ptr<Target> mask;
    if (masked) {
        mask = std::move(source);
        source = std::move(r->groups.back());
        r->groups.pop_back();
    }
    auto &g = r->gl;
    auto [left, top, right, bottom] = r->scissor(s->left, s->top, s->right, s->bottom);
    if (e->kind == MINE_UI_EFFECT_COLOR) {
        const auto &command=*reinterpret_cast<const mine_ui_gpu_color_effect *>(e);
        auto *pipeline=r->colorPipeline(command.program);
        if (!pipeline) { r->cacheTemporaryTarget(std::move(source));return -1; }
        r->resolve(*source,left,r->height-bottom,right,r->height-top);
        g.BindFramebuffer(GL_FRAMEBUFFER,r->target().fbo);
        r->useEffect(pipeline->program,-1);
        g.Enable(GL_SCISSOR_TEST);
        g.Scissor(left,r->height-bottom,right-left,bottom-top);
        g.Enable(GL_BLEND);
        g.BlendEquation(GL_FUNC_ADD);
        g.BlendFunc(GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
        for (unsigned i=0;i<2;++i) {
            const auto &row=command.position[i];
            g.Uniform3f(i?pipeline->row1:pipeline->row0,row[0],row[1],row[2]);
        }
        for (unsigned i=0;i<command.program.uniform_count;++i) {
            const auto *u=command.uniforms[i];
            g.Uniform4f(pipeline->args[i],u[0],u[1],u[2],u[3]);
        }
        g.Uniform1i(pipeline->hasClip,s->mask!=0);
        g.ActiveTexture(GL_TEXTURE0);
        g.BindTexture(GL_TEXTURE_2D,source->texture);
        if (s->mask) { g.ActiveTexture(GL_TEXTURE2);g.BindTexture(GL_TEXTURE_2D,r->clips.at(s->mask).target->texture); }
        r->drawEffect();
        r->cacheTemporaryTarget(std::move(source));
        ++r->stats.groups;
        return r->error()?-1:0;
    }
    if (e->kind == MINE_UI_EFFECT_BLEND) {
        if (!r->prepareBlendEffect()) {
            r->cacheTemporaryTarget(std::move(source));
            return -1;
        }
        auto &backdrop = r->target();
        r->resolve(*source, left, r->height-bottom, right, r->height-top);
        r->resolve(backdrop, left, r->height-bottom, right, r->height-top);
        g.BindFramebuffer(GL_FRAMEBUFFER, backdrop.fbo);
        r->useEffect(r->blendEffect.program, r->blendEffect.viewport);
        g.Enable(GL_SCISSOR_TEST);
        g.Scissor(left, r->height-bottom, right-left, bottom-top);
        g.Disable(GL_BLEND);
        g.Uniform1i(r->blendEffect.mode, e->options);
        g.Uniform1i(r->blendEffect.hasClip, s->mask != 0);
        g.ActiveTexture(GL_TEXTURE0);
        g.BindTexture(GL_TEXTURE_2D, source->texture);
        g.ActiveTexture(GL_TEXTURE1);
        g.BindTexture(GL_TEXTURE_2D, backdrop.texture);
        if (s->mask) {
            g.ActiveTexture(GL_TEXTURE2);
            g.BindTexture(GL_TEXTURE_2D, r->clips.at(s->mask).target->texture);
        }
        r->drawEffect();
        r->cacheTemporaryTarget(std::move(source));
        r->stats.groups++;
        return r->error() ? -1 : 0;
    }
    if (!r->prepareEffect() || (blurred && !r->prepareEffectScratch())) {
        r->cacheTemporaryTarget(std::move(source));
        if (mask) r->cacheTemporaryTarget(std::move(mask));
        return -1;
    }
    if (mask) r->resolve(*mask);
    r->resolve(*source);
    if (blurred) {
        const int direction = e->kind == MINE_UI_EFFECT_DROP_SHADOW ? -1 :
                              e->kind == MINE_UI_EFFECT_INNER_SHADOW ? 1 : 0;
        r->blurEffect(source->texture, radius, *s, direction * e->offset_x, direction * e->offset_y);
    }

    g.BindFramebuffer(GL_FRAMEBUFFER, r->target().fbo);
    r->useEffect(r->effect.program, r->effect.viewport);
    g.Enable(GL_SCISSOR_TEST);
    g.Scissor(left, r->height-bottom, right-left, bottom-top);
    g.Enable(GL_BLEND);
    g.BlendEquation(GL_FUNC_ADD);
    g.BlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    g.Uniform1i(r->effect.operation, e->kind);
    if (projection) for (unsigned i = 0; i < 3; ++i) {
        const auto &row = projection->inverse[i];
        g.Uniform3f(r->effect.inverseRows[i], row[0], row[1], row[2]);
    }
    g.Uniform1i(r->effect.options, e->options);
    g.Uniform1i(r->effect.hasClip, s->mask != 0);
    g.Uniform2f(r->effect.offset, e->offset_x, -e->offset_y);
    uint32_t color = e->color;
    g.Uniform4f(r->effect.color, ((color >> 16) & 255) / 255.f, ((color >> 8) & 255) / 255.f,
                (color & 255) / 255.f, (color >> 24) / 255.f);
    g.ActiveTexture(GL_TEXTURE0);
    g.BindTexture(GL_TEXTURE_2D, source->texture);
    g.ActiveTexture(GL_TEXTURE1);
    g.BindTexture(GL_TEXTURE_2D, masked ? mask->texture : blurred ? r->effect.scratch[1] : source->texture);
    r->textureParameters(true);
    if (s->mask) {
        g.ActiveTexture(GL_TEXTURE2);
        g.BindTexture(GL_TEXTURE_2D, r->clips.at(s->mask).target->texture);
    }
    r->drawEffect();
    r->cacheTemporaryTarget(std::move(source));
    if (mask) r->cacheTemporaryTarget(std::move(mask));
    r->stats.groups++;
    return r->error() ? -1 : 0;
}
int mine_ui_gpu_texture(uint64_t h, uint32_t *texture, uint32_t *w, uint32_t *height) {
    auto *r = get(h);
    if (!r || !texture || !w || !height || !r->groups.empty())
        return -1;
    r->resolve(*r->root);
    *texture = r->root->texture;
    *w = r->width;
    *height = r->height;
    return r->error() ? -1 : 0;
}
int mine_ui_gpu_present(uint64_t h, uint32_t target, uint32_t w, uint32_t height) {
    auto *r = get(h);
    if (!r || !size(w, height) || !r->groups.empty())
        return -1;
    r->resolve(*r->root);
    auto &g = r->gl;
    g.BindFramebuffer(GL_READ_FRAMEBUFFER, r->root->resolve);
    g.BindFramebuffer(GL_DRAW_FRAMEBUFFER, target);
    g.BlitFramebuffer(0, 0, r->width, r->height, 0, 0, w, height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    return r->error() ? -1 : 0;
}
int mine_ui_gpu_get_stats(uint64_t h, mine_ui_gpu_stats *out) {
    auto *r = get(h);
    if (!r || !out)
        return -1;
    *out = r->stats;
    return 0;
}
int mine_ui_gpu_readback(uint64_t h, uint32_t *pixels, uint32_t capacity) {
    auto *r = get(h);
    if (!r || !pixels || uint64_t(capacity) < uint64_t(r->width) * r->height || !r->groups.empty())
        return -1;
    r->resolve(*r->root);
    auto &g = r->gl;
    g.BindFramebuffer(GL_READ_FRAMEBUFFER, r->root->resolve);
    g.BindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    g.PixelStorei(GL_PACK_ALIGNMENT, 4);
    g.PixelStorei(GL_PACK_ROW_LENGTH, 0);
#ifdef MINE_UI_GLES
    g.ReadPixels(0, 0, r->width, r->height, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    std::transform(pixels, pixels + size_t(r->width) * r->height, pixels, swapRedBlue);
#else
    g.ReadPixels(0, 0, r->width, r->height, GL_BGRA, GL_UNSIGNED_BYTE, pixels);
#endif
    for (uint32_t y = 0; y < r->height / 2; y++)
        std::swap_ranges(pixels + size_t(y) * r->width, pixels + size_t(y + 1) * r->width,
                         pixels + size_t(r->height - 1 - y) * r->width);
    r->stats.readbacks++;
    return r->error() ? -1 : 0;
}
}
namespace mine {
#ifdef __OHOS__
int ui_gpu_readback_region(uint64_t handle, uint32_t *pixels, size_t capacity,
                           const UIWindowDamage &damage) {
    auto *renderer = get(handle);
    if (!renderer || !pixels || !renderer->groups.empty() || damage.empty() ||
        damage.left < 0 || damage.top < 0 || damage.right > int(renderer->width) ||
        damage.bottom > int(renderer->height) ||
        capacity < size_t(renderer->width) * renderer->height)
        return -1;

    const int lower = int(renderer->height) - damage.bottom;
    const int upper = int(renderer->height) - damage.top;
    const int width = damage.right - damage.left;
    const size_t stride = renderer->width;
    auto &gl = renderer->gl;
    renderer->resolve(*renderer->root, damage.left, lower, damage.right, upper);
    gl.BindFramebuffer(GL_READ_FRAMEBUFFER, renderer->root->resolve);
    gl.BindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    gl.PixelStorei(GL_PACK_ALIGNMENT, 4);
    gl.PixelStorei(GL_PACK_ROW_LENGTH, static_cast<GLint>(stride));
    uint32_t *first = pixels + stride * damage.top + damage.left;
    gl.ReadPixels(damage.left, lower, width, upper - lower, GL_RGBA, GL_UNSIGNED_BYTE, first);
    gl.PixelStorei(GL_PACK_ROW_LENGTH, 0);
    ++renderer->stats.readbacks;
    if (renderer->error()) return -1;

    // The GLES read is bottom-up RGBA. Retain the unchanged pixels in the
    // top-down BGRA bitmap submitted through Wayland.
    uint32_t *last = first + stride * (upper - lower - 1);
    while (first < last) {
        for (int x = 0; x < width; ++x) {
            const uint32_t bottom = swapRedBlue(first[x]);
            first[x] = swapRedBlue(last[x]);
            last[x] = bottom;
        }
        first += stride;
        last -= stride;
    }
    if (first == last)
        std::transform(first, first + width, first, swapRedBlue);
    return 0;
}
#endif

int ui_gpu_present_window(uint64_t h, uint32_t w, uint32_t height, bool &directResolve,
                          const UIWindowDamage &repair) {
    auto *r = get(h);
    if (!r || !size(w, height) || !r->groups.empty())
        return -1;
    if (w != r->width || height != r->height)
        return mine_ui_gpu_present(h, 0, w, height);

    // The EGL back buffer may belong to an older frame. Repair the damaged
    // part from the retained scene, resolving directly when the formats match.
    auto &g = r->gl;
    if (!directResolve) r->resolve(*r->root);
    g.Disable(GL_SCISSOR_TEST);
    g.BindFramebuffer(GL_READ_FRAMEBUFFER, directResolve ? r->root->fbo : r->root->resolve);
    g.BindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
    int lower = int(height) - repair.bottom, upper = int(height) - repair.top;
    g.BlitFramebuffer(repair.left, lower, repair.right, upper, repair.left, lower, repair.right, upper,
                      GL_COLOR_BUFFER_BIT, GL_NEAREST);
    if (!directResolve) return r->error() ? -1 : 0;
    if (r->stats.resolves == 0 || std::getenv("MINE_TRACE_GPU_UI")) {
        const GLenum error = g.GetError();
        if (error == GL_INVALID_OPERATION) {
            directResolve = false;
            return ui_gpu_present_window(h, w, height, directResolve, repair);
        }
        if (error != GL_NO_ERROR)
            return -1;
    }
    r->stats.resolves++;
    return 0;
}
uintptr_t ui_gpu_symbol(const std::string &name) {
#define ENTRY(n)                                                                                   \
    if (name == "_mine_host_ui_gpu_" #n)                                                           \
    return reinterpret_cast<uintptr_t>(&mine_ui_gpu_##n)
    ENTRY(create);
    ENTRY(destroy);
    ENTRY(resize);
    ENTRY(begin);
    ENTRY(begin_region);
    ENTRY(rect);
    ENTRY(image_upload);
    ENTRY(image_release);
    ENTRY(image);
    ENTRY(image_clamped);
    ENTRY(image_sliced);
    ENTRY(gradient);
    ENTRY(path);
    ENTRY(clip_path);
    ENTRY(clip_release);
    ENTRY(glyph_mask);
    ENTRY(glyph_lookup);
    ENTRY(glyphs);
    ENTRY(group_begin);
    ENTRY(group_end);
    ENTRY(effect_begin);
    ENTRY(effect_end);
    ENTRY(effect_cancel);
    ENTRY(texture);
    ENTRY(present);
    ENTRY(get_stats);
    ENTRY(readback);
#undef ENTRY
    return 0;
}
} // namespace mine
