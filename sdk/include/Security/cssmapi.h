/* SPDX-License-Identifier: MIT -- independent public C calling convention declarations. */
#pragma once
#include <Security/cssmtype.h>
#ifdef __cplusplus
extern "C" {
#endif
CSSM_RETURN CSSM_CL_CertCache(CSSM_CL_HANDLE,const CSSM_DATA *,CSSM_HANDLE *);
CSSM_RETURN CSSM_CL_CertAbortCache(CSSM_CL_HANDLE,CSSM_HANDLE);
CSSM_RETURN CSSM_CL_CertGetFirstCachedFieldValue(CSSM_CL_HANDLE,CSSM_HANDLE,const CSSM_OID *,CSSM_HANDLE *,uint32_t *,CSSM_DATA **);
CSSM_RETURN CSSM_CL_CertAbortQuery(CSSM_CL_HANDLE,CSSM_HANDLE);
CSSM_RETURN CSSM_CL_FreeFieldValue(CSSM_CL_HANDLE,const CSSM_OID *,CSSM_DATA *);
CSSM_RETURN CSSM_CL_CertVerify(CSSM_CL_HANDLE, CSSM_CC_HANDLE, const CSSM_DATA *, const CSSM_DATA *,
                              const CSSM_FIELD *, uint32_t);
CSSM_RETURN CSSM_CSP_CreateAsymmetricContext(CSSM_CSP_HANDLE, uint32_t, const CSSM_ACCESS_CREDENTIALS *,
                                            const CSSM_KEY *, uint32_t, CSSM_CC_HANDLE *);
CSSM_RETURN CSSM_UpdateContextAttributes(CSSM_CC_HANDLE, uint32_t, const CSSM_CONTEXT_ATTRIBUTE *);
CSSM_RETURN CSSM_DeleteContext(CSSM_CC_HANDLE);
CSSM_RETURN CSSM_EncryptData(CSSM_CC_HANDLE, const CSSM_DATA *, uint32_t, CSSM_DATA *, uint32_t,
                            CSSM_SIZE *, CSSM_DATA *);
CSSM_RETURN CSSM_DecryptData(CSSM_CC_HANDLE, const CSSM_DATA *, uint32_t, CSSM_DATA *, uint32_t,
                            CSSM_SIZE *, CSSM_DATA *);
#ifdef __cplusplus
}
#endif
