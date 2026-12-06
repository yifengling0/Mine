/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <errno.h>
#include <os/log.h>

int main(void) {
    errno = ENOENT;
    _os_log_internal(NULL, OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR,
                     "legacy count=%ld public=%{public}.*s secret=%{private}s default=%s f=%.1f err=%m",
                     -19L, 3, "abcdef", "private-token", "unannotated-token", 2.5);
    CHECK(errno == ENOENT);
    _os_log_internal(NULL, OS_LOG_DISABLED, OS_LOG_TYPE_ERROR, "disabled-token");
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "packed count=%d secret=%{private}s", 7, "packed-token");
    return 0;
}
