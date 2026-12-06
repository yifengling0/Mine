/* SPDX-License-Identifier: MIT */
#ifndef MINE_COPYFILE_H
#define MINE_COPYFILE_H
#include <stdint.h>
typedef struct _copyfile_state *copyfile_state_t;
typedef uint32_t copyfile_flags_t;
typedef int (*copyfile_callback_t)(int, int, copyfile_state_t, const char *, const char *, void *);
#define COPYFILE_ACL (1U << 0)
#define COPYFILE_STAT (1U << 1)
#define COPYFILE_XATTR (1U << 2)
#define COPYFILE_DATA (1U << 3)
#define COPYFILE_SECURITY (COPYFILE_STAT | COPYFILE_ACL)
#define COPYFILE_METADATA (COPYFILE_SECURITY | COPYFILE_XATTR)
#define COPYFILE_ALL (COPYFILE_METADATA | COPYFILE_DATA)
#define COPYFILE_CHECK (1U << 16)
#define COPYFILE_EXCL (1U << 17)
#define COPYFILE_NOFOLLOW_SRC (1U << 18)
#define COPYFILE_NOFOLLOW_DST (1U << 19)
#define COPYFILE_NOFOLLOW (COPYFILE_NOFOLLOW_SRC | COPYFILE_NOFOLLOW_DST)
#define COPYFILE_STATE_SRC_FD 1
#define COPYFILE_STATE_SRC_FILENAME 2
#define COPYFILE_STATE_DST_FD 3
#define COPYFILE_STATE_DST_FILENAME 4
#define COPYFILE_STATE_STATUS_CB 6
#define COPYFILE_STATE_STATUS_CTX 7
#define COPYFILE_STATE_COPIED 8
#define COPYFILE_STATE_XATTRNAME 9
#define COPYFILE_COPY_DATA 4
#define COPYFILE_COPY_XATTR 5
#define COPYFILE_ERR 3
#define COPYFILE_PROGRESS 4
#define COPYFILE_CONTINUE 0
#define COPYFILE_SKIP 1
#define COPYFILE_QUIT 2
#ifdef __cplusplus
extern "C" {
#endif
copyfile_state_t copyfile_state_alloc(void);
int copyfile_state_free(copyfile_state_t);
int copyfile_state_get(copyfile_state_t, uint32_t, void *);
int copyfile_state_set(copyfile_state_t, uint32_t, const void *);
int fcopyfile(int, int, copyfile_state_t, copyfile_flags_t);
int copyfile(const char *, const char *, copyfile_state_t, copyfile_flags_t);
#ifdef __cplusplus
}
#endif
#endif
