// SPDX-License-Identifier: MIT -- straight-line AIR color functions as GL fragment shaders.
#pragma once
#include "../../sdk/include/mine/color_program.h"
#include <bit>
#include <string>
namespace {
bool validColorProgram(const mine_color_program &p) {
    if (!p.count || p.count>MINE_COLOR_LIMIT || p.uniform_count>MINE_COLOR_UNIFORMS ||
        p.result>=p.count || p.code[p.result].lanes!=4) return false;
    for (unsigned i=0;i<p.count;++i) {
        const auto &op=p.code[i];
        if (!op.lanes || op.lanes>4 || op.op>MINE_COLOR_FMA) return false;
        if (op.op==MINE_COLOR_POSITION && op.lanes!=2) return false;
        if (op.op==MINE_COLOR_INPUT && op.lanes!=4) return false;
        if (op.op==MINE_COLOR_UNIFORM && (op.index>=p.uniform_count || op.lanes!=p.uniform_lanes[op.index])) return false;
        if (op.op<=MINE_COLOR_LITERAL) continue;
        if (op.a>=i || op.b>=i || op.c>=i || op.index>=4) return false;
        if (op.op==MINE_COLOR_SHUFFLE)
            for (unsigned k=0;k<op.lanes;++k) if (op.swizzle[k]>=8) return false;
    }
    return true;
}
std::string colorShader(const mine_color_program &p) {
    std::string text=R"(#version 330 core
#ifdef UI_GLES
precision highp float;
precision highp int;
precision highp sampler2D;
#else
#extension GL_ARB_shading_language_packing : require
#endif
uniform sampler2D source,clipMask;
uniform int hasClip;
uniform vec3 position0,position1;
uniform vec4 args[16];
out vec4 result;
vec4 half4(vec4 a){return vec4(unpackHalf2x16(packHalf2x16(a.xy)),unpackHalf2x16(packHalf2x16(a.zw)));}
void main(){
)";
    constexpr char components[]="xyzw";
    auto variable=[](unsigned n){return "v"+std::to_string(n);};
    for (unsigned i=0;i<p.count;++i) {
        auto &op=p.code[i];
        auto a=variable(op.a),b=variable(op.b),c=variable(op.c);
        std::string expr;
        auto fn=[&](const char *name,unsigned arity) {
            return std::string(name)+"("+a+(arity>=2?","+b:"")+(arity>=3?","+c:"")+")";
        };
        switch (op.op) {
        case MINE_COLOR_POSITION: expr="vec4(dot(position0,vec3(gl_FragCoord.xy,1)),dot(position1,vec3(gl_FragCoord.xy,1)),0,0)";break;
        case MINE_COLOR_INPUT: expr="texelFetch(source,ivec2(gl_FragCoord.xy),0)";break;
        case MINE_COLOR_UNIFORM: expr="args["+std::to_string(op.index)+"]";break;
        case MINE_COLOR_LITERAL:
            expr="uintBitsToFloat(uvec4(";
            for (unsigned k=0;k<4;++k) { if (k) expr+=',';expr+=std::to_string(std::bit_cast<uint32_t>(op.literal[k]))+"u"; }
            expr+="))";break;
        case MINE_COLOR_ADD: expr=a+"+"+b;break;
        case MINE_COLOR_SUB: expr=a+"-"+b;break;
        case MINE_COLOR_MUL: expr=a+"*"+b;break;
        case MINE_COLOR_DIV: expr=a+"/"+b;break;
        case MINE_COLOR_NEG: expr="-"+a;break;
        case MINE_COLOR_CONVERT: expr=a;break;
        case MINE_COLOR_INSERT: case MINE_COLOR_SHUFFLE:
            expr="vec4(";
            for (unsigned k=0;k<4;++k) {
                if (k) expr+=',';
                if (k>=op.lanes) expr+="0.0";
                else if (op.op==MINE_COLOR_INSERT) expr+=k==op.index?b+".x":a+"."+components[k];
                else expr+=(op.swizzle[k]<4?a:b)+"."+components[op.swizzle[k]%4];
            }
            expr+=")";break;
        case MINE_COLOR_EXTRACT: expr="vec4("+a+"."+components[op.index]+")";break;
        case MINE_COLOR_DOT: {
            std::string suffix=std::string(".")+std::string(components,p.code[op.a].lanes);
            expr="vec4(dot("+a+suffix+","+b+suffix+"))";break;
        }
        case MINE_COLOR_SIN: expr=fn("sin",1);break;
        case MINE_COLOR_COS: expr=fn("cos",1);break;
        case MINE_COLOR_FRACT: expr=fn("fract",1);break;
        case MINE_COLOR_FLOOR: expr=fn("floor",1);break;
        case MINE_COLOR_CEIL: expr=fn("ceil",1);break;
        case MINE_COLOR_ABS: expr=fn("abs",1);break;
        case MINE_COLOR_SQRT: expr=fn("sqrt",1);break;
        case MINE_COLOR_MIN: expr=fn("min",2);break;
        case MINE_COLOR_MAX: expr=fn("max",2);break;
        case MINE_COLOR_CLAMP: expr=fn("clamp",3);break;
        case MINE_COLOR_MIX: expr=fn("mix",3);break;
        case MINE_COLOR_POW: expr=fn("pow",2);break;
        case MINE_COLOR_EXP: expr=fn("exp",1);break;
        case MINE_COLOR_LOG: expr=fn("log",1);break;
        case MINE_COLOR_FMA: expr="fma("+a+","+b+","+c+")";break;
        }
        text+="vec4 "+variable(i)+"="+(op.half?"half4("+expr+")":expr)+";\n";
    }
    text+="result="+variable(p.result)+" * (hasClip==0?1.0:texelFetch(clipMask,ivec2(gl_FragCoord.xy),0).r);\n}";
    if (text.find("=fma(")!=std::string::npos || text.find("half4(fma(")!=std::string::npos)
        text.insert(text.find('\n')+1,"#ifndef UI_GLES\n#extension GL_ARB_gpu_shader5 : require\n#endif\n");
    return text;
}
}
