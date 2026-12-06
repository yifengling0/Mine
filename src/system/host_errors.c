/* SPDX-License-Identifier: MIT */
#include <netdb.h>
#include <stdio.h>

const char *hstrerror(int code)
{
    switch (code) {
    case 0: return "Resolver Error 0 (no error)";
    case HOST_NOT_FOUND: return "Unknown host";
    case TRY_AGAIN: return "Host name lookup failure";
    case NO_RECOVERY: return "Unknown server error";
    case NO_DATA: return "No address associated with name";
    default: return "Unknown resolver error";
    }
}

void herror(const char *prefix)
{
    const char *message = hstrerror(__atomic_load_n(&h_errno, __ATOMIC_RELAXED));
    if (prefix && *prefix)
        fprintf(stderr, "%s: %s\n", prefix, message);
    else
        fprintf(stderr, "%s\n", message);
}
