/* SPDX-License-Identifier: MIT -- independently authored readonly Linux disk adapter. */
#import <Foundation/Foundation.h>
#import <DiskArbitration/DiskArbitration.h>
#include <dispatch/dispatch.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
#include <limits.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mount.h>

const CFStringRef kDADiskDescriptionDeviceInternalKey=(CFStringRef)@"DADeviceInternal";
const CFStringRef kDADiskDescriptionDeviceModelKey=(CFStringRef)@"DADeviceModel";
const CFStringRef kDADiskDescriptionMediaNameKey=(CFStringRef)@"DAMediaName";
const CFStringRef kDADiskDescriptionMediaRemovableKey=(CFStringRef)@"DAMediaRemovable";
const CFStringRef kDADiskDescriptionMediaSizeKey=(CFStringRef)@"DAMediaSize";
const CFStringRef kDADiskDescriptionVolumeKindKey=(CFStringRef)@"DAVolumeKind";
const CFStringRef kDADiskDescriptionVolumeMountableKey=(CFStringRef)@"DAVolumeMountable";
const CFStringRef kDADiskDescriptionVolumeNameKey=(CFStringRef)@"DAVolumeName";
const CFStringRef kDADiskDescriptionVolumePathKey=(CFStringRef)@"DAVolumePath";
const CFStringRef kDADiskDescriptionVolumeUUIDKey=(CFStringRef)@"DAVolumeUUID";
CFDictionaryRef kDADiskDescriptionMatchVolumeMountable;
CFArrayRef kDADiskDescriptionWatchVolumePath;
__attribute__((constructor)) static void criteria(void) {
    kDADiskDescriptionMatchVolumeMountable=(CFDictionaryRef)[[NSDictionary alloc]
        initWithObjectsAndKeys:@YES,(id)kDADiskDescriptionVolumeMountableKey,nil];
    kDADiskDescriptionWatchVolumePath=(CFArrayRef)[[NSArray alloc]
        initWithObjects:(id)kDADiskDescriptionVolumePathKey,nil];
}

@interface MineDARecord : NSObject {
@public NSString *identity,*bsdName,*mountPath; NSMutableDictionary *properties;
}
@end
@implementation MineDARecord
- (void)dealloc { [identity release];[bsdName release];[mountPath release];[properties release];[super dealloc]; }
@end
@interface MineDASnapshot : NSObject {
@public NSDictionary *records,*mounted;
}
@end
@implementation MineDASnapshot
- (void)dealloc { [records release];[mounted release];[super dealloc]; }
@end

static NSString *readText(NSString *path) {
    FILE *f=fopen(path.UTF8String,"r");if(!f)return nil;
    char bytes[8193];size_t n=fread(bytes,1,sizeof(bytes)-1,f);BOOL valid=!ferror(f)&&feof(f);fclose(f);
    if(!valid)return nil;
    while(n && strchr(" \t\r\n",bytes[n-1]))n--;
    return [[[NSString alloc]initWithBytes:bytes length:n encoding:NSUTF8StringEncoding]autorelease];
}
static BOOL number(NSString *text,unsigned long long *out) {
    if(!text.length)return NO;const char *s=text.UTF8String;
    for(const char *p=s;*p;p++)if(*p<'0'||*p>'9')return NO;
    char *end;unsigned long long value=strtoull(s,&end,10);if(*end)return NO;*out=value;return YES;
}
static NSString *decodeMount(const char *text) {
    size_t n=strlen(text);char *bytes=malloc(n+1);if(!bytes)return nil;size_t used=0;
    for(size_t i=0;i<n;i++) {
        if(text[i]=='\\' && i+3<n && text[i+1]>='0'&&text[i+1]<='7' && text[i+2]>='0'&&text[i+2]<='7' && text[i+3]>='0'&&text[i+3]<='7') {
            unsigned char v=(text[i+1]-'0')*64+(text[i+2]-'0')*8+text[i+3]-'0';if(!v){free(bytes);return nil;}
            bytes[used++]=v;i+=3;
        } else bytes[used++]=text[i];
    }
    NSString *value=[[[NSString alloc]initWithBytes:bytes length:used encoding:NSUTF8StringEncoding]autorelease];free(bytes);return value;
}
static int hex(char c) { return c>='0'&&c<='9'?c-'0':c>='a'&&c<='f'?c-'a'+10:c>='A'&&c<='F'?c-'A'+10:-1; }
static NSString *udevLabel(NSString *text) {
    const char *s=text.UTF8String;if(!s)return nil;size_t n=strlen(s),used=0;char *buffer=malloc(n+1);if(!buffer)return nil;
    for(size_t i=0;i<n;i++) {
        if(s[i]=='\\'&&i+3<n&&s[i+1]=='x'&&hex(s[i+2])>=0&&hex(s[i+3])>=0) { int v=hex(s[i+2])*16+hex(s[i+3]);if(!v){free(buffer);return nil;}buffer[used++]=v;i+=3; }
        else buffer[used++]=s[i];
    }
    NSString *result=[[[NSString alloc]initWithBytes:buffer length:used encoding:NSUTF8StringEncoding]autorelease];free(buffer);return result;
}
static NSDictionary *udev(NSString *device) {
    NSString *path=[@"/run/udev/data/b" stringByAppendingString:device];FILE *f=fopen(path.UTF8String,"r");
    if(!f)return @{};NSMutableDictionary *values=[NSMutableDictionary dictionary];char *line=NULL;size_t cap=0;ssize_t n;
    while((n=getline(&line,&cap,f))>0)if(n>3&&line[0]=='E'&&line[1]==':') {
        while(n&&(line[n-1]=='\n'||line[n-1]=='\r'))line[--n]=0;
        char *equal=strchr(line+2,'=');if(!equal)continue;*equal=0;
        NSString *key=[NSString stringWithUTF8String:line+2],*value=[NSString stringWithUTF8String:equal+1];if(key&&value)values[key]=value;
    }
    free(line);fclose(f);return values;
}
static MineDARecord *record(NSString *identifier,NSString *bsd) {
    MineDARecord *r=[[[MineDARecord alloc]init]autorelease];r->identity=[identifier copy];r->bsdName=[bsd copy];r->properties=[NSMutableDictionary new];return r;
}
static BOOL pseudo(NSString *kind) {
    static const char *names[]={"proc","sysfs","devpts","devtmpfs","cgroup","cgroup2","securityfs","debugfs","tracefs","pstore","efivarfs","bpf","mqueue","hugetlbfs","fusectl","configfs","binfmt_misc","nsfs","autofs"};
    const char *s=kind.UTF8String;for(unsigned i=0;i<sizeof(names)/sizeof(names[0]);i++)if(!strcmp(s,names[i]))return YES;return NO;
}
static MineDASnapshot *snapshot(void) {
    FILE *mounts=fopen("/proc/self/mountinfo","r");if(!mounts)return nil;
    DIR *blocks=opendir("/sys/class/block");if(!blocks){fclose(mounts);return nil;}
    NSMutableDictionary *records=[NSMutableDictionary dictionary],*byDevice=[NSMutableDictionary dictionary],*paths=[NSMutableDictionary dictionary];
    struct dirent *entry;BOOL blockError=NO;
    for(;;) {
        errno=0;entry=readdir(blocks);if(!entry){blockError=errno!=0;break;}
        if(entry->d_name[0]=='.')continue;
        NSString *name=[NSString stringWithUTF8String:entry->d_name];if(!name)continue;
        NSString *sys=[@"/sys/class/block" stringByAppendingPathComponent:name],*device=readText([sys stringByAppendingPathComponent:@"dev"]);
        struct stat st;if(!device.length){blockError=YES;break;}
        if(stat(sys.UTF8String,&st)){if(errno!=ENOENT&&errno!=ENOTDIR)blockError=YES;if(blockError)break;continue;}
        NSString *identifier=[NSString stringWithFormat:@"block:%@:%llu",device,(unsigned long long)st.st_ino];MineDARecord *r=record(identifier,name);
        r->properties[(id)kDADiskDescriptionMediaBSDNameKey]=name;
        r->properties[(id)kDADiskDescriptionMediaNameKey]=name;
        unsigned long long sectors=0;if(number(readText([sys stringByAppendingPathComponent:@"size"]),&sectors)&&sectors<=ULLONG_MAX/512)
            r->properties[(id)kDADiskDescriptionMediaSizeKey]=[NSNumber numberWithUnsignedLongLong:sectors*512];
        char *canonical=realpath(sys.UTF8String,NULL);NSString *node=canonical?[NSString stringWithUTF8String:canonical]:nil;free(canonical);
        NSString *removable=nil,*model=nil,*vendor=nil,*revision=nil;
        for(unsigned level=0;node.length&&level<6&&[node hasPrefix:@"/sys/"];level++,node=[node stringByDeletingLastPathComponent]) {
            if(!removable)removable=readText([node stringByAppendingPathComponent:@"removable"]);
            if(!vendor)vendor=readText([node stringByAppendingPathComponent:@"device/vendor"]);
            if(!revision)revision=readText([node stringByAppendingPathComponent:@"device/rev"]);
            if(!revision)revision=readText([node stringByAppendingPathComponent:@"firmware_rev"]);
            if(!model)model=readText([node stringByAppendingPathComponent:@"device/model"]);
            if(!model)model=readText([node stringByAppendingPathComponent:@"model"]);
        }
        if([removable isEqual:@"0"]||[removable isEqual:@"1"])r->properties[(id)kDADiskDescriptionMediaRemovableKey]=[NSNumber numberWithBool:[removable isEqual:@"1"]];
        if(model.length)r->properties[(id)kDADiskDescriptionDeviceModelKey]=model;
        NSDictionary *metadata=udev(device);NSString *kind=metadata[@"ID_FS_TYPE"],*label=udevLabel(metadata[@"ID_FS_LABEL_ENC"]);
        vendor=vendor.length?vendor:metadata[@"ID_VENDOR"];
        revision=revision.length?revision:metadata[@"ID_REVISION"];
        if(vendor.length)r->properties[(id)kDADiskDescriptionDeviceVendorKey]=vendor;
        if(revision.length)r->properties[(id)kDADiskDescriptionDeviceRevisionKey]=revision;
        if(kind.length)r->properties[(id)kDADiskDescriptionVolumeKindKey]=kind;
        if([metadata[@"ID_FS_USAGE"]isEqual:@"filesystem"]) {
            r->properties[(id)kDADiskDescriptionVolumeMountableKey]=@YES;
            NSString *uuidText=metadata[@"ID_FS_UUID"];
            if(uuidText.length) {
                // NSUUID is Mine's CFUUID implementation and parses only full UUIDs.
                NSUUID *uuid=[[NSUUID alloc]initWithUUIDString:uuidText];
                if(uuid)r->properties[(id)kDADiskDescriptionVolumeUUIDKey]=uuid;
                [uuid release];
            }
        }
        if(label.length)r->properties[(id)kDADiskDescriptionVolumeNameKey]=label;
        // Linux has no universal authoritative equivalent of IODeviceInternal.
        // Leave DeviceInternal absent rather than infer it from removability/bus.
        records[identifier]=r;byDevice[device]=identifier;
    }
    closedir(blocks);if(blockError){fclose(mounts);return nil;}char *line=NULL;size_t cap=0;ssize_t length;BOOL any=NO;
    while((length=getline(&line,&cap,mounts))>0) {
        char *save=NULL,*tokens[6];unsigned count=0;
        for(count=0;count<6;count++) { tokens[count]=strtok_r(count?NULL:line," \n",&save);if(!tokens[count])break; }
        if(count<6)continue;
        char *s=NULL;while((s=strtok_r(NULL," \n",&save))&&strcmp(s,"-")){}
        char *type=s?strtok_r(NULL," \n",&save):NULL,*source=type?strtok_r(NULL," \n",&save):NULL;
        if(!type||!source)continue;any=YES;
        NSString *mount=decodeMount(tokens[4]),*kind=[NSString stringWithUTF8String:type],*device=[NSString stringWithUTF8String:tokens[2]];
        if(!mount||!kind||!device||pseudo(kind))continue;
        struct stat st;if(stat(mount.UTF8String,&st)||!S_ISDIR(st.st_mode))continue;
        NSString *identifier=byDevice[device];MineDARecord *r=identifier?records[identifier]:nil;
        if(!r) { identifier=[NSString stringWithFormat:@"volume:%s:%s:%@",tokens[0],tokens[2],mount];r=record(identifier,nil);records[identifier]=r; }
        paths[mount]=identifier;
        // A physical filesystem can have Linux bind aliases. Keep one root
        // path for its disk description, but map every alias back to that disk.
        if(!r->mountPath || mount.length<r->mountPath.length) {
            [r->mountPath release];r->mountPath=[mount copy];
            r->properties[(id)kDADiskDescriptionVolumePathKey]=[NSURL fileURLWithPath:mount isDirectory:YES];
            r->properties[(id)kDADiskDescriptionVolumeKindKey]=kind;
            r->properties[(id)kDADiskDescriptionVolumeMountableKey]=@YES;
        }
    }
    BOOL failed=ferror(mounts);free(line);fclose(mounts);if(failed||!any)return nil;
    MineDASnapshot *result=[[[MineDASnapshot alloc]init]autorelease];result->records=[records copy];result->mounted=[paths copy];return result;
}

@class MineDASession,MineDASchedule;
@interface MineDADisk : NSObject {
@public MineDASession *session;MineDARecord *state;BOOL eventSnapshot;
}
@end
@interface MineDARegistration : NSObject {
@public unsigned kind;NSDictionary *match,*known;NSArray *watch;DADiskAppearedCallback diskCallback;DADiskDescriptionChangedCallback changeCallback;void *context;
}
@end
@implementation MineDARegistration
- (void)dealloc { [match release];[known release];[watch release];[super dealloc]; }
@end
@interface MineDASession : NSObject {
@public NSMutableArray *registrations,*schedules;BOOL scanning;
@private
    MineDASnapshot *pending;
}
- (void)scan:(MineDASchedule *)schedule;
- (void)discardPendingSnapshot;
@end
@interface MineDASchedule : NSObject {
@public __weak MineDASession *session;NSRunLoop *loop;NSString *mode;NSTimer *timer;BOOL active;
}
- (void)start;
- (void)stop;
- (void)tick:(NSTimer *)timer;
@end
@implementation MineDADisk
- (void)dealloc { [state release];[session release];[super dealloc]; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:MineDADisk.class]&&[state->identity isEqual:((MineDADisk *)other)->state->identity]; }
- (NSUInteger)hash { return state->identity.hash; }
@end
static MineDADisk *disk(MineDASession *session,MineDARecord *record,BOOL event) {
    MineDADisk *value=[[[MineDADisk alloc]init]autorelease];value->session=[session retain];value->state=[record retain];value->eventSnapshot=event;return value;
}
@implementation MineDASchedule
- (void)start {
    if(timer||!active)return;
    timer=[[NSTimer alloc]initWithFireDate:[NSDate distantPast] interval:.25 target:self selector:@selector(tick:) userInfo:nil repeats:YES];[loop addTimer:timer forMode:mode];
}
- (void)stop { active=NO;[timer invalidate];[timer release];timer=nil; }
- (void)tick:(NSTimer *)unused {
    (void)unused;MineDASession *owner=[session retain];if(!owner)return;
    @try { @autoreleasepool { [owner scan:self]; } } @finally { [owner release]; }
}
- (void)dealloc { [self stop];[loop release];[mode release];[super dealloc]; }
@end
static BOOL matches(MineDARecord *record,NSDictionary *match) {
    if(!record)return NO;
    for(id key in match) { id actual=record->properties[key];if(!actual||![actual isEqual:match[key]])return NO; }return YES;
}
static NSArray *changedKeys(NSDictionary *before,NSDictionary *after,NSArray *watch) {
    NSMutableArray *keys=[NSMutableArray array],*candidates=[NSMutableArray arrayWithArray:before.allKeys];
    for(id key in after)if(![candidates containsObject:key])[candidates addObject:key];
    for(id key in candidates)if((!watch||[watch containsObject:key])&&![before[key]isEqual:after[key]])[keys addObject:key];
    return keys;
}
static BOOL sameDiskRecords(NSDictionary *previous, NSDictionary *current) {
    if (!previous || previous.count != current.count) return NO;
    for (NSString *identity in current) {
        MineDARecord *old = previous[identity], *now = current[identity];
        if (!old || ![old->properties isEqualToDictionary:now->properties]) return NO;
    }
    return YES;
}
@interface MineDAEvent : NSObject {
@public MineDARegistration *registration;MineDARecord *record;NSArray *keys;
}
@end
@implementation MineDAEvent
- (void)dealloc { [registration release];[record release];[keys release];[super dealloc]; }
@end
static void addEvent(NSMutableArray *events,MineDARegistration *reg,MineDARecord *record,NSArray *keys) {
    MineDAEvent *event=[[[MineDAEvent alloc]init]autorelease];event->registration=[reg retain];event->record=[record retain];event->keys=[keys retain];[events addObject:event];
}
@implementation MineDASession
- (instancetype)init { if((self=[super init])){registrations=[NSMutableArray new];schedules=[NSMutableArray new];}return self; }
- (void)discardPendingSnapshot { [pending release]; pending = nil; }
- (void)scan:(MineDASchedule *)schedule {
    MineDASnapshot *current = nil;
    @synchronized(self) {
        if (scanning || !schedule->active) return;
        scanning = YES;
        current = pending;
        pending = nil;
    }
    if (!current) {
        // Reading mountinfo, sysfs and udev can block. Deliver changes on the
        // registered run loop, keeping the filesystem scan off its thread.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            @autoreleasepool {
                MineDASnapshot *found = nil;
                NSDictionary *previous = nil;
                BOOL unchanged = NO;
                @try {
                    @synchronized(self) {
                        MineDARegistration *first = registrations.firstObject;
                        if (first) previous = [first->known retain];
                    }
                    found = snapshot();
                    if (found) unchanged = sameDiskRecords(previous, found->records);
                }
                @finally {
                    @synchronized(self) {
                        // A registration added during the scan still needs its
                        // initial callbacks even if every device stayed put.
                        if (unchanged) for (MineDARegistration *reg in registrations) {
                            if (reg->known != previous) { unchanged = NO; break; }
                        }
                        if (found && schedule->active && !unchanged) {
                            pending = [found retain];
                            schedule->timer.fireDate = [NSDate date];
                        }
                        scanning = NO;
                    }
                    [previous release];
                }
            }
        });
        return;
    }
    @try {
    NSMutableArray *events=[NSMutableArray array];
    @synchronized(self) {
        if(!schedule->active)return;
        for(MineDARegistration *reg in registrations) {
            BOOL initial=!reg->known;NSDictionary *previous=reg->known;
            if(reg->kind==3) {
                for(id key in previous)if(!current->records[key]&&matches(previous[key],reg->match))addEvent(events,reg,previous[key],nil);
            } else for(id key in current->records) {
                MineDARecord *now=current->records[key],*old=previous[key];BOOL selected=matches(now,reg->match);
                if(reg->kind==1) { if(selected&&(!old||!matches(old,reg->match)))addEvent(events,reg,now,nil); }
                else if(!initial && (selected||matches(old,reg->match))) {
                    NSArray *keys=changedKeys(old?old->properties:@{},now->properties,reg->watch);if(keys.count)addEvent(events,reg,now,keys);
                }
            }
            [reg->known release];reg->known=[current->records retain];
        }
    }
    for(MineDAEvent *event in events) {
        @synchronized(self) { if(!schedule->active)break; }
        MineDADisk *value=disk(self,event->record,YES);MineDARegistration *reg=event->registration;
        if(reg->kind==2)reg->changeCallback((DADiskRef)value,(CFArrayRef)event->keys,reg->context);
        else reg->diskCallback((DADiskRef)value,reg->context);
    }
    } @finally {
        [current release];
        @synchronized(self) { scanning=NO; }
    }
}
- (void)dealloc { for(MineDASchedule *s in schedules)[s stop];[pending release];[schedules release];[registrations release];[super dealloc]; }
@end
static MineDASession *sessionValue(DASessionRef ref) { return [(id)ref isKindOfClass:MineDASession.class]?(MineDASession *)ref:nil; }
static MineDADisk *diskValue(DADiskRef ref) { return [(id)ref isKindOfClass:MineDADisk.class]?(MineDADisk *)ref:nil; }
DASessionRef DASessionCreate(CFAllocatorRef allocator) {
    if(allocator&&allocator!=kCFAllocatorSystemDefault)return NULL;
    @autoreleasepool { if(!snapshot())return NULL;return (DASessionRef)[[MineDASession alloc]init]; }
}
DADiskRef DADiskCreateFromVolumePath(CFAllocatorRef allocator,DASessionRef ref,CFURLRef url) {
    MineDASession *owner=sessionValue(ref);if(!owner||(allocator&&allocator!=kCFAllocatorSystemDefault)||![(id)url isKindOfClass:NSURL.class]||![(NSURL *)url isFileURL])return NULL;
    @autoreleasepool {
        int fd=open([(NSURL *)url path].UTF8String,O_RDONLY);if(fd<0)return NULL;struct statfs info;int status=fstatfs(fd,&info);close(fd);if(status||!info.f_mntonname[0])return NULL;
        MineDASnapshot *current=snapshot();NSString *mount=[NSString stringWithUTF8String:info.f_mntonname];MineDARecord *record=current?current->records[current->mounted[mount]]:nil;
        return record?(DADiskRef)[disk(owner,record,NO)retain]:NULL;
    }
}
DADiskRef DADiskCreateFromBSDName(CFAllocatorRef allocator, DASessionRef ref, const char *name) {
    MineDASession *owner = sessionValue(ref);
    if (!owner || (allocator && allocator != kCFAllocatorSystemDefault) || !name)
        return NULL;
    @autoreleasepool {
        NSString *bsdName = [NSString stringWithUTF8String:name];
        if ([bsdName hasPrefix:@"/dev/"])
            bsdName = [bsdName substringFromIndex:5];
        if (!bsdName.length || strchr(bsdName.UTF8String, '/'))
            return NULL;
        MineDASnapshot *current = snapshot();
        if (!current) return NULL;
        for (MineDARecord *candidate in [current->records allValues]) {
            if ([candidate->bsdName isEqualToString:bsdName])
                return (DADiskRef)[disk(owner, candidate, NO) retain];
        }
        return NULL;
    }
}
CFDictionaryRef DADiskCopyDescription(DADiskRef ref) {
    MineDADisk *value=diskValue(ref);if(!value)return NULL;
    @autoreleasepool {
        MineDARecord *record=value->state;
        if(!value->eventSnapshot){MineDASnapshot *current=snapshot();record=current?current->records[record->identity]:nil;}
        return record?(CFDictionaryRef)[record->properties copy]:NULL;
    }
}
const char *DADiskGetBSDName(DADiskRef ref) { MineDADisk *value=diskValue(ref);return value?value->state->bsdName.UTF8String:NULL; }
void DASessionScheduleWithRunLoop(DASessionRef ref,CFRunLoopRef loop,CFStringRef mode) {
    MineDASession *owner=sessionValue(ref);if(!owner||!loop||!mode)return;
    @synchronized(owner) {
        for(MineDASchedule *s in owner->schedules)if(s->loop==(id)loop&&[s->mode isEqual:(id)mode])return;
        MineDASchedule *s=[[[MineDASchedule alloc]init]autorelease];s->session=owner;s->loop=[(id)loop retain];s->mode=[(id)mode copy];s->active=YES;[owner->schedules addObject:s];if(owner->registrations.count)[s start];
    }
}
void DASessionUnscheduleFromRunLoop(DASessionRef ref,CFRunLoopRef loop,CFStringRef mode) {
    MineDASession *owner=sessionValue(ref);if(!owner)return;
    @synchronized(owner) {
        for(NSUInteger i=owner->schedules.count;i>0;i--) { MineDASchedule *s=owner->schedules[i-1];if(s->loop==(id)loop&&[s->mode isEqual:(id)mode]){[s stop];[owner->schedules removeObjectAtIndex:i-1];} }
        if (!owner->schedules.count) [owner discardPendingSnapshot];
    }
}
void DASessionSetDispatchQueue(DASessionRef ref, dispatch_queue_t queue) {
    (void)ref; (void)queue;
}
static void registerCallback(DASessionRef ref,CFDictionaryRef match,CFArrayRef watch,unsigned kind,DADiskAppearedCallback diskCallback,DADiskDescriptionChangedCallback change,void *context) {
    MineDASession *owner=sessionValue(ref);if(!owner||(!diskCallback&&!change)||(match&&![(id)match isKindOfClass:NSDictionary.class])||(watch&&![(id)watch isKindOfClass:NSArray.class]))return;
    @synchronized(owner) {
        MineDARegistration *r=[[[MineDARegistration alloc]init]autorelease];r->match=[(id)match copy];r->watch=[(id)watch copy];r->kind=kind;r->diskCallback=diskCallback;r->changeCallback=change;r->context=context;[owner->registrations addObject:r];
        for(MineDASchedule *s in owner->schedules){[s start];s->timer.fireDate=[NSDate distantPast];}
    }
}
void DARegisterDiskAppearedCallback(DASessionRef s,CFDictionaryRef match,DADiskAppearedCallback callback,void *context) { registerCallback(s,match,NULL,1,callback,NULL,context); }
void DARegisterDiskDisappearedCallback(DASessionRef s,CFDictionaryRef match,DADiskDisappearedCallback callback,void *context) { registerCallback(s,match,NULL,3,callback,NULL,context); }
void DARegisterDiskDescriptionChangedCallback(DASessionRef s,CFDictionaryRef match,CFArrayRef watch,DADiskDescriptionChangedCallback callback,void *context) { registerCallback(s,match,watch,2,NULL,callback,context); }

const CFStringRef kDADiskDescriptionDeviceRevisionKey = CFSTR("DADeviceRevision");
const CFStringRef kDADiskDescriptionDeviceVendorKey = CFSTR("DADeviceVendor");
const CFStringRef kDADiskDescriptionMediaBSDNameKey = CFSTR("DAMediaBSDName");
