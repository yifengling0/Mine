/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFNumber.h>
#import <Security/SecStaticCode.h>
#import <Security/SecTask.h>
#import <CommonCrypto/CommonDigest.h>
#import "CodeSignature.h"
#import "SecRequirementPrivate.h"
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mine/codesign_cms_abi.h>
#include <mine/loaded_signature.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <string.h>

const CFStringRef kSecCodeInfoIdentifier=(CFStringRef)@"identifier", kSecCodeInfoFlags=(CFStringRef)@"flags",
    kSecCodeInfoTeamIdentifier=(CFStringRef)@"teamid", kSecCodeInfoMainExecutable=(CFStringRef)@"main-executable",
    kSecCodeInfoUnique=(CFStringRef)@"unique", kSecCodeInfoDigestAlgorithm=(CFStringRef)@"digest-algorithm",
    kSecCodeInfoCMS=(CFStringRef)@"cms", kSecCodeInfoEntitlements=(CFStringRef)@"entitlements",
    kSecCodeInfoEntitlementsDict=(CFStringRef)@"entitlements-dict";
@interface MineStaticCode : NSObject { @public NSURL *url; }
@end
@implementation MineStaticCode
- (void)dealloc { [url release]; [super dealloc]; }
@end
@interface MineRunningCode : MineStaticCode @end
@implementation MineRunningCode @end
CFTypeID SecCodeGetTypeID(void) { return (CFTypeID)MineRunningCode.class; }
CFTypeID SecStaticCodeGetTypeID(void) { return (CFTypeID)MineStaticCode.class; }

static OSStatus signingStatus(const char *function, SecCSFlags flags, OSStatus status) {
    if (getenv("MINE_TRACE_CODE_SIGNING"))
        fprintf(stderr, "mine: %s flags=0x%x result=%d\n", function, flags, status);
    return status;
}

OSStatus SecStaticCodeCreateWithPath(CFURLRef path,SecCSFlags flags,SecStaticCodeRef *out) {
    if (!out) return errSecParam;
    *out=NULL;
    if (flags || ![(id)path isKindOfClass:NSURL.class] || ![(NSURL *)path isFileURL]) return errSecParam;
    NSString *file=[(NSURL *)path path]; BOOL directory=NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:file isDirectory:&directory]) return errSecCSNoSuchCode;
    if (directory) file=[NSBundle bundleWithPath:file].executablePath;
    if (!file) return errSecCSBadObjectFormat;
    MineStaticCode *code=[MineStaticCode new]; code->url=[[NSURL fileURLWithPath:file] retain];
    *out=(SecStaticCodeRef)code;return errSecSuccess;
}
OSStatus SecCodeCopySelf(SecCSFlags flags,SecCodeRef *out) {
    if (!out) return signingStatus(__func__, flags, errSecParam);
    *out=NULL;
    if (flags) return signingStatus(__func__, flags, errSecParam);
    uint32_t length = 0;
    _NSGetExecutablePath(NULL, &length);
    if (!length) return signingStatus(__func__, flags, errSecCSNoSuchCode);
    char *path = malloc(length);
    if (!path) return signingStatus(__func__, flags, errSecAllocate);
    NSString *filePath = _NSGetExecutablePath(path, &length) ? nil :
        [NSFileManager.defaultManager stringWithFileSystemRepresentation:path length:strlen(path)];
    free(path);
    NSURL *file = filePath ? [NSURL fileURLWithPath:filePath] : nil;
    if (!file) return signingStatus(__func__, flags, errSecCSNoSuchCode);
    MineRunningCode *code=[MineRunningCode new]; code->url=[file retain];
    *out=(SecCodeRef)code;
    return signingStatus(__func__, flags, errSecSuccess);
}

OSStatus SecCodeCopyGuestWithAttributes(SecCodeRef host, CFDictionaryRef attributes,
                                        SecCSFlags flags, SecCodeRef *out) {
    if (!out) return errSecParam;
    if (flags) return errSecCSInvalidFlags;
    if (host)
        return [(id)host isKindOfClass:MineRunningCode.class] ? errSecCSNotAHost : errSecCSInvalidObjectRef;
    if (!attributes) return errSecCSNoSuchCode;
    if (![(id)attributes isKindOfClass:NSDictionary.class]) return errSecCSInvalidAttributeValues;
    NSDictionary *selectors = (NSDictionary *)attributes;
    if (!selectors.count) return errSecCSNoSuchCode;
    CFNumberRef pid = (CFNumberRef)selectors[(id)kSecGuestAttributePid];
    NSData *audit = selectors[(id)kSecGuestAttributeAudit];
    if (selectors.count != (NSUInteger)(!!pid + !!audit)) return errSecCSUnsupportedGuestAttributes;
    if (pid) {
        int32_t value;
        if (CFGetTypeID(pid) != CFNumberGetTypeID() ||
            !CFNumberGetValue(pid, kCFNumberSInt32Type, &value) || value <= 0)
            return errSecCSInvalidAttributeValues;
        if (value != getpid()) return errSecCSNoSuchCode;
    }
    if (audit) {
        audit_token_t self = {0};
        if (![audit isKindOfClass:NSData.class] || audit.length != sizeof(self))
            return errSecCSInvalidAttributeValues;
        mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
        if (task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&self, &count) != KERN_SUCCESS ||
            count != TASK_AUDIT_TOKEN_COUNT || memcmp(audit.bytes, &self, sizeof(self)) != 0)
            return errSecCSNoSuchCode;
    }
    SecCodeRef guest = NULL;
    OSStatus status = SecCodeCopySelf(0, &guest);
    if (status == errSecSuccess) *out = guest;
    return status;
}
static CodeBytes architecture(CodeBytes file) {
    if (file.n < 8) return (CodeBytes){0};
    const uint32_t magic = codeBig32(file.p);
    if (magic != 0xcafebabe && magic != 0xcafebabf) return file;
    const uint32_t count = codeBig32(file.p + 4);
    const uint32_t stride = magic == 0xcafebabf ? 32 : 20;
    if (count > (file.n - 8) / stride) return (CodeBytes){0};
#if defined(__arm64__) || defined(__aarch64__)
    const uint32_t cpu = 0x100000c, preferred = 0;
#else
    const uint32_t cpu = 0x1000007, preferred = 3;
#endif
    CodeBytes best = {0};
    for (uint32_t i = 0; i < count; ++i) {
        const uint8_t *entry = file.p + 8 + (size_t)i * stride;
        if (codeBig32(entry) != cpu) continue;
        const CodeBytes slice = stride == 32
            ? codeBytesPart(file, codeBig64(entry + 8), codeBig64(entry + 16))
            : codeBytesPart(file, codeBig32(entry + 8), codeBig32(entry + 12));
        if (!slice.p) return (CodeBytes){0};
        if ((codeBig32(entry + 4) & 0xffffff) == preferred) return slice;
        if (!best.p) best = slice;
    }
    return best;
}

static NSString *nameAt(CodeBytes directory, uint32_t offset) {
    if (!offset || offset >= directory.n) return nil;
    const char *begin = (const char *)directory.p + offset;
    const char *end = memchr(begin, 0, directory.n - offset);
    return end && end != begin
        ? [[[NSString alloc] initWithBytes:begin length:end - begin encoding:NSUTF8StringEncoding] autorelease] : nil;
}

static size_t codeDigest(uint8_t algorithm, const uint8_t *data, size_t length, uint8_t *result) {
    if (length > UINT32_MAX) return 0;
    switch (algorithm) {
        case 1: CC_SHA1(data, (CC_LONG)length, result); return 20;
        case 2: CC_SHA256(data, (CC_LONG)length, result); return 32;
        case 3: CC_SHA256(data, (CC_LONG)length, result); return 20;
        case 4: CC_SHA384(data, (CC_LONG)length, result); return 48;
        case 5: CC_SHA512(data, (CC_LONG)length, result); return 64;
        default: return 0;
    }
}

static NSString *codeTeam(CodeBytes directory) {
    return codeBig32(directory.p + 8) >= 0x20200 && directory.n >= 52
        ? nameAt(directory, codeBig32(directory.p + 48)) : nil;
}

static NSString *hexRequirementHash(const uint8_t *hash) {
    NSMutableString *hex = [NSMutableString stringWithString:@"cdhash H\""];
    for (unsigned i = 0; i < 20; ++i) [hex appendFormat:@"%02x", (unsigned)hash[i]];
    [hex appendString:@"\""];
    return hex;
}

static CodeBytes readRequirementData(CodeBytes *expression) {
    if (expression->n < 4) return (CodeBytes){0};
    const uint32_t size = codeBig32(expression->p);
    const uint64_t fieldSize = 4 + ((uint64_t)size + 3) / 4 * 4;
    if (fieldSize > expression->n) return (CodeBytes){0};
    CodeBytes data = { expression->p + 4, size };
    expression->p += fieldSize;
    expression->n -= fieldSize;
    return data;
}

// Expression-kind requirements use network-byte-order prefix opcodes. The
// textual parser is also used when the caller supplies a requirement directly.
static NSString *requirementExpression(CodeBytes *expression, unsigned depth, OSStatus *status) {
    if (depth > 32 || expression->n < 4) {
        *status = errSecCSReqInvalid;
        return nil;
    }
    const uint32_t op = codeBig32(expression->p);
    expression->p += 4;
    expression->n -= 4;
    switch (op) {
    case 0: return @"false";
    case 1: return @"true";
    case 2: {
        const CodeBytes data = readRequirementData(expression);
        NSString *identifier = data.p ? [[[NSString alloc] initWithBytes:data.p length:data.n
                                                               encoding:NSUTF8StringEncoding] autorelease] : nil;
        if (!identifier.length || memchr(data.p, 0, data.n)) break;
        identifier = [identifier stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
        identifier = [identifier stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
        return [NSString stringWithFormat:@"identifier \"%@\"", identifier];
    }
    case 3: return @"anchor apple";
    case 6: case 7: {
        NSString *left = requirementExpression(expression, depth + 1, status);
        NSString *right = left ? requirementExpression(expression, depth + 1, status) : nil;
        return right ? [NSString stringWithFormat:@"(%@ %@ %@)", left, op == 6 ? @"and" : @"or", right] : nil;
    }
    case 8: {
        const CodeBytes hash = readRequirementData(expression);
        if (hash.n == 20) return hexRequirementHash(hash.p);
        break;
    }
    case 9: {
        NSString *subexpression = requirementExpression(expression, depth + 1, status);
        return subexpression ? [NSString stringWithFormat:@"!(%@)", subexpression] : nil;
    }
    case 15: return @"anchor apple generic";
    default: *status = errSecCSReqUnsupported; return nil;
    }
    *status = errSecCSReqInvalid;
    return nil;
}

static OSStatus designatedRequirement(const CodeSignature *signature, const uint8_t *hash,
                                      SecRequirementRef *result) {
    const CodeBytes directory = signature->directory;
    const CodeBytes requirements = signature->requirements;
    if (requirements.n) {
        CodeBytes slot;
        OSStatus status = codeGetSlot(directory, 2, &slot);
        if (!status) status = codeCheckSlot(slot, requirements, directory.p[37], codeDigest);
        if (status) return status;
        if (requirements.n < 12) return errSecCSReqInvalid;
        uint32_t count = codeBig32(requirements.p + 8);
        if (count > (requirements.n - 12) / 8) return errSecCSReqInvalid;
        CodeBytes designated = {0};
        for (uint32_t i = 0; i < count; ++i) {
            const uint8_t *entry = requirements.p + 12 + 8ull * i;
            if (codeBig32(entry) != 3) continue;
            const uint32_t offset = codeBig32(entry + 4);
            const CodeBytes header = codeBytesPart(requirements, offset, 12);
            if (designated.p || !header.p || offset < 12 + 8ull * count ||
                codeBig32(header.p) != 0xfade0c00) return errSecCSReqInvalid;
            if (codeBig32(header.p + 8) != 1) return errSecCSReqUnsupported;
            designated = codeBytesPart(requirements, offset, codeBig32(header.p + 4));
            if (designated.n < 16) return errSecCSReqInvalid;
        }
        if (designated.p) {
            CodeBytes expression = { designated.p + 12, designated.n - 12 };
            NSString *text = requirementExpression(&expression, 0, &status);
            if (!text) return status;
            if (expression.n) return errSecCSReqInvalid;
            return SecRequirementCreateWithString((CFStringRef)text, 0, result);
        }
    }
    const uint32_t adhoc = 2;
    if (signature->cms.n || !(codeBig32(directory.p + 12) & adhoc)) return errSecCSReqUnsupported;
    return SecRequirementCreateWithString((CFStringRef)hexRequirementHash(hash), 0, result);
}

static const CFStringRef MineDesignatedRequirement = CFSTR("designated-requirement");

static OSStatus copySignatureInformation(const CodeSignature *signature, SecCSFlags flags,
                                             NSMutableDictionary *info) {
    const CodeBytes directory = signature->directory;
    NSString *identifier = nameAt(directory, codeBig32(directory.p + 20));
    if (!identifier) return errSecCSBadObjectFormat;
    const uint8_t algorithm = directory.p[37];
    uint8_t hash[64];
    if (codeDigest(algorithm, directory.p, directory.n, hash) != directory.p[36] || directory.p[36] < 20)
        return errSecCSNotSupported;
    info[(id)kSecCodeInfoIdentifier] = identifier;
    info[(id)kSecCodeInfoFlags] = @(codeBig32(directory.p + 12));
    info[(id)kSecCodeInfoDigestAlgorithm] = @(algorithm);
    info[(id)kSecCodeInfoUnique] = [NSData dataWithBytes:hash length:20];
    if (flags & kSecCSRequirementInformation) {
        SecRequirementRef requirement = NULL;
        OSStatus status = designatedRequirement(signature, hash, &requirement);
        if (status) return status;
        info[(id)MineDesignatedRequirement] = (id)requirement;
        CFRelease(requirement);
    }
    if (!(flags & kSecCSSigningInformation)) return errSecSuccess;

    NSString *team = codeTeam(directory);
    if (team) info[(id)kSecCodeInfoTeamIdentifier] = team;
    if (signature->cms.n) info[(id)kSecCodeInfoCMS] = [NSData dataWithBytes:signature->cms.p length:signature->cms.n];
    const CodeBytes entitlements = signature->entitlements;
    if (entitlements.n) {
        CodeBytes expected;
        OSStatus status = codeGetSlot(directory, 5, &expected);
        if (!status) status = codeCheckSlot(expected, entitlements, algorithm, codeDigest);
        if (status) return status;
        NSData *data = [NSData dataWithBytes:entitlements.p + 8 length:entitlements.n - 8];
        id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                              format:NULL error:NULL];
        if (![plist isKindOfClass:NSDictionary.class]) return errSecDecode;
        info[(id)kSecCodeInfoEntitlements] = [NSData dataWithBytes:entitlements.p length:entitlements.n];
        info[(id)kSecCodeInfoEntitlementsDict] = plist;
    }
    return errSecSuccess;
}

static NSString *bundleContents(MineStaticCode *code) {
    NSString *macOS = code->url.path.stringByDeletingLastPathComponent;
    NSString *contents = macOS.stringByDeletingLastPathComponent;
    return [macOS.lastPathComponent isEqualToString:@"MacOS"] &&
           [contents.lastPathComponent isEqualToString:@"Contents"] ? contents : nil;
}

static OSStatus checkIdentitySlots(MineStaticCode *code, const CodeSignature *signature, BOOL dynamic) {
    const CodeBytes directory = signature->directory;
    const uint32_t slots = codeBig32(directory.p + 24);
    if (slots > 7) return errSecCSNotSupported;
    for (unsigned slot = 1; slot <= 7; ++slot) {
        CodeBytes expected;
        OSStatus status = codeGetSlot(directory, slot, &expected);
        if (status) return status;
        CodeBytes contents = {0};
        NSData *external = nil;
        switch (slot) {
        case 1: case 3:
            if (expected.n) {
                // Dynamic identity checks the seal itself. Static validation
                // also needs every resource and nested code object in that seal.
                if (slot == 3 && !dynamic) return errSecCSNotSupported;
                NSString *root = bundleContents(code);
                if (!root) return errSecCSNotSupported;
                NSString *path = slot == 1 ? @"Info.plist" : @"_CodeSignature/CodeResources";
                external = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:path]
                                                options:NSDataReadingMappedIfSafe error:NULL];
                contents = (CodeBytes){external.bytes, external.length};
            }
            break;
        case 2: contents = signature->requirements; break;
        case 5: contents = signature->entitlements; break;
        case 7: contents = signature->derEntitlements; break;
        default:
            if (expected.n) return errSecCSNotSupported;
            break;
        }
        status = codeCheckSlot(expected, contents, directory.p[37], codeDigest);
        if (status) return status;
    }
    return errSecSuccess;
}

static OSStatus checkSignatureIdentity(MineStaticCode *code, const CodeSignature *signature,
                                       BOOL dynamic, SecRequirementRef requirement) {
    const CodeBytes directory = signature->directory;
    const CodeBytes primary = signature->primaryDirectory;
    const uint32_t flags = codeBig32(directory.p + 12);
    const uint8_t adHoc = (flags & 2) != 0;
    const BOOL hasSigner = signature->cms.n != 0;
    if (adHoc == hasSigner) return errSecCSBadObjectFormat;
    NSString *identifier = nameAt(directory, codeBig32(directory.p + 20));
    if (!identifier) return errSecCSBadObjectFormat;

    struct mine_codesign_cms_facts signer = {0};
    const BOOL useAlternate = primary.p != directory.p;
    uint8_t hash[64];
    if (hasSigner) {
        if (directory.p[37] == 1) return errSecCSNotSupported;
        if (flags != codeBig32(primary.p + 12)) return errSecCSBadObjectFormat;
        const int32_t result = mine_host_codesign_verify_detached_cms(signature->cms.p, signature->cms.n,
                                                                      primary.p, primary.n, &signer);
        if (result == MINE_CODESIGN_UNSUPPORTED_SIGNER || result == MINE_CODESIGN_UNAVAILABLE)
            return errSecCSNotSupported;
        if (result != MINE_CODESIGN_OK) return errSecCSSignatureFailed;
        if (useAlternate &&
            (codeDigest(directory.p[37], directory.p, directory.n, hash) != sizeof(signer.alternate_sha256) ||
             memcmp(hash, signer.alternate_sha256, sizeof(signer.alternate_sha256))))
            return errSecCSSignatureFailed;
        NSString *team = codeTeam(directory);
        if (!team || strcmp(team.UTF8String, signer.team_identifier)) return errSecCSSignatureFailed;
    }
    OSStatus status = checkIdentitySlots(code, signature, dynamic);
    if (status || !requirement) return status;

    if (!useAlternate && codeDigest(directory.p[37], directory.p, directory.n, hash) < 20)
        return errSecCSNotSupported;
    CFDataRef cdhash = (CFDataRef)[NSData dataWithBytes:hash length:20];
    if (hasSigner)
        return MineSecRequirementEvaluateVerifiedSigner(requirement, (CFStringRef)identifier, cdhash, &signer);
    return MineSecRequirementEvaluateVerified(requirement, (CFStringRef)identifier, cdhash);
}

static OSStatus readDiskCode(MineStaticCode *code, SecCSFlags flags, NSMutableDictionary *info,
                             BOOL validity, SecRequirementRef requirement) {
    const int fd = open(code->url.path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return errSecCSNoSuchCode;
    struct stat st;
    const BOOL regular = !fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size > 0;
    void *view = regular ? mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0) : MAP_FAILED;
    close(fd);
    if (view == MAP_FAILED) return errSecCSBadObjectFormat;
    @try {
        const CodeBytes slice = architecture((CodeBytes){view, (size_t)st.st_size});
        CodeBytes blob;
        uint32_t offset;
        OSStatus status = codeFindSignature(slice, &offset, &blob);
        if (status) return !validity && status == errSecCSUnsigned ? errSecSuccess : status;
        CodeSignature signature;
        status = codeReadSignature(blob, &signature);
        if (status) return status;
        if (!validity) return copySignatureInformation(&signature, flags, info);
        status = codeCheckPages(slice, offset, &signature, codeDigest);
        return status ? status : checkSignatureIdentity(code, &signature, NO, requirement);
    } @finally { munmap(view, (size_t)st.st_size); }
}

static OSStatus readLoadedCode(MineRunningCode *code, SecCSFlags flags, NSMutableDictionary *info,
                               BOOL validity, BOOL dynamic, SecRequirementRef requirement) {
    struct mine_loaded_signature result;
    OSStatus status = mine_host_loaded_signature(0, NULL, 0, &result);
    if (status) return !validity && status == errSecCSUnsigned ? errSecSuccess : status;
    NSMutableData *source = [NSMutableData dataWithLength:result.length];
    if (!source) return errSecAllocate;
    status = mine_host_loaded_signature(validity, source.mutableBytes, source.length, &result);
    if (status) return status;
    CodeSignature signature;
    status = codeReadSignature((CodeBytes){source.bytes, result.length}, &signature);
    if (status) return status;
    if (!validity) return copySignatureInformation(&signature, flags, info);
    return checkSignatureIdentity(code, &signature, dynamic, requirement);
}

OSStatus SecCodeCopySigningInformation(SecStaticCodeRef reference, SecCSFlags flags, CFDictionaryRef *out) {
    if (!out) return signingStatus(__func__, flags, errSecParam);
    *out = NULL;
    if (![(id)reference isKindOfClass:MineStaticCode.class])
        return signingStatus(__func__, flags, errSecCSInvalidObjectRef);
    if (flags & ~(kSecCSSigningInformation | kSecCSRequirementInformation)) return signingStatus(__func__, flags, errSecCSNotSupported);
    MineStaticCode *code = (id)reference;
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:code->url
                                                                   forKey:(id)kSecCodeInfoMainExecutable];
    OSStatus result = [code isKindOfClass:MineRunningCode.class]
        ? readLoadedCode((MineRunningCode *)code, flags, info, NO, NO, NULL)
        : readDiskCode(code, flags, info, NO, NULL);
    if (!result) *out = (CFDictionaryRef)[info copy];
    return signingStatus(__func__, flags, result);
}
OSStatus SecCodeCopyDesignatedRequirement(SecCodeRef code, SecCSFlags flags, SecRequirementRef *result) {
    if (!result) return errSecParam;
    *result = NULL;
    if (flags) return errSecCSInvalidFlags;
    CFDictionaryRef info = NULL;
    OSStatus status = SecCodeCopySigningInformation((SecStaticCodeRef)code, kSecCSRequirementInformation, &info);
    if (status) return status;
    SecRequirementRef requirement = CFDictionaryGetValue(info, MineDesignatedRequirement);
    if (requirement) *result = (SecRequirementRef)CFRetain(requirement);
    CFRelease(info);
    return *result ? errSecSuccess : errSecCSUnsigned;
}

OSStatus SecStaticCodeCheckValidity(SecStaticCodeRef reference, SecCSFlags flags,
                                    SecRequirementRef requirement) {
    MineStaticCode *code = (id)reference;
    if (![code isKindOfClass:MineStaticCode.class]) return errSecCSInvalidObjectRef;
    // This verifier uses only the embedded chain and locally pinned anchors.
    if (flags & ~kSecCSNoNetworkAccess) return errSecCSNotSupported;
    if ([code isKindOfClass:MineRunningCode.class])
        return readLoadedCode((MineRunningCode *)code, flags, nil, YES, NO, requirement);
    return readDiskCode(code, flags, nil, YES, requirement);
}
OSStatus SecStaticCodeCheckValidityWithErrors(SecStaticCodeRef code, SecCSFlags flags,
                                              SecRequirementRef requirement, CFErrorRef *error) {
    const OSStatus result = SecStaticCodeCheckValidity(code, flags, requirement);
    if (error) *error = result ? CFErrorCreate(NULL, (CFStringRef)NSOSStatusErrorDomain, result, NULL) : NULL;
    return result;
}
OSStatus SecCodeCheckValidity(SecCodeRef code, SecCSFlags flags, SecRequirementRef requirement) {
    if (![(id)code isKindOfClass:MineRunningCode.class])
        return signingStatus(__func__, flags, errSecCSInvalidObjectRef);
    if (flags & ~kSecCSNoNetworkAccess) return signingStatus(__func__, flags, errSecCSNotSupported);
    const OSStatus status = readLoadedCode((MineRunningCode *)code, flags, nil, YES, YES, requirement);
    return signingStatus(__func__, flags, status);
}

OSStatus SecCodeCheckValidityWithErrors(SecCodeRef code, SecCSFlags flags,
                                       SecRequirementRef requirement, CFErrorRef *error) {
    OSStatus result = SecCodeCheckValidity(code, flags, requirement);
    if (error) *error = result ? CFErrorCreate(NULL, (CFStringRef)NSOSStatusErrorDomain, result, NULL) : NULL;
    return result;
}

@interface MineSecurityTask : NSObject {
@public
    CFDictionaryRef signingInfo;
    OSStatus status;
}
@end
@implementation MineSecurityTask
- (void)dealloc { if (signingInfo) CFRelease(signingInfo); [super dealloc]; }
@end

CFTypeID SecTaskGetTypeID(void) { return (CFTypeID)MineSecurityTask.class; }

SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator) {
    if (allocator && allocator!=kCFAllocatorSystemDefault && allocator!=kCFAllocatorMalloc && allocator!=kCFAllocatorMallocZone)
        return NULL;
    SecCodeRef code=NULL;
    if (SecCodeCopySelf(0,&code)) return NULL;
    MineSecurityTask *task=[MineSecurityTask new];
    if (task) task->status=SecCodeCopySigningInformation((SecStaticCodeRef)code,kSecCSSigningInformation,&task->signingInfo);
    CFRelease(code);
    return (SecTaskRef)task;
}

uint32_t SecTaskGetCodeSignStatus(SecTaskRef reference) {
    MineSecurityTask *task = (id)reference;
    if (![task isKindOfClass:MineSecurityTask.class] || task->status) return 0;
    NSNumber *flags = [(NSDictionary *)task->signingInfo objectForKey:(id)kSecCodeInfoFlags];
    if (!flags) return 0;

    const uint32_t valid = 0x00000001, signedCode = 0x20000000;
    const uint32_t signatureKind = 0x00000002 | 0x00020000; // Ad hoc and linker signed.
    uint32_t status = signedCode | (flags.unsignedIntValue & signatureKind);
    SecCodeRef code = NULL;
    if (!SecCodeCopySelf(0, &code)) {
        if (!SecCodeCheckValidity(code, kSecCSNoNetworkAccess, NULL)) status |= valid;
        CFRelease(code);
    }
    return status;
}

CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef reference, CFStringRef entitlement, CFErrorRef *error) {
    if (error) *error=NULL;
    MineSecurityTask *task=(id)reference;
    OSStatus status=errSecParam;
    if ([task isKindOfClass:MineSecurityTask.class] && [(id)entitlement isKindOfClass:NSString.class]) {
        status=task->status;
        if (!status) {
            NSDictionary *declared=[(NSDictionary *)task->signingInfo objectForKey:(id)kSecCodeInfoEntitlementsDict];
            return (CFTypeRef)[[declared objectForKey:(id)entitlement] retain];
        }
    }
    if (error) *error=CFErrorCreate(NULL,(CFStringRef)NSOSStatusErrorDomain,status,NULL);
    return NULL;
}

const CFStringRef kSecCodeSignerEntitlements = CFSTR("entitlements");
const CFStringRef kSecCodeSignerIdentity = CFSTR("signer");
const CFStringRef kSecCodeSignerFlags = CFSTR("flags");
const CFStringRef kSecCodeInfoPList = CFSTR("info-plist");
const CFStringRef kSecGuestAttributePid = CFSTR("pid");
const CFStringRef kSecGuestAttributeAudit = CFSTR("audit");
const CFStringRef kSecGuestAttributeDynamicCode = CFSTR("dynamicCode");
const CFStringRef kSecGuestAttributeDynamicCodeInfoPlist = CFSTR("dynamicCodeInfoPlist");
const CFStringRef kSecCFErrorResourceMissing = CFSTR("SecCSResourceMissing");
const CFStringRef kSecCFErrorResourceAltered = CFSTR("SecCSResourceAltered");
const CFStringRef kSecCodeInfoCertificates = CFSTR("certificates");
