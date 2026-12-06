/* SPDX-License-Identifier: MIT -- CoreImage constants & kernel/sampler/accumulator compat classes. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>

NSString *const kCIApplyOptionDefinition = @"definition";
NSString *const kCIApplyOptionExtent = @"extent";
NSString *const kCIApplyOptionUserInfo = @"user_info";
NSString *const kCIAttributeFilterCategories = @"CIAttributeFilterCategories";
NSString *const kCIAttributeFilterDisplayName = @"CIAttributeFilterDisplayName";
NSString *const kCIAttributeIdentity = @"CIAttributeIdentity";
NSString *const kCIAttributeMax = @"CIAttributeMax";
NSString *const kCIAttributeMin = @"CIAttributeMin";
NSString *const kCIAttributeTypeAngle = @"CIAttributeTypeAngle";
NSString *const kCIAttributeTypeBoolean = @"CIAttributeTypeBoolean";
NSString *const kCIAttributeTypeCount = @"CIAttributeTypeCount";
NSString *const kCIAttributeTypeDistance = @"CIAttributeTypeDistance";
NSString *const kCIAttributeTypeGradient = @"CIAttributeTypeGradient";
NSString *const kCIAttributeTypeInteger = @"CIAttributeTypeInteger";
NSString *const kCIAttributeTypeOpaqueColor = @"CIAttributeTypeOpaqueColor";
NSString *const kCIAttributeTypeScalar = @"CIAttributeTypeScalar";
NSString *const kCIAttributeTypeTime = @"CIAttributeTypeTime";
NSString *const kCICategoryInterlaced = @"CICategoryInterlaced";
NSString *const kCICategoryNonSquarePixels = @"CICategoryNonSquarePixels";
NSString *const kCICategoryStillImage = @"CICategoryStillImage";
NSString *const kCICategoryVideo = @"CICategoryVideo";
NSString *const kCIContextAllowLowPower = @"allow_low_power";
NSString *const kCISamplerFilterLinear = @"linear";
NSString *const kCISamplerFilterMode = @"filter_mode";
NSString *const kCISamplerFilterNearest = @"nearest";
NSString *const kCISamplerWrapBlack = @"black";
NSString *const kCISamplerWrapClamp = @"clamp";
NSString *const kCISamplerWrapMode = @"wrap_mode";

@interface CIFilterShape : NSObject <NSCopying> {
    CGRect _extent;
}
+ (instancetype)shapeWithRect:(CGRect)r;
- (instancetype)initWithRect:(CGRect)r;
- (CGRect)extent;
- (CIFilterShape *)transformBy:(CGAffineTransform)m interior:(BOOL)flag;
- (CIFilterShape *)insetByX:(int)dx Y:(int)dy;
- (CIFilterShape *)unionWith:(CIFilterShape *)s2;
- (CIFilterShape *)unionWithRect:(CGRect)r;
- (CIFilterShape *)intersectWith:(CIFilterShape *)s2;
- (CIFilterShape *)intersectWithRect:(CGRect)r;
@end
@implementation CIFilterShape
+ (instancetype)shapeWithRect:(CGRect)r { return [[[self alloc] initWithRect:r] autorelease]; }
- (instancetype)initWithRect:(CGRect)r { if ((self = [super init])) _extent = r; return self; }
- (CGRect)extent { return _extent; }
- (CIFilterShape *)transformBy:(CGAffineTransform)m interior:(BOOL)flag { (void)flag; return [CIFilterShape shapeWithRect:CGRectApplyAffineTransform(_extent, m)]; }
- (CIFilterShape *)insetByX:(int)dx Y:(int)dy { return [CIFilterShape shapeWithRect:CGRectInset(_extent, dx, dy)]; }
- (CIFilterShape *)unionWith:(CIFilterShape *)s2 { return [CIFilterShape shapeWithRect:s2 ? CGRectUnion(_extent, s2.extent) : _extent]; }
- (CIFilterShape *)unionWithRect:(CGRect)r { return [CIFilterShape shapeWithRect:CGRectUnion(_extent, r)]; }
- (CIFilterShape *)intersectWith:(CIFilterShape *)s2 { return [CIFilterShape shapeWithRect:s2 ? CGRectIntersection(_extent, s2.extent) : CGRectZero]; }
- (CIFilterShape *)intersectWithRect:(CGRect)r { return [CIFilterShape shapeWithRect:CGRectIntersection(_extent, r)]; }
- (id)copyWithZone:(NSZone *)zone { return [[[self class] allocWithZone:zone] initWithRect:_extent]; }
@end

@interface CISampler : NSObject <NSCopying> {
    CIImage *_image;
    CIFilterShape *_definition;
}
+ (instancetype)samplerWithImage:(CIImage *)im;
+ (instancetype)samplerWithImage:(CIImage *)im options:(NSDictionary *)dict;
- (instancetype)initWithImage:(CIImage *)im options:(NSDictionary *)dict;
- (CIFilterShape *)definition;
- (CGRect)extent;
@end
@implementation CISampler
+ (instancetype)samplerWithImage:(CIImage *)im { return [self samplerWithImage:im options:nil]; }
+ (instancetype)samplerWithImage:(CIImage *)im options:(NSDictionary *)dict { return [[[self alloc] initWithImage:im options:dict] autorelease]; }
- (instancetype)initWithImage:(CIImage *)im options:(NSDictionary *)dict {
    (void)dict;
    if ((self = [super init])) {
        _image = [im retain];
        _definition = [[CIFilterShape alloc] initWithRect:im ? im.extent : CGRectZero];
    }
    return self;
}
- (CIFilterShape *)definition { return _definition; }
- (CGRect)extent { return _definition ? _definition.extent : CGRectZero; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_image release]; [_definition release]; [super dealloc]; }
@end

@interface CIKernel : NSObject {
    NSString *_name;
}
+ (NSArray *)kernelsWithString:(NSString *)string;
+ (instancetype)kernelWithString:(NSString *)string;
+ (instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data error:(NSError **)error;
- (NSString *)name;
- (CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CGRect (^)(int, CGRect))callback arguments:(NSArray *)args;
@end
@implementation CIKernel
+ (NSArray *)kernelsWithString:(NSString *)string { (void)string; return @[[[[self alloc] init] autorelease]]; }
+ (instancetype)kernelWithString:(NSString *)string { (void)string; return [[[self alloc] init] autorelease]; }
+ (instancetype)kernelWithFunctionName:(NSString *)name fromMetalLibraryData:(NSData *)data error:(NSError **)error {
    (void)data; (void)error;
    CIKernel *k = [[[self alloc] init] autorelease];
    k->_name = [name copy];
    return k;
}
- (NSString *)name { return _name ?: @"kernel"; }
- (CIImage *)applyWithExtent:(CGRect)extent roiCallback:(CGRect (^)(int, CGRect))callback arguments:(NSArray *)args {
    (void)extent; (void)callback;
    for (id a in args) if ([a isKindOfClass:[CIImage class]]) return a;
    return [CIImage emptyImage];
}
- (void)dealloc { [_name release]; [super dealloc]; }
@end

@interface CIBlendKernel : CIKernel
+ (CIBlendKernel *)sourceOver;
+ (CIBlendKernel *)multiply;
- (CIImage *)applyWithForeground:(CIImage *)foreground background:(CIImage *)background;
@end
@implementation CIBlendKernel
+ (CIBlendKernel *)sourceOver { return [[[self alloc] init] autorelease]; }
+ (CIBlendKernel *)multiply { return [[[self alloc] init] autorelease]; }
- (CIImage *)applyWithForeground:(CIImage *)fg background:(CIImage *)bg { return fg ?: bg; }
@end

@interface CIImageAccumulator : NSObject {
    CGRect _extent;
    int _format;
    CIImage *_image;
}
+ (instancetype)imageAccumulatorWithExtent:(CGRect)extent format:(int)format;
+ (instancetype)imageAccumulatorWithExtent:(CGRect)extent format:(int)format colorSpace:(CGColorSpaceRef)cs;
- (instancetype)initWithExtent:(CGRect)extent format:(int)format colorSpace:(CGColorSpaceRef)cs;
- (CGRect)extent;
- (int)format;
- (CIImage *)image;
- (void)setImage:(CIImage *)image;
- (void)setImage:(CIImage *)image dirtyRect:(CGRect)dirtyRect;
- (void)clear;
@end
@implementation CIImageAccumulator
+ (instancetype)imageAccumulatorWithExtent:(CGRect)extent format:(int)format { return [self imageAccumulatorWithExtent:extent format:format colorSpace:NULL]; }
+ (instancetype)imageAccumulatorWithExtent:(CGRect)extent format:(int)format colorSpace:(CGColorSpaceRef)cs {
    return [[[self alloc] initWithExtent:extent format:format colorSpace:cs] autorelease];
}
- (instancetype)initWithExtent:(CGRect)extent format:(int)format colorSpace:(CGColorSpaceRef)cs {
    (void)cs;
    if ((self = [super init])) { _extent = extent; _format = format; }
    return self;
}
- (CGRect)extent { return _extent; }
- (int)format { return _format; }
- (CIImage *)image { return _image ?: [CIImage emptyImage]; }
- (void)setImage:(CIImage *)image { [_image release]; _image = [image retain]; }
- (void)setImage:(CIImage *)image dirtyRect:(CGRect)r { (void)r; [self setImage:image]; }
- (void)clear { [_image release]; _image = nil; }
- (void)dealloc { [_image release]; [super dealloc]; }
@end

@interface CIImageProcessorKernel : NSObject
+ (BOOL)processWithInputs:(NSArray *)inputs arguments:(NSDictionary *)arguments output:(id)output error:(NSError **)error;
+ (CIImage *)applyWithExtent:(CGRect)extent inputs:(NSArray *)inputs arguments:(NSDictionary *)args error:(NSError **)error;
@end
@implementation CIImageProcessorKernel
+ (BOOL)processWithInputs:(NSArray *)i arguments:(NSDictionary *)a output:(id)o error:(NSError **)e { (void)i; (void)a; (void)o; (void)e; return YES; }
+ (CIImage *)applyWithExtent:(CGRect)extent inputs:(NSArray *)inputs arguments:(NSDictionary *)args error:(NSError **)error {
    (void)extent; (void)args; (void)error;
    return [inputs firstObject] ?: [CIImage emptyImage];
}
@end

@interface CIRenderDestination : NSObject {
    NSUInteger _width, _height;
    CGColorSpaceRef _colorSpace;
    BOOL _flipped;
}
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h pixelFormat:(int)pf commandBuffer:(id)cb mtlTextureProvider:(id (^)(void))provider;
- (instancetype)initWithBitmapData:(void *)data width:(NSUInteger)w height:(NSUInteger)h bytesPerRow:(NSUInteger)bpr format:(int)fmt;
@property (readonly) NSUInteger width;
@property (readonly) NSUInteger height;
@property (getter=isFlipped) BOOL flipped;
@end
@implementation CIRenderDestination
@synthesize width = _width, height = _height, flipped = _flipped;
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h pixelFormat:(int)pf commandBuffer:(id)cb mtlTextureProvider:(id (^)(void))provider {
    (void)pf; (void)cb; (void)provider;
    if ((self = [super init])) { _width = w; _height = h; }
    return self;
}
- (instancetype)initWithBitmapData:(void *)data width:(NSUInteger)w height:(NSUInteger)h bytesPerRow:(NSUInteger)bpr format:(int)fmt {
    (void)data; (void)bpr; (void)fmt;
    if ((self = [super init])) { _width = w; _height = h; }
    return self;
}
@end
