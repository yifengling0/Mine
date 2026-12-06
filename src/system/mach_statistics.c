/* SPDX-License-Identifier: MIT */
#include <mach/mach.h>
extern mach_port_t mine_host_mach_host_self(void);
extern kern_return_t mine_host_host_info(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *,cpu_type_t,cpu_subtype_t);
extern kern_return_t mine_host_host_page_size(host_t,vm_size_t *);
extern kern_return_t mine_host_host_statistics(host_t,host_flavor_t,host_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_host_statistics64(host_t,host_flavor_t,host_info64_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_task_info(task_t,task_flavor_t,task_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_vm_region_recurse(task_t,mach_vm_address_t *,mach_vm_size_t *,natural_t *,vm_region_recurse_info_t,mach_msg_type_number_t *);
extern kern_return_t mine_host_vm_region(task_t,mach_vm_address_t *,mach_vm_size_t *,vm_region_flavor_t,
                                        vm_region_info_t,mach_msg_type_number_t *,mach_port_t *);
extern kern_return_t mine_host_host_processor_info(host_t, int, cpu_type_t, cpu_subtype_t,
                                                   natural_t *, integer_t *, mach_msg_type_number_t *);
mach_port_t mach_host_self(void) { return mine_host_mach_host_self(); }
kern_return_t host_info(host_t port,host_flavor_t flavor,host_info_t info,mach_msg_type_number_t *count) {
#if defined(__arm64__) || defined(__aarch64__)
    return mine_host_host_info(port,flavor,info,count,CPU_TYPE_ARM64,CPU_SUBTYPE_ARM64_ALL);
#else
    return mine_host_host_info(port,flavor,info,count,CPU_TYPE_X86,CPU_SUBTYPE_X86_ALL);
#endif
}
kern_return_t host_page_size(host_t port, vm_size_t *size) { return mine_host_host_page_size(port,size); }
kern_return_t host_statistics(host_t port,host_flavor_t f,host_info_t info,mach_msg_type_number_t *count) {
    return mine_host_host_statistics(port,f,info,count);
}
kern_return_t host_statistics64(host_t port, host_flavor_t flavor, host_info64_t info,
                                mach_msg_type_number_t *count) {
    return mine_host_host_statistics64(port, flavor, info, count);
}
kern_return_t host_processor_info(host_t port, int flavor, natural_t *out_processor_count,
                                  integer_t **out_processor_info, mach_msg_type_number_t *out_processor_infoCnt) {
    if (!out_processor_count || !out_processor_info || !out_processor_infoCnt)
        return KERN_INVALID_ARGUMENT;
    *out_processor_count = 0;
    *out_processor_info = NULL;
    *out_processor_infoCnt = 0;
#if defined(__arm64__) || defined(__aarch64__)
    const cpu_type_t cpu = CPU_TYPE_ARM64;
    const cpu_subtype_t sub = CPU_SUBTYPE_ARM64_ALL;
#else
    const cpu_type_t cpu = CPU_TYPE_X86;
    const cpu_subtype_t sub = CPU_SUBTYPE_X86_ALL;
#endif
    natural_t cpus = 0;
    mach_msg_type_number_t words = 0;
    kern_return_t rc = mine_host_host_processor_info(port, flavor, cpu, sub, &cpus, NULL, &words);
    if (rc != KERN_SUCCESS || !words) return rc;
    vm_address_t addr = 0;
    rc = vm_allocate(mach_task_self(), &addr, (vm_size_t)words * sizeof(integer_t), VM_FLAGS_ANYWHERE);
    if (rc != KERN_SUCCESS) return rc;
    rc = mine_host_host_processor_info(port, flavor, cpu, sub, &cpus, (integer_t *)addr, &words);
    if (rc != KERN_SUCCESS) {
        vm_deallocate(mach_task_self(), addr, (vm_size_t)words * sizeof(integer_t));
        return rc;
    }
    *out_processor_count = cpus;
    *out_processor_info = (integer_t *)addr;
    *out_processor_infoCnt = words;
    return KERN_SUCCESS;
}
kern_return_t task_info(task_t task,task_flavor_t f,task_info_t info,mach_msg_type_number_t *count) {
    return mine_host_task_info(task,f,info,count);
}
kern_return_t mach_vm_region_recurse(task_t task,mach_vm_address_t *at,mach_vm_size_t *size,natural_t *depth,
                                     vm_region_recurse_info_t info,mach_msg_type_number_t *count) {
    return mine_host_vm_region_recurse(task,at,size,depth,info,count);
}
kern_return_t mach_vm_region(task_t task,mach_vm_address_t *at,mach_vm_size_t *size,vm_region_flavor_t flavor,
                            vm_region_info_t info,mach_msg_type_number_t *count,mach_port_t *object_name) {
    return mine_host_vm_region(task,at,size,flavor,info,count,object_name);
}
kern_return_t vm_region_64(task_t task,vm_address_t *at,vm_size_t *size,vm_region_flavor_t flavor,
                          vm_region_info_t info,mach_msg_type_number_t *count,mach_port_t *object_name) {
    if (!at || !size) return KERN_INVALID_ARGUMENT;
    mach_vm_address_t position = *at;
    mach_vm_size_t length = 0;
    kern_return_t result = mach_vm_region(task,&position,&length,flavor,info,count,object_name);
    if (!result) { *at = (vm_address_t)position; *size = (vm_size_t)length; }
    return result;
}
kern_return_t vm_region_recurse_64(task_t task,vm_address_t *at,vm_size_t *size,natural_t *depth,
                                  vm_region_recurse_info_t info,mach_msg_type_number_t *count) {
    if (!at || !size) return KERN_INVALID_ARGUMENT;
    mach_vm_address_t position=*at; mach_vm_size_t length=0;
    kern_return_t result=mine_host_vm_region_recurse(task,&position,&length,depth,info,count);
    if (!result) { *at=(vm_address_t)position; *size=(vm_size_t)length; }
    return result;
}
