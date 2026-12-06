/* SPDX-License-Identifier: MIT -- independently authored GSS API wrappers. */
#include <GSS/GSS.h>
#include <mine/gss_abi.h>
/* RFC2744 host-based service name OID: 1.2.840.113554.1.2.1.4. */
static unsigned char hostbased[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 1, 4};
_Alignas(4) gss_OID_desc __gss_c_nt_hostbased_service_oid_desc = {sizeof(hostbased), hostbased};
OM_uint32 gss_import_name(OM_uint32 *m, gss_buffer_t b, gss_OID o, gss_name_t *n) {
    return mine_host_gss_import_name(m, b, o, n);
}
OM_uint32 gss_release_name(OM_uint32 *m, gss_name_t *n) { return mine_host_gss_release_name(m, n); }
OM_uint32 gss_acquire_cred(OM_uint32 *m, gss_name_t n, OM_uint32 t, gss_OID_set s, gss_cred_usage_t u,
                           gss_cred_id_t *c, gss_OID_set *a, OM_uint32 *r) {
    return mine_host_gss_acquire_cred(m, n, t, s, u, c, a, r);
}
OM_uint32 gss_release_cred(OM_uint32 *m, gss_cred_id_t *c) { return mine_host_gss_release_cred(m, c); }
OM_uint32 gss_init_sec_context(OM_uint32 *m, gss_cred_id_t c, gss_ctx_id_t *x, gss_name_t n, gss_OID o,
                               OM_uint32 f, OM_uint32 t, gss_channel_bindings_t b, gss_buffer_t i, gss_OID *a,
                               gss_buffer_t out, OM_uint32 *r, OM_uint32 *time) {
    return mine_host_gss_init_sec_context(m, c, x, n, o, f, t, b, i, a, out, r, time);
}
OM_uint32 gss_delete_sec_context(OM_uint32 *m, gss_ctx_id_t *x, gss_buffer_t b) {
    return mine_host_gss_delete_sec_context(m, x, b);
}
OM_uint32 gss_display_status(OM_uint32 *m, OM_uint32 s, int t, gss_OID o, OM_uint32 *c, gss_buffer_t b) {
    return mine_host_gss_display_status(m, s, t, o, c, b);
}
OM_uint32 gss_release_buffer(OM_uint32 *m, gss_buffer_t b) { return mine_host_gss_release_buffer(m, b); }
