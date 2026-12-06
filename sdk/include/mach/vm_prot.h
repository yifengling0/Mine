/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_VM_PROT_H
#define MINE_MACH_VM_PROT_H
#include "mach_types.h"
#define VM_PROT_NONE 0
#define VM_PROT_IS_MASK 0x40
#define VM_PROT_READ 1
#define VM_PROT_WRITE 2
#define VM_PROT_EXECUTE 4
#define VM_PROT_COPY 0x10
#define VM_PROT_DEFAULT (VM_PROT_READ | VM_PROT_WRITE)
#define VM_PROT_ALL (VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE)
#endif
