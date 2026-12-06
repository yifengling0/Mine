/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <AppKit/NSDataAsset.h>
#import <CoreServices/UTType.h>
#include <fcntl.h>
#include <compression.h>
#include <mine/pdf_abi.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <span>
#include <vector>

namespace {
using Bytes = std::span<const uint8_t>;

Bytes slice(Bytes bytes, size_t offset, size_t size) {
    return offset <= bytes.size() && size <= bytes.size() - offset ? bytes.subspan(offset, size) : Bytes{};
}
bool tag(Bytes bytes, const char *value) {
    return bytes.size() >= 4 && !memcmp(bytes.data(), value, 4);
}
uint16_t be16(const uint8_t *p) { return (p[0] << 8) | p[1]; }
uint32_t be32(const uint8_t *p) { return (uint32_t(be16(p)) << 16) | be16(p + 2); }
uint16_t le16(const uint8_t *p) { return (p[1] << 8) | p[0]; }
uint32_t le32(const uint8_t *p) { return (uint32_t(le16(p + 2)) << 16) | le16(p); }

// BOM block references and B-trees are big endian. CoreUI keys and CSI
// records inside those blocks use the little-endian Apple host layout.
struct Store {
    Bytes file, blocks, names;
    bool open(Bytes bytes) {
        if (bytes.size() < 32 || memcmp(bytes.data(), "BOMStore", 8) || be32(bytes.data()+8) != 1) return false;
        file = bytes;
        blocks = slice(file, be32(bytes.data()+16), be32(bytes.data()+20));
        names = slice(file, be32(bytes.data()+24), be32(bytes.data()+28));
        return blocks.size() >= 4 && names.size() >= 4 && be32(blocks.data()) <= (blocks.size() - 4) / 8;
    }
    Bytes block(uint32_t number) const {
        if (!number || number >= be32(blocks.data())) return {};
        const uint8_t *entry = blocks.data() + 4 + size_t(number) * 8;
        return slice(file, be32(entry), be32(entry + 4));
    }
    Bytes named(const char *name) const {
        size_t offset = 4, length = strlen(name);
        for (uint32_t i=0; i<be32(names.data()); ++i) {
            auto entry = slice(names, offset, 5);
            if (entry.empty()) break;
            auto key = slice(names, offset+5, entry[4]);
            if (key.size() == length && !memcmp(key.data(), name, length)) return block(be32(entry.data()));
            offset += 5 + entry[4];
        }
        return {};
    }
    template<class Callback> void each(const char *treeName, Callback callback) const {
        const auto tree = named(treeName);
        if (tree.size() < 20 || !tag(tree, "tree")) return;
        uint32_t node = be32(tree.data()+8);
        // Descend once to the first leaf, then traverse the forward leaf links.
        // A node budget also bounds traversal of corrupt circular links.
        for (uint32_t visited=0; node && visited<be32(blocks.data()); ++visited) {
            const auto page = block(node);
            if (page.size() < 12) return;
            const unsigned count = be16(page.data()+2);
            if (!count || count > (page.size()-12)/8) return;
            if (!be16(page.data())) { node=be32(page.data()+12); continue; }
            for (unsigned n=0; n<count; ++n) {
                const uint8_t *entry = page.data()+12+n*8;
                callback(block(be32(entry+4)), be32(entry));
            }
            node = be32(page.data()+4);
        }
    }
};
struct Variant {
    uint32_t block;
    uint16_t appearance;
    uint16_t scale;
};
enum class CatalogKind { color, image, data };
struct Rendition {
    Bytes header, payload, link;
    explicit Rendition(Bytes block) {
        if (block.size() < 184 || !tag(block,"ISTC")) return;
        const uint32_t metadataSize=le32(block.data()+168), dataSize=le32(block.data()+180);
        if (metadataSize > block.size()-184 || dataSize > block.size()-184-metadataSize) return;
        payload=slice(block,184+size_t(metadataSize),dataSize);
        header=block.first(184+size_t(metadataSize));
        for (size_t n=184; n+8<=header.size();) {
            size_t size=le32(header.data()+n+4);
            if (size>header.size()-n-8) return;
            auto value=header.subspan(n+8,size);
            if (le32(header.data()+n)==1010 && tag(value,"KLNI")) link=value;
            n+=8+size;
        }
    }
};
NSImage *bitmapImage(const Rendition &);
}

@interface MineAssetCatalog : NSObject {
    void *_mapping;
    size_t _size;
    Store _store;
    NSMutableDictionary<NSString *, NSNumber *> *_identifiers;
    NSMutableDictionary<NSString *, NSNumber *> *_appearances, *_themeColors;
    std::map<uint16_t,std::vector<Variant>> _variants;
    std::vector<uint16_t> _keyFields;
    std::map<std::vector<uint16_t>,uint32_t> _atlasBlocks;
    NSCache *_atlases;
}
+ (instancetype)catalogInBundle:(NSBundle *)bundle;
+ (instancetype)catalogWithPath:(NSString *)path;
- (BOOL)themeColor:(NSString *)name components:(CGFloat *)values;
- (NSImage *)imageFromLink:(const Rendition &)image;
- (Rendition)rendition:(NSString *)name appearance:(NSString *)appearance kind:(CatalogKind)kind;
@end

@implementation MineAssetCatalog
- (instancetype)initWithPath:(NSString *)path {
    if (!(self=[super init])) return nil;
    const char *filename=path.fileSystemRepresentation;
    int fd=filename ? open(filename,O_RDONLY|O_CLOEXEC) : -1;
    if (fd < 0) { [self release]; return nil; }
    struct stat status;
    if (!fstat(fd,&status) && S_ISREG(status.st_mode) && status.st_size >= 32) {
        _size=(size_t)status.st_size;
        _mapping=mmap(NULL,_size,PROT_READ,MAP_PRIVATE,fd,0);
    }
    close(fd);
    if (!_mapping || _mapping==MAP_FAILED || !_store.open(Bytes((const uint8_t *)_mapping,_size))) {
        [self release]; return nil;
    }
    const auto format=_store.named("KEYFORMAT");
    if (format.size()<12 || !tag(format,"tmfk")) { [self release]; return nil; }
    unsigned count=le32(format.data()+8);
    if (!count || count>(format.size()-12)/4) { [self release]; return nil; }
    unsigned identifier=count, appearance=count, scale=count;
    for (unsigned n=0;n<count;++n) {
        _keyFields.push_back(le32(format.data()+12+n*4));
        switch (le32(format.data()+12+n*4)) {
            case 17: identifier=n; break;
            case 7: appearance=n; break;
            case 12: scale=n; break;
        }
    }
    if (identifier==count) { [self release]; return nil; }
    _identifiers=[NSMutableDictionary new];
    _appearances=[NSMutableDictionary new];
    _store.each("COLORS",[&](Bytes key,uint32_t value) {
        const auto record=_store.block(value);
        if (key.size()<5 || le32(key.data())!=0 || record.size()!=12 || le32(record.data())!=1) return;
        const char *text=(const char *)key.data()+4;
        size_t length=strnlen(text,key.size()-4);
        NSString *name=[[[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding] autorelease];
        if (name.length) {
            if (!_themeColors) _themeColors=[NSMutableDictionary new];
            _themeColors[name]=@(le32(record.data()+8));
        }
    });
    _store.each("FACETKEYS",[&](Bytes key,uint32_t value) {
        const auto facet=_store.block(value);
        if (key.empty() || facet.size()<6) return;
        unsigned fields=le16(facet.data()+4);
        if (fields>(facet.size()-6)/4) return;
        for (unsigned n=0;n<fields;++n) {
            const uint8_t *pair=facet.data()+6+n*4;
            if (le16(pair)!=17) continue;
            NSString *name=[[[NSString alloc] initWithBytes:key.data() length:key.size() encoding:NSUTF8StringEncoding] autorelease];
            if (name) _identifiers[name]=@(le16(pair+2));
            break;
        }
    });
    _store.each("APPEARANCEKEYS",[&](Bytes key,uint32_t value) {
        const auto appearanceKey=_store.block(value);
        if (key.empty() || appearanceKey.size()<2) return;
        NSString *name=[[[NSString alloc] initWithBytes:key.data() length:key.size() encoding:NSUTF8StringEncoding] autorelease];
        if (name) _appearances[name]=@(le16(appearanceKey.data()));
    });
    _store.each("RENDITIONS",[&](Bytes key,uint32_t value) {
        if (count>key.size()/2) return;
        auto field=[&](unsigned index)->uint16_t { return index<count ? le16(key.data()+index*2) : 0; };
        _variants[field(identifier)].push_back({value,field(appearance),field(scale)});
        if (!field(identifier)) {
            std::vector<uint16_t> keyValues(count);
            for (unsigned n=0;n<count;++n) keyValues[n]=field(n);
            _atlasBlocks.emplace(std::move(keyValues),value);
        }
    });
    return self;
}
+ (instancetype)catalogInBundle:(NSBundle *)bundle {
    if (!bundle) bundle=NSBundle.mainBundle;
    NSString *path=[bundle pathForResource:@"Assets" ofType:@"car"];
    return [self catalogWithPath:path];
}
+ (instancetype)catalogWithPath:(NSString *)path {
    if (!path) return nil;
    static NSCache *catalogs;
    @synchronized(self) {
        if (!catalogs) { catalogs=[NSCache new]; catalogs.countLimit=16; }
        MineAssetCatalog *catalog=[catalogs objectForKey:path];
        if (!catalog) {
            catalog=[[[self alloc] initWithPath:path] autorelease];
            if (catalog) [catalogs setObject:catalog forKey:path];
        }
        return [[catalog retain] autorelease];
    }
}
- (BOOL)themeColor:(NSString *)name components:(CGFloat *)values {
    NSNumber *value=name ? _themeColors[name] : nil;
    if (!value) return NO;
    uint32_t bgra=value.unsignedIntValue;
    values[0]=((bgra>>16)&255)/255.0;
    values[1]=((bgra>>8)&255)/255.0;
    values[2]=(bgra&255)/255.0;
    values[3]=(bgra>>24)/255.0;
    return YES;
}
- (Rendition)rendition:(NSString *)name appearance:(NSString *)appearance kind:(CatalogKind)kind {
    Rendition best({});
    NSNumber *identifier=name ? _identifiers[name] : nil;
    if (!identifier) return best;
    auto found=_variants.find(identifier.unsignedShortValue);
    if (found==_variants.end()) return best;
    uint16_t desired=appearance ? [_appearances[appearance] unsignedShortValue] : 0;
    int bestScore=-1;
    for (const Variant &variant : found->second) {
        if (variant.appearance && variant.appearance!=desired) continue;
        Rendition item(_store.block(variant.block));
        if (item.payload.empty() && (kind!=CatalogKind::image || item.link.empty())) continue;
        const bool data=item.header.size()>=40 && tag(item.header.subspan(24),"ATAD") && le16(item.header.data()+36)==1000;
        if ((kind==CatalogKind::data && (!data || !tag(item.payload,"DWAR"))) ||
            (kind==CatalogKind::color && !tag(item.payload,"RLOC")) ||
            (kind==CatalogKind::image && (data || (item.link.empty() && !tag(item.payload,"DWAR") && !tag(item.payload,"MLEC"))))) continue;
        int score=(variant.appearance==desired ? 65536 : 0) + variant.scale;
        if (score>bestScore) { best=item; bestScore=score; }
    }
    return best;
}
- (NSImage *)imageFromLink:(const Rendition &)image {
    Bytes link=image.link;
    if (link.size()<30 || le32(link.data()+4)!=0) return nil;
    uint32_t x=le32(link.data()+8), y=le32(link.data()+12);
    uint32_t width=le32(link.data()+16), height=le32(link.data()+20);
    size_t keySize=le32(link.data()+26);
    if (!width || !height || keySize%4 || keySize>link.size()-30) return nil;
    std::vector<uint16_t> key(_keyFields.size());
    for (size_t pos=30;pos<30+keySize;pos+=4) {
        uint16_t tag=le16(link.data()+pos);
        if (!tag) break;
        auto i=std::find(_keyFields.begin(),_keyFields.end(),tag);
        if (i==_keyFields.end()) return nil;
        key[i-_keyFields.begin()]=le16(link.data()+pos+2);
    }
    auto found=_atlasBlocks.find(key);
    if (found==_atlasBlocks.end()) return nil;
    @synchronized(self) {
        if (!_atlases) { _atlases=[NSCache new]; _atlases.totalCostLimit=32*1024*1024; }
        NSNumber *identifier=@(found->second);
        NSImage *atlas=[_atlases objectForKey:identifier];
        if (!atlas) {
            atlas=bitmapImage(Rendition(_store.block(found->second)));
            if (!atlas) return nil;
            [_atlases setObject:atlas forKey:identifier cost:NSUInteger(atlas.size.width)*NSUInteger(atlas.size.height)*4];
        }
        return [atlas mineAtlasImageAtX:x bottom:y width:width height:height];
    }
}
- (void)dealloc {
    if (_mapping && _mapping!=MAP_FAILED) munmap(_mapping,_size);
    [_atlases release]; [_themeColors release]; [_appearances release]; [_identifiers release]; [super dealloc];
}
@end

namespace {
// The index plane is packed from the high bit of each little-endian 16-bit
// word. Rows start on a word boundary, including odd-width symbols.
bool palettePixels(Bytes input, uint32_t width, uint32_t rows, bool opaque, uint32_t *output) {
    std::vector<uint8_t> decoded;
    if (input.size()>=4 && !memcmp(input.data(),"bvx",3)) {
        const size_t limit=10+4096*4+size_t(width)*2*rows;
        decoded.resize(limit+1);
        size_t size=compression_decode_buffer(decoded.data(),decoded.size(),input.data(),input.size(),NULL,COMPRESSION_LZFSE);
        if (!size || size>limit) return false;
        input=Bytes(decoded.data(),size);
    }
    if (input.size()<10 || le32(input.data())!=0xcafef00d || le32(input.data()+4)>1) return false;
    unsigned count=le16(input.data()+8);
    if (!count || count>4096 || count>(input.size()-10)/4) return false;
    unsigned bits=1;
    while (count>(1u<<bits)) bits*=2;
    size_t rowBytes=((size_t(width)*bits+15)/16)*2;
    auto palette=input.subspan(10,4*count), indices=input.subspan(10+4*count);
    if (indices.size()!=rowBytes*rows) return false;
    for (uint32_t y=0;y<rows;++y) for (uint32_t x=0;x<width;++x) {
        size_t bit=size_t(x)*bits;
        unsigned word=le16(indices.data()+rowBytes*y+(bit/16)*2);
        unsigned index=(word>>(16-bits-bit%16)) & ((1u<<bits)-1);
        if (index>=count) return false;
        const uint8_t *argb=palette.data()+4*index;
        output[size_t(y)*width+x]=uint32_t(opaque?255:argb[0])<<24 | uint32_t(argb[1])<<16 |
                                    uint32_t(argb[2])<<8 | argb[3];
    }
    return true;
}
void copyBitmapRow(const uint8_t *src, uint32_t *dst, unsigned width, unsigned channels, bool opaque) {
    if (channels==4) {
        memcpy(dst,src,size_t(width)*4);
        if (opaque) for (unsigned x=0;x<width;++x) dst[x]|=0xff000000;
    } else {
        for (unsigned x=0;x<width;++x)
            dst[x]=(uint32_t(opaque?255:src[2*x+1])<<24) | (0x010101u*src[2*x]);
    }
}
bool decodePredictedTile(Bytes data, unsigned w, unsigned h, unsigned channels, unsigned version,
                         uint32_t *dst, unsigned stride) {
    size_t pixels=size_t(w)*h, predicted=channels==2?1:3, row=size_t(w)*predicted;
    size_t used=pixels+h+2*pixels*predicted;
    if (data.size()<used || data.size()>((used+15)&~size_t(15))) return false;
    const uint8_t *selectors=data.data()+pixels, *hi=selectors+h, *lo=hi+pixels*predicted;
    std::vector<int16_t> previous(row),current(row);
    for (unsigned y=0;y<h;++y) {
        unsigned mode=selectors[y];
        if (mode>4) return false;
        for (unsigned x=0;x<w;++x) {
            size_t i=size_t(x)*predicted;
            bool fromLeft=mode==1 && x && std::abs(previous[i]-previous[i-predicted])
                                             <=std::abs(current[i-predicted]-previous[i-predicted]);
            for (size_t c=0;c<predicted;++c) {
                size_t p=i+c,k=y*row+p;
                int left=x?current[p-predicted]:0, up=previous[p];
                int prediction=0;
                switch (mode) {
                    case 1: prediction=fromLeft?left:up; break;
                    case 2: prediction=left; break;
                    case 3: prediction=up; break;
                    case 4: prediction=x?(left+up+1)/2:up; break;
                }
                unsigned residual=(unsigned(hi[k])<<8)|lo[k];
                int delta=int(residual>>1);
                current[p]=int16_t(prediction+((residual&1)?-delta:delta));
            }
            unsigned rgba=uint32_t(data[size_t(y)*w+x])<<24;
            int luma=current[i];
            if (predicted==1) rgba|=0x010101u*std::clamp(luma,0,255);
            else {
                int co=current[i+1]*(version?2:1), cg=current[i+2]*(version?2:1);
                int t=luma-cg/2, r=t-co/2, b=r+co;
                rgba|=uint32_t(uint8_t(r))<<16 | uint32_t(uint8_t(t+cg))<<8 | uint8_t(b);
            }
            dst[size_t(y)*stride+x]=rgba;
        }
        current.swap(previous);
    }
    return true;
}
bool decodeLegacySegment(Bytes segment, size_t expected, std::vector<uint8_t> &tile) {
    if (segment.empty()) return false;
    // A legacy segment may contain only the LZVN block payload. libcompression
    // accepts it inside the standard LZFSE block framing.
    std::vector<uint8_t> framed;
    if (segment.size()<4 || memcmp(segment.data(),"bvx",3)!=0) {
        framed.resize(segment.size()+16);
        memcpy(framed.data(),"bvxn",4);
        for (unsigned i=0;i<4;++i) {
            framed[4+i]=uint8_t(expected>>(8*i));
            framed[8+i]=uint8_t(segment.size()>>(8*i));
        }
        memcpy(framed.data()+12,segment.data(),segment.size());
        memcpy(framed.data()+12+segment.size(),"bvx$",4);
        segment=framed;
    }
    tile.resize(expected+1);
    if (compression_decode_buffer(tile.data(),tile.size(),segment.data(),segment.size(),
                                  nullptr,COMPRESSION_LZFSE)!=expected) return false;
    tile.resize(expected);
    return true;
}

// Encoding 10 (dmap) uses fixed 256-pixel tiles and puts the first segment
// length in the header. Encoding 11 (dmp2) has its own tile geometry.
bool legacyDeepmapPixels(Bytes wrapped,unsigned width,unsigned height,unsigned channels,uint32_t *output) {
    if (wrapped.size()<28 || le32(wrapped.data()+8)!=wrapped.size()-16 ||
        le32(wrapped.data()+12)!=0 || !tag(wrapped.subspan(16),"dmap") || wrapped[23]!=channels)
        return false;
    unsigned method=wrapped[20];
    uint32_t word=le32(wrapped.data()+24);
    Bytes body=wrapped.subspan(28);
    if (method==1) {
        if (body.size()!=size_t(width)*height*channels) return false;
        for (unsigned y=0;y<height;++y)
            copyBitmapRow(body.data()+size_t(y)*width*channels,output+size_t(y)*width,width,channels,false);
        return true;
    }
    if (method<2 || method>4) return false;
    Bytes palette;
    unsigned paletteChannels=0;
    if (method==4) {
        unsigned entries=word & 0xffff;
        paletteChannels=word>>16;
        if (!paletteChannels) paletteChannels=channels-1;
        if (!entries || entries>256 || paletteChannels>channels || body.size()<entries*channels+4)
            return false;
        palette=body.first(entries*channels);
        body=body.subspan(palette.size());
        word=le32(body.data());
        body=body.subspan(4);
    }
    std::vector<uint8_t> tile;
    for (unsigned top=0;top<height;top+=256) for (unsigned left=0;left<width;left+=256) {
        unsigned w=std::min(256u,width-left),h=std::min(256u,height-top);
        size_t count=size_t(w)*h;
        unsigned separate=channels-paletteChannels;
        size_t expected=method==4 ? count*(1+separate) : count*channels;
        if (method==2) expected=(count*(2*channels-1)+h+7)&~size_t(7);
        if (word>body.size() || !decodeLegacySegment(body.first(word),expected,tile)) return false;
        body=body.subspan(word);
        auto *dest=output+size_t(top)*width+left;
        if (method==2) {
            if (!decodePredictedTile(tile,w,h,channels,1,dest,width)) return false;
        } else if (method==3) {
            for (unsigned y=0;y<h;++y)
                copyBitmapRow(tile.data()+size_t(y)*w*channels,dest+size_t(y)*width,w,channels,false);
        } else {
            for (unsigned y=0;y<h;++y) for (unsigned x=0;x<w;++x) {
                size_t i=size_t(y)*w+x, index=tile[separate*count+i];
                if (index>=palette.size()/channels) return false;
                uint8_t pixel[4];
                memcpy(pixel,palette.data()+index*channels,paletteChannels);
                for (unsigned c=0;c<separate;++c) pixel[paletteChannels+c]=tile[c*count+i];
                copyBitmapRow(pixel,dest+size_t(y)*width+x,1,channels,false);
            }
        }
        if (left+w<width || top+h<height) {
            if (body.size()<4) return false;
            word=le32(body.data());
            body=body.subspan(4);
        }
    }
    return body.empty();
}
bool deepmapPixels(Bytes wrapped,unsigned width,unsigned height,unsigned channels,uint32_t *output) {
    if (wrapped.size()<32 || le32(wrapped.data())!=1 || le32(wrapped.data()+12)!=0 ||
        le32(wrapped.data()+8)!=wrapped.size()-16) return false;
    Bytes blob=wrapped.subspan(16);
    if (!tag(blob,"dmp2") || blob[5]>1 || blob[7]!=channels) return false;
    const unsigned codec=blob[4], tileWidth=le16(blob.data()+8), tileHeight=le16(blob.data()+10);
    if (!tileWidth || !tileHeight || codec<1 || codec>4) return false;
    if (codec==4) {
        const uint32_t entries=1+le16(blob.data()+12), entrySize=le16(blob.data()+14);
        if (channels!=4 || entrySize!=4 || entries>257 || 16+entries*4>=blob.size()) return false;
        auto palette=blob.subspan(16,entries*4), stream=blob.subspan(16+entries*4);
        size_t count=size_t(width)*height;
        std::vector<uint8_t> indices(count+1);
        if (compression_decode_buffer(indices.data(),indices.size(),stream.data(),stream.size(),NULL,COMPRESSION_LZFSE)!=count) return false;
        for (size_t i=0;i<count;++i) {
            unsigned index=indices[i]; if (index>=entries) return false;
            const uint8_t *p=palette.data()+4*index;
            unsigned a=p[3];
            auto premul=[a](unsigned v){ return (a*v+127)/255; };
            output[i]=a<<24 | premul(p[2])<<16 | premul(p[1])<<8 | premul(p[0]);
        }
        return true;
    }
    size_t offset=12;
    for (unsigned top=0;top<height;top+=tileHeight) for (unsigned left=0;left<width;left+=tileWidth) {
        unsigned w=std::min(tileWidth,width-left),h=std::min(tileHeight,height-top);
        size_t count=size_t(w)*h;
        if (offset+4>blob.size()) return false;
        size_t length=le32(blob.data()+offset);offset+=4;
        Bytes input=slice(blob,offset,length);
        if (input.empty()) return false;
        offset+=length;
        std::vector<uint8_t> decoded;
        if (codec!=1) {
            size_t expected=codec==2 ? ((count*(channels==2?3:7)+h+15)&~size_t(15)) : count*channels;
            decoded.resize(expected+1);
            size_t size=compression_decode_buffer(decoded.data(),decoded.size(),input.data(),input.size(),NULL,COMPRESSION_LZFSE);
            if (!size || size>expected) return false;
            input=Bytes(decoded.data(),size);
        }
        auto out=output+size_t(top)*width+left;
        if (codec==2) {
            if (!decodePredictedTile(input,w,h,channels,blob[5],out,width)) return false;
        } else {
            if (input.size()!=count*channels) return false;
            for (unsigned y=0;y<h;++y)
                copyBitmapRow(input.data()+size_t(y)*w*channels,out+size_t(y)*width,w,channels,false);
        }
    }
    return offset==blob.size();
}
NSImage *bitmapImage(const Rendition &item) {
    const auto payload=item.payload;
    if (payload.size()<16 || !tag(payload,"MLEC")) return nil;
    const unsigned channels=tag(item.header.subspan(24),"BGRA") ? 4 : tag(item.header.subspan(24)," 8AG") ? 2 : 0;
    if (!channels) return nil;
    const uint32_t width=le32(item.header.data()+12), height=le32(item.header.data()+16);
    if (!width || !height || width>MINE_PDF_MAX_SIDE || height>MINE_PDF_MAX_SIDE ||
        uint64_t(width)*height>MINE_PDF_MAX_PIXELS) return nil;
    size_t stride=size_t(width)*channels;
    const auto metadata=item.header.subspan(184);
    for (size_t offset=0; offset+8<=metadata.size();) {
        auto data=slice(metadata,offset+8,le32(metadata.data()+offset+4));
        const uint32_t size=le32(metadata.data()+offset+4);
        if (data.size()!=size) return nil;
        if (le32(metadata.data()+offset)==1007 && data.size()>=4) stride=le32(data.data());
        offset+=8+data.size();
    }
    const uint32_t flags=le32(payload.data()+4), encoding=le32(payload.data()+8), length=le32(payload.data()+12);
    if ((encoding!=0 && encoding!=4 && encoding!=8 && encoding!=10 && encoding!=11) || stride<size_t(width)*channels || stride>MINE_PDF_MAX_BYTES/height) return nil;
    const bool chunked=flags&1, opaque=flags&2;
    std::vector<uint32_t> pixels(size_t(width)*height);
    size_t offset=16;
    uint32_t y=0;
    const uint32_t chunks=chunked ? length : 1;
    if (!chunks || chunks>height) return nil;
    for (uint32_t n=0;n<chunks;++n) {
        uint32_t rows=height, size=length;
        if (chunked) {
            const auto chunk=slice(payload,offset,20);
            if (!tag(chunk,"KCBC")) return nil;
            rows=le32(chunk.data()+12); size=le32(chunk.data()+16); offset+=20;
        }
        const auto compressed=slice(payload,offset,size);
        if (!rows || rows>height-y || compressed.empty()) return nil;
        uint32_t *out=pixels.data()+size_t(y)*width;
        if (encoding==10) {
            if (!legacyDeepmapPixels(compressed,width,rows,channels,out)) return nil;
        } else if (encoding==11) {
            if (!deepmapPixels(compressed,width,rows,channels,out)) return nil;
        } else if (encoding==8) {
            if (!palettePixels(compressed,width,rows,opaque,out)) return nil;
        } else {
            Bytes raw=compressed; std::vector<uint8_t> decoded;
            size_t expected=stride*rows;
            if (encoding==4) {
                decoded.resize(expected+1);
                size_t actual=compression_decode_buffer(decoded.data(),decoded.size(),compressed.data(),compressed.size(),NULL,COMPRESSION_LZFSE);
                if (actual!=expected) return nil;
                raw=Bytes(decoded.data(),expected);
            }
            if (raw.size()!=expected) return nil;
            for (uint32_t row=0;row<rows;++row) {
                auto *dest=out+size_t(row)*width;
                copyBitmapRow(raw.data()+size_t(row)*stride,dest,width,channels,opaque);
            }
        }
        offset+=size; y+=rows;
    }
    return y==height ? [NSImage mineImageWithPremultipliedPixels:pixels.data() width:width height:height] : nil;
}
}

id mineAppearanceCatalog(NSBundle *bundle,NSString *name) {
    if (!name.length || ![name isEqual:name.lastPathComponent]) return nil;
    return [MineAssetCatalog catalogWithPath:[bundle pathForResource:name ofType:@"car"]];
}
BOOL mineThemeColor(id catalog,NSString *name,CGFloat rgba[4]) {
    return [(MineAssetCatalog *)catalog themeColor:name components:rgba];
}
NSImage *mineCatalogImage(NSBundle *bundle,NSString *name) {
    MineAssetCatalog *catalog=[MineAssetCatalog catalogInBundle:bundle];
    if (!catalog) return nil;
    auto item=[catalog rendition:name appearance:NSApp.effectiveAppearance.name kind:CatalogKind::image];
    if (item.header.empty()) return nil;
    NSImage *image=nil;
    if (tag(item.payload,"DWAR") && item.payload.size()>=12) {
        auto content=slice(item.payload,12,le32(item.payload.data()+8));
        if (!content.empty()) {
            NSData *data=[NSData dataWithBytesNoCopy:(void *)content.data() length:content.size() freeWhenDone:NO];
            // PDF images retain their original data to rasterize on demand.
            if (content.size()>=5 && !memcmp(content.data(),"%PDF-",5)) data=[NSData dataWithBytes:content.data() length:content.size()];
            image=[[[NSImage alloc] initWithData:data] autorelease];
        }
    } else if (!item.link.empty()) image=[catalog imageFromLink:item];
    else image=bitmapImage(item);
    const uint32_t scale=le32(item.header.data()+20);
    if (image && scale && scale!=100) image.size=NSMakeSize(image.size.width*100/scale,image.size.height*100/scale);
    return image;
}

BOOL mineCatalogColor(NSBundle *bundle,NSString *name,NSString *appearance,CGFloat rgba[4]) {
    MineAssetCatalog *catalog=[MineAssetCatalog catalogInBundle:bundle];
    if (!catalog) return NO;
    auto item=[catalog rendition:name appearance:appearance kind:CatalogKind::color];
    if (item.payload.size()<16 || !tag(item.payload,"RLOC")) return NO;
    const auto *p=item.payload.data();
    const uint32_t space=le32(p+8)&255;
    if (space!=1 && space!=2 && space!=4) return NO; // Encoded sRGB and grayscale.
    const uint32_t components=le32(p+12);
    if ((components!=2 && components!=4) || item.payload.size()-16<components*sizeof(double)) return NO;
    double values[4];
    memcpy(values,p+16,components*sizeof(double));
    for (unsigned n=0;n<components;++n) if (!std::isfinite(values[n])) return NO;
    if (components==4) memcpy(rgba,values,sizeof(values));
    else { rgba[0]=rgba[1]=rgba[2]=values[0]; rgba[3]=values[1]; }
    return YES;
}

@implementation NSDataAsset
- (instancetype)initWithName:(NSDataAssetName)name { return [self initWithName:name bundle:NSBundle.mainBundle]; }
- (instancetype)initWithName:(NSDataAssetName)name bundle:(NSBundle *)bundle {
    if (!(self=[super init])) return nil;
    MineAssetCatalog *catalog=[MineAssetCatalog catalogInBundle:bundle];
    if (!catalog || !name) { [self release]; return nil; }
    auto item=[catalog rendition:name appearance:NSApp.effectiveAppearance.name kind:CatalogKind::data];
    if (item.payload.size()<12) { [self release]; return nil; }
    uint32_t size=le32(item.payload.data()+8);
    if (size>item.payload.size()-12) { [self release]; return nil; }
    _name=[name copy]; _data=[[NSData alloc] initWithBytes:item.payload.data()+12 length:size];
    const char *filename=(const char *)item.header.data()+40;
    NSString *source=[[[NSString alloc] initWithBytes:filename length:strnlen(filename,128) encoding:NSUTF8StringEncoding] autorelease];
    NSString *ext=source.pathExtension;
    _typeIdentifier=ext.length ? (NSString *)UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,(CFStringRef)ext,NULL) : nil;
    if (!_typeIdentifier) _typeIdentifier=[@"public.data" copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_name release];[_data release];[_typeIdentifier release];[super dealloc]; }
@end
