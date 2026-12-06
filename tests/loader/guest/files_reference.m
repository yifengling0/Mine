/* SPDX-License-Identifier: MIT -- authored real Files/EVTONLY ABI regression. */
#import <Foundation/Foundation.h>
#import <CoreServices/CoreServices.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <pthread.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"files:%d %s errno%d\n",__LINE__,#x,errno);abort();}}while(0)
static int descriptorCount(void){DIR *d=opendir("/proc/self/fd");CHECK(d);int n=0;while(readdir(d))n++;closedir(d);return n;}
static char *sharedPath;static FSRef sharedRef;
static void *concurrent(void *p){(void)p;@autoreleasepool{for(int i=0;i<200;i++){FSRef r;FSCatalogInfo c;if(FSPathMakeRef((UInt8*)sharedPath,&r,NULL)||memcmp(&r,&sharedRef,80)||FSGetCatalogInfo(&r,4,&c,NULL,NULL,NULL)){return (void*)1;}GetVolParmsInfoBuffer v;if(FSGetVolumeParms(c.volume,&v,sizeof(v)))return(void*)2;}}return NULL;}
int main(void){@autoreleasepool{
 CHECK(sizeof(FSRef)==80&&sizeof(FSCatalogInfo)==148&&offsetof(FSCatalogInfo,volume)==2&&sizeof(GetVolParmsInfoBuffer)==44&&offsetof(GetVolParmsInfoBuffer,vMDeviceID)==28);
 // Native callers pass allocator in argument 0 and the UTF-16 name in argument 1.
 HFSUniStr255 unicodeName={.length=5,.unicode={'D',0x76d8,0xd83c,0xdfac,'!'}};
 CFStringRef unicodeString=FSCreateStringFromHFSUniStr(kCFAllocatorDefault,&unicodeName);
 CHECK(unicodeString&&[(NSString *)unicodeString isEqualToString:@"D盘🎬!"]);CFRelease(unicodeString);
 HFSUniStr255 emptyName={0};CFStringRef emptyString=FSCreateStringFromHFSUniStr(NULL,&emptyName);
 CHECK(emptyString&&CFStringGetLength(emptyString)==0);CFRelease(emptyString);
 CHECK(FSCreateStringFromHFSUniStr(NULL,NULL)==NULL);
 emptyName.length=256;CHECK(FSCreateStringFromHFSUniStr(NULL,&emptyName)==NULL);
 char folder[]="/tmp/mine-files-XXXXXX";CHECK(mkdtemp(folder));char path[1024],renamed[1024],locked[1024],fresh[1024];snprintf(path,sizeof(path),"%s/文件.txt",folder);snprintf(renamed,sizeof(renamed),"%s/重命名.txt",folder);snprintf(locked,sizeof(locked),"%s/locked",folder);snprintf(fresh,sizeof(fresh),"%s/not-created",folder);
 int fd=open(path,O_CREAT|O_RDWR|O_EXCL,0600);CHECK(fd>=0);CHECK(write(fd,"real",4)==4);CHECK(!close(fd));
 FSRef ref,copy,root;Boolean directory=2;CHECK(!FSPathMakeRef((UInt8*)path,&ref,&directory)&&!directory);CHECK(!FSPathMakeRef((UInt8*)path,&copy,NULL)&&!memcmp(&ref,&copy,80));CHECK(!FSPathMakeRef((UInt8*)folder,&root,&directory)&&directory);
 char linkPath[1024];snprintf(linkPath,sizeof(linkPath),"%s/link",folder);CHECK(!symlink(path,linkPath));FSRef linked;CHECK(!FSPathMakeRef((UInt8*)linkPath,&linked,NULL)&&!memcmp(&ref,&linked,80));
 CHECK(!FSPathMakeRefWithOptions((UInt8*)linkPath,kFSPathMakeRefDoNotFollowLeafSymlink,&linked,&directory));
 CHECK(!directory && memcmp(&ref,&linked,sizeof(ref)));
 CHECK(FSPathMakeRefWithOptions((UInt8*)linkPath,2,&linked,NULL)==-50);
 CHECK(!unlink(linkPath));
 struct {uint8_t a[4];FSCatalogInfo info;uint8_t b[4];} cat;memset(&cat,0xa5,sizeof(cat));CHECK(!FSGetCatalogInfo(&ref,4,&cat.info,NULL,NULL,NULL));CHECK(cat.info.volume>0);for(size_t i=0;i<sizeof(cat);i++)if(i<6||i>=8)CHECK(((uint8_t*)&cat)[i]==0xa5);
 GetVolParmsInfoBuffer params;CHECK(!FSGetVolumeParms(cat.info.volume,&params,sizeof(params))&&params.vMVersion==4);void *device=params.vMDeviceID;
 fd=open(path,O_RDONLY|O_EVTONLY|O_CLOEXEC);CHECK(fd>=0);CHECK((fcntl(fd,F_GETFL)&O_EVTONLY)&&fcntl(fd,F_GETFD)&FD_CLOEXEC);struct stat st;struct statfs fs;CHECK(!fstat(fd,&st)&&S_ISREG(st.st_mode));CHECK(!fstatfs(fd,&fs)&&fs.f_mntonname[0]);char byte;CHECK(read(fd,&byte,1)==-1&&errno==EBADF);CHECK(write(fd,"x",1)==-1&&errno==EBADF);CHECK(!close(fd));CHECK(fstat(fd,&st)==-1&&errno==EBADF);
 CHECK(open(path,O_RDWR|O_EVTONLY)==-1&&errno==EINVAL);CHECK(open(fresh,O_CREAT|O_EVTONLY,0600)==-1&&errno==EINVAL);CHECK(access(fresh,F_OK)==-1&&errno==ENOENT);
 fd=open(locked,O_CREAT|O_WRONLY|O_EXCL,0000);CHECK(fd>=0&&!close(fd));int readable=open(locked,O_RDONLY);CHECK(readable<0?errno==EACCES:geteuid()==0);if(readable>=0)close(readable);FSRef lockedRef;CHECK(!FSPathMakeRef((UInt8*)locked,&lockedRef,NULL));CHECK(!FSGetCatalogInfo(&lockedRef,4,&cat.info,NULL,NULL,NULL));
 CHECK(!rename(path,renamed));CHECK(!FSGetCatalogInfo(&ref,4,&cat.info,NULL,NULL,NULL));CHECK(!FSPathMakeRef((UInt8*)renamed,&copy,NULL)&&!memcmp(&ref,&copy,80));sharedPath=renamed;sharedRef=ref;
 int count=descriptorCount();for(int i=0;i<1000;i++)CHECK(!FSPathMakeRef((UInt8*)renamed,&copy,NULL)&&!memcmp(&ref,&copy,80));CHECK(descriptorCount()==count);
 pthread_t threads[8];for(unsigned i=0;i<8;i++)CHECK(!pthread_create(&threads[i],NULL,concurrent,NULL));for(unsigned i=0;i<8;i++){void *status;CHECK(!pthread_join(threads[i],&status)&&!status);}CHECK(descriptorCount()==count);
 for(unsigned cap=0;cap<44;cap++){uint8_t bytes[52];memset(bytes,0x5a,sizeof(bytes));CHECK(FSGetVolumeParms(cat.info.volume,(void*)(bytes+4),cap)!=0);for(unsigned i=0;i<52;i++)CHECK(bytes[i]==0x5a);}
 struct{uint8_t a[3];GetVolParmsInfoBuffer value;uint8_t b[5];} vol;memset(&vol,0x5a,sizeof(vol));CHECK(!FSGetVolumeParms(cat.info.volume,&vol.value,100));CHECK(vol.value.vMDeviceID==device);for(unsigned i=0;i<3;i++)CHECK(vol.a[i]==0x5a);for(unsigned i=0;i<5;i++)CHECK(vol.b[i]==0x5a);
 uint8_t snapshot[sizeof(cat)];memset(&cat,0xa5,sizeof(cat));memcpy(snapshot,&cat,sizeof(cat));
 CHECK(FSGetCatalogInfo(&ref,8,&cat.info,NULL,NULL,NULL)==-4&&!memcmp(snapshot,&cat,sizeof(cat)));
 HFSUniStr255 name;CHECK(!FSGetCatalogInfo(&ref,2|4,&cat.info,&name,NULL,NULL)&&!(cat.info.nodeFlags&kFSNodeIsDirectoryMask)&&name.length>0);
 FSRef bad;memset(&bad,0,sizeof(bad));CHECK(FSGetCatalogInfo(&bad,4,&cat.info,NULL,NULL,NULL)==-1401);copy=ref;copy.hidden[79]^=1;CHECK(FSGetCatalogInfo(&copy,4,&cat.info,NULL,NULL,NULL)==-1401);
 CHECK(FSPathMakeRef(NULL,&bad,NULL)==-50);CHECK(FSPathMakeRef((UInt8*)path,NULL,NULL)==-50);memset(&bad,0xa5,80);copy=bad;directory=4;CHECK(FSPathMakeRef((UInt8*)path,&bad,&directory)!=0&&!memcmp(&bad,&copy,80)&&directory==4);UInt8 invalid[]={0xc0,0xaf,0};CHECK(FSPathMakeRef(invalid,&bad,NULL)==-37&&!memcmp(&bad,&copy,80));CHECK(FSGetVolumeParms(0,&params,44)==-35);CHECK(FSGetVolumeParms(cat.info.volume,NULL,44)==-50);
 CHECK(!unlink(renamed));memset(&cat,0xa5,sizeof(cat));memcpy(snapshot,&cat,sizeof(cat));CHECK(FSGetCatalogInfo(&ref,4,&cat.info,NULL,NULL,NULL)==-43&&!memcmp(snapshot,&cat,sizeof(cat)));
 fd=open(renamed,O_CREAT|O_WRONLY|O_EXCL,0600);CHECK(fd>=0&&!close(fd));CHECK(!FSPathMakeRef((UInt8*)renamed,&copy,NULL)&&memcmp(&ref,&copy,80));CHECK(FSGetCatalogInfo(&ref,4,&cat.info,NULL,NULL,NULL)==-43);
 CHECK(!unlink(renamed)&&!unlink(locked)&&!rmdir(folder));CHECK(FSGetCatalogInfo(&lockedRef,4,&cat.info,NULL,NULL,NULL)==-43);CHECK(FSGetCatalogInfo(&root,4,&cat.info,NULL,NULL,NULL)==-43);
 printf("files:%u checks real80/148/44 ABI volume4 UTF8 symlink-copy rename delete no-read EVTONLY metadata EBADF dedup concurrent canaries explicit limits\n",checks);
 }return 0;}
