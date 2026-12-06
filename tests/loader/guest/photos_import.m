/* SPDX-License-Identifier: MIT */
#import <Photos/Photos.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define CHECK(condition) do { \
    if (!(condition)) { fprintf(stderr, "PhotoKit line %d: %s\n", __LINE__, #condition); return 1; } \
} while (0)

static pthread_mutex_t completionLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t completionChanged = PTHREAD_COND_INITIALIZER;
static BOOL finished, succeeded;

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 3);
        PHPhotoLibrary *library = PHPhotoLibrary.sharedPhotoLibrary;
        NSURL *image = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSData *data = [NSData dataWithContentsOfURL:image];
        CHECK(data.length > 0);
        unsetenv("MINE_PHOTOS_DIRECTORY");
        CHECK([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly] == PHAuthorizationStatusDenied);
        __block BOOL ran = NO;
        NSError *error = nil;
        CHECK(![library performChangesAndWait:^{ ran = YES; } error:&error] && !ran && error.code == EACCES);

        CHECK(!setenv("MINE_PHOTOS_DIRECTORY", argv[1], 1));
        CHECK([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly] == PHAuthorizationStatusAuthorized);
        CHECK([PHAssetCreationRequest supportsAssetResourceTypes:@[@(PHAssetResourceTypePhoto)]]);
        CHECK(![PHAssetCreationRequest supportsAssetResourceTypes:(@[@1, @2])]);
        PHAssetResourceCreationOptions *options = [[[PHAssetResourceCreationOptions alloc] init] autorelease];
        options.originalFilename = @"说明.png";

        [library performChanges:^{
            [[PHAssetCreationRequest creationRequestForAsset] addResourceWithType:PHAssetResourceTypePhoto
                fileURL:image options:options];
        } completionHandler:^(BOOL ok, NSError *failure) {
            pthread_mutex_lock(&completionLock);
            succeeded = ok && !failure;
            finished = YES;
            pthread_cond_signal(&completionChanged);
            pthread_mutex_unlock(&completionLock);
        }];
        struct timespec deadline;
        CHECK(!clock_gettime(CLOCK_REALTIME, &deadline));
        deadline.tv_sec += 5;
        pthread_mutex_lock(&completionLock);
        int waitError = 0;
        while (!finished && !waitError)
            waitError = pthread_cond_timedwait(&completionChanged, &completionLock, &deadline);
        BOOL imported = succeeded;
        pthread_mutex_unlock(&completionLock);
        CHECK(!waitError && imported);
        CHECK([data isEqualToData:[NSData dataWithContentsOfURL:image]]);
        PHFetchResult<PHAsset *> *assets = [PHAsset fetchAssetsWithOptions:nil];
        CHECK(assets.count == 1 && assets.firstObject.mediaType == PHAssetMediaTypeImage);
        PHAssetResource *resource = [PHAssetResource assetResourcesForAsset:assets.firstObject].firstObject;
        CHECK([resource.originalFilename isEqualToString:options.originalFilename]);

        options.originalFilename = @"duplicate.png";
        NSURL *missing = [NSURL fileURLWithPath:[image.path stringByAppendingString:@".missing"]];
        CHECK(![library performChangesAndWait:^{
            [[PHAssetCreationRequest creationRequestForAsset] addResourceWithType:PHAssetResourceTypePhoto
                data:data options:options];
            [[PHAssetCreationRequest creationRequestForAsset] addResourceWithType:PHAssetResourceTypePhoto
                fileURL:missing options:options];
        } error:&error] && error.code == ENOENT);
        CHECK([PHAsset fetchAssetsWithOptions:nil].count == 1);
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        CHECK([NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:NULL].count == 1);
        puts("PhotoKit added a resource and rolled back a failed batch");
    }
    return 0;
}
