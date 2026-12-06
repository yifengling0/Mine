/* SPDX-License-Identifier: MIT -- independently authored real certificate objects.
 * Parsed DER and names are owned by the existing source-built Mbed TLS parser.
 * These objects use Mine's normal NSObject / CF bridging lifecycle.
 */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/SecCertificate.h>
#include "MineCSSMProvider.h"
#include <mbedtls/x509_crt.h>
#include <mbedtls/oid.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

const CFStringRef kSecPropertyKeyValue = (CFStringRef)@"value";
const CFStringRef kSecPropertyKeyLabel = (CFStringRef)@"label";
const CFStringRef kSecPropertyKeyType = (CFStringRef)@"type";
const CFStringRef kSecPropertyTypeDate = (CFStringRef)@"date";
const CFStringRef kSecOIDX509V1ValidityNotBefore = (CFStringRef)@"2.16.840.1.113741.2.1.1.1.6";
const CFStringRef kSecOIDX509V1ValidityNotAfter = (CFStringRef)@"2.16.840.1.113741.2.1.1.1.7";

@interface MineSecCertificate : NSObject {
@public
    mbedtls_x509_crt *parsed;
    CSSM_X509_NAME subject;
}
@end
@implementation MineSecCertificate
- (void)dealloc {
    for (uint32_t i=0;i<subject.numberOfRDNs;i++) free(subject.RelativeDistinguishedName[i].AttributeTypeAndValue);
    free(subject.RelativeDistinguishedName);
    if (parsed) {mbedtls_x509_crt_free(parsed);free(parsed);}
    [super dealloc];
}
- (BOOL)isEqual:(id)other {
    if (other==self) return YES;
    if (![other isKindOfClass:MineSecCertificate.class]) return NO;
    mbedtls_x509_crt *value=((MineSecCertificate *)other)->parsed;
    return parsed && value && parsed->raw.len==value->raw.len && !memcmp(parsed->raw.p,value->raw.p,parsed->raw.len);
}
- (NSUInteger)hash {
    NSUInteger value=(NSUInteger)1469598103934665603ULL;
    for (size_t i=0;parsed && i<parsed->raw.len;i++) value=(value^parsed->raw.p[i])*(NSUInteger)1099511628211ULL;
    return value;
}
@end

static MineSecCertificate *certificate_object(SecCertificateRef reference) {
    id value=(id)reference;
    return value && [value isKindOfClass:MineSecCertificate.class] ? value : nil;
}

static NSDictionary *dateProperty(const mbedtls_x509_time *validity, NSString *label) {
    struct tm date = {.tm_year = validity->year - 1900, .tm_mon = validity->mon - 1, .tm_mday = validity->day,
        .tm_hour = validity->hour, .tm_min = validity->min, .tm_sec = validity->sec};
    return @{(id)kSecPropertyKeyType:(id)kSecPropertyTypeDate, (id)kSecPropertyKeyLabel:label,
        (id)kSecPropertyKeyValue:[NSDate dateWithTimeIntervalSince1970:timegm(&date)]};
}

CFDictionaryRef SecCertificateCopyValues(SecCertificateRef reference, CFArrayRef requested, CFErrorRef *error) {
    if (error) *error = NULL;
    MineSecCertificate *certificate = certificate_object(reference);
    NSArray *keys = (NSArray *)requested;
    if (!certificate || (keys && ![keys isKindOfClass:NSArray.class])) {
        if (error) *error = (CFErrorRef)[[NSError alloc] initWithDomain:NSOSStatusErrorDomain
            code:certificate ? errSecParam : errSecInvalidCertificateRef userInfo:nil];
        return NULL;
    }
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    if (!keys || [keys containsObject:(id)kSecOIDX509V1ValidityNotBefore])
        values[(id)kSecOIDX509V1ValidityNotBefore] = dateProperty(&certificate->parsed->valid_from, @"Not Valid Before");
    if (!keys || [keys containsObject:(id)kSecOIDX509V1ValidityNotAfter])
        values[(id)kSecOIDX509V1ValidityNotAfter] = dateProperty(&certificate->parsed->valid_to, @"Not Valid After");
    return (CFDictionaryRef)[values copy];
}
static BOOL build_subject(MineSecCertificate *certificate) {
    mbedtls_x509_name *first=&certificate->parsed->subject;
    uint32_t groups=0;
    for (mbedtls_x509_name *n=first;n && n->oid.p;n=n->next) if (!n->MBEDTLS_PRIVATE(next_merged)) groups++;
    if (!groups) return YES;
    CSSM_X509_RDN *rdns=calloc(groups,sizeof(*rdns));
    if (!rdns) return NO;
    certificate->subject=(CSSM_X509_NAME){groups,rdns};
    unsigned group=0;
    for (mbedtls_x509_name *n=first;n && n->oid.p;) {
        mbedtls_x509_name *end=n;
        uint32_t count=1;
        while (end->MBEDTLS_PRIVATE(next_merged) && end->next) {count++;end=end->next;}
        CSSM_X509_TYPE_VALUE_PAIR *pairs=calloc(count,sizeof(*pairs));
        if (!pairs) return NO;
        rdns[group++]=(CSSM_X509_RDN){count,pairs};
        for (uint32_t i=0;i<count;i++,n=n->next) {
            pairs[i].type=(CSSM_OID){n->oid.len,n->oid.p};
            pairs[i].valueType=(CSSM_BER_TAG)n->val.tag;
            pairs[i].value=(CSSM_DATA){n->val.len,n->val.p};
        }
    }
    return YES;
}

CFTypeID SecCertificateGetTypeID(void) {return (CFTypeID)MineSecCertificate.class;}
OSStatus SecCertificateCreateFromData(const CSSM_DATA *data, CSSM_CERT_TYPE type,
    CSSM_CERT_ENCODING encoding, SecCertificateRef *result) {
    if (!result) return errSecParam;
    *result=NULL;
    if (!data || !data->Data || !data->Length) return errSecParam;
    if ((type!=CSSM_CERT_X_509v1 && type!=CSSM_CERT_X_509v2 && type!=CSSM_CERT_X_509v3) ||
        (encoding!=CSSM_CERT_ENCODING_BER && encoding!=CSSM_CERT_ENCODING_DER)) return errSecUnknownFormat;
    MineSecCertificate *value=[[MineSecCertificate alloc]init];
    if (!value) return errSecAllocate;
    value->parsed=calloc(1,sizeof(*value->parsed));
    if (!value->parsed) {[value release];return errSecAllocate;}
    mbedtls_x509_crt_init(value->parsed);
    int status=mbedtls_x509_crt_parse_der(value->parsed,data->Data,data->Length);
    if (status || value->parsed->raw.len!=data->Length) {
        if(getenv("MINE_TRACE_SEC_TRUST"))fprintf(stderr,"mine: SecCertificate DER status=%d bytes=%zu consumed=%zu\n",status,(size_t)data->Length,value->parsed->raw.len);
        [value release];
        return status==MBEDTLS_ERR_X509_ALLOC_FAILED ? errSecAllocate : errSecDecode;
    }
    if (!build_subject(value)) {[value release];return errSecAllocate;}
    *result=(SecCertificateRef)value;
    return errSecSuccess;
}
CFDataRef SecCertificateCopyData(SecCertificateRef reference) {
    MineSecCertificate *value=certificate_object(reference);
    if (!value) return NULL;
    return (CFDataRef)[[NSData alloc]initWithBytes:value->parsed->raw.p length:value->parsed->raw.len];
}
extern OSStatus mineCertificatePublicKey(const unsigned char *, size_t, SecKeyRef *);
OSStatus SecCertificateCopyPublicKey(SecCertificateRef certificate, SecKeyRef *key) {
    if (!key) return errSecParam;
    *key = NULL;
    MineSecCertificate *value = certificate_object(certificate);
    if (!value) return errSecInvalidCertificateRef;
    return mineCertificatePublicKey(value->parsed->pk_raw.p, value->parsed->pk_raw.len, key);
}
SecKeyRef SecCertificateCopyKey(SecCertificateRef certificate) {
    SecKeyRef key = NULL;
    SecCertificateCopyPublicKey(certificate, &key);
    return key;
}
CFDataRef SecCertificateCopySerialNumberData(SecCertificateRef certificate, CFErrorRef *error) {
    if (error) *error = NULL;
    MineSecCertificate *value = certificate_object(certificate);
    if (value) {
        const mbedtls_x509_buf *serial = &value->parsed->serial;
        return CFDataCreate(NULL, serial->p, serial->len);
    }
    if (error) *error = (CFErrorRef)[[NSError alloc] initWithDomain:@"NSOSStatusErrorDomain"
                                                               code:errSecInvalidCertificateRef userInfo:nil];
    return NULL;
}
CFDataRef SecCertificateCopySerialNumber(SecCertificateRef certificate, CFErrorRef *error) {
    return SecCertificateCopySerialNumberData(certificate, error);
}
OSStatus mineLegacyCertificateKey(SecCertificateRef, SecKeyRef *) __asm("_SecCertificateCopyPublicKey$LEGACYMAC");
OSStatus mineLegacyCertificateKey(SecCertificateRef certificate, SecKeyRef *key) {
    return SecCertificateCopyPublicKey(certificate, key);
}
CFDataRef mineLegacySerialNumber(SecCertificateRef, CFErrorRef *) __asm("_SecCertificateCopySerialNumber$LEGACYMAC");
CFDataRef mineLegacySerialNumber(SecCertificateRef certificate, CFErrorRef *error) {
    return SecCertificateCopySerialNumberData(certificate, error);
}
static NSString *subjectField(SecCertificateRef reference,const char *oid,size_t size) {
    MineSecCertificate *cert=certificate_object(reference);if(!cert) return nil;
    for (mbedtls_x509_name *name=&cert->parsed->subject;name && name->oid.p;name=name->next) {
        if (name->oid.len!=size || memcmp(name->oid.p,oid,size)) continue;
        NSStringEncoding encoding=name->val.tag==30 ? NSUTF16BigEndianStringEncoding :
            name->val.tag==20 ? NSISOLatin1StringEncoding : NSUTF8StringEncoding;
        NSString *text=[[NSString alloc] initWithBytes:name->val.p length:name->val.len encoding:encoding];
        if (text) return text;
    }
    return nil;
}
OSStatus SecCertificateCopyCommonName(SecCertificateRef cert,CFStringRef *output) {
    if (!output) return errSecParam;
    *output=(CFStringRef)subjectField(cert,MBEDTLS_OID_AT_CN,MBEDTLS_OID_SIZE(MBEDTLS_OID_AT_CN));
    return *output ? 0 : cert ? -25300 : errSecInvalidCertificateRef;
}
CFStringRef SecCertificateCopySubjectSummary(SecCertificateRef cert) {
    NSString *name=subjectField(cert,MBEDTLS_OID_AT_CN,MBEDTLS_OID_SIZE(MBEDTLS_OID_AT_CN));
    return (CFStringRef)(name ?: subjectField(cert,MBEDTLS_OID_AT_ORGANIZATION,MBEDTLS_OID_SIZE(MBEDTLS_OID_AT_ORGANIZATION)));
}
SecCertificateRef SecCertificateCreateWithData(CFAllocatorRef allocator,CFDataRef encoded) {
    (void)allocator;
    if (![(id)encoded isKindOfClass:NSData.class]) return NULL;
    CSSM_DATA data = {(size_t)CFDataGetLength(encoded), (uint8_t *)CFDataGetBytePtr(encoded)};
    SecCertificateRef result = NULL;
    SecCertificateCreateFromData(&data,CSSM_CERT_X_509v3,CSSM_CERT_ENCODING_DER,&result);
    return result;
}
OSStatus SecCertificateGetData(SecCertificateRef reference, CSSM_DATA *result) {
    if (!result) return errSecParam;
    *result=(CSSM_DATA){0,NULL};
    MineSecCertificate *value=certificate_object(reference);
    if (!value) return errSecInvalidCertificateRef;
    *result=(CSSM_DATA){value->parsed->raw.len,value->parsed->raw.p};
    return errSecSuccess;
}
OSStatus SecCertificateGetSubject(SecCertificateRef reference, const CSSM_X509_NAME **result) {
    if (!result) return errSecParam;
    *result=NULL;
    MineSecCertificate *value=certificate_object(reference);
    if (!value) return errSecInvalidCertificateRef;
    *result=&value->subject;
    return errSecSuccess;
}
OSStatus SecCertificateGetCLHandle(SecCertificateRef reference, CSSM_CL_HANDLE *result) {
    if (!result) return errSecParam;
    *result=CSSM_INVALID_HANDLE;
    if (!certificate_object(reference)) return errSecInvalidCertificateRef;
    *result=MINE_SECURITY_X509_CL_HANDLE;
    return errSecSuccess;
}

/* Independent DER writer for a Unicode-prepared distinguished name. The
 * returned value is RDNSequence content, as used by SecItem subject matching.
 */
static NSData *tagged(uint8_t tag, NSData *value) {
    NSMutableData *out=[NSMutableData data];
    [out appendBytes:&tag length:1];
    size_t length=value.length;
    if (length<128) {uint8_t byte=(uint8_t)length;[out appendBytes:&byte length:1];}
    else {
        uint8_t encoded[sizeof(size_t)],count=0;
        while (length) {encoded[sizeof(encoded)-1-count++]=(uint8_t)length;length>>=8;}
        uint8_t prefix=0x80|count;[out appendBytes:&prefix length:1];
        [out appendBytes:encoded+sizeof(encoded)-count length:count];
    }
    [out appendData:value];
    return out;
}
static int data_order(const void *a,const void *b) {
    NSData *left=*(NSData *const *)a,*right=*(NSData *const *)b;
    size_t size=left.length<right.length?left.length:right.length;
    int result=memcmp(left.bytes,right.bytes,size);
    return result ? result : left.length<right.length ? -1 : left.length>right.length;
}
CFDataRef SecCertificateCopyNormalizedIssuerContent(SecCertificateRef reference, CFErrorRef *error) {
    if (error) *error=NULL;
    MineSecCertificate *certificate=certificate_object(reference);
    OSStatus status=certificate ? errSecDecode : errSecInvalidCertificateRef;
    @autoreleasepool {
        if (certificate) {
            NSMutableData *content=[NSMutableData data];
            BOOL valid=YES;
            for (mbedtls_x509_name *n=&certificate->parsed->issuer;n && n->oid.p && valid;) {
                NSMutableArray *attributes=[NSMutableArray array];
                BOOL merged;
                do {
                    NSStringEncoding encoding;
                    switch (n->val.tag) {
                    case 12: case 19: case 22: encoding=NSUTF8StringEncoding;break;
                    case 30: encoding=NSUTF16BigEndianStringEncoding;break;
                    default: status=errSecUnimplemented;valid=NO;continue;
                    }
                    NSString *text=[[[NSString alloc]initWithBytes:n->val.p length:n->val.len encoding:encoding]autorelease];
                    if (!text) {valid=NO;break;}
                    text=text.precomposedStringWithCompatibilityMapping.uppercaseString;
                    NSArray *parts=[text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    NSMutableArray *words=[NSMutableArray array];
                    for (NSString *part in parts) if (part.length) [words addObject:part];
                    NSData *normalized=[[words componentsJoinedByString:@" "]dataUsingEncoding:NSUTF8StringEncoding];
                    NSData *oid=[NSData dataWithBytes:n->oid.p length:n->oid.len];
                    NSMutableData *pair=[NSMutableData data];
                    [pair appendData:tagged(6,oid)];
                    [pair appendData:tagged(12,normalized)];
                    [attributes addObject:tagged(0x30,pair)];
                    merged=n->MBEDTLS_PRIVATE(next_merged);n=n->next;
                } while (valid && merged && n);
                if (!valid) break;
                NSUInteger count=attributes.count;
                NSData **ordered=calloc(count?count:1,sizeof(*ordered));
                if (!ordered) {status=errSecAllocate;valid=NO;break;}
                for (NSUInteger i=0;i<count;i++) ordered[i]=[attributes objectAtIndex:i];
                qsort(ordered,count,sizeof(*ordered),data_order);
                NSMutableData *rdn=[NSMutableData data];
                for (NSUInteger i=0;i<count;i++) [rdn appendData:ordered[i]];
                free(ordered);
                [content appendData:tagged(0x31,rdn)];
            }
            if (valid) return (CFDataRef)[content copy];
        }
        if (error) *error=(CFErrorRef)[[NSError alloc]initWithDomain:@"NSOSStatusErrorDomain" code:status userInfo:nil];
        return NULL;
    }
}
CFDataRef SecCertificateCopyNormalizedIssuerSequence(SecCertificateRef reference) {
    @autoreleasepool {
        NSData *content = (id)SecCertificateCopyNormalizedIssuerContent(reference,NULL);
        if (!content) return NULL;
        CFDataRef result = (CFDataRef)[tagged(0x30,content) copy];
        [content release];
        return result;
    }
}
