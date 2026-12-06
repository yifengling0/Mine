/* SPDX-License-Identifier: MIT -- real X.509 trust over the common host verifier. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/SecTrust.h>
#import <Security/SecPolicy.h>
#include <Security/cssmerr.h>
#include <Security/cssmapple.h>
#include <mine/trust_abi.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(struct mine_trust_request)==104 && sizeof(struct mine_trust_result)==32,"Trust transport ABI");
_Static_assert(sizeof(CSSM_TP_APPLE_EVIDENCE_INFO)==48,"Darwin LP64 evidence ABI");

const CFStringRef kSecPropertyTypeTitle = CFSTR("title");
const CFStringRef kSecPropertyTypeError = CFSTR("error");

@interface MineSecTrust : NSObject {
@public
    NSArray *certificates,*policies,*anchors,*chain,*ocspResponses,*scts;
    NSDate *verifyDate;
    NSRecursiveLock *lock;
    NSMutableData *evidence,*codes;
    BOOL anchorsOnly,networkFetchAllowed,networkFetchSpecified;
    uint32_t actionFlags;
    SecTrustResultType result;
    OSStatus status,cssm;
    uint32_t failures;
    int32_t errorDepth;
}
- (void)invalidate;
@end
@implementation MineSecTrust
- (instancetype)init {if((self=[super init]))lock=[NSRecursiveLock new];return self;}
- (void)invalidate {
    [chain release];chain=nil;[evidence release];evidence=nil;[codes release];codes=nil;
    result=kSecTrustResultInvalid;status=cssm=0;failures=0;errorDepth=-1;
}
- (void)dealloc {
    [certificates release];[policies release];[anchors release];[chain release];
    [verifyDate release];[ocspResponses release];[scts release];[lock release];[evidence release];[codes release];[super dealloc];
}
@end
static MineSecTrust *trustObject(SecTrustRef reference) {
    id value=(id)reference;
    return [value isKindOfClass:MineSecTrust.class]?value:nil;
}
static NSArray *objects(CFTypeRef reference,CFTypeID type,BOOL empty) {
    if(!reference)return nil;
    if(CFGetTypeID(reference)==type)return @[(id)reference];
    if(CFGetTypeID(reference)!=CFArrayGetTypeID())return nil;
    NSArray *array=(NSArray *)reference;
    if(!empty && !array.count)return nil;
    for(id item in array)if(CFGetTypeID((CFTypeRef)item)!=type)return nil;
    return array;
}
static BOOL defaultNetworkFetch(NSArray *policies) {
    for(id policy in policies) {
        CFDictionaryRef properties=SecPolicyCopyProperties((SecPolicyRef)policy);
        BOOL ssl=properties && [[(NSDictionary *)properties objectForKey:(id)kSecPolicyOid] isEqual:(id)kSecPolicyAppleSSL];
        if(properties)CFRelease(properties);
        if(ssl)return YES;
    }
    return NO;
}
static OSStatus cssmError(uint32_t flags) {
    if(flags&MINE_TRUST_REVOKED)return CSSMERR_TP_CERT_REVOKED;
    if(flags&MINE_TRUST_SIGNATURE)return CSSMERR_TP_VERIFICATION_FAILURE;
    if(flags&MINE_TRUST_HOSTNAME)return CSSMERR_APPLETP_HOSTNAME_MISMATCH;
    if(flags&MINE_TRUST_EXPIRED)return CSSMERR_TP_CERT_EXPIRED;
    if(flags&MINE_TRUST_FUTURE)return CSSMERR_TP_CERT_NOT_VALID_YET;
    if(flags&MINE_TRUST_UNTRUSTED)return CSSMERR_TP_NOT_TRUSTED;
    if(flags&MINE_TRUST_REVOCATION_UNKNOWN)return CSSMERR_APPLETP_INCOMPLETE_REVOCATION_CHECK;
    return flags?CSSMERR_TP_VERIFY_ACTION_FAILED:0;
}
static void makeEvidence(MineSecTrust *value,NSArray *flags) {
    [value->evidence release];[value->codes release];
    NSUInteger count=value->chain.count;
    value->evidence=[[NSMutableData alloc]initWithLength:count*sizeof(CSSM_TP_APPLE_EVIDENCE_INFO)];
    value->codes=[[NSMutableData alloc]initWithLength:count*sizeof(CSSM_RETURN)];
    CSSM_TP_APPLE_EVIDENCE_INFO *info=value->evidence.mutableBytes;
    CSSM_RETURN *errors=value->codes.mutableBytes;
    for(NSUInteger i=0;i<count;i++) {
        id certificate=value->chain[i];
        NSUInteger index=[value->certificates indexOfObject:certificate];
        if(index!=NSNotFound){info[i].StatusBits|=4;info[i].Index=(uint32_t)index;}
        index=[value->anchors indexOfObject:certificate];
        if(value->anchors && index!=NSNotFound){info[i].StatusBits|=8;info[i].Index=(uint32_t)index;}
        uint32_t attributes=i<flags.count?[flags[i] unsignedIntValue]:0;
        if(attributes&MINE_TRUST_CERT_ROOT)info[i].StatusBits|=16;
        if((attributes&MINE_TRUST_CERT_ANCHOR) && !(info[i].StatusBits&8))info[i].StatusBits|=0x300;
        if(value->failures && value->errorDepth==(int32_t)i) {
            if(value->failures&MINE_TRUST_EXPIRED)info[i].StatusBits|=1;
            if(value->failures&MINE_TRUST_FUTURE)info[i].StatusBits|=2;
            errors[i]=value->cssm;info[i].NumStatusCodes=1;info[i].StatusCodes=errors+i;
        }
    }
}
static uint32_t little32(const unsigned char *bytes) {
    return bytes[0]|(uint32_t)bytes[1]<<8|(uint32_t)bytes[2]<<16|(uint32_t)bytes[3]<<24;
}
static OSStatus acceptChain(MineSecTrust *value,const struct mine_trust_result *reply,const void *packet) {
    NSMutableArray *chain=[NSMutableArray array],*flags=[NSMutableArray array];
    const unsigned char *bytes=packet;uint64_t offset=0;
    for(uint32_t i=0;i<reply->certificate_count;i++) {
        if(reply->packet_size-offset<8)return errSecDecode;
        uint32_t size=little32(bytes+offset),attributes=little32(bytes+offset+4);offset+=8;
        if(size>reply->packet_size-offset)return errSecDecode;
        CSSM_DATA data={size,(uint8_t *)bytes+offset};SecCertificateRef certificate=NULL;
        OSStatus status=SecCertificateCreateFromData(&data,CSSM_CERT_X_509v3,CSSM_CERT_ENCODING_DER,&certificate);
        if(status)return status;
        [chain addObject:(id)certificate];CFRelease(certificate);[flags addObject:@(attributes)];offset+=size;
    }
    if(offset!=reply->packet_size || !chain.count)return errSecDecode;
    [value->chain release];value->chain=[chain copy];
    makeEvidence(value,flags);
    return errSecSuccess;
}
static NSMutableData *responseRecords(NSArray *values) {
    NSMutableData *data=[NSMutableData dataWithLength:values.count*sizeof(struct mine_trust_der)];
    struct mine_trust_der *records=data.mutableBytes;
    for(NSUInteger i=0;i<values.count;i++) {
        NSData *bytes=values[i];records[i]=(struct mine_trust_der){bytes.bytes,bytes.length};
    }
    return data;
}
static OSStatus evaluate(MineSecTrust *value) {
    [value invalidate];
    value->result=kSecTrustResultOtherError;
    NSMutableData *input=[NSMutableData dataWithLength:value->certificates.count*sizeof(struct mine_trust_der)];
    NSMutableData *anchors=[NSMutableData dataWithLength:value->anchors.count*sizeof(struct mine_trust_der)];
    struct mine_trust_der *certs=input.mutableBytes,*roots=anchors.mutableBytes;
    for(NSUInteger i=0;i<value->certificates.count;i++) {
        CSSM_DATA data;OSStatus status=SecCertificateGetData((SecCertificateRef)value->certificates[i],&data);
        if(status)return value->status=status;certs[i]=(struct mine_trust_der){data.Data,data.Length};
    }
    for(NSUInteger i=0;i<value->anchors.count;i++) {
        CSSM_DATA data;OSStatus status=SecCertificateGetData((SecCertificateRef)value->anchors[i],&data);
        if(status)return value->status=status;roots[i]=(struct mine_trust_der){data.Data,data.Length};
    }
    NSMutableArray *tls=[NSMutableArray array];
    uint32_t revocationFlags=0;
    for(id policy in value->policies) {
        NSDictionary *properties=[(id)SecPolicyCopyProperties((SecPolicyRef)policy) autorelease];
        if(!properties)return value->status=errSecAllocate;
        NSString *oid=properties[(id)kSecPolicyOid];
        if([oid isEqual:(id)kSecPolicyAppleSSL])[tls addObject:properties];
        else if([oid isEqual:@"1.2.840.113635.100.1.21"] || [oid isEqual:@"1.2.840.113635.100.1.7"]) {
            uint64_t flags=[properties[@"SecPolicyRevocationFlags"] unsignedLongLongValue];
            if(flags>UINT32_MAX)return value->status=errSecParam;
            revocationFlags|=(uint32_t)flags;
        } else if(![oid isEqual:@"1.2.840.113635.100.1.2"])
            return value->status=errSecUnimplemented;
    }
    if(!tls.count)[tls addObject:@{}];
    BOOL haveFailure=NO;
    NSMutableData *ocsp=responseRecords(value->ocspResponses),*scts=responseRecords(value->scts);
    for(NSDictionary *policy in tls) {
        NSString *hostname=policy[@"SecPolicyName"];
        const char *name=hostname.UTF8String;
        if(hostname && (!hostname.length || !name))return value->status=errSecParam;
        if(hostname && [hostname rangeOfString:[NSString stringWithCharacters:(const unichar[]){0} length:1]].location!=NSNotFound)
            return value->status=errSecParam;
        struct mine_trust_request request={.size=sizeof(request),
            .flags=(value->anchorsOnly?MINE_TRUST_ANCHORS_ONLY:0)|(value->verifyDate?MINE_TRUST_VERIFY_DATE:0)|
                   (value->networkFetchAllowed?MINE_TRUST_NETWORK_FETCH:0),
            .certificates=certs,.certificate_count=value->certificates.count,
            .anchors=roots,.anchor_count=value->anchors.count,.hostname=name,
            .verify_time=value->verifyDate?(int64_t)floor(value->verifyDate.timeIntervalSince1970):0,
            .purpose=policy.count?([policy[@"SecPolicyClient"] boolValue]?MINE_TRUST_TLS_CLIENT:MINE_TRUST_TLS_SERVER):MINE_TRUST_BASIC,
            .ocsp_responses=ocsp.bytes,.ocsp_response_count=value->ocspResponses.count,
            .scts=scts.bytes,.sct_count=value->scts.count,
            .action_flags=value->actionFlags,.revocation_flags=revocationFlags};
        struct mine_trust_result reply;void *packet=NULL;
        OSStatus status=mine_host_trust_evaluate(&request,&reply,&packet);
        if(status){free(packet);return value->status=status;}
        if(!haveFailure) {
            value->failures=reply.failures;value->errorDepth=reply.error_depth;value->cssm=cssmError(reply.failures);
            status=acceptChain(value,&reply,packet);
            if(reply.failures)haveFailure=YES;
        }
        free(packet);
        if(status)return value->status=status;
    }
    value->result=!value->failures?kSecTrustResultUnspecified:
        (value->failures&(MINE_TRUST_SIGNATURE|MINE_TRUST_REVOKED))?kSecTrustResultFatalTrustFailure:kSecTrustResultRecoverableTrustFailure;
    return value->status=errSecSuccess;
}
CFTypeID SecTrustGetTypeID(void){return (CFTypeID)MineSecTrust.class;}
OSStatus SecTrustCreateWithCertificates(CFTypeRef certificates,CFTypeRef policies,SecTrustRef *result) {
    if(!result)return errSecParam;*result=NULL;
    NSArray *input=objects(certificates,SecCertificateGetTypeID(),NO);
    NSArray *rules=policies?objects(policies,SecPolicyGetTypeID(),NO):nil;
    if(!input || (policies && !rules))return errSecParam;
    MineSecTrust *value=[MineSecTrust new];if(!value)return errSecAllocate;
    value->certificates=[input copy];
    if(rules)value->policies=[rules copy];
    else {SecPolicyRef policy=SecPolicyCreateBasicX509();if(!policy){[value release];return errSecAllocate;}value->policies=[@[(id)policy] copy];CFRelease(policy);}
    value->networkFetchAllowed=defaultNetworkFetch(value->policies);
    *result=(SecTrustRef)value;
    if(getenv("MINE_TRACE_SEC_TRUST"))fprintf(stderr,"mine: SecTrust create certificates=%lu policies=%lu status=0\n",(unsigned long)value->certificates.count,(unsigned long)value->policies.count);
    return errSecSuccess;
}
OSStatus SecTrustEvaluate(SecTrustRef reference,SecTrustResultType *result) {
    if(!result)return errSecParam;*result=kSecTrustResultInvalid;
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    @autoreleasepool {
        [value->lock lock];
        @try {
            OSStatus status=evaluate(value);*result=value->result;
            if(getenv("MINE_TRACE_SEC_TRUST"))fprintf(stderr,"mine: SecTrust evaluate status=%d result=%u failures=%u\n",status,*result,value->failures);
            return status;
        }
        @finally {[value->lock unlock];}
    }
}
static OSStatus ensureEvaluation(MineSecTrust *value) {
    return value->result==kSecTrustResultInvalid?evaluate(value):value->status;
}
OSStatus SecTrustGetTrustResult(SecTrustRef reference,SecTrustResultType *result) {
    if(!result)return errSecParam;*result=kSecTrustResultInvalid;
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];*result=value->result;[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustGetCssmResultCode(SecTrustRef reference,OSStatus *result) {
    if(!result)return errSecParam;*result=0;
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];OSStatus status=value->result==kSecTrustResultInvalid?errSecTrustNotAvailable:value->status;
    if(!status)*result=value->cssm;[value->lock unlock];return status;
}
OSStatus SecTrustGetResult(SecTrustRef reference,SecTrustResultType *result,CFArrayRef *chain,CSSM_TP_APPLE_EVIDENCE_INFO **evidence) {
    if(result)*result=kSecTrustResultInvalid;if(chain)*chain=NULL;if(evidence)*evidence=NULL;
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];
    @try {
        OSStatus status=ensureEvaluation(value);if(result)*result=value->result;
        if(chain)*chain=(CFArrayRef)[value->chain copy];
        if(evidence)*evidence=value->evidence.mutableBytes;
        return status;
    } @finally {[value->lock unlock];}
}
CFIndex SecTrustGetCertificateCount(SecTrustRef reference) {
    MineSecTrust *value=trustObject(reference);if(!value)return 0;
    [value->lock lock];ensureEvaluation(value);CFIndex count=value->chain.count;[value->lock unlock];return count;
}
SecCertificateRef SecTrustGetCertificateAtIndex(SecTrustRef reference,CFIndex index) {
    MineSecTrust *value=trustObject(reference);if(!value || index<0)return NULL;
    [value->lock lock];ensureEvaluation(value);
    id certificate=(NSUInteger)index<value->chain.count?value->chain[(NSUInteger)index]:nil;
    [value->lock unlock];return (SecCertificateRef)certificate;
}
SecKeyRef SecTrustCopyKey(SecTrustRef reference) {
    MineSecTrust *trust = trustObject(reference);
    if (!trust) return NULL;
    return SecCertificateCopyKey((SecCertificateRef)trust->certificates.firstObject);
}
SecKeyRef SecTrustCopyPublicKey(SecTrustRef reference) {
    return SecTrustCopyKey(reference);
}
CFArrayRef SecTrustCopyCertificateChain(SecTrustRef reference) {
    MineSecTrust *value=trustObject(reference);if(!value)return NULL;
    [value->lock lock];ensureEvaluation(value);CFArrayRef result=(CFArrayRef)[value->chain copy];[value->lock unlock];return result;
}

CFArrayRef SecTrustCopyProperties(SecTrustRef reference) {
    MineSecTrust *trust = trustObject(reference);
    if (!trust) return NULL;
    @autoreleasepool {
        [trust->lock lock];
        @try {
            NSMutableArray *properties = [NSMutableArray arrayWithCapacity:trust->chain.count];
            for (NSUInteger index = 0; index < trust->chain.count; ++index) {
                NSMutableDictionary *entry = [NSMutableDictionary dictionary];
                CFStringRef title = SecCertificateCopySubjectSummary((SecCertificateRef)trust->chain[index]);
                if (title) {
                    entry[(id)kSecPropertyTypeTitle] = (id)title;
                    CFRelease(title);
                }
                OSStatus error = trust->status ?: trust->cssm;
                if (index == 0 && error) {
                    CFStringRef message = SecCopyErrorMessageString(error, NULL);
                    if (message) {
                        entry[(id)kSecPropertyTypeError] = (id)message;
                        CFRelease(message);
                    }
                }
                [properties addObject:[[entry copy] autorelease]];
            }
            return (CFArrayRef)[properties copy];
        } @finally {
            [trust->lock unlock];
        }
    }
}

OSStatus SecTrustSetAnchorCertificates(SecTrustRef reference,CFArrayRef anchors) {
    MineSecTrust *value=trustObject(reference);NSArray *input=anchors?objects(anchors,SecCertificateGetTypeID(),YES):nil;
    if(!value || (anchors && !input))return errSecParam;
    [value->lock lock];[value->anchors release];value->anchors=[input copy];value->anchorsOnly=anchors!=NULL;
    [value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustSetAnchorCertificatesOnly(SecTrustRef reference,Boolean only) {
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];value->anchorsOnly=!!only;[value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustSetPolicies(SecTrustRef reference,CFTypeRef policies) {
    MineSecTrust *value=trustObject(reference);NSArray *input=objects(policies,SecPolicyGetTypeID(),NO);
    if(!value || !input)return errSecParam;
    [value->lock lock];[value->policies release];value->policies=[input copy];
    if(!value->networkFetchSpecified)value->networkFetchAllowed=defaultNetworkFetch(value->policies);
    [value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustCopyPolicies(SecTrustRef reference,CFArrayRef *result) {
    if(!result)return errSecParam;*result=NULL;MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];*result=(CFArrayRef)[value->policies copy];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustSetVerifyDate(SecTrustRef reference,CFDateRef date) {
    MineSecTrust *value=trustObject(reference);
    if(!value || (date && CFGetTypeID(date)!=CFDateGetTypeID()))return errSecParam;
    double seconds=date?[(NSDate *)date timeIntervalSince1970]:0;
    if(!isfinite(seconds)||seconds< -0x1p63||seconds>=0x1p63)return errSecParam;
    [value->lock lock];[value->verifyDate release];value->verifyDate=[(id)date copy];[value invalidate];[value->lock unlock];return errSecSuccess;
}
CFAbsoluteTime SecTrustGetVerifyTime(SecTrustRef reference) {
    MineSecTrust *value=trustObject(reference);if(!value)return 0;
    [value->lock lock];CFAbsoluteTime result=CFDateGetAbsoluteTime((CFDateRef)(value->verifyDate?:[NSDate date]));
    [value->lock unlock];return result;
}
bool SecTrustEvaluateWithError(SecTrustRef reference,CFErrorRef *error) {
    if(error)*error=NULL;SecTrustResultType result;OSStatus status=SecTrustEvaluate(reference,&result);
    BOOL valid=!status && (result==kSecTrustResultUnspecified || result==kSecTrustResultProceed);
    if(!valid && error)*error=CFErrorCreate(NULL,CFSTR("NSOSStatusErrorDomain"),status?:errSecVerifyFailed,NULL);
    return valid;
}

static OSStatus actionOptions(SecTrustRef reference,uint32_t flags) {
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    if(flags&~(CSSM_TP_ACTION_FETCH_CERT_FROM_NET|CSSM_TP_ACTION_TRUST_SETTINGS))return errSecUnimplemented;
    [value->lock lock];value->actionFlags=flags;
    value->networkFetchSpecified=YES;
    value->networkFetchAllowed=!!(flags&CSSM_TP_ACTION_FETCH_CERT_FROM_NET);
    [value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustSetOptions(SecTrustRef reference,SecTrustOptionFlags flags) {
    return actionOptions(reference,flags);
}
OSStatus SecTrustSetParameters(SecTrustRef reference,CSSM_TP_ACTION action,CFDataRef data) {
    if(!trustObject(reference) || !data || CFGetTypeID(data)!=CFDataGetTypeID() ||
       CFDataGetLength(data)!=sizeof(CSSM_APPLE_TP_ACTION_DATA))return errSecParam;
    if(action!=CSSM_TP_ACTION_DEFAULT)return errSecUnimplemented;
    CSSM_APPLE_TP_ACTION_DATA options;memcpy(&options,CFDataGetBytePtr(data),sizeof(options));
    if(options.Version!=CSSM_APPLE_TP_ACTION_VERSION)return errSecParam;
    OSStatus result=actionOptions(reference,options.ActionFlags);
    if(getenv("MINE_TRACE_SEC_TRUST"))fprintf(stderr,"mine: SecTrust parameters action=%u flags=%u status=%d\n",action,options.ActionFlags,result);
    return result;
}
OSStatus SecTrustSetNetworkFetchAllowed(SecTrustRef reference,Boolean allowed) {
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    [value->lock lock];value->networkFetchAllowed=!!allowed;value->networkFetchSpecified=YES;
    [value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustGetNetworkFetchAllowed(SecTrustRef reference,Boolean *allowed) {
    MineSecTrust *value=trustObject(reference);if(!value || !allowed)return errSecParam;
    [value->lock lock];*allowed=value->networkFetchAllowed;[value->lock unlock];return errSecSuccess;
}
static OSStatus setResponses(SecTrustRef reference,CFTypeRef responses,BOOL timestamp) {
    MineSecTrust *value=trustObject(reference);if(!value)return errSecParam;
    if(timestamp && responses && CFGetTypeID(responses)!=CFArrayGetTypeID())return errSecParam;
    NSArray *input=responses?objects(responses,CFDataGetTypeID(),YES):nil;
    if(responses && !input)return errSecParam;
    // Both the array and mutable data values become owned immutable inputs.
    NSMutableArray *copies=[NSMutableArray arrayWithCapacity:input.count];
    for(NSData *bytes in input)[copies addObject:[[bytes copy] autorelease]];
    [value->lock lock];
    NSArray **slot=timestamp?&value->scts:&value->ocspResponses;
    [*slot release];*slot=[copies copy];[value invalidate];[value->lock unlock];return errSecSuccess;
}
OSStatus SecTrustSetOCSPResponse(SecTrustRef reference,CFTypeRef responses) {
    return setResponses(reference,responses,NO);
}
OSStatus SecTrustSetSignedCertificateTimestamps(SecTrustRef reference,CFArrayRef timestamps) {
    return setResponses(reference,timestamps,YES);
}
