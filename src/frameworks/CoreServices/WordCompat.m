/* SPDX-License-Identifier: MIT -- CoreServices AppleEvents, TEC, File Manager, LaunchServices, Identity & UTType compat. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreServices/AEDataModel.h>
#import <CoreServices/Files.h>
#include <string.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <limits.h>
#include <unistd.h>
#include <stdio.h>

/* ---------------- UTType constants ---------------- */
const CFStringRef kUTExportedTypeDeclarationsKey = CFSTR("UTExportedTypeDeclarations");
const CFStringRef kUTTagClassNSPboardType = CFSTR("com.apple.nspboard-type");
const CFStringRef kUTTypeFlatRTFD = CFSTR("com.apple.flat-rtfd");
const CFStringRef kUTTypeIdentifierKey = CFSTR("UTTypeIdentifier");
const CFStringRef kUTTypeRTF = CFSTR("public.rtf");
const CFStringRef kUTTypeRTFD = CFSTR("com.apple.rtfd");
const CFStringRef kUTTypeTagSpecificationKey = CFSTR("UTTypeTagSpecification");
const CFStringRef kUTTypeURL = CFSTR("public.url");
const CFStringRef kUTTypeUTF16ExternalPlainText = CFSTR("public.utf16-external-plain-text");
const CFStringRef kUTTypeWebArchive = CFSTR("com.apple.webarchive");
const CFStringRef kUTTypeDescriptionKey = CFSTR("UTTypeDescription");
const CFStringRef kUTTypeMPEG4 = CFSTR("public.mpeg-4");

/* ---------------- AppleEvents ---------------- */
typedef uint32_t AEKeyword;
typedef uint32_t AEEventClass;
typedef uint32_t AEEventID;
typedef int16_t AEReturnID;
typedef int32_t AETransactionID;

void AEInitializeDesc(AEDesc *desc) {
    if (desc) { desc->descriptorType = typeNull; desc->dataHandle = NULL; }
}
Boolean AECheckIsRecord(const AEDesc *theDesc) {
    if (!theDesc || !theDesc->dataHandle) return 0;
    NSAppleEventDescriptor *d = (id)theDesc->dataHandle;
    return [d isKindOfClass:NSAppleEventDescriptor.class] &&
           (theDesc->descriptorType == 'reco' || theDesc->descriptorType == 'aevt');
}
OSErr AECreateList(const void *factoringPtr, Size factoredSize, Boolean isRecord, AEDesc *resultList) {
    (void)factoringPtr; (void)factoredSize;
    if (!resultList) return -50;
    NSAppleEventDescriptor *d = isRecord ? [NSAppleEventDescriptor recordDescriptor] : [NSAppleEventDescriptor listDescriptor];
    resultList->descriptorType = d.descriptorType;
    resultList->dataHandle = (AEDataStorage)[d retain];
    return 0;
}
OSErr AECreateAppleEvent(AEEventClass evClass, AEEventID evID, const AEDesc *target,
                         AEReturnID returnID, AETransactionID txID, AEDesc *result) {
    if (!result) return -50;
    NSAppleEventDescriptor *t = (target && target->dataHandle) ? (id)target->dataHandle : nil;
    NSAppleEventDescriptor *ev = [[NSAppleEventDescriptor alloc] initWithEventClass:evClass eventID:evID
                                                                   targetDescriptor:t returnID:returnID transactionID:txID];
    result->descriptorType = 'aevt';
    result->dataHandle = (AEDataStorage)ev;
    return 0;
}
OSErr AECountItems(const AEDesc *theAEDescList, long *theCount) {
    if (!theCount) return -50;
    *theCount = 0;
    if (!theAEDescList || !theAEDescList->dataHandle) return 0;
    NSAppleEventDescriptor *d = (id)theAEDescList->dataHandle;
    if ([d respondsToSelector:@selector(numberOfItems)]) *theCount = (long)[d numberOfItems];
    return 0;
}
OSErr AEPutDesc(AEDesc *list, long index, const AEDesc *desc) {
    if (!list || !list->dataHandle || !desc || !desc->dataHandle) return -50;
    NSAppleEventDescriptor *l = (id)list->dataHandle;
    NSAppleEventDescriptor *item = (id)desc->dataHandle;
    if ([l respondsToSelector:@selector(insertDescriptor:atIndex:)]) [l insertDescriptor:item atIndex:index];
    return 0;
}
OSErr AEPutPtr(AEDesc *list, long index, DescType typeCode, const void *dataPtr, Size dataSize) {
    AEDesc tmp;
    OSErr err = AECreateDesc(typeCode, dataPtr, dataSize, &tmp);
    if (err) return err;
    err = AEPutDesc(list, index, &tmp);
    AEDisposeDesc(&tmp);
    return err;
}
OSErr AEGetNthDesc(const AEDesc *list, long index, DescType desiredType, AEKeyword *keyword, AEDesc *result) {
    (void)desiredType;
    if (keyword) *keyword = 0;
    if (!list || !list->dataHandle || !result) return -1701;
    NSAppleEventDescriptor *l = (id)list->dataHandle;
    NSAppleEventDescriptor *item = [l descriptorAtIndex:index];
    if (!item) return -1701;
    result->descriptorType = item.descriptorType;
    result->dataHandle = (AEDataStorage)[item copy];
    return 0;
}
OSErr AEGetNthPtr(const AEDesc *list, long index, DescType desiredType, AEKeyword *keyword,
                  DescType *typeCode, void *dataPtr, Size maxSize, Size *actualSize) {
    AEDesc desc;
    OSErr err = AEGetNthDesc(list, index, desiredType, keyword, &desc);
    if (err) return err;
    if (typeCode) *typeCode = desc.descriptorType;
    Size sz = AEGetDescDataSize(&desc);
    if (actualSize) *actualSize = sz;
    if (dataPtr && maxSize > 0) AEGetDescDataRange(&desc, dataPtr, 0, sz < maxSize ? sz : maxSize);
    AEDisposeDesc(&desc);
    return 0;
}
OSErr AEPutParamDesc(AEDesc *ev, AEKeyword keyword, const AEDesc *desc) {
    if (!ev || !ev->dataHandle || !desc || !desc->dataHandle) return -50;
    NSAppleEventDescriptor *e = (id)ev->dataHandle;
    [e setParamDescriptor:(id)desc->dataHandle forKeyword:keyword];
    return 0;
}
OSErr AEPutParamPtr(AEDesc *ev, AEKeyword keyword, DescType typeCode, const void *dataPtr, Size dataSize) {
    AEDesc tmp;
    OSErr err = AECreateDesc(typeCode, dataPtr, dataSize, &tmp);
    if (err) return err;
    err = AEPutParamDesc(ev, keyword, &tmp);
    AEDisposeDesc(&tmp);
    return err;
}
OSErr AEGetParamDesc(const AEDesc *ev, AEKeyword keyword, DescType desiredType, AEDesc *result) {
    (void)desiredType;
    if (!ev || !ev->dataHandle || !result) return -1701;
    NSAppleEventDescriptor *e = (id)ev->dataHandle;
    NSAppleEventDescriptor *p = [e paramDescriptorForKeyword:keyword];
    if (!p) return -1701;
    result->descriptorType = p.descriptorType;
    result->dataHandle = (AEDataStorage)[p copy];
    return 0;
}
OSErr AEGetParamPtr(const AEDesc *ev, AEKeyword keyword, DescType desiredType, DescType *typeCode,
                    void *dataPtr, Size maxSize, Size *actualSize) {
    AEDesc desc;
    OSErr err = AEGetParamDesc(ev, keyword, desiredType, &desc);
    if (err) return err;
    if (typeCode) *typeCode = desc.descriptorType;
    Size sz = AEGetDescDataSize(&desc);
    if (actualSize) *actualSize = sz;
    if (dataPtr && maxSize > 0) AEGetDescDataRange(&desc, dataPtr, 0, sz < maxSize ? sz : maxSize);
    AEDisposeDesc(&desc);
    return 0;
}
OSErr AEDeleteParam(AEDesc *ev, AEKeyword keyword) {
    if (!ev || !ev->dataHandle) return -50;
    [(NSAppleEventDescriptor *)ev->dataHandle removeParamDescriptorWithKeyword:keyword];
    return 0;
}
OSErr AESizeOfParam(const AEDesc *ev, AEKeyword keyword, DescType *typeCode, Size *dataSize) {
    AEDesc desc;
    OSErr err = AEGetParamDesc(ev, keyword, '****', &desc);
    if (err) return err;
    if (typeCode) *typeCode = desc.descriptorType;
    if (dataSize) *dataSize = AEGetDescDataSize(&desc);
    AEDisposeDesc(&desc);
    return 0;
}
OSErr AEGetAttributeDesc(const AEDesc *ev, AEKeyword keyword, DescType desiredType, AEDesc *result) {
    (void)desiredType;
    if (!ev || !ev->dataHandle || !result) return -1701;
    NSAppleEventDescriptor *p = [(NSAppleEventDescriptor *)ev->dataHandle attributeDescriptorForKeyword:keyword];
    if (!p) return -1701;
    result->descriptorType = p.descriptorType;
    result->dataHandle = (AEDataStorage)[p copy];
    return 0;
}
OSErr AEGetAttributePtr(const AEDesc *ev, AEKeyword keyword, DescType desiredType, DescType *typeCode,
                        void *dataPtr, Size maxSize, Size *actualSize) {
    AEDesc desc;
    OSErr err = AEGetAttributeDesc(ev, keyword, desiredType, &desc);
    if (err) return err;
    if (typeCode) *typeCode = desc.descriptorType;
    Size sz = AEGetDescDataSize(&desc);
    if (actualSize) *actualSize = sz;
    if (dataPtr && maxSize > 0) AEGetDescDataRange(&desc, dataPtr, 0, sz < maxSize ? sz : maxSize);
    AEDisposeDesc(&desc);
    return 0;
}
OSErr AECoerceDesc(const AEDesc *desc, DescType toType, AEDesc *result) {
    if (!desc || !result || desc == result) return -50;
    AEInitializeDesc(result);
    if (toType == desc->descriptorType || toType == '****') return AEDuplicateDesc(desc, result);
    if (!desc->dataHandle) return -1700;
    NSAppleEventDescriptor *d = (id)desc->dataHandle;
    NSAppleEventDescriptor *c = nil;
    if (desc->descriptorType == 'fsrf' && (toType == 'furl' || toType == 'alis')) {
        FSRef reference;
        UInt8 path[PATH_MAX];
        if (d.data.length != sizeof(reference)) return -1700;
        [d.data getBytes:&reference length:sizeof(reference)];
        if (FSRefMakePath(&reference, path, sizeof(path))) return -1700;
        const char *name = (const char *)path;
        NSString *filename = [NSFileManager.defaultManager stringWithFileSystemRepresentation:name length:strlen(name)];
        NSURL *url = filename ? [NSURL fileURLWithPath:filename] : nil;
        c = [NSAppleEventDescriptor descriptorWithFileURL:url];
        if (toType == 'alis') {
            NSData *bookmark = [url bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark
                              includingResourceValuesForKeys:nil relativeToURL:nil error:NULL];
            c = bookmark ? [NSAppleEventDescriptor descriptorWithDescriptorType:toType data:bookmark] : nil;
        }
    } else if (toType == 'fsrf') {
        NSURL *url = d.fileURLValue;
        FSRef reference;
        if (url && !FSPathMakeRef((const UInt8 *)url.fileSystemRepresentation, &reference, NULL))
            c = [NSAppleEventDescriptor descriptorWithDescriptorType:toType bytes:&reference length:sizeof(reference)];
    } else {
        c = [d coerceToDescriptorType:toType];
    }
    if (!c) return -1700;
    result->descriptorType = c.descriptorType;
    result->dataHandle = (AEDataStorage)[c retain];
    return 0;
}
OSErr AECoercePtr(DescType type, const void *bytes, Size length, DescType desired, AEDesc *result) {
    if (!result) return -50;
    AEInitializeDesc(result);
    AEDesc source;
    OSErr status = AECreateDesc(type, bytes, length, &source);
    if (status) return status;
    status = AECoerceDesc(&source, desired, result);
    AEDisposeDesc(&source);
    return status;
}
OSErr AEInstallEventHandler(AEEventClass evClass, AEEventID evID, void *handler, void *refcon, Boolean isSys) {
    (void)evClass; (void)evID; (void)handler; (void)refcon; (void)isSys; return 0;
}
OSErr AERemoveEventHandler(AEEventClass evClass, AEEventID evID, void *handler, Boolean isSys) {
    (void)evClass; (void)evID; (void)handler; (void)isSys; return 0;
}
OSErr AEInstallSpecialHandler(AEKeyword fnClass, void *handler, Boolean isSys) {
    (void)fnClass; (void)handler; (void)isSys; return 0;
}
OSErr AERemoveSpecialHandler(AEKeyword fnClass, void *handler, Boolean isSys) {
    (void)fnClass; (void)handler; (void)isSys; return 0;
}
OSErr AEGetSpecialHandler(AEKeyword fnClass, void **handler, Boolean isSys) {
    (void)fnClass; (void)isSys;
    if (handler) *handler = NULL;
    return -1717;
}
OSErr AEObjectInit(void) { return 0; }
OSStatus AESendMessage(const AEDesc *event, AEDesc *reply, int32_t sendMode, long timeOutInTicks) {
    if (reply) AEInitializeDesc(reply);
    if (!event || !event->dataHandle) return -50;
    NSAppleEventDescriptor *desc = (id)event->dataHandle;
    if (![desc isKindOfClass:NSAppleEventDescriptor.class]) return -50;
    NSError *error = nil;
    NSTimeInterval timeout = (timeOutInTicks > 0) ? ((double)timeOutInTicks / 60.0) : 60.0;
    NSAppleEventDescriptor *rep = [desc sendEventWithOptions:(NSAppleEventSendOptions)sendMode timeout:timeout error:&error];
    if (reply && rep) {
        reply->descriptorType = rep.descriptorType;
        reply->dataHandle = (AEDataStorage)[rep retain];
    }
    if (error) return (OSStatus)(error.code ?: -1708);
    return 0;
}
extern char **NewHandle(long size);
OSStatus AEPrintDescToHandle(const AEDesc *desc, void ***result) {
    if (!result) return -50;
    NSString *s = (desc && desc->dataHandle) ? [(id)desc->dataHandle description] : @"";
    const char *utf8 = s.UTF8String ?: "";
    size_t len = strlen(utf8);
    void **h = (void **)NewHandle((long)(len + 1));
    if (!h || !*h) return -108;
    memcpy(*h, utf8, len + 1);
    *result = h;
    return 0;
}
CFURLRef LSCopyDefaultApplicationURLForContentType(CFStringRef inContentType, uint32_t inRoleMask, CFErrorRef *outError) {
    (void)inContentType; (void)inRoleMask;
    if (outError) *outError = NULL;
    return NULL;
}
OSErr CreateObjSpecifier(DescType desiredClass, AEDesc *theContainer, DescType keyForm,
                         AEDesc *keyData, Boolean disposeInputs, AEDesc *objSpecifier) {
    (void)desiredClass; (void)keyForm;
    if (objSpecifier) AECreateList(NULL, 0, 1, objSpecifier);
    if (disposeInputs) {
        if (theContainer) AEDisposeDesc(theContainer);
        if (keyData) AEDisposeDesc(keyData);
    }
    return 0;
}

/* ---------------- Gestalt & DateTime ---------------- */
OSErr Gestalt(uint32_t selector, int32_t *response) {
    if (!response) return -50;
    switch (selector) {
    case 'sysv': *response = 0x10F0; return 0;
    case 'sys1': *response = 15; return 0;
    case 'sys2': *response = 6; return 0;
    case 'sys3': *response = 0; return 0;
    case 'bclk': *response = 100000000; return 0;
    case 'pclk': *response = 1000000000; return 0;
    default: *response = 0; return -5551; /* gestaltUndefSelectorErr */
    }
}
OSStatus UCConvertCFAbsoluteTimeToLongDateTime(CFAbsoluteTime t, int64_t *ldt) {
    if (!ldt) return -50;
    *ldt = (int64_t)(t + 3061152000.0);
    return 0;
}
OSStatus UCConvertLongDateTimeToCFAbsoluteTime(int64_t ldt, CFAbsoluteTime *t) {
    if (!t) return -50;
    *t = (CFAbsoluteTime)ldt - 3061152000.0;
    return 0;
}

/* ---------------- Text Encoding Converter (TEC) ---------------- */
typedef uint32_t TextEncoding;
typedef struct { TextEncoding src, dst; } MineTECConverter;

TextEncoding CreateTextEncoding(uint32_t base, uint32_t variant, uint32_t format) {
    return (base & 0xFFFFu) | ((variant & 0xFFu) << 16) | ((format & 0xFFu) << 24);
}
uint32_t GetTextEncodingBase(TextEncoding enc) { return enc & 0xFFFFu; }
uint32_t GetTextEncodingVariant(TextEncoding enc) { return (enc >> 16) & 0xFFu; }
uint32_t GetTextEncodingFormat(TextEncoding enc) { return (enc >> 24) & 0xFFu; }
OSStatus UpgradeScriptInfoToTextEncoding(int16_t script, int16_t lang, int16_t region, const unsigned char *fontName, TextEncoding *enc) {
    (void)lang; (void)region; (void)fontName;
    if (!enc) return -50;
    *enc = (script >= 0) ? (TextEncoding)script : 0;
    return 0;
}
OSStatus CreateTextToUnicodeInfo(void *mapping, void **info) {
    (void)mapping;
    if (!info) return -50;
    MineTECConverter *c = calloc(1, sizeof(*c));
    c->src = 0; c->dst = 0x0100;
    *info = c;
    return 0;
}
OSStatus DisposeTextToUnicodeInfo(void **info) {
    if (info && *info) { free(*info); *info = NULL; }
    return 0;
}
OSStatus DisposeUnicodeToTextInfo(void **info) {
    if (info && *info) { free(*info); *info = NULL; }
    return 0;
}
OSStatus ConvertFromTextToUnicode(void *info, size_t inLen, const void *inBuf, uint32_t flags,
                                  size_t offsetCount, void *inOffsets, size_t *outOffsetCount, void *outOffsets,
                                  size_t outBufLen, size_t *inRead, size_t *outLen, uint16_t *outBuf) {
    (void)info; (void)flags; (void)offsetCount; (void)inOffsets; (void)outOffsets;
    if (outOffsetCount) *outOffsetCount = 0;
    if (inRead) *inRead = 0;
    if (outLen) *outLen = 0;
    if (!inBuf || !outBuf) return -50;
    NSString *s = [[[NSString alloc] initWithBytes:inBuf length:inLen encoding:NSUTF8StringEncoding] autorelease];
    if (!s) s = [[[NSString alloc] initWithBytes:inBuf length:inLen encoding:NSISOLatin1StringEncoding] autorelease];
    NSUInteger n = s.length;
    NSUInteger maxChars = outBufLen / 2;
    if (n > maxChars) n = maxChars;
    [s getCharacters:outBuf range:NSMakeRange(0, n)];
    if (inRead) *inRead = inLen;
    if (outLen) *outLen = n * 2;
    return 0;
}
OSStatus TECCreateConverter(void **conv, TextEncoding inputEnc, TextEncoding outputEnc) {
    if (!conv) return -50;
    MineTECConverter *c = calloc(1, sizeof(*c));
    c->src = inputEnc; c->dst = outputEnc;
    *conv = c;
    return 0;
}
OSStatus TECDisposeConverter(void *conv) { free(conv); return 0; }
OSStatus TECConvertText(void *conv, const uint8_t *inBuf, size_t inLen, size_t *actualIn,
                        uint8_t *outBuf, size_t outBufLen, size_t *actualOut) {
    (void)conv;
    size_t n = inLen < outBufLen ? inLen : outBufLen;
    if (outBuf && inBuf && n) memcpy(outBuf, inBuf, n);
    if (actualIn) *actualIn = n;
    if (actualOut) *actualOut = n;
    return 0;
}
OSStatus TECFlushText(void *conv, uint8_t *outBuf, size_t outBufLen, size_t *actualOut) {
    (void)conv; (void)outBuf; (void)outBufLen;
    if (actualOut) *actualOut = 0;
    return 0;
}
OSStatus TECCountAvailableSniffers(size_t *count) { if (count) *count = 0; return 0; }
OSStatus TECGetAvailableSniffers(TextEncoding *encs, size_t maxCount, size_t *actual) {
    (void)encs; (void)maxCount;
    if (actual) *actual = 0;
    return 0;
}
OSStatus TECCreateSniffer(void **sniffer, TextEncoding *encs, size_t count) {
    (void)encs; (void)count;
    if (!sniffer) return -50;
    *sniffer = calloc(1, 16);
    return 0;
}
OSStatus TECDisposeSniffer(void *sniffer) { free(sniffer); return 0; }
OSStatus TECSniffTextEncoding(void *sniffer, const uint8_t *inText, size_t inLen, TextEncoding *encs,
                              size_t maxEncs, size_t *numErrs, size_t maxErrs, size_t *numFeats, size_t maxFeats) {
    (void)sniffer; (void)inText; (void)inLen; (void)encs; (void)maxEncs; (void)maxErrs; (void)maxFeats;
    if (numErrs) *numErrs = 0;
    if (numFeats) *numFeats = 0;
    return 0;
}
OSStatus TECGetTextEncodingFromInternetName(TextEncoding *enc, CFStringRef name) {
    if (!enc) return -50;
    NSString *s = [(NSString *)name lowercaseString];
    if ([s isEqualToString:@"utf-8"] || [s isEqualToString:@"utf8"]) *enc = 0x08000100u;
    else if ([s isEqualToString:@"utf-16"] || [s isEqualToString:@"utf16"]) *enc = 0x00000100u;
    else if ([s isEqualToString:@"us-ascii"] || [s isEqualToString:@"ascii"]) *enc = 0x00000600u;
    else *enc = 0x00000201u; /* ISO-8859-1 */
    return 0;
}
OSStatus TECGetTextEncodingInternetName(TextEncoding enc, CFStringRef *name) {
    if (!name) return -50;
    if (enc == 0x08000100u) *name = CFSTR("UTF-8");
    else if (enc == 0x00000100u) *name = CFSTR("UTF-16");
    else if (enc == 0x00000600u) *name = CFSTR("US-ASCII");
    else *name = CFSTR("ISO-8859-1");
    return 0;
}

/* ---------------- Legacy File Manager (FS*) ---------------- */
static NSString *fsRefPath(const FSRef *ref) {
    if (!ref) return nil;
    uint8_t buf[4096] = {0};
    if (FSRefMakePath(ref, buf, sizeof(buf)) != 0) return nil;
    return [NSString stringWithUTF8String:(const char *)buf];
}
OSErr FSMakeFSRefUnicode(const FSRef *parentRef, size_t nameLength, const uint16_t *name,
                         uint32_t textEncodingHint, FSRef *newRef) {
    (void)textEncodingHint;
    if (!parentRef || !name || !newRef) return -50;
    NSString *base = fsRefPath(parentRef);
    if (!base) return -43;
    NSString *child = [NSString stringWithCharacters:name length:nameLength];
    NSString *full = [base stringByAppendingPathComponent:child];
    return (OSErr)FSPathMakeRef((const uint8_t *)full.UTF8String, newRef, NULL);
}
OSErr FSCreateDirectoryUnicode(const FSRef *parentRef, size_t nameLength, const uint16_t *name,
                               uint32_t whichInfo, const void *catalogInfo, FSRef *newRef, void *newSpec, uint32_t *newDirID) {
    (void)whichInfo; (void)catalogInfo; (void)newSpec; (void)newDirID;
    if (!parentRef || !name) return -50;
    NSString *base = fsRefPath(parentRef);
    if (!base) return -43;
    NSString *full = [base stringByAppendingPathComponent:[NSString stringWithCharacters:name length:nameLength]];
    if (mkdir(full.UTF8String, 0755) != 0) return -48;
    if (newRef) FSPathMakeRef((const uint8_t *)full.UTF8String, newRef, NULL);
    return 0;
}
OSErr FSCreateFileUnicode(const FSRef *parentRef, size_t nameLength, const uint16_t *name,
                          uint32_t whichInfo, const void *catalogInfo, FSRef *newRef, void *newSpec) {
    (void)whichInfo; (void)catalogInfo; (void)newSpec;
    if (!parentRef || !name) return -50;
    NSString *base = fsRefPath(parentRef);
    if (!base) return -43;
    NSString *full = [base stringByAppendingPathComponent:[NSString stringWithCharacters:name length:nameLength]];
    int fd = open(full.UTF8String, O_CREAT | O_EXCL | O_RDWR, 0644);
    if (fd < 0) return -48;
    close(fd);
    if (newRef) FSPathMakeRef((const uint8_t *)full.UTF8String, newRef, NULL);
    return 0;
}
OSErr FSRenameUnicode(const FSRef *ref, size_t nameLength, const uint16_t *name, uint32_t hint, FSRef *newRef) {
    (void)hint;
    if (!ref || !name) return -50;
    NSString *oldPath = fsRefPath(ref);
    if (!oldPath) return -43;
    NSString *newPath = [[oldPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:[NSString stringWithCharacters:name length:nameLength]];
    if (rename(oldPath.UTF8String, newPath.UTF8String) != 0) return -43;
    if (newRef) FSPathMakeRef((const uint8_t *)newPath.UTF8String, newRef, NULL);
    return 0;
}
OSErr FSSetCatalogInfo(const FSRef *ref, uint32_t whichInfo, const void *catalogInfo) {
    (void)ref; (void)whichInfo; (void)catalogInfo;
    return 0;
}
OSStatus FSMoveObjectToTrashSync(const FSRef *source, FSRef *target, uint32_t options) {
    (void)target; (void)options;
    NSString *path = fsRefPath(source);
    if (!path) return -43;
    return [[NSFileManager defaultManager] removeItemAtPath:path error:nil] ? 0 : -43;
}
OSErr FSOpenFork(const FSRef *ref, size_t forkNameLen, const uint16_t *forkName, int8_t permissions, int16_t *forkRefNum) {
    (void)forkNameLen; (void)forkName;
    if (!ref || !forkRefNum) return -50;
    NSString *path = fsRefPath(ref);
    if (!path) return -43;
    int flags = (permissions == 2 || permissions == 3) ? O_RDWR : O_RDONLY;
    int fd = open(path.UTF8String, flags);
    if (fd < 0) return -43;
    *forkRefNum = (int16_t)fd;
    return 0;
}
OSErr FSWriteFork(int16_t forkRefNum, uint16_t posMode, int64_t posOffset, uint32_t requestCount,
                  const void *buffer, uint32_t *actualCount) {
    (void)posMode; (void)posOffset;
    if (actualCount) *actualCount = 0;
    if (forkRefNum < 0 || (!buffer && requestCount)) return -50;
    ssize_t w = write(forkRefNum, buffer, requestCount);
    if (w < 0) return -36;
    if (actualCount) *actualCount = (uint32_t)w;
    return 0;
}
OSErr FSCloseFork(int16_t forkRefNum) {
    if (forkRefNum < 0) return -50;
    close(forkRefNum);
    return 0;
}

/* ---------------- LaunchServices additions ---------------- */
OSStatus LSFindApplicationForInfo(uint32_t inCreator, CFStringRef inBundleID, CFStringRef inName,
                                  FSRef *outAppRef, CFURLRef *outAppURL) {
    (void)inCreator; (void)inBundleID; (void)inName; (void)outAppRef;
    if (outAppURL) *outAppURL = NULL;
    return -10814; /* kLSApplicationNotFoundErr */
}
OSStatus LSGetApplicationForInfo(uint32_t inType, uint32_t inCreator, CFStringRef inExtension,
                                 uint32_t inRoleMask, FSRef *outAppRef, CFURLRef *outAppURL) {
    (void)inType; (void)inCreator; (void)inExtension; (void)inRoleMask; (void)outAppRef;
    if (outAppURL) *outAppURL = NULL;
    return -10814;
}
OSStatus LSOpenFSRef(const FSRef *inRef, FSRef *outLaunchedRef) {
    (void)inRef; (void)outLaunchedRef;
    return -10810;
}
