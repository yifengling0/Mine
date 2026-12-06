/* SPDX-License-Identifier: MIT -- Minimal Kerberos framework compat for Office 16.55. */
#include <GSS/GSS.h>
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* RFC 2744 GSS_C_NT_USER_NAME OID: 1.2.840.113554.1.2.1.1 */
static unsigned char krb_oid_user_name[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x12, 1, 2, 1, 1};
_Alignas(8) static gss_OID_desc krb_user_name_oid_desc = {sizeof(krb_oid_user_name), krb_oid_user_name};
gss_OID GSS_C_NT_USER_NAME = &krb_user_name_oid_desc;

typedef int32_t krb5_error_code;
typedef struct _mine_krb5_context *krb5_context;

struct _mine_krb5_context {
    uint32_t magic;
    uint32_t flags;
};

krb5_error_code krb5_init_context(krb5_context *context) {
    if (!context) return EINVAL;
    krb5_context ctx = calloc(1, sizeof(*ctx));
    if (!ctx) return ENOMEM;
    ctx->magic = 0x4B524235u;
    *context = ctx;
    return 0;
}

void krb5_free_context(krb5_context context) {
    free(context);
}

krb5_error_code krb5_get_host_realm(krb5_context context, const char *host, char ***realmsp) {
    (void)context;
    (void)host;
    if (!realmsp) return EINVAL;
    char **list = calloc(2, sizeof(char *));
    if (!list) return ENOMEM;
    list[0] = strdup("");
    if (!list[0]) {
        free(list);
        return ENOMEM;
    }
    list[1] = NULL;
    *realmsp = list;
    return 0;
}

krb5_error_code krb5_free_host_realm(krb5_context context, char *const *realmlist) {
    (void)context;
    if (!realmlist) return 0;
    for (size_t i = 0; realmlist[i] != NULL; ++i) {
        free(realmlist[i]);
    }
    free((void *)realmlist);
    return 0;
}
