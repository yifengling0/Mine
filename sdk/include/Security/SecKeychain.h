/* SPDX-License-Identifier: MIT -- keychain reference and settings ABI. */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <Security/SecBase.h>
#include <Security/SecKeychainItem.h>
#include <sys/types.h>
typedef const struct __SecKeychain *SecKeychainRef;
typedef uint32_t SecKeychainEvent, SecKeychainEventMask;
enum {
    kSecLockEvent = 1, kSecUnlockEvent = 2, kSecAddEvent = 3, kSecDeleteEvent = 4,
    kSecUpdateEvent = 5, kSecDefaultChangedEvent = 9,
    kSecDataAccessEvent = 10, kSecKeychainListChangedEvent = 11,
    kSecTrustSettingsChangedEvent = 12
};
enum {
    kSecLockEventMask = 1 << kSecLockEvent,
    kSecUnlockEventMask = 1 << kSecUnlockEvent,
    kSecAddEventMask = 1 << kSecAddEvent,
    kSecDeleteEventMask = 1 << kSecDeleteEvent,
    kSecUpdateEventMask = 1 << kSecUpdateEvent,
    kSecDefaultChangedEventMask = 1 << kSecDefaultChangedEvent,
    kSecDataAccessEventMask = 1 << kSecDataAccessEvent,
    kSecKeychainListChangedMask = 1 << kSecKeychainListChangedEvent,
    kSecTrustSettingsChangedEventMask = 1 << kSecTrustSettingsChangedEvent,
    kSecEveryEventMask = UINT32_MAX
};
typedef struct SecKeychainCallbackInfo {
    uint32_t version;
    SecKeychainItemRef item;
    SecKeychainRef keychain;
    pid_t pid;
} SecKeychainCallbackInfo;
typedef OSStatus (*SecKeychainCallback)(SecKeychainEvent, SecKeychainCallbackInfo *, void *);
#include <CoreFoundation/CFBase.h>
typedef const struct __SecAccess *SecAccessRef;

typedef uint32_t SecProtocolType;
enum {
    kSecProtocolTypeAny = 0,
    kSecProtocolTypeFTP = 'ftp ',
    kSecProtocolTypeFTPAccount = 'ftpa',
    kSecProtocolTypeHTTP = 'http',
    kSecProtocolTypeIRC = 'irc ',
    kSecProtocolTypeNNTP = 'nntp',
    kSecProtocolTypePOP3 = 'pop3',
    kSecProtocolTypeSMTP = 'smtp',
    kSecProtocolTypeSOCKS = 'sox ',
    kSecProtocolTypeIMAP = 'imap',
    kSecProtocolTypeLDAP = 'ldap',
    kSecProtocolTypeAppleTalk = 'atlk',
    kSecProtocolTypeAFP = 'afp ',
    kSecProtocolTypeTelnet = 'teln',
    kSecProtocolTypeSSH = 'ssh ',
    kSecProtocolTypeFTPS = 'ftps',
    kSecProtocolTypeHTTPS = 'htps',
    kSecProtocolTypeHTTPProxy = 'htpx',
    kSecProtocolTypeHTTPSProxy = 'htsx',
    kSecProtocolTypeFTPProxy = 'ftpx',
    kSecProtocolTypeCIFS = 'cifs',
    kSecProtocolTypeSMB = 'smb ',
    kSecProtocolTypeRTSP = 'rtsp',
    kSecProtocolTypeRTSPProxy = 'rtsx',
    kSecProtocolTypeDAAP = 'daap',
    kSecProtocolTypeEPPC = 'eppc',
    kSecProtocolTypeIPP = 'ipp ',
    kSecProtocolTypeNNTPS = 'ntps',
    kSecProtocolTypeLDAPS = 'ldps',
    kSecProtocolTypeTelnetS = 'tels',
    kSecProtocolTypeIMAPS = 'imps',
    kSecProtocolTypeIRCS = 'ircs',
    kSecProtocolTypePOP3S = 'pops',
    kSecProtocolTypeCVSpserver = 'cvsp',
    kSecProtocolTypeSVN = 'svn '
};

/* The legacy authentication FourCharCode uses little-endian character order
 * on x86_64 and arm64. The protocol FourCharCode uses big-endian order. */
typedef uint32_t SecAuthenticationType;
enum {
    kSecAuthenticationTypeAny = 0,
    kSecAuthenticationTypeNTLM = 0x6d6c746e,
    kSecAuthenticationTypeMSN = 0x616e736d,
    kSecAuthenticationTypeDPA = 0x61617064,
    kSecAuthenticationTypeRPA = 0x61617072,
    kSecAuthenticationTypeHTTPBasic = 0x70747468,
    kSecAuthenticationTypeHTTPDigest = 0x64747468,
    kSecAuthenticationTypeHTMLForm = 0x6d726f66,
    kSecAuthenticationTypeDefault = 0x746c6664
};

#define SEC_KEYCHAIN_SETTINGS_VERS1 1
typedef struct {
    uint32_t version;
    Boolean lockOnSleep, useLockInterval;
    uint32_t lockInterval;
} SecKeychainSettings;
#ifdef __cplusplus
extern "C" {
#endif
OSStatus SecKeychainCreate(const char *, uint32_t, const void *, Boolean, SecAccessRef,
                           SecKeychainRef *);
OSStatus SecKeychainDelete(SecKeychainRef);
OSStatus SecKeychainSetSettings(SecKeychainRef, const SecKeychainSettings *);
OSStatus SecKeychainCopySettings(SecKeychainRef, SecKeychainSettings *);
OSStatus SecKeychainUnlock(SecKeychainRef, uint32_t, const void *, Boolean);
OSStatus SecKeychainLock(SecKeychainRef);
OSStatus SecKeychainOpen(const char *, SecKeychainRef *);
OSStatus SecKeychainCopySearchList(CFArrayRef *);
OSStatus SecKeychainAddCallback(SecKeychainCallback, SecKeychainEventMask, void *);
OSStatus SecKeychainRemoveCallback(SecKeychainCallback);
OSStatus SecKeychainAddGenericPassword(SecKeychainRef keychain, uint32_t serviceLength, const char *service,
    uint32_t accountLength, const char *account, uint32_t passwordLength, const void *password, SecKeychainItemRef *item);
OSStatus SecKeychainFindGenericPassword(CFTypeRef keychainOrArray, uint32_t serviceLength, const char *service,
    uint32_t accountLength, const char *account, uint32_t *passwordLength, void **password, SecKeychainItemRef *item);
OSStatus SecKeychainAddInternetPassword(SecKeychainRef keychain, uint32_t serverLength, const char *server,
    uint32_t domainLength, const char *domain, uint32_t accountLength, const char *account,
    uint32_t pathLength, const char *path, uint16_t port, SecProtocolType protocol, SecAuthenticationType authentication,
    uint32_t passwordLength, const void *password, SecKeychainItemRef *item);
OSStatus SecKeychainFindInternetPassword(CFTypeRef keychainOrArray, uint32_t serverLength, const char *server,
    uint32_t domainLength, const char *domain, uint32_t accountLength, const char *account,
    uint32_t pathLength, const char *path, uint16_t port, SecProtocolType protocol, SecAuthenticationType authentication,
    uint32_t *passwordLength, void **password, SecKeychainItemRef *item);
#ifdef __cplusplus
}
#endif
