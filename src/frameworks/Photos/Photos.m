/* SPDX-License-Identifier: MIT -- original local-directory PhotoKit implementation. */
#import <Photos/Photos.h>
#import <AppKit/NSImage.h>
#import <AVFoundation/AVAsset.h>
#include <dispatch/dispatch.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const PHImageErrorKey=@"PHImageErrorKey", *const PHImageFileURLKey=@"PHImageFileURLKey",
    *const PHImageCancelledKey=@"PHImageCancelledKey", *const PHAssetPropertySetGridMetadata=@"PHAssetPropertySetGridMetadata";
const CGSize PHImageManagerMaximumSize={DBL_MAX,DBL_MAX};

static NSError *fileError(int code) {
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
}

static NSString *configuredPath(void) {
    const char *path=getenv("MINE_PHOTOS_DIRECTORY");
    if (!path || path[0]!='/') return nil;
    NSString *value=[NSString stringWithUTF8String:path];
    NSString *ext=value.pathExtension.lowercaseString;
    return ([ext isEqual:@"photoslibrary"] || [ext isEqual:@"photolibrary"]) ? nil : value;
}

@interface MinePhotoRoot : NSObject {
@public NSString *path; dev_t device; ino_t inode;
}
@end
@implementation MinePhotoRoot
- (void)dealloc { [path release]; [super dealloc]; }
@end

static int openRoot(NSString *path, struct stat *st) {
    if (!path.length) { errno=EACCES; return -1; }
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if (fd<0) return -1;
    if (fstat(fd,st)) { int code=errno; close(fd); errno=code; return -1; }
    return fd;
}

static int openBeneath(MinePhotoRoot *root, NSString *relative) {
    struct stat st;
    if (!root || ![root->path isEqual:configuredPath()]) { errno=EACCES; return -1; }
    int fd=openRoot(root->path,&st);
    if (fd<0) return -1;
    if (st.st_dev!=root->device || st.st_ino!=root->inode) { close(fd); errno=EACCES; return -1; }
    NSArray *parts=[relative componentsSeparatedByString:@"/"];
    for (NSUInteger i=0;i<parts.count;i++) {
        NSString *part=[parts objectAtIndex:i];
        if (!part.length || [part isEqual:@"."] || [part isEqual:@".."]) { close(fd); errno=EINVAL; return -1; }
        int flags=O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK;
        if (i+1<parts.count) flags|=O_DIRECTORY;
        int child=openat(fd,part.fileSystemRepresentation,flags);
        int code=errno; close(fd);
        if (child<0) { errno=code; return -1; }
        fd=child;
    }
    return fd;
}

@interface PHObject () { NSString *_localIdentifier; }
- (instancetype)mineInitWithIdentifier:(NSString *)identity;
@end
@implementation PHObject
@synthesize localIdentifier=_localIdentifier;
- (instancetype)mineInitWithIdentifier:(NSString *)identity {
    if ((self=[super init])) _localIdentifier=[identity copy];
    return self;
}
- (NSUInteger)hash { return _localIdentifier ? _localIdentifier.hash : [super hash]; }
- (BOOL)isEqual:(id)object {
    return object==self || ([object isKindOfClass:self.class] && [_localIdentifier isEqual:[object localIdentifier]]);
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_localIdentifier release]; [super dealloc]; }
@end

static NSString *identity(MinePhotoRoot *root, NSString *kind, NSString *relative) {
    return [NSString stringWithFormat:@"mine-photos:%u:%llu:%@:%@",(unsigned)root->device,
        (unsigned long long)root->inode,kind,relative];
}

@implementation PHFetchOptions {
    NSArray *_sets;
}
- (void)addFetchPropertySets:(NSArray<NSString *> *)sets {
    NSArray *next=_sets ? [_sets arrayByAddingObjectsFromArray:sets] : sets;
    next=[next copy]; [_sets release]; _sets=next;
}
- (BOOL)mineNeedsGridMetadata { return [_sets containsObject:PHAssetPropertySetGridMetadata]; }
- (id)copyWithZone:(NSZone *)zone {
    PHFetchOptions *copy=[[PHFetchOptions alloc] init];
    copy.predicate=self.predicate; copy.sortDescriptors=self.sortDescriptors; copy.fetchLimit=self.fetchLimit;
    copy.includeHiddenAssets=self.includeHiddenAssets; copy.includeAllBurstAssets=self.includeAllBurstAssets;
    copy.wantsIncrementalChangeDetails=self.wantsIncrementalChangeDetails;
    [copy addFetchPropertySets:_sets];
    return copy;
}
- (void)dealloc { [_predicate release]; [_sortDescriptors release]; [_sets release]; [super dealloc]; }
@end

@interface PHFetchResult ()
- (instancetype)mineInitWithObjects:(NSArray *)objects;
@end
@implementation PHFetchResult { NSArray *_objects; }
- (instancetype)mineInitWithObjects:(NSArray *)objects {
    if ((self=[super init])) _objects=[objects copy];
    return self;
}
- (NSUInteger)count { return _objects.count; }
- (id)firstObject { return _objects.firstObject; }
- (id)lastObject { return _objects.lastObject; }
- (id)objectAtIndex:(NSUInteger)index { return [_objects objectAtIndex:index]; }
- (id)objectAtIndexedSubscript:(NSUInteger)index { return [_objects objectAtIndex:index]; }
- (NSUInteger)indexOfObject:(id)object { return [_objects indexOfObject:object]; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)indexes { return [_objects objectsAtIndexes:indexes]; }
- (void)enumerateObjectsUsingBlock:(void (^)(id,NSUInteger,BOOL *))block { [_objects enumerateObjectsUsingBlock:block]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id *)objects count:(NSUInteger)count {
    return [_objects countByEnumeratingWithState:state objects:objects count:count];
}
- (NSUInteger)countOfAssetsWithMediaType:(PHAssetMediaType)type {
    NSUInteger count=0;
    for (id obj in _objects) if ([obj isKindOfClass:PHAsset.class] && [obj mediaType]==type) count++;
    return count;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_objects release]; [super dealloc]; }
@end

@interface PHFetchOptions (MineGrid)
- (BOOL)mineNeedsGridMetadata;
@end
static PHFetchResult *result(NSArray *objects, PHFetchOptions *options) {
    if (options.predicate) objects=[objects filteredArrayUsingPredicate:options.predicate];
    if (options.sortDescriptors.count) objects=[objects sortedArrayUsingDescriptors:options.sortDescriptors];
    if (options.fetchLimit && objects.count>options.fetchLimit)
        objects=[objects subarrayWithRange:NSMakeRange(0,options.fetchLimit)];
    if ([options mineNeedsGridMetadata])
        for (id obj in objects) if ([obj isKindOfClass:PHAsset.class]) [obj fetchPropertySetsIfNeeded];
    return [[[PHFetchResult alloc] mineInitWithObjects:objects ?: @[]] autorelease];
}

@interface AVURLAsset (MineDescriptor)
- (instancetype)mineInitWithURL:(NSURL *)url descriptor:(int)fd;
@end

@interface PHAsset () {
@public MinePhotoRoot *_root;
    NSString *_relative, *_uti;
    struct stat _file;
@private CGSize _pixels;
    NSTimeInterval _seconds;
    BOOL _hasMetadata;
}
- (instancetype)mineInitWithRoot:(MinePhotoRoot *)root relative:(NSString *)relative
    type:(PHAssetMediaType)type uti:(NSString *)uti stat:(const struct stat *)st;
- (int)mineOpen;
- (NSURL *)mineFileURL;
@end

static NSData *readImageData(int fd, off_t length, NSError **error) {
    if (length<=0 || length>128*1024*1024) { if(error)*error=fileError(EFBIG); return nil; }
    size_t count=(size_t)length, done=0;
    void *bytes=malloc(count);
    if (!bytes) { if(error)*error=fileError(ENOMEM); return nil; }
    while (done<count) {
        ssize_t got=read(fd,(char *)bytes+done,count-done);
        if (got<0 && errno==EINTR) continue;
        if (got<=0) { int code=got<0?errno:EIO; free(bytes); if(error)*error=fileError(code); return nil; }
        done+=got;
    }
    return [[[NSData alloc] initWithBytesNoCopy:bytes length:count freeWhenDone:YES] autorelease];
}

@implementation PHAsset
@synthesize mediaType=_mediaType, creationDate=_creationDate, modificationDate=_modificationDate;
- (instancetype)mineInitWithRoot:(MinePhotoRoot *)root relative:(NSString *)relative
    type:(PHAssetMediaType)type uti:(NSString *)uti stat:(const struct stat *)st {
    if (!(self=[super mineInitWithIdentifier:identity(root,@"asset",relative)])) return nil;
    _root=[root retain]; _relative=[relative copy]; _uti=[uti copy]; _file=*st; _mediaType=type;
    double modified=st->st_mtimespec.tv_sec+st->st_mtimespec.tv_nsec/1e9;
    double created=st->st_birthtimespec.tv_sec+st->st_birthtimespec.tv_nsec/1e9;
    _modificationDate=[[NSDate dateWithTimeIntervalSince1970:modified] retain];
    _creationDate=[[NSDate dateWithTimeIntervalSince1970:created ? created : modified] retain];
    return self;
}
- (int)mineOpen {
    int fd=openBeneath(_root,_relative);
    if (fd<0) return -1;
    struct stat now;
    if (fstat(fd,&now)) { int code=errno; close(fd); errno=code; return -1; }
    if (!S_ISREG(now.st_mode) || now.st_dev!=_file.st_dev || now.st_ino!=_file.st_ino ||
        now.st_size!=_file.st_size || now.st_mtimespec.tv_sec!=_file.st_mtimespec.tv_sec ||
        now.st_mtimespec.tv_nsec!=_file.st_mtimespec.tv_nsec) {
        close(fd); errno=ENOENT; return -1;
    }
    return fd;
}
- (NSURL *)mineFileURL { return [NSURL fileURLWithPath:[_root->path stringByAppendingPathComponent:_relative]]; }
- (void)fetchPropertySetsIfNeeded {
    @synchronized (self) {
        if (_hasMetadata) return;
        _hasMetadata=YES;
        int fd=[self mineOpen];
        if (fd<0) return;
        @autoreleasepool {
            if (_mediaType==PHAssetMediaTypeImage) {
                NSData *data=readImageData(fd,_file.st_size,NULL);
                NSImage *image=data ? [[[NSImage alloc] initWithData:data] autorelease] : nil;
                if (image.isValid) _pixels=image.size;
            } else {
                AVURLAsset *movie=[[[AVURLAsset alloc] mineInitWithURL:self.mineFileURL descriptor:fd] autorelease];
                if (movie) { _pixels=movie.naturalSize; CMTime duration=movie.duration; _seconds=(double)duration.value/duration.timescale; }
            }
        }
        close(fd);
    }
}
- (NSUInteger)pixelWidth { [self fetchPropertySetsIfNeeded]; return (NSUInteger)_pixels.width; }
- (NSUInteger)pixelHeight { [self fetchPropertySetsIfNeeded]; return (NSUInteger)_pixels.height; }
- (NSTimeInterval)duration { [self fetchPropertySetsIfNeeded]; return _seconds; }
- (NSUInteger)mediaSubtypes { return 0; } // Flat originals have no paired/edited variants.
- (BOOL)isFavorite { return NO; }         // No favorites database is opened.
- (BOOL)isHidden { return NO; }           // Hidden entries are outside the scan.
- (void)dealloc {
    [_root release]; [_relative release]; [_uti release]; [_creationDate release]; [_modificationDate release];
    [super dealloc];
}
@end

@interface PHCollection () {
@public NSString *_relative, *_localizedTitle;
}
- (instancetype)mineInitWithRoot:(MinePhotoRoot *)root kind:(NSString *)kind relative:(NSString *)relative
                            title:(NSString *)title;
@end
@implementation PHCollection
@synthesize localizedTitle=_localizedTitle;
- (instancetype)mineInitWithRoot:(MinePhotoRoot *)root kind:(NSString *)kind relative:(NSString *)relative title:(NSString *)title {
    if ((self=[super mineInitWithIdentifier:identity(root,kind,relative)])) {
        _relative=[relative copy]; _localizedTitle=[title copy];
    }
    return self;
}
- (void)dealloc { [_relative release]; [_localizedTitle release]; [super dealloc]; }
@end

@interface PHAssetCollection () {
@public NSArray *_members; BOOL _smart;
}
- (void)mineSetAssets:(NSArray *)assets smart:(BOOL)smart;
@end
@implementation PHAssetCollection
- (void)mineSetAssets:(NSArray *)assets smart:(BOOL)smart { _members=[assets copy]; _smart=smart; }
- (PHAssetCollectionType)assetCollectionType { return _smart?PHAssetCollectionTypeSmartAlbum:PHAssetCollectionTypeAlbum; }
- (PHAssetCollectionSubtype)assetCollectionSubtype { return _smart?PHAssetCollectionSubtypeSmartAlbumUserLibrary:PHAssetCollectionSubtypeAlbumRegular; }
- (NSUInteger)estimatedAssetCount { return _members.count; }
- (NSDate *)startDate {
    NSDate *earliest=nil;
    for (PHAsset *asset in _members) earliest=earliest?[earliest earlierDate:asset.creationDate]:asset.creationDate;
    return earliest;
}
- (NSDate *)endDate {
    NSDate *latest=nil;
    for (PHAsset *asset in _members) latest=latest?[latest laterDate:asset.creationDate]:asset.creationDate;
    return latest;
}
- (void)dealloc { [_members release]; [super dealloc]; }
@end

@interface PHCollectionList () { @public NSArray *_children; }
- (void)mineSetChildren:(NSArray *)children;
@end
@implementation PHCollectionList
- (void)mineSetChildren:(NSArray *)children { _children=[children copy]; }
- (PHCollectionListType)collectionListType { return PHCollectionListTypeFolder; }
- (PHCollectionListSubtype)collectionListSubtype { return PHCollectionListSubtypeRegularFolder; }
- (void)dealloc { [_children release]; [super dealloc]; }
@end

@interface MinePhotoSnapshot : NSObject {
@public NSMutableArray *assets, *albums, *folders;
    NSArray *topLevel;
    NSUInteger directoriesVisited;
}
@end
@implementation MinePhotoSnapshot
- (instancetype)init {
    if ((self=[super init])) { assets=[NSMutableArray new]; albums=[NSMutableArray new]; folders=[NSMutableArray new]; }
    return self;
}
- (void)dealloc { [assets release]; [albums release]; [folders release]; [topLevel release]; [super dealloc]; }
@end

static NSString *formatForName(NSString *name, PHAssetMediaType *type) {
    NSString *ext=name.pathExtension.lowercaseString;
    *type=PHAssetMediaTypeImage;
    if ([ext isEqual:@"png"]) return @"public.png";
    if ([ext isEqual:@"jpg"] || [ext isEqual:@"jpeg"]) return @"public.jpeg";
    if ([ext isEqual:@"tiff"] || [ext isEqual:@"tif"]) return @"public.tiff";
    if ([ext isEqual:@"gif"]) return @"com.compuserve.gif";
    if ([ext isEqual:@"bmp"]) return @"com.microsoft.bmp";
    *type=PHAssetMediaTypeVideo;
    if ([ext isEqual:@"mov"]) return @"com.apple.quicktime-movie";
    if ([ext isEqual:@"mp4"] || [ext isEqual:@"m4v"]) return @"public.mpeg-4";
    return nil;
}

static NSArray *scanDirectory(MinePhotoRoot *root, int fd, NSString *relative,
                              MinePhotoSnapshot *snapshot, unsigned depth) {
    enum {maxDepth=16, maxAssets=50000, maxDirectories=4096};
    NSMutableArray *direct=[NSMutableArray array], *collections=[NSMutableArray array];
    int duplicate=dup(fd);
    DIR *stream=duplicate<0?NULL:fdopendir(duplicate);
    if (!stream) { if(duplicate>=0)close(duplicate); return @[]; }
    struct dirent *entry;
    snapshot->directoriesVisited++;
    while (snapshot->assets.count<maxAssets && (entry=readdir(stream))) {
        if (entry->d_name[0]=='.') continue;
        NSString *name=[NSString stringWithUTF8String:entry->d_name];
        if (!name.length) continue;
        struct stat st;
        if (fstatat(fd,entry->d_name,&st,AT_SYMLINK_NOFOLLOW)) continue;
        NSString *rel=relative.length?[relative stringByAppendingPathComponent:name]:name;
        if (S_ISDIR(st.st_mode)) {
            NSString *ext=name.pathExtension.lowercaseString;
            if (depth>=maxDepth || snapshot->directoriesVisited>=maxDirectories ||
                [@[@"photoslibrary",@"photolibrary",@"app",@"bundle"] containsObject:ext]) continue;
            int child=openat(fd,entry->d_name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
            if (child<0) continue;
            NSArray *content=scanDirectory(root,child,rel,snapshot,depth+1);
            close(child);
            if (content.count) {
                PHCollectionList *folder=[[[PHCollectionList alloc] mineInitWithRoot:root kind:@"folder"
                    relative:rel title:name] autorelease];
                [folder mineSetChildren:content];
                [snapshot->folders addObject:folder]; [collections addObject:folder];
            }
        } else if (S_ISREG(st.st_mode)) {
            PHAssetMediaType type;
            NSString *uti=formatForName(name,&type);
            if (!uti) continue;
            PHAsset *asset=[[[PHAsset alloc] mineInitWithRoot:root relative:rel type:type uti:uti stat:&st] autorelease];
            if(asset) { [direct addObject:asset]; [snapshot->assets addObject:asset]; }
        }
    }
    closedir(stream);
    if (direct.count) {
        NSString *title=relative.length?relative.lastPathComponent:@"Local Photos";
        PHAssetCollection *album=[[[PHAssetCollection alloc] mineInitWithRoot:root kind:@"album" relative:relative
            title:title] autorelease];
        [album mineSetAssets:direct smart:NO];
        [snapshot->albums addObject:album]; [collections addObject:album];
    }
    return [collections sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"localizedTitle" ascending:YES]]];
}

static MinePhotoSnapshot *scan(void) {
    MinePhotoSnapshot *snapshot=[[[MinePhotoSnapshot alloc] init] autorelease];
    NSString *path=configuredPath();
    struct stat st;
    int fd=openRoot(path,&st);
    if (fd<0) return snapshot;
    MinePhotoRoot *root=[[[MinePhotoRoot alloc] init] autorelease];
    root->path=[path copy]; root->device=st.st_dev; root->inode=st.st_ino;
    snapshot->topLevel=[scanDirectory(root,fd,@"",snapshot,0) copy];
    close(fd);
    PHAssetCollection *library=[[[PHAssetCollection alloc] mineInitWithRoot:root kind:@"library"
        relative:@"" title:@"All Local Photos"] autorelease];
    [library mineSetAssets:snapshot->assets smart:YES];
    [snapshot->albums addObject:library];
    return snapshot;
}

static NSArray *matchingIdentifiers(NSArray *objects, NSArray *identifiers) {
    NSMutableDictionary *byIdentifier=[NSMutableDictionary dictionaryWithCapacity:objects.count];
    for (PHObject *obj in objects) [byIdentifier setObject:obj forKey:obj.localIdentifier];
    NSMutableArray *found=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    for (NSString *identifier in identifiers) {
        PHObject *obj=[byIdentifier objectForKey:identifier];
        if (obj && ![seen containsObject:identifier]) { [found addObject:obj]; [seen addObject:identifier]; }
    }
    return found;
}

@implementation PHAsset (MineQueries)
+ (PHFetchResult *)fetchAssetsWithOptions:(PHFetchOptions *)options { return result(scan()->assets,options); }
+ (PHFetchResult *)fetchAssetsWithMediaType:(PHAssetMediaType)type options:(PHFetchOptions *)options {
    NSMutableArray *found=[NSMutableArray array];
    for (PHAsset *asset in scan()->assets) if(asset.mediaType==type)[found addObject:asset];
    return result(found,options);
}
+ (PHFetchResult *)fetchAssetsWithLocalIdentifiers:(NSArray *)identifiers options:(PHFetchOptions *)options {
    return result(matchingIdentifiers(scan()->assets,identifiers),options);
}
+ (PHFetchResult *)fetchAssetsInAssetCollection:(PHAssetCollection *)collection options:(PHFetchOptions *)options {
    PHAssetCollection *fresh=matchingIdentifiers(scan()->albums,collection?@[collection.localIdentifier]:@[]).firstObject;
    return result(fresh?fresh->_members:@[],options);
}
@end

@implementation PHCollection (MineQueries)
+ (PHFetchResult *)fetchTopLevelUserCollectionsWithOptions:(PHFetchOptions *)options { return result(scan()->topLevel,options); }
+ (PHFetchResult *)fetchCollectionsInCollectionList:(PHCollectionList *)list options:(PHFetchOptions *)options {
    PHCollectionList *fresh=matchingIdentifiers(scan()->folders,list?@[list.localIdentifier]:@[]).firstObject;
    return result(fresh?fresh->_children:@[],options);
}
@end

@implementation PHAssetCollection (MineQueries)
+ (PHFetchResult *)fetchAssetCollectionsWithType:(PHAssetCollectionType)type subtype:(PHAssetCollectionSubtype)subtype
    options:(PHFetchOptions *)options {
    NSMutableArray *found=[NSMutableArray array];
    for (PHAssetCollection *album in scan()->albums)
        if(album.assetCollectionType==type && (subtype==PHAssetCollectionSubtypeAny || album.assetCollectionSubtype==subtype))
            [found addObject:album];
    return result(found,options);
}
+ (PHFetchResult *)fetchAssetCollectionsWithLocalIdentifiers:(NSArray *)identifiers options:(PHFetchOptions *)options {
    return result(matchingIdentifiers(scan()->albums,identifiers),options);
}
@end

@implementation PHCollectionList (MineQueries)
+ (PHFetchResult *)fetchCollectionListsWithType:(PHCollectionListType)type subtype:(PHCollectionListSubtype)subtype
    options:(PHFetchOptions *)options {
    BOOL match=type==PHCollectionListTypeFolder && (subtype==PHCollectionListSubtypeAny || subtype==PHCollectionListSubtypeRegularFolder);
    return result(match?scan()->folders:@[],options);
}
@end

static void background(void (^work)(void));
static ssize_t readChunk(int fd, void *bytes, size_t size);
static BOOL writeChunk(int fd, const char *bytes, size_t size);

@implementation PHAssetResourceCreationOptions
- (void)dealloc {
    [_originalFilename release];
    [_uniformTypeIdentifier release];
    [super dealloc];
}
@end

@implementation PHAssetChangeRequest
@end

@interface PHAssetCreationRequest () {
@public
    NSString *filename;
    NSURL *source;
    NSData *contents;
    int errorCode;
}
- (void)mineAddResource:(PHAssetResourceType)type fileURL:(NSURL *)url data:(NSData *)data
                options:(PHAssetResourceCreationOptions *)options;
@end

static _Thread_local NSMutableArray *currentPhotoChanges;

@implementation PHAssetCreationRequest
+ (instancetype)creationRequestForAsset {
    if (!currentPhotoChanges)
        [NSException raise:NSInternalInconsistencyException format:@"A photo library change block is required."];
    PHAssetCreationRequest *request = [[[self alloc] init] autorelease];
    [currentPhotoChanges addObject:request];
    return request;
}
+ (BOOL)supportsAssetResourceTypes:(NSArray<NSNumber *> *)types {
    if (types.count != 1) return NO;
    NSInteger type = types.firstObject.integerValue;
    return type == PHAssetResourceTypePhoto || type == PHAssetResourceTypeVideo;
}
- (void)mineAddResource:(PHAssetResourceType)type fileURL:(NSURL *)url data:(NSData *)data
                options:(PHAssetResourceCreationOptions *)options {
    if (![currentPhotoChanges containsObject:self])
        [NSException raise:NSInternalInconsistencyException format:@"The photo library change request is inactive."];
    if (errorCode) return;
    if (source || contents || options.shouldMoveFile) { errorCode = ENOTSUP; return; }
    if ((!url.isFileURL && !data.length) || (url && !url.path.length)) { errorCode = EINVAL; return; }

    NSString *name = options.originalFilename ?: url.lastPathComponent;
    if (!name) name = type == PHAssetResourceTypePhoto ? @"Photo.jpg" : @"Video.mov";
    const char *leaf = name.fileSystemRepresentation;
    PHAssetMediaType media;
    NSString *format = formatForName(name, &media);
    if (!leaf || !name.length || leaf[0] == '.' || strchr(leaf, '/') ||
        strlen(leaf) != [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] || !format ||
        (options.uniformTypeIdentifier && ![format isEqualToString:options.uniformTypeIdentifier]) ||
        !((type == PHAssetResourceTypePhoto && media == PHAssetMediaTypeImage) ||
          (type == PHAssetResourceTypeVideo && media == PHAssetMediaTypeVideo))) {
        errorCode = EINVAL;
        return;
    }
    filename = [name copy];
    source = [url copy];
    contents = [data copy];
}
- (void)addResourceWithType:(PHAssetResourceType)type fileURL:(NSURL *)url
                    options:(PHAssetResourceCreationOptions *)options {
    [self mineAddResource:type fileURL:url data:nil options:options];
}
- (void)addResourceWithType:(PHAssetResourceType)type data:(NSData *)data
                    options:(PHAssetResourceCreationOptions *)options {
    [self mineAddResource:type fileURL:nil data:data options:options];
}
- (void)dealloc {
    [filename release];
    [source release];
    [contents release];
    [super dealloc];
}
@end

static int importPhotoResource(int directory, PHAssetCreationRequest *request) {
    int input = -1;
    if (request->source) {
        input = open(request->source.path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
        if (input < 0) return errno;
        struct stat info;
        int status = fstat(input, &info);
        if (status || !S_ISREG(info.st_mode) || !info.st_size) {
            int error = status ? errno : EINVAL;
            close(input);
            return error;
        }
    }
    int output = openat(directory, request->filename.fileSystemRepresentation,
                        O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    int error = output < 0 ? errno : 0;
    if (!error && request->contents) {
        if (!writeChunk(output, request->contents.bytes, request->contents.length)) error = errno;
    } else if (!error) {
        char bytes[65536];
        for (;;) {
            ssize_t count = readChunk(input, bytes, sizeof(bytes));
            if (count <= 0) { if (count < 0) error = errno; break; }
            if (!writeChunk(output, bytes, (size_t)count)) { error = errno; break; }
        }
    }
    if (input >= 0) close(input);
    if (output >= 0) {
        if (!error && fsync(output)) error = errno;
        if (close(output) && !error) error = errno;
        if (error) unlinkat(directory, request->filename.fileSystemRepresentation, 0);
    }
    return error;
}

static int commitPhotoImports(NSString *path, NSArray *requests) {
    if (!requests.count) return 0;
    for (PHAssetCreationRequest *request in requests) {
        if (request->errorCode) return request->errorCode;
        if (!request->filename) return EINVAL;
    }
    struct stat info;
    int root = openRoot(path, &info);
    if (root < 0) return errno;

    // Existing library scans ignore hidden directories. Rename the whole batch
    // after every resource is complete so no scan can see a partial import.
    NSString *name = [@"Import-" stringByAppendingString:[NSUUID UUID].UUIDString];
    const char *destination = name.fileSystemRepresentation;
    const char *temporary = [@"." stringByAppendingString:name].fileSystemRepresentation;
    if (mkdirat(root, temporary, 0700)) { int error = errno; close(root); return error; }
    int directory = openat(root, temporary, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int error = directory < 0 ? errno : 0;
    NSUInteger completed = 0;
    for (; !error && completed < requests.count; ++completed) {
        error = importPhotoResource(directory, requests[completed]);
        if (error) break;
    }
    if (!error && renameatx_np(root, temporary, root, destination, RENAME_EXCL)) error = errno;
    if (error && directory >= 0) {
        for (NSUInteger i = 0; i < completed; ++i) {
            PHAssetCreationRequest *request = requests[i];
            unlinkat(directory, request->filename.fileSystemRepresentation, 0);
        }
    }
    if (directory >= 0) close(directory);
    if (error) unlinkat(root, temporary, AT_REMOVEDIR);
    close(root);
    return error;
}

@implementation PHPhotoLibrary
+ (instancetype)sharedPhotoLibrary {
    static PHPhotoLibrary *library; static dispatch_once_t once;
    dispatch_once(&once,^{ library=[[PHPhotoLibrary alloc] init]; }); return (id)library;
}
+ (PHAuthorizationStatus)authorizationStatus { return [self authorizationStatusForAccessLevel:PHAccessLevelReadWrite]; }
+ (PHAuthorizationStatus)authorizationStatusForAccessLevel:(PHAccessLevel)level {
    if (level!=PHAccessLevelReadWrite && level!=PHAccessLevelAddOnly) return PHAuthorizationStatusDenied;
    struct stat st;
    int fd=openRoot(configuredPath(),&st);
    if (fd<0) return PHAuthorizationStatusDenied;
    BOOL allowed = level==PHAccessLevelReadWrite || faccessat(fd, ".", W_OK | X_OK, 0)==0;
    close(fd);
    return allowed ? PHAuthorizationStatusAuthorized : PHAuthorizationStatusDenied;
}
+ (void)requestAuthorization:(void (^)(PHAuthorizationStatus))handler {
    [self requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:handler];
}
+ (void)requestAuthorizationForAccessLevel:(PHAccessLevel)level handler:(void (^)(PHAuthorizationStatus))handler {
    if (!handler) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        @autoreleasepool { handler([self authorizationStatusForAccessLevel:level]); }
    });
}
- (NSArray *)cloudIdentifiersForLocalIdentifiers:(NSArray<NSString *> *)identifiers {
    return @[]; // A directory-only source contains no cloud identifiers.
}
- (BOOL)performChangesAndWait:(void (^)(void))changes error:(NSError **)error {
    if (error) *error = nil;
    NSString *path = configuredPath();
    int code = !changes || currentPhotoChanges ? EINVAL : !path ? EACCES : 0;
    if (!code) {
        NSMutableArray *requests = [NSMutableArray array];
        currentPhotoChanges = requests;
        @try { changes(); }
        @finally { currentPhotoChanges = nil; }
        code = commitPhotoImports(path, requests);
    }
    if (code && error) *error = fileError(code);
    return !code;
}
- (void)performChanges:(void (^)(void))changes completionHandler:(void (^)(BOOL, NSError *))handler {
    background(^{
        NSError *error = nil;
        BOOL success = NO;
        @try { success = [self performChangesAndWait:changes error:&error]; }
        @catch (NSException *exception) { error = fileError(EINVAL); }
        if (handler) handler(success, error);
    });
}
@end

@interface PHAssetResource () { @public PHAsset *_asset; }
- (instancetype)mineInitWithAsset:(PHAsset *)asset;
@end
@implementation PHAssetResource
- (instancetype)mineInitWithAsset:(PHAsset *)asset {
    if ((self=[super init])) _asset=[asset retain];
    return self;
}
+ (NSArray *)assetResourcesForAsset:(PHAsset *)asset {
    if (![asset isKindOfClass:PHAsset.class] || !asset->_relative) return @[];
    return @[[[[self alloc] mineInitWithAsset:asset] autorelease]];
}
- (PHAssetResourceType)type { return _asset.mediaType==PHAssetMediaTypeVideo?PHAssetResourceTypeVideo:PHAssetResourceTypePhoto; }
- (NSString *)originalFilename { return _asset ? _asset->_relative.lastPathComponent : nil; }
- (NSString *)uniformTypeIdentifier { return _asset ? _asset->_uti : nil; }
- (NSString *)assetLocalIdentifier { return _asset.localIdentifier; }
- (unsigned long long)fileSize { return _asset ? (unsigned long long)_asset->_file.st_size : 0; }
- (void)dealloc { [_asset release]; [super dealloc]; }
@end

@implementation PHImageRequestOptions
- (id)copyWithZone:(NSZone *)zone {
    PHImageRequestOptions *copy=[[PHImageRequestOptions alloc] init];
    copy.version=self.version; copy.deliveryMode=self.deliveryMode; copy.resizeMode=self.resizeMode;
    copy.synchronous=self.synchronous; copy.networkAccessAllowed=self.networkAccessAllowed;
    copy.progressHandler=self.progressHandler; return copy;
}
- (void)dealloc { [_progressHandler release]; [super dealloc]; }
@end
@implementation PHVideoRequestOptions
- (id)copyWithZone:(NSZone *)zone {
    PHVideoRequestOptions *copy=[[PHVideoRequestOptions alloc] init];
    copy.version=self.version; copy.deliveryMode=self.deliveryMode;
    copy.networkAccessAllowed=self.networkAccessAllowed; copy.progressHandler=self.progressHandler;
    return copy;
}
- (void)dealloc { [_progressHandler release]; [super dealloc]; }
@end
@implementation PHAssetResourceRequestOptions
- (void)dealloc { [_progressHandler release]; [super dealloc]; }
@end

@interface MinePhotoRequest : NSObject { @public int32_t number; BOOL cancelled; }
@end
@implementation MinePhotoRequest @end
static NSMutableDictionary *requests(void) {
    static NSMutableDictionary *table; static dispatch_once_t once;
    dispatch_once(&once,^{ table=[NSMutableDictionary new]; });
    return table;
}
static MinePhotoRequest *newRequest(void) {
    static int32_t next;
    MinePhotoRequest *ticket=[[[MinePhotoRequest alloc] init] autorelease];
    NSMutableDictionary *table=requests();
    @synchronized (table) {
        do { next=next==INT32_MAX?1:next+1; } while ([table objectForKey:@(next)]);
        ticket->number=next;
        [table setObject:ticket forKey:@(next)];
    }
    return ticket;
}
static void cancelRequest(int32_t number) {
    NSMutableDictionary *table=requests();
    @synchronized (table) {
        MinePhotoRequest *ticket=[table objectForKey:@(number)];
        if(ticket)ticket->cancelled=YES;
    }
}
static BOOL wasCancelled(MinePhotoRequest *ticket) {
    @synchronized (requests()) { return ticket->cancelled; }
}
static BOOL finishRequest(MinePhotoRequest *ticket) {
    NSMutableDictionary *table=requests();
    @synchronized (table) {
        [table removeObjectForKey:@(ticket->number)];
        return ticket->cancelled;
    }
}
static void background(void (^work)(void)) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        @autoreleasepool { work(); }
    });
}

static BOOL validTarget(CGSize size) {
    if (size.width==DBL_MAX && size.height==DBL_MAX) return YES;
    return isfinite(size.width) && isfinite(size.height) && size.width>0 && size.height>0 &&
           size.width<=8192 && size.height<=8192 && size.width*size.height<=16777216;
}

static NSImage *scaledImage(NSImage *original, CGSize target, PHImageContentMode mode) {
    if (target.width==DBL_MAX || NSEqualSizes(original.size,target)) return original;
    CGFloat x=target.width/original.size.width, y=target.height/original.size.height;
    CGFloat scale=mode==PHImageContentModeAspectFill?fmax(x,y):fmin(x,y);
    CGSize drawn=NSMakeSize(original.size.width*scale,original.size.height*scale);
    CGSize canvas=mode==PHImageContentModeAspectFill?target:drawn;
    NSImage *thumbnail=[[[NSImage alloc] initWithSize:canvas] autorelease];
    [thumbnail lockFocus];
    @try {
        [original drawInRect:NSMakeRect((canvas.width-drawn.width)/2,(canvas.height-drawn.height)/2,
                                        drawn.width,drawn.height)];
    } @finally { [thumbnail unlockFocus]; }
    return thumbnail;
}

@interface PHImageManager (MineCache)
- (NSImage *)mineCachedImage:(NSString *)key;
- (void)mineStoreImage:(NSImage *)image forKey:(NSString *)key;
@end

static NSString *imageKey(PHAsset *asset, CGSize target, PHImageContentMode mode) {
    const struct stat *s=&asset->_file;
    return [NSString stringWithFormat:@"%@:%llu:%lld:%lld:%g:%g:%ld",asset.localIdentifier,
        (unsigned long long)s->st_ino,(long long)s->st_mtimespec.tv_sec,
        (long long)s->st_mtimespec.tv_nsec,target.width,target.height,(long)mode];
}

@implementation PHImageManager
+ (instancetype)defaultManager {
    static PHImageManager *manager; static dispatch_once_t once;
    dispatch_once(&once,^{ manager=[[PHImageManager alloc] init]; }); return (id)manager;
}
- (NSImage *)mineCachedImage:(NSString *)key { return nil; }
- (void)mineStoreImage:(NSImage *)image forKey:(NSString *)key {}
- (PHImageRequestID)requestImageForAsset:(PHAsset *)asset targetSize:(CGSize)target
    contentMode:(PHImageContentMode)mode options:(PHImageRequestOptions *)options
    resultHandler:(void (^)(NSImage *,NSDictionary *))handler {
    if(!handler)return 0;
    MinePhotoRequest *ticket=newRequest();
    PHImageRequestOptions *settings=[[options copy] autorelease];
    void (^work)(void)=^{
        NSImage *output=nil;
        NSError *error=nil;
        if (![asset isKindOfClass:PHAsset.class] || !validTarget(target) ||
            (mode!=PHImageContentModeAspectFit && mode!=PHImageContentModeAspectFill)) error=fileError(EINVAL);
        else if (asset.mediaType!=PHAssetMediaTypeImage) error=fileError(ENOTSUP);
        else if (!wasCancelled(ticket)) {
            int fd=[asset mineOpen];
            if (fd<0) error=fileError(errno);
            else {
                NSString *key=target.width<=1024 && target.height<=1024?imageKey(asset,target,mode):nil;
                if (key) output=[self mineCachedImage:key];
                if (!output) {
                    NSData *bytes=readImageData(fd,asset->_file.st_size,&error);
                    NSImage *decoded=bytes?[[[NSImage alloc] initWithData:bytes] autorelease]:nil;
                    if (decoded.isValid) output=scaledImage(decoded,target,mode);
                    if(output && key)[self mineStoreImage:output forKey:key];
                    if(!output && !error)error=fileError(EINVAL);
                }
                close(fd);
            }
        }
        BOOL stop=NO;
        PHAssetImageProgressHandler progress=settings.progressHandler;
        if (progress && !wasCancelled(ticket)) progress(error?0:1,error,&stop,nil);
        BOOL cancelled=finishRequest(ticket);
        if (stop || cancelled) handler(nil,@{PHImageCancelledKey:@YES,PHImageErrorKey:fileError(ECANCELED)});
        else if (error) handler(nil,@{PHImageErrorKey:error});
        else handler(output,@{PHImageFileURLKey:asset.mineFileURL});
    };
    if(settings.synchronous)work();else background(work);
    return ticket->number;
}
- (PHImageRequestID)requestAVAssetForVideo:(PHAsset *)asset options:(PHVideoRequestOptions *)options
    resultHandler:(void (^)(AVAsset *,AVAudioMix *,NSDictionary *))handler {
    if(!handler)return 0;
    MinePhotoRequest *ticket=newRequest();
    PHVideoRequestOptions *settings=[[options copy] autorelease];
    background(^{
        NSError *error=nil; AVURLAsset *movie=nil;
        if (![asset isKindOfClass:PHAsset.class] || asset.mediaType!=PHAssetMediaTypeVideo) error=fileError(EINVAL);
        else if (!wasCancelled(ticket)) {
            int fd=[asset mineOpen];
            if (fd<0)error=fileError(errno);
            else {
                movie=[[[AVURLAsset alloc] mineInitWithURL:asset.mineFileURL descriptor:fd] autorelease];
                close(fd);
                if(!movie)error=fileError(EINVAL);
            }
        }
        BOOL stop=NO;
        PHAssetImageProgressHandler progress=settings.progressHandler;
        if(progress && !wasCancelled(ticket))progress(error?0:1,error,&stop,nil);
        BOOL cancelled=finishRequest(ticket);
        if (stop || cancelled) handler(nil,nil,@{PHImageCancelledKey:@YES,PHImageErrorKey:fileError(ECANCELED)});
        else if(error)handler(nil,nil,@{PHImageErrorKey:error});
        else handler(movie,nil,@{PHImageFileURLKey:movie.URL});
    });
    return ticket->number;
}
- (void)cancelImageRequest:(PHImageRequestID)request { cancelRequest(request); }
@end

@implementation PHCachingImageManager {
    NSMutableDictionary *_images;
    NSMutableArray *_order;
}
- (instancetype)init {
    if ((self=[super init])) { _images=[NSMutableDictionary new]; _order=[NSMutableArray new]; _allowsCachingHighQualityImages=YES; }
    return self;
}
- (NSImage *)mineCachedImage:(NSString *)key {
    @synchronized (self) {
        NSImage *image=[_images objectForKey:key];
        if(image){ [_order removeObject:key]; [_order addObject:key]; }
        return [[image retain] autorelease];
    }
}
- (void)mineStoreImage:(NSImage *)image forKey:(NSString *)key {
    @synchronized (self) {
        [_images setObject:image forKey:key]; [_order removeObject:key]; [_order addObject:key];
        if(_order.count>16){ [_images removeObjectForKey:_order.firstObject]; [_order removeObjectAtIndex:0]; }
    }
}
- (void)startCachingImagesForAssets:(NSArray *)assets targetSize:(CGSize)size contentMode:(PHImageContentMode)mode
    options:(PHImageRequestOptions *)options {
    if(size.width>1024 || size.height>1024)return;
    for(PHAsset *asset in assets)
        [self requestImageForAsset:asset targetSize:size contentMode:mode options:options resultHandler:^(NSImage *image,NSDictionary *info){}];
}
- (void)stopCachingImagesForAssets:(NSArray *)assets targetSize:(CGSize)size contentMode:(PHImageContentMode)mode
    options:(PHImageRequestOptions *)options {
    @synchronized (self) {
        for(PHAsset *asset in assets) {
            NSString *key=imageKey(asset,size,mode); [_images removeObjectForKey:key]; [_order removeObject:key];
        }
    }
}
- (void)stopCachingImagesForAllAssets { @synchronized (self) { [_images removeAllObjects]; [_order removeAllObjects]; } }
- (void)dealloc { [_images release]; [_order release]; [super dealloc]; }
@end

static ssize_t readChunk(int fd, void *bytes, size_t size) {
    ssize_t n;
    do { n=read(fd,bytes,size); } while(n<0 && errno==EINTR);
    return n;
}
static int openResource(PHAssetResource *resource) {
    if(![resource isKindOfClass:PHAssetResource.class] || !resource->_asset){errno=EINVAL;return -1;}
    return [resource->_asset mineOpen];
}
static BOOL writeChunk(int fd,const char *bytes,size_t size) {
    while(size) {
        ssize_t n=write(fd,bytes,size);
        if(n<0 && errno==EINTR)continue;
        if(n<=0){if(!n)errno=EIO;return NO;}
        bytes+=n; size-=n;
    }
    return YES;
}

@implementation PHAssetResourceManager
+ (instancetype)defaultManager {
    static PHAssetResourceManager *manager; static dispatch_once_t once;
    dispatch_once(&once,^{ manager=[[PHAssetResourceManager alloc] init]; }); return (id)manager;
}
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource
    options:(PHAssetResourceRequestOptions *)options dataReceivedHandler:(void (^)(NSData *))receive
    completionHandler:(void (^)(NSError *))completion {
    if(!receive || !completion)return 0;
    MinePhotoRequest *ticket=newRequest();
    void (^progress)(double)=[[options.progressHandler copy] autorelease];
    background(^{
        int fd=openResource(resource), code=fd<0?errno:0;
        unsigned long long done=0, length=fd<0?0:resource.fileSize;
        char bytes[65536];
        if(fd>=0){
            while(!wasCancelled(ticket)){
                ssize_t n=readChunk(fd,bytes,sizeof(bytes));
                if(n<=0){if(n<0)code=errno;break;}
                done+=(unsigned long long)n;
                @autoreleasepool {
                    receive([NSData dataWithBytes:bytes length:(NSUInteger)n]);
                    if(progress && length)progress(fmin(1,(double)done/length));
                }
            }
            close(fd);
        }
        if(finishRequest(ticket))code=ECANCELED;
        else if(!code && done!=length)code=EIO;
        completion(code?fileError(code):nil);
    });
    return ticket->number;
}
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)request { cancelRequest(request); }
- (void)writeDataForAssetResource:(PHAssetResource *)resource toFile:(NSURL *)destination
    options:(PHAssetResourceRequestOptions *)options completionHandler:(void (^)(NSError *))completion {
    if(!completion)return;
    void (^progress)(double)=[[options.progressHandler copy] autorelease];
    background(^{
        if(!destination.isFileURL || !destination.path.length){completion(fileError(EINVAL));return;}
        int input=openResource(resource);
        if(input<0){completion(fileError(errno));return;}
        NSString *name=[destination.path stringByAppendingString:@".mine-photo.XXXXXX"];
        char *temporary=strdup(name.fileSystemRepresentation);
        int output=temporary?mkstemp(temporary):-1;
        int code=output<0?(temporary?errno:ENOMEM):0;
        if(output>=0){
            char bytes[65536]; unsigned long long done=0, length=resource.fileSize;
            for(;;){
                ssize_t n=readChunk(input,bytes,sizeof(bytes));
                if(n<=0){if(n<0)code=errno;break;}
                if(!writeChunk(output,bytes,(size_t)n)){code=errno;break;}
                done+=(unsigned long long)n;
                if(progress && length)progress(fmin(1,(double)done/length));
            }
            if(!code && done!=length)code=EIO;
            if(!code && fsync(output))code=errno;
            if(close(output) && !code)code=errno;
            if(!code && renamex_np(temporary,destination.path.fileSystemRepresentation,RENAME_EXCL))code=errno;
            if(code)unlink(temporary);
        }
        close(input); free(temporary);
        completion(code?fileError(code):nil);
    });
}
@end
