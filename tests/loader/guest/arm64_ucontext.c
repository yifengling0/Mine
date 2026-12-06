/* SPDX-License-Identifier: MIT */
#define _XOPEN_SOURCE 700
#include <ucontext.h>
#include <stdio.h>

static ucontext_t caller, child, resume;
static unsigned char stack[65536];
static volatile int stage;

static void body(int a, int b, int c, int d, int e, int f, int g, int h, int i, int j) {
    if (a!=1 || b!=2 || c!=3 || d!=4 || e!=5 || f!=6 || g!=7 || h!=8 || i!=-9 || j!=10) return;
    stage = 1;
    if (swapcontext(&child, &caller)) return;
    stage = 3;
}

int main(void) {
    if (getcontext(&resume)) return 1;
    if (stage == 0) { stage = -1; setcontext(&resume); return 2; }
    if (stage != -1 || getcontext(&child)) return 3;
    child.uc_stack = (stack_t){.ss_sp=stack, .ss_size=sizeof(stack)};
    child.uc_link = &caller;
    makecontext(&child,(void (*)(void))body,10,1,2,3,4,5,6,7,8,-9,10);
    if (swapcontext(&caller,&child) || stage!=1) return 4;
    if (swapcontext(&caller,&child) || stage!=3) return 5;
    puts("ARM64 ucontext: resume, arguments, yield and linked return passed");
    return 0;
}
