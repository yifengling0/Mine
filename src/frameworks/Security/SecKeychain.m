/* SPDX-License-Identifier: MIT -- authenticated local identity keychains.
 * The disk format is Mine-owned and contains only AES-256-GCM ciphertext.
 * Password-derived keys and decoded private material have explicit lifetimes.
 */
#include "MineSecureTransport.h"
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Security/SecItem.h>
#include <Security/SecKeychain.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mbedtls/gcm.h>
#include <mbedtls/pkcs5.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define KEYCHAIN_HEADER 64
#define KEYCHAIN_ITERATIONS 100000
@interface MineSecKeychain : NSObject {
  @public
    NSString *path;
    NSRecursiveLock *mutex;
    NSMutableArray *identities;
    uint8_t master[32], salt[16];
    BOOL unlocked, deleted;
    SecKeychainSettings settings;
}
@end
@implementation MineSecKeychain
- (instancetype)init {
    if ((self = [super init])) {
        mutex = [NSRecursiveLock new];
        identities = [NSMutableArray new];
        settings = (SecKeychainSettings){1, 0, 0, INT_MAX};
        if (!mutex || !identities) {
            [self release];
            return nil;
        }
    }
    return self;
}
- (void)dealloc {
    mineSecClear(master, sizeof(master));
    [identities release];
    [path release];
    [mutex release];
    [super dealloc];
}
@end
static MineSecKeychain *keychainObject(SecKeychainRef reference) {
    id value = (id)reference;
    return [value isKindOfClass:MineSecKeychain.class] ? value : nil;
}
@interface MineKeychainCallback : NSObject {
  @public
    CFRunLoopRef loop;
    SecKeychainCallback callback;
    SecKeychainEventMask events;
    void *context;
    BOOL active;
}
@end
@implementation MineKeychainCallback
- (void)dealloc {
    if (loop) CFRelease(loop);
    [super dealloc];
}
@end

static NSMutableArray<MineKeychainCallback *> *callbacks;

OSStatus SecKeychainAddCallback(SecKeychainCallback callback, SecKeychainEventMask events,
                                void *context) {
    if (!callback) return errSecParam;
    @synchronized(MineKeychainCallback.class) {
        for (MineKeychainCallback *entry in callbacks)
            if (entry->callback == callback) return errSecDuplicateCallback;
        MineKeychainCallback *entry = [MineKeychainCallback new];
        if (!entry) return errSecAllocate;
        entry->loop = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent());
        entry->callback = callback;
        entry->events = events;
        entry->context = context;
        if (!callbacks) callbacks = [NSMutableArray new];
        [callbacks addObject:entry];
        // A registration starts receiving events when its default run loop is serviced.
        __weak MineKeychainCallback *registration = entry;
        CFRunLoopPerformBlock(entry->loop, kCFRunLoopDefaultMode, ^{
            @synchronized(MineKeychainCallback.class) {
                MineKeychainCallback *current = [registration retain];
                if (current) current->active = YES;
                [current release];
            }
        });
        CFRunLoopWakeUp(entry->loop);
        [entry release];
        return 0;
    }
}

OSStatus SecKeychainRemoveCallback(SecKeychainCallback callback) {
    if (!callback) return errSecParam;
    @synchronized(MineKeychainCallback.class) {
        for (MineKeychainCallback *entry in callbacks) {
            if (entry->callback != callback) continue;
            [callbacks removeObjectIdenticalTo:entry];
            return 0;
        }
    }
    return errSecInvalidCallback;
}

static void notifyKeychain(SecKeychainEvent event, MineSecKeychain *keychain) {
    @synchronized(MineKeychainCallback.class) {
        for (MineKeychainCallback *entry in callbacks) {
            if (!entry->active || !(entry->events & (1u << event))) continue;
            // The run loop holds this block until delivery. A removed
            // registration can expire without waiting for another loop turn.
            __weak MineKeychainCallback *registration = entry;
            CFRunLoopPerformBlock(entry->loop, kCFRunLoopDefaultMode, ^{
                MineKeychainCallback *current;
                @synchronized(MineKeychainCallback.class) {
                    current = [registration retain];
                    if (current && ![callbacks containsObject:current]) {
                        [current release];
                        current = nil;
                    }
                }
                if (!current) return;
                @try {
                    SecKeychainCallbackInfo info = {.keychain = (SecKeychainRef)keychain,
                                                   .pid = getpid()};
                    current->callback(event, &info, current->context);
                } @finally {
                    [current release];
                }
            });
            CFRunLoopWakeUp(entry->loop);
        }
    }
}
static uint32_t read32(const uint8_t *p) {
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static uint64_t read64(const uint8_t *p) {
    return read32(p) | (uint64_t)read32(p + 4) << 32;
}
static void write32(uint8_t *p, uint32_t v) {
    for (unsigned i = 0; i < 4; i++)
        p[i] = v >> (8 * i);
}
static void write64(uint8_t *p, uint64_t v) {
    for (unsigned i = 0; i < 8; i++)
        p[i] = v >> (8 * i);
}
static NSString *keychainPath(const char *name) {
    if (!name || !*name)
        return nil;
    NSString *value = [NSString stringWithUTF8String:name];
    if (!value)
        return nil;
    if (!value.isAbsolutePath)
        value = [NSFileManager.defaultManager.currentDirectoryPath
            stringByAppendingPathComponent:value];
    return [value stringByStandardizingPath];
}
static OSStatus derive(const void *password, uint32_t length, const uint8_t salt[16],
                       uint8_t output[32]) {
    if (length && !password)
        return errSecParam;
    return mbedtls_pkcs5_pbkdf2_hmac_ext(MBEDTLS_MD_SHA256, password ?: "", length, salt, 16,
                                         KEYCHAIN_ITERATIONS, 32, output)
               ? errSecInternalComponent
               : 0;
}
static BOOL validHeader(NSData *data) {
    if (data.length < KEYCHAIN_HEADER + 16)
        return NO;
    const uint8_t *p = data.bytes;
    return !memcmp(p, "MINEKC2\0", 8) && read32(p + 8) == 1 &&
           read32(p + 12) == KEYCHAIN_ITERATIONS && !read32(p + 44) && read32(p + 60) == 1 &&
           read64(p + 48) == data.length - KEYCHAIN_HEADER - 16;
}
static NSMutableData *identityPayload(NSArray *identities) {
    if (identities.count > UINT32_MAX)
        return nil;
    NSMutableArray *packets = [NSMutableArray array], *keyLengths = [NSMutableArray array],
                   *counts = [NSMutableArray array];
    size_t total = 4;
    for (id item in identities) {
        uint64_t keyLength = 0;
        uint32_t count = 0;
        NSMutableData *packet = mineSecIdentityCopyPacket((SecIdentityRef)item, &keyLength, &count);
        if (!packet)
            goto failed;
        if (packet.length > SIZE_MAX - total - 20) {
            mineSecClear(packet.mutableBytes, packet.length);
            [packet release];
            goto failed;
        }
        total += 20 + packet.length;
        [packets addObject:packet];
        [keyLengths addObject:@(keyLength)];
        [counts addObject:@(count)];
        [packet release];
    }
    NSMutableData *payload = [[NSMutableData alloc] initWithLength:total];
    if (!payload)
        goto failed;
    uint8_t *bytes = payload.mutableBytes;
    write32(bytes, (uint32_t)identities.count);
    size_t offset = 4;
    for (NSUInteger n = 0; n < packets.count; n++) {
        NSMutableData *packet = packets[n];
        write64(bytes + offset, [keyLengths[n] unsignedLongLongValue]);
        write32(bytes + offset + 8, [counts[n] unsignedIntValue]);
        write64(bytes + offset + 12, packet.length);
        offset += 20;
        memcpy(bytes + offset, packet.bytes, packet.length);
        offset += packet.length;
        mineSecClear(packet.mutableBytes, packet.length);
    }
    return payload;
failed:
    for (NSMutableData *packet in packets)
        mineSecClear(packet.mutableBytes, packet.length);
    return nil;
}
static OSStatus writeFile(NSString *path, NSData *data, BOOL create) {
    NSString *temporary =
        create ? path : [path stringByAppendingFormat:@".mine-%08x", arc4random()];
    int fd =
        open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0)
        return errno == EEXIST ? errSecDuplicateKeychain : errSecIO;
    const uint8_t *bytes = data.bytes;
    size_t left = data.length;
    OSStatus status = 0;
    while (left) {
        ssize_t n = write(fd, bytes, left);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0) {
            status = errSecIO;
            break;
        }
        bytes += n;
        left -= n;
    }
    if (!status && fsync(fd))
        status = errSecIO;
    if (close(fd) && !status)
        status = errSecIO;
    if (!status && !create &&
        rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation))
        status = errSecIO;
    if (status)
        unlink(temporary.fileSystemRepresentation);
    return status;
}
static OSStatus persist(MineSecKeychain *value, BOOL create) {
    NSMutableData *plain = identityPayload(value->identities);
    if (!plain)
        return errSecAllocate;
    if (plain.length > SIZE_MAX - KEYCHAIN_HEADER - 16) {
        mineSecClear(plain.mutableBytes, plain.length);
        [plain release];
        return errSecAllocate;
    }
    NSMutableData *disk =
        [[NSMutableData alloc] initWithLength:KEYCHAIN_HEADER + plain.length + 16];
    if (!disk) {
        mineSecClear(plain.mutableBytes, plain.length);
        [plain release];
        return errSecAllocate;
    }
    uint8_t *p = disk.mutableBytes;
    memcpy(p, "MINEKC2\0", 8);
    write32(p + 8, 1);
    write32(p + 12, KEYCHAIN_ITERATIONS);
    memcpy(p + 16, value->salt, 16);
    arc4random_buf(p + 32, 12);
    write64(p + 48, plain.length);
    write32(p + 56, value->settings.lockInterval);
    write32(p + 60, 1);
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    int crypto = mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, value->master, 256);
    if (!crypto)
        crypto = mbedtls_gcm_crypt_and_tag(&gcm, MBEDTLS_GCM_ENCRYPT, plain.length, p + 32, 12, p,
                                           KEYCHAIN_HEADER, plain.bytes, p + KEYCHAIN_HEADER, 16,
                                           p + KEYCHAIN_HEADER + plain.length);
    mbedtls_gcm_free(&gcm);
    mineSecClear(plain.mutableBytes, plain.length);
    [plain release];
    OSStatus status = crypto ? errSecInternalComponent : writeFile(value->path, disk, create);
    [disk release];
    return status;
}
OSStatus SecKeychainCreate(const char *name, uint32_t length, const void *password, Boolean prompt,
                           SecAccessRef access, SecKeychainRef *keychain) {
    if (!keychain)
        return errSecParam;
    *keychain = NULL;
    NSString *path = keychainPath(name);
    if (!path || (length && !password))
        return errSecParam;
    if (prompt)
        return errSecInteractionNotAllowed;
    if (access)
        return errSecUnimplemented;
    MineSecKeychain *value = [MineSecKeychain new];
    if (!value)
        return errSecAllocate;
    value->path = [path copy];
    arc4random_buf(value->salt, 16);
    OSStatus status = derive(password, length, value->salt, value->master);
    if (!status) {
        value->unlocked = YES;
        status = persist(value, YES);
    }
    if (status) {
        [value release];
        return status;
    }
    *keychain = (SecKeychainRef)value;
    return 0;
}
OSStatus SecKeychainOpen(const char *name, SecKeychainRef *keychain) {
    if (!keychain)
        return errSecParam;
    *keychain = NULL;
    NSString *path = keychainPath(name);
    if (!path)
        return errSecParam;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data)
        return errSecNoSuchKeychain;
    if (!validHeader(data))
        return errSecInvalidKeychain;
    MineSecKeychain *value = [MineSecKeychain new];
    if (!value)
        return errSecAllocate;
    value->path = [path copy];
    memcpy(value->salt, (const uint8_t *)data.bytes + 16, 16);
    value->settings.lockInterval = read32((const uint8_t *)data.bytes + 56);
    *keychain = (SecKeychainRef)value;
    return 0;
}
OSStatus SecKeychainUnlock(SecKeychainRef reference, uint32_t length, const void *password,
                           Boolean usePassword) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value || (length && !password))
        return errSecParam;
    if (!usePassword)
        return errSecInteractionNotAllowed;
    [value->mutex lock];
    BOOL wasLocked = !value->unlocked;
    OSStatus status = 0;
    uint8_t key[32] = {0};
    NSMutableData *plain = nil;
    if (value->deleted) {
        status = errSecItemNotFound;
        goto done;
    }
    NSData *disk = [NSData dataWithContentsOfFile:value->path];
    if (!validHeader(disk)) {
        status = errSecDecode;
        goto done;
    }
    const uint8_t *bytes = disk.bytes;
    size_t count = read64(bytes + 48);
    plain = [[NSMutableData alloc] initWithLength:count];
    if (!plain) {
        status = errSecAllocate;
        goto done;
    }
    status = derive(password, length, bytes + 16, key);
    if (status)
        goto done;
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    int crypto = mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key, 256);
    if (!crypto)
        crypto = mbedtls_gcm_auth_decrypt(&gcm, count, bytes + 32, 12, bytes, KEYCHAIN_HEADER,
                                          bytes + KEYCHAIN_HEADER + count, 16,
                                          bytes + KEYCHAIN_HEADER, plain.mutableBytes);
    mbedtls_gcm_free(&gcm);
    if (crypto) {
        status = errSecAuthFailed;
        goto done;
    }
    const uint8_t *payload = plain.bytes;
    if (count < 4) {
        status = errSecDecode;
        goto done;
    }
    uint32_t entries = read32(payload);
    size_t offset = 4;
    if (entries > (count - offset) / 20) {
        status = errSecDecode;
        goto done;
    }
    NSMutableArray *decoded = [NSMutableArray array];
    for (uint32_t n = 0; n < entries; n++) {
        if (count - offset < 20) {
            status = errSecDecode;
            break;
        }
        uint64_t keyLength = read64(payload + offset), size = read64(payload + offset + 12);
        uint32_t certificates = read32(payload + offset + 8);
        offset += 20;
        if (size > count - offset) {
            status = errSecDecode;
            break;
        }
        SecIdentityRef identity = NULL;
        status =
            mineSecIdentityReadPacket(payload + offset, size, keyLength, certificates, &identity);
        if (status)
            break;
        [decoded addObject:(id)identity];
        CFRelease(identity);
        offset += size;
    }
    if (!status && offset != count)
        status = errSecDecode;
    if (!status) {
        memcpy(value->master, key, 32);
        memcpy(value->salt, bytes + 16, 16);
        [value->identities setArray:decoded];
        value->settings.lockInterval = read32(bytes + 56);
        value->unlocked = YES;
    }
done:
    mineSecClear(key, sizeof(key));
    if (plain) {
        mineSecClear(plain.mutableBytes, plain.length);
        [plain release];
    }
    if (!status && wasLocked) notifyKeychain(kSecUnlockEvent, value);
    [value->mutex unlock];
    return status;
}
OSStatus SecKeychainLock(SecKeychainRef reference) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value)
        return errSecParam;
    [value->mutex lock];
    OSStatus status = value->deleted ? errSecItemNotFound : 0;
    BOOL changed = value->unlocked;
    mineSecClear(value->master, 32);
    [value->identities removeAllObjects];
    value->unlocked = NO;
    if (!status && changed) notifyKeychain(kSecLockEvent, value);
    [value->mutex unlock];
    return status;
}
OSStatus SecKeychainSetSettings(SecKeychainRef reference, const SecKeychainSettings *settings) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value || !settings || settings->version != 1)
        return errSecParam;
    if (settings->lockOnSleep || settings->useLockInterval)
        return errSecUnimplemented;
    [value->mutex lock];
    OSStatus status = value->deleted     ? errSecItemNotFound
                      : !value->unlocked ? errSecInteractionNotAllowed
                                         : 0;
    SecKeychainSettings old = value->settings;
    if (!status) {
        value->settings = *settings;
        status = persist(value, NO);
        if (status)
            value->settings = old;
    }
    [value->mutex unlock];
    return status;
}
OSStatus SecKeychainCopySettings(SecKeychainRef reference, SecKeychainSettings *settings) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value || !settings)
        return errSecParam;
    [value->mutex lock];
    *settings = value->settings;
    OSStatus status = value->deleted ? errSecItemNotFound : 0;
    [value->mutex unlock];
    return status;
}
OSStatus SecKeychainDelete(SecKeychainRef reference) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value)
        return errSecParam;
    [value->mutex lock];
    OSStatus status = value->deleted                                 ? errSecItemNotFound
                      : unlink(value->path.fileSystemRepresentation) ? errSecIO
                                                                     : 0;
    if (!status) {
        value->deleted = YES;
        value->unlocked = NO;
        mineSecClear(value->master, 32);
        [value->identities removeAllObjects];
    }
    [value->mutex unlock];
    return status;
}
OSStatus mineSecKeychainStoreIdentity(SecKeychainRef reference, SecIdentityRef identity) {
    MineSecKeychain *value = keychainObject(reference);
    if (!value || CFGetTypeID((CFTypeRef)identity) != SecIdentityGetTypeID())
        return errSecParam;
    [value->mutex lock];
    OSStatus status = value->deleted     ? errSecItemNotFound
                      : !value->unlocked ? errSecInteractionNotAllowed
                                         : 0;
    if (!status) {
        NSArray *incoming = mineSecIdentityCertificates(identity);
        for (id current in value->identities)
            if ([mineSecIdentityCertificates((SecIdentityRef)current)[0] isEqual:incoming[0]])
                goto done;
        [value->identities addObject:(id)identity];
        status = persist(value, NO);
        if (status)
            [value->identities removeLastObject];
    }
done:
    [value->mutex unlock];
    return status;
}

/* Explicit local-keychain searches return the objects that were imported,
 * including after reopening/unlocking the authenticated disk container. */
OSStatus mineSecKeychainCopyMatching(CFDictionaryRef reference, CFTypeRef *result, BOOL *handled) {
    *handled = NO;
    if (![(id)reference isKindOfClass:NSDictionary.class])
        return errSecParam;
    NSDictionary *query = (NSDictionary *)reference;
    id type = query[(id)kSecClass], list = query[(id)kSecMatchSearchList];
    if (!list || (![type isEqual:(id)kSecClassIdentity] &&
                  ![type isEqual:(id)kSecClassCertificate] && ![type isEqual:(id)kSecClassKey]))
        return 0;
    if (![list isKindOfClass:NSArray.class])
        return 0;
    BOOL ours = NO;
    for (id value in list)
        if (keychainObject((SecKeychainRef)value)) {
            ours = YES;
            break;
        }
    if (!ours)
        return 0;
    *handled = YES;
    if (result)
        *result = NULL;
    if (query[(id)kSecAttrAccessGroup])
        return errSecMissingEntitlement;
    CFTypeRef protection = (CFTypeRef)query[(id)kSecUseDataProtectionKeychain];
    if (protection && CFGetTypeID(protection) != CFBooleanGetTypeID()) return errSecParam;
    if (protection == kCFBooleanTrue) return errSecUnimplemented;
    for (id key in query)
        if (![key isEqual:(id)kSecClass] && ![key isEqual:(id)kSecMatchSearchList] &&
            ![key isEqual:(id)kSecMatchLimit] && ![key isEqual:(id)kSecReturnRef] &&
            ![key isEqual:(id)kSecAttrLabel] && ![key isEqual:(id)kSecUseDataProtectionKeychain])
            return errSecUnimplemented;
    if (![query[(id)kSecReturnRef] isKindOfClass:NSNumber.class] ||
        ![query[(id)kSecReturnRef] boolValue] || !result)
        return errSecParam;
    id limit = query[(id)kSecMatchLimit];
    if (limit && ![limit isEqual:(id)kSecMatchLimitAll] && ![limit isEqual:(id)kSecMatchLimitOne])
        return errSecParam;
    id label = query[(id)kSecAttrLabel];
    if (label && ![label isKindOfClass:NSString.class])
        return errSecParam;
    NSMutableArray *matches = [NSMutableArray array];
    for (id item in list) {
        MineSecKeychain *value = keychainObject((SecKeychainRef)item);
        if (!value)
            return errSecParam;
        [value->mutex lock];
        if (value->deleted || !value->unlocked) {
            OSStatus status = value->deleted ? errSecItemNotFound : errSecInteractionNotAllowed;
            [value->mutex unlock];
            return status;
        }
        for (id identity in value->identities) {
            NSArray *certificates = mineSecIdentityCertificates((SecIdentityRef)identity);
            CFStringRef summary =
                label ? SecCertificateCopySubjectSummary((SecCertificateRef)certificates[0]) : NULL;
            BOOL include = !label || [(id)summary isEqual:label];
            if (summary)
                CFRelease(summary);
            if (!include)
                continue;
            if ([type isEqual:(id)kSecClassIdentity])
                [matches addObject:identity];
            else if ([type isEqual:(id)kSecClassKey])
                [matches addObject:(id)mineSecIdentityPrivateKey((SecIdentityRef)identity)];
            else
                for (id certificate in certificates)
                    if (![matches containsObject:certificate])
                        [matches addObject:certificate];
        }
        [value->mutex unlock];
    }
    if (!matches.count)
        return errSecItemNotFound;
    *result = [limit isEqual:(id)kSecMatchLimitAll] ? (CFTypeRef)[matches copy]
                                                    : CFRetain((CFTypeRef)matches[0]);
    return 0;
}
