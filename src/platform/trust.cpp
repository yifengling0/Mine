// SPDX-License-Identifier: MIT -- use Mine's existing OpenSSL host provider.
#include "../../sdk/include/mine/codesign_cms_abi.h"
#include "../../sdk/include/mine/trust_abi.h"
#include "../bridge/allocation.hpp"
#include "http.hpp"
#include <openssl/cms.h>
#include <openssl/ct.h>
#include <openssl/err.h>
#include <openssl/ocsp.h>
#include <openssl/pkcs7.h>
#include <openssl/pkcs12.h>
#include <openssl/x509.h>
#include <openssl/x509_vfy.h>
#include <openssl/x509v3.h>
#include <arpa/inet.h>
#include <algorithm>
#include <cerrno>
#include <climits>
#include <cstddef>
#include <chrono>
#include <ctime>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <string>
#include <unordered_set>
#include <vector>

namespace mine {
namespace {
using Certificate = std::unique_ptr<X509, decltype(&X509_free)>;
using Store = std::unique_ptr<X509_STORE, decltype(&X509_STORE_free)>;
struct X509Stack {
    STACK_OF(X509) *value = sk_X509_new_null();
    ~X509Stack() { sk_X509_free(value); }
};
struct Failure { int32_t status; };
void require(bool condition, int32_t status) { if (!condition) throw Failure{status}; }
constexpr int32_t parameterError = -50, allocationError = -108, decodeError = -26275,
                  unavailableError = -25291, unsupportedError = -4;
static_assert(sizeof(mine_trust_request)==104&&offsetof(mine_trust_request,ocsp_responses)==64);
Certificate parse(const mine_trust_der &der) {
    require(der.bytes && der.length && der.length <= LONG_MAX, parameterError);
    auto *begin = static_cast<const unsigned char *>(der.bytes);
    auto *cursor = begin;
    Certificate certificate(d2i_X509(nullptr, &cursor, long(der.length)), X509_free);
    require(certificate && cursor == begin + der.length, decodeError);
    return certificate;
}
bool loadDefaultTrustPaths(X509_STORE *store) {
    if (!store) return false;
    bool loaded = X509_STORE_set_default_paths(store) == 1;
#ifdef __OHOS__
    if (!std::getenv("SSL_CERT_FILE")) {
        if (X509_STORE_load_file(store, "/etc/ssl/certs/cacert.pem") == 1)
            loaded = true;
        else
            ERR_clear_error();
    }
#endif
    return loaded;
}
X509_STORE *systemStore() {
    // X509_STORE's lookup cache is shared; each evaluation owns its context and
    // parameters. No process-wide Mine lock serializes independent TLS chains.
    static Store store = [] {
        Store value(X509_STORE_new(), X509_STORE_free);
        if (value && !loadDefaultTrustPaths(value.get())) value.reset();
        return value;
    }();
    return store.get();
}
uint32_t failureFlags(int error) {
    switch (error) {
    case X509_V_OK: return 0;
    case X509_V_ERR_CERT_HAS_EXPIRED: return MINE_TRUST_EXPIRED;
    case X509_V_ERR_CERT_NOT_YET_VALID: return MINE_TRUST_FUTURE;
    case X509_V_ERR_HOSTNAME_MISMATCH: case X509_V_ERR_IP_ADDRESS_MISMATCH:
        return MINE_TRUST_HOSTNAME;
    case X509_V_ERR_DEPTH_ZERO_SELF_SIGNED_CERT: case X509_V_ERR_SELF_SIGNED_CERT_IN_CHAIN:
    case X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT: case X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT_LOCALLY:
    case X509_V_ERR_UNABLE_TO_VERIFY_LEAF_SIGNATURE: case X509_V_ERR_CERT_UNTRUSTED:
        return MINE_TRUST_UNTRUSTED;
    case X509_V_ERR_CERT_SIGNATURE_FAILURE: case X509_V_ERR_UNABLE_TO_DECRYPT_CERT_SIGNATURE:
        return MINE_TRUST_SIGNATURE;
    case X509_V_ERR_CERT_REVOKED: return MINE_TRUST_REVOKED;
    default: return MINE_TRUST_POLICY;
    }
}
using Context=std::unique_ptr<X509_STORE_CTX,decltype(&X509_STORE_CTX_free)>;
Context verify(const mine_trust_request &request,X509_STORE *store,X509 *leaf,STACK_OF(X509) *untrusted) {
    Context context(X509_STORE_CTX_new(),X509_STORE_CTX_free);
    require(bool(context),allocationError);
    require(X509_STORE_CTX_init(context.get(),store,leaf,untrusted)==1,unavailableError);
    auto *parameters=X509_STORE_CTX_get0_param(context.get());
    X509_VERIFY_PARAM_set_auth_level(parameters,2);
    if(request.anchor_count)X509_VERIFY_PARAM_set_flags(parameters,X509_V_FLAG_PARTIAL_CHAIN);
    if(request.purpose!=MINE_TRUST_BASIC)
        require(X509_STORE_CTX_set_purpose(context.get(),request.purpose==MINE_TRUST_TLS_SERVER?X509_PURPOSE_SSL_SERVER:X509_PURPOSE_SSL_CLIENT)==1,unavailableError);
    if(request.flags&MINE_TRUST_VERIFY_DATE)X509_VERIFY_PARAM_set_time(parameters,time_t(request.verify_time));
    if(request.hostname&&*request.hostname) {
        unsigned char address[16];
        if(inet_pton(AF_INET,request.hostname,address)==1||inet_pton(AF_INET6,request.hostname,address)==1)
            require(X509_VERIFY_PARAM_set1_ip_asc(parameters,request.hostname)==1,parameterError);
        else {
            X509_VERIFY_PARAM_set_hostflags(parameters,X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
            require(X509_VERIFY_PARAM_set1_host(parameters,request.hostname,0)==1,parameterError);
        }
    }
    const int verified=X509_verify_cert(context.get());
    require(verified>=0&&((verified==1)==(X509_STORE_CTX_get_error(context.get())==X509_V_OK)),unavailableError);
    return context;
}
bool missingIssuer(int error) {
    return error==X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT||error==X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT_LOCALLY||
           error==X509_V_ERR_UNABLE_TO_VERIFY_LEAF_SIGNATURE;
}
std::vector<std::string> issuerUrls(X509 *certificate) {
    std::vector<std::string> result;
    std::unique_ptr<AUTHORITY_INFO_ACCESS,decltype(&AUTHORITY_INFO_ACCESS_free)> aia(
        static_cast<AUTHORITY_INFO_ACCESS *>(X509_get_ext_d2i(certificate,NID_info_access,nullptr,nullptr)),AUTHORITY_INFO_ACCESS_free);
    if(!aia)return result;
    for(int i=0;i<sk_ACCESS_DESCRIPTION_num(aia.get());++i) {
        const auto *entry=sk_ACCESS_DESCRIPTION_value(aia.get(),i);
        if(OBJ_obj2nid(entry->method)!=NID_ad_ca_issuers||entry->location->type!=GEN_URI)continue;
        const auto *uri=entry->location->d.uniformResourceIdentifier;
        const auto length=ASN1_STRING_length(uri);const auto *bytes=ASN1_STRING_get0_data(uri);
        if(length<=0||length>8192||std::memchr(bytes,0,length))continue;
        std::string url(reinterpret_cast<const char *>(bytes),length),scheme=url.substr(0,url.find(':'));
        for(auto &c:scheme)if(c>='A'&&c<='Z')c+=32;
        if(scheme=="http"||scheme=="https")result.push_back(std::move(url));
    }
    return result;
}
bool appendDownloaded(const std::vector<uint8_t> &bytes,std::vector<Certificate> &certificates,STACK_OF(X509) *untrusted) {
    if(bytes.empty()||bytes.size()>LONG_MAX)return false;
    bool added=false;
    auto append=[&](X509 *certificate) {
        for(const auto &known:certificates)if(X509_cmp(known.get(),certificate)==0)return;
        require(X509_up_ref(certificate)==1,allocationError);
        Certificate owned(certificate,X509_free);
        certificates.push_back(std::move(owned));
        require(sk_X509_push(untrusted,certificate),allocationError);
        added=true;
    };
    auto *cursor=bytes.data();
    Certificate single(d2i_X509(nullptr,&cursor,long(bytes.size())),X509_free);
    if(single&&cursor==bytes.data()+bytes.size()){append(single.get());return added;}
    ERR_clear_error();cursor=bytes.data();
    std::unique_ptr<PKCS7,decltype(&PKCS7_free)> bundle(d2i_PKCS7(nullptr,&cursor,long(bytes.size())),PKCS7_free);
    if(!bundle||cursor!=bytes.data()+bytes.size()||!PKCS7_type_is_signed(bundle.get())) {ERR_clear_error();return false;}
    auto *chain=bundle->d.sign->cert;
    const int count=chain?sk_X509_num(chain):0;
    if(count>64)return false;
    for(int i=0;i<count;++i)append(sk_X509_value(chain,i));
    return added;
}
void completeIssuers(const mine_trust_request &request,X509_STORE *store,std::vector<Certificate> &certificates,
                     STACK_OF(X509) *untrusted,Context &context) {
    if(!(request.flags&MINE_TRUST_NETWORK_FETCH))return;
    std::unordered_set<std::string> fetched;
    const auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(10);
    while(missingIssuer(X509_STORE_CTX_get_error(context.get()))&&fetched.size()<8) {
        auto *current=X509_STORE_CTX_get_current_cert(context.get());
        if(!current)current=certificates.front().get();
        bool added=false;
        for(const auto &url:issuerUrls(current)) {
            const double remaining=std::chrono::duration<double>(deadline-std::chrono::steady_clock::now()).count();
            if(remaining<=0||fetched.size()>=8)break;
            if(!fetched.insert(url).second)continue;
            std::vector<uint8_t> body;
            if(http_fetch_certificate(url.c_str(),std::min(remaining,3.0),1024*1024,body))continue;
            if(appendDownloaded(body,certificates,untrusted)){added=true;break;}
        }
        if(!added)break;
        // Downloaded objects are only in the untrusted stack. The original
        // store and explicit anchors are never populated from network data.
        context=verify(request,store,certificates.front().get(),untrusted);
    }
}
void parseScts(const mine_trust_request &request) {
    for(uint64_t i=0;i<request.sct_count;++i) {
        const auto &item=request.scts[i];
        require(item.bytes&&item.length&&item.length<=65535,parameterError);
        auto *begin=static_cast<const unsigned char *>(item.bytes),*cursor=begin;
        std::unique_ptr<SCT,decltype(&SCT_free)> sct(o2i_SCT(nullptr,&cursor,size_t(item.length)),SCT_free);
        require(sct&&cursor==begin+item.length,decodeError);
        // Parsing supplemental data is not a CT-policy decision. No log store
        // or SCT signature verification is claimed by ordinary X.509 success.
    }
}
bool ocspTime(const ASN1_TIME *value,int64_t &seconds) {
    std::tm date{};
    if(!value||ASN1_TIME_to_tm(value,&date)!=1)return false;
    errno=0;const auto result=::timegm(&date);
    if(result==time_t(-1)&&errno)return false;
    seconds=int64_t(result);return true;
}
bool later(int64_t value,int64_t reference,uint64_t allowance) {
    return value>reference&&uint64_t(value)-uint64_t(reference)>allowance;
}
void revocation(const mine_trust_request &request,X509_STORE *store,STACK_OF(X509) *chain,
                int untrustedCount,mine_trust_result &result) {
    const int count=sk_X509_num(chain),needed=std::min(untrustedCount,count);
    std::vector<bool> good(size_t(std::max(needed,0)),false);
    const int64_t now=request.flags&MINE_TRUST_VERIFY_DATE?request.verify_time:int64_t(std::time(nullptr));
    auto fail=[&](uint32_t flags,int error,int depth) {
        result.failures|=flags;
        if(!result.native_error||(flags&MINE_TRUST_REVOKED)){result.native_error=error;result.error_depth=depth;}
    };
    for(uint64_t i=0;i<request.ocsp_response_count;++i) {
        const auto &input=request.ocsp_responses[i];
        require(input.bytes&&input.length&&input.length<=LONG_MAX,parameterError);
        auto *begin=static_cast<const unsigned char *>(input.bytes),*cursor=begin;
        std::unique_ptr<OCSP_RESPONSE,decltype(&OCSP_RESPONSE_free)> response(d2i_OCSP_RESPONSE(nullptr,&cursor,long(input.length)),OCSP_RESPONSE_free);
        require(response&&cursor==begin+input.length,decodeError);
        if(OCSP_response_status(response.get())!=OCSP_RESPONSE_STATUS_SUCCESSFUL) {
            fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_FAILED,0);continue;
        }
        std::unique_ptr<OCSP_BASICRESP,decltype(&OCSP_BASICRESP_free)> basic(OCSP_response_get1_basic(response.get()),OCSP_BASICRESP_free);
        require(bool(basic),decodeError);
        if(OCSP_basic_verify(basic.get(),chain,store,0)!=1) {
            fail(MINE_TRUST_REVOCATION_UNKNOWN|MINE_TRUST_SIGNATURE,X509_V_ERR_OCSP_VERIFY_FAILED,0);continue;
        }
        int64_t produced=0;
        if(!ocspTime(OCSP_resp_get0_produced_at(basic.get()),produced)||later(produced,now,300)) {
            fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_FAILED,0);continue;
        }
        bool relevant=false;
        for(int j=0;j<OCSP_resp_count(basic.get());++j) {
            auto *single=OCSP_resp_get0(basic.get(),j);
            const auto *id=OCSP_SINGLERESP_get0_id(single);
            ASN1_OBJECT *algorithm=nullptr;
            require(OCSP_id_get0_info(nullptr,&algorithm,nullptr,nullptr,const_cast<OCSP_CERTID *>(id))==1,decodeError);
            const EVP_MD *digest=EVP_get_digestbyobj(algorithm);
            if(!digest){fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_FAILED,0);continue;}
            for(int depth=0;depth<needed&&depth+1<count;++depth) {
                std::unique_ptr<OCSP_CERTID,decltype(&OCSP_CERTID_free)> expected(
                    OCSP_cert_to_id(digest,sk_X509_value(chain,depth),sk_X509_value(chain,depth+1)),OCSP_CERTID_free);
                require(bool(expected),allocationError);
                if(OCSP_id_cmp(expected.get(),id))continue;
                relevant=true;
                ASN1_GENERALIZEDTIME *revoked=nullptr,*thisUpdate=nullptr,*nextUpdate=nullptr;int reason=0;
                const int state=OCSP_single_get0_status(single,&reason,&revoked,&thisUpdate,&nextUpdate);
                int64_t first=0,last=0;
                if(!ocspTime(thisUpdate,first)||later(first,now,300)||later(first,produced,300)||
                    (nextUpdate&&(!ocspTime(nextUpdate,last)||last<first||later(now,last,300)))||
                    (!nextUpdate&&later(now,first,86400))) {
                    fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_FAILED,depth);continue;
                }
                if(state==V_OCSP_CERTSTATUS_GOOD)good[size_t(depth)]=true;
                else if(state==V_OCSP_CERTSTATUS_REVOKED) {
                    int64_t when=0;
                    if(!ocspTime(revoked,when)||later(when,now,300))
                        fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_FAILED,depth);
                    else fail(MINE_TRUST_REVOKED,X509_V_ERR_CERT_REVOKED,depth);
                } else fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_CERT_UNKNOWN,depth);
            }
        }
        if(!relevant)fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_CERT_UNKNOWN,0);
    }
    if(request.revocation_flags&8)for(int i=0;i<needed;++i)
        if(!good[size_t(i)])fail(MINE_TRUST_REVOCATION_UNKNOWN,X509_V_ERR_OCSP_VERIFY_NEEDED,i);
}
void append32(std::vector<uint8_t> &packet, uint32_t value) {
    for (unsigned shift = 0; shift < 32; shift += 8) packet.push_back(value >> shift);
}
} // namespace

extern "C" int32_t mine_host_trust_copy_anchors(mine_trust_result *result, void **output) {
    if (output) *output = nullptr;
    if (!result || !output) return parameterError;
    *result = {}; result->size = sizeof(*result);
    try {
        // A fresh store cannot accidentally enumerate certificates cached from
        // an unrelated peer chain. Load exactly the provider's default roots.
        Store store(X509_STORE_new(), X509_STORE_free);
        require(bool(store), allocationError);
        require(loadDefaultTrustPaths(store.get()), unavailableError);
        // OpenSSL loads CApath entries lazily by subject hash. Enumerating that
        // same configured path must materialize only its hashed certificate
        // names, including collision suffixes, rather than arbitrary files.
        const char *directory = std::getenv(X509_get_default_cert_dir_env());
        if (!directory) directory = X509_get_default_cert_dir();
        std::string directories = directory ? directory : "";
        for (size_t begin = 0; begin < directories.size();) {
            size_t end = directories.find(':', begin);
            if (end == std::string::npos) end = directories.size();
            auto path = directories.substr(begin, end - begin);
            std::error_code error;
            std::filesystem::directory_iterator iterator(path, error), finish;
            while (!error && iterator != finish) {
                const auto name = iterator->path().filename().string();
                bool hashed = name.size() >= 10 && name[8] == '.';
                for (size_t i = 0; hashed && i < 8; ++i)
                    hashed = (name[i] >= '0' && name[i] <= '9') ||
                             (name[i] >= 'a' && name[i] <= 'f');
                for (size_t i = 9; hashed && i < name.size(); ++i)
                    hashed = name[i] >= '0' && name[i] <= '9';
                if (hashed) {
                    X509_STORE_load_file(store.get(), iterator->path().c_str());
                    ERR_clear_error(); // A malformed optional CApath entry is not a root.
                }
                iterator.increment(error);
            }
            begin = end + 1;
        }
        struct Certificates {
            STACK_OF(X509) *value;
            ~Certificates() { sk_X509_pop_free(value, X509_free); }
        } certificates{X509_STORE_get1_all_certs(store.get())};
        require(certificates.value, allocationError);
        std::vector<uint8_t> packet;
        const int count = sk_X509_num(certificates.value);
        for (int i = 0; i < count; ++i) {
            auto *certificate = sk_X509_value(certificates.value, i);
            int length = i2d_X509(certificate, nullptr);
            require(length > 0, decodeError);
            uint32_t flags = MINE_TRUST_CERT_ANCHOR;
            if (X509_NAME_cmp(X509_get_subject_name(certificate), X509_get_issuer_name(certificate)) == 0 &&
                X509_verify(certificate, X509_get0_pubkey(certificate)) == 1)
                flags |= MINE_TRUST_CERT_ROOT;
            const int server = X509_check_trust(certificate, X509_TRUST_SSL_SERVER, 0);
            const int client = X509_check_trust(certificate, X509_TRUST_SSL_CLIENT, 0);
            if (server == X509_TRUST_TRUSTED) flags |= MINE_TRUST_ANCHOR_TLS_SERVER;
            if (client == X509_TRUST_TRUSTED) flags |= MINE_TRUST_ANCHOR_TLS_CLIENT;
            if (server == X509_TRUST_REJECTED) flags |= MINE_TRUST_ANCHOR_DENY_TLS_SERVER;
            if (client == X509_TRUST_REJECTED) flags |= MINE_TRUST_ANCHOR_DENY_TLS_CLIENT;
            if ((flags & MINE_TRUST_CERT_ROOT) &&
                sk_ASN1_OBJECT_num(X509_get0_trust_objects(certificate)) <= 0 &&
                sk_ASN1_OBJECT_num(X509_get0_reject_objects(certificate)) <= 0)
                flags |= MINE_TRUST_ANCHOR_UNRESTRICTED;
            append32(packet, uint32_t(length)); append32(packet, flags);
            const size_t offset = packet.size(); packet.resize(offset + size_t(length));
            auto *destination = packet.data() + offset;
            require(i2d_X509(certificate, &destination) == length, decodeError);
        }
        if (!packet.empty()) {
            void *memory = guest_malloc(packet.size());
            require(memory, allocationError);
            std::memcpy(memory, packet.data(), packet.size());
            *output = memory;
        }
        result->certificate_count = uint32_t(count);
        result->packet_size = packet.size();
        if (std::getenv("MINE_TRACE_SEC_TRUST"))
            std::fprintf(stderr, "mine: SecTrust system anchors=%u bytes=%llu\n",
                         result->certificate_count, (unsigned long long)result->packet_size);
        return 0;
    } catch (const Failure &error) { return error.status; }
      catch (const std::bad_alloc &) { return allocationError; }
      catch (const std::exception &) { return unavailableError; }
}

extern "C" int32_t mine_host_trust_evaluate(const mine_trust_request *rawRequest,
                                             mine_trust_result *result, void **output) {
    if (output) *output = nullptr;
    if (!rawRequest || !result || !output) return parameterError;
    *result = {};result->size=sizeof(*result);
    if(rawRequest->size!=MINE_TRUST_REQUEST_V1_SIZE&&rawRequest->size!=MINE_TRUST_REQUEST_V2_SIZE)return parameterError;
    mine_trust_request value{};
    std::memcpy(&value,rawRequest,rawRequest->size);
    const auto *request=&value;
    int32_t status = 0;
    try {
        require(!request->reserved &&
                !(request->flags & ~(MINE_TRUST_ANCHORS_ONLY | MINE_TRUST_VERIFY_DATE | MINE_TRUST_NETWORK_FETCH)) &&
                request->purpose <= MINE_TRUST_TLS_CLIENT && request->certificate_count &&
                request->certificate_count <= INT_MAX && request->certificates &&
                request->anchor_count <= INT_MAX && (!request->anchor_count || request->anchors) &&
                request->ocsp_response_count<=INT_MAX&&(!request->ocsp_response_count||request->ocsp_responses)&&
                request->sct_count<=INT_MAX&&(!request->sct_count||request->scts)&&!(request->revocation_flags&~31u), parameterError);
        require(!(request->action_flags&~0x24u),unsupportedError);
        require((request->revocation_flags&3u)!=2u,unsupportedError); // CRL-only policy has no OCSP fallback.
        ERR_clear_error();
        parseScts(*request);
        std::vector<Certificate> certificates, anchors;
        certificates.reserve(request->certificate_count);
        anchors.reserve(request->anchor_count);
        X509Stack untrusted;
        require(untrusted.value, allocationError);
        for (uint64_t i = 0; i < request->certificate_count; ++i) {
            certificates.push_back(parse(request->certificates[i]));
            if (i) require(sk_X509_push(untrusted.value, certificates.back().get()), allocationError);
        }
        Store custom(nullptr, X509_STORE_free);
        X509_STORE *store = nullptr;
        if (request->anchor_count || (request->flags & MINE_TRUST_ANCHORS_ONLY) || request->ocsp_response_count) {
            custom.reset(X509_STORE_new());
            require(bool(custom), allocationError);
            if (!(request->flags & MINE_TRUST_ANCHORS_ONLY))
                require(loadDefaultTrustPaths(custom.get()), unavailableError);
            for (uint64_t i = 0; i < request->anchor_count; ++i) {
                anchors.push_back(parse(request->anchors[i]));
                require(X509_STORE_add_cert(custom.get(), anchors.back().get()) == 1, decodeError);
            }
            store = custom.get();
        } else store = systemStore();
        require(store, unavailableError);
        if(request->ocsp_response_count) {
            // This is a per-evaluation store, never the shared cached store.
            // OCSP_basic_verify inherits its responder-certificate time/level.
            auto *parameters=X509_STORE_get0_param(store);
            X509_VERIFY_PARAM_set_auth_level(parameters,2);
            if(request->flags&MINE_TRUST_VERIFY_DATE)X509_VERIFY_PARAM_set_time(parameters,time_t(request->verify_time));
            if(request->anchor_count)X509_VERIFY_PARAM_set_flags(parameters,X509_V_FLAG_PARTIAL_CHAIN);
        }
        Context context=verify(*request,store,certificates.front().get(),untrusted.value);
        completeIssuers(*request,store,certificates,untrusted.value,context);
        const int verified=X509_STORE_CTX_get_error(context.get())==X509_V_OK;
        result->native_error = X509_STORE_CTX_get_error(context.get());
        result->error_depth = X509_STORE_CTX_get_error_depth(context.get());
        result->failures = failureFlags(result->native_error);
        require(verified == 1 ? !result->failures : result->failures != 0, unavailableError);
        STACK_OF(X509) *chain = X509_STORE_CTX_get0_chain(context.get());
        int count = chain ? sk_X509_num(chain) : 0;
        int untrustedCount = X509_STORE_CTX_get_num_untrusted(context.get());
        require(count > 0, unavailableError);
        if(request->ocsp_response_count||(request->revocation_flags&8))
            revocation(*request,store,chain,untrustedCount,*result);
        std::vector<uint8_t> packet;
        for (int i = 0; i < count; ++i) {
            X509 *certificate = sk_X509_value(chain, i);
            int length = i2d_X509(certificate, nullptr);
            require(length > 0, decodeError);
            uint32_t flags = 0;
            if (X509_NAME_cmp(X509_get_subject_name(certificate), X509_get_issuer_name(certificate)) == 0 &&
                X509_verify(certificate, X509_get0_pubkey(certificate)) == 1)
                flags |= MINE_TRUST_CERT_ROOT;
            if (i >= untrustedCount) flags |= MINE_TRUST_CERT_ANCHOR;
            append32(packet, uint32_t(length)); append32(packet, flags);
            auto offset = packet.size(); packet.resize(offset + size_t(length));
            auto *destination = packet.data() + offset;
            require(i2d_X509(certificate, &destination) == length, decodeError);
        }
        auto memory = std::unique_ptr<void, decltype(&guest_free)>(guest_malloc(packet.size()), guest_free);
        require(bool(memory), allocationError);
        std::memcpy(memory.get(), packet.data(), packet.size());
        result->certificate_count = count;
        result->packet_size = packet.size();
        *output = memory.release();
    } catch (const Failure &error) { status = error.status; }
      catch (const std::bad_alloc &) { status = allocationError; }
      catch (const std::exception &) { status = unavailableError; }
    if (std::getenv("MINE_TRACE_SEC_TRUST"))
        std::fprintf(stderr, "mine: SecTrust host certificates=%llu anchors=%llu hostname=%.255s status=%d failures=%u verify_error=%d depth=%d chain=%u\n",
            (unsigned long long)request->certificate_count, (unsigned long long)request->anchor_count,
            request->hostname ? request->hostname : "(none)", status, result->failures,
            result->native_error, result->error_depth, result->certificate_count);
    return status;
}
// Parse only inside the host crypto provider. The public ABI carries owned
// DER bytes, never an EVP_PKEY/X509 object or a native callback.
extern "C" int32_t mine_host_pkcs12_decode(const mine_pkcs12_request *request,
                                           mine_pkcs12_result *result, void **output) {
    if (output)
        *output = nullptr;
    if (!request || !result || !output)
        return parameterError;
    *result = {};
    result->size = sizeof(*result);
    struct SecretBytes {
        std::vector<uint8_t> bytes;
        ~SecretBytes() {
            if (!bytes.empty())
                OPENSSL_cleanse(bytes.data(), bytes.size());
        }
    } password, packet;
    static_assert(sizeof(mine_pkcs12_request) == 40 && sizeof(mine_pkcs12_result) == 32);
    try {
        require(request->size == sizeof(*request) && !request->flags && request->encoded &&
                    request->encoded_bytes && request->encoded_bytes <= LONG_MAX &&
                    request->password_bytes <= INT_MAX &&
                    (!request->password_bytes || request->password),
                parameterError);
        require(!request->password_bytes ||
                    !std::memchr(request->password, 0, request->password_bytes),
                parameterError);
        password.bytes.resize(request->password_bytes + 1);
        if (request->password_bytes)
            std::memcpy(password.bytes.data(), request->password, request->password_bytes);
        const char *pass = reinterpret_cast<const char *>(password.bytes.data());
        const auto *begin = static_cast<const unsigned char *>(request->encoded), *cursor = begin;
        std::unique_ptr<PKCS12, decltype(&PKCS12_free)> pfx(
            d2i_PKCS12(nullptr, &cursor, long(request->encoded_bytes)), PKCS12_free);
        require(pfx && cursor == begin + request->encoded_bytes, decodeError);
        if (PKCS12_mac_present(pfx.get()))
            require(PKCS12_verify_mac(pfx.get(), pass, int(request->password_bytes)) == 1 ||
                        (!request->password_bytes && PKCS12_verify_mac(pfx.get(), nullptr, 0) == 1),
                    int32_t(-25293));
        EVP_PKEY *rawKey = nullptr;
        X509 *rawLeaf = nullptr;
        STACK_OF(X509) *rawChain = nullptr;
        int parsed = PKCS12_parse(pfx.get(), pass, &rawKey, &rawLeaf, &rawChain);
        std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key(rawKey, EVP_PKEY_free);
        Certificate leaf(rawLeaf, X509_free);
        struct OwnedChain {
            STACK_OF(X509) * value;
            ~OwnedChain() {
                sk_X509_pop_free(value, X509_free);
            }
        } chain{rawChain};
        require(parsed == 1 && key && leaf, decodeError);
        int type = EVP_PKEY_base_id(key.get());
        require(type == EVP_PKEY_RSA || type == EVP_PKEY_EC, unsupportedError);
        require(X509_check_private_key(leaf.get(), key.get()) == 1, decodeError);
        std::unique_ptr<PKCS8_PRIV_KEY_INFO, decltype(&PKCS8_PRIV_KEY_INFO_free)> privateInfo(
            EVP_PKEY2PKCS8(key.get()), PKCS8_PRIV_KEY_INFO_free);
        require(bool(privateInfo), allocationError);
        int keyLength = i2d_PKCS8_PRIV_KEY_INFO(privateInfo.get(), nullptr);
        require(keyLength > 0, decodeError);
        std::vector<X509 *> certificates{leaf.get()};
        for (int n = 0; chain.value && n < sk_X509_num(chain.value); n++) {
            X509 *certificate = sk_X509_value(chain.value, n);
            if (std::none_of(certificates.begin(), certificates.end(),
                             [&](X509 *item) { return X509_cmp(item, certificate) == 0; }))
                certificates.push_back(certificate);
        }
        std::vector<int> lengths;
        size_t total = keyLength;
        for (X509 *certificate : certificates) {
            int length = i2d_X509(certificate, nullptr);
            require(length > 0, decodeError);
            require(size_t(length) <= SIZE_MAX - total - 8, allocationError);
            total += 8 + size_t(length);
            lengths.push_back(length);
        }
        // Size the allocation before writing private DER; vector growth must
        // never leave an unwiped private-key copy in a freed backing buffer.
        packet.bytes.resize(total);
        auto *write = packet.bytes.data();
        require(i2d_PKCS8_PRIV_KEY_INFO(privateInfo.get(), &write) == keyLength, decodeError);
        for (size_t n = 0; n < certificates.size(); n++) {
            const uint32_t length = uint32_t(lengths[n]);
            for (unsigned shift = 0; shift < 32; shift += 8)
                *write++ = uint8_t(length >> shift);
            *write++ = n ? 0 : 1;
            *write++ = 0;
            *write++ = 0;
            *write++ = 0;
            require(i2d_X509(certificates[n], &write) == int(length), decodeError);
        }
        auto memory = std::unique_ptr<void, decltype(&guest_free)>(
            guest_malloc(packet.bytes.size()), guest_free);
        require(bool(memory), allocationError);
        std::memcpy(memory.get(), packet.bytes.data(), packet.bytes.size());
        result->key_type = type == EVP_PKEY_RSA ? 1 : 2;
        result->key_bytes = keyLength;
        result->certificate_count = certificates.size();
        result->packet_size = packet.bytes.size();
        *output = memory.release();
        return 0;
    } catch (const Failure &error) {
        return error.status;
    } catch (const std::bad_alloc &) {
        return allocationError;
    } catch (const std::exception &) {
        return unavailableError;
    }
}
namespace {
// Apple publishes the SHA-256 fingerprint of Apple Root CA in its Trust Store
// list: https://support.apple.com/en-us/126047
constexpr uint8_t appleRootSHA256[32] = {
    0xb0, 0xb1, 0x73, 0x0e, 0xcb, 0xc7, 0xff, 0x45, 0x05, 0x14, 0x2c, 0x49, 0xf1, 0x29, 0x5e, 0x6e,
    0xda, 0x6b, 0xca, 0xed, 0x7e, 0x2c, 0x68, 0xc5, 0xbe, 0x91, 0xb5, 0xa1, 0x10, 0x01, 0xf0, 0x24,
};
// Developer ID Application and issuer markers from Apple TN3127.
constexpr const char *developerApplicationOid = "1.2.840.113635.100.6.1.13";
constexpr const char *developerIssuerOid = "1.2.840.113635.100.6.2.6";
constexpr const char *appleCertificatePolicyOid = "1.2.840.113635.100.5.1";
constexpr const char *appleHashAgilityV2Oid = "1.2.840.113635.100.9.2";

bool sha256Fingerprint(X509 *certificate, uint8_t (&output)[32]) {
    unsigned int length = 0;
    return certificate && X509_digest(certificate, EVP_sha256(), output, &length) == 1 && length == sizeof(output);
}

bool isPinnedAppleRoot(X509 *certificate) {
    uint8_t digest[32];
    return sha256Fingerprint(certificate, digest) && !std::memcmp(digest, appleRootSHA256, sizeof(digest));
}

const X509_EXTENSION *developerMarker(X509 *certificate, const char *oid) {
    if (!certificate) return nullptr;
    std::unique_ptr<ASN1_OBJECT, decltype(&ASN1_OBJECT_free)> object(OBJ_txt2obj(oid, 1), ASN1_OBJECT_free);
    if (!object) return nullptr;
    const int position = X509_get_ext_by_OBJ(certificate, object.get(), -1);
    if (position < 0 || X509_get_ext_by_OBJ(certificate, object.get(), position) >= 0) return nullptr;
    auto *extension = X509_get_ext(certificate, position);
    auto *data = X509_EXTENSION_get_data(extension);
    static const unsigned char nullMarker[] = {0x05, 0x00};
    if (!data || ASN1_STRING_length(data) != sizeof(nullMarker) ||
        std::memcmp(ASN1_STRING_get0_data(data), nullMarker, sizeof(nullMarker))) return nullptr;
    return extension;
}

int verifyDeveloperCriticalMarker(int verified, X509_STORE_CTX *context) {
    if (verified || X509_STORE_CTX_get_error(context) != X509_V_ERR_UNHANDLED_CRITICAL_EXTENSION)
        return verified;
    const int depth = X509_STORE_CTX_get_error_depth(context);
    auto *certificate = X509_STORE_CTX_get_current_cert(context);
    if (depth < 0 || depth > 1) return 0;
    auto *understood = developerMarker(certificate, depth ? developerIssuerOid : developerApplicationOid);
    if (!understood || !X509_EXTENSION_get_critical(understood)) return 0;
    for (int i = 0; i < X509_get_ext_count(certificate); ++i) {
        auto *extension = X509_get_ext(certificate, i);
        if (X509_EXTENSION_get_critical(extension) && !X509_supported_extension(extension) &&
            extension != understood) return 0;
    }
    X509_STORE_CTX_set_error(context, X509_V_OK);
    return 1;
}

bool permitsSigning(X509 *certificate, bool isIssuer) {
    int critical = -1;
    std::unique_ptr<EXTENDED_KEY_USAGE, decltype(&EXTENDED_KEY_USAGE_free)> purposes(
        static_cast<EXTENDED_KEY_USAGE *>(X509_get_ext_d2i(certificate, NID_ext_key_usage, &critical, nullptr)),
        EXTENDED_KEY_USAGE_free);
    if (!purposes) return isIssuer && critical == -1;
    for (int i = 0; i < sk_ASN1_OBJECT_num(purposes.get()); ++i) {
        const int purpose = OBJ_obj2nid(sk_ASN1_OBJECT_value(purposes.get(), i));
        if (purpose == NID_code_sign || (isIssuer && purpose == NID_anyExtendedKeyUsage)) return true;
    }
    return false;
}

bool developerApplicationPurpose(X509 *signer, X509 *issuer) {
    auto *marker = developerMarker(signer, developerApplicationOid);
    if (!marker || !X509_EXTENSION_get_critical(marker) || !developerMarker(issuer, developerIssuerOid) ||
        !permitsSigning(signer, false) || !permitsSigning(issuer, true)) return false;
    std::unique_ptr<BASIC_CONSTRAINTS, decltype(&BASIC_CONSTRAINTS_free)> constraints(
        static_cast<BASIC_CONSTRAINTS *>(X509_get_ext_d2i(signer, NID_basic_constraints, nullptr, nullptr)),
        BASIC_CONSTRAINTS_free);
    std::unique_ptr<ASN1_BIT_STRING, decltype(&ASN1_BIT_STRING_free)> keyUsage(
        static_cast<ASN1_BIT_STRING *>(X509_get_ext_d2i(signer, NID_key_usage, nullptr, nullptr)),
        ASN1_BIT_STRING_free);
    if (!constraints || constraints->ca || !keyUsage || ASN1_BIT_STRING_get_bit(keyUsage.get(), 0) != 1)
        return false;

    std::unique_ptr<CERTIFICATEPOLICIES, decltype(&CERTIFICATEPOLICIES_free)> policies(
        static_cast<CERTIFICATEPOLICIES *>(X509_get_ext_d2i(signer, NID_certificate_policies, nullptr, nullptr)),
        CERTIFICATEPOLICIES_free);
    std::unique_ptr<ASN1_OBJECT, decltype(&ASN1_OBJECT_free)> expected(
        OBJ_txt2obj(appleCertificatePolicyOid, 1), ASN1_OBJECT_free);
    if (!policies || !expected) return false;
    for (int i = 0; i < sk_POLICYINFO_num(policies.get()); ++i)
        if (OBJ_cmp(sk_POLICYINFO_value(policies.get(), i)->policyid, expected.get()) == 0) return true;
    return false;
}

bool copyTeamIdentifier(X509 *signer, char (&output)[11]) {
    auto *name = X509_get_subject_name(signer);
    if (!name) return false;
    const int position = X509_NAME_get_index_by_NID(name, NID_organizationalUnitName, -1);
    if (position < 0 || X509_NAME_get_index_by_NID(name, NID_organizationalUnitName, position) >= 0)
        return false;
    auto *value = X509_NAME_ENTRY_get_data(X509_NAME_get_entry(name, position));
    if (!value || (ASN1_STRING_type(value) != V_ASN1_UTF8STRING &&
                   ASN1_STRING_type(value) != V_ASN1_PRINTABLESTRING) || ASN1_STRING_length(value) != 10)
        return false;
    const auto *bytes = ASN1_STRING_get0_data(value);
    for (size_t i = 0; i < 10; ++i) {
        const unsigned char ch = bytes[i];
        if (!((ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9'))) return false;
    }
    std::memcpy(output, bytes, 10);
    output[10] = 0;
    return true;
}

bool isCodeDirectory(const void *directory, size_t length) {
    if (!directory || length < 44 || length > MINE_CODESIGN_MAX_DIRECTORY_SIZE) return false;
    const auto *bytes = static_cast<const uint8_t *>(directory);
    constexpr uint8_t magic[] = {0xfa, 0xde, 0x0c, 0x02};
    const uint32_t declaredLength = uint32_t(bytes[4]) << 24 | uint32_t(bytes[5]) << 16 |
                                    uint32_t(bytes[6]) << 8 | bytes[7];
    return !std::memcmp(bytes, magic, sizeof(magic)) && declaredLength == length;
}

int codeDirectoryDigestLength(int algorithm) {
    switch (algorithm) {
    case NID_sha1: return 20;
    case NID_sha256: return 32;
    case NID_sha384: return 48;
    case NID_sha512: return 64;
    default: return 0;
    }
}

bool copyAuthenticatedAlternateSHA256(CMS_SignerInfo *signer, uint8_t (&output)[32]) {
    std::unique_ptr<ASN1_OBJECT, decltype(&ASN1_OBJECT_free)> oid(
        OBJ_txt2obj(appleHashAgilityV2Oid, 1), ASN1_OBJECT_free);
    require(bool(oid), MINE_CODESIGN_UNAVAILABLE);
    const int index = CMS_signed_get_attr_by_OBJ(signer, oid.get(), -1);
    if (index < 0) return true;
    if (CMS_signed_get_attr_by_OBJ(signer, oid.get(), index) >= 0) return false;

    auto *attribute = CMS_signed_get_attr(signer, index);
    const int count = attribute ? X509_ATTRIBUTE_count(attribute) : 0;
    if (count <= 0 || count > 8) return false;
    bool foundSHA256 = false;
    for (int i = 0; i < count; ++i) {
        const auto *tuple = X509_ATTRIBUTE_get0_type(attribute, i);
        if (!tuple || ASN1_TYPE_get(tuple) != V_ASN1_SEQUENCE || !tuple->value.sequence)
            return false;
        const int encodedLength = ASN1_STRING_length(tuple->value.sequence);
        const auto *encoded = ASN1_STRING_get0_data(tuple->value.sequence);
        if (!encoded || encodedLength <= 0 || encodedLength > 128) return false;

        // Each value is a DER sequence of the digest algorithm OID and its
        // octet string. Decode just that tuple and require full consumption.
        auto freeSequence = [](ASN1_SEQUENCE_ANY *values) { sk_ASN1_TYPE_pop_free(values, ASN1_TYPE_free); };
        const auto *cursor = encoded;
        std::unique_ptr<ASN1_SEQUENCE_ANY, decltype(freeSequence)> parsed(
            d2i_ASN1_SEQUENCE_ANY(nullptr, &cursor, encodedLength), freeSequence);
        if (!parsed || cursor != encoded + encodedLength || sk_ASN1_TYPE_num(parsed.get()) != 2)
            return false;
        const auto *algorithm = sk_ASN1_TYPE_value(parsed.get(), 0);
        const auto *digest = sk_ASN1_TYPE_value(parsed.get(), 1);
        if (!algorithm || ASN1_TYPE_get(algorithm) != V_ASN1_OBJECT || !algorithm->value.object ||
            !digest || ASN1_TYPE_get(digest) != V_ASN1_OCTET_STRING || !digest->value.octet_string)
            return false;
        const int algorithmID = OBJ_obj2nid(algorithm->value.object);
        const int expected = codeDirectoryDigestLength(algorithmID);
        const auto *bytes = ASN1_STRING_get0_data(digest->value.octet_string);
        if (!expected || !bytes || ASN1_STRING_length(digest->value.octet_string) != expected)
            return false;
        if (algorithmID == NID_sha256) {
            if (foundSHA256) return false;
            std::memcpy(output, bytes, sizeof(output));
            foundSHA256 = true;
        }
    }
    return true;
}
} // namespace

extern "C" int32_t mine_host_codesign_verify_detached_cms(const void *encoded, size_t encodedLength,
    const void *directory, size_t directoryLength, mine_codesign_cms_facts *facts) {
    static_assert(sizeof(mine_codesign_cms_facts) == 112 &&
                  offsetof(mine_codesign_cms_facts, alternate_sha256) == 80);
    if (!facts) return MINE_CODESIGN_INVALID_CMS;
    *facts = {};
    if (!encoded || !encodedLength || encodedLength > MINE_CODESIGN_MAX_CMS_SIZE ||
        !isCodeDirectory(directory, directoryLength)) return MINE_CODESIGN_INVALID_CMS;

    struct CryptoErrors {
        bool marked = ERR_set_mark() == 1;
        ~CryptoErrors() { if (marked) ERR_pop_to_mark(); else ERR_clear_error(); }
    } errors;
    try {
        const auto *begin = static_cast<const unsigned char *>(encoded), *cursor = begin;
        std::unique_ptr<CMS_ContentInfo, decltype(&CMS_ContentInfo_free)> cms(
            d2i_CMS_ContentInfo(nullptr, &cursor, long(encodedLength)), CMS_ContentInfo_free);
        require(cms && cursor == begin + encodedLength && CMS_is_detached(cms.get()) == 1 &&
                    OBJ_obj2nid(CMS_get0_type(cms.get())) == NID_pkcs7_signed &&
                    OBJ_obj2nid(CMS_get0_eContentType(cms.get())) == NID_pkcs7_data,
                MINE_CODESIGN_INVALID_CMS);
        auto *signingInfos = CMS_get0_SignerInfos(cms.get());
        require(signingInfos && sk_CMS_SignerInfo_num(signingInfos) == 1, MINE_CODESIGN_UNSUPPORTED_SIGNER);
        auto *signingInfo = sk_CMS_SignerInfo_value(signingInfos, 0);
        X509_ALGOR *digestAlgorithm = nullptr;
        CMS_SignerInfo_get0_algs(signingInfo, nullptr, nullptr, &digestAlgorithm, nullptr);
        const ASN1_OBJECT *digestOid = nullptr;
        if (digestAlgorithm) X509_ALGOR_get0(&digestOid, nullptr, nullptr, digestAlgorithm);
        const int digest = digestOid ? OBJ_obj2nid(digestOid) : NID_undef;
        require(digest == NID_sha256 || digest == NID_sha384 || digest == NID_sha512,
                MINE_CODESIGN_UNSUPPORTED_SIGNER);
        require(CMS_signed_get_attr_count(signingInfo) >= 2, MINE_CODESIGN_INVALID_CMS);

        auto freeCertificates = [](STACK_OF(X509) *values) { sk_X509_pop_free(values, X509_free); };
        std::unique_ptr<STACK_OF(X509), decltype(freeCertificates)> certificates(
            CMS_get1_certs(cms.get()), freeCertificates);
        require(certificates && sk_X509_num(certificates.get()) >= 3 &&
                    sk_X509_num(certificates.get()) <= 32, MINE_CODESIGN_UNTRUSTED_PATH);

        std::unique_ptr<BIO, decltype(&BIO_free)> content(
            BIO_new_mem_buf(directory, int(directoryLength)), BIO_free);
        require(bool(content), MINE_CODESIGN_UNAVAILABLE);
        // CMS still verifies the detached bytes and signed attributes. The
        // dedicated store below validates the certificate path and purpose.
        require(CMS_verify(cms.get(), nullptr, nullptr, content.get(), nullptr,
                           CMS_BINARY | CMS_NO_SIGNER_CERT_VERIFY) == 1, MINE_CODESIGN_INVALID_CMS);
        X509 *signer = nullptr;
        CMS_SignerInfo_get0_algs(signingInfo, nullptr, &signer, nullptr, nullptr);
        require(signer, MINE_CODESIGN_INVALID_CMS);

        Store anchors(X509_STORE_new(), X509_STORE_free);
        require(bool(anchors), MINE_CODESIGN_UNAVAILABLE);
        bool installedAnchor = false;
        for (int i = 0; i < sk_X509_num(certificates.get()); ++i) {
            X509 *candidate = sk_X509_value(certificates.get(), i);
            if (!isPinnedAppleRoot(candidate)) continue;
            require(X509_STORE_add_cert(anchors.get(), candidate) == 1, MINE_CODESIGN_UNAVAILABLE);
            installedAnchor = true;
            break;
        }
        require(installedAnchor, MINE_CODESIGN_UNTRUSTED_PATH);

        Context path(X509_STORE_CTX_new(), X509_STORE_CTX_free);
        require(path && X509_STORE_CTX_init(path.get(), anchors.get(), signer, certificates.get()) == 1 &&
                    X509_STORE_CTX_set_purpose(path.get(), X509_PURPOSE_ANY) == 1, MINE_CODESIGN_UNAVAILABLE);
        auto *parameters = X509_STORE_CTX_get0_param(path.get());
        X509_VERIFY_PARAM_set_auth_level(parameters, 2);
        X509_VERIFY_PARAM_set_depth(parameters, 2);
        require(X509_VERIFY_PARAM_set_flags(parameters, X509_V_FLAG_X509_STRICT) == 1, MINE_CODESIGN_UNAVAILABLE);
        X509_STORE_CTX_set_verify_cb(path.get(), verifyDeveloperCriticalMarker);
        require(X509_verify_cert(path.get()) == 1 && X509_STORE_CTX_get_error(path.get()) == X509_V_OK,
                MINE_CODESIGN_UNTRUSTED_PATH);
        auto *verified = X509_STORE_CTX_get0_chain(path.get());
        require(verified && sk_X509_num(verified) == 3 &&
                    X509_cmp(sk_X509_value(verified, 0), signer) == 0 &&
                    isPinnedAppleRoot(sk_X509_value(verified, 2)), MINE_CODESIGN_UNTRUSTED_PATH);

        mine_codesign_cms_facts result{};
        require(developerApplicationPurpose(signer, sk_X509_value(verified, 1)) &&
                    copyTeamIdentifier(signer, result.team_identifier), MINE_CODESIGN_UNSUPPORTED_SIGNER);
        require(sha256Fingerprint(signer, result.leaf_sha256) &&
                    sha256Fingerprint(sk_X509_value(verified, 2), result.anchor_sha256), MINE_CODESIGN_UNAVAILABLE);
        require(copyAuthenticatedAlternateSHA256(signingInfo, result.alternate_sha256), MINE_CODESIGN_INVALID_CMS);
        result.signer_kind = MINE_CODESIGN_DEVELOPER_ID_APPLICATION;
        *facts = result;
        return MINE_CODESIGN_OK;
    } catch (const Failure &failure) {
        return failure.status;
    } catch (...) {
        return MINE_CODESIGN_UNAVAILABLE;
    }
}

uintptr_t trust_symbol(const std::string &name) {
    if (name == "_mine_host_codesign_verify_detached_cms")
        return reinterpret_cast<uintptr_t>(&mine_host_codesign_verify_detached_cms);
    if (name == "_mine_host_trust_evaluate")
        return reinterpret_cast<uintptr_t>(&mine_host_trust_evaluate);
    if (name == "_mine_host_trust_copy_anchors")
        return reinterpret_cast<uintptr_t>(&mine_host_trust_copy_anchors);
    if (name == "_mine_host_pkcs12_decode")
        return reinterpret_cast<uintptr_t>(&mine_host_pkcs12_decode);
    return 0;
}
} // namespace mine
