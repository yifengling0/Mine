/* SPDX-License-Identifier: MIT -- local PhotoKit interface subset. */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
@class NSImage, AVAsset, AVAudioMix, PHAsset, PHAssetCollection, PHCollectionList, PHChange;

typedef NSInteger PHAuthorizationStatus, PHAccessLevel, PHAssetMediaType, PHAssetResourceType;
typedef NSInteger PHAssetCollectionType, PHAssetCollectionSubtype, PHCollectionListType, PHCollectionListSubtype;
typedef NSInteger PHImageContentMode;
typedef int32_t PHImageRequestID, PHAssetResourceDataRequestID;
enum {PHAuthorizationStatusNotDetermined=0, PHAuthorizationStatusRestricted=1, PHAuthorizationStatusDenied=2,
      PHAuthorizationStatusAuthorized=3, PHAuthorizationStatusLimited=4};
enum {PHAccessLevelAddOnly=1, PHAccessLevelReadWrite=2};
enum {PHAssetMediaTypeUnknown=0, PHAssetMediaTypeImage=1, PHAssetMediaTypeVideo=2, PHAssetMediaTypeAudio=3};
enum {PHAssetResourceTypePhoto=1, PHAssetResourceTypeVideo=2};
enum {PHAssetCollectionTypeAlbum=1, PHAssetCollectionTypeSmartAlbum=2, PHAssetCollectionTypeMoment=3,
      PHAssetCollectionSubtypeAlbumRegular=2, PHAssetCollectionSubtypeSmartAlbumUserLibrary=209,
      PHAssetCollectionSubtypeAny=NSIntegerMax};
enum {PHCollectionListTypeFolder=2, PHCollectionListSubtypeRegularFolder=100, PHCollectionListSubtypeAny=NSIntegerMax};
enum {PHImageContentModeAspectFit=0, PHImageContentModeAspectFill=1};
FOUNDATION_EXPORT NSString *const PHImageErrorKey, *const PHImageFileURLKey, *const PHImageCancelledKey;
FOUNDATION_EXPORT NSString *const PHAssetPropertySetGridMetadata;
FOUNDATION_EXPORT const CGSize PHImageManagerMaximumSize;

@interface PHObject : NSObject <NSCopying>
@property(readonly, copy) NSString *localIdentifier;
@end

@interface PHFetchOptions : NSObject <NSCopying>
@property(copy) NSPredicate *predicate;
@property(copy) NSArray<NSSortDescriptor *> *sortDescriptors;
@property NSUInteger fetchLimit;
@property BOOL includeHiddenAssets, includeAllBurstAssets, wantsIncrementalChangeDetails;
- (void)addFetchPropertySets:(NSArray<NSString *> *)sets;
@end

@interface PHFetchResult<__covariant ObjectType> : NSObject <NSCopying, NSFastEnumeration>
@property(readonly) NSUInteger count;
@property(readonly) ObjectType firstObject, lastObject;
- (ObjectType)objectAtIndex:(NSUInteger)index;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)index;
- (NSUInteger)indexOfObject:(ObjectType)object;
- (NSArray<ObjectType> *)objectsAtIndexes:(NSIndexSet *)indexes;
- (void)enumerateObjectsUsingBlock:(void (^)(ObjectType object, NSUInteger index, BOOL *stop))block;
- (NSUInteger)countOfAssetsWithMediaType:(PHAssetMediaType)mediaType;
@end

@interface PHAsset : PHObject
@property(readonly) PHAssetMediaType mediaType;
@property(readonly) NSUInteger mediaSubtypes, pixelWidth, pixelHeight;
@property(readonly) NSTimeInterval duration;
@property(readonly, getter=isFavorite) BOOL favorite;
@property(readonly, getter=isHidden) BOOL hidden;
@property(readonly, retain) NSDate *creationDate, *modificationDate;
- (void)fetchPropertySetsIfNeeded;
@end
@interface PHAsset (MineQueries)
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithOptions:(PHFetchOptions *)options;
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithMediaType:(PHAssetMediaType)type options:(PHFetchOptions *)options;
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithLocalIdentifiers:(NSArray<NSString *> *)identifiers options:(PHFetchOptions *)options;
+ (PHFetchResult<PHAsset *> *)fetchAssetsInAssetCollection:(PHAssetCollection *)collection options:(PHFetchOptions *)options;
@end

@interface PHCollection : PHObject
@property(readonly, copy) NSString *localizedTitle;
@end
@interface PHCollection (MineQueries)
+ (PHFetchResult<PHCollection *> *)fetchTopLevelUserCollectionsWithOptions:(PHFetchOptions *)options;
+ (PHFetchResult<PHCollection *> *)fetchCollectionsInCollectionList:(PHCollectionList *)list options:(PHFetchOptions *)options;
@end

@interface PHAssetCollection : PHCollection
@property(readonly) PHAssetCollectionType assetCollectionType;
@property(readonly) PHAssetCollectionSubtype assetCollectionSubtype;
@property(readonly) NSUInteger estimatedAssetCount;
@property(readonly, retain) NSDate *startDate, *endDate;
@end
@interface PHAssetCollection (MineQueries)
+ (PHFetchResult<PHAssetCollection *> *)fetchAssetCollectionsWithType:(PHAssetCollectionType)type
                                                          subtype:(PHAssetCollectionSubtype)subtype options:(PHFetchOptions *)options;
+ (PHFetchResult<PHAssetCollection *> *)fetchAssetCollectionsWithLocalIdentifiers:(NSArray<NSString *> *)identifiers
                                                                       options:(PHFetchOptions *)options;
@end

@interface PHCollectionList : PHCollection
@property(readonly) PHCollectionListType collectionListType;
@property(readonly) PHCollectionListSubtype collectionListSubtype;
@end
@interface PHCollectionList (MineQueries)
+ (PHFetchResult<PHCollectionList *> *)fetchCollectionListsWithType:(PHCollectionListType)type
                                                         subtype:(PHCollectionListSubtype)subtype options:(PHFetchOptions *)options;
@end

@interface PHAssetResource : NSObject
@property(readonly) PHAssetResourceType type;
@property(readonly, copy) NSString *originalFilename, *uniformTypeIdentifier, *assetLocalIdentifier;
@property(readonly) unsigned long long fileSize;
+ (NSArray<PHAssetResource *> *)assetResourcesForAsset:(PHAsset *)asset;
@end

typedef void (^PHAssetImageProgressHandler)(double progress, NSError *error, BOOL *stop, NSDictionary *info);
@interface PHImageRequestOptions : NSObject <NSCopying>
@property NSInteger version, deliveryMode, resizeMode;
@property(getter=isSynchronous) BOOL synchronous;
@property(getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property(copy) PHAssetImageProgressHandler progressHandler;
@end

@interface PHVideoRequestOptions : NSObject <NSCopying>
@property NSInteger version, deliveryMode;
@property(getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property(copy) PHAssetImageProgressHandler progressHandler;
@end

@interface PHAssetResourceRequestOptions : NSObject
@property(getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property(copy) void (^progressHandler)(double);
@end

@interface PHAssetResourceCreationOptions : NSObject
@property(copy) NSString *originalFilename;
@property(copy) NSString *uniformTypeIdentifier;
@property BOOL shouldMoveFile;
@end

@interface PHAssetChangeRequest : NSObject
@end

@interface PHAssetCreationRequest : PHAssetChangeRequest
+ (instancetype)creationRequestForAsset;
+ (BOOL)supportsAssetResourceTypes:(NSArray<NSNumber *> *)types;
- (void)addResourceWithType:(PHAssetResourceType)type fileURL:(NSURL *)fileURL
                    options:(PHAssetResourceCreationOptions *)options;
- (void)addResourceWithType:(PHAssetResourceType)type data:(NSData *)data
                    options:(PHAssetResourceCreationOptions *)options;
@end

@interface PHImageManager : NSObject
+ (instancetype)defaultManager;
- (PHImageRequestID)requestImageForAsset:(PHAsset *)asset targetSize:(CGSize)targetSize
                           contentMode:(PHImageContentMode)contentMode options:(PHImageRequestOptions *)options
                         resultHandler:(void (^)(NSImage *image, NSDictionary *info))handler;
- (PHImageRequestID)requestAVAssetForVideo:(PHAsset *)asset options:(PHVideoRequestOptions *)options
                           resultHandler:(void (^)(AVAsset *asset, AVAudioMix *mix, NSDictionary *info))handler;
- (void)cancelImageRequest:(PHImageRequestID)request;
@end

@interface PHCachingImageManager : PHImageManager
@property BOOL allowsCachingHighQualityImages;
- (void)startCachingImagesForAssets:(NSArray<PHAsset *> *)assets targetSize:(CGSize)targetSize
                       contentMode:(PHImageContentMode)contentMode options:(PHImageRequestOptions *)options;
- (void)stopCachingImagesForAssets:(NSArray<PHAsset *> *)assets targetSize:(CGSize)targetSize
                      contentMode:(PHImageContentMode)contentMode options:(PHImageRequestOptions *)options;
- (void)stopCachingImagesForAllAssets;
@end

@interface PHAssetResourceManager : NSObject
+ (instancetype)defaultManager;
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource
    options:(PHAssetResourceRequestOptions *)options dataReceivedHandler:(void (^)(NSData *data))dataReceived
    completionHandler:(void (^)(NSError *error))completion;
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)request;
- (void)writeDataForAssetResource:(PHAssetResource *)resource toFile:(NSURL *)destination
    options:(PHAssetResourceRequestOptions *)options completionHandler:(void (^)(NSError *error))completion;
@end

@interface PHPhotoLibrary : NSObject
+ (instancetype)sharedPhotoLibrary;
+ (PHAuthorizationStatus)authorizationStatus;
+ (PHAuthorizationStatus)authorizationStatusForAccessLevel:(PHAccessLevel)level;
+ (void)requestAuthorization:(void (^)(PHAuthorizationStatus status))handler;
+ (void)requestAuthorizationForAccessLevel:(PHAccessLevel)level handler:(void (^)(PHAuthorizationStatus status))handler;
- (void)performChanges:(void (^)(void))changes completionHandler:(void (^)(BOOL success, NSError *error))handler;
- (BOOL)performChangesAndWait:(void (^)(void))changes error:(NSError **)error;
- (NSArray *)cloudIdentifiersForLocalIdentifiers:(NSArray<NSString *> *)identifiers;
@end
