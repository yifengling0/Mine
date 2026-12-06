/* SPDX-License-Identifier: MIT -- Darwin dns_sd (mDNSResponder) client C ABI. */
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <dns_sd.h>

typedef struct _DNSRecordRef_t *DNSRecordRef;
DNSServiceErrorType DNSServiceBrowse(DNSServiceRef *sdRef, DNSServiceFlags flags, uint32_t interfaceIndex,
                                     const char *regtype, const char *domain, void *callBack, void *context) {
    (void)flags; (void)interfaceIndex; (void)regtype; (void)domain; (void)callBack; (void)context;
    if (sdRef) *sdRef = NULL;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceResolve(DNSServiceRef *sdRef, DNSServiceFlags flags, uint32_t interfaceIndex,
                                      const char *name, const char *regtype, const char *domain,
                                      void *callBack, void *context) {
    (void)flags; (void)interfaceIndex; (void)name; (void)regtype; (void)domain; (void)callBack; (void)context;
    if (sdRef) *sdRef = NULL;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceRegister(DNSServiceRef *sdRef, DNSServiceFlags flags, uint32_t interfaceIndex,
                                       const char *name, const char *regtype, const char *domain,
                                       const char *host, uint16_t port, uint16_t txtLen, const void *txtRecord,
                                       void *callBack, void *context) {
    (void)flags; (void)interfaceIndex; (void)name; (void)regtype; (void)domain; (void)host;
    (void)port; (void)txtLen; (void)txtRecord; (void)callBack; (void)context;
    if (sdRef) *sdRef = NULL;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceQueryRecord(DNSServiceRef *sdRef, DNSServiceFlags flags, uint32_t interfaceIndex,
                                          const char *fullname, uint16_t rrtype, uint16_t rrclass,
                                          void *callBack, void *context) {
    (void)flags; (void)interfaceIndex; (void)fullname; (void)rrtype; (void)rrclass; (void)callBack; (void)context;
    if (sdRef) *sdRef = NULL;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceAddRecord(DNSServiceRef sdRef, DNSRecordRef *RecordRef, DNSServiceFlags flags,
                                        uint16_t rrtype, uint16_t rdlen, const void *rdata, uint32_t ttl) {
    (void)sdRef; (void)flags; (void)rrtype; (void)rdlen; (void)rdata; (void)ttl;
    if (RecordRef) *RecordRef = NULL;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceUpdateRecord(DNSServiceRef sdRef, DNSRecordRef RecordRef, DNSServiceFlags flags,
                                           uint16_t rdlen, const void *rdata, uint32_t ttl) {
    (void)sdRef; (void)RecordRef; (void)flags; (void)rdlen; (void)rdata; (void)ttl;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceRemoveRecord(DNSServiceRef sdRef, DNSRecordRef RecordRef, DNSServiceFlags flags) {
    (void)sdRef; (void)RecordRef; (void)flags;
    return kDNSServiceErr_ServiceNotRunning;
}
DNSServiceErrorType DNSServiceGetProperty(const char *property, void *result, uint32_t *size) {
    (void)property; (void)result;
    if (size) *size = 0;
    return kDNSServiceErr_ServiceNotRunning;
}
int DNSServiceConstructFullName(char *fullName, const char *service, const char *regtype, const char *domain) {
    if (!fullName || !regtype || !domain) return -1;
    int n = service && service[0]
        ? snprintf(fullName, 1009, "%s.%s.%s", service, regtype, domain)
        : snprintf(fullName, 1009, "%s.%s", regtype, domain);
    return (n < 0 || n >= 1009) ? -1 : 0;
}
uint16_t TXTRecordGetCount(uint16_t txtLen, const void *txtRecord) {
    if (!txtRecord || !txtLen) return 0;
    const uint8_t *p = (const uint8_t *)txtRecord;
    const uint8_t *end = p + txtLen;
    uint16_t count = 0;
    while (p < end) {
        uint8_t len = *p++;
        if (p + len > end) break;
        p += len;
        ++count;
    }
    return count;
}
DNSServiceErrorType TXTRecordGetItemAtIndex(uint16_t txtLen, const void *txtRecord, uint16_t itemIndex,
                                            uint16_t keyBufLen, char *key, uint8_t *valueLen, const void **value) {
    if (!txtRecord || !txtLen || !key || !keyBufLen) return kDNSServiceErr_BadParam;
    const uint8_t *p = (const uint8_t *)txtRecord;
    const uint8_t *end = p + txtLen;
    uint16_t idx = 0;
    while (p < end) {
        uint8_t len = *p++;
        if (p + len > end) break;
        if (idx == itemIndex) {
            const uint8_t *eq = (const uint8_t *)memchr(p, '=', len);
            size_t klen = eq ? (size_t)(eq - p) : len;
            if (klen + 1 > keyBufLen) return kDNSServiceErr_BadParam;
            memcpy(key, p, klen);
            key[klen] = '\0';
            if (eq) {
                if (valueLen) *valueLen = (uint8_t)(len - klen - 1);
                if (value) *value = eq + 1;
            } else {
                if (valueLen) *valueLen = 0;
                if (value) *value = NULL;
            }
            return kDNSServiceErr_NoError;
        }
        p += len;
        ++idx;
    }
    return kDNSServiceErr_NoSuchKey;
}
