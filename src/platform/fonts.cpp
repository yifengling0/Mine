// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/font_abi.h"
#include "../../sdk/include/mine/font_data_abi.h"
#include "../../sdk/include/mine/font_registration_abi.h"
#include "../../sdk/include/mine/font_weights.h"
#include "../text/GraphemeState.hpp"
#include "ui_gpu.hpp"
#include "font_resources.hpp"
#include <cerrno>
#include <sys/stat.h>
#include <unistd.h>
#include <fontconfig/fontconfig.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_TRUETYPE_TABLES_H
#include FT_TYPE1_TABLES_H
#include FT_OUTLINE_H
#include FT_MULTIPLE_MASTERS_H
#include <fontconfig/fcfreetype.h>
#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <hb-ot.h>
#include <hb.h>
#include <mutex>
#include <memory>
#include <set>
#include <string_view>
#include <map>
#include <vector>
#include <climits>
#include <string>
#include <unordered_map>

namespace mine {
namespace {
using FontBlob = std::shared_ptr<hb_blob_t>;
using ShapeFace = std::shared_ptr<hb_face_t>;
struct Typeface {
    FT_Face raster = nullptr;
    hb_font_t *shaper = nullptr;
    FontBlob sourceBlob;
    ShapeFace sourceFace;
    std::string sourceFile;
    int64_t sourceIndex=0;
    double points=0;
    uint64_t owner=0;
    struct GlyphMetrics {int left,top;uint32_t width,height;};
    std::map<std::array<int64_t,5>,GlyphMetrics> gpuMetrics;
    ~Typeface() {
        if(shaper)hb_font_destroy(shaper);
        if(raster)FT_Done_Face(raster);
    }
};
struct Face {
    std::shared_ptr<Typeface> primary;
    std::vector<std::shared_ptr<Typeface>> fallback;
    double points;
    FcConfig *config = nullptr;
    FcPattern *query = nullptr;
    bool needsFallbackSubstitution = false;
    FcFontSet *candidates = nullptr;
    std::string language;
    double uiWeight = NAN;
    std::vector<int32_t> candidateSlots;
    std::vector<std::unique_ptr<Typeface>> candidateProbes;
    std::vector<FcPattern *> candidatePatterns;
    std::map<std::pair<std::u16string,int>, uint32_t> clusterFonts;
    void invalidateCandidates() {
        candidateProbes.clear();
        for(auto *pattern:candidatePatterns)if(pattern)FcPatternDestroy(pattern);
        candidatePatterns.clear();
        if(candidates)FcFontSetDestroy(candidates);
        candidates=nullptr;
        candidateSlots.clear();
        clusterFonts.clear();
    }
    ~Face() {
        invalidateCandidates();
        if(query)FcPatternDestroy(query);
        if(config)FcConfigDestroy(config);
    }
    Typeface *slot(uint32_t slot) {
        return slot==0?primary.get():slot<=fallback.size()?fallback[slot-1].get():nullptr;
    }
};
std::mutex fontMutex;
FT_Library library;
uint64_t serial = 0;
uint64_t typefaceSerial=0;
std::unordered_map<uint64_t, std::unique_ptr<Face>> faces;
constexpr std::string_view guestFontDirectory = "/System/Library/Fonts";
std::string runtimeFontDirectory;
FcConfig *runtimeFontConfig = nullptr;
std::unordered_map<std::string, std::weak_ptr<hb_blob_t>> fontFiles;
using FontSet = std::unique_ptr<FcFontSet, decltype(&FcFontSetDestroy)>;
std::map<std::string,FontSet> registeredFonts;

FcConfig *fontConfig() {
#ifdef __OHOS__
    // Harmony's application sandbox can read its system fonts but has no
    // Linux fontconfig tree. Keep the same matching and shaping engine.
    static FcConfig *configuration = []() -> FcConfig * {
        constexpr auto rules = R"xml(<fontconfig>
<dir>/system/fonts</dir>
<cachedir prefix="xdg">fontconfig</cachedir>
<alias><family>system-ui</family><prefer><family>HarmonyOS Sans</family></prefer></alias>
<alias><family>sans-serif</family><prefer><family>HarmonyOS Sans</family></prefer></alias>
<alias><family>Helvetica Neue</family><prefer><family>HarmonyOS Sans</family></prefer></alias>
</fontconfig>)xml";
        auto *config = FcConfigCreate();
        if (config && FcConfigParseAndLoadFromMemory(config, reinterpret_cast<const FcChar8 *>(rules), FcTrue)
            && FcConfigBuildFonts(config)) return config;
        if (config) FcConfigDestroy(config);
        return nullptr;
    }();
    FcConfig *config = configuration;
#else
    FcConfig *config = FcConfigGetCurrent();
#endif
    if (config && !runtimeFontDirectory.empty() && config != runtimeFontConfig) {
        FcConfigAppFontAddDir(config, reinterpret_cast<const FcChar8 *>(runtimeFontDirectory.c_str()));
        runtimeFontConfig = config;
    }
    return config;
}

bool inFontDirectory(std::string_view path, std::string_view directory) {
    return !directory.empty() && path.size() > directory.size() &&
           path.starts_with(directory) && path[directory.size()] == '/';
}
FontBlob fileFontBlob(const std::string &path) {
    if (inFontDirectory(path, runtimeFontDirectory)) {
        auto &entry = fontFiles[path];
        if (auto blob = entry.lock()) return blob;
        FontBlob blob(hb_blob_create_from_file_or_fail(path.c_str()), hb_blob_destroy);
        if (blob) entry = blob;
        return blob;
    }
    return FontBlob(hb_blob_create_from_file_or_fail(path.c_str()), hb_blob_destroy);
}

// SFNT tables and HarfBuzz's parsed cmap/layout data are immutable. Share them
// across sizes, weights and fallback probes; those settings belong to each
// hb_font_t. Weak owners preserve the font's existing close/reload lifetime.
std::map<std::pair<uintptr_t,unsigned>,std::weak_ptr<hb_face_t>> shapeFaces;
ShapeFace sharedShapeFace(const FontBlob &blob,int64_t index) {
    const auto key=std::make_pair(reinterpret_cast<uintptr_t>(blob.get()),unsigned(index)&0xffff);
    auto found=shapeFaces.find(key);
    if(found!=shapeFaces.end())if(auto face=found->second.lock())return face;
    if(shapeFaces.size()>512)
        for(auto it=shapeFaces.begin();it!=shapeFaces.end();)
            if(it->second.expired())it=shapeFaces.erase(it);else ++it;
    ShapeFace face(hb_face_create(blob.get(),key.second),hb_face_destroy);
    hb_face_make_immutable(face.get());
    shapeFaces[key]=face;
    return face;
}

std::string nativeFontPath(std::string_view path) {
    if (!runtimeFontDirectory.empty() && inFontDirectory(path, guestFontDirectory))
        return runtimeFontDirectory + std::string(path.substr(guestFontDirectory.size()));
    return std::string(path);
}

std::string logicalFontPath(const std::string &path) {
    if (inFontDirectory(path, runtimeFontDirectory))
        return std::string(guestFontDirectory) + path.substr(runtimeFontDirectory.size());
    return path;
}

struct FontSets {
    FontSet registered{nullptr,FcFontSetDestroy};
    FcFontSet *sets[3]{};
    int count = 0;
    bool valid = true;
    explicit FontSets(FcConfig *config) {
        if (!config) return;
        for (FcSetName kind : {FcSetApplication, FcSetSystem})
            if (auto *set = FcConfigGetFonts(config, kind); set && set->nfont)
                sets[count++] = set;
        if (registeredFonts.empty()) return;
        registered.reset(FcFontSetCreate());
        if (!registered) { valid=false;return; }
        for (const auto &[path,fonts] : registeredFonts)
            for (int n=0;n<fonts->nfont;++n) {
                FcPattern *pattern=fonts->fonts[n];
                FcPatternReference(pattern);
                if (!FcFontSetAdd(registered.get(),pattern)) {
                    FcPatternDestroy(pattern);valid=false;return;
                }
            }
        sets[count++]=registered.get();
    }
};
struct VariationAxes {
    FT_MM_Var *axes=nullptr;
    ~VariationAxes(){if(axes)FT_Done_MM_Var(library,axes);}
};
bool syncTypefaceVariations(Typeface &face) {
    if(!FT_HAS_MULTIPLE_MASTERS(face.raster))return true;
    VariationAxes axes;if(FT_Get_MM_Var(face.raster,&axes.axes))return false;
    std::vector<FT_Fixed> coordinates(axes.axes->num_axis);
    if(FT_Get_Var_Design_Coordinates(face.raster,coordinates.size(),coordinates.data()))return false;
    std::vector<hb_variation_t> values;values.reserve(coordinates.size());
    for(size_t i=0;i<coordinates.size();i++)values.push_back({uint32_t(axes.axes->axis[i].tag),float(coordinates[i]/65536.)});
    hb_font_set_variations(face.shaper,values.data(),values.size());return true;
}
std::shared_ptr<Typeface> loadFace(FcPattern *pattern,double points,double weight=NAN,bool opticalSize=false) {
    FcChar8 *file=nullptr;int index=0;
    if(FcPatternGetString(pattern,FC_FILE,0,&file)!=FcResultMatch)return nullptr;
    FcPatternGetInteger(pattern,FC_INDEX,0,&index);
    auto face=std::make_shared<Typeface>();
    face->sourceFile=reinterpret_cast<const char *>(file);
    face->sourceIndex=index;face->points=points;
    face->sourceBlob=fileFontBlob(face->sourceFile);
    if(!face->sourceBlob)return nullptr;
    unsigned length=0;
    auto *bytes=reinterpret_cast<const FT_Byte *>(hb_blob_get_data(face->sourceBlob.get(),&length));
    if(!length || FT_New_Memory_Face(library,bytes,length,index,&face->raster))return nullptr;
    face->sourceFace=sharedShapeFace(face->sourceBlob,index);
    face->shaper=hb_font_create(face->sourceFace.get());
    if(!face->shaper || FT_Set_Char_Size(face->raster,0,std::lround(points*64),72,72))return nullptr;
    hb_ot_font_set_funcs(face->shaper);
    hb_font_set_scale(face->shaper,std::lround(points*64),std::lround(points*64));
    // Fontconfig selects a real static face or named variable instance. An
    // explicit continuous weight also selects the real wght design coordinate;
    // keep FreeType and HarfBuzz in sync before publishing this immutable owner.
    if(std::isfinite(weight)&&FT_HAS_MULTIPLE_MASTERS(face->raster)) {
        VariationAxes axes;if(FT_Get_MM_Var(face->raster,&axes.axes))return nullptr;
        std::vector<FT_Fixed> coords(axes.axes->num_axis);
        if(FT_Get_Var_Design_Coordinates(face->raster,coords.size(),coords.data()))return nullptr;
        for(size_t i=0;i<coords.size();i++) {
            const auto &axis=axes.axes->axis[i];
            double value;
            if(axis.tag==HB_TAG('w','g','h','t')) value=mine_font_opentype_weight(weight);
            else if(opticalSize&&axis.tag==HB_TAG('o','p','s','z')) value=points;
            else continue;
            coords[i]=std::lround(std::clamp(value,axis.minimum/65536.,axis.maximum/65536.)*65536.);
        }
        if(FT_Set_Var_Design_Coordinates(face->raster,coords.size(),coords.data()))return nullptr;
    }
    if(!syncTypefaceVariations(*face))return nullptr;
    face->owner=++typefaceSerial;
    return face;
}
bool named(FcPattern *pattern, const char *key, const char *wanted) {
    FcChar8 *value = nullptr;
    for (int i = 0; FcPatternGetString(pattern, key, i, &value) == FcResultMatch; ++i)
        if (FcStrCmpIgnoreCase(value, reinterpret_cast<const FcChar8 *>(wanted)) == 0)
            return true;
    return false;
}
void addFamily(FcPattern *pattern, const char *name) {
    FcPatternAddString(pattern, FC_FAMILY, reinterpret_cast<const FcChar8 *>(name));
}
void addUILanguage(FcPattern *pattern, std::string tag) {
    if(tag.starts_with("zh-hant")) tag=tag.ends_with("-hk")||tag.ends_with("-mo")?"zh-hk":"zh-tw";
    else if(tag.starts_with("zh-hans")) tag="zh-cn";
    else if(auto separator=tag.find('-');separator!=std::string::npos && tag.find('-',separator+1)!=std::string::npos)
        tag.resize(separator);
    if(!tag.empty()) FcPatternAddString(pattern,FC_LANG,reinterpret_cast<const FcChar8 *>(tag.c_str()));
}
void addUIFallbackFamilies(FcPattern *pattern, const std::string &tag) {
    if(tag.starts_with("ja")) {
        addFamily(pattern,"Hiragino Sans"); addFamily(pattern,"Noto Sans CJK JP");
    } else if(tag.starts_with("ko")) {
        addFamily(pattern,"Apple SD Gothic Neo"); addFamily(pattern,"Noto Sans CJK KR");
    } else if(tag=="zh-mo"||tag.starts_with("zh-hant-mo")) {
        addFamily(pattern,"PingFang MO"); addFamily(pattern,"PingFang HK"); addFamily(pattern,"Noto Sans CJK HK");
    } else if(tag=="zh-hk"||tag.starts_with("zh-hant-hk")) {
        addFamily(pattern,"PingFang HK"); addFamily(pattern,"Noto Sans CJK HK");
    } else if(tag=="zh-tw"||tag.starts_with("zh-hant")) {
        addFamily(pattern,"PingFang TC"); addFamily(pattern,"Noto Sans CJK TC");
    } else {
        addFamily(pattern,"PingFang SC"); addFamily(pattern,"Noto Sans CJK SC");
    }
}
std::string uiLanguageTag(const char *language) {
    std::string tag=language?language:"";
    std::transform(tag.begin(),tag.end(),tag.begin(),[](unsigned char c){return c=='_'?'-':char(std::tolower(c));});
    return tag;
}
uint64_t matchFont(const char *requested, double points, unsigned traits, int generic, bool familyOnly,
                  mine_font_info *info, double weight=NAN, const char *uiLanguage=nullptr) {
    if (!info || !std::isfinite(points) || points <= 0 || points > 16384)
        return 0;
    std::lock_guard lock(fontMutex);
    if (!library && FT_Init_FreeType(&library))
        return 0;
    const char *name = requested && *requested ? requested : "sans-serif";
    auto face=std::make_unique<Face>();
    face->points=points;
    FcConfig *config = fontConfig();
    if (!config) return 0;
    face->config=FcConfigReference(config);
    FcPattern *query = face->query=FcPatternCreate();
    if (!query)
        return 0;
    if(uiLanguage) {
        face->language=uiLanguageTag(uiLanguage);
        face->uiWeight=weight;
        addFamily(query,"System Font"); addFamily(query,"SF Pro Text"); addFamily(query,"SF Pro");
        addFamily(query,"system-ui"); addFamily(query,"sans-serif");
        FcPatternAddInteger(query,FC_WIDTH,FC_WIDTH_NORMAL);
        FcPatternAddInteger(query,FC_SLANT,FC_SLANT_ROMAN);
        addUILanguage(query,face->language);
    } else {
        addFamily(query,name);
    }
    if (!generic && !familyOnly)
        FcPatternAddString(query, FC_POSTSCRIPT_NAME, reinterpret_cast<const FcChar8 *>(name));
    if(std::isfinite(weight))FcPatternAddDouble(query,FC_WEIGHT,FcWeightFromOpenTypeDouble(mine_font_opentype_weight(weight)));
    else FcPatternAddInteger(query, FC_WEIGHT, (traits & 2) ? FC_WEIGHT_BOLD : FC_WEIGHT_REGULAR);
    if (familyOnly && !uiLanguage)
        FcPatternAddInteger(query, FC_SLANT, (traits & 1) ? FC_SLANT_ITALIC : FC_SLANT_ROMAN);
    FcPatternAddDouble(query, FC_SIZE, points);
    FcConfigSubstitute(face->config, query, FcMatchPattern);
    FcDefaultSubstitute(query);
    FcResult result;
    FontSets sets(config);
    if (!sets.valid) return 0;
    FcPattern *match = FcFontSetMatch(config, sets.sets, sets.count, query, &result);
    if (!match)
        return 0;
    bool known = generic || named(match, FC_FAMILY, name) ||
                 named(match, FC_POSTSCRIPT_NAME, name) || named(match, FC_FULLNAME, name);
    // The published family name must be one the font manager enumerates. A
    // localized face reports its translated family (for example "System Font"
    // for ".SF NS" or "系统字体"); Fontconfig's index zero is the canonical spelling
    // used by fontFamilies(), so publish it consistently for both UI and trait lookups.
    char canonicalFamily[256]{};
    {
        FcChar8 *family = nullptr;
        if (FcPatternGetString(match, FC_FAMILY, 0, &family) == FcResultMatch && family)
            std::snprintf(canonicalFamily, sizeof canonicalFamily, "%s",
                          reinterpret_cast<const char *>(family));
    }
    if(known)face->primary=loadFace(match,points,weight,uiLanguage!=nullptr);
    FcPatternDestroy(match);
    if(!face->primary)return 0;
    // An exact PostScript name constrains the primary lookup, not its fallback
    // chain. Keep Fontconfig's family/style/language preferences for that chain.
    FcPatternDel(query,FC_POSTSCRIPT_NAME);
    auto &ft = *face->primary->raster;
    if(uiLanguage) {
        // Build the cascade with the actual primary family and preferred CJK
        // faces ahead of the host's generic families.
        FcPatternDel(query,FC_FAMILY);
        if(canonicalFamily[0]) addFamily(query,canonicalFamily);
        else if(ft.family_name) addFamily(query,ft.family_name);
        addUIFallbackFamilies(query,face->language);
        addFamily(query,"sans-serif");
        FcConfigSubstitute(face->config,query,FcMatchPattern);
    }
    *info = {};
    const char *published = canonicalFamily[0] ? canonicalFamily : ft.family_name;
    std::snprintf(info->family, sizeof(info->family), "%s", published ? published : "");
    const char *postscript = FT_Get_Postscript_Name(face->primary->raster);
    std::snprintf(info->name, sizeof(info->name), "%s", postscript ? postscript : info->family);
    double scale = points / (ft.units_per_EM ? ft.units_per_EM : 1);
    info->ascent = ft.ascender * scale;
    info->descent = ft.descender * scale;
    info->leading = std::max(0.0, ft.height * scale - info->ascent + info->descent);
    info->underlinePosition = ft.underline_position * scale;
    info->underlineThickness = ft.underline_thickness * scale;
    info->glyphCount = uint32_t(ft.num_glyphs);
    uint64_t handle = ++serial;
    faces.emplace(handle, std::move(face));
    return handle;
}
uint64_t openUI(const char *language,double size,double weight,mine_font_info *info) {
    if(!std::isfinite(weight))return 0;
    return matchFont(nullptr,size,0,1,true,info,weight,language?language:"");
}
uint64_t openFont(const char *name, double size, int bold, int generic, mine_font_info *info) {
    if(name&&!std::strcmp(name,".AppleSystemUIFontBold"))return openUI(nullptr,size,.4,info);
    if(name&&!std::strcmp(name,".AppleSystemUIFont"))return openUI(nullptr,size,bold?.4:0,info);
    return matchFont(name, size, bold ? 2 : 0, generic, false, info);
}
uint64_t openTraits(const char *family, double size, unsigned traits, mine_font_info *info) {
    return matchFont(family, size, traits, 0, true, info);
}
uint64_t openWeight(const char *family,double size,double weight,mine_font_info *info) {
    if(!std::isfinite(weight))return 0;
    return matchFont(family,size,0,1,true,info,weight);
}
unsigned fontTraits(uint64_t handle) {
    std::lock_guard lock(fontMutex);
    auto it = faces.find(handle);
    if (it == faces.end()) return 0;
    auto *face=it->second->primary->raster;auto flags=face->style_flags;
    unsigned traits=(flags&FT_STYLE_FLAG_ITALIC?1u:0u)|(flags&FT_STYLE_FLAG_BOLD?2u:0u);
    if(FT_HAS_MULTIPLE_MASTERS(face)) {
        VariationAxes axes;if(!FT_Get_MM_Var(face,&axes.axes)) {
            std::vector<FT_Fixed> coords(axes.axes->num_axis);
            if(!FT_Get_Var_Design_Coordinates(face,coords.size(),coords.data()))
                for(size_t i=0;i<coords.size();i++)if(axes.axes->axis[i].tag==HB_TAG('w','g','h','t'))
                    traits=(traits&~2u)|(coords[i]>=700*65536?2u:0u);
        }
    }
    return traits;
}
// NUL-separated UTF-8 names. On insufficient space return the required byte count.
int fontFamilies(char *out, uint32_t capacity) {
    std::lock_guard lock(fontMutex);
    FcPattern *query = FcPatternCreate();
    FcObjectSet *fields = FcObjectSetBuild(FC_FAMILY, nullptr);
    FcConfig *config = fontConfig();
    FontSets sets(config);
    FcFontSet *set = query && fields && config && sets.valid
        ? FcFontSetList(config, sets.sets, sets.count, query, fields) : nullptr;
    if (query) FcPatternDestroy(query);
    if (fields) FcObjectSetDestroy(fields);
    if (!set) return -1;
    std::set<std::string> names;
    for (int i = 0; i < set->nfont; ++i) {
        FcChar8 *name;
        if (FcPatternGetString(set->fonts[i], FC_FAMILY, 0, &name) == FcResultMatch)
            names.emplace(reinterpret_cast<const char *>(name));
    }
    FcFontSetDestroy(set);
    size_t count = 0;
    for (const auto &name : names) {
        size_t bytes = name.size() + 1;
        if (count + bytes > INT_MAX) return -1;
        if (out && count + bytes <= capacity) memcpy(out + count, name.c_str(), bytes);
        count += bytes;
    }
    return static_cast<int>(count);
}
void closeFont(uint64_t handle) {
    std::lock_guard lock(fontMutex);
    auto it = faces.find(handle);
    if (it == faces.end())
        return;
    faces.erase(it);
}
struct Shaped {
    std::vector<mine_glyph> glyphs;
    std::set<uint32_t> unsafe;
    hb_segment_properties_t properties{};
};
// Keep offsets relative to the caller's original UTF-16 buffer, including when
// HarfBuzz shapes only one fallback item. Passing the full buffer also preserves
// pre/post context used by joining scripts.
bool shapeFace(Typeface &face,const uint16_t *text,uint32_t length,uint32_t start,uint32_t end,
               uint32_t slot,Shaped &out,const hb_segment_properties_t *context=nullptr,
               const mine_font_shape_options *options=nullptr) {
    hb_buffer_t *buffer=hb_buffer_create();
    if(end>start)hb_buffer_add_utf16(buffer,text,(int)length,start,(int)(end-start));
    if(context) {
        hb_buffer_set_direction(buffer,context->direction);
        hb_buffer_set_language(buffer,context->language);
    }
    std::vector<hb_feature_t> features;
    if(options) {
        static const hb_direction_t directions[]={HB_DIRECTION_INVALID,HB_DIRECTION_LTR,HB_DIRECTION_RTL,HB_DIRECTION_TTB,HB_DIRECTION_BTT};
        if(options->direction)hb_buffer_set_direction(buffer,directions[options->direction]);
        if(options->script)hb_buffer_set_script(buffer,static_cast<hb_script_t>(options->script));
        if(options->language)hb_buffer_set_language(buffer,hb_language_from_string(options->language,-1));
        features.reserve(options->feature_count);
        for(uint32_t i=0;i<options->feature_count;i++) {
            const auto &f=options->features[i];features.push_back({f.tag,f.value,f.start,f.end});
        }
    }
    hb_buffer_guess_segment_properties(buffer);
    hb_shape(face.shaper,buffer,features.data(),features.size());
    unsigned count=0;
    auto *info=hb_buffer_get_glyph_infos(buffer,&count);
    auto *positions=hb_buffer_get_glyph_positions(buffer,&count);
    if(count>INT32_MAX || !hb_buffer_allocation_successful(buffer)) {
        hb_buffer_destroy(buffer);return false;
    }
    hb_buffer_get_segment_properties(buffer,&out.properties);
    out.glyphs.reserve(count);
    for(unsigned i=0;i<count;i++) {
        const auto &p=positions[i];
        uint32_t flags=options&&(hb_glyph_info_get_glyph_flags(&info[i])&HB_GLYPH_FLAG_UNSAFE_TO_BREAK)?MINE_FONT_GLYPH_UNSAFE_TO_BREAK:0;
        out.glyphs.push_back({info[i].codepoint,info[i].cluster,slot,flags,
            p.x_offset/64.0,p.y_offset/64.0,p.x_advance/64.0,p.y_advance/64.0});
        if(hb_glyph_info_get_glyph_flags(&info[i])&HB_GLYPH_FLAG_UNSAFE_TO_BREAK)
            out.unsafe.insert(info[i].cluster);
    }
    hb_buffer_destroy(buffer);return true;
}
uint32_t nextScalar(const uint16_t *text,uint32_t &i,uint32_t length) {
    uint32_t scalar=text[i++];
    if(scalar>=0xd800 && scalar<=0xdbff && i<length && text[i]>=0xdc00 && text[i]<=0xdfff)
        scalar=0x10000+((scalar-0xd800)<<10)+(text[i++]-0xdc00);
    return scalar;
}
// Check shaping support without opening a raster face for each rejected
// fallback. Named instances and explicit UI axes use the same 16.16 design
// coordinates that loadFace publishes through FreeType to HarfBuzz.
std::unique_ptr<Typeface> fallbackShapeProbe(FcPattern *pattern, double points,
                                           double weight, bool opticalSize) {
    FcChar8 *file = nullptr;
    int index = 0;
    if (FcPatternGetString(pattern, FC_FILE, 0, &file) != FcResultMatch ||
        FcPatternGetInteger(pattern, FC_INDEX, 0, &index) != FcResultMatch || index < 0)
        return nullptr;
    auto probe = std::make_unique<Typeface>();
    probe->sourceBlob = fileFontBlob(reinterpret_cast<const char *>(file));
    if (!probe->sourceBlob) return nullptr;
    probe->sourceFace=sharedShapeFace(probe->sourceBlob,index);
    hb_face_t *face=probe->sourceFace.get();
    probe->shaper = hb_font_create(face);
    hb_font_set_scale(probe->shaper, std::lround(points * 64), std::lround(points * 64));
    hb_ot_font_set_funcs(probe->shaper);
    unsigned count = hb_ot_var_get_axis_count(face);
    std::vector<hb_ot_var_axis_info_t> axes(count);
    std::vector<float> coordinates(count);
    bool valid = hb_ot_var_get_axis_infos(face, 0, &count, axes.data()) == count;
    unsigned instance = unsigned(index) >> 16;
    if (valid && instance) {
        unsigned length = count;
        valid = instance <= hb_ot_var_get_named_instance_count(face) &&
            hb_ot_var_named_instance_get_design_coords(face, instance - 1, &length,
                                                       coordinates.data()) == count && length == count;
    } else if (valid) {
        for (unsigned i = 0; i < count; ++i) coordinates[i] = axes[i].default_value;
    }
    if (valid && count) {
        std::vector<hb_variation_t> values;
        values.reserve(count);
        for (unsigned i = 0; i < count; ++i) {
            double value = coordinates[i];
            if (std::isfinite(weight)) {
                if (axes[i].tag == HB_TAG('w','g','h','t')) value = mine_font_opentype_weight(weight);
                else if (opticalSize && axes[i].tag == HB_TAG('o','p','s','z')) value = points;
            }
            value = std::clamp(value, double(axes[i].min_value), double(axes[i].max_value));
            values.push_back({axes[i].tag, float(std::lround(value * 65536.) / 65536.)});
        }
        hb_font_set_variations(probe->shaper, values.data(), values.size());
    }
    return valid ? std::move(probe) : nullptr;
}
uint32_t fallbackFont(Face &base,const uint16_t *text,uint32_t length,uint32_t start,uint32_t end,
                      const hb_segment_properties_t &context,const mine_font_shape_options *options=nullptr) {
    std::u16string characters;
    characters.reserve(end-start);
    for(uint32_t i=start;i<end;i++)characters.push_back(text[i]);
    auto key=std::make_pair(std::move(characters),int(context.direction));
    bool cacheable=!options||(!options->feature_count&&!options->script&&
                             (!options->language||options->language==base.language));
    auto cached=base.clusterFonts.find(key);
    if(cacheable&&cached!=base.clusterFonts.end())return cached->second;
    if(!base.candidates) {
        FcResult result;
        // Do not trim equal Unicode charsets: fonts can differ in sequence and
        // variation support even when their nominal character coverage agrees.
        FontSets sets(base.config);
        if (!sets.valid) return 0;
        if (base.needsFallbackSubstitution) {
            FcConfigSubstitute(base.config, base.query, FcMatchPattern);
            FcDefaultSubstitute(base.query);
            base.needsFallbackSubstitution = false;
        }
        base.candidates=FcFontSetSort(base.config,sets.sets,sets.count,base.query,FcFalse,nullptr,&result);
        if(base.candidates) {
            base.candidateSlots.resize(base.candidates->nfont,-2);
            base.candidateProbes.resize(base.candidates->nfont);
            base.candidatePatterns.resize(base.candidates->nfont);
        }
    }
    std::vector<uint32_t> scalars;
    std::vector<std::array<uint32_t,2>> required;
    bool composition=false;
    for(uint32_t i=start;i<end;) {
        uint32_t scalar=nextScalar(text,i,end);
        scalars.push_back(scalar);
        auto kind=text::GraphemeClass(text::property(scalar)&15);
        composition|=kind==text::Extend || kind==text::SpacingMark ||
                     kind==text::L || kind==text::V || kind==text::T;
    }
    // Coverage tests need a set, while shaping below still uses the untouched
    // UTF-16 span. Avoid repeating composition/cmap work for long joining runs.
    std::sort(scalars.begin(),scalars.end());
    scalars.erase(std::unique(scalars.begin(),scalars.end()),scalars.end());
    for(uint32_t scalar:scalars) {
        uint32_t a=0,b=0;auto kind=text::GraphemeClass(text::property(scalar)&15);
        if(kind==text::ZWJ || kind==text::Extend || kind==text::SpacingMark ||
           kind==text::L || kind==text::V || kind==text::T ||
           hb_unicode_general_category(hb_unicode_funcs_get_default(),scalar)==HB_UNICODE_GENERAL_CATEGORY_FORMAT ||
           hb_unicode_decompose(hb_unicode_funcs_get_default(),scalar,&a,&b))continue;
        // The Indic normalizer can also compose YA+nukta to YYA despite its
        // Unicode composition exclusion. Either cmap entry can shape the
        // sequence; a font containing neither cannot. Keep this alternative
        // instead of exempting YA from coverage checks entirely.
        if(composition && scalar==0x09af &&
           std::binary_search(scalars.begin(),scalars.end(),0x09bc)) {
            required.push_back({scalar,0x09df});
            continue;
        }
        // A base that can normalize to a composed glyph need not have its own
        // cmap entry. Combining marks alone do not exempt unrelated bases:
        // their missing nominal glyphs can reject a candidate before shaping.
        bool mayCompose=false;
        if(composition && scalar<0x3000) {
            // HarfBuzz also supports Hebrew presentation compositions.
            mayCompose=(scalar>=0x0590 && scalar<=0x05ff);
            if(!mayCompose)for(uint32_t second:scalars) {
                uint32_t combined=0;
                if(hb_unicode_compose(hb_unicode_funcs_get_default(),scalar,second,&combined)) {
                    mayCompose=true;break;
                }
            }
        }
        if(!mayCompose)required.push_back({scalar,0});
    }
    uint32_t selected=0;
    if(base.candidates)for(int i=0;i<base.candidates->nfont;i++) {
        FcPattern *candidate=base.candidates->fonts[i];
        FcCharSet *charset=nullptr;
        // Avoid opening unrelated fonts for a CJK character, joining word or
        // missing emoji sequence. Marks/selectors still get tested by shaping.
        if(FcPatternGetCharSet(candidate,FC_CHARSET,0,&charset)==FcResultMatch &&
           std::any_of(required.begin(),required.end(),[&](const auto &coverage){
               return !FcCharSetHasChar(charset,coverage[0]) &&
                   (!coverage[1] || !FcCharSetHasChar(charset,coverage[1]));
           }))continue;
        int32_t &slot=base.candidateSlots[i];
        if(slot==-2) {
            FcPattern *prepared=base.candidatePatterns[i];
            if(!prepared)prepared=base.candidatePatterns[i]=FcFontRenderPrepare(base.config,base.query,candidate);
            auto &probe=base.candidateProbes[i];
            if(prepared && !probe)probe=fallbackShapeProbe(prepared,base.points,base.uiWeight,std::isfinite(base.uiWeight));
            if(probe) {
                Shaped trial;
                if(shapeFace(*probe,text,length,start,end,0,trial,&context,options) &&
                   (trial.glyphs.empty() || std::any_of(trial.glyphs.begin(),trial.glyphs.end(),[](const mine_glyph &g){return !g.glyph;}))) {
                    continue;
                }
            }
            auto face=prepared?loadFace(prepared,base.points,base.uiWeight,std::isfinite(base.uiWeight)):nullptr;
            probe.reset();
            if(prepared)FcPatternDestroy(prepared);
            base.candidatePatterns[i]=nullptr;
            slot=-1;
            if(face && base.fallback.size()<INT32_MAX) {
                base.fallback.push_back(std::move(face));slot=(int32_t)base.fallback.size();
            }
        }
        if(slot<0)continue;
        Shaped trial;
        if(!shapeFace(*base.slot(slot),text,length,start,end,slot,trial,&context,options))continue;
        if(!trial.glyphs.empty() && std::none_of(trial.glyphs.begin(),trial.glyphs.end(),
                                               [](const mine_glyph &g){return !g.glyph;})) {
            selected=slot;break;
        }
    }
    if(cacheable)base.clusterFonts.emplace(std::move(key),selected);
    return selected;
}
int32_t shapeSpan(uint64_t handle,const uint16_t *text,uint32_t length,uint32_t start,uint32_t count,
              const mine_font_shape_options *options,mine_glyph *glyphs,uint32_t capacity,double *advance) {
    if((length && !text) || length>INT32_MAX || start>length || count>length-start)return -1;
    if(options) {
        if(options->direction>MINE_FONT_DIRECTION_BTT||(options->flags&~MINE_FONT_SHAPE_NO_FALLBACK)||options->feature_count>INT32_MAX||
           (options->feature_count&&!options->features))return -1;
        for(uint32_t i=0;i<options->feature_count;i++)if(options->features[i].start>options->features[i].end||
           (options->features[i].end!=UINT32_MAX&&options->features[i].end>length))return -1;
    }
    uint32_t stop=start+count;
    std::lock_guard lock(fontMutex);
    auto it=faces.find(handle);if(it==faces.end())return -1;
    Face &face=*it->second;
    mine_font_shape_options defaultOptions{};
    if(!face.language.empty()&&(!options||!options->language)) {
        if(options) defaultOptions=*options;
        defaultOptions.language=face.language.c_str();
        options=&defaultOptions;
    }
    Shaped original;
    if(!shapeFace(*face.primary,text,length,start,stop,0,original,nullptr,options))return -1;
    std::vector<mine_glyph> output;
    if((options&&(options->flags&MINE_FONT_SHAPE_NO_FALLBACK))||
       std::none_of(original.glyphs.begin(),original.glyphs.end(),[](const mine_glyph &g){return !g.glyph;}))
        output=std::move(original.glyphs);
    else {
        std::set<uint32_t> missing,clusters;
        for(const auto &g:original.glyphs) {
            clusters.insert(g.cluster);
            if(!g.glyph)missing.insert(g.cluster);
        }
        // A fallback item may not cut a UTF-16 scalar, a Unicode grapheme, a
        // HarfBuzz ligature cluster, or an unsafe joining boundary.
        std::vector<uint32_t> boundaries{start};
        text::GraphemeState state;
        for(uint32_t i=start;i<stop;) {
            uint32_t from=i,scalar=nextScalar(text,i,stop);
            uint8_t flags=text::property(scalar);
            if(from>start && state.boundary(flags) && clusters.count(from) && !original.unsafe.count(from))
                boundaries.push_back(from);
            state.consume(flags);
        }
        boundaries.push_back(stop);
        struct Item {uint32_t start,end,slot;};
        std::vector<Item> items;
        for(size_t i=1;i<boundaries.size();i++) {
            uint32_t start=boundaries[i-1],end=boundaries[i],slot=0;
            auto m=missing.lower_bound(start);
            if(m!=missing.end() && *m<end)
                slot=fallbackFont(face,text,length,start,end,original.properties,options);
            if(!items.empty() && items.back().slot==slot)items.back().end=end;
            else items.push_back({start,end,slot});
        }
        if(HB_DIRECTION_IS_BACKWARD(original.properties.direction))std::reverse(items.begin(),items.end());
        for(const auto &item:items) {
            if(!item.slot) {
                for(const auto &g:original.glyphs)
                    if(g.cluster>=item.start && g.cluster<item.end)output.push_back(g);
            } else {
                Shaped shaped;
                if(!shapeFace(*face.slot(item.slot),text,length,item.start,item.end,item.slot,shaped,&original.properties,options))return -1;
                // Coalescing equal-font neighbours may activate ligatures. If
                // that font still cannot shape the item, retain the original
                // notdef result instead of inventing a successful substitute.
                if(std::any_of(shaped.glyphs.begin(),shaped.glyphs.end(),[](const mine_glyph &g){return !g.glyph;})) {
                    for(const auto &g:original.glyphs)
                        if(g.cluster>=item.start && g.cluster<item.end)output.push_back(g);
                } else output.insert(output.end(),shaped.glyphs.begin(),shaped.glyphs.end());
            }
        }
    }
    if(output.size()>INT32_MAX)return -1;
    double width=0;
    for(size_t i=0;i<output.size();i++) {
        width+=output[i].xAdvance;
        if(glyphs && i<capacity)glyphs[i]=output[i];
    }
    if(advance)*advance=width;
    return (int32_t)output.size();
}
int32_t shape(uint64_t handle,const uint16_t *text,uint32_t length,mine_glyph *glyphs,
              uint32_t capacity,double *advance) {
    return shapeSpan(handle,text,length,0,length,nullptr,glyphs,capacity,advance);
}
uint32_t blend(uint32_t base, uint32_t ink, unsigned coverage) {
    unsigned alpha = ((ink >> 24) * coverage + 127) / 255;
    uint32_t result = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        unsigned a = (ink >> shift) & 255, b = (base >> shift) & 255;
        unsigned channel = (a * coverage + b * (255 - alpha) + 127) / 255;
        result |= std::min(channel, 255u) << shift;
    }
    return result;
}
int draw(uint64_t handle, const mine_glyph *glyphs, uint32_t count, const mine_text_target *t) {
    if (!t || !t->pixels || (count && !glyphs) || !std::isfinite(t->x) ||
        !std::isfinite(t->baseline))
        return -1;
    std::lock_guard lock(fontMutex);
    auto it = faces.find(handle);
    if (it == faces.end())
        return -1;
    Face &base = *it->second;
    double penX = t->x, penY = t->baseline;
    for (double component : {t->xx, t->xy, t->yx, t->yy})
        if (!std::isfinite(component) || std::abs(component) >= 16384)
            return -1;
    FT_Matrix transform = {std::lround(t->xx * 65536), std::lround(t->xy * 65536),
                           std::lround(t->yx * 65536), std::lround(t->yy * 65536)};
    int left = std::max(t->left, 0), top = std::max(t->top, 0),
        right = std::min<int64_t>(t->right, t->width),
        bottom = std::min<int64_t>(t->bottom, t->height);
    for (unsigned i = 0; i < count; i++) {
        const auto &g = glyphs[i];
        auto *face=base.slot(g.font_slot);
        if(!face)return -1;
        FT_Face font=face->raster;
        FT_Set_Transform(font,&transform,nullptr);
        if (!FT_Load_Glyph(font, g.glyph, FT_LOAD_DEFAULT) &&
            !FT_Render_Glyph(font->glyph, FT_RENDER_MODE_NORMAL)) {
            auto &b = font->glyph->bitmap;
            int64_t x = std::llround(penX + g.xOffset * t->xx + g.yOffset * t->xy) +
                        font->glyph->bitmap_left;
            int64_t y = std::llround(penY - g.xOffset * t->yx - g.yOffset * t->yy) -
                        font->glyph->bitmap_top;
            if ((b.pixel_mode == FT_PIXEL_MODE_GRAY || b.pixel_mode == FT_PIXEL_MODE_MONO) &&
                b.buffer) {
                for (int64_t row = std::max<int64_t>(0, top - y);
                     row < std::min<int64_t>(b.rows, bottom - y); row++) {
                    const uint8_t *source = b.pitch >= 0
                                                ? b.buffer + row * b.pitch
                                                : b.buffer + (b.rows - 1 - row) * (-b.pitch);
                    for (int64_t col = std::max<int64_t>(0, left - x);
                         col < std::min<int64_t>(b.width, right - x); col++) {
                        unsigned a = b.pixel_mode == FT_PIXEL_MODE_MONO
                                         ? ((source[col / 8] & (0x80 >> (col % 8))) ? 255 : 0)
                                         : source[col];
                        auto index = size_t(y + row) * t->width + x + col;
                        if (t->mask)
                            a = (a * t->mask[index] + 127) / 255;
                        auto &pixel = t->pixels[index];
                        pixel = blend(pixel, t->color, a);
                    }
                }
            }
        }
        penX += g.xAdvance * t->xx + g.yAdvance * t->xy;
        penY -= g.xAdvance * t->yx + g.yAdvance * t->yy;
    }
    return 0;
}
#if !defined(__OHOS__) || defined(MINE_OHOS_GPU_FONTS)
int drawGPU(uint64_t renderer,uint64_t handle,const mine_glyph *glyphs,uint32_t count,
             const mine_text_target *t,uint64_t mask, GlyphSubmission submit, void *context) {
    if(!t || (count && !glyphs) || t->mask || !std::isfinite(t->x) || !std::isfinite(t->baseline))return -1;
    for(double component:{t->xx,t->xy,t->yx,t->yy})
        if(!std::isfinite(component) || std::abs(component)>=16384)return -1;
    std::lock_guard lock(fontMutex);auto it=faces.find(handle);if(it==faces.end())return -1;
    Face &base=*it->second;
    FT_Matrix transform={std::lround(t->xx*65536),std::lround(t->xy*65536),
                         std::lround(t->yx*65536),std::lround(t->yy*65536)};
    mine_ui_gpu_state state{1,0,0,1,0,0,t->left,t->top,t->right,t->bottom,t->color,MINE_UI_SOURCE_OVER,mask};
    double penX=t->x,penY=t->baseline;
    std::vector<mine_ui_gpu_glyph_quad> quads;quads.reserve(count);
    for(uint32_t i=0;i<count;i++) {
        const auto &g=glyphs[i];Typeface *face=base.slot(g.font_slot);if(!face)return -1;
        FT_Face font=face->raster;
        mine_ui_gpu_glyph_key key{face->owner,g.glyph,font->size->metrics.x_ppem,font->size->metrics.y_ppem,
            (int32_t)transform.xx,(int32_t)transform.xy,(int32_t)transform.yx,(int32_t)transform.yy,0,0};
        std::array<int64_t,5> metricsKey{g.glyph,transform.xx,transform.xy,transform.yx,transform.yy};
        auto stored=face->gpuMetrics.find(metricsKey);uint64_t atlas=mine_ui_gpu_glyph_lookup(renderer,&key);
        if(stored==face->gpuMetrics.end() || (!atlas && stored->second.width && stored->second.height)) {
            FT_Set_Transform(font,&transform,nullptr);
            if(FT_Load_Glyph(font,g.glyph,FT_LOAD_DEFAULT) || FT_Render_Glyph(font->glyph,FT_RENDER_MODE_NORMAL))return -1;
            const auto &b=font->glyph->bitmap;
            if(b.width && b.rows) {
                if(!b.buffer || (b.pixel_mode!=FT_PIXEL_MODE_GRAY && b.pixel_mode!=FT_PIXEL_MODE_MONO))return -1;
                std::vector<uint8_t> coverage(size_t(b.width)*b.rows);
                for(uint32_t y=0;y<b.rows;y++) {
                    const uint8_t *row=b.pitch>=0?b.buffer+size_t(y)*b.pitch:b.buffer+size_t(b.rows-1-y)*(-b.pitch);
                    for(uint32_t x=0;x<b.width;x++)coverage[size_t(y)*b.width+x]=b.pixel_mode==FT_PIXEL_MODE_MONO?
                        ((row[x/8]&(0x80>>(x%8)))?255:0):row[x];
                }
                atlas=mine_ui_gpu_glyph_mask(renderer,&key,b.width,b.rows,b.width,coverage.data());if(!atlas)return -1;
            }
            stored=face->gpuMetrics.insert_or_assign(metricsKey,Typeface::GlyphMetrics{
                font->glyph->bitmap_left,font->glyph->bitmap_top,b.width,b.rows}).first;
        }
        const auto &metrics=stored->second;
        if(metrics.width && metrics.height) {
            double x=std::llround(penX+g.xOffset*t->xx+g.yOffset*t->xy)+metrics.left;
            double y=std::llround(penY-g.xOffset*t->yx-g.yOffset*t->yy)-metrics.top;
            quads.push_back({atlas,{x,y,double(metrics.width),double(metrics.height)}});
        }
        penX+=g.xAdvance*t->xx+g.yAdvance*t->xy;penY-=g.xAdvance*t->yx+g.yAdvance*t->yy;
    }
    return submit ? submit(context,renderer,state,std::move(quads))
                  : mine_ui_gpu_glyphs(renderer,&state,quads.data(),quads.size());
}
#endif
#include "font_data.inc"
} // namespace
void set_runtime_font_directory(std::string directory) {
    struct stat info{};
    std::unique_ptr<char, decltype(&std::free)> canonical(realpath(directory.c_str(),nullptr),&std::free);
    if (canonical && !::stat(canonical.get(),&info) && S_ISDIR(info.st_mode)) {
        std::lock_guard lock(fontMutex);
        runtimeFontDirectory = canonical.get();
    }
}

std::string readonly_font_resource(const char *path) {
    // Resource adaptation is intentionally finite. A real entry, including a
    // dangling symlink, retains ordinary filesystem behavior and always wins.
    if(!path||std::strcmp(path,"/System/Library/Fonts/HelveticaNeue.dfont"))return {};
    struct PreserveErrno {int value=errno;~PreserveErrno(){errno=value;}} preserve;
    struct stat existing{};
    if(!::lstat(path,&existing)||errno!=ENOENT)return {};
    try {
        std::lock_guard lock(fontMutex);
        if(!library&&FT_Init_FreeType(&library))return {};
        FcConfig *config=fontConfig();if(!config)return {};
        std::unique_ptr<FcPattern,decltype(&FcPatternDestroy)> query(FcPatternCreate(),FcPatternDestroy);
        if(!query)return {};
        addFamily(query.get(),"Helvetica Neue");
        addFamily(query.get(),"sans-serif");
        if(!FcPatternAddInteger(query.get(),FC_WEIGHT,FC_WEIGHT_REGULAR)||
           !FcPatternAddInteger(query.get(),FC_SLANT,FC_SLANT_ROMAN)||
           !FcPatternAddBool(query.get(),FC_SCALABLE,FcTrue))return {};
        FcConfigSubstitute(config,query.get(),FcMatchPattern);FcDefaultSubstitute(query.get());
        FcResult status;
        FontSets sets(config);
        if (!sets.valid) return {};
        std::unique_ptr<FcFontSet,decltype(&FcFontSetDestroy)> sorted(
            FcFontSetSort(config,sets.sets,sets.count,query.get(),FcFalse,nullptr,&status),FcFontSetDestroy);
        if(!sorted)return {};
        for(int i=0;i<sorted->nfont;i++) {
            FcChar8 *file=nullptr;int index=0;
            if(FcPatternGetString(sorted->fonts[i],FC_FILE,0,&file)!=FcResultMatch||
               FcPatternGetInteger(sorted->fonts[i],FC_INDEX,0,&index)!=FcResultMatch||index!=0)continue;
            // The legacy resource consumer opens face zero. Do not silently
            // substitute another TTC face or a variable-font named instance.
            FT_Face face=nullptr;
            if(FT_New_Face(library,reinterpret_cast<const char *>(file),0,&face))continue;
            bool usable=FT_IS_SCALABLE(face)&&!FT_Select_Charmap(face,FT_ENCODING_UNICODE)&&
                        FT_Get_Char_Index(face,'A')&&FT_Get_Char_Index(face,' ');
            FT_Done_Face(face);
            if(usable)return reinterpret_cast<const char *>(file);
        }
    } catch(const std::bad_alloc &) {}
    return {};
}
#if !defined(__OHOS__) || defined(MINE_OHOS_GPU_FONTS)
int font_draw_gpu(uint64_t renderer,uint64_t base_font,const mine_glyph *glyphs,uint32_t count,
                  const mine_text_target *target,uint64_t mask,GlyphSubmission submit,void *context) {
    return drawGPU(renderer,base_font,glyphs,count,target,mask,submit,context);
}
#endif
uintptr_t font_symbol(const std::string &name) {
#define ENTRY(key, fn)                                                                             \
    if (name == "_mine_host_font_" #key)                                                           \
    return reinterpret_cast<uintptr_t>(&fn)
    ENTRY(open, openFont);
    ENTRY(close, closeFont);
    ENTRY(shape, shape);
    ENTRY(draw, draw);
    ENTRY(open_traits, openTraits);
    ENTRY(open_weight, openWeight);
    ENTRY(open_ui, openUI);
    ENTRY(traits, fontTraits);
    ENTRY(families, fontFamilies);
#undef ENTRY
    return fontDataSymbol(name);
}
} // namespace mine
