/* SPDX-License-Identifier: MIT -- independently authored GSS ABI subset. */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef uint32_t OM_uint32;
typedef struct gss_name_t_desc_struct *gss_name_t;
typedef struct gss_ctx_id_t_desc_struct *gss_ctx_id_t;
typedef struct gss_cred_id_t_desc_struct *gss_cred_id_t;
typedef int gss_cred_usage_t;
#pragma pack(push, 2)
typedef struct gss_OID_desc_struct {
    OM_uint32 length;
    void *elements;
} gss_OID_desc, *gss_OID;
typedef struct gss_OID_set_desc_struct {
    size_t count;
    gss_OID elements;
} gss_OID_set_desc, *gss_OID_set;
typedef struct gss_buffer_desc_struct {
    size_t length;
    void *value;
} gss_buffer_desc, *gss_buffer_t;
typedef struct gss_channel_bindings_struct {
    OM_uint32 initiator_addrtype;
    gss_buffer_desc initiator_address;
    OM_uint32 acceptor_addrtype;
    gss_buffer_desc acceptor_address;
    gss_buffer_desc application_data;
} *gss_channel_bindings_t;
#pragma pack(pop)
#define GSS_C_NO_NAME ((gss_name_t)0)
#define GSS_C_NO_CONTEXT ((gss_ctx_id_t)0)
#define GSS_C_NO_CREDENTIAL ((gss_cred_id_t)0)
#define GSS_C_NO_OID ((gss_OID)0)
#define GSS_C_NO_OID_SET ((gss_OID_set)0)
#define GSS_C_NO_BUFFER ((gss_buffer_t)0)
#define GSS_C_NO_CHANNEL_BINDINGS ((gss_channel_bindings_t)0)
#define GSS_C_EMPTY_BUFFER {0, 0}
#define GSS_C_INDEFINITE ((OM_uint32)0xffffffffU)
#define GSS_C_BOTH 0
#define GSS_C_INITIATE 1
#define GSS_C_ACCEPT 2
#define GSS_C_GSS_CODE 1
#define GSS_C_MECH_CODE 2
#define GSS_C_DELEG_FLAG 1
#define GSS_C_MUTUAL_FLAG 2
#define GSS_C_REPLAY_FLAG 4
#define GSS_C_SEQUENCE_FLAG 8
#define GSS_C_CONF_FLAG 16
#define GSS_C_INTEG_FLAG 32
#define GSS_S_COMPLETE 0U
#define GSS_S_CONTINUE_NEEDED 1U
#define GSS_S_CALL_INACCESSIBLE_READ (1U << 24)
#define GSS_S_CALL_INACCESSIBLE_WRITE (2U << 24)
#define GSS_S_BAD_MECH (1U << 16)
#define GSS_S_BAD_NAME (2U << 16)
#define GSS_S_BAD_NAMETYPE (3U << 16)
#define GSS_S_BAD_STATUS (5U << 16)
#define GSS_S_NO_CRED (7U << 16)
#define GSS_S_NO_CONTEXT (8U << 16)
#define GSS_S_FAILURE (13U << 16)
#define GSS_S_UNAVAILABLE (16U << 16)
#define GSS_ERROR(value) (((value) & 0xff000000U) || ((value) & 0x00ff0000U))
#ifdef __cplusplus
extern "C" {
#endif
extern gss_OID_desc __gss_c_nt_hostbased_service_oid_desc;
#define GSS_C_NT_HOSTBASED_SERVICE (&__gss_c_nt_hostbased_service_oid_desc)
OM_uint32 gss_import_name(OM_uint32 *, gss_buffer_t, gss_OID, gss_name_t *);
OM_uint32 gss_release_name(OM_uint32 *, gss_name_t *);
OM_uint32 gss_acquire_cred(OM_uint32 *, gss_name_t, OM_uint32, gss_OID_set, gss_cred_usage_t, gss_cred_id_t *,
                           gss_OID_set *, OM_uint32 *);
OM_uint32 gss_release_cred(OM_uint32 *, gss_cred_id_t *);
OM_uint32 gss_init_sec_context(OM_uint32 *, gss_cred_id_t, gss_ctx_id_t *, gss_name_t, gss_OID, OM_uint32,
                               OM_uint32, gss_channel_bindings_t, gss_buffer_t, gss_OID *, gss_buffer_t,
                               OM_uint32 *, OM_uint32 *);
OM_uint32 gss_delete_sec_context(OM_uint32 *, gss_ctx_id_t *, gss_buffer_t);
OM_uint32 gss_display_status(OM_uint32 *, OM_uint32, int, gss_OID, OM_uint32 *, gss_buffer_t);
OM_uint32 gss_release_buffer(OM_uint32 *, gss_buffer_t);
OM_uint32 gss_inquire_context(OM_uint32 *, gss_ctx_id_t, gss_name_t *, gss_name_t *, OM_uint32 *, gss_OID *,
                              OM_uint32 *, int *, int *);
OM_uint32 gss_wrap_size_limit(OM_uint32 *, gss_ctx_id_t, int, OM_uint32, OM_uint32, OM_uint32 *);
#ifdef __cplusplus
}
#endif
