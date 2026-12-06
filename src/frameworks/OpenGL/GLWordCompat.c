/* SPDX-License-Identifier: MIT -- OpenGL glDepthRange & glIsSync compat. */
#include <stdint.h>

extern void glDepthRangef(float n, float f);

void glDepthRange(double nearVal, double farVal) {
    glDepthRangef((float)nearVal, (float)farVal);
}

unsigned char glIsSync(void *sync) {
    return sync != 0 ? 1 : 0;
}
