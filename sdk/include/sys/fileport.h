/* SPDX-License-Identifier: MIT */
#pragma once
#include <mach/port.h>
#include <sys/cdefs.h>

typedef mach_port_t fileport_t;
#define FILEPORT_NULL MACH_PORT_NULL

__BEGIN_DECLS
int fileport_makeport(int, fileport_t *);
int fileport_makefd(fileport_t);
__END_DECLS
