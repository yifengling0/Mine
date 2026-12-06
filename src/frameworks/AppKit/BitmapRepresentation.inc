/* SPDX-License-Identifier: MIT */
#import <ImageIO/CGImageDestination.h>
#import <ImageIO/CGImageSource.h>
#include <CoreGraphics/CGDataProvider.h>
#include <limits.h>

#import <ImageIO/CGImageProperties.h>

NSString *const NSImageCompressionFactor=@"NSImageCompressionFactor";
NSString *const NSImageCurrentFrame = @"NSImageCurrentFrame";
NSString *const NSImageCurrentFrameDuration = @"NSImageCurrentFrameDuration";
NSString *const NSImageFrameCount = @"NSImageFrameCount";
NSString *const NSImageLoopCount = @"NSImageLoopCount";
NSString *const NSImageColorSyncProfileData=@"NSImageColorSyncProfileData";
@interface NSImage (MineBitmapRepresentation)
- (NSGraphicsContext *)mineBitmapAtWidth:(int)width height:(int)height;
@end
@interface NSBitmapImageRep ()
- (instancetype)initWithMineImage:(NSImage *)image raster:(NSSize)raster;
- (BOOL)mineHasVisiblePixelsFromColumn:(NSInteger)left toColumn:(NSInteger)right
                              fromRow:(NSInteger)top toRow:(NSInteger)bottom;
@end

static unsigned char sample8(const unsigned char *row, size_t bit, unsigned bits, NSBitmapFormat format) {
    if (bits<8)
        return (((row[bit/8] >> (8-bits-(bit%8))) & ((1U<<bits)-1)) * 255) / ((1U<<bits)-1);
    const unsigned char *p=row+bit/8;
    if (bits==8) return *p;
    if (bits==16) {
        unsigned v=(format & NSBitmapFormatSixteenBitBigEndian) ? ((p[0]<<8)|p[1]) : (p[0]|(p[1]<<8));
        return (v+128)/257;
    }
    uint32_t raw;
    memcpy(&raw,p,sizeof(raw));
    if (format&NSBitmapFormatThirtyTwoBitBigEndian) raw=__builtin_bswap32(raw);
    float f;
    memcpy(&f,&raw,sizeof(f));
    return isfinite(f) ? (unsigned char)(fmin(1.,fmax(0.,f))*255+.5) : 0;
}
static void bitmapProviderRelease(void *,const void *data,size_t) { free((void *)data); }

// Baseline TIFF with one uncompressed strip and straight 8-bit samples.
static NSData *tiffRepresentation(CGImageRef image) {
    if (!image) return nil;
    CGColorSpaceRef space=CGImageGetColorSpace(image);
    BOOL gray=CGColorSpaceGetModel(space)==kCGColorSpaceModelMonochrome;
    NSData *profile=[(id)CGColorSpaceCopyICCData(space) autorelease];
    size_t length=0;
    unsigned char *pixels=profile ? mine_cgimage_copy_rgba8_in_space(image,space,&length)
                                  : mine_cgimage_copy_rgba8(image,&length);
    if (!pixels) return nil;
    if (gray) {
        for (size_t i=0;i<length/4;++i) {
            unsigned char luma=pixels[4*i],alpha=pixels[4*i+3];
            pixels[2*i]=luma;pixels[2*i+1]=alpha;
        }
        length/=2;
    }
    uint32_t channels=gray?2:4;
    uint32_t entries=profile.length ? 12 : 11, bpsOffset=8+2+entries*12+4, dataOffset=bpsOffset+(gray?0:8);
    if (length>UINT32_MAX-dataOffset || profile.length>UINT32_MAX-dataOffset-length) { free(pixels);return nil; }
    NSMutableData *data=[NSMutableData dataWithLength:dataOffset+length+profile.length];
    if (!data) { free(pixels);return nil; }
    auto *bytes=(unsigned char *)data.mutableBytes;
    auto u16=[&](size_t i,uint16_t v){bytes[i]=v;bytes[i+1]=v>>8;};
    auto u32=[&](size_t i,uint32_t v){u16(i,v);u16(i+2,v>>16);};
    bytes[0]='I';bytes[1]='I';u16(2,42);u32(4,8);u16(8,entries);
    size_t at=10;
    auto tag=[&](uint16_t id,uint16_t type,uint32_t count,uint32_t value) {
        u16(at,id);u16(at+2,type);u32(at+4,count);u32(at+8,value);at+=12;
    };
    tag(256,4,1,CGImageGetWidth(image));tag(257,4,1,CGImageGetHeight(image));
    tag(258,3,channels,gray?0x80008:bpsOffset);tag(259,3,1,1);tag(262,3,1,gray?1:2);
    tag(273,4,1,dataOffset);tag(277,3,1,channels);tag(278,4,1,CGImageGetHeight(image));tag(279,4,1,length);
    tag(284,3,1,1);tag(338,3,1,2);u32(at,0);
    if (profile.length) {
        tag(34675,7,(uint32_t)profile.length,(uint32_t)(dataOffset+length));
        u32(at,0);
        memcpy(bytes+dataOffset+length,profile.bytes,profile.length);
    }
    if (!gray)
        for (unsigned i=0;i<4;++i) u16(bpsOffset+i*2,8);
    memcpy(bytes+dataOffset,pixels,length);free(pixels);return data;
}
@implementation NSBitmapImageRep {
    unsigned char *_planes[4];
    NSInteger _bits, _samples, _row, _pixelBits;
    BOOL _planar, _alpha, _owns, _gray;
    NSBitmapFormat _format;
    NSSize _logical;
    CGImageRef _sourceImage;
    CGImageSourceRef _animation;
    NSUInteger _currentFrame;
    NSColorSpace *_colorSpace;
    NSMutableDictionary *_properties;
}
- (instancetype)initWithMineImage:(NSImage *)image raster:(NSSize)raster {
    if (!(self=[super init])) return nil;
    if (!image || !(raster.width>0 && raster.height>0) || raster.width>MINE_PDF_MAX_SIDE ||
        raster.height>MINE_PDF_MAX_SIDE || ceil(raster.width)*ceil(raster.height)>MINE_PDF_MAX_PIXELS) {
        [self release];return nil;
    }
    MineCanvas canvas=[image mineBitmapAtWidth:(int)ceil(raster.width) height:(int)ceil(raster.height)].mineCanvas;
    if (!canvas.width || !canvas.height) { [self release];return nil; }
    _representation=[image retain];_logical=image.size;
    _pixelWidth=canvas.width;_pixelHeight=canvas.height;
    _bits=8;_samples=4;_pixelBits=32;_row=_pixelWidth*4;_alpha=YES;
    return self;
}
+ (instancetype)imageRepWithData:(NSData *)data {
    return [[[self alloc] initWithData:data] autorelease];
}
+ (NSArray *)imageRepsWithData:(NSData *)data {
    return [self mineRepsWithData:data all:YES];
}
- (instancetype)initWithData:(NSData *)data {
    if (data.length>=5 && !memcmp(data.bytes,"%PDF-",5)) { [self release];return nil; }
    CGImageSourceRef source=CGImageSourceCreateWithData((CFDataRef)data,NULL);
    if (source) {
        CGImageRef decoded=CGImageSourceCreateImageAtIndex(source,0,NULL);
        self=[self initWithCGImage:decoded];
        CGImageRelease(decoded);
        if (self && CGImageSourceGetCount(source) > 1) _animation = source;
        else CFRelease(source);
        return self;
    }
    NSImage *image=[[NSImage alloc]initWithData:data];
    self=[self initWithMineImage:image raster:image.size];[image release];return self;
}
- (instancetype)initWithCGImage:(CGImageRef)cg {
    if (cg && !CGImageIsMask(cg)) {
        if (!(self=[super init])) return nil;
        size_t width=CGImageGetWidth(cg),height=CGImageGetHeight(cg);
        if (!width || !height || width>MINE_PDF_MAX_SIDE || height>MINE_PDF_MAX_SIDE ||
            height>MINE_PDF_MAX_PIXELS/width) { [self release];return nil; }
        _sourceImage=CGImageRetain(cg);
        _pixelWidth=width;_pixelHeight=height;
        _logical=NSMakeSize(_pixelWidth,_pixelHeight);
        _colorSpace=[[NSColorSpace alloc] initWithCGColorSpace:CGImageGetColorSpace(cg)];
        _gray=_colorSpace.numberOfColorComponents==1;
        _alpha=YES;_bits=8;_samples=(_gray?1:3)+1;_pixelBits=_samples*8;_row=_pixelWidth*_samples;
        _format=NSBitmapFormatAlphaNonpremultiplied;
        return self;
    }
    NSImage *image=[[NSImage alloc]initWithCGImage:cg size:NSMakeSize(0,0)];
    self=[self initWithMineImage:image raster:image.size];[image release];return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSData *data=[coder decodeObjectForKey:@"NSTIFFRepresentation"];
    if (![data isKindOfClass:NSData.class]) mineRaise(NSInvalidUnarchiveOperationException,@"Bitmap image archive has no supported data");
    self=[self initWithData:data];
    if (!self) mineRaise(NSInvalidUnarchiveOperationException,@"Bitmap image data could not be decoded");
    return self;
}
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h
 bitsPerSample:(NSInteger)b samplesPerPixel:(NSInteger)n hasAlpha:(BOOL)a isPlanar:(BOOL)p
 colorSpaceName:(NSString *)space bytesPerRow:(NSInteger)row bitsPerPixel:(NSInteger)pixelBits {
    return [self initWithBitmapDataPlanes:planes pixelsWide:w pixelsHigh:h bitsPerSample:b samplesPerPixel:n
                                 hasAlpha:a isPlanar:p colorSpaceName:space bitmapFormat:0 bytesPerRow:row bitsPerPixel:pixelBits];
}
- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h
 bitsPerSample:(NSInteger)b samplesPerPixel:(NSInteger)n hasAlpha:(BOOL)a isPlanar:(BOOL)p
 colorSpaceName:(NSString *)space bitmapFormat:(NSBitmapFormat)format bytesPerRow:(NSInteger)row bitsPerPixel:(NSInteger)pixelBits {
    if (!(self=[super init])) return nil;
    _gray=[space isEqual:NSCalibratedWhiteColorSpace] || [space isEqual:NSDeviceWhiteColorSpace];
    BOOL rgb=[space isEqual:NSCalibratedRGBColorSpace] || [space isEqual:NSDeviceRGBColorSpace];
    if ((!_gray && !rgb) || n!=(_gray?1:3)+(a?1:0) || w<=0 || h<=0 ||
        w>MINE_PDF_MAX_SIDE || h>MINE_PDF_MAX_SIDE || w*h>MINE_PDF_MAX_PIXELS ||
        (b!=1 && b!=2 && b!=4 && b!=8 && b!=16 && b!=32) ||
        ((b==32) != !!(format&NSBitmapFormatFloatingPointSamples)) ||
        (format & ~(NSBitmapFormat)0xf07) ||
        ((format&0x500)==0x500) || ((format&0xa00)==0xa00)) { [self release];return nil; }
    NSInteger minimum=b*(p?1:n);
    if (!pixelBits) pixelBits=minimum;
    if (pixelBits<minimum || pixelBits>LONG_MAX/w || pixelBits%b) { [self release];return nil; }
    size_t minimumRow=((size_t)w*pixelBits+7)/8;
    if (!row) row=minimumRow;
    if (row<=0 || (size_t)row<minimumRow || row>LONG_MAX/h) { [self release];return nil; }
    _pixelWidth=w;_pixelHeight=h;_logical=NSMakeSize(w,h);_bits=b;_row=row;_pixelBits=pixelBits;
    _samples=n;_format=format;_planar=p;_alpha=a;_owns=!(planes && planes[0]);
    if (_gray) {
        _colorSpace=[([space isEqual:NSCalibratedWhiteColorSpace] ? NSColorSpace.genericGrayColorSpace :
                     NSColorSpace.deviceGrayColorSpace) retain];
    } else {
        _colorSpace=[([space isEqual:NSCalibratedRGBColorSpace] ? NSColorSpace.genericRGBColorSpace :
                     NSColorSpace.deviceRGBColorSpace) retain];
    }
    for (NSInteger i=0;i<self.numberOfPlanes;++i) {
        _planes[i]=_owns ? (unsigned char *)calloc(h,row) : planes[i];
        if (!_planes[i]) { [self release];return nil; }
    }
    return self;
}
- (NSInteger)numberOfPlanes { return _planar ? _samples : 1; }
- (id)copyWithZone:(NSZone *)zone {
    NSBitmapImageRep *copy;
    if (_sourceImage && !_planes[0]) {
        copy=[[[self class] allocWithZone:zone] initWithCGImage:_sourceImage];
    } else {
        if (!self.bitmapData) return nil;
        copy=[[[self class] allocWithZone:zone] initWithBitmapDataPlanes:NULL
            pixelsWide:_pixelWidth pixelsHigh:_pixelHeight bitsPerSample:_bits samplesPerPixel:_samples
            hasAlpha:_alpha isPlanar:_planar colorSpaceName:(_gray ? NSDeviceWhiteColorSpace : NSDeviceRGBColorSpace)
            bitmapFormat:_format bytesPerRow:_row bitsPerPixel:_pixelBits];
        if (copy) {
            for (NSInteger i=0;i<self.numberOfPlanes;++i)
                memcpy(copy->_planes[i],_planes[i],self.bytesPerPlane);
        }
    }
    if (copy) {
        copy->_logical=_logical;
        [copy->_colorSpace release];
        copy->_colorSpace=[_colorSpace retain];
        [copy->_properties release];
        copy->_properties=[_properties mutableCopy];
        if (_animation) {
            copy->_animation = (CGImageSourceRef)CFRetain(_animation);
            copy->_currentFrame = _currentFrame;
        }
    }
    return copy;
}
- (NSInteger)bytesPerRow { return _row; }
- (NSInteger)bytesPerPlane { return _row*_pixelHeight; }
- (NSInteger)bitsPerPixel { return _pixelBits; }
- (NSInteger)samplesPerPixel { return _samples; }
- (NSInteger)bitsPerSample { return _bits; }
- (BOOL)isPlanar { return _planar; }
- (BOOL)hasAlpha { return _alpha; }
- (NSBitmapFormat)bitmapFormat { return _format; }
- (NSSize)size { return _logical; }
- (void)setSize:(NSSize)size { _logical=size; }
- (NSColorSpace *)colorSpace { return _colorSpace ?: NSColorSpace.sRGBColorSpace; }
- (id)valueForProperty:(NSString *)property {
    if ([property isEqual:NSImageColorSyncProfileData]) return self.colorSpace.ICCProfileData;
    if (_animation) {
        if ([property isEqual:NSImageFrameCount]) return @(CGImageSourceGetCount(_animation));
        if ([property isEqual:NSImageCurrentFrame]) return @(_currentFrame);
        if ([property isEqual:NSImageCurrentFrameDuration] || [property isEqual:NSImageLoopCount]) {
            BOOL duration = [property isEqual:NSImageCurrentFrameDuration];
            NSDictionary *properties = (NSDictionary *)(duration ?
                CGImageSourceCopyPropertiesAtIndex(_animation, _currentFrame, NULL) :
                CGImageSourceCopyProperties(_animation, NULL));
            NSDictionary *gif = properties[(id)kCGImagePropertyGIFDictionary];
            id value = gif[(id)(duration ? kCGImagePropertyGIFDelayTime : kCGImagePropertyGIFLoopCount)];
            [value retain];
            [properties release];
            return [value autorelease];
        }
    }
    return [_properties objectForKey:property];
}
- (void)setProperty:(NSString *)property withValue:(id)value {
    if (![property isKindOfClass:NSString.class]) return;
    if (_animation && [property isEqual:NSImageCurrentFrame]) {
        if (![value isKindOfClass:NSNumber.class]) return;
        NSUInteger index = [value unsignedIntegerValue];
        if (index == _currentFrame || index >= CGImageSourceGetCount(_animation)) return;
        CGImageRef image = CGImageSourceCreateImageAtIndex(_animation, index, NULL);
        if (!image) return;
        if (_owns) for (NSInteger plane = 0; plane < self.numberOfPlanes; ++plane) free(_planes[plane]);
        memset(_planes, 0, sizeof(_planes));
        _owns = NO;
        CGImageRelease(_sourceImage);
        _sourceImage = image;
        _currentFrame = index;
        return;
    }
    if ([property isEqual:NSImageColorSyncProfileData]) {
        NSColorSpace *space=value ? [[NSColorSpace alloc] initWithICCProfileData:value] : nil;
        if (value && (!space || space.numberOfColorComponents!=(_gray?1:3))) { [space release];return; }
        if (_sourceImage && !self.bitmapData) { [space release];return; }
        [_colorSpace release];
        _colorSpace=space ?: [(_gray ? NSColorSpace.deviceGrayColorSpace : NSColorSpace.deviceRGBColorSpace) retain];
        return;
    }
    if (value) {
        if (!_properties) _properties=[NSMutableDictionary new];
        [_properties setObject:value forKey:property];
    } else [_properties removeObjectForKey:property];
}
- (unsigned char *)bitmapData {
    if (_sourceImage && !_planes[0]) {
        size_t length=0;
        unsigned char *rgba=mine_cgimage_copy_rgba8_in_space(_sourceImage,self.colorSpace.CGColorSpace,&length);
        if (!rgba) return NULL;
        if (_gray) {
            for (size_t i=0;i<length/4;++i) {
                unsigned char luma=rgba[4*i],alpha=rgba[4*i+3];
                rgba[2*i]=luma;rgba[2*i+1]=alpha;
            }
        }
        _planes[0]=rgba;_owns=YES;
        CGImageRelease(_sourceImage);_sourceImage=NULL;
        return _planes[0];
    }
    if (_planes[0] || !_representation) return _planes[0];
    NSGraphicsContext *ctx=[_representation mineBitmapAtWidth:(int)_pixelWidth height:(int)_pixelHeight];
    MineCanvas canvas=ctx.mineCanvas;
    if (!canvas.pixels || canvas.width!=(size_t)_pixelWidth || canvas.height!=(size_t)_pixelHeight) return NULL;
    _planes[0]=(unsigned char *)malloc(self.bytesPerPlane);
    if (!_planes[0]) return NULL;
    _owns=YES;
    for (size_t i=0;i<(size_t)_pixelWidth*_pixelHeight;++i) {
        uint32_t value=canvas.pixels[i];unsigned char *at=_planes[0]+4*i;
        at[0]=value>>16;at[1]=value>>8;at[2]=value;at[3]=value>>24;
    }
    return _planes[0];
}
- (void)getBitmapDataPlanes:(unsigned char **)out {
    if (!out) return;
    (void)self.bitmapData;
    for (NSInteger p=0;p<self.numberOfPlanes;++p) out[p]=_planes[p];
}
- (BOOL)mineHasVisiblePixelsFromColumn:(NSInteger)left toColumn:(NSInteger)right
                              fromRow:(NSInteger)top toRow:(NSInteger)bottom {
    if (!self.bitmapData) return NO;
    if (!_alpha) return YES;
    NSInteger alpha = (_format & NSBitmapFormatAlphaFirst) ? 0 : _samples - 1;
    const unsigned char *plane = _planes[_planar ? alpha : 0];
    BOOL reverseWord = !_planar && _bits == 8 && _pixelBits == 32 &&
                       (_format & NSBitmapFormatThirtyTwoBitLittleEndian);
    NSInteger alphaOffset = _planar ? 0 : (reverseWord ? 3 - alpha : alpha) * _bits;
    for (NSInteger y = top; y < bottom; ++y) {
        const unsigned char *row = plane + y * _row;
        for (NSInteger x = left; x < right; ++x) {
            if (sample8(row, x * _pixelBits + alphaOffset, _bits, _format))
                return YES;
        }
    }
    return NO;
}
- (CGImageRef)CGImage {
    if (_sourceImage && !_planes[0]) return (CGImageRef)[(id)CGImageRetain(_sourceImage) autorelease];
    if (!self.bitmapData) return NULL;
    const NSInteger colors=_gray?1:3;
    const NSUInteger channels=(NSUInteger)colors+1;
    const bool reverseWord=!_planar && _bits==8 && _pixelBits==32 && (_format&NSBitmapFormatThirtyTwoBitLittleEndian);
    size_t len=(size_t)_pixelWidth*_pixelHeight*channels;
    unsigned char *rgba=(unsigned char *)malloc(len);
    if (!rgba) return NULL;
    for (NSInteger y=0;y<_pixelHeight;++y) for (NSInteger x=0;x<_pixelWidth;++x) {
        unsigned char components[4]={0,0,0,255};
        for (NSInteger i=0;i<_samples;++i) {
            NSInteger index=reverseWord ? 3-i : i;
            const unsigned char *row=_planes[_planar?i:0]+y*_row;
            components[i]=sample8(row,x*_pixelBits+(_planar?0:index*_bits),_bits,_format);
        }
        const NSInteger first=_alpha && (_format&NSBitmapFormatAlphaFirst) ? 1 : 0;
        const unsigned char alpha=_alpha ? components[first?0:colors] : 255;
        unsigned char *out=rgba+((size_t)y*_pixelWidth+x)*channels;
        for (NSInteger c=0;c<colors;++c) out[c]=components[first+c];
        out[colors]=alpha;
    }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,rgba,len,bitmapProviderRelease);
    if (!provider) { free(rgba);return NULL; }
    CGImageAlphaInfo alphaInfo=(_alpha && !(_format&NSBitmapFormatAlphaNonpremultiplied)) ? kCGImageAlphaPremultipliedLast : kCGImageAlphaLast;
    CGImageRef image=CGImageCreate(_pixelWidth,_pixelHeight,8,8*channels,_pixelWidth*channels,
                                   self.colorSpace.CGColorSpace,alphaInfo,provider,NULL,false,kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    return (CGImageRef)[(id)image autorelease];
}
- (NSImage *)mineImage {
    if (!_planes[0] && _representation) return _representation;
    return [[[NSImage alloc]initWithCGImage:self.CGImage size:_logical]autorelease];
}
- (NSData *)representationUsingType:(NSBitmapImageFileType)type properties:(NSDictionary *)properties {
    CGImageRef image=self.CGImage;
    NSData *icc=properties[NSImageColorSyncProfileData];
    if (icc) {
        CGColorSpaceRef space=CGColorSpaceCreateWithICCData((CFDataRef)icc);
        CGImageRef copy=CGColorSpaceGetNumberOfComponents(space)==CGColorSpaceGetNumberOfComponents(CGImageGetColorSpace(image))
            ? CGImageCreateCopyWithColorSpace(image,space) : NULL;
        CGColorSpaceRelease(space);
        if (!copy) return nil;
        image=(CGImageRef)[(id)copy autorelease];
    }
    if (type==NSBitmapImageFileTypeTIFF) return tiffRepresentation(image);
    NSString *uti=type==NSBitmapImageFileTypePNG ? @"public.png" : type==NSBitmapImageFileTypeJPEG ? @"public.jpeg" : nil;
    if (!uti || !image) return nil;
    NSMutableData *data=[NSMutableData data];
    CGImageDestinationRef dest=CGImageDestinationCreateWithData((CFMutableDataRef)data,(CFStringRef)uti,1,NULL);
    if (!dest) return nil;
    NSNumber *quality=properties[NSImageCompressionFactor];
    NSDictionary *options=type==NSBitmapImageFileTypeJPEG && quality ? @{(NSString *)kCGImageDestinationLossyCompressionQuality:quality} : nil;
    CGImageDestinationAddImage(dest,image,(CFDictionaryRef)options);
    BOOL ok=CGImageDestinationFinalize(dest);CFRelease(dest);
    return ok ? data : nil;
}
- (NSData *)TIFFRepresentation { return [self representationUsingType:NSBitmapImageFileTypeTIFF properties:nil]; }
- (void)dealloc {
    if (_owns) for (NSInteger i=0;i<self.numberOfPlanes;++i) free(_planes[i]);
    CGImageRelease(_sourceImage);
    if (_animation) CFRelease(_animation);
    [_colorSpace release];
    [_properties release];
    [super dealloc];
}
@end
