/* SPDX-License-Identifier: MIT */
#include <Security/cssmapi.h>
#include <Security/cssmerr.h>
#include <Security/oidscert.h>
#include <Security/x509defs.h>
#include "MineCSSMProvider.h"
#include <mbedtls/x509_crt.h>
#include <mbedtls/asn1.h>
#include <mbedtls/md.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <limits.h>

typedef struct Cache {
    CSSM_HANDLE handle;
    mbedtls_x509_crt certificate;
    struct Cache *next;
} Cache;
typedef struct Query {
    CSSM_HANDLE handle, cache;
    struct Query *next;
} Query;
typedef struct Field {
    CSSM_DATA value;
    unsigned kind;
    struct Field *next;
} Field;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static Cache *caches;
static Query *queries;
static Field *fields;
static uintptr_t next_handle = 0x1000;

static int valid_provider(CSSM_CL_HANDLE handle) {
    return handle == MINE_SECURITY_X509_CL_HANDLE;
}
static int oid_equal(const CSSM_OID *a, const CSSM_OID *b) {
    return a && b && a->Length == b->Length && a->Data && b->Data &&
           memcmp(a->Data, b->Data, a->Length) == 0;
}
static unsigned field_kind(const CSSM_OID *oid) {
    if (oid_equal(oid, &CSSMOID_X509V1SerialNumber)) return 1;
    if (oid_equal(oid, &CSSMOID_X509V1SignatureAlgorithm)) return 2;
    if (oid_equal(oid, &CSSMOID_X509V1IssuerNameStd)) return 3;
    if (oid_equal(oid, &CSSMOID_X509V1SubjectNameStd)) return 4;
    return 0;
}
static CSSM_HANDLE allocate_handle(void) {
    if (next_handle >= INTPTR_MAX) return CSSM_INVALID_HANDLE;
    return (CSSM_HANDLE)next_handle++;
}
static void free_field(Field *field) {
    free(field->value.Data);
    free(field);
}

static CSSM_RETURN parse_certificate(mbedtls_x509_crt *certificate, const CSSM_DATA *der) {
    if (!der || !der->Data) return CSSMERR_CL_INVALID_CERT_POINTER;
    if (!der->Length) return CSSMERR_CL_INVALID_DATA;
    int status = mbedtls_x509_crt_parse_der(certificate, der->Data, der->Length);
    if (status == MBEDTLS_ERR_X509_ALLOC_FAILED) return CSSMERR_CL_MEMORY_ERROR;
    if (status || certificate->raw.len != der->Length) return CSSMERR_CL_UNKNOWN_FORMAT;
    return CSSM_OK;
}

CSSM_RETURN CSSM_CL_CertVerify(CSSM_CL_HANDLE provider, CSSM_CC_HANDLE context,
                              const CSSM_DATA *der, const CSSM_DATA *signer,
                              const CSSM_FIELD *scope, uint32_t scopeSize) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    if (scope || scopeSize) return CSSMERR_CL_SCOPE_NOT_SUPPORTED;
    if (context || !signer) return CSSMERR_CL_INVALID_CONTEXT_HANDLE;

    mbedtls_x509_crt certificate, issuer;
    mbedtls_x509_crt_init(&certificate);
    mbedtls_x509_crt_init(&issuer);
    CSSM_RETURN result = parse_certificate(&certificate, der);
    if (!result) result = parse_certificate(&issuer, signer);
    if (!result) {
        mbedtls_md_type_t algorithm = certificate.MBEDTLS_PRIVATE(sig_md);
        const mbedtls_md_info_t *digest = mbedtls_md_info_from_type(algorithm);
        unsigned char hash[MBEDTLS_MD_MAX_SIZE];
        if (!digest || mbedtls_md(digest, certificate.tbs.p, certificate.tbs.len, hash)) {
            result = CSSMERR_CSP_INVALID_ALGORITHM;
        } else {
            const mbedtls_x509_buf *signature = &certificate.MBEDTLS_PRIVATE(sig);
            // This API verifies the certificate signature using the signer's key.
            int error = mbedtls_pk_verify_ext(certificate.MBEDTLS_PRIVATE(sig_pk),
                certificate.MBEDTLS_PRIVATE(sig_opts), &issuer.pk, algorithm, hash,
                mbedtls_md_get_size(digest), signature->p, signature->len);
            if (error) result = CSSMERR_CSP_VERIFY_FAILED;
        }
    }
    mbedtls_x509_crt_free(&issuer);
    mbedtls_x509_crt_free(&certificate);
    return result;
}

/* Return the complete DER parameters after the signature AlgorithmIdentifier
 * OID. Mbed TLS has already checked both algorithm identifiers for equality.
 * Parameters are ASN.1 ANY: their tag and length belong in the returned data.
 */
static int signature_parameters(const mbedtls_x509_crt *crt,
                                const unsigned char **data, size_t *length) {
    unsigned char *p = crt->raw.p;
    const unsigned char *end = p + crt->raw.len;
    size_t outer, tbs, algorithm, oid;
    if (mbedtls_asn1_get_tag(&p, end, &outer, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE)) return -1;
    const unsigned char *outer_end = p + outer;
    if (outer_end != end || mbedtls_asn1_get_tag(&p, outer_end, &tbs, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE)) return -1;
    p += tbs;
    if (mbedtls_asn1_get_tag(&p, outer_end, &algorithm, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE)) return -1;
    const unsigned char *algorithm_end = p + algorithm;
    if (mbedtls_asn1_get_tag(&p, algorithm_end, &oid, MBEDTLS_ASN1_OID)) return -1;
    p += oid;
    *data = p;
    *length = (size_t)(algorithm_end - p);
    return 0;
}

CSSM_RETURN CSSM_CL_CertCache(CSSM_CL_HANDLE provider, const CSSM_DATA *der,
                            CSSM_HANDLE *result) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    if (!result) return CSSMERR_CL_INVALID_OUTPUT_POINTER;
    *result = CSSM_INVALID_HANDLE;
    Cache *cache = calloc(1, sizeof(*cache));
    if (!cache) return CSSMERR_CL_MEMORY_ERROR;
    mbedtls_x509_crt_init(&cache->certificate);
    CSSM_RETURN status = parse_certificate(&cache->certificate, der);
    if (status) {
        mbedtls_x509_crt_free(&cache->certificate);
        free(cache);
        return status;
    }
    pthread_mutex_lock(&mutex);
    cache->handle = allocate_handle();
    if (!cache->handle) {
        pthread_mutex_unlock(&mutex);
        mbedtls_x509_crt_free(&cache->certificate);
        free(cache);
        return CSSMERR_CL_MEMORY_ERROR;
    }
    cache->next = caches;
    caches = cache;
    *result = cache->handle;
    pthread_mutex_unlock(&mutex);
    return CSSM_OK;
}

CSSM_RETURN CSSM_CL_CertAbortCache(CSSM_CL_HANDLE provider, CSSM_HANDLE handle) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    pthread_mutex_lock(&mutex);
    Cache **cursor = &caches;
    while (*cursor && (*cursor)->handle != handle) cursor = &(*cursor)->next;
    if (!*cursor) {
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_INVALID_CACHE_HANDLE;
    }
    Cache *cache = *cursor;
    *cursor = cache->next;
    Query **query = &queries;
    while (*query) {
        if ((*query)->cache != handle) { query = &(*query)->next; continue; }
        Query *removed = *query;
        *query = removed->next;
        free(removed);
    }
    pthread_mutex_unlock(&mutex);
    mbedtls_x509_crt_free(&cache->certificate);
    free(cache);
    return CSSM_OK;
}

CSSM_RETURN CSSM_CL_CertGetFirstCachedFieldValue(CSSM_CL_HANDLE provider,
    CSSM_HANDLE handle, const CSSM_OID *oid, CSSM_HANDLE *result,
    uint32_t *matches, CSSM_DATA **value) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    if (!result || !matches || !value) return CSSMERR_CL_INVALID_OUTPUT_POINTER;
    *result = CSSM_INVALID_HANDLE;
    *matches = 0;
    *value = NULL;
    if (!oid || !oid->Data || !oid->Length) return CSSMERR_CL_INVALID_FIELD_POINTER;
    pthread_mutex_lock(&mutex);
    Cache *cache = caches;
    while (cache && cache->handle != handle) cache = cache->next;
    if (!cache) {
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_INVALID_CACHE_HANDLE;
    }
    unsigned kind = field_kind(oid);
    if (!kind) {
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_NO_FIELD_VALUES;
    }
    Field *field = calloc(1, sizeof(*field));
    Query *query = calloc(1, sizeof(*query));
    if (!field || !query) {
        free(field); free(query);
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_MEMORY_ERROR;
    }
    field->kind = kind;
    if (kind != 2) {
        const mbedtls_x509_buf *bytes = kind == 1 ? &cache->certificate.serial :
            kind == 3 ? &cache->certificate.issuer_raw : &cache->certificate.subject_raw;
        field->value.Length = bytes->len;
        field->value.Data = malloc(field->value.Length);
        if (field->value.Data) memcpy(field->value.Data, bytes->p, field->value.Length);
    } else {
        const unsigned char *parameters;
        size_t parameters_length;
        if (signature_parameters(&cache->certificate, &parameters, &parameters_length)) {
            free(field); free(query);
            pthread_mutex_unlock(&mutex);
            return CSSMERR_CL_UNKNOWN_FORMAT;
        }
        size_t oid_length = cache->certificate.sig_oid.len;
        size_t bytes = sizeof(CSSM_X509_ALGORITHM_IDENTIFIER) + oid_length + parameters_length;
        CSSM_X509_ALGORITHM_IDENTIFIER *algorithm = calloc(1, bytes);
        field->value.Length = sizeof(*algorithm);
        field->value.Data = (uint8_t *)algorithm;
        if (algorithm) {
            algorithm->algorithm = (CSSM_DATA){oid_length, (uint8_t *)(algorithm + 1)};
            memcpy(algorithm->algorithm.Data, cache->certificate.sig_oid.p, oid_length);
            algorithm->parameters.Length = parameters_length;
            if (parameters_length) {
                algorithm->parameters.Data = algorithm->algorithm.Data + oid_length;
                memcpy(algorithm->parameters.Data, parameters, parameters_length);
            }
        }
    }
    query->handle = allocate_handle();
    if (!field->value.Data || !query->handle) {
        free_field(field); free(query);
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_MEMORY_ERROR;
    }
    query->cache = handle;
    query->next = queries;
    queries = query;
    field->next = fields;
    fields = field;
    *result = query->handle;
    *matches = 1;
    *value = &field->value;
    pthread_mutex_unlock(&mutex);
    return CSSM_OK;
}

CSSM_RETURN CSSM_CL_CertAbortQuery(CSSM_CL_HANDLE provider, CSSM_HANDLE handle) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    pthread_mutex_lock(&mutex);
    Query **cursor = &queries;
    while (*cursor && (*cursor)->handle != handle) cursor = &(*cursor)->next;
    if (!*cursor) {
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_INVALID_RESULTS_HANDLE;
    }
    Query *query = *cursor;
    *cursor = query->next;
    pthread_mutex_unlock(&mutex);
    free(query);
    return CSSM_OK;
}

CSSM_RETURN CSSM_CL_FreeFieldValue(CSSM_CL_HANDLE provider, const CSSM_OID *oid,
                                 CSSM_DATA *value) {
    if (!valid_provider(provider)) return CSSMERR_CSSM_INVALID_ADDIN_HANDLE;
    if (!oid || !oid->Data || !oid->Length) return CSSMERR_CL_INVALID_FIELD_POINTER;
    if (!value) return CSSMERR_CL_INVALID_INPUT_POINTER;
    pthread_mutex_lock(&mutex);
    Field **cursor = &fields;
    while (*cursor && &(*cursor)->value != value) cursor = &(*cursor)->next;
    if (!*cursor || (*cursor)->kind != field_kind(oid)) {
        pthread_mutex_unlock(&mutex);
        return CSSMERR_CL_INVALID_FIELD_POINTER;
    }
    Field *field = *cursor;
    *cursor = field->next;
    pthread_mutex_unlock(&mutex);
    free_field(field);
    return CSSM_OK;
}
