/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreML/CoreML.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/CGImageProperties.h>

typedef enum __attribute__((enum_extensibility(open))) VNImageCropAndScaleOption : NSUInteger {
    VNImageCropAndScaleOptionCenterCrop = 0,
    VNImageCropAndScaleOptionScaleFit = 1,
    VNImageCropAndScaleOptionScaleFill = 2
} VNImageCropAndScaleOption;

typedef enum __attribute__((enum_extensibility(open))) VNErrorCode : NSInteger {
    VNErrorCodeOK = 0,
    VNErrorCodeRequestCancelled = 1,
    VNErrorCodeInvalidFormat = 2,
    VNErrorCodeOperationFailed = 3,
    VNErrorCodeOutOfBoundsError = 4,
    VNErrorCodeInvalidOption = 5,
    VNErrorCodeNotImplemented = 8,
    VNErrorCodeOutOfMemory = 10,
    VNErrorCodeInvalidOperation = 12,
    VNErrorCodeInvalidImage = 13,
    VNErrorCodeInvalidArgument = 14,
    VNErrorCodeInvalidModel = 15,
    VNErrorCodeUnsupportedRevision = 16,
    VNErrorCodeDataUnavailable = 17
} VNErrorCode;
FOUNDATION_EXPORT NSErrorDomain const VNErrorDomain;

@class VNRequest;
typedef float VNConfidence;
typedef void (^VNRequestCompletionHandler)(VNRequest *, NSError *);

@interface VNObservation : NSObject <NSCopying>
@property(readonly, copy) NSUUID *uuid;
@property(readonly) VNConfidence confidence;
@property(readonly) NSUInteger requestRevision;
@end

@interface VNDetectedObjectObservation : VNObservation
@property(readonly) CGRect boundingBox;
+ (instancetype)observationWithBoundingBox:(CGRect)boundingBox;
+ (instancetype)observationWithRequestRevision:(NSUInteger)revision boundingBox:(CGRect)boundingBox;
+ (instancetype)observationWithBoundingBox:(CGRect)boundingBox confidence:(VNConfidence)confidence;
@end
@interface VNFaceObservation : VNDetectedObjectObservation
@end

@interface VNRectangleObservation : VNDetectedObjectObservation
@property(readonly) CGPoint topLeft, topRight, bottomRight, bottomLeft;
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision
    topLeft:(CGPoint)topLeft topRight:(CGPoint)topRight bottomRight:(CGPoint)bottomRight bottomLeft:(CGPoint)bottomLeft;
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision
    topLeft:(CGPoint)topLeft bottomLeft:(CGPoint)bottomLeft bottomRight:(CGPoint)bottomRight topRight:(CGPoint)topRight;
@end

typedef NSString *VNBarcodeSymbology __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyAztec;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode128;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39Checksum;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCII;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCIIChecksum;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode93;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode93i;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyDataMatrix;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyEAN13;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyEAN8;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyI2of5;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyI2of5Checksum;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyITF14;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyPDF417;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyQR;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyUPCE;

@interface VNBarcodeObservation : VNRectangleObservation
@property(readonly, copy) VNBarcodeSymbology symbology;
@property(readonly, copy, nullable) NSString *payloadStringValue;
@property(readonly, copy, nullable) NSData *payloadData;
@end

@interface VNClassificationObservation : VNObservation
@property(readonly, copy) NSString *identifier;
@end

@interface VNRecognizedObjectObservation : VNDetectedObjectObservation
@property(readonly, copy) NSArray<VNClassificationObservation *> *labels;
@end

@interface VNCoreMLFeatureValueObservation : VNObservation
@property(readonly, retain) MLFeatureValue *featureValue;
@property(readonly, copy) NSString *featureName;
@end

@interface VNPixelBufferObservation : VNObservation
@property(readonly) CVPixelBufferRef pixelBuffer;
@property(readonly, copy) NSString *featureName;
@end
@interface VNSaliencyImageObservation : VNPixelBufferObservation
@end

@interface VNRequest : NSObject
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)completionHandler;
@property(readonly, copy) VNRequestCompletionHandler completionHandler;
@property(readonly, copy) NSArray<__kindof VNObservation *> *results;
@property BOOL preferBackgroundProcessing;
@property BOOL usesCPUOnly;
@property NSUInteger revision;
+ (NSIndexSet *)supportedRevisions;
+ (NSUInteger)defaultRevision;
+ (NSUInteger)currentRevision;
- (void)cancel;
@end

@interface VNImageBasedRequest : VNRequest
@property CGRect regionOfInterest;
@end
@interface VNClassifyFaceAttributesRequest : VNImageBasedRequest
@end
@interface VNDetectFaceRectanglesRequest : VNImageBasedRequest
@end
@interface VNDetectFaceLandmarksRequest : VNImageBasedRequest
@end
@interface VNDetectFaceCaptureQualityRequest : VNImageBasedRequest
@end
@interface VNDetectHumanRectanglesRequest : VNImageBasedRequest
@end
@interface VNGenerateAttentionBasedSaliencyImageRequest : VNImageBasedRequest
@end
typedef NS_ENUM(NSInteger, VNRequestTextRecognitionLevel) {
    VNRequestTextRecognitionLevelAccurate = 0,
    VNRequestTextRecognitionLevelFast = 1
};
@interface VNRecognizeTextRequest : VNImageBasedRequest
@property(nonatomic) VNRequestTextRecognitionLevel recognitionLevel;
@property(nonatomic, copy) NSArray<NSString *> *recognitionLanguages, *customWords;
@property(nonatomic) BOOL usesLanguageCorrection, automaticallyDetectsLanguage;
@property(nonatomic) float minimumTextHeight;
- (NSArray<NSString *> *)supportedRecognitionLanguagesAndReturnError:(NSError **)error;
+ (NSArray<NSString *> *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)level
                                                                     revision:(NSUInteger)revision error:(NSError **)error;
@end
@interface VNClassifyImageRequest : VNImageBasedRequest
@end
@interface VNDetectContoursRequest : VNImageBasedRequest
@end
@interface VNDetectTextRectanglesRequest : VNImageBasedRequest
@end

enum {
    VNDetectBarcodesRequestRevision1 = 1,
    VNDetectBarcodesRequestRevision2 = 2,
    VNDetectBarcodesRequestRevision3 = 3,
};
@interface VNDetectBarcodesRequest : VNImageBasedRequest
@property(nonatomic, copy) NSArray<VNBarcodeSymbology> *symbologies;
@property(readonly, copy) NSArray<VNBarcodeObservation *> *results;
+ (NSArray<VNBarcodeSymbology> *)supportedSymbologies;
- (NSArray<VNBarcodeSymbology> *)supportedSymbologiesAndReturnError:(NSError **)error;
@end

typedef float VNAspectRatio, VNDegrees;
enum { VNDetectRectanglesRequestRevision1 = 1 };
@interface VNDetectRectanglesRequest : VNImageBasedRequest
@property VNAspectRatio minimumAspectRatio, maximumAspectRatio;
@property VNDegrees quadratureTolerance;
@property float minimumSize;
@property VNConfidence minimumConfidence;
@property NSUInteger maximumObservations;
@property(readonly, copy) NSArray<VNRectangleObservation *> *results;
@end

typedef NSString *VNAnimalIdentifier __attribute__((swift_wrapper(struct)));
FOUNDATION_EXPORT VNAnimalIdentifier const VNAnimalIdentifierCat;
FOUNDATION_EXPORT VNAnimalIdentifier const VNAnimalIdentifierDog;
enum { VNRecognizeAnimalsRequestRevision1 = 1 };

@interface VNRecognizeAnimalsRequest : VNImageBasedRequest
@property(readonly, copy) NSArray<VNRecognizedObjectObservation *> *results;
+ (NSArray<VNAnimalIdentifier> *)knownAnimalIdentifiersForRevision:(NSUInteger)revision error:(NSError **)error;
- (NSArray<VNAnimalIdentifier> *)supportedIdentifiersAndReturnError:(NSError **)error;
@end

@interface VNCoreMLModel : NSObject
+ (instancetype)modelForMLModel:(MLModel *)model error:(NSError **)error;
@property(copy) NSString *inputImageFeatureName;
@property(retain) id<MLFeatureProvider> featureProvider;
@end

@interface VNCoreMLRequest : VNImageBasedRequest
- (instancetype)initWithModel:(VNCoreMLModel *)model;
- (instancetype)initWithModel:(VNCoreMLModel *)model completionHandler:(VNRequestCompletionHandler)completionHandler;
@property(readonly, retain) VNCoreMLModel *model;
@property VNImageCropAndScaleOption imageCropAndScaleOption;
@end

@class CIImage;
@interface VNImageRequestHandler : NSObject
- (instancetype)initWithCIImage:(CIImage *)image options:(NSDictionary *)options;
- (instancetype)initWithCIImage:(CIImage *)image
                      orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary *)options;
- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary *)options;
- (instancetype)initWithCGImage:(CGImageRef)image
                      orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary *)options;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer options:(NSDictionary *)options;
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer
                          orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary *)options;
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error;
@end
