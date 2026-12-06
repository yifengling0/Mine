/* SPDX-License-Identifier: MIT -- Additional GSSAPI C functions & OIDs for Office 16.55. */
#include <GSS/GSS.h>
#include <stdlib.h>
#include <string.h>

static unsigned char oid_export_name[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 1, 4};
static unsigned char oid_user_name[]   = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 1, 1};
static unsigned char oid_krb5_mech[]   = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 2};
static unsigned char oid_krb5_ccache[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 2, 5, 11};

// Keep the packed Darwin structs and align their pointer fixups for arm64.
_Alignas(4) gss_OID_desc __gss_c_nt_export_name_oid_desc = {sizeof(oid_export_name), oid_export_name};
_Alignas(4) gss_OID_desc __gss_c_nt_user_name_oid_desc = {sizeof(oid_user_name), oid_user_name};
_Alignas(4) gss_OID_desc __gss_krb5_mechanism_oid_desc = {sizeof(oid_krb5_mech), oid_krb5_mech};
_Alignas(4) gss_OID_desc __gss_krb5_copy_ccache_x_oid_desc = {sizeof(oid_krb5_ccache), oid_krb5_ccache};

#define MINE_GSS_S_COMPLETE 0u
#define MINE_GSS_S_FAILURE  (13u << 16)
#define MINE_GSS_S_NO_CRED  (7u << 16)

void *GSSCreateName(const void *name, gss_OID name_type, void **error) {
    (void)name; (void)name_type;
    if (error) *error = NULL;
    return NULL;
}
void *GSSCredentialCopyName(void *cred) { (void)cred; return NULL; }
void *GSSCredentialCopyUUID(void *cred) { (void)cred; return NULL; }
OM_uint32 GSSCredentialGetLifetime(void *cred) { (void)cred; return 0; }
void *GSSNameCreateDisplayString(void *name) { (void)name; return NULL; }

OM_uint32 gss_create_empty_oid_set(OM_uint32 *minor, gss_OID_set *oid_set) {
    if (minor) *minor = 0;
    if (!oid_set) return MINE_GSS_S_FAILURE;
    *oid_set = calloc(1, sizeof(gss_OID_set_desc));
    return *oid_set ? MINE_GSS_S_COMPLETE : MINE_GSS_S_FAILURE;
}
OM_uint32 gss_add_oid_set_member(OM_uint32 *minor, gss_OID member_oid, gss_OID_set *oid_set) {
    if (minor) *minor = 0;
    if (!oid_set || !*oid_set || !member_oid) return MINE_GSS_S_FAILURE;
    gss_OID_set s = *oid_set;
    gss_OID next = realloc(s->elements, (s->count + 1) * sizeof(gss_OID_desc));
    if (!next) return MINE_GSS_S_FAILURE;
    next[s->count].length = member_oid->length;
    next[s->count].elements = malloc(member_oid->length ? member_oid->length : 1);
    if (member_oid->length && member_oid->elements) memcpy(next[s->count].elements, member_oid->elements, member_oid->length);
    s->elements = next;
    s->count += 1;
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_release_oid_set(OM_uint32 *minor, gss_OID_set *set) {
    if (minor) *minor = 0;
    if (set && *set) {
        for (size_t i = 0; i < (*set)->count; ++i) free((*set)->elements[i].elements);
        free((*set)->elements);
        free(*set);
        *set = NULL;
    }
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_release_buffer_set(OM_uint32 *minor, void **buffer_set) {
    if (minor) *minor = 0;
    if (buffer_set) *buffer_set = NULL;
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_indicate_mechs(OM_uint32 *minor, gss_OID_set *mech_set) {
    if (minor) *minor = 0;
    return gss_create_empty_oid_set(minor, mech_set);
}
OM_uint32 gss_compare_name(OM_uint32 *minor, gss_name_t n1, gss_name_t n2, int *name_equal) {
    if (minor) *minor = 0;
    if (name_equal) *name_equal = (n1 == n2) ? 1 : 0;
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_display_name(OM_uint32 *minor, gss_name_t input_name, gss_buffer_t output_name, gss_OID *output_type) {
    (void)input_name;
    if (minor) *minor = 0;
    if (output_name) { output_name->length = 0; output_name->value = NULL; }
    if (output_type) *output_type = NULL;
    return MINE_GSS_S_FAILURE;
}
OM_uint32 gss_export_name(OM_uint32 *minor, gss_name_t input_name, gss_buffer_t exported) {
    (void)input_name;
    if (minor) *minor = 0;
    if (exported) { exported->length = 0; exported->value = NULL; }
    return MINE_GSS_S_FAILURE;
}
OM_uint32 gss_inquire_cred(OM_uint32 *minor, gss_cred_id_t cred, gss_name_t *name, OM_uint32 *lifetime,
                           gss_cred_usage_t *cred_usage, gss_OID_set *mechanisms) {
    (void)cred;
    if (minor) *minor = 0;
    if (name) *name = NULL;
    if (lifetime) *lifetime = 0;
    if (cred_usage) *cred_usage = 0;
    if (mechanisms) *mechanisms = NULL;
    return MINE_GSS_S_NO_CRED;
}
OM_uint32 gss_inquire_cred_by_oid(OM_uint32 *minor, gss_cred_id_t cred, gss_OID desired_obj, void **data_set) {
    (void)cred; (void)desired_obj;
    if (minor) *minor = 0;
    if (data_set) *data_set = NULL;
    return MINE_GSS_S_NO_CRED;
}
OM_uint32 gss_destroy_cred(OM_uint32 *minor, gss_cred_id_t *cred) {
    if (minor) *minor = 0;
    if (cred) *cred = NULL;
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_iter_creds(OM_uint32 *minor, OM_uint32 flags, gss_OID mech, void (^handler)(gss_OID, gss_cred_id_t)) {
    (void)flags; (void)mech; (void)handler;
    if (minor) *minor = 0;
    return MINE_GSS_S_COMPLETE;
}
OM_uint32 gss_aapl_initial_cred(gss_name_t desired_name, gss_OID mech, const void *attributes,
                                gss_cred_id_t *output_cred, void **error) {
    (void)desired_name; (void)mech; (void)attributes;
    if (output_cred) *output_cred = NULL;
    if (error) *error = NULL;
    return MINE_GSS_S_FAILURE;
}
OM_uint32 gss_wrap(OM_uint32 *minor, gss_ctx_id_t ctx, int conf_req, OM_uint32 qop_req,
                   gss_buffer_t input, int *conf_state, gss_buffer_t output) {
    (void)ctx; (void)conf_req; (void)qop_req; (void)input;
    if (minor) *minor = 0;
    if (conf_state) *conf_state = 0;
    if (output) { output->length = 0; output->value = NULL; }
    return MINE_GSS_S_FAILURE;
}
OM_uint32 gss_unwrap(OM_uint32 *minor, gss_ctx_id_t ctx, gss_buffer_t input, gss_buffer_t output,
                     int *conf_state, OM_uint32 *qop_state) {
    (void)ctx; (void)input;
    if (minor) *minor = 0;
    if (conf_state) *conf_state = 0;
    if (qop_state) *qop_state = 0;
    if (output) { output->length = 0; output->value = NULL; }
    return MINE_GSS_S_FAILURE;
}

OM_uint32 gss_inquire_context(OM_uint32 *minor, gss_ctx_id_t context, gss_name_t *source, gss_name_t *target,
                              OM_uint32 *lifetime, gss_OID *mechanism, OM_uint32 *flags, int *local, int *open) {
    if (!minor) return GSS_S_CALL_INACCESSIBLE_WRITE;
    *minor = 0;
    if (source) *source = GSS_C_NO_NAME;
    if (target) *target = GSS_C_NO_NAME;
    if (lifetime) *lifetime = 0;
    if (mechanism) *mechanism = GSS_C_NO_OID;
    if (flags) *flags = 0;
    if (local) *local = 0;
    if (open) *open = 0;
    return context ? GSS_S_UNAVAILABLE : GSS_S_NO_CONTEXT;
}

OM_uint32 gss_wrap_size_limit(OM_uint32 *minor, gss_ctx_id_t context, int confidentiality, OM_uint32 qop,
                              OM_uint32 outputSize, OM_uint32 *inputLimit) {
    (void)confidentiality; (void)qop; (void)outputSize;
    if (!minor || !inputLimit) return GSS_S_CALL_INACCESSIBLE_WRITE;
    *minor = 0;
    *inputLimit = 0;
    return context ? GSS_S_UNAVAILABLE : GSS_S_NO_CONTEXT;
}
