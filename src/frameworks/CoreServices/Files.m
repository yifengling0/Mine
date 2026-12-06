/* SPDX-License-Identifier: MIT -- process-local real file/volume references.
 * Public schema documented separately; all behavior below independently authored.
 */
#import <Foundation/Foundation.h>
#import <CoreServices/Files.h>
#import <DiskArbitration/DiskArbitration.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/fsgetpath.h>
#include <mine/file_abi.h>
#include <mine/workspace_abi.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <limits.h>
#include <stdlib.h>
enum { noErr=0,unimpErr=-4,nsvErr=-35,ioErr=-36,bdNamErr=-37,tmfoErr=-42,
       fnfErr=-43,permErr=-54,paramErr=-50,memFullErr=-108,dirNFErr=-120,badFSRefErr=-1401,
       fsNoMoreItems=-1417,fsBadItemCount=-1418,fsBadIteratorFlags=-1422 };
static OSStatus fileError(int error) {
    switch(error) {
    case ENOENT:return fnfErr;case ENOTDIR:return dirNFErr;
    case EACCES:case EPERM:return permErr;case EINVAL:case EFAULT:return paramErr;
    case ENOMEM:return memFullErr;case EMFILE:case ENFILE:return tmfoErr;
    case ENAMETOOLONG:case EILSEQ:return bdNamErr;default:return ioErr;
    }
}
typedef struct { uint64_t magic,token,inode;int32_t device;int16_t volume;uint16_t flags;uint8_t reserved[48]; } MineFSBits;
_Static_assert(sizeof(MineFSBits)==80,"opaque reference payload");
static const uint64_t signature=UINT64_C(0x314653454e494d);
@interface MineFSFile:NSObject { @public int fd;FSRef ref;NSString *key;BOOL invalid; }
@end
@implementation MineFSFile
- (instancetype)init { if((self=[super init]))fd=-1;return self; }
- (void)dealloc { if(fd>=0)close(fd);[key release];[super dealloc]; }
@end
@interface MineFSVolume:NSObject { @public int fd;FSVolumeRefNum number;NSString *key;NSData *device; }
@end
@implementation MineFSVolume
- (instancetype)init { if((self=[super init]))fd=-1;return self; }
- (void)dealloc { if(fd>=0)close(fd);[key release];[device release];[super dealloc]; }
@end
@interface MineFSIterator : NSObject {
@public
    DIR *directory;
    struct timespec modified, changed;
    BOOL exhausted;
}
@end
@implementation MineFSIterator
- (void)dealloc { if (directory) closedir(directory); [super dealloc]; }
@end
@interface MineFSRegistry:NSObject @end
@implementation MineFSRegistry @end
// FSRef has no dispose API. One O_EVTONLY fd per live unique identity, plus
// one per mount, is retained for this guest process. Deleted identities close
// on validation. Tokens and volume numbers are never recycled or evicted.
static NSMutableDictionary *filesByToken,*filesByIdentity,*volumesByKey,*volumesByNumber;
static NSMutableDictionary<NSValue *,MineFSIterator *> *openIterators;
static uint64_t nextToken=1;static uint32_t nextVolume=1;
static void initialize(void) {
    if(filesByToken)return;
    filesByToken=[NSMutableDictionary new];filesByIdentity=[NSMutableDictionary new];
    volumesByKey=[NSMutableDictionary new];volumesByNumber=[NSMutableDictionary new];
}
static NSString *volumeKey(const struct statfs *info) {
    if(!info->f_mntonname[0]||!info->f_fstypename[0])return nil;
    NSString *mount=[NSString stringWithUTF8String:info->f_mntonname],*from=[NSString stringWithUTF8String:info->f_mntfromname],*type=[NSString stringWithUTF8String:info->f_fstypename];
    if(!mount||!from||!type)return nil;
    return [NSString stringWithFormat:@"%08x:%08x:%@:%@:%@",(unsigned)info->f_fsid.val[0],(unsigned)info->f_fsid.val[1],mount,from,type];
}
static BOOL fileValid(MineFSFile *file) {
    if(!file||file->invalid)return NO;
    struct stat st;MineFSBits bits;memcpy(&bits,&file->ref,sizeof(bits));
    if(fstat(file->fd,&st)||st.st_nlink==0||st.st_dev!=bits.device||st.st_ino!=bits.inode) {
        file->invalid=YES;close(file->fd);file->fd=-1;return NO;
    }
    return YES;
}
OSStatus mineFSDirectoryID(const FSRef *ref,int32_t *identifier) {
    if (!ref || !identifier)return paramErr;
    MineFSBits bits;
    memcpy(&bits,ref,sizeof(bits));
    if (bits.magic!=signature || !bits.token)return badFSRefErr;
    @synchronized(MineFSRegistry.class) {
        MineFSFile *file=filesByToken[@(bits.token)];
        if (!file || memcmp(&file->ref,ref,sizeof(*ref)))return badFSRefErr;
        if (!fileValid(file))return fnfErr;
        if (bits.token>INT32_MAX-16)return tmfoErr;
        *identifier=(int32_t)bits.token+16;
        return noErr;
    }
}
static MineFSVolume *volumeFor(const struct statfs *info,OSStatus *status) {
    NSString *key=volumeKey(info);if(!key){*status=nsvErr;return nil;}
    MineFSVolume *volume=volumesByKey[key];if(volume)return volume;
    if(nextVolume>INT16_MAX){*status=tmfoErr;return nil;}
    int fd=open(info->f_mntonname,O_RDONLY|O_EVTONLY|O_DIRECTORY|O_CLOEXEC);
    if(fd<0){*status=fileError(errno);return nil;}
    struct statfs actual;NSString *actualKey;
    if(fstatfs(fd,&actual)||(actualKey=volumeKey(&actual))==nil||![actualKey isEqual:key]){close(fd);*status=nsvErr;return nil;}
    volume=[MineFSVolume new];volume->fd=fd;volume->key=[key copy];volume->number=(FSVolumeRefNum)nextVolume++;
    // A real resolvable block-device source has an actual kernel device name.
    // tmpfs, overlay, remote and anonymous mounts have no BSD device ID.
    if(!strncmp(info->f_mntfromname,"/dev/",5)) {
        char *resolved=realpath(info->f_mntfromname,NULL);struct stat deviceStat;
        if(resolved&&!stat(resolved,&deviceStat)&&S_ISBLK(deviceStat.st_mode)) {
            const char *leaf=strrchr(resolved,'/');leaf=leaf?leaf+1:resolved;
            volume->device=[[NSData alloc]initWithBytes:leaf length:strlen(leaf)+1];
        }free(resolved);
    }
    volumesByKey[key]=volume;volumesByNumber[@(volume->number)]=volume;[volume release];return volume;
}
// Consumes the event-only descriptor whether it installs or reuses an identity.
static OSStatus registerFile(int fd,const struct stat *st,FSRef *out) {
    struct statfs fs;
    if(fstatfs(fd,&fs)){OSStatus status=fileError(errno);close(fd);return status;}
    if(!st->st_nlink){close(fd);return fnfErr;}
    @synchronized(MineFSRegistry.class) {
        initialize();OSStatus status=0;MineFSVolume *volume=volumeFor(&fs,&status);
        if(!volume){close(fd);return status;}
        NSString *key=[NSString stringWithFormat:@"%d:%llu:%d",st->st_dev,(unsigned long long)st->st_ino,volume->number];
        MineFSFile *file=filesByIdentity[key];
        if(fileValid(file)){close(fd);}
        else {
            if(nextToken==UINT64_MAX){close(fd);return tmfoErr;}
            file=[MineFSFile new];file->fd=fd;file->key=[key copy];
            MineFSBits bits={0};bits.magic=signature;bits.token=nextToken++;bits.inode=st->st_ino;bits.device=st->st_dev;bits.volume=volume->number;
            memcpy(&file->ref,&bits,sizeof(bits));filesByToken[@(bits.token)]=file;filesByIdentity[key]=file;[file release];
        }
        memcpy(out,&file->ref,sizeof(*out));return noErr;
    }
}
OSStatus FSPathMakeRef(const UInt8 *path,FSRef *out,Boolean *directory) {
    return FSPathMakeRefWithOptions(path,kFSPathMakeRefDefaultOptions,out,directory);
}
OSStatus FSPathMakeRefWithOptions(const UInt8 *path,uint32_t options,FSRef *out,Boolean *directory) {
    if(options & ~kFSPathMakeRefDoNotFollowLeafSymlink)return paramErr;
    if(!path||!out)return paramErr;
    if(![NSString stringWithUTF8String:(const char *)path])return bdNamErr;
    int flags=O_RDONLY|O_EVTONLY|O_CLOEXEC;
    if(options & kFSPathMakeRefDoNotFollowLeafSymlink)flags |= O_SYMLINK;
    int fd=open((const char *)path,flags);
    if(fd<0)return fileError(errno);
    struct stat info;
    if(fstat(fd,&info)){OSStatus status=fileError(errno);close(fd);return status;}
    OSStatus status=registerFile(fd,&info,out);
    if(!status&&directory)*directory=S_ISDIR(info.st_mode);
    return status;
}
OSStatus FSCopyObjectSync(const FSRef *source, const FSRef *destination, CFStringRef name,
                          FSRef *target, uint32_t options) {
    if (options & ~8u) return unimpErr;
    UInt8 sourcePath[PATH_MAX], directory[PATH_MAX];
    OSStatus status = FSRefMakePath(source, sourcePath, sizeof(sourcePath));
    if (status) return status;
    status = FSRefMakePath(destination, directory, sizeof(directory));
    if (status) return status;
    NSString *from = [NSString stringWithUTF8String:(const char *)sourcePath];
    NSString *folder = [NSString stringWithUTF8String:(const char *)directory];
    NSString *leaf = name ? (NSString *)name : from.lastPathComponent;
    if (!from || !folder || ![leaf isKindOfClass:NSString.class] || !leaf.length ||
        [leaf isEqualToString:@"."] || [leaf isEqualToString:@".."] ||
        [leaf rangeOfString:@"/"].location != NSNotFound) return bdNamErr;
    NSString *to = [folder stringByAppendingPathComponent:leaf];
    NSError *error = nil;
    if (![NSFileManager.defaultManager copyItemAtPath:from toPath:to error:&error]) {
        if ([error.domain isEqualToString:NSPOSIXErrorDomain]) return fileError((int)error.code);
        return ioErr;
    }
    return target ? FSPathMakeRefWithOptions((const UInt8 *)to.fileSystemRepresentation,
                    kFSPathMakeRefDoNotFollowLeafSymlink, target, NULL) : noErr;
}

OSStatus FSRefMakePath(const FSRef *ref,UInt8 *path,uint32_t maxPathSize) {
    if (!ref || !path || !maxPathSize)return paramErr;
    MineFSBits bits;
    memcpy(&bits,ref,sizeof(bits));
    if (bits.magic!=signature || !bits.token)return badFSRefErr;
    @synchronized(MineFSRegistry.class) {
        MineFSFile *file=filesByToken[@(bits.token)];
        if (!file || memcmp(&file->ref,ref,sizeof(*ref)))return badFSRefErr;
        if (!fileValid(file))return fnfErr;
        char current[PATH_MAX];
        if (fcntl(file->fd,F_GETPATH,current))return fileError(errno);
        size_t length=strlen(current)+1;
        if (length>maxPathSize)return bdNamErr;
        memcpy(path,current,length);
        return noErr;
    }
}
OSErr FSGetResourceForkName(HFSUniStr255 *name) {
    if (!name)return paramErr;
    *name=(HFSUniStr255){.length=13,.unicode={'R','E','S','O','U','R','C','E','_','F','O','R','K'}};
    return noErr;
}
CFStringRef FSCreateStringFromHFSUniStr(CFAllocatorRef allocator,const HFSUniStr255 *name) {
    if (!name || name->length>255)return NULL;
    return CFStringCreateWithCharacters(allocator,name->unicode,name->length);
}
OSErr FSResolveAliasFile(FSRef *reference,Boolean resolveChains,Boolean *targetIsFolder,Boolean *wasAliased) {
    if (targetIsFolder)*targetIsFolder=0;
    if (wasAliased)*wasAliased=0;
    if (!reference)return paramErr;
    @autoreleasepool {
        FSRef candidate=*reference;
        BOOL aliased=NO;
        NSMutableSet *visited=[NSMutableSet set];
        for (;;) {
            char path[PATH_MAX];
            OSStatus error=FSRefMakePath(&candidate,(UInt8 *)path,sizeof(path));
            if (error)return (OSErr)error;
            struct stat info;
            if (stat(path,&info))return (OSErr)fileError(errno);
            int alias=S_ISREG(info.st_mode) ? mine_file_is_alias(path) : 0;
            if (alias<0)return (OSErr)fileError(errno);
            if (!alias || (aliased && !resolveChains)) {
                *reference=candidate;
                if (targetIsFolder)*targetIsFolder=S_ISDIR(info.st_mode);
                if (wasAliased)*wasAliased=aliased;
                return noErr;
            }
            NSData *identity=[NSData dataWithBytes:&candidate length:sizeof(candidate)];
            if ([visited containsObject:identity])return fnfErr;
            [visited addObject:identity];
            NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
            CFDataRef bookmark=CFURLCreateBookmarkDataFromFile(NULL,(CFURLRef)url,NULL);
            CFURLRef target=bookmark ? CFURLCreateByResolvingBookmarkData(NULL,bookmark,
                kCFURLBookmarkResolutionWithoutUI|kCFURLBookmarkResolutionWithoutMounting,NULL,NULL,NULL,NULL) : NULL;
            CFRelease(bookmark);
            if (!target)return fnfErr;
            error=FSPathMakeRef((const UInt8 *)[(NSURL *)target fileSystemRepresentation],&candidate,NULL);
            CFRelease(target);
            if (error)return (OSErr)error;
            aliased=YES;
        }
    }
}
static const FSCatalogInfoBitmap catalogFields=kFSCatInfoVolume|kFSCatInfoNodeFlags;
static void setNodeFlags(FSCatalogInfo *out,const struct stat *info) {
    out->nodeFlags=S_ISDIR(info->st_mode) ? kFSNodeIsDirectoryMask :
                   (info->st_nlink>1 ? kFSNodeHardLinkMask : 0);
}
static OSErr setCatalogName(HFSUniStr255 *out,const char *name) {
    NSString *text=[NSString stringWithUTF8String:name];
    if (!text || text.length>255) return bdNamErr;
    *out=(HFSUniStr255){.length=(uint16_t)text.length};
    [text getCharacters:out->unicode range:NSMakeRange(0,text.length)];
    return noErr;
}
OSErr FSGetCatalogInfo(const FSRef *ref,FSCatalogInfoBitmap fields,FSCatalogInfo *out,HFSUniStr255 *name,FSSpecPtr spec,FSRef *parent) {
    (void)spec; // FSSpec outputs are ignored in the 64-bit API.
    if(!ref||(fields&&!out))return paramErr;
    if(fields&~catalogFields)return unimpErr;
    MineFSBits bits;memcpy(&bits,ref,sizeof(bits));if(bits.magic!=signature||!bits.token)return badFSRefErr;
    @synchronized(MineFSRegistry.class) {
        initialize();MineFSFile *file=filesByToken[@(bits.token)];
        if(!file||memcmp(&file->ref,ref,sizeof(*ref)))return badFSRefErr;
        if(!fileValid(file))return fnfErr;
        if (fields&kFSCatInfoVolume) {
            struct statfs fs;if(fstatfs(file->fd,&fs))return (OSErr)fileError(errno);
            MineFSVolume *volume=volumesByNumber[@(bits.volume)];NSString *key=volumeKey(&fs);
            if(!volume||!key||![key isEqual:volume->key])return nsvErr;
            out->volume=volume->number;
        }
        if (fields&kFSCatInfoNodeFlags) {
            struct stat info;
            if (fstat(file->fd,&info)) return (OSErr)fileError(errno);
            setNodeFlags(out,&info);
        }
        if (name || parent) {
            char path[PATH_MAX];
            if (fcntl(file->fd,F_GETPATH,path)) return (OSErr)fileError(errno);
            char *leaf=strrchr(path,'/');
            if (name) {
                OSErr status=setCatalogName(name,leaf && leaf[1] ? leaf+1 : path);
                if (status) return status;
            }
            if (parent) {
                if (!leaf) return badFSRefErr;
                if (leaf==path) leaf[1]=0;
                else *leaf=0;
                return (OSErr)FSPathMakeRef((const UInt8 *)path,parent,NULL);
            }
        }
        return noErr;
    }
}
OSErr FSOpenIterator(const FSRef *container,FSIteratorFlags flags,FSIterator *result) {
    if (!result) return paramErr;
    *result=NULL;
    if (flags!=kFSIterateFlat) return fsBadIteratorFlags;
    char path[PATH_MAX];
    OSStatus status=FSRefMakePath(container,(UInt8 *)path,sizeof(path));
    if (status) return (OSErr)status;
    DIR *directory=opendir(path);
    if (!directory) return (OSErr)fileError(errno);
    struct stat info;
    if (fstat(dirfd(directory),&info)) { status=fileError(errno); closedir(directory); return (OSErr)status; }
    MineFSIterator *iterator=[MineFSIterator new];
    if (!iterator) { closedir(directory); return memFullErr; }
    iterator->directory=directory;
    iterator->modified=info.st_mtimespec;
    iterator->changed=info.st_ctimespec;
    @synchronized(MineFSRegistry.class) {
        if (!openIterators) openIterators=[NSMutableDictionary new];
        openIterators[[NSValue valueWithPointer:iterator]]=iterator;
    }
    *result=(FSIterator)iterator;
    [iterator release];
    return noErr;
}
OSErr FSCloseIterator(FSIterator handle) {
    @synchronized(MineFSRegistry.class) {
        NSValue *key=[NSValue valueWithPointer:handle];
        if (!openIterators[key]) return paramErr;
        [openIterators removeObjectForKey:key];
    }
    return noErr;
}
OSErr FSGetCatalogInfoBulk(FSIterator handle,ItemCount maximum,ItemCount *actual,Boolean *containerChanged,
                          FSCatalogInfoBitmap fields,FSCatalogInfo *catalog,FSRef *refs,
                          FSSpecPtr specs,HFSUniStr255 *names) {
    (void)specs;
    if (!actual) return paramErr;
    *actual=0;
    if (containerChanged) *containerChanged=0;
    if (!maximum) return fsBadItemCount;
    if (fields&~catalogFields) return unimpErr;
    MineFSIterator *iterator;
    @synchronized(MineFSRegistry.class) {
        iterator=[openIterators[[NSValue valueWithPointer:handle]] retain];
    }
    if (!iterator) return paramErr;
    @try {
        @synchronized(iterator) {
            int parent=dirfd(iterator->directory);
            if (containerChanged) {
                struct stat info;
                if (fstat(parent,&info)) return (OSErr)fileError(errno);
                *containerChanged=iterator->modified.tv_sec!=info.st_mtimespec.tv_sec ||
                    iterator->modified.tv_nsec!=info.st_mtimespec.tv_nsec ||
                    iterator->changed.tv_sec!=info.st_ctimespec.tv_sec ||
                    iterator->changed.tv_nsec!=info.st_ctimespec.tv_nsec;
                iterator->modified=info.st_mtimespec;
                iterator->changed=info.st_ctimespec;
            }
            if (iterator->exhausted) return fsNoMoreItems;
            while (*actual<maximum) {
                errno=0;
                struct dirent *entry=readdir(iterator->directory);
                if (!entry) {
                    if (errno) return (OSErr)fileError(errno);
                    iterator->exhausted=YES;
                    return fsNoMoreItems;
                }
                const char *name=entry->d_name;
                if (!strcmp(name,".") || !strcmp(name,"..")) continue;
                @autoreleasepool {
                    ItemCount i=*actual;
                    FSRef local;
                    if (refs || (catalog && (fields&kFSCatInfoVolume))) {
                        int fd=openat(parent,name,O_EVTONLY|O_CLOEXEC);
                        if (fd<0) {
                            if (errno==ENOENT) continue;
                            return (OSErr)fileError(errno);
                        }
                        struct stat info;
                        if (fstat(fd,&info)) { int error=errno; close(fd); return (OSErr)fileError(error); }
                        OSStatus status=registerFile(fd,&info,&local);
                        if (status==fnfErr) continue;
                        if (status) return (OSErr)status;
                        if (refs) refs[i]=local;
                        if (catalog && (fields&kFSCatInfoVolume)) {
                            MineFSBits bits;
                            memcpy(&bits,&local,sizeof(bits));
                            catalog[i].volume=bits.volume;
                        }
                        if (catalog && (fields&kFSCatInfoNodeFlags)) setNodeFlags(catalog+i,&info);
                    } else if (catalog && (fields&kFSCatInfoNodeFlags)) {
                        struct stat info;
                        if (fstatat(parent,name,&info,0)) {
                            if (errno==ENOENT) continue;
                            return (OSErr)fileError(errno);
                        }
                        setNodeFlags(catalog+i,&info);
                    }
                    if (names) {
                        OSErr status=setCatalogName(names+i,name);
                        if (status) return status;
                    }
                    ++*actual;
                }
            }
            return noErr;
        }
    } @finally { [iterator release]; }
}
OSStatus FSGetVolumeParms(FSVolumeRefNum number,GetVolParmsInfoBuffer *out,ByteCount capacity) {
    if(!out||capacity<sizeof(*out))return paramErr;
    @synchronized(MineFSRegistry.class) {
        initialize();MineFSVolume *volume=volumesByNumber[@(number)];if(!volume)return nsvErr;
        struct statfs fs;if(fstatfs(volume->fd,&fs))return fileError(errno);
        NSString *key=volumeKey(&fs);if(!key||![key isEqual:volume->key])return nsvErr;
        GetVolParmsInfoBuffer result={0};result.vMVersion=4;
        result.vMDeviceID=(void *)volume->device.bytes;memcpy(out,&result,sizeof(result));return noErr;
    }
}

static OSStatus findVolume(FSVolumeRefNum number,ItemCount index,struct statfs *info,FSVolumeRefNum *actual) {
    @synchronized(MineFSRegistry.class) {
        initialize();
        if (index) {
            struct statfs *mounted=NULL;
            int count=getmntinfo(&mounted,MNT_NOWAIT);
            if (count<=0 || index>(ItemCount)count)return nsvErr;
            *info=mounted[index-1];
            OSStatus status=0;
            MineFSVolume *volume=volumeFor(info,&status);
            if (!volume)return status;
            *actual=volume->number;
            return 0;
        }
        MineFSVolume *volume=volumesByNumber[@(number)];
        if (!volume)return nsvErr;
        if (fstatfs(volume->fd,info))return fileError(errno);
        if (![volumeKey(info) isEqual:volume->key])return nsvErr;
        *actual=number;
        return 0;
    }
}

static NSURL *mountedURL(const struct statfs *info) {
    NSString *path=[NSString stringWithUTF8String:info->f_mntonname];
    return path.length ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
}

OSStatus FSResolveNodeID(FSVolumeRefNum number,uint32_t nodeID,FSRef *out) {
    if (!out || !nodeID) return paramErr;
    struct statfs fs;
    FSVolumeRefNum actual;
    OSStatus status = findVolume(number,0,&fs,&actual);
    if (status) return status;
    @synchronized(MineFSRegistry.class) {
        for (MineFSFile *file in filesByToken.allValues) {
            MineFSBits bits;
            memcpy(&bits,&file->ref,sizeof(bits));
            if (bits.volume == actual && bits.inode == nodeID && fileValid(file)) {
                *out = file->ref;
                return noErr;
            }
        }
    }
    char path[PATH_MAX];
    if (fsgetpath(path,sizeof(path),&fs.f_fsid,nodeID) < 0)
        return errno == ENOTSUP ? unimpErr : fileError(errno);
    FSRef reference;
    status = FSPathMakeRef((const UInt8 *)path,&reference,NULL);
    if (status) return status;
    MineFSBits bits;
    memcpy(&bits,&reference,sizeof(bits));
    if (bits.volume != actual || bits.inode != nodeID) return fnfErr;
    *out = reference;
    return noErr;
}

OSErr FSGetVolumeInfo(FSVolumeRefNum number,ItemCount index,FSVolumeRefNum *actual,FSVolumeInfoBitmap fields,
                      FSVolumeInfo *info,HFSUniStr255 *name,FSRef *root) {
    struct statfs stats;
    FSVolumeRefNum found;
    if (index && number!=kFSInvalidVolumeRefNum)return paramErr;
    OSStatus status=findVolume(number,index,&stats,&found);
    if (status)return (OSErr)status;
    if (actual)*actual=found;
    if (info) {
        *info=(FSVolumeInfo){0};
        if (fields&kFSVolInfoSizes) {
            info->totalBytes=stats.f_bsize && stats.f_blocks>UINT64_MAX/stats.f_bsize ? UINT64_MAX : stats.f_bsize*stats.f_blocks;
            info->freeBytes=stats.f_bsize && stats.f_bfree>UINT64_MAX/stats.f_bsize ? UINT64_MAX : stats.f_bsize*stats.f_bfree;
        }
        if (fields&kFSVolInfoBlocks) {
            info->blockSize=stats.f_bsize;
            info->totalBlocks=(uint32_t)(stats.f_blocks>UINT32_MAX ? UINT32_MAX : stats.f_blocks);
            info->freeBlocks=(uint32_t)(stats.f_bfree>UINT32_MAX ? UINT32_MAX : stats.f_bfree);
        }
    }
    if (root && (status=FSPathMakeRef((const UInt8 *)stats.f_mntonname,root,NULL)))return (OSErr)status;
    if (name) {
        *name=(HFSUniStr255){0};
        NSURL *url=mountedURL(&stats);
        NSString *label=nil;
        [url getResourceValue:&label forKey:NSURLVolumeNameKey error:NULL];
        if (!label.length)label=url.lastPathComponent;
        name->length=(uint16_t)(label.length>255 ? 255 : label.length);
        [label getCharacters:name->unicode range:NSMakeRange(0,name->length)];
    }
    return noErr;
}

OSStatus FSCopyURLForVolume(FSVolumeRefNum number,CFURLRef *url) {
    if (!url)return paramErr;
    *url=NULL;
    struct statfs stats;
    FSVolumeRefNum actual;
    OSStatus status=findVolume(number,0,&stats,&actual);
    if (status)return status;
    *url=(CFURLRef)[mountedURL(&stats) retain];
    return *url ? noErr : nsvErr;
}

OSStatus FSCopyDADiskForVolume(FSVolumeRefNum number,DADiskRef *disk) {
    if (!disk)return paramErr;
    *disk=NULL;
    CFURLRef url=NULL;
    OSStatus status=FSCopyURLForVolume(number,&url);
    if (status)return status;
    DASessionRef session=DASessionCreate(NULL);
    if (session)*disk=DADiskCreateFromVolumePath(NULL,session,url);
    CFRelease(session);CFRelease(url);
    return *disk ? noErr : nsvErr;
}
OSStatus FSEjectVolumeSync(FSVolumeRefNum number,uint32_t flags,pid_t *dissenter) {
    if (dissenter) *dissenter=0;
    if (flags&~kFSEjectVolumeForceEject) return paramErr;
    struct statfs stats;
    FSVolumeRefNum actual;
    OSStatus status=findVolume(number,0,&stats,&actual);
    if (status) return status;
    int error=mine_workspace_eject(stats.f_mntonname,flags&kFSEjectVolumeForceEject);
    switch (error) {
    case 0: return noErr;
    case EBUSY: return -47; // fBsyErr
    case ENOTSUP: return unimpErr;
    case ENOENT: return nsvErr;
    default: return fileError(error);
    }
}
