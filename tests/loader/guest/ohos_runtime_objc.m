/* SPDX-License-Identifier: MIT */
#include <stddef.h>

extern Class objc_getClass(const char *);
extern id class_createInstance(Class, size_t);
extern id object_dispose(id);

static int loaded;

__attribute__((objc_root_class))
@interface MineRuntimeProbe
- (int)value;
@end

@implementation MineRuntimeProbe
+ (void)load { loaded = 1; }
- (int)value { return 37; }
@end

int main(void) {
    if (!loaded) return 1;
    Class type = objc_getClass("MineRuntimeProbe");
    if (!type) return 2;
    MineRuntimeProbe *instance = class_createInstance(type, 0);
    if (!instance) return 3;
    int result = [instance value];
    object_dispose(instance);
    return result == 37 ? 0 : 4;
}
