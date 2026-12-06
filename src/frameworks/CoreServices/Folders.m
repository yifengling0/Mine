/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreServices/Folders.h>
extern OSStatus mineFSDirectoryID(const FSRef *,int32_t *);

static NSString *folderPath(FSVolumeRefNum domain,OSType type) {
    NSSearchPathDomainMask domainMask;
    switch (domain) {
    case kUserDomain:case kOnAppropriateDisk:domainMask=NSUserDomainMask;break;
    case kOnSystemDisk:case kSystemDomain:domainMask=NSSystemDomainMask;break;
    case kLocalDomain:domainMask=NSLocalDomainMask;break;
    case kNetworkDomain:domainMask=NSNetworkDomainMask;break;
    default:return nil;
    }
    NSSearchPathDirectory directory;
    switch (type) {
    case kApplicationSupportFolderType:directory=NSApplicationSupportDirectory;break;
    case kCachedDataFolderType:directory=NSCachesDirectory;break;
    case kApplicationsFolderType:directory=NSApplicationDirectory;break;
    case kDesktopFolderType:directory=NSDesktopDirectory;break;
    case kDocumentsFolderType:directory=NSDocumentDirectory;break;
    case kLibraryFolderType:case kPreferencesFolderType:directory=NSLibraryDirectory;break;
    case kMusicDocumentsFolderType:directory=NSMusicDirectory;break;
    case kPictureDocumentsFolderType:directory=NSPicturesDirectory;break;
    case kMovieDocumentsFolderType:directory=NSMoviesDirectory;break;
    case kCurrentUserFolderType:return domainMask==NSUserDomainMask ? NSHomeDirectory() : nil;
    case kTemporaryFolderType:return domainMask==NSUserDomainMask ? NSTemporaryDirectory() : @"/tmp";
    default:return nil;
    }
    NSString *path=NSSearchPathForDirectoriesInDomains(directory,domainMask,YES).firstObject;
    return type==kPreferencesFolderType ? [path stringByAppendingPathComponent:@"Preferences"] : path;
}

OSErr FSFindFolder(FSVolumeRefNum domain,OSType type,Boolean create,FSRef *result) {
    if (!result)return -50;
    @autoreleasepool {
        NSString *path=folderPath(domain,type);
        if (!path)return -120;
        NSFileManager *manager=NSFileManager.defaultManager;
        BOOL directory=NO;
        if (![manager fileExistsAtPath:path isDirectory:&directory]) {
            if (!create)return -120;
            if (![manager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL])return -54;
        } else if (!directory)return -120;
        return (OSErr)FSPathMakeRef((const UInt8 *)path.fileSystemRepresentation,result,NULL);
    }
}

OSErr FindFolder(FSVolumeRefNum domain,OSType type,Boolean create,FSVolumeRefNum *volume,int32_t *directory) {
    if (!volume || !directory)return -50;
    FSRef reference;
    OSErr status=FSFindFolder(domain,type,create,&reference);
    if (status)return status;
    FSCatalogInfo catalog;
    if ((status=FSGetCatalogInfo(&reference,kFSCatInfoVolume,&catalog,NULL,NULL,NULL)))return status;
    if ((status=(OSErr)mineFSDirectoryID(&reference,directory)))return status;
    *volume=catalog.volume;
    return 0;
}
