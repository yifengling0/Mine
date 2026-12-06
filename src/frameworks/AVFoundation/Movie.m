/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import "MineAVAssetReaderInternal.h"
#import "MineMovieTransform.h"
#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>

static BOOL child(const uint8_t *bytes,MovieAtom container,uint32_t type,MovieAtom *out) {
    for (size_t at=container.payload;at<container.end;) {
        MovieAtom atom;
        if (!movieAtomAt(bytes,at,container.end,&atom))return NO;
        if (atom.type==type) { *out=atom;return YES; }
        at=atom.end;
    }
    return NO;
}
static void store32(uint8_t *bytes,uint32_t value) {
    bytes[0]=value>>24;bytes[1]=value>>16;bytes[2]=value>>8;bytes[3]=value;
}
static NSError *movieError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
static void invalidMovieSetting(NSString *message) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:message userInfo:nil];
}
static BOOL movieURL(NSURL *url) {
    return [url isKindOfClass:NSURL.class] && url.isFileURL &&
        (!url.host.length || [url.host.lowercaseString isEqual:@"localhost"]);
}
static NSData *atomFromFile(int fd,uint64_t start,MovieBox box) {
    uint64_t length=box.end-start;
    if (length>UINT32_MAX)return nil;
    void *bytes=malloc((size_t)length);
    if (!bytes || !readAt(fd,start,bytes,(size_t)length)) { free(bytes);return nil; }
    return [NSData dataWithBytesNoCopy:bytes length:(NSUInteger)length];
}
static BOOL writeAt(int fd,NSData *data,uint64_t position) {
    const uint8_t *bytes=data.bytes;
    for (size_t offset=0;offset<data.length;) {
        ssize_t count=pwrite(fd,bytes+offset,data.length-offset,(off_t)(position+offset));
        if (count<0 && errno==EINTR)continue;
        if (count<=0)return NO;
        offset+=(size_t)count;
    }
    return YES;
}
static BOOL canEncodeTransform(CGAffineTransform value) {
    const double fields[]={value.a,value.b,value.c,value.d,value.tx,value.ty};
    for (unsigned index=0;index<6;++index)
        if (!isfinite(fields[index]) || fields[index]<-32768 || fields[index]>INT32_MAX/65536.0)return NO;
    return YES;
}
static void encodeTransform(uint8_t *matrix,CGAffineTransform value) {
    const double fields[]={value.a,value.b,value.c,value.d,value.tx,value.ty};
    const unsigned offsets[]={0,4,12,16,24,28};
    for (unsigned index=0;index<6;++index)
        store32(matrix+offsets[index],(uint32_t)(int32_t)llround(fields[index]*65536));
}
static NSString *trackType(uint32_t code) {
    if (code=='subt')return AVMediaTypeSubtitle;
    uint8_t bytes[]={code>>24,code>>16,code>>8,code};
    return [[[NSString alloc] initWithBytes:bytes length:sizeof(bytes) encoding:NSISOLatin1StringEncoding] autorelease];
}

@implementation AVMediaDataStorage {
    NSURL *_URL;
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
    if (!(self=[super init]))return nil;
    if (!movieURL(url) || (options && ![options isKindOfClass:NSDictionary.class])) {
        [self release];
        return nil;
    }
    _URL=[url copy];
    return self;
}
- (NSURL *)URL { return _URL; }
- (void)dealloc { [_URL release];[super dealloc]; }
@end

@interface AVMovieTrack () {
@protected
    __weak AVMovie *_owner;
    AVURLAsset *_source;
    AVAssetTrack *_sourceTrack;
    NSString *_type;
    CMPersistentTrackID _identifier;
    CMTimeRange _range;
    CMTimeScale _timescale,_naturalTimeScale;
    CGSize _size;
    CGAffineTransform _transform;
    float _volume;
    BOOL _enabled;
    BOOL _resolvedSource;
    size_t _trackHeader;
    AVMediaDataStorage *_mediaDataStorage;
}
- (instancetype)mineInitWithMovie:(AVMovie *)movie source:(AVURLAsset *)source atom:(MovieAtom)atom
    bytes:(const uint8_t *)bytes scale:(CMTimeScale)scale;
- (void)mineWriteTrackHeader:(uint8_t *)bytes;
@end

@implementation AVMovieTrack
@synthesize mediaDataStorage=_mediaDataStorage;
- (instancetype)mineInitWithMovie:(AVMovie *)movie source:(AVURLAsset *)source atom:(MovieAtom)atom
        bytes:(const uint8_t *)bytes scale:(CMTimeScale)scale {
    if (!(self=[super init]))return nil;
    MovieAtom header,media,mediaHeader,handler;
    if (!child(bytes,atom,'tkhd',&header) || !child(bytes,atom,'mdia',&media) ||
        !child(bytes,media,'mdhd',&mediaHeader) || !child(bytes,media,'hdlr',&handler) ||
        header.end-header.payload<84 || mediaHeader.end-mediaHeader.payload<24 || handler.end-handler.payload<12) {
        [self release];
        return nil;
    }
    const uint8_t *p=bytes+header.payload,*md=bytes+mediaHeader.payload;
    unsigned offset=p[0]==1 ? 12 : 0,mediaOffset=md[0]==1 ? 8 : 0;
    if (p[0]>1 || md[0]>1 || header.end-header.payload<84+offset || mediaHeader.end-mediaHeader.payload<24+mediaOffset) {
        [self release];
        return nil;
    }
    uint32_t identifier=big32(p+(p[0] ? 20 : 12)), natural=big32(md+12+mediaOffset);
    uint64_t duration=p[0] ? big64(p+28) : big32(p+20);
    if (!identifier || identifier>INT32_MAX || !natural || natural>INT32_MAX || duration>INT64_MAX) {
        [self release];
        return nil;
    }
    _owner=movie;
    _identifier=(CMPersistentTrackID)identifier;
    _source=[source retain];
    _type=[trackType(big32(bytes+handler.payload+8)) copy];
    _trackHeader=header.payload;
    _timescale=scale;
    _naturalTimeScale=(CMTimeScale)natural;
    _range=CMTimeRangeMake(kCMTimeZero,CMTimeMake((int64_t)duration,scale));
    _transform=movieAffineTransform(p+40+offset);
    _volume=(int16_t)((uint16_t)p[36+offset]<<8|p[37+offset])/256.0f;
    _enabled=(p[3]&1)!=0;
    _size=CGSizeMake(big32(p+76+offset)/65536.0,big32(p+80+offset)/65536.0);
    return self;
}
- (AVAsset *)asset { return _owner; }
- (int32_t)trackID { return _identifier; }
- (NSString *)mediaType { return _type; }
- (CGSize)naturalSize { return _size; }
- (CMTimeRange)timeRange {
    if (_owner.containsMovieFragments) {
        AVAssetTrack *track=self.mineSourceTrack;
        if (track) {
            CMTimeRange range=track.timeRange;
            if (CMTIME_IS_NUMERIC(range.start) && CMTIME_IS_NUMERIC(range.duration) && range.duration.value>0)
                return range;
        }
    }
    return _range;
}
- (CMTimeScale)timescale { return _timescale; }
- (CMTimeScale)naturalTimeScale { return _naturalTimeScale; }
- (CGAffineTransform)preferredTransform { return _transform; }
- (float)preferredVolume { return _volume; }
- (BOOL)isEnabled { return _enabled; }
- (AVAssetTrack *)mineSourceTrack {
    @synchronized(self) {
        if (!_resolvedSource) {
            _sourceTrack=[[_source trackWithTrackID:_identifier] retain];
            _resolvedSource=YES;
        }
        return _sourceTrack;
    }
}
- (float)nominalFrameRate { return self.mineSourceTrack.nominalFrameRate; }
- (NSArray *)formatDescriptions { return self.mineSourceTrack.formatDescriptions ?: @[]; }
- (MineAVSampleTable *)mineSampleTable { return self.mineSourceTrack.mineSampleTable; }
- (float)estimatedDataRate { return self.mineSourceTrack.estimatedDataRate; }
- (NSArray *)metadata { return self.mineSourceTrack.metadata ?: @[]; }
- (NSArray *)commonMetadata { return self.mineSourceTrack.commonMetadata ?: @[]; }
- (NSArray *)availableMetadataFormats { return self.mineSourceTrack.availableMetadataFormats ?: @[]; }
- (NSArray *)metadataForFormat:(NSString *)format { return [self.mineSourceTrack metadataForFormat:format] ?: @[]; }
- (void)mineWriteTrackHeader:(uint8_t *)bytes {
    uint8_t *p=bytes+_trackHeader;
    unsigned offset=p[0] ? 12 : 0;
    p[3]=(p[3]&~1u)|_enabled;
    uint16_t volume=(uint16_t)(int16_t)lroundf(_volume*256);
    p[36+offset]=volume>>8;p[37+offset]=volume;
    encodeTransform(p+40+offset,_transform);
}
- (void)dealloc {
    [_source release];
    [_sourceTrack release];
    [_type release];
    [_mediaDataStorage release];
    [super dealloc];
}
@end

@implementation AVMutableMovieTrack
@dynamic enabled,preferredVolume,preferredTransform,mediaDataStorage;
- (void)setEnabled:(BOOL)enabled {
    _enabled=!!enabled;
    [(AVMutableMovie *)_owner setModified:YES];
}
- (void)setPreferredVolume:(float)volume {
    if (!isfinite(volume) || volume<0 || volume>INT16_MAX/256.0f)invalidMovieSetting(@"Movie track volume is out of range.");
    _volume=volume;
    [(AVMutableMovie *)_owner setModified:YES];
}
- (void)setPreferredTransform:(CGAffineTransform)transform {
    if (!canEncodeTransform(transform))invalidMovieSetting(@"The transform does not fit the movie track matrix.");
    _transform=transform;
    [(AVMutableMovie *)_owner setModified:YES];
}
- (void)setMediaDataStorage:(AVMediaDataStorage *)storage {
    if (_mediaDataStorage==storage)return;
    [storage retain];
    [_mediaDataStorage release];
    _mediaDataStorage=storage;
}
@end

/* Re-encode only the ancestor boxes of a data reference. The original sample
 * descriptions and sample offsets are kept, since they address the source. */
static NSData *referencedAtom(const uint8_t *bytes,MovieAtom atom,NSData *absoluteURL,BOOL *valid) {
    if (atom.type!='moov' && atom.type!='trak' && atom.type!='mdia' && atom.type!='minf' && atom.type!='dinf' && atom.type!='dref')
        return [NSData dataWithBytes:bytes+atom.start length:atom.end-atom.start];
    BOOL references=atom.type=='dref';
    if (references && atom.end-atom.payload<8) { *valid=NO;return nil; }
    NSMutableData *data=[NSMutableData dataWithLength:8];
    size_t cursor=atom.payload;
    uint32_t entries=0,actual=0;
    if (references) {
        if (bytes[cursor]!=0) { *valid=NO;return nil; }
        [data appendBytes:bytes+cursor length:8];
        entries=big32(bytes+cursor+4);
        cursor+=8;
    }
    while (cursor<atom.end) {
        MovieAtom entry;
        if (!movieAtomAt(bytes,cursor,atom.end,&entry)) { *valid=NO;return nil; }
        if (references) {
            if (entry.end-entry.payload<4) { *valid=NO;return nil; }
            ++actual;
            if (bytes[entry.payload+3]&1) {
                if (!absoluteURL || absoluteURL.length>UINT32_MAX-13) { *valid=NO;return nil; }
                uint8_t header[12]={0};
                store32(header,(uint32_t)absoluteURL.length+13);
                store32(header+4,'url ');
                [data appendBytes:header length:sizeof(header)];
                [data appendData:absoluteURL];
                const uint8_t zero=0;
                [data appendBytes:&zero length:1];
            } else {
                if (entry.type=='url ') {
                    const uint8_t *location=bytes+entry.payload+4;
                    size_t length=entry.end-entry.payload-4;
                    const uint8_t *terminator=memchr(location,0,length);
                    NSString *path=terminator ? [[[NSString alloc] initWithBytes:location length:(size_t)(terminator-location)
                        encoding:NSUTF8StringEncoding] autorelease] : nil;
                    if (!movieURL([NSURL URLWithString:path])) { *valid=NO;return nil; }
                } else {
                    *valid=NO;
                    return nil;
                }
                [data appendBytes:bytes+entry.start length:entry.end-entry.start];
            }
        } else {
            NSData *child=referencedAtom(bytes,entry,absoluteURL,valid);
            if (!child)return nil;
            [data appendData:child];
        }
        cursor=entry.end;
    }
    if ((references && actual!=entries) || data.length>UINT32_MAX) { *valid=NO;return nil; }
    uint8_t *out=data.mutableBytes;
    store32(out,(uint32_t)data.length);store32(out+4,atom.type);
    return data;
}

@interface AVMovie () {
@protected
    NSData *_movieAtom,*_sourceAtom,*_data;
    AVURLAsset *_source;
    NSURL *_URL;
    NSArray *_tracks;
    AVMediaDataStorage *_defaultMediaDataStorage;
    CMTime _duration;
    CGSize _size;
    BOOL _canContainMovieFragments,_containsMovieFragments,_modified,_headerDirty;
    float _preferredRate,_preferredVolume;
    CGAffineTransform _preferredTransform;
    size_t _movieHeaderOffset;
    uint64_t _fileOffset;
    dev_t _device;
    ino_t _inode;
}
- (BOOL)mineParseMovie;
- (NSData *)mineUpdatedAtom;
- (void)mineMarkHeaderChanged;
@end

@implementation AVMovie
@synthesize URL=_URL,data=_data,tracks=_tracks,defaultMediaDataStorage=_defaultMediaDataStorage;
@synthesize preferredRate=_preferredRate,preferredVolume=_preferredVolume,preferredTransform=_preferredTransform;
@synthesize canContainMovieFragments=_canContainMovieFragments,containsMovieFragments=_containsMovieFragments;
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options {
    return [[[self alloc] initWithURL:url options:options] autorelease];
}
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options {
    return [[[self alloc] initWithData:data options:options] autorelease];
}
+ (NSArray *)movieTypes { return @[AVFileTypeQuickTimeMovie,AVFileTypeMPEG4]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
    if (!(self=[super init]))return nil;
    if (!movieURL(url) || (options && ![options isKindOfClass:NSDictionary.class])) { [self release];return nil; }
    int fd=open(url.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
    struct stat file;
    if (fd<0 || fstat(fd,&file) || !S_ISREG(file.st_mode) || file.st_size<8) {
        if (fd>=0)close(fd);
        [self release];return nil;
    }
    uint64_t offset=0,limit=movieFragmentReadableEnd(fd,(uint64_t)file.st_size);
    for (;offset<limit;) {
        MovieBox box;
        if (!boxAt(fd,offset,limit,&box))break;
        if (box.kind=='moov' && !_movieAtom) {
            _movieAtom=[atomFromFile(fd,offset,box) retain];
            _fileOffset=offset;
        } else if (box.kind=='moof') {
            _containsMovieFragments=YES;
        }
        offset=box.end;
    }
    close(fd);
    if (!_movieAtom || offset!=limit) { [self release];return nil; }
    _sourceAtom=[_movieAtom retain];
    _device=file.st_dev;
    _inode=file.st_ino;
    _URL=[url copy];
    _source=[[AVURLAsset alloc] initWithURL:url options:nil];
    if (![self mineParseMovie]) { [self release];return nil; }
    return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
    if (!(self=[super init]))return nil;
    if (![data isKindOfClass:NSData.class] || (options && ![options isKindOfClass:NSDictionary.class])) {
        [self release];return nil;
    }
    _data=[data copy];
    const uint8_t *bytes=_data.bytes;
    for (size_t offset=0;offset<_data.length;) {
        MovieAtom atom;
        if (!movieAtomAt(bytes,offset,_data.length,&atom)) { [self release];return nil; }
        if (atom.type=='moov' && !_movieAtom)_movieAtom=[[NSData alloc] initWithBytes:bytes+offset length:atom.end-offset];
        if (atom.type=='moof')_containsMovieFragments=YES;
        offset=atom.end;
    }
    if (!_movieAtom || ![self mineParseMovie]) { [self release];return nil; }
    return self;
}
- (BOOL)mineParseMovie {
    const uint8_t *bytes=_movieAtom.bytes;
    MovieAtom movie,header,fragment;
    if (!movieAtomAt(bytes,0,_movieAtom.length,&movie) || movie.type!='moov' ||
        !child(bytes,movie,'mvhd',&header) || header.end-header.payload<100)return NO;
    const uint8_t *p=bytes+header.payload;
    unsigned offset=p[0] ? 12 : 0;
    if (p[0]>1 || header.end-header.payload<100+offset)return NO;
    uint32_t scale=big32(p+(p[0] ? 20 : 12));
    uint64_t duration=p[0] ? big64(p+24) : big32(p+16);
    if (!scale || scale>INT32_MAX || duration>INT64_MAX)return NO;
    _movieHeaderOffset=header.payload;
    _duration=CMTimeMake((int64_t)duration,(int32_t)scale);
    _preferredRate=(int32_t)big32(p+20+offset)/65536.0f;
    _preferredVolume=(int16_t)((uint16_t)p[24+offset]<<8|p[25+offset])/256.0f;
    _preferredTransform=movieAffineTransform(p+36+offset);
    _canContainMovieFragments=child(bytes,movie,'mvex',&fragment);
    if (_containsMovieFragments && _source) {
        CMTime measured=_source.duration;
        if (CMTIME_IS_NUMERIC(measured) && CMTimeCompare(measured,_duration)>0) _duration=measured;
    }
    NSMutableArray *tracks=[NSMutableArray array];
    Class trackClass=[self isKindOfClass:AVMutableMovie.class] ? AVMutableMovieTrack.class : AVMovieTrack.class;
    for (size_t cursor=movie.payload;cursor<movie.end;) {
        MovieAtom atom;
        if (!movieAtomAt(bytes,cursor,movie.end,&atom))return NO;
        if (atom.type=='trak') {
            AVMovieTrack *track=[[trackClass alloc] mineInitWithMovie:self source:_source atom:atom bytes:bytes scale:(CMTimeScale)scale];
            if (!track)return NO;
            [tracks addObject:track];
            CGSize size=track.naturalSize;
            _size=CGSizeMake(fmax(_size.width,size.width),fmax(_size.height,size.height));
            [track release];
        }
        cursor=atom.end;
    }
    _tracks=[tracks copy];
    return YES;
}
- (CMTime)duration { return _duration; }
- (CMTime)mineKnownDuration { return _duration; }
- (CGSize)naturalSize { return _size; }
- (NSArray *)metadata { return _source.metadata ?: @[]; }
- (NSArray *)commonMetadata { return _source.commonMetadata ?: @[]; }
- (NSArray *)availableMetadataFormats { return _source.availableMetadataFormats ?: @[]; }
- (NSArray *)metadataForFormat:(NSString *)format { return [_source metadataForFormat:format] ?: @[]; }
- (NSArray *)tracksWithMediaType:(NSString *)type {
    NSMutableArray *tracks=[NSMutableArray array];
    for (AVMovieTrack *track in _tracks)if ([track.mediaType isEqual:type])[tracks addObject:track];
    return [[tracks copy] autorelease];
}
- (BOOL)isCompatibleWithFileType:(NSString *)type {
    return _movieAtom && [[self.class movieTypes] containsObject:type];
}
- (void)mineMarkHeaderChanged { _modified=YES;_headerDirty=YES; }
- (NSData *)mineUpdatedAtom {
    if (!_headerDirty)return _movieAtom;
    NSMutableData *updated=[[_movieAtom mutableCopy] autorelease];
    uint8_t *bytes=updated.mutableBytes;
    uint8_t *header=bytes+_movieHeaderOffset;
    unsigned offset=header[0] ? 12 : 0;
    store32(header+20+offset,(uint32_t)(int32_t)llround(_preferredRate*65536));
    uint16_t volume=(uint16_t)(int16_t)lroundf(_preferredVolume*256);
    header[24+offset]=volume>>8;header[25+offset]=volume;
    encodeTransform(header+36+offset,_preferredTransform);
    for (AVMovieTrack *track in _tracks)[track mineWriteTrackHeader:bytes];
    return updated;
}
- (NSData *)movieHeaderWithFileType:(NSString *)type error:(NSError **)error {
    if (error)*error=nil;
    if (![self isCompatibleWithFileType:type] || _containsMovieFragments) {
        if (error)*error=movieError(-11838,@"The requested movie header format is unsupported.");
        return nil;
    }
    NSData *updated=[self mineUpdatedAtom];
    MovieAtom atom;
    if (!movieAtomAt(updated.bytes,0,updated.length,&atom))return nil;
    NSData *reference=[[[_URL absoluteURL] absoluteString] dataUsingEncoding:NSUTF8StringEncoding];
    BOOL valid=YES;
    NSData *movie=referencedAtom(updated.bytes,atom,reference,&valid);
    if (!valid || !movie) {
        if (error)*error=movieError(-11838,@"The movie header requires a file URL for its sample data.");
        return nil;
    }
    uint32_t brand=[type isEqual:AVFileTypeQuickTimeMovie] ? 'qt  ' : 'isom';
    uint8_t fileType[20]={0};
    store32(fileType,sizeof(fileType));store32(fileType+4,'ftyp');
    store32(fileType+8,brand);store32(fileType+16,brand);
    NSMutableData *header=[NSMutableData dataWithBytes:fileType length:sizeof(fileType)];
    [header appendData:movie];
    return [[header copy] autorelease];
}
- (BOOL)writeMovieHeaderToURL:(NSURL *)url fileType:(NSString *)type options:(AVMovieWritingOptions)options error:(NSError **)error {
    if (error)*error=nil;
    if (!movieURL(url) || ![self isCompatibleWithFileType:type] || options>1) {
        if (error)*error=movieError(-11838,@"The destination or movie header format is unsupported.");
        return NO;
    }
    const char *path=url.fileSystemRepresentation;
    struct stat target;
    BOOL exists=stat(path,&target)==0;
    BOOL source=exists && _URL && target.st_dev==_device && target.st_ino==_inode;
    if (options==AVMovieWritingTruncateDestinationToMovieHeaderOnly || !exists || target.st_size==0) {
        if (source) {
            if (error)*error=movieError(-11838,@"A reference movie requires its original media file.");
            return NO;
        }
        NSData *header=[self movieHeaderWithFileType:type error:error];
        return header && [header writeToURL:url options:NSDataWritingAtomic error:error];
    }
    if (!source || _containsMovieFragments) {
        if (error)*error=movieError(-11838,@"An existing media file must contain the original movie header.");
        return NO;
    }
    int fd=open(path,O_RDWR|O_CLOEXEC|O_NONBLOCK);
    if (fd<0 || fstat(fd,&target) || target.st_dev!=_device || target.st_ino!=_inode) {
        if (fd>=0)close(fd);
        if (error)*error=movieError(-11800,@"The original movie could not be opened for updating.");
        return NO;
    }
    if (flock(fd,LOCK_EX)) {
        close(fd);
        if (error)*error=movieError(-11800,@"The original movie could not be locked for updating.");
        return NO;
    }
    MovieBox box;
    NSData *old=boxAt(fd,_fileOffset,(uint64_t)target.st_size,&box) && box.kind=='moov' ? atomFromFile(fd,_fileOffset,box) : nil;
    NSData *updated=[self mineUpdatedAtom];
    BOOL written=old && [old isEqual:_sourceAtom] && updated.length==old.length;
    if (written && ![updated isEqual:old]) {
        written=writeAt(fd,updated,_fileOffset) && fsync(fd)==0;
        if (!written) {
            writeAt(fd,old,_fileOffset);
            fsync(fd);
        }
    }
    close(fd);
    if (!written) {
        if (error)*error=movieError(-11800,@"The movie header could not be replaced.");
        return NO;
    }
    [updated retain];[updated retain];
    [_movieAtom release];
    [_sourceAtom release];
    _movieAtom=updated;
    _sourceAtom=updated;
    _modified=NO;
    _headerDirty=NO;
    return YES;
}
- (id)mineCopyAsClass:(Class)class {
    AVMovie *copy=[[class alloc] init];
    copy->_movieAtom=[[self mineUpdatedAtom] copy];
    copy->_sourceAtom=[_sourceAtom retain];
    copy->_URL=[_URL copy];copy->_data=[_data copy];copy->_source=[_source retain];
    copy->_fileOffset=_fileOffset;copy->_device=_device;copy->_inode=_inode;
    copy->_containsMovieFragments=_containsMovieFragments;
    copy->_defaultMediaDataStorage=[_defaultMediaDataStorage retain];
    if (![copy mineParseMovie]) { [copy release];return nil; }
    copy->_modified=_modified;
    return copy;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self mineCopyAsClass:AVMovie.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { (void)zone;return [self mineCopyAsClass:AVMutableMovie.class]; }
- (void)dealloc {
    [_tracks release];[_source release];[_URL release];[_data release];
    [_movieAtom release];[_sourceAtom release];[_defaultMediaDataStorage release];[super dealloc];
}
@end

@implementation AVMutableMovie
@dynamic defaultMediaDataStorage,preferredRate,preferredVolume,preferredTransform;
+ (instancetype)movieWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
    return [[[self alloc] initWithURL:url options:options error:error] autorelease];
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
    self=[super initWithURL:url options:options];
    if (error)*error=self ? nil : movieError(-11828,@"The URL does not contain a readable movie header.");
    return self;
}
+ (instancetype)movieWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error {
    return [[[self alloc] initWithData:data options:options error:error] autorelease];
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error {
    self=[super initWithData:data options:options];
    if (error)*error=self ? nil : movieError(-11828,@"The data does not contain a readable movie header.");
    return self;
}
- (BOOL)isModified { return _modified; }
- (void)setModified:(BOOL)modified {
    _modified=!!modified;
    if (modified)_headerDirty=YES;
}
- (void)setPreferredRate:(float)rate {
    if (!isfinite(rate) || rate<-32768 || rate>=32768)invalidMovieSetting(@"The preferred movie rate is out of range.");
    _preferredRate=rate;[self mineMarkHeaderChanged];
}
- (void)setPreferredVolume:(float)volume {
    if (!isfinite(volume) || volume<0 || volume>INT16_MAX/256.0f)invalidMovieSetting(@"The preferred movie volume is out of range.");
    _preferredVolume=volume;[self mineMarkHeaderChanged];
}
- (void)setPreferredTransform:(CGAffineTransform)transform {
    if (!canEncodeTransform(transform))invalidMovieSetting(@"The transform does not fit the movie matrix.");
    _preferredTransform=transform;[self mineMarkHeaderChanged];
}
- (void)setDefaultMediaDataStorage:(AVMediaDataStorage *)storage {
    if (_defaultMediaDataStorage==storage)return;
    [storage retain];[_defaultMediaDataStorage release];_defaultMediaDataStorage=storage;
}
@end
