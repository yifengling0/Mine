/* SPDX-License-Identifier: MIT -- coherent guest ABI, actual host hostname only. */
#include <mine/guest_identity.h>
#include <os/variant_private.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <string.h>
#include <stddef.h>
#include <errno.h>
#include <stdio.h>
#include <stdint.h>
#include <mine/sysctl_abi.h>
_Static_assert(sizeof(struct mine_guest_identity)==264,"guest profile ABI");
_Static_assert(sizeof(struct utsname)==1280,"Darwin uname ABI");
extern int mine_host_kernel_uname(struct utsname *);
extern int mine_legacy_sysctl(int *,unsigned int,void *,size_t *,void *,size_t);
extern int mine_legacy_sysctlbyname(const char *,void *,size_t *,void *,size_t);
#include <pthread.h>
#include <stdlib.h>
static pthread_once_t internal_content_once=PTHREAD_ONCE_INIT;
static bool has_internal_content;
static void check_internal_content(void) {
    if (access("/System/Library/CoreServices/AppleInternalVariant.plist", F_OK) ||
        !access("/var/db/disableAppleInternal", F_OK)) return;
    int fd = open("/var/db/os_variant_override", O_RDONLY);
    if (fd < 0) { has_internal_content = errno == ENOENT; return; }
    char choices[1025];
    ssize_t length;
    do { length = read(fd, choices, sizeof(choices)); } while (length < 0 && errno == EINTR);
    close(fd);
    if (length <= 0 || length == sizeof(choices)) return;
    choices[length] = 0;
    char *state = NULL;
    for (char *entry = strtok_r(choices, ",\n", &state); entry; entry = strtok_r(NULL, ",\n", &state))
        if (!strcmp(entry, "content")) return;
    has_internal_content = true;
}
bool os_variant_has_internal_content(const char *subsystem) {
    (void)subsystem;
    int saved_errno = errno;
    pthread_once(&internal_content_once, check_internal_content);
    errno = saved_errno;
    return has_internal_content;
}
extern int mine_host_guest_identity_copy(struct mine_guest_identity*,uint32_t);
static struct mine_guest_identity profile;
static pthread_once_t profile_once=PTHREAD_ONCE_INIT;
static void initialize_profile(void){if(mine_host_guest_identity_copy(&profile,sizeof(profile))||profile.struct_size!=sizeof(profile))abort();}
const struct mine_guest_identity *mine_guest_identity_profile(void){if(pthread_once(&profile_once,initialize_profile))abort();return &profile;}
int uname(struct utsname *out){
 if(!out){errno=EFAULT;return -1;}struct utsname host;mine_guest_identity_profile();if(mine_host_kernel_uname(&host))return -1;
 struct utsname result={0};memcpy(result.sysname,profile.sysname,strlen(profile.sysname)+1);memcpy(result.release,profile.release,strlen(profile.release)+1);memcpy(result.machine,profile.machine,strlen(profile.machine)+1);memcpy(result.version,profile.version,strlen(profile.version)+1);memcpy(result.nodename,host.nodename,sizeof(result.nodename));*out=result;return 0;
}
/* Darwin fixed-size SYSCTL_OUT rejects a short buffer before copying, returning
 * old length zero; only public behavior facts are used, no XNU code copied. */
static int reply(const void *value,size_t bytes,void *out,size_t *length,void *update,size_t n){
 if(update||n){errno=EPERM;return -1;}if(out&&!length){errno=EFAULT;return -1;}
 if(!out){if(length)*length=bytes;return 0;}if(*length<bytes){*length=0;errno=ENOMEM;return -1;}memcpy(out,value,bytes);*length=bytes;return 0;
}
static int bykey(int key,void *out,size_t *length,void *update,size_t n){
 const char *value=NULL;struct utsname host;mine_guest_identity_profile();
 switch(key){case KERN_OSTYPE:value=profile.sysname;break;case KERN_OSRELEASE:value=profile.release;break;case KERN_VERSION:value=profile.version;break;case KERN_OSVERSION:value=profile.build;break;case KERN_HOSTNAME:if(mine_host_kernel_uname(&host))return -1;value=host.nodename;break;case KERN_OSREV:{int revision=profile.os_revision;return reply(&revision,sizeof(revision),out,length,update,n);}default:errno=ENOTSUP;return -1;}
 return reply(value,strlen(value)+1,out,length,update,n);
}
/* Host hardware facts are reported through the same fixed-size sysctl policy:
 * a size query never copies, a short buffer fails with ENOMEM and zero length,
 * and only a real host answer is returned. */
static int mine_hardware_export(int32_t key,void *out,size_t *length,void *update,size_t n){
 if(update&&n){errno=EPERM;return -1;}
 size_t bytes=0;int error=mine_host_hardware_value(key,NULL,&bytes);
 if(error){errno=error;return -1;}
 if(!out){if(length)*length=bytes;return 0;}
 if(!length){errno=EFAULT;return -1;}
 if(*length<bytes){*length=0;errno=ENOMEM;return -1;}
 error=mine_host_hardware_value(key,out,length);
 if(error){errno=error;return -1;}
 return 0;
}
static int mine_host_cpu_is_arm64(void){
#if defined(__aarch64__) || defined(__arm64__)
 return 1;
#else
 return 0;
#endif
}
int sysctl(int *mib,unsigned int count,void *out,size_t *length,void *update,size_t n){
 mine_guest_identity_profile();if(!mib){errno=EFAULT;return -1;}if(count<2||count>CTL_MAXNAME){errno=EINVAL;return -1;}
 if(count==2&&mib[0]==CTL_KERN&&(mib[1]==KERN_OSTYPE||mib[1]==KERN_OSRELEASE||mib[1]==KERN_VERSION||mib[1]==KERN_OSVERSION||mib[1]==KERN_HOSTNAME||mib[1]==KERN_OSREV))return bykey(mib[1],out,length,update,n);
 if(count==2&&mib[0]==CTL_HW&&mib[1]==HW_MACHINE)return reply(profile.machine,strlen(profile.machine)+1,out,length,update,n);
 return mine_legacy_sysctl(mib,count,out,length,update,n);
}
int sysctlbyname(const char *name,void *out,size_t *length,void *update,size_t n){
 const struct mine_guest_identity *p=mine_guest_identity_profile();if(!name){errno=EFAULT;return -1;}
 static const struct{const char *name;int key;} keys[]={{"kern.ostype",KERN_OSTYPE},{"kern.osrelease",KERN_OSRELEASE},{"kern.version",KERN_VERSION},{"kern.osversion",KERN_OSVERSION},{"kern.hostname",KERN_HOSTNAME},{"kern.osrevision",KERN_OSREV}};
 for(size_t i=0;i<sizeof(keys)/sizeof(*keys);i++)if(!strcmp(name,keys[i].name))return bykey(keys[i].key,out,length,update,n);
 if(!strcmp(name,"hw.machine"))return reply(p->machine,strlen(p->machine)+1,out,length,update,n);
 /* The product version is the same identity the rest of the ABI reports. XNU
  * publishes no numeric OID for it, so it is name-only and must agree with
  * NSProcessInfo and kern.osrelease rather than carry a second value. */
 if(!strcmp(name,"kern.osproductversion")){
  char version[32];int size=snprintf(version,sizeof(version),"%u.%u.%u",p->mac_major,p->mac_minor,p->mac_patch);
  if(size<0||(size_t)size>=sizeof(version)){errno=EIO;return -1;}
  return reply(version,(size_t)size+1,out,length,update,n);
 }
 if(!strcmp(name,"kern.osproductversioncompat"))return reply(p->release,strlen(p->release)+1,out,length,update,n);
 if(!strcmp(name,"kern.osvariant"))return reply("Darwin",7,out,length,update,n);
 if(!strcmp(name,"kern.safeboot")){int safe=0;return reply(&safe,sizeof(safe),out,length,update,n);}
 /* kern.boottime is a struct timeval. On 64-bit Darwin tv_sec is a 64-bit
  * time_t and tv_usec a 32-bit suseconds_t, padded to 16 bytes. */
 if(!strcmp(name,"kern.boottime")){
  int64_t seconds=0;size_t size=sizeof(seconds);
  int error=mine_host_hardware_value(MINE_HARDWARE_BOOTTIME,&seconds,&size);
  if(error){errno=error;return -1;}
  struct {int64_t sec;int32_t usec;} boot={seconds,0};
  return reply(&boot,sizeof(boot),out,length,update,n);
 }
 /* A translated process is an x86_64 guest image on an arm64 host; Mine runs
  * x86_64 images directly on an x86_64 host, so nothing is translated. */
 if(!strcmp(name,"sysctl.proc_translated")){
  int translated=!strcmp(p->machine,"x86_64")&&mine_host_cpu_is_arm64()?1:0;
  return reply(&translated,sizeof(translated),out,length,update,n);
 }
 /* Host hardware facts use the same fixed-size policy as every other sysctl.
  * hw.optional.* reflects real CPUID state the guest code executes on. */
 static const struct{const char *name;int32_t key;} hardware[]={
  {"hw.physicalcpu",MINE_HARDWARE_PHYSICAL_CPU},{"hw.logicalcpu",MINE_HARDWARE_LOGICAL_CPU},
  {"hw.physicalcpu_max",MINE_HARDWARE_PHYSICAL_CPU},{"hw.logicalcpu_max",MINE_HARDWARE_LOGICAL_CPU},
  {"hw.optional.avx1_0",MINE_HARDWARE_AVX1},{"hw.optional.avx2_0",MINE_HARDWARE_AVX2},
  {"machdep.cpu.brand_string",MINE_HARDWARE_CPU_BRAND},
  {"kern.hv_vmm_present",MINE_HARDWARE_HYPERVISOR},
#if defined(__arm64__)
  {"hw.optional.arm.FEAT_I8MM",MINE_HARDWARE_ARM_I8MM},
  {"hw.optional.arm.FEAT_AES",MINE_HARDWARE_ARM_AES},
  {"hw.optional.arm.FEAT_DotProd",MINE_HARDWARE_ARM_DOTPROD},
  {"hw.optional.arm.FEAT_BF16",MINE_HARDWARE_ARM_BF16},
  {"hw.optional.armv8_crc32",MINE_HARDWARE_ARM_CRC32},
#endif
 };
 for(size_t i=0;i<sizeof(hardware)/sizeof(*hardware);i++)if(!strcmp(name,hardware[i].name))
  return mine_hardware_export(hardware[i].key,out,length,update,n);
 return mine_legacy_sysctlbyname(name,out,length,update,n);
}
