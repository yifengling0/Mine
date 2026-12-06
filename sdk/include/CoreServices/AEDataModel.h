/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

typedef uint32_t OSType,DescType;
typedef int16_t OSErr;
typedef long Size;
typedef struct MineAEDataStorage **AEDataStorage;

#pragma pack(push, 2)
typedef struct AEDesc {
    DescType descriptorType;
    AEDataStorage dataHandle;
} AEDesc;
#pragma pack(pop)

#ifdef __cplusplus
extern "C" {
#endif
OSErr AECreateDesc(DescType type,const void *bytes,Size length,AEDesc *result);
OSErr AEDuplicateDesc(const AEDesc *source,AEDesc *result);
OSErr AEDisposeDesc(AEDesc *desc);
Size AEGetDescDataSize(const AEDesc *desc);
OSErr AEGetDescData(const AEDesc *desc,void *bytes,Size capacity);
int32_t AEGetDescDataRange(const AEDesc *desc,void *bytes,Size offset,Size count);
OSErr AEReplaceDescData(DescType type,const void *bytes,Size length,AEDesc *desc);
OSErr AECoerceDesc(const AEDesc *, DescType, AEDesc *);
OSErr AECoercePtr(DescType, const void *, Size, DescType, AEDesc *);
#ifdef __cplusplus
}
#endif
