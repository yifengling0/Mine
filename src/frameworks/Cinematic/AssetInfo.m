/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#import "../AVFoundation/MineMovieTransform.h"
#import <AVFoundation/AVFoundation.h>
#import <mine/avasset_inspection.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <string.h>
#include <sys/stat.h>

typedef struct {
    uint32_t identifier, handler, codec, map;
    CGSize dimensions;
    CGAffineTransform transform;
    MovieBox entry, references;
} TrackDescription;


static BOOL describeTrack(int fd,MovieBox track,TrackDescription *value) {
    MovieBox header,media,handler,information,table,descriptions;
    uint8_t headerBytes[96],entryHeader[8],identity[12];
    if (!findBox(fd,track,'tkhd',&header) || header.end-header.begin<84 ||
        !readAt(fd,header.begin,headerBytes,1) || headerBytes[0]>1)return NO;
    BOOL wide=headerBytes[0]==1;
    size_t dimensions=wide ? 88 : 76, matrix=dimensions-36;
    if (header.end-header.begin<dimensions+8 || !readAt(fd,header.begin,headerBytes,dimensions+8) ||
        !findBox(fd,track,'mdia',&media) || !findBox(fd,media,'hdlr',&handler) || handler.end-handler.begin<12 ||
        !readAt(fd,handler.begin,identity,sizeof(identity)))return NO;
    value->identifier=big32(headerBytes+(wide ? 20 : 12));
    value->handler=big32(identity+8);
    value->dimensions=CGSizeMake(big32(headerBytes+dimensions)/65536.0,big32(headerBytes+dimensions+4)/65536.0);
    value->transform=movieAffineTransform(headerBytes+matrix);
    findBox(fd,track,'tref',&value->references);
    MovieBox map;
    if (value->references.end && findBox(fd,value->references,'vmap',&map) && map.end-map.begin==4 &&
        readAt(fd,map.begin,identity,4))value->map=big32(identity);
    if (findBox(fd,media,'minf',&information) && findBox(fd,information,'stbl',&table) &&
        findBox(fd,table,'stsd',&descriptions) && descriptions.end-descriptions.begin>=16 &&
        readAt(fd,descriptions.begin,entryHeader,sizeof(entryHeader)) && big32(entryHeader+4)==1 &&
        boxAt(fd,descriptions.begin+8,descriptions.end,&value->entry))value->codec=value->entry.kind;
    return value->identifier!=0;
}

static BOOL describesVideo(int fd,TrackDescription metadata,uint32_t videoID) {
    MovieBox described;
    if (!metadata.references.end || !findBox(fd,metadata.references,'cdsc',&described) ||
        (described.end-described.begin)%4)return NO;
    for (uint64_t position=described.begin;position<described.end;position+=4) {
        uint8_t value[4];
        if (!readAt(fd,position,value,sizeof(value)))return NO;
        if (big32(value)==videoID)return YES;
    }
    return NO;
}

static NSError *assetError(int code,NSString *description) {
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:description}];
}

@implementation CNAssetInfo {
    NSInteger _renderingVersion;
    float _recordedFNumber;
}

static BOOL globalCinematicProperties(AVAsset *asset,NSInteger *version,float *fNumber) {
    for (AVMetadataItem *item in asset.metadata) {
        if (![item.identifier isEqual:@"mdta/com.apple.quicktime.cinematic-video"])continue;
        NSData *data=item.dataValue;
        const uint8_t *bytes=data.bytes;
        MovieAtom root;
        if (!movieAtomAt(bytes,0,data.length,&root) || root.type!='cvid')return NO;
        for (size_t position=root.payload;position<root.end;) {
            MovieAtom box, inner;
            if (!movieAtomAt(bytes,position,root.end,&box))return NO;
            position=box.end;
            if (!movieAtomAt(bytes,box.payload,box.end,&inner) || box.type!=inner.type)continue;
            size_t length=inner.end-inner.payload;
            const uint8_t *payload=bytes+inner.payload;
            if (inner.type=='vhdr' && length>=8)*version=big32(payload);
            if (inner.type=='rend' && length>=8 && big32(payload)==1) {
                for (size_t i=8;i+8<=length;i+=8) {
                    if (big32(payload+i)!=0x00010001)continue;
                    uint32_t word=big32(payload+i+4);
                    memcpy(fNumber,&word,sizeof(word));
                    break;
                }
            }
        }
        return *version>0 && *fNumber>0 && isfinite(*fNumber);
    }
    return NO;
}

+ (CNAssetInfo *)mineInfoWithAsset:(AVAsset *)asset error:(NSError **)error {
    if (![asset isKindOfClass:AVURLAsset.class]) {
        if (error)*error=assetError(EINVAL,@"A local file-backed asset is required.");
        return nil;
    }
    NSURL *url=((AVURLAsset *)asset).URL;
    int fd=open(url.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    if (fd<0) {
        if (error)*error=assetError(errno,@"The Cinematic asset could not be opened.");
        return nil;
    }
    struct stat file;
    MovieBox movie;
    TrackDescription tracks[128]={0};
    NSUInteger count=0;
    if (!fstat(fd,&file) && S_ISREG(file.st_mode) && file.st_size>=8 &&
        findBox(fd,(MovieBox){0,(uint64_t)file.st_size,0},'moov',&movie)) {
        for (uint64_t offset=movie.begin;offset<movie.end && count<128;) {
            MovieBox box;
            if (!boxAt(fd,offset,movie.end,&box))break;
            offset=box.end;
            if (box.kind!='trak')continue;
            TrackDescription current={0};
            if (describeTrack(fd,box,&current))tracks[count++]=current;
        }
    }
    CNAssetInfo *info=nil;
    for (NSUInteger i=0;i<count && !info;++i) {
        TrackDescription video=tracks[i];
        if (video.handler!='vide' || !video.map)continue;
        TrackDescription depth={0},metadata={0};
        for (NSUInteger j=0;j<count;++j) {
            TrackDescription entry=tracks[j];
            if (entry.identifier==video.map && entry.handler=='auxv' && entry.codec=='dish')depth=entry;
            if (entry.handler=='meta' && entry.codec=='mebx' && describesVideo(fd,entry,video.identifier))metadata=entry;
        }
        if (!depth.identifier || !metadata.identifier)continue;
        AVAssetTrack *videoTrack=[asset trackWithTrackID:video.identifier];
        AVAssetTrack *depthTrack=[asset trackWithTrackID:depth.identifier];
        AVAssetTrack *metadataTrack=[asset trackWithTrackID:metadata.identifier];
        AVSampleCursor *metadataCursor=[metadataTrack makeSampleCursorAtFirstSampleInDecodeOrder];
        CMFormatDescriptionRef format=[metadataCursor copyCurrentSampleFormatDescription];
        NSArray *keys=(NSArray *)CMMetadataFormatDescriptionGetIdentifiers(format);
        BOOL cinematic=[keys containsObject:@"mdta/com.apple.quicktime.cinematic-video.cinematography"] &&
                       [keys containsObject:@"mdta/com.apple.quicktime.cinematic-video.rendering"];
        CFRelease(format);
        NSInteger version=0;
        float fNumber=0;
        if (!videoTrack || !depthTrack || !metadataTrack || !cinematic ||
            !globalCinematicProperties(asset,&version,&fNumber))continue;
        CMTimeRange overlap=CMTimeRangeGetIntersection(videoTrack.timeRange,metadataTrack.timeRange);
        overlap=CMTimeRangeGetIntersection(overlap,depthTrack.timeRange);
        if (!CNFiniteTime(overlap.start) || !CNFiniteTime(overlap.duration) || CMTimeCompare(overlap.duration,kCMTimeZero)<=0)continue;
        info=[[[self alloc] init] autorelease];
        info->_asset=[asset retain];
        info->_cinematicVideoTrack=[videoTrack retain];
        info->_cinematicDisparityTrack=[depthTrack retain];
        info->_cinematicMetadataTrack=[metadataTrack retain];
        info->_timeRange=overlap;
        info->_naturalSize=video.dimensions;
        info->_preferredTransform=video.transform;
        info->_renderingVersion=version;
        info->_recordedFNumber=fNumber;
    }
    close(fd);
    if (!info && error) {
        BOOL ordinary=[(AVURLAsset *)asset mineTrackInventory]==MineAVAssetTrackInventoryOrdinaryMovie;
        *error=assetError(ordinary ? ENODATA : ENOTSUP,ordinary ? @"The movie has no Cinematic metadata track."
                                                              : @"The asset does not provide a supported Cinematic track layout.");
    }
    return info;
}

- (NSInteger)mineRenderingVersion { return _renderingVersion; }
- (float)mineRecordedFNumber { return _recordedFNumber; }
- (AVAssetTrack *)frameTimingTrack { return _cinematicVideoTrack; }
- (NSArray *)allCinematicTracks { return _cinematicVideoTrack ? @[_cinematicVideoTrack,_cinematicDisparityTrack,_cinematicMetadataTrack] : @[]; }
- (NSArray *)sampleDataTrackIDs { return _cinematicMetadataTrack ? @[@(_cinematicMetadataTrack.trackID)] : @[]; }
- (CGSize)preferredSize {
    CGRect transformed=CGRectApplyAffineTransform(CGRectMake(0,0,_naturalSize.width,_naturalSize.height),_preferredTransform);
    return transformed.size;
}
- (void)dealloc {
    [_asset release];[_cinematicVideoTrack release];
    [_cinematicDisparityTrack release];[_cinematicMetadataTrack release];[super dealloc];
}

+ (void)loadFromAsset:(AVAsset *)asset
    completionHandler:(void (^)(CNAssetInfo *, NSError *))completionHandler {
    if (!completionHandler) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error=nil;
            CNAssetInfo *info=[self mineInfoWithAsset:asset error:&error];
            completionHandler(info,error);
        }
    });
}

@end
