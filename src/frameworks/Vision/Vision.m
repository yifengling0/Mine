/* SPDX-License-Identifier: MIT */
#import <Vision/Vision.h>
#import <Foundation/NSLock.h>
#import <Foundation/NSUUID.h>
#import "../CoreGraphics/MineImageInternal.h"
#import "../CoreImage/MineQRCode.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

NSErrorDomain const VNErrorDomain = @"com.apple.Vision";
VNAnimalIdentifier const VNAnimalIdentifierCat = @"Cat";
VNAnimalIdentifier const VNAnimalIdentifierDog = @"Dog";
VNBarcodeSymbology const VNBarcodeSymbologyAztec = @"VNBarcodeSymbologyAztec";
VNBarcodeSymbology const VNBarcodeSymbologyCode128 = @"VNBarcodeSymbologyCode128";
VNBarcodeSymbology const VNBarcodeSymbologyCode39 = @"VNBarcodeSymbologyCode39";
VNBarcodeSymbology const VNBarcodeSymbologyCode39Checksum = @"VNBarcodeSymbologyCode39Checksum";
VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCII = @"VNBarcodeSymbologyCode39FullASCII";
VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCIIChecksum = @"VNBarcodeSymbologyCode39FullASCIIChecksum";
VNBarcodeSymbology const VNBarcodeSymbologyCode93 = @"VNBarcodeSymbologyCode93";
VNBarcodeSymbology const VNBarcodeSymbologyCode93i = @"VNBarcodeSymbologyCode93i";
VNBarcodeSymbology const VNBarcodeSymbologyDataMatrix = @"VNBarcodeSymbologyDataMatrix";
VNBarcodeSymbology const VNBarcodeSymbologyEAN13 = @"VNBarcodeSymbologyEAN13";
VNBarcodeSymbology const VNBarcodeSymbologyEAN8 = @"VNBarcodeSymbologyEAN8";
VNBarcodeSymbology const VNBarcodeSymbologyI2of5 = @"VNBarcodeSymbologyI2of5";
VNBarcodeSymbology const VNBarcodeSymbologyI2of5Checksum = @"VNBarcodeSymbologyI2of5Checksum";
VNBarcodeSymbology const VNBarcodeSymbologyITF14 = @"VNBarcodeSymbologyITF14";
VNBarcodeSymbology const VNBarcodeSymbologyPDF417 = @"VNBarcodeSymbologyPDF417";
VNBarcodeSymbology const VNBarcodeSymbologyQR = @"VNBarcodeSymbologyQR";
VNBarcodeSymbology const VNBarcodeSymbologyUPCE = @"VNBarcodeSymbologyUPCE";

static NSError *visionError(VNErrorCode code, NSString *message, NSError *underlying) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if (underlying) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:VNErrorDomain code:code userInfo:info];
}

static BOOL fail(NSError **error, VNErrorCode code, NSString *message) {
    if (error) *error = visionError(code, message, nil);
    return NO;
}

@interface VNObservation (MinePrivate)
- (instancetype)mineInitWithRevision:(NSUInteger)revision confidence:(VNConfidence)confidence;
@end

@implementation VNObservation {
    NSUUID *_uuid;
    VNConfidence _confidence;
    NSUInteger _requestRevision;
}
- (instancetype)init { return [self mineInitWithRevision:0 confidence:1]; }
- (instancetype)mineInitWithRevision:(NSUInteger)revision confidence:(VNConfidence)confidence {
    if ((self = [super init])) {
        _uuid = [[NSUUID UUID] retain];
        _confidence = confidence;
        _requestRevision = revision;
    }
    return self;
}
- (NSUUID *)uuid { return _uuid; }
- (VNConfidence)confidence { return _confidence; }
- (NSUInteger)requestRevision { return _requestRevision; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_uuid release]; [super dealloc]; }
@end

@implementation VNDetectedObjectObservation {
    CGRect _boundingBox;
}
+ (instancetype)mineObservationWithRevision:(NSUInteger)revision box:(CGRect)box confidence:(VNConfidence)confidence {
    VNDetectedObjectObservation *result = [[[self alloc] mineInitWithRevision:revision confidence:confidence] autorelease];
    result->_boundingBox = box;
    return result;
}
+ (instancetype)observationWithBoundingBox:(CGRect)box {
    return [self mineObservationWithRevision:0 box:box confidence:1];
}
+ (instancetype)observationWithRequestRevision:(NSUInteger)revision boundingBox:(CGRect)box {
    return [self mineObservationWithRevision:revision box:box confidence:1];
}
+ (instancetype)observationWithBoundingBox:(CGRect)box confidence:(VNConfidence)confidence {
    return [self mineObservationWithRevision:0 box:box confidence:confidence];
}
- (CGRect)boundingBox { return _boundingBox; }
@end

@implementation VNRectangleObservation
+ (instancetype)mineObservationWithRevision:(NSUInteger)revision corners:(const CGPoint *)corners
    confidence:(VNConfidence)confidence {
    double minX=INFINITY,minY=INFINITY,maxX=-INFINITY,maxY=-INFINITY;
    for(unsigned i=0;i<4;i++) {
        if(!isfinite(corners[i].x)||!isfinite(corners[i].y))return nil;
        minX=fmin(minX,corners[i].x);minY=fmin(minY,corners[i].y);
        maxX=fmax(maxX,corners[i].x);maxY=fmax(maxY,corners[i].y);
    }
    VNRectangleObservation *result=[self mineObservationWithRevision:revision
        box:CGRectMake(minX,minY,maxX-minX,maxY-minY) confidence:confidence];
    if(!result)return nil;
    result->_topLeft=corners[0];result->_topRight=corners[1];
    result->_bottomRight=corners[2];result->_bottomLeft=corners[3];
    return result;
}
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision
    topLeft:(CGPoint)topLeft topRight:(CGPoint)topRight bottomRight:(CGPoint)bottomRight bottomLeft:(CGPoint)bottomLeft {
    return [self mineObservationWithRevision:revision
        corners:(CGPoint[]){topLeft,topRight,bottomRight,bottomLeft} confidence:1];
}
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision
    topLeft:(CGPoint)topLeft bottomLeft:(CGPoint)bottomLeft bottomRight:(CGPoint)bottomRight topRight:(CGPoint)topRight {
    return [self rectangleObservationWithRequestRevision:revision topLeft:topLeft topRight:topRight
        bottomRight:bottomRight bottomLeft:bottomLeft];
}
@end

@interface VNBarcodeObservation (MinePrivate)
+ (instancetype)mineQRObservation:(CIQRCodeFeature *)feature revision:(NSUInteger)revision
                       imageSize:(CGSize)imageSize;
@end

@implementation VNBarcodeObservation
+ (instancetype)mineQRObservation:(CIQRCodeFeature *)feature revision:(NSUInteger)revision
                       imageSize:(CGSize)imageSize {
    CGPoint corners[] = {feature.topLeft, feature.topRight, feature.bottomRight, feature.bottomLeft};
    for (unsigned i = 0; i < 4; ++i) {
        corners[i].x /= imageSize.width;
        corners[i].y /= imageSize.height;
    }
    VNBarcodeObservation *result = [self mineObservationWithRevision:revision corners:corners confidence:1];
    if (result) {
        result->_payloadStringValue = [feature.messageString copy];
        result->_payloadData = [feature.minePayloadData copy];
    }
    return result;
}
- (VNBarcodeSymbology)symbology { return VNBarcodeSymbologyQR; }
- (void)dealloc { [_payloadStringValue release]; [_payloadData release]; [super dealloc]; }
@end

@interface VNClassificationObservation (MinePrivate)
- (instancetype)mineInitWithIdentifier:(NSString *)identifier confidence:(VNConfidence)confidence revision:(NSUInteger)revision;
@end
@implementation VNClassificationObservation {
    NSString *_identifier;
}
- (instancetype)mineInitWithIdentifier:(NSString *)identifier confidence:(VNConfidence)confidence revision:(NSUInteger)revision {
    if ((self = [super mineInitWithRevision:revision confidence:confidence])) _identifier = [identifier copy];
    return self;
}
- (NSString *)identifier { return _identifier; }
- (void)dealloc { [_identifier release]; [super dealloc]; }
@end

@interface VNRecognizedObjectObservation (MinePrivate)
+ (instancetype)mineObservationWithRevision:(NSUInteger)revision box:(CGRect)box label:(VNClassificationObservation *)label;
@end
@implementation VNRecognizedObjectObservation {
    NSArray<VNClassificationObservation *> *_labels;
}
+ (instancetype)mineObservationWithRevision:(NSUInteger)revision box:(CGRect)box label:(VNClassificationObservation *)label {
    VNRecognizedObjectObservation *observation = [self mineObservationWithRevision:revision box:box confidence:label.confidence];
    observation->_labels = [@[label] copy];
    return observation;
}
- (NSArray<VNClassificationObservation *> *)labels { return _labels ?: @[]; }
- (void)dealloc { [_labels release]; [super dealloc]; }
@end

@interface VNCoreMLFeatureValueObservation (MinePrivate)
- (instancetype)mineInitWithFeature:(MLFeatureValue *)feature name:(NSString *)name revision:(NSUInteger)revision;
@end
@implementation VNCoreMLFeatureValueObservation {
    NSString *_featureName;
    MLFeatureValue *_featureValue;
}
- (instancetype)mineInitWithFeature:(MLFeatureValue *)feature name:(NSString *)name revision:(NSUInteger)revision {
    if ((self = [super mineInitWithRevision:revision confidence:1])) {
        _featureName = [name copy];
        _featureValue = [feature retain];
    }
    return self;
}
- (NSString *)featureName { return _featureName; }
- (MLFeatureValue *)featureValue { return _featureValue; }
- (void)dealloc { [_featureName release]; [_featureValue release]; [super dealloc]; }
@end

@interface VNPixelBufferObservation (MinePrivate)
- (instancetype)mineInitWithBuffer:(CVPixelBufferRef)buffer name:(NSString *)name revision:(NSUInteger)revision;
@end
@implementation VNPixelBufferObservation {
    NSString *_featureName;
    CVPixelBufferRef _pixelBuffer;
}
- (instancetype)mineInitWithBuffer:(CVPixelBufferRef)buffer name:(NSString *)name revision:(NSUInteger)revision {
    if ((self = [super mineInitWithRevision:revision confidence:1])) {
        _featureName = [name copy];
        _pixelBuffer = CVPixelBufferRetain(buffer);
    }
    return self;
}
- (NSString *)featureName { return _featureName; }
- (CVPixelBufferRef)pixelBuffer { return _pixelBuffer; }
- (void)dealloc { if (_pixelBuffer) CVPixelBufferRelease(_pixelBuffer); [_featureName release]; [super dealloc]; }
@end

@interface VNRequest (MinePrivate)
- (BOOL)minePerform:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error;
- (BOOL)mineCancelled;
@end

@implementation VNRequest {
    NSLock *_stateLock;
    VNRequestCompletionHandler _completionHandler;
    NSArray *_results;
    BOOL _running, _cancelled;
}
+ (NSUInteger)currentRevision { return 0; }
+ (NSUInteger)defaultRevision { return [self currentRevision]; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSet]; }
- (instancetype)init { return [self initWithCompletionHandler:nil]; }
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)completion {
    if ((self = [super init])) {
        _stateLock = [NSLock new];
        _completionHandler = [completion copy];
        _revision = [[self class] defaultRevision];
    }
    return self;
}
- (VNRequestCompletionHandler)completionHandler { return _completionHandler; }
- (NSArray *)results {
    [_stateLock lock];
    NSArray *result = [[_results retain] autorelease];
    [_stateLock unlock];
    return result;
}
- (void)cancel { [_stateLock lock]; _cancelled = YES; [_stateLock unlock]; }
- (BOOL)mineCancelled {
    [_stateLock lock];
    BOOL cancelled = _cancelled;
    [_stateLock unlock];
    return cancelled;
}
- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    (void)buffer;
    (void)orientation;
    fail(error, VNErrorCodeNotImplemented, @"No executable implementation for this Vision request");
    return nil;
}
- (BOOL)minePerform:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    [_stateLock lock];
    if (_running) {
        [_stateLock unlock];
        return fail(error, VNErrorCodeInvalidOperation, @"This Vision request is already running");
    }
    _running = YES;
    NSArray *previousResults = _results;
    _results = nil;
    BOOL cancelled = _cancelled;
    [_stateLock unlock];
    [previousResults release];

    NSError *failure = nil;
    BOOL succeeded = NO;
    @try {
        NSArray *results = nil;
        if (!cancelled) {
            if (![[[self class] supportedRevisions] containsIndex:self.revision]) {
                if ([[[self class] supportedRevisions] count])
                    fail(&failure, VNErrorCodeUnsupportedRevision, @"The request revision is unsupported");
                else
                    fail(&failure, VNErrorCodeNotImplemented, @"This Vision request has no implemented revisions");
            } else {
                results = [self mineEvaluate:buffer orientation:orientation error:&failure];
            }
        }
        [_stateLock lock];
        cancelled = _cancelled;
        if (!cancelled && results && !failure) {
            _results = [results retain];
            succeeded = YES;
        }
        [_stateLock unlock];
        if (cancelled) failure = visionError(VNErrorCodeRequestCancelled, @"The Vision request was cancelled", nil);
        if (!succeeded && !failure) failure = visionError(VNErrorCodeOperationFailed, @"The Vision request produced no result", nil);
        if (error) *error = failure;
        if (_completionHandler) _completionHandler(self, failure);
    } @finally {
        [_stateLock lock];
        _running = NO;
        _cancelled = NO;
        [_stateLock unlock];
    }
    return succeeded;
}
- (void)dealloc {
    [_stateLock release];
    [_completionHandler release];
    [_results release];
    [super dealloc];
}
@end

@implementation VNImageBasedRequest
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)completion {
    if ((self = [super initWithCompletionHandler:completion])) _regionOfInterest = NSMakeRect(0, 0, 1, 1);
    return self;
}
@end
@implementation VNClassifyFaceAttributesRequest
@end
@implementation VNDetectFaceRectanglesRequest
@end
@implementation VNDetectFaceLandmarksRequest
@end
@implementation VNDetectFaceCaptureQualityRequest
@end
@implementation VNDetectHumanRectanglesRequest
@end
@implementation VNGenerateAttentionBasedSaliencyImageRequest
@end
@implementation VNRecognizeTextRequest
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
    if ((self = [super initWithCompletionHandler:handler])) {
        _recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        _recognitionLanguages = [@[@"en-US"] copy];
        _customWords = [@[] copy];
        _usesLanguageCorrection = YES;
        _minimumTextHeight = 1.0f / 32.0f;
    }
    return self;
}
+ (NSArray<NSString *> *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)level
                                                                     revision:(NSUInteger)revision error:(NSError **)error {
    fail(error, VNErrorCodeNotImplemented, @"Text recognition is unavailable");
    return nil;
}
- (NSArray<NSString *> *)supportedRecognitionLanguagesAndReturnError:(NSError **)error {
    return [[self class] supportedRecognitionLanguagesForTextRecognitionLevel:self.recognitionLevel
                                                                    revision:self.revision error:error];
}
- (void)dealloc {
    [_recognitionLanguages release];
    [_customWords release];
    [super dealloc];
}
@end
@implementation VNClassifyImageRequest
@end
@implementation VNDetectContoursRequest
@end
@implementation VNDetectTextRectanglesRequest
@end
@implementation VNFaceObservation
@end
@implementation VNSaliencyImageObservation
@end

typedef struct {
    size_t width, height, channels;
    BOOL channelsLast;
} TensorImage;

static BOOL channelCount(NSInteger count) { return count == 1 || count == 3; }

static BOOL tensorImage(MLMultiArrayConstraint *constraint, TensorImage *layout) {
    if (!constraint || (constraint.dataType != MLMultiArrayDataTypeFloat32 &&
                        constraint.dataType != MLMultiArrayDataTypeDouble)) return NO;
    NSArray *shape = constraint.shape;
    NSUInteger offset = shape.count == 4 ? 1 : 0;
    if (shape.count != 3 + offset || (offset && [shape[0] integerValue] != 1)) return NO;
    NSInteger first = [shape[offset] integerValue];
    NSInteger middle = [shape[offset + 1] integerValue];
    NSInteger last = [shape[offset + 2] integerValue];
    if (first <= 0 || middle <= 0 || last <= 0 || channelCount(first) == channelCount(last)) return NO;
    *layout = channelCount(first) ? (TensorImage){last, middle, first, NO} : (TensorImage){middle, first, last, YES};
    return layout->width <= 8192 && layout->height <= 8192 &&
           layout->width * layout->height * layout->channels <= 16777216;
}

static BOOL imageInput(MLFeatureDescription *feature) {
    if (feature.type == MLFeatureTypeImage) return YES;
    TensorImage layout;
    return feature.type == MLFeatureTypeMultiArray && tensorImage(feature.multiArrayConstraint, &layout);
}

@interface VNCoreMLModel (MinePrivate)
- (instancetype)mineInitWithModel:(MLModel *)model input:(NSString *)input;
- (MLModel *)mineModel;
@end
@implementation VNCoreMLModel {
    MLModel *_mineModel;
}
+ (instancetype)modelForMLModel:(MLModel *)model error:(NSError **)error {
    if (error) *error = nil;
    if (![model isKindOfClass:MLModel.class] || !model.modelDescription) {
        fail(error, VNErrorCodeInvalidModel, @"Vision requires a loaded Core ML model");
        return nil;
    }
    NSDictionary<NSString *, MLFeatureDescription *> *inputs = model.modelDescription.inputDescriptionsByName;
    NSString *image = nil;
    NSUInteger imageCount = 0;
    for (NSString *name in inputs) {
        if (inputs[name].type == MLFeatureTypeImage) { image = name; ++imageCount; }
    }
    if (!imageCount) {
        for (NSString *name in inputs) if (imageInput(inputs[name])) { image = name; ++imageCount; }
    }
    if (!imageCount) {
        fail(error, VNErrorCodeInvalidModel, @"Model has no supported image or unambiguous RGB/gray tensor input");
        return nil;
    }
    // An explicit inputImageFeatureName can resolve a multi-image model.
    return [[[self alloc] mineInitWithModel:model input:imageCount == 1 ? image : nil] autorelease];
}
- (instancetype)mineInitWithModel:(MLModel *)model input:(NSString *)input {
    if ((self = [super init])) { _mineModel = [model retain]; _inputImageFeatureName = [input copy]; }
    return self;
}
- (MLModel *)mineModel { return _mineModel; }
- (void)dealloc {
    [_mineModel release]; [_inputImageFeatureName release]; [_featureProvider release]; [super dealloc];
}
@end

typedef struct {
    const uint8_t *bytes;
    size_t width, height, stride;
    CGImagePropertyOrientation orientation;
    BOOL luma, videoRange;
    BOOL argb;
    const uint8_t *chroma;
    size_t chromaStride;
    double redWeight, blueWeight;
} PixelImage;

typedef struct {
    double x, y, width, height;
    double scaleX, scaleY, padX, padY;
} ImageMapping;

static BOOL validROI(CGRect roi) {
    double x = roi.origin.x, y = roi.origin.y, w = roi.size.width, h = roi.size.height;
    return isfinite(x) && isfinite(y) && isfinite(w) && isfinite(h) &&
           x >= 0 && y >= 0 && w > 0 && h > 0 && x + w <= 1 && y + h <= 1;
}

static BOOL mapImage(PixelImage input, size_t width, size_t height, CGRect roi,
                     VNImageCropAndScaleOption mode, ImageMapping *mapping, NSError **error) {
    if (!validROI(roi)) return fail(error, VNErrorCodeOutOfBoundsError, @"Vision ROI must lie in normalized image coordinates");
    BOOL rotated = input.orientation >= kCGImagePropertyOrientationLeftMirrored;
    double imageWidth = rotated ? input.height : input.width;
    double imageHeight = rotated ? input.width : input.height;
    double cropWidth = roi.size.width * imageWidth;
    double cropHeight = roi.size.height * imageHeight;
    // Public ROI is lower-left in the oriented image. Pixel rows are top-down.
    *mapping = (ImageMapping){roi.origin.x * imageWidth,
                              (1 - roi.origin.y - roi.size.height) * imageHeight,
                              cropWidth, cropHeight, width / cropWidth, height / cropHeight, 0, 0};
    if (!isfinite(mapping->scaleX) || !isfinite(mapping->scaleY))
        return fail(error, VNErrorCodeOutOfBoundsError, @"Vision ROI is too small to sample");
    if (mode == VNImageCropAndScaleOptionScaleFill) return YES;
    if (mode != VNImageCropAndScaleOptionCenterCrop && mode != VNImageCropAndScaleOptionScaleFit)
        return fail(error, VNErrorCodeInvalidOption, @"Unsupported Vision crop and scale option");
    double uniform = mode == VNImageCropAndScaleOptionCenterCrop ? fmax(mapping->scaleX, mapping->scaleY)
                                                                : fmin(mapping->scaleX, mapping->scaleY);
    mapping->scaleX = mapping->scaleY = uniform;
    mapping->padX = (width - cropWidth * uniform) / 2;
    mapping->padY = (height - cropHeight * uniform) / 2;
    return YES;
}

static double unitValue(double value) { return fmax(0, fmin(1, value)); }

static inline void sourcePixelCoordinates(PixelImage input, size_t x, size_t y, size_t *column, size_t *row) {
    size_t sx = x, sy = y;
    switch (input.orientation) {
    case kCGImagePropertyOrientationUpMirrored: sx = input.width - 1 - x; break;
    case kCGImagePropertyOrientationDown: sx = input.width - 1 - x; sy = input.height - 1 - y; break;
    case kCGImagePropertyOrientationDownMirrored: sy = input.height - 1 - y; break;
    case kCGImagePropertyOrientationLeftMirrored: sx = y; sy = x; break;
    case kCGImagePropertyOrientationRight: sx = y; sy = input.height - 1 - x; break;
    case kCGImagePropertyOrientationRightMirrored: sx = input.width - 1 - y; sy = input.height - 1 - x; break;
    case kCGImagePropertyOrientationLeft: sx = input.width - 1 - y; sy = x; break;
    default: break;
    }
    *column = sx;
    *row = sy;
}

static void readPixel(PixelImage input, size_t x, size_t y, double values[4]) {
    size_t sx, sy;
    sourcePixelCoordinates(input, x, y, &sx, &sy);
    const uint8_t *pixel = input.bytes + sy * input.stride + sx * (input.luma ? 1 : 4);
    if (input.luma) {
        double gray = input.videoRange ? (pixel[0] - 16.0) / 219 : pixel[0] / 255.0;
        if (input.chroma) {
            const uint8_t *chroma = input.chroma + (sy / 2) * input.chromaStride + (sx / 2) * 2;
            double range = input.videoRange ? 224.0 : 255.0;
            double cb = (chroma[0] - 128.0) / range, cr = (chroma[1] - 128.0) / range;
            double r = gray + 2 * (1 - input.redWeight) * cr;
            double b = gray + 2 * (1 - input.blueWeight) * cb;
            double g = (gray - input.redWeight * r - input.blueWeight * b) / (1 - input.redWeight - input.blueWeight);
            values[0] = unitValue(r);
            values[1] = unitValue(g);
            values[2] = unitValue(b);
        } else {
            values[0] = values[1] = values[2] = unitValue(gray);
        }
        values[3] = 1;
    } else if (input.argb) {
        values[0] = pixel[1] / 255.0;
        values[1] = pixel[2] / 255.0;
        values[2] = pixel[3] / 255.0;
        values[3] = pixel[0] / 255.0;
    } else {
        values[0] = pixel[2] / 255.0;
        values[1] = pixel[1] / 255.0;
        values[2] = pixel[0] / 255.0;
        values[3] = pixel[3] / 255.0;
    }
}

static void samplePixel(PixelImage input, ImageMapping map, size_t x, size_t y, double values[4]) {
    double px = (x + .5 - map.padX) / map.scaleX;
    double py = (y + .5 - map.padY) / map.scaleY;
    if (px < 0 || px >= map.width || py < 0 || py >= map.height) {
        for (unsigned c = 0; c < 4; ++c) values[c] = 0;
        return;
    }
    BOOL rotated = input.orientation >= kCGImagePropertyOrientationLeftMirrored;
    size_t width = rotated ? input.height : input.width;
    size_t height = rotated ? input.width : input.height;
    // Clamp the bilinear footprint to pixel centers intersecting the ROI.
    double xMin = fmin(width - 1, fmax(0, floor(map.x)));
    double yMin = fmin(height - 1, fmax(0, floor(map.y)));
    double xMax = fmin(width - 1, fmax(xMin, ceil(map.x + map.width) - 1));
    double yMax = fmin(height - 1, fmax(yMin, ceil(map.y + map.height) - 1));
    px = fmax(xMin, fmin(xMax, map.x + px - .5));
    py = fmax(yMin, fmin(yMax, map.y + py - .5));
    size_t x0 = (size_t)px, y0 = (size_t)py;
    size_t x1 = px < xMax ? x0 + 1 : x0, y1 = py < yMax ? y0 + 1 : y0;
    double a[4], b[4], c[4], d[4];
    readPixel(input, x0, y0, a); readPixel(input, x1, y0, b);
    readPixel(input, x0, y1, c); readPixel(input, x1, y1, d);
    double fx = px - x0, fy = py - y0;
    for (unsigned k = 0; k < 4; ++k)
        values[k] = (a[k] + (b[k] - a[k]) * fx) * (1 - fy) + (c[k] + (d[k] - c[k]) * fx) * fy;
}

static BOOL getPixelImage(CVPixelBufferRef, CGImagePropertyOrientation, BOOL, PixelImage *, NSError **);
#include "Rectangles.inc"

static BOOL getPixelImage(CVPixelBufferRef buffer, CGImagePropertyOrientation orientation, BOOL color,
                          PixelImage *input, NSError **error) {
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    BOOL videoRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    BOOL luma = videoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    *input = (PixelImage){
        .bytes = luma ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer),
        .width = CVPixelBufferGetWidth(buffer), .height = CVPixelBufferGetHeight(buffer),
        .stride = luma ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer),
        .orientation = orientation, .luma = luma, .videoRange = videoRange, .argb = format == kCVPixelFormatType_32ARGB,
    };
    size_t strideFactor = luma ? 1 : 4;
    if (!input->bytes || !input->width || !input->height || input->width > SIZE_MAX / strideFactor ||
        input->stride < input->width * strideFactor || input->height > SIZE_MAX / input->stride ||
        (luma && (CVPixelBufferGetWidthOfPlane(buffer, 0) < input->width ||
                  CVPixelBufferGetHeightOfPlane(buffer, 0) < input->height))) {
        return fail(error, VNErrorCodeInvalidImage, @"The pixel buffer has an invalid plane or row stride");
    }
    if (color && luma) {
        size_t width = input->width / 2 + input->width % 2;
        size_t height = input->height / 2 + input->height % 2;
        input->chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1);
        input->chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1);
        if (!input->chroma || width > SIZE_MAX / 2 || input->chromaStride < width * 2 ||
            height > SIZE_MAX / input->chromaStride || CVPixelBufferGetWidthOfPlane(buffer, 1) < width ||
            CVPixelBufferGetHeightOfPlane(buffer, 1) < height) {
            return fail(error, VNErrorCodeInvalidImage, @"The pixel buffer has an invalid chroma plane");
        }
        CFTypeRef matrix = CVBufferGetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, NULL);
        input->redWeight = .299;
        input->blueWeight = .114;
        if (matrix && CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)) {
            input->redWeight = .2126;
            input->blueWeight = .0722;
        } else if (matrix && CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_2020)) {
            input->redWeight = .2627;
            input->blueWeight = .0593;
        } else if (matrix && CFEqual(matrix, kCVImageBufferYCbCrMatrix_SMPTE_240M_1995)) {
            input->redWeight = .212;
            input->blueWeight = .087;
        }
    }
    return YES;
}

@implementation VNDetectBarcodesRequest {
    CIDetector *_qrDetector;
}
@dynamic results;

+ (NSUInteger)currentRevision { return VNDetectBarcodesRequestRevision1; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSetWithIndex:VNDetectBarcodesRequestRevision1]; }
+ (NSArray<VNBarcodeSymbology> *)supportedSymbologies { return @[VNBarcodeSymbologyQR]; }

- (NSArray<VNBarcodeSymbology> *)supportedSymbologiesAndReturnError:(NSError **)error {
    if (self.revision != VNDetectBarcodesRequestRevision1) {
        fail(error, VNErrorCodeUnsupportedRevision, @"Unsupported barcode detection revision");
        return nil;
    }
    if (error) *error = nil;
    return [[self class] supportedSymbologies];
}

- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)completion {
    if ((self = [super initWithCompletionHandler:completion]))
        _symbologies = [[[self class] supportedSymbologies] copy];
    return self;
}

- (void)setRevision:(NSUInteger)revision {
    [super setRevision:revision];
    self.symbologies = [[self class] supportedSymbologies];
}

- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation
                    error:(NSError **)error {
    NSArray *symbologies = [[self.symbologies retain] autorelease];
    if (![symbologies isKindOfClass:NSArray.class]) {
        fail(error, VNErrorCodeInvalidOption, @"Barcode detection requires an array of symbologies");
        return nil;
    }
    for (id symbology in symbologies) {
        if (![symbology isEqual:VNBarcodeSymbologyQR]) {
            fail(error, VNErrorCodeInvalidOption, @"The requested barcode symbology is unavailable");
            return nil;
        }
    }
    if (!symbologies.count) return @[];

    CGRect roi = self.regionOfInterest;
    if (!validROI(roi)) {
        fail(error, VNErrorCodeOutOfBoundsError, @"Barcode detection requires a normalized image region");
        return nil;
    }
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    if (format != kCVPixelFormatType_32BGRA && format != kCVPixelFormatType_32ARGB &&
        format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
        format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        fail(error, VNErrorCodeInvalidFormat, @"Barcode detection requires packed RGB or NV12 pixels");
        return nil;
    }
    if (!_qrDetector)
        _qrDetector = [[CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:nil] retain];
    if (!_qrDetector) {
        fail(error, VNErrorCodeOutOfMemory, @"Could not initialize the QR decoder");
        return nil;
    }
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly)) {
        fail(error, VNErrorCodeInvalidImage, @"Could not read the barcode detection image");
        return nil;
    }

    CGSize imageSize;
    NSArray<CIQRCodeFeature *> *features;
    @try {
        PixelImage input;
        if (!getPixelImage(buffer, orientation, NO, &input, error)) return nil;
        BOOL rotated = orientation >= kCGImagePropertyOrientationLeftMirrored;
        imageSize = (CGSize){rotated ? input.height : input.width, rotated ? input.width : input.height};
        CGRect region = CGRectIntegral(CGRectMake(roi.origin.x * imageSize.width, roi.origin.y * imageSize.height,
            roi.size.width * imageSize.width, roi.size.height * imageSize.height));
        region = CGRectIntersection(region, (CGRect){{0, 0}, imageSize});
        if (CGRectIsEmpty(region) || CGRectIsNull(region)) {
            fail(error, VNErrorCodeOutOfBoundsError, @"The barcode detection region has no pixels");
            return nil;
        }
        size_t x0 = region.origin.x, y0 = imageSize.height - CGRectGetMaxY(region);
        features = [_qrDetector mineQRFeaturesInExtent:region fillGrayscale:^BOOL(uint8_t *gray, size_t width, size_t height) {
            for (size_t y = 0; y < height; ++y) {
                if ((y % 64) == 0 && [self mineCancelled]) return NO;
                uint8_t *line = gray + y * width;
                if (input.luma && orientation == kCGImagePropertyOrientationUp) {
                    memcpy(line, input.bytes + (y0 + y) * input.stride + x0, width);
                    continue;
                }
                for (size_t x = 0; x < width; ++x) {
                    size_t sourceX, sourceY;
                    sourcePixelCoordinates(input, x0 + x, y0 + y, &sourceX, &sourceY);
                    const uint8_t *pixel = input.bytes + sourceY * input.stride + sourceX * (input.luma ? 1 : 4);
                    if (input.luma) line[x] = pixel[0];
                    else if (input.argb) line[x] = (77u * pixel[1] + 150u * pixel[2] + 29u * pixel[3] + 128u) >> 8;
                    else line[x] = (29u * pixel[0] + 150u * pixel[1] + 77u * pixel[2] + 128u) >> 8;
                }
            }
            return YES;
        }];
    } @finally {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    }
    if (!features) {
        fail(error, VNErrorCodeOperationFailed, @"Could not analyze the barcode detection region");
        return nil;
    }
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:features.count];
    for (CIQRCodeFeature *feature in features) {
        VNBarcodeObservation *observation = [VNBarcodeObservation mineQRObservation:feature
            revision:self.revision imageSize:imageSize];
        if (observation) [results addObject:observation];
    }
    return [[results copy] autorelease];
}

- (void)dealloc {
    [_symbologies release];
    [_qrDetector release];
    [super dealloc];
}
@end

enum { animalInputSize = 320, maxAnimalDetections = 25 };
typedef struct {
    uint32_t category;
    float score, yMin, xMin, yMax, xMax;
} AnimalDetection;
_Static_assert(sizeof(AnimalDetection) == 24, "animal detector result layout");

static BOOL animalIOReady(int fd, short events, uint64_t deadline) {
    for (;;) {
        uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        if (now >= deadline) return NO;
        struct pollfd p = {.fd = fd, .events = events};
        int rc = poll(&p, 1, (int)((deadline - now + 999999) / 1000000));
        if (rc < 0 && errno == EINTR) continue;
        return rc > 0;
    }
}

static NSData *detectAnimals(NSData *image, NSError **error) {
    NSBundle *bundle = [NSBundle bundleForClass:VNRecognizeAnimalsRequest.class];
    NSString *worker = [bundle.resourcePath stringByAppendingPathComponent:@"animal_detector.py"];
    NSString *model = [bundle.resourcePath stringByAppendingPathComponent:@"efficientdet_lite0_detection.tflite"];
    NSString *backend = [[bundle.bundlePath stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"SoundAnalysis.framework/Resources"];
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *shared = [bundle.resourcePath stringByAppendingPathComponent:@"InferenceRuntime"];
    if (shared && [files isReadableFileAtPath:[shared stringByAppendingPathComponent:@"backend.plist"]])
        backend = shared;
    NSDictionary *config = [NSDictionary dictionaryWithContentsOfFile:[backend stringByAppendingPathComponent:@"backend.plist"]];
    NSString *python = config[@"python"];
    if (![python isKindOfClass:NSString.class] || ![files isExecutableFileAtPath:python] ||
        ![files isReadableFileAtPath:worker] || ![files isReadableFileAtPath:model]) {
        fail(error, VNErrorCodeInvalidModel, @"The open animal detection model or its inference runtime is unavailable");
        return nil;
    }
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) {
        fail(error, VNErrorCodeOperationFailed, @"Could not create the Vision inference channel");
        return nil;
    }
    NSData *result = nil;
    NSTask *task = [[[NSTask alloc] init] autorelease];
    BOOL launched = NO;
    @try {
        if (fcntl(pair[0], F_SETFD, FD_CLOEXEC) == -1 || fcntl(pair[1], F_SETFD, FD_CLOEXEC) == -1) {
            fail(error, VNErrorCodeOperationFailed, @"Could not configure the Vision inference channel");
            return nil;
        }
        NSFileHandle *channel = [[[NSFileHandle alloc] initWithFileDescriptor:pair[1]] autorelease];
        task.launchPath = python;
        task.arguments = @[@"-I", @"-B", worker, model, [backend stringByAppendingPathComponent:@"deps"]];
        task.standardInput = channel;
        task.standardOutput = channel;
        NSMutableDictionary *environment = [NSMutableDictionary dictionaryWithDictionary:NSProcessInfo.processInfo.environment];
        environment[@"OPENBLAS_NUM_THREADS"] = @"1";
        environment[@"OMP_NUM_THREADS"] = @"1";
        task.environment = environment;
        NSError *failure = nil;
        launched = [task launchAndReturnError:&failure];
        if (!launched) {
            if (error) *error = visionError(VNErrorCodeOperationFailed, @"Could not launch Vision inference", failure);
            return nil;
        }
        close(pair[1]);
        pair[1] = -1;
        uint64_t deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + UINT64_C(15000000000);
        const uint8_t *bytes = image.bytes;
        NSUInteger offset = 0;
        while (offset < image.length && animalIOReady(pair[0], POLLOUT, deadline)) {
            ssize_t n = send(pair[0], bytes + offset, image.length - offset, MSG_NOSIGNAL | MSG_DONTWAIT);
            if (n < 0 && (errno == EINTR || errno == EAGAIN)) continue;
            if (n <= 0) break;
            offset += n;
        }
        shutdown(pair[0], SHUT_WR);
        uint8_t output[maxAnimalDetections * sizeof(AnimalDetection) + 1];
        size_t length = 0;
        BOOL finished = NO;
        while (offset == image.length && length < sizeof(output) && animalIOReady(pair[0], POLLIN, deadline)) {
            ssize_t n = recv(pair[0], output + length, sizeof(output) - length, MSG_DONTWAIT);
            if (n < 0 && (errno == EINTR || errno == EAGAIN)) continue;
            if (n <= 0) { finished = n == 0; break; }
            length += n;
        }
        if (finished && !(length % sizeof(AnimalDetection))) {
            [task waitUntilExit];
            if (task.terminationReason == NSTaskTerminationReasonExit && !task.terminationStatus)
                result = [NSData dataWithBytes:output length:length];
        }
        if (!result) fail(error, VNErrorCodeOperationFailed, @"Vision animal detection could not complete inference");
    } @finally {
        if (pair[1] != -1) close(pair[1]);
        close(pair[0]);
        if (launched && task.running) {
            kill(task.processIdentifier, SIGKILL);
            [task waitUntilExit];
        }
    }
    return result;
}

@implementation VNRecognizeAnimalsRequest
@dynamic results;
+ (NSUInteger)currentRevision { return VNRecognizeAnimalsRequestRevision1; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSetWithIndex:VNRecognizeAnimalsRequestRevision1]; }
+ (NSArray<VNAnimalIdentifier> *)knownAnimalIdentifiersForRevision:(NSUInteger)revision error:(NSError **)error {
    if (revision != VNRecognizeAnimalsRequestRevision1) {
        fail(error, VNErrorCodeUnsupportedRevision, @"Unsupported animal detection revision");
        return nil;
    }
    if (error) *error = nil;
    return @[VNAnimalIdentifierCat, VNAnimalIdentifierDog];
}
- (NSArray<VNAnimalIdentifier> *)supportedIdentifiersAndReturnError:(NSError **)error {
    return [[self class] knownAnimalIdentifiersForRevision:self.revision error:error];
}
- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    if (format != kCVPixelFormatType_32BGRA && format != kCVPixelFormatType_32ARGB &&
        format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
        fail(error, VNErrorCodeInvalidFormat, @"Animal detection requires a BGRA, ARGB or NV12 image");
        return nil;
    }
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly)) {
        fail(error, VNErrorCodeInvalidImage, @"Could not read the animal detection image");
        return nil;
    }
    PixelImage input;
    ImageMapping map;
    NSMutableData *pixels = nil;
    @try {
        if (!getPixelImage(buffer, orientation, YES, &input, error) ||
            !mapImage(input, animalInputSize, animalInputSize, self.regionOfInterest, VNImageCropAndScaleOptionScaleFit, &map, error))
            return nil;
        pixels = [NSMutableData dataWithLength:animalInputSize * animalInputSize * 3];
        uint8_t *rgb = pixels.mutableBytes;
        for (size_t y = 0; y < animalInputSize; ++y) {
            if ([self mineCancelled]) return nil;
            for (size_t x = 0; x < animalInputSize; ++x) {
                double values[4];
                samplePixel(input, map, x, y, values);
                for (unsigned c = 0; c < 3; ++c) *rgb++ = (uint8_t)lround(values[c] * 255);
            }
        }
    } @finally {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    }
    if ([self mineCancelled]) return nil;
    NSData *detections = detectAnimals(pixels, error);
    if (!detections) return nil;
    const AnimalDetection *items = detections.bytes;
    BOOL rotated = orientation >= kCGImagePropertyOrientationLeftMirrored;
    double imageWidth = rotated ? input.height : input.width;
    double imageHeight = rotated ? input.width : input.height;
    NSMutableArray *observations = [NSMutableArray array];
    for (NSUInteger i = 0; i < detections.length / sizeof(*items); ++i) {
        AnimalDetection item = items[i];
        if ((item.category != 16 && item.category != 17) || !isfinite(item.score) || item.score < 0 || item.score > 1 ||
            !isfinite(item.xMin) || !isfinite(item.xMax) || !isfinite(item.yMin) || !isfinite(item.yMax)) continue;
        double x0 = unitValue((item.xMin * animalInputSize - map.padX) / (map.scaleX * map.width));
        double x1 = unitValue((item.xMax * animalInputSize - map.padX) / (map.scaleX * map.width));
        double y0 = unitValue((item.yMin * animalInputSize - map.padY) / (map.scaleY * map.height));
        double y1 = unitValue((item.yMax * animalInputSize - map.padY) / (map.scaleY * map.height));
        if (x1 <= x0 || y1 <= y0) continue;
        CGRect box = CGRectMake((map.x + x0 * map.width) / imageWidth, 1 - (map.y + y1 * map.height) / imageHeight,
                                (x1 - x0) * map.width / imageWidth, (y1 - y0) * map.height / imageHeight);
        NSString *identifier = item.category == 16 ? VNAnimalIdentifierCat : VNAnimalIdentifierDog;
        VNClassificationObservation *label = [[[VNClassificationObservation alloc] mineInitWithIdentifier:identifier
            confidence:item.score revision:self.revision] autorelease];
        [observations addObject:[VNRecognizedObjectObservation mineObservationWithRevision:self.revision box:box label:label]];
    }
    return observations;
}
@end

static MLFeatureValue *prepareImage(CVPixelBufferRef buffer, CGImagePropertyOrientation orientation,
                                   MLFeatureDescription *feature, VNCoreMLRequest *request, NSError **error) {
    TensorImage shape = {0};
    MLMultiArrayConstraint *constraint = nil;
    BOOL imageFeature = feature.type == MLFeatureTypeImage;
    if (imageFeature) {
        MLImageConstraint *image = feature.imageConstraint;
        if (image.pixelFormatType != kCVPixelFormatType_32BGRA || image.pixelsWide <= 0 || image.pixelsHigh <= 0 ||
            image.pixelsWide > 8192 || image.pixelsHigh > 8192 || image.pixelsWide * image.pixelsHigh > 4194304) {
            fail(error, VNErrorCodeInvalidModel, @"Only fixed-size BGRA image constraints are implemented");
            return nil;
        }
        shape = (TensorImage){image.pixelsWide, image.pixelsHigh, 4, YES};
    } else {
        constraint = feature.multiArrayConstraint;
        if (!tensorImage(constraint, &shape)) {
            fail(error, VNErrorCodeInvalidModel, @"Unsupported image tensor dimensions, channel layout, or type");
            return nil;
        }
    }
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    BOOL videoRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    BOOL luma = videoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    if ((!luma && format != kCVPixelFormatType_32BGRA) || (luma && shape.channels != 1)) {
        fail(error, VNErrorCodeInvalidFormat, @"Vision requires BGRA or NV12 luma for a grayscale tensor");
        return nil;
    }
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly)) {
        fail(error, VNErrorCodeInvalidImage, @"Could not lock the Vision input pixel buffer");
        return nil;
    }
    CVPixelBufferRef output = NULL;
    BOOL lockedOutput = NO;
    @try {
        PixelImage input;
        if (!getPixelImage(buffer, orientation, NO, &input, error)) return nil;
        ImageMapping mapping;
        if (!mapImage(input, shape.width, shape.height, request.regionOfInterest, request.imageCropAndScaleOption, &mapping, error))
            return nil;
        MLMultiArray *array = nil;
        uint8_t *imageBytes = NULL;
        size_t imageStride = 0;
        if (imageFeature) {
            if (CVPixelBufferCreate(NULL, shape.width, shape.height, kCVPixelFormatType_32BGRA, NULL, &output) ||
                CVPixelBufferLockBaseAddress(output, 0)) {
                fail(error, VNErrorCodeOperationFailed, @"Could not allocate or lock a BGRA model input");
                return nil;
            }
            lockedOutput = YES;
            imageBytes = CVPixelBufferGetBaseAddress(output);
            imageStride = CVPixelBufferGetBytesPerRow(output);
            if (!imageBytes || imageStride < shape.width * 4) {
                fail(error, VNErrorCodeInvalidImage, @"BGRA model input has an invalid row stride");
                return nil;
            }
        } else {
            NSError *allocation = nil;
            array = [[[MLMultiArray alloc] initWithShape:constraint.shape dataType:constraint.dataType error:&allocation] autorelease];
            if (!array || !array.dataPointer) {
                if (error) *error = visionError(VNErrorCodeOutOfMemory, @"Could not allocate the Vision model input", allocation);
                return nil;
            }
        }
        void *tensorData = array.dataPointer;
        BOOL floatTensor = constraint.dataType == MLMultiArrayDataTypeFloat32;
        size_t area = shape.width * shape.height;
        for (size_t y = 0; y < shape.height; ++y) {
            if ([request mineCancelled]) {
                fail(error, VNErrorCodeRequestCancelled, @"The Vision request was cancelled during preprocessing");
                return nil;
            }
            for (size_t x = 0; x < shape.width; ++x) {
                double pixel[4];
                samplePixel(input, mapping, x, y, pixel);
                if (imageBytes) {
                    uint8_t *destination = imageBytes + y * imageStride + x * 4;
                    destination[0] = (uint8_t)floor(pixel[2] * 255 + .5);
                    destination[1] = (uint8_t)floor(pixel[1] * 255 + .5);
                    destination[2] = (uint8_t)floor(pixel[0] * 255 + .5);
                    destination[3] = (uint8_t)floor(pixel[3] * 255 + .5);
                } else {
                    if (shape.channels == 1) pixel[0] = .2126 * pixel[0] + .7152 * pixel[1] + .0722 * pixel[2];
                    size_t point = y * shape.width + x;
                    for (size_t c = 0; c < shape.channels; ++c) {
                        size_t index = shape.channelsLast ? point * shape.channels + c : c * area + point;
                        if (floatTensor) ((float *)tensorData)[index] = (float)pixel[c];
                        else ((double *)tensorData)[index] = pixel[c];
                    }
                }
            }
        }
        if (output) {
            CVPixelBufferUnlockBaseAddress(output, 0);
            lockedOutput = NO;
            return [MLFeatureValue featureValueWithPixelBuffer:output];
        }
        return [MLFeatureValue featureValueWithMultiArray:array];
    } @finally {
        if (lockedOutput) CVPixelBufferUnlockBaseAddress(output, 0);
        if (output) CVPixelBufferRelease(output);
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    }
}

static NSArray *modelObservations(id<MLFeatureProvider> predicted, MLModelDescription *description,
                                  NSUInteger revision, NSError **error) {
    NSString *probabilityName = description.predictedProbabilitiesName;
    if (description.predictedFeatureName.length && probabilityName.length) {
        MLFeatureValue *feature = [predicted featureValueForName:probabilityName];
        NSDictionary *probabilities = feature.dictionaryValue;
        if (feature.type != MLFeatureTypeDictionary || !probabilities.count) {
            fail(error, VNErrorCodeOperationFailed, @"The classifier did not return its probability dictionary");
            return nil;
        }
        NSMutableArray *labels = [NSMutableArray arrayWithCapacity:probabilities.count];
        for (id key in probabilities) {
            id value = probabilities[key];
            NSString *identifier = [key isKindOfClass:NSString.class] ? key :
                                   [key isKindOfClass:NSNumber.class] ? [key stringValue] : nil;
            if (!identifier || ![value isKindOfClass:NSNumber.class] || !isfinite([value floatValue])) {
                fail(error, VNErrorCodeOperationFailed, @"The classifier returned an invalid label or confidence");
                return nil;
            }
            VNClassificationObservation *observation = [[[VNClassificationObservation alloc]
                mineInitWithIdentifier:identifier confidence:[value floatValue] revision:revision] autorelease];
            [labels addObject:observation];
        }
        return [labels sortedArrayUsingComparator:^NSComparisonResult(VNClassificationObservation *a, VNClassificationObservation *b) {
            if (a.confidence > b.confidence) return NSOrderedAscending;
            if (a.confidence < b.confidence) return NSOrderedDescending;
            return [a.identifier compare:b.identifier];
        }];
    }
    NSArray *names = [[predicted.featureNames allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *observations = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        MLFeatureValue *value = [predicted featureValueForName:name];
        if (!value || value.undefined) continue;
        VNObservation *observation;
        if (value.type == MLFeatureTypeImage) {
            if (!value.imageBufferValue) {
                fail(error, VNErrorCodeOperationFailed, @"The model returned an empty image feature");
                return nil;
            }
            observation = [[[VNPixelBufferObservation alloc] mineInitWithBuffer:value.imageBufferValue name:name revision:revision] autorelease];
        } else {
            observation = [[[VNCoreMLFeatureValueObservation alloc] mineInitWithFeature:value name:name revision:revision] autorelease];
        }
        [observations addObject:observation];
    }
    if (!observations.count) {
        fail(error, VNErrorCodeDataUnavailable, @"The model returned no defined output features");
        return nil;
    }
    return [[observations copy] autorelease];
}

@implementation VNCoreMLRequest
+ (NSUInteger)currentRevision { return 1; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSetWithIndex:1]; }
- (instancetype)initWithModel:(VNCoreMLModel *)model { return [self initWithModel:model completionHandler:nil]; }
- (instancetype)initWithModel:(VNCoreMLModel *)model completionHandler:(VNRequestCompletionHandler)completion {
    if (![model isKindOfClass:VNCoreMLModel.class] || ![model mineModel]) { [self release]; return nil; }
    if ((self = [super initWithCompletionHandler:completion])) {
        _model = [model retain];
        _imageCropAndScaleOption = VNImageCropAndScaleOptionCenterCrop;
    }
    return self;
}
- (NSArray *)mineEvaluate:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error {
    MLModel *model = [_model mineModel];
    MLModelDescription *description = model.modelDescription;
    NSDictionary *inputs = description.inputDescriptionsByName;
    NSString *name = _model.inputImageFeatureName;
    MLFeatureDescription *image = name ? inputs[name] : nil;
    if (!imageInput(image)) {
        fail(error, VNErrorCodeInvalidModel, @"Vision needs a single compatible inputImageFeatureName");
        return nil;
    }
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithCapacity:inputs.count];
    for (NSString *key in inputs) {
        if ([key isEqualToString:name]) continue;
        MLFeatureDescription *feature = inputs[key];
        MLFeatureValue *value = [_model.featureProvider featureValueForName:key];
        if (value && [feature isAllowedValue:value]) values[key] = value;
        else if (value || !feature.optional) {
            fail(error, VNErrorCodeInvalidModel, @"The Vision feature provider lacks a compatible additional input");
            return nil;
        }
    }
    MLFeatureValue *imageValue = prepareImage(buffer, orientation, image, self, error);
    if (!imageValue) return nil;
    values[name] = imageValue;
    NSError *underlying = nil;
    id<MLFeatureProvider> provider = [[[MLDictionaryFeatureProvider alloc] initWithDictionary:values error:&underlying] autorelease];
    MLPredictionOptions *options = [[[MLPredictionOptions alloc] init] autorelease];
    options.usesCPUOnly = self.usesCPUOnly;
    id<MLFeatureProvider> prediction = provider ? [model predictionFromFeatures:provider options:options error:&underlying] : nil;
    if (!prediction) {
        if (error) *error = visionError(VNErrorCodeOperationFailed, @"The Core ML prediction failed", underlying);
        return nil;
    }
    return modelObservations(prediction, description, self.revision, error);
}
- (void)dealloc { [_model release]; [super dealloc]; }
@end

static void releaseImagePixels(void *context,const void *pixels) {
    (void)context;
    free((void *)pixels);
}

@implementation VNImageRequestHandler {
    CVPixelBufferRef _pixelBuffer;
    CGImagePropertyOrientation _orientation;
    NSDictionary *_options;
}
- (instancetype)initWithCIImage:(CIImage *)image options:(NSDictionary *)options {
    return [self initWithCIImage:image orientation:kCGImagePropertyOrientationUp options:options];
}
- (instancetype)initWithCIImage:(CIImage *)image orientation:(CGImagePropertyOrientation)orientation
                        options:(NSDictionary *)options {
    if (![image isKindOfClass:CIImage.class] || orientation < 1 || orientation > 8) {
        [self release];
        return nil;
    }
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef rendered = [context createCGImage:image fromRect:CGRectIntegral(image.extent)];
    if (!rendered) {
        [self release];
        return nil;
    }
    self = [self initWithCGImage:rendered orientation:orientation options:options];
    CGImageRelease(rendered);
    return self;
}
- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary *)options {
    return [self initWithCGImage:image orientation:kCGImagePropertyOrientationUp options:options];
}
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation
                        options:(NSDictionary *)options {
    if (!image || CFGetTypeID(image) != CGImageGetTypeID()) {
        [self release];
        return nil;
    }
    size_t length=0,width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    uint8_t *pixels=mine_cgimage_copy_rgba8(image,&length);
    if(!pixels){[self release];return nil;}
    for(size_t i=0;i<length;i+=4){uint8_t red=pixels[i];pixels[i]=pixels[i+2];pixels[i+2]=red;}
    CVPixelBufferRef buffer=NULL;
    if(CVPixelBufferCreateWithBytes(NULL,width,height,kCVPixelFormatType_32BGRA,pixels,width*4,
                                  releaseImagePixels,NULL,NULL,&buffer)){
        free(pixels);[self release];return nil;
    }
    self=[self initWithCVPixelBuffer:buffer orientation:orientation options:options];
    CVPixelBufferRelease(buffer);
    return self;
}
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer options:(NSDictionary *)options {
    return [self initWithCVPixelBuffer:buffer orientation:kCGImagePropertyOrientationUp options:options];
}
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation
                              options:(NSDictionary *)options {
    if (!buffer || orientation < 1 || orientation > 8 || (options && ![options isKindOfClass:NSDictionary.class])) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _pixelBuffer = CVPixelBufferRetain(buffer);
        _orientation = orientation;
        _options = [options copy];
    }
    return self;
}
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error {
    if (error) *error = nil;
    if (!_pixelBuffer || ![requests isKindOfClass:NSArray.class] || !requests.count)
        return fail(error, VNErrorCodeInvalidArgument, @"Vision requires an image and a nonempty array of requests");
    if (_options.count) return fail(error, VNErrorCodeInvalidOption, @"This Vision image handler does not implement extra image options");
    NSArray *work = [[requests copy] autorelease];
    for (id request in work) if (![request isKindOfClass:VNRequest.class])
        return fail(error, VNErrorCodeInvalidArgument, @"Every image request must be a VNRequest");
    NSError *first = nil;
    for (VNRequest *request in work) {
        NSError *failure = nil;
        if (![request minePerform:_pixelBuffer orientation:_orientation error:&failure] && !first) first = failure;
    }
    if (error) *error = first;
    return !first;
}
- (void)dealloc { if (_pixelBuffer) CVPixelBufferRelease(_pixelBuffer); [_options release]; [super dealloc]; }
@end
