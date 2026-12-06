/* SPDX-License-Identifier: MIT -- public Files ABI independently declared.
 * Schema reference: Apple public macOS11.3 Files.h; no implementation copied.
 */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <CoreFoundation/CFBase.h>
#include <CoreFoundation/CFURL.h>
typedef int32_t OSStatus;
typedef int16_t OSErr, FSVolumeRefNum;
typedef uint32_t FSCatalogInfoBitmap, TextEncoding;
typedef uint32_t FSVolumeInfoBitmap;
typedef unsigned long ItemCount;
typedef struct __DADisk *DADiskRef;
typedef unsigned long ByteCount, UniCharCount;
typedef struct FSSpec *FSSpecPtr;
typedef struct OpaqueFSIterator *FSIterator;
typedef uint32_t FSIteratorFlags;
#pragma pack(push,2)
typedef struct FSRef { uint8_t hidden[80]; } FSRef;
typedef struct HFSUniStr255 { uint16_t length;uint16_t unicode[255]; } HFSUniStr255;
typedef struct UTCDateTime { uint16_t highSeconds;uint32_t lowSeconds;uint16_t fraction; } UTCDateTime;
typedef struct FSPermissionInfo {
    uint32_t userID,groupID;
    uint8_t reserved1,userAccess;uint16_t mode;
    struct __FSFileSecurity *fileSec;
} FSPermissionInfo;
typedef struct FSCatalogInfo {
    uint16_t nodeFlags;FSVolumeRefNum volume;
    uint32_t parentDirID,nodeID;
    uint8_t sharingFlags,userPrivileges,reserved1,reserved2;
    UTCDateTime createDate,contentModDate,attributeModDate,accessDate,backupDate;
    FSPermissionInfo permissions;
    uint8_t finderInfo[16],extFinderInfo[16];
    uint64_t dataLogicalSize,dataPhysicalSize,rsrcLogicalSize,rsrcPhysicalSize;
    uint32_t valence;TextEncoding textEncodingHint;
} FSCatalogInfo;
typedef struct GetVolParmsInfoBuffer {
    int16_t vMVersion;int32_t vMAttrib;
    char **vMLocalHand;
    int32_t vMServerAdr,vMVolumeGrade;int16_t vMForeignPrivID;
    int32_t vMExtendedAttributes;void *vMDeviceID;
    UniCharCount vMMaxNameLength;
} GetVolParmsInfoBuffer;
typedef struct FSVolumeInfo {
    UTCDateTime createDate,modifyDate,backupDate,checkedDate;
    uint32_t fileCount,folderCount;
    uint64_t totalBytes,freeBytes;
    uint32_t blockSize,totalBlocks,freeBlocks,nextAllocation,rsrcClumpSize,dataClumpSize,nextCatalogID;
    uint8_t finderInfo[32];
    uint16_t flags,filesystemID,signature,driveNumber;
    int16_t driverRefNum;
} FSVolumeInfo;
#pragma pack(pop)
enum { kFSCatInfoNone=0,kFSCatInfoNodeFlags=2,kFSCatInfoVolume=4 };
enum { kFSNodeIsDirectoryMask=0x10,kFSNodeHardLinkMask=0x100 };
enum { kFSIterateFlat=0,kFSIterateSubtree=1,kFSIterateDelete=2 };
enum { kFSEjectVolumeForceEject=1 };
enum { kFSInvalidVolumeRefNum=0,kFSVolInfoNone=0,kFSVolInfoSizes=0x40,kFSVolInfoBlocks=0x80 };
#ifdef __cplusplus
static_assert(sizeof(FSRef)==80&&sizeof(FSCatalogInfo)==148&&offsetof(FSCatalogInfo,volume)==2);
static_assert(sizeof(GetVolParmsInfoBuffer)==44&&offsetof(GetVolParmsInfoBuffer,vMDeviceID)==28);
extern "C" {
#else
_Static_assert(sizeof(FSRef)==80&&sizeof(FSCatalogInfo)==148&&offsetof(FSCatalogInfo,volume)==2,"Files catalog ABI");
_Static_assert(sizeof(GetVolParmsInfoBuffer)==44&&offsetof(GetVolParmsInfoBuffer,vMDeviceID)==28,"Files volume ABI");
#endif
OSStatus FSPathMakeRef(const UInt8 *path,FSRef *ref,Boolean *isDirectory);
enum { kFSPathMakeRefDefaultOptions = 0, kFSPathMakeRefDoNotFollowLeafSymlink = 1 };
OSStatus FSPathMakeRefWithOptions(const UInt8 *path,uint32_t options,FSRef *ref,Boolean *isDirectory);
OSStatus FSResolveNodeID(FSVolumeRefNum volume,uint32_t nodeID,FSRef *ref);
OSStatus FSCopyObjectSync(const FSRef *, const FSRef *, CFStringRef, FSRef *, uint32_t);
OSStatus FSRefMakePath(const FSRef *ref,UInt8 *path,uint32_t maxPathSize);
OSErr FSGetResourceForkName(HFSUniStr255 *name);
struct __CFString const *FSCreateStringFromHFSUniStr(CFAllocatorRef allocator,const HFSUniStr255 *name);
OSErr FSResolveAliasFile(FSRef *file,Boolean resolveChains,Boolean *targetIsFolder,Boolean *wasAliased);
OSErr FSGetCatalogInfo(const FSRef *ref,FSCatalogInfoBitmap whichInfo,FSCatalogInfo *catalogInfo,
                      HFSUniStr255 *outName,FSSpecPtr fsSpec,FSRef *parentRef);
OSErr FSOpenIterator(const FSRef *container,FSIteratorFlags flags,FSIterator *iterator);
OSErr FSCloseIterator(FSIterator iterator);
OSErr FSGetCatalogInfoBulk(FSIterator iterator,ItemCount maximumObjects,ItemCount *actualObjects,
                          Boolean *containerChanged,FSCatalogInfoBitmap whichInfo,FSCatalogInfo *catalogInfos,
                          FSRef *refs,FSSpecPtr specs,HFSUniStr255 *names);
OSStatus FSGetVolumeParms(FSVolumeRefNum volume,GetVolParmsInfoBuffer *buffer,ByteCount bufferSize);
OSErr FSGetVolumeInfo(FSVolumeRefNum volume,ItemCount index,FSVolumeRefNum *actualVolume,FSVolumeInfoBitmap fields,
                      FSVolumeInfo *info,HFSUniStr255 *name,FSRef *root);
OSStatus FSCopyURLForVolume(FSVolumeRefNum volume,CFURLRef *url);
OSStatus FSCopyDADiskForVolume(FSVolumeRefNum volume,DADiskRef *disk);
OSStatus FSEjectVolumeSync(FSVolumeRefNum volume,uint32_t flags,pid_t *dissenter);
#ifdef __cplusplus
}
#endif
