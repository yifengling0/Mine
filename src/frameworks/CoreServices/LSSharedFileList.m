/* SPDX-License-Identifier: MIT -- own positional token and real XDG registration view. */
#import <Foundation/Foundation.h>
#include <CoreServices/LSSharedFileList.h>
#include <mine/login_items_abi.h>
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>
extern int mine_host_login_items_read(const char*,const char*,const char*,const char*,mine_login_item**,uint64_t*);
extern int mine_host_login_items_release(mine_login_item*,uint64_t);
extern int mine_host_login_items_insert(const char*,const char*,const char*,const char*,const char*,const char*,int,char**);
extern int mine_host_login_items_remove(const char*,const char*,const char*);
static const char firstPosition;
const LSSharedFileListItemRef kLSSharedFileListItemBeforeFirst=(LSSharedFileListItemRef)&firstPosition;
const CFStringRef kLSSharedFileListRecentApplicationItems=(CFStringRef)@"kLSSharedFileListRecentApplicationItems";
static NSString *const recentDomain=@"org.mine.LaunchServices.RecentApplications";
static const struct {char domain[32];} lastPosition={"Mine.LSSharedFileList.Last"};
const LSSharedFileListItemRef kLSSharedFileListItemLast=(LSSharedFileListItemRef)&lastPosition;
/* Private identifier representations consumed via exports. Native byte identity
 * remains unverified; these are not claimed Apple private string values. */
const CFStringRef kLSSharedFileListSessionLoginItems=(CFStringRef)@"kLSSharedFileListSessionLoginItems";
const CFStringRef kLSSharedFileListLoginItemHidden=(CFStringRef)@"kLSSharedFileListLoginItemHidden";
@interface MineLSSharedItem:NSObject { @public NSString *source,*target;int status;uint32_t flags;BOOL recent; }
@end
@implementation MineLSSharedItem
- (void)dealloc { [source release];[target release];[super dealloc]; }
@end
@interface MineLSSharedList:NSObject { @public NSString *home,*dirs,*desktop,*path;NSArray *items,*signature;uint32_t seed;BOOL recent; }
@end
@implementation MineLSSharedList
- (void)dealloc { [home release];[dirs release];[desktop release];[path release];[items release];[signature release];[super dealloc]; }
@end
static MineLSSharedList *listValue(LSSharedFileListRef value) {return [(id)value isKindOfClass:MineLSSharedList.class]?(id)value:nil;}
static MineLSSharedItem *itemValue(LSSharedFileListItemRef value) {
    if(value==kLSSharedFileListItemLast||value==kLSSharedFileListItemBeforeFirst)return nil;
    return [(id)value isKindOfClass:MineLSSharedItem.class]?(id)value:nil;
}
static NSUserDefaults *recentPreferences(void) {
    return [[[NSUserDefaults alloc] initWithSuiteName:recentDomain] autorelease];
}
static BOOL refreshRecent(MineLSSharedList *list) {
    NSDictionary *entries = [recentPreferences() persistentDomainForName:recentDomain];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *path in entries) {
        if ([path isKindOfClass:NSString.class] && path.isAbsolutePath && [entries[path] isKindOfClass:NSDate.class]) [paths addObject:path];
    }
    [paths sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult order = [entries[b] compare:entries[a]];
        return order == NSOrderedSame ? [a compare:b] : order;
    }];
    if ([paths isEqualToArray:list->signature]) return YES;
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:paths.count];
    for (NSString *path in paths) {
        MineLSSharedItem *item = [MineLSSharedItem new];
        item->recent = YES;
        item->source = [path copy];
        item->target = [path copy];
        item->flags = MINE_LOGIN_BUNDLE;
        [items addObject:item];
        [item release];
    }
    [list->signature release]; list->signature = [paths copy];
    [list->items release]; list->items = [items copy];
    if (!++list->seed) ++list->seed;
    return YES;
}
static BOOL refresh(MineLSSharedList *list) {
    if(list->recent)return refreshRecent(list);
    mine_login_item *rows=NULL;uint64_t count=0;
    int error=mine_host_login_items_read(list->home.UTF8String,list->dirs.UTF8String,list->desktop.UTF8String,list->path.UTF8String,&rows,&count);
    if(error){errno=error;return NO;}
    NSMutableArray *items=[NSMutableArray array],*signature=[NSMutableArray array];
    for(uint64_t i=0;i<count;i++) {
        NSString *source=[NSString stringWithUTF8String:rows[i].source_path];NSString *target=rows[i].target_path?[NSString stringWithUTF8String:rows[i].target_path]:nil;
        if(!source||(rows[i].target_path&&!target)){mine_host_login_items_release(rows,count);errno=EILSEQ;return NO;}
        MineLSSharedItem *item=[MineLSSharedItem new];item->source=[source copy];item->target=[target copy];item->status=rows[i].resolution_error;item->flags=rows[i].flags;[items addObject:item];[item release];
        [signature addObject:[NSArray arrayWithObjects:source,target?:(id)[NSNull null],[NSNumber numberWithInt:rows[i].resolution_error],[NSNumber numberWithUnsignedInt:rows[i].flags],nil]];
    }
    int released=mine_host_login_items_release(rows,count);if(released){errno=released;return NO;}
    if(!list->signature||![list->signature isEqualToArray:signature]){[list->signature release];list->signature=[signature copy];[list->items release];list->items=[items copy];if(!++list->seed)++list->seed;}
    return YES;
}
LSSharedFileListRef LSSharedFileListCreate(CFAllocatorRef allocator,CFStringRef type,CFTypeRef options) {
    if(allocator&&allocator!=kCFAllocatorSystemDefault&&allocator!=kCFAllocatorMalloc&&allocator!=kCFAllocatorMallocZone){errno=ENOTSUP;return NULL;}
    BOOL recent = [(id)type isEqual:(id)kLSSharedFileListRecentApplicationItems];
    if(options||![(id)type isKindOfClass:NSString.class]||(!recent&&![(id)type isEqual:(id)kLSSharedFileListSessionLoginItems])){errno=ENOTSUP;return NULL;}
    if(recent){MineLSSharedList *list=[MineLSSharedList new];list->recent=YES;refreshRecent(list);return (LSSharedFileListRef)list;}
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSString *home=[env objectForKey:@"XDG_CONFIG_HOME"];if(!home.length||![home hasPrefix:@"/"])home=[NSHomeDirectory() stringByAppendingPathComponent:@".config"];
    NSString *dirs=[env objectForKey:@"XDG_CONFIG_DIRS"];if(!dirs.length)dirs=@"/etc/xdg";
    NSString *desktop=[env objectForKey:@"XDG_CURRENT_DESKTOP"]?:@"",*path=[env objectForKey:@"PATH"]?:@"/usr/bin:/bin";
    if(!home){errno=EINVAL;return NULL;}
    MineLSSharedList *list=[MineLSSharedList new];list->home=[home copy];list->dirs=[dirs copy];list->desktop=[desktop copy];list->path=[path copy];
    if(!refresh(list)){[list release];return NULL;}return (LSSharedFileListRef)list;
}
CFArrayRef LSSharedFileListCopySnapshot(LSSharedFileListRef value,uint32_t *seed) {
    if(seed)*seed=0;MineLSSharedList *list=listValue(value);if(!list){errno=EINVAL;return NULL;}
    @synchronized(list){if(!refresh(list))return NULL;if(seed)*seed=list->seed;return (CFArrayRef)[list->items retain];}
}
CFTypeRef LSSharedFileListItemCopyProperty(LSSharedFileListItemRef value,CFStringRef property) {
    MineLSSharedItem *item=itemValue(value);
    if(!item||![(id)property isKindOfClass:NSString.class]){errno=EINVAL;return NULL;}
    if(![(id)property isEqual:(id)kLSSharedFileListLoginItemHidden]||!(item->flags&MINE_LOGIN_HIDDEN_KNOWN)){errno=ENOTSUP;return NULL;}
    return CFRetain(item->flags&MINE_LOGIN_HIDDEN?kCFBooleanTrue:kCFBooleanFalse);
}
static CFURLRef resolutionFailure(CFErrorRef *error,int code) {
    errno=code;if(error)*error=(CFErrorRef)[[NSError alloc]initWithDomain:NSPOSIXErrorDomain code:code userInfo:[NSDictionary dictionaryWithObject:@"This XDG record has no supported unique application target, or its target is unavailable."forKey:NSLocalizedDescriptionKey]];return NULL;
}
CFURLRef LSSharedFileListItemCopyResolvedURL(LSSharedFileListItemRef value,LSSharedFileListResolutionFlags flags,CFErrorRef *error) {
    if(error)*error=NULL;MineLSSharedItem *item=itemValue(value);if(!item)return resolutionFailure(error,EINVAL);
    if(flags & ~(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes))
        return resolutionFailure(error,ENOTSUP);
    if(item->status||!item->target)return resolutionFailure(error,item->status?:ENOTSUP);
    struct stat status;if(stat(item->target.UTF8String,&status))return resolutionFailure(error,errno);
    if(item->flags&MINE_LOGIN_BUNDLE) {
        if(!S_ISDIR(status.st_mode)||![NSFileManager.defaultManager isExecutableFileAtPath:[NSBundle bundleWithPath:item->target].executablePath])return resolutionFailure(error,EACCES);
    }else if(!S_ISREG(status.st_mode)||access(item->target.UTF8String,X_OK))return resolutionFailure(error,EACCES);
    return (CFURLRef)[[NSURL fileURLWithPath:item->target isDirectory:!!(item->flags&MINE_LOGIN_BUNDLE)]retain];
}
LSSharedFileListItemRef LSSharedFileListInsertItemURL(LSSharedFileListRef list,LSSharedFileListItemRef position,CFStringRef name,void *icon,CFURLRef url,CFDictionaryRef properties,CFArrayRef clear) {
    MineLSSharedList *model=listValue(list);
    if(!model||![(id)url isKindOfClass:NSURL.class]||![(NSURL*)url isFileURL]||
       (name&&![(id)name isKindOfClass:NSString.class])||
       (properties&&![(id)properties isKindOfClass:NSDictionary.class])||
       (clear&&![(id)clear isKindOfClass:NSArray.class])){errno=EINVAL;return NULL;}
    if (model->recent) {
        if (position != kLSSharedFileListItemBeforeFirst || icon || name || [(id)properties count] || [(id)clear count]) {
            errno = ENOTSUP; return NULL;
        }
        NSString *path = [(NSURL *)url path].stringByResolvingSymlinksInPath;
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        if (!path.isAbsolutePath || ![NSFileManager.defaultManager isExecutableFileAtPath:bundle.executablePath]) {
            errno = EINVAL; return NULL;
        }
        @synchronized(model) {
            NSUserDefaults *preferences = recentPreferences();
            [preferences setObject:[NSDate date] forKey:path];
            if (![preferences synchronize]) { errno=EIO;return NULL; }
            refreshRecent(model);
            for (MineLSSharedItem *item in model->items)
                if ([item->source isEqual:path]) return (LSSharedFileListItemRef)[item retain];
            errno=EIO;return NULL;
        }
    }
    // The actual consumer appends; XDG does not define arbitrary host ordering.
    if(position!=kLSSharedFileListItemLast||icon){errno=ENOTSUP;return NULL;}
    BOOL hidden=NO;
    for(id key in (NSDictionary*)properties) {
        if(![key isEqual:(id)kLSSharedFileListLoginItemHidden]){errno=ENOTSUP;return NULL;}
        CFTypeRef v=(CFTypeRef)[(NSDictionary*)properties objectForKey:key];
        if(CFGetTypeID(v)!=CFBooleanGetTypeID()){errno=EINVAL;return NULL;}
        hidden=CFBooleanGetValue((CFBooleanRef)v);
    }
    for(id key in (NSArray*)clear){if(![key isEqual:(id)kLSSharedFileListLoginItemHidden]){errno=ENOTSUP;return NULL;}hidden=NO;}
    char *created=NULL;int error;
    @synchronized(model){
        error=mine_host_login_items_insert(model->home.UTF8String,model->dirs.UTF8String,model->desktop.UTF8String,model->path.UTF8String,
            [(NSURL*)url path].fileSystemRepresentation,[(NSString*)name?:@"" UTF8String],hidden,&created);
        if(error){errno=error;return NULL;}
        NSString *source=[NSString stringWithUTF8String:created];free(created);
        if(!source){errno=EILSEQ;return NULL;}
        if(!refresh(model))return NULL;
        for(MineLSSharedItem *item in model->items)if([item->source isEqual:source])return (LSSharedFileListItemRef)[item retain];
        errno=EIO;return NULL;
    }
}
static int32_t mutationStatus(int error) {
    switch(error){case 0:return 0;case ENOENT:return -43;case EACCES:case EPERM:return -54;case EINVAL:return -50;case ENOMEM:return -108;case ENOTSUP:return -4;default:return -36;}
}
OSStatus LSSharedFileListItemResolve(LSSharedFileListItemRef item, LSSharedFileListResolutionFlags flags,
                                    CFURLRef *outputURL, FSRef *outputReference) {
    if (outputURL) *outputURL = NULL;
    CFURLRef url = LSSharedFileListItemCopyResolvedURL(item, flags, NULL);
    if (!url) return mutationStatus(errno);
    OSStatus status = 0;
    if (outputReference)
        status = FSPathMakeRef((const UInt8 *)[(NSURL *)url fileSystemRepresentation], outputReference, NULL);
    if (outputURL && status == 0) *outputURL = url;
    else CFRelease(url);
    return status;
}
int32_t LSSharedFileListItemRemove(LSSharedFileListRef list,LSSharedFileListItemRef item) {
    MineLSSharedList *model=listValue(list);MineLSSharedItem *entry=itemValue(item);
    if(!model||!entry){errno=EINVAL;return -50;}
    if (entry->recent || model->recent) {
        if (!entry->recent || !model->recent) { errno=EINVAL;return -50; }
        @synchronized(model) {
            NSUserDefaults *preferences = recentPreferences();
            [preferences removeObjectForKey:entry->source];
            if (![preferences synchronize]) {errno=EIO;return mutationStatus(errno);}
            refreshRecent(model);
            return 0;
        }
    }
    if(!(entry->flags&MINE_LOGIN_OWNED)){errno=ENOTSUP;return -4;}
    @synchronized(model){
        int error=mine_host_login_items_remove(model->home.UTF8String,entry->source.UTF8String,entry->target.UTF8String);
        if(error){errno=error;return mutationStatus(error);}
        if(!refresh(model))return mutationStatus(errno);
        return 0;
    }
}

/* LaunchServices bundle lookup. Mine resolves the running bundle from the loader
 * image list; other bundle identifiers have no registered store and return NULL. */
CFArrayRef LSCopyApplicationURLsForBundleIdentifier(CFStringRef identifier, CFErrorRef *error) {
    if (error) *error = NULL;
    if (![(id)identifier isKindOfClass:NSString.class]) {
        if (error)
            *error = (CFErrorRef)[[NSError alloc] initWithDomain:@"NSCocoaErrorDomain"
                                                             code:-10814
                                                         userInfo:nil];
        return NULL;
    }
    NSString *own = [[NSBundle mainBundle] bundleIdentifier];
    if (![own isKindOfClass:NSString.class] || ![own isEqualToString:(NSString *)identifier])
        return NULL;
    NSURL *bundle = [[NSBundle mainBundle] bundleURL];
    if (!bundle) return NULL;
    NSMutableArray *result = [NSMutableArray array];
    [result addObject:bundle];
    return (CFArrayRef)[result copy];
}
