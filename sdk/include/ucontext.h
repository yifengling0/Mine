/* SPDX-License-Identifier: MIT */
#pragma once
#ifndef _XOPEN_SOURCE
#error "Define _XOPEN_SOURCE before including <ucontext.h> for Darwin's embedded machine context."
#endif
#include <sys/ucontext.h>
#ifdef __cplusplus
extern "C" {
#endif
int getcontext(ucontext_t *) __attribute__((returns_twice));
int setcontext(const ucontext_t *);
int swapcontext(ucontext_t *, const ucontext_t *) __attribute__((returns_twice));
void makecontext(ucontext_t *, void (*)(void), int, ...);
#ifdef __cplusplus
}
#endif
