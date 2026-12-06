/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <CoreFoundation/CFPreferences.h>
#import <CoreServices/UTType.h>
#import <CoreServices/LaunchServices.h>
#include <mine/workspace_abi.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>
#include <dispatch/dispatch.h>
#include <QuickLook/QuickLook.h>
#include <dlfcn.h>

@implementation NSURL (MineFilePresentation)
- (id)mineResourceImageForKey:(NSString *)key finderLabel:(NSUInteger)label customIconData:(NSData *)icon {
    if ([key isEqual:NSURLLabelColorKey]) {
        static const unsigned char labels[][3] = {
            {0,0,0}, {142,142,147}, {52,199,89}, {175,82,222},
            {0,122,255}, {255,204,0}, {255,59,48}, {255,149,0}
        };
        if (!label || label >= sizeof(labels)/sizeof(labels[0])) return nil;
        return [NSColor colorWithSRGBRed:labels[label][0]/255.0 green:labels[label][1]/255.0
                                    blue:labels[label][2]/255.0 alpha:1.0];
    }
    if ([key isEqual:NSURLCustomIconKey] || [key isEqual:NSURLEffectiveIconKey]) {
        NSImage *custom = icon ? [[[NSImage alloc] initWithData:icon] autorelease] : nil;
        if (custom || [key isEqual:NSURLCustomIconKey]) return custom;
        return [NSWorkspace.sharedWorkspace iconForFile:self.path];
    }
    static CGImageRef (*thumbnail)(CFAllocatorRef, CFURLRef, CGSize, CFDictionaryRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *ql = dlopen("/System/Library/Frameworks/QuickLook.framework/Versions/A/QuickLook", RTLD_LAZY | RTLD_LOCAL);
        if (ql) thumbnail = (CGImageRef (*)(CFAllocatorRef,CFURLRef,CGSize,CFDictionaryRef))dlsym(ql, "QLThumbnailImageCreate");
    });
    if (!thumbnail) return nil;
    BOOL dictionary = [key isEqual:NSURLThumbnailDictionaryKey];
    CGFloat side = dictionary ? 1024.0 : 256.0;
    CGImageRef pixels = thumbnail(NULL, (CFURLRef)self, CGSizeMake(side,side), NULL);
    if (!pixels) return nil;
    NSImage *image = [[[NSImage alloc] initWithCGImage:pixels
        size:NSMakeSize(CGImageGetWidth(pixels), CGImageGetHeight(pixels))] autorelease];
    CGImageRelease(pixels);
    return dictionary && image ? @{NSThumbnail1024x1024SizeKey:image} : image;
}
@end


NSNotificationName const NSWorkspaceDidWakeNotification=@"NSWorkspaceDidWakeNotification";
NSNotificationName const NSWorkspaceDidLaunchApplicationNotification=@"NSWorkspaceDidLaunchApplicationNotification";
NSNotificationName const NSWorkspaceActiveSpaceDidChangeNotification=@"NSWorkspaceActiveSpaceDidChangeNotification";
NSNotificationName const NSWorkspaceSessionDidBecomeActiveNotification=@"NSWorkspaceSessionDidBecomeActiveNotification";
NSNotificationName const NSWorkspaceSessionDidResignActiveNotification=@"NSWorkspaceSessionDidResignActiveNotification";
NSNotificationName const NSWorkspaceDidRenameVolumeNotification=@"NSWorkspaceDidRenameVolumeNotification";
NSNotificationName const NSWorkspaceWillUnmountNotification=@"NSWorkspaceWillUnmountNotification";
NSString *const NSWorkspaceVolumeURLKey=@"NSWorkspaceVolumeURLKey";
NSString *const NSWorkspaceVolumeLocalizedNameKey=@"NSWorkspaceVolumeLocalizedNameKey";
NSString *const NSWorkspaceVolumeOldURLKey=@"NSWorkspaceVolumeOldURLKey";
NSString *const NSWorkspaceVolumeOldLocalizedNameKey=@"NSWorkspaceVolumeOldLocalizedNameKey";
static NSString *string(const char *s) { return s ? [NSString stringWithUTF8String:s] : nil; }
static BOOL accessibilityDisplayPreference(CFStringRef key) {
    return CFPreferencesGetAppBooleanValue(key, CFSTR("com.apple.universalaccess"), NULL);
}
static void releaseInfo(struct mine_workspace_info *info) {
    free(info->name);free(info->mime);free(info->filesystem);free(info->volume);
}
static NSDictionary *volumes(void) {
    struct mine_workspace_volume *rows=NULL;size_t count=0;
    if (mine_workspace_volumes(&rows,&count)) return nil;
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(size_t i=0;i<count;++i){
        NSString *path=[NSFileManager.defaultManager stringWithFileSystemRepresentation:rows[i].path length:strlen(rows[i].path)];
        if(path) {
            struct stat st;
            NSArray *identity = !stat(path.fileSystemRepresentation,&st) ? @[@(st.st_dev),@(st.st_ino)] : @[];
            result[path]=@{@"name":string(rows[i].name) ?: (path.lastPathComponent ?: path),@"flags":@(rows[i].flags),@"identity":identity};
        }
        free(rows[i].path);free(rows[i].name);
    }
    free(rows);return result;
}
static NSBundle *findInstalled(NSString *query,BOOL identifier, NSMutableOrderedSet *urls) {
    if(!query.length)return nil;
    NSFileManager *fm=NSFileManager.defaultManager;
    if(!identifier && query.isAbsolutePath){
        NSBundle *bundle=[NSBundle bundleWithPath:query];
        return [fm isExecutableFileAtPath:bundle.executablePath] ? bundle : nil;
    }
    for(NSString *dir in NSSearchPathForDirectoriesInDomains(NSApplicationDirectory,NSAllDomainsMask,YES)){
        for(NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]){
            if(![name.pathExtension isEqual:@"app"])continue;
            NSBundle *bundle=[NSBundle bundleWithPath:[dir stringByAppendingPathComponent:name]];
            BOOL matches=identifier ? [query isEqual:bundle.bundleIdentifier]
                : [query isEqual:name] || [query isEqual:name.stringByDeletingPathExtension]
                  || [query isEqual:[bundle objectForInfoDictionaryKey:@"CFBundleName"]];
            if(matches && [fm isExecutableFileAtPath:bundle.executablePath]) {
                if (!urls) return bundle;
                [urls addObject:bundle.bundleURL];
            }
        }
    }
    return nil;
}
@implementation NSWorkspace {
    NSNotificationCenter *_center;
    NSTimer *_poll;
    NSDictionary *_mounts;
    NSArray *_apps;
    BOOL _active;
    BOOL _snapshotInFlight;
    BOOL _retryVolumeSnapshot;
    void *_monitor;
    dispatch_source_t _spaceInput;
}
+ (NSWorkspace *)sharedWorkspace {
    static NSWorkspace *workspace;
    @synchronized(self){if(!workspace)workspace=[self new];return workspace;}
}
- (NSRunningApplication *)frontmostApplication {
    return NSApp.keyWindow ? NSRunningApplication.currentApplication : nil;
}
- (NSRunningApplication *)menuBarOwningApplication {
    return self.frontmostApplication;
}
- (void)noteFileSystemChanged:(NSString *)path {
    // Workspace file information is queried on demand. FSEvents observers
    // receive the underlying filesystem operation through their own streams.
    (void)path;
}
- (NSArray *)runningApplications { return [NSRunningApplication mineRunningApplications]; }
- (BOOL)isVoiceOverEnabled {
    return accessibilityDisplayPreference(CFSTR("voiceOverOnOffKey"));
}
- (BOOL)isSwitchControlEnabled {
    return accessibilityDisplayPreference(CFSTR("switchControlOnOffKey"));
}
- (BOOL)accessibilityDisplayShouldDifferentiateWithoutColor {
    return accessibilityDisplayPreference(CFSTR("differentiateWithoutColor"));
}
- (BOOL)accessibilityDisplayShouldIncreaseContrast {
    return accessibilityDisplayPreference(CFSTR("increaseContrast"));
}
- (BOOL)accessibilityDisplayShouldInvertColors {
    return accessibilityDisplayPreference(CFSTR("whiteOnBlack"));
}
- (BOOL)accessibilityDisplayShouldReduceMotion {
    return accessibilityDisplayPreference(CFSTR("reduceMotion"));
}
- (BOOL)accessibilityDisplayShouldReduceTransparency {
    return accessibilityDisplayPreference(CFSTR("reduceTransparency"));
}
static NSImage *workspaceFallbackIcon(BOOL directory) {
    NSString *name = directory ? NSImageNameFolder : NSImageNameMultipleDocuments;
    NSImage *icon = [[[NSImage imageNamed:name] copy] autorelease];
    icon.size = NSMakeSize(32, 32);
    return icon;
}
- (NSImage *)iconForFile:(NSString *)path {
    BOOL directory=NO;
    if(!path || ![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory])return nil;
    if(directory && [path.pathExtension isEqual:@"app"]){
        NSBundle *bundle=[NSBundle bundleWithPath:path];
        NSString *name=[bundle objectForInfoDictionaryKey:@"CFBundleIconFile"];
        NSImage *image=name ? [NSImage mineImageNamed:name inBundle:bundle] : nil;
        if(image)return [[image copy] autorelease];
    }
    void *bytes=NULL;size_t length=0;
    int status = mine_workspace_icon(path.fileSystemRepresentation, 0, &bytes, &length);
    if (status) return status == ENOTSUP ? workspaceFallbackIcon(directory) : nil;
    NSData *data=[NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    NSImage *image=[[[NSImage alloc] initWithData:data] autorelease];image.size=NSMakeSize(32,32);return image;
}
- (NSImage *)iconForFileType:(NSString *)type {
    if(!type.length)return nil;
    NSDictionary *types=@{@"public.folder":@"inode/directory",@"public.directory":@"inode/directory",
        @"public.movie":@"video/x-generic",@"public.audio":@"audio/x-generic",@"public.plain-text":@"text/plain"};
    NSString *mime=types[type];int contentType=1;
    if(!mime){mime=type;if([type rangeOfString:@"/"].location==NSNotFound){
        mime=[@"file" stringByAppendingPathExtension:type];contentType=2;
    }}
    void *bytes=NULL;size_t length=0;
    int status = mine_workspace_icon(mime.UTF8String, contentType, &bytes, &length);
    if (status) return status == ENOTSUP ? workspaceFallbackIcon([mime isEqualToString:@"inode/directory"]) : nil;
    NSData *data=[NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    NSImage *image=[[[NSImage alloc] initWithData:data] autorelease];image.size=NSMakeSize(32,32);return image;
}
- (NSString *)preferredFilenameExtensionForType:(NSString *)type {
    return [(NSString *)UTTypeCopyPreferredTagWithClass((CFStringRef)type,
                                                       kUTTagClassFilenameExtension) autorelease];
}
- (NSString *)absolutePathForAppBundleWithIdentifier:(NSString *)identifier {
    NSRunningApplication *running=[NSRunningApplication runningApplicationsWithBundleIdentifier:identifier].firstObject;
    return running.bundleURL.path ?: findInstalled(identifier,YES,nil).bundlePath;
}
- (NSArray<NSURL *> *)URLsForApplicationsWithBundleIdentifier:(NSString *)identifier {
    if (!identifier.length) return @[];
    NSMutableOrderedSet *urls = [NSMutableOrderedSet orderedSet];
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier]) {
        if (app.bundleURL) [urls addObject:app.bundleURL];
    }
    findInstalled(identifier, YES, urls);
    return urls.array;
}
- (NSURL *)URLForApplicationWithBundleIdentifier:(NSString *)identifier {
    NSString *path=[self absolutePathForAppBundleWithIdentifier:identifier];
    return path ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
}
- (NSURL *)URLForApplicationToOpenURL:(NSURL *)url {
    return [(NSURL *)LSCopyDefaultApplicationURLForURL((CFURLRef)url, kLSRolesAll, NULL) autorelease];
}
- (BOOL)isFilePackageAtPath:(NSString *)path {
    NSURL *url = path.length ? [NSURL fileURLWithPath:path] : nil;
    NSNumber *package = nil;
    return [url getResourceValue:&package forKey:NSURLIsPackageKey error:NULL] && package.boolValue;
}
- (NSString *)fullPathForApplication:(NSString *)name {
    for(NSRunningApplication *app in self.runningApplications)
        if([name isEqual:app.localizedName] || [name isEqual:app.bundleURL.lastPathComponent] ||
            [name isEqual:app.bundleURL.lastPathComponent.stringByDeletingPathExtension])return app.bundleURL.path;
    return findInstalled(name,NO,nil).bundlePath;
}
- (BOOL)unmountAndEjectDeviceAtPath:(NSString *)path {
    if (!path.length) return NO;
    NSTask *task=[[[NSTask alloc] init] autorelease];
    task.launchPath=@"/usr/bin/hdiutil";
    task.arguments=@[@"detach",path];
    task.standardOutput=NSFileHandle.fileHandleWithNullDevice;
    task.standardError=NSFileHandle.fileHandleWithNullDevice;
    if ([task launchAndReturnError:NULL]) {
        [task waitUntilExit];
        if (task.terminationStatus==0) return YES;
    }
    return mine_workspace_eject(path.fileSystemRepresentation,0)==0;
}
- (BOOL)openURL:(NSURL *)url { return url && !mine_workspace_open(url.absoluteURL.absoluteString.UTF8String); }
- (BOOL)openFile:(NSString *)path { return path && [self openURL:[NSURL fileURLWithPath:path]]; }
- (BOOL)mineReveal:(NSArray *)urls {
    if(!urls.count)return NO;
    const char **uris=calloc(urls.count,sizeof(*uris));BOOL valid=YES;
    for(NSUInteger i=0;i<urls.count;++i){
        NSURL *url=urls[i];
        if(!url.isFileURL || ![NSFileManager.defaultManager fileExistsAtPath:url.path]){valid=NO;break;}
        uris[i]=url.absoluteURL.absoluteString.UTF8String;
    }
    BOOL ok=valid && !mine_workspace_reveal(uris,urls.count);free(uris);return ok;
}
- (BOOL)selectFile:(NSString *)path inFileViewerRootedAtPath:(NSString *)root {
    NSString *selected=path.length ? path : root;
    return selected && [self mineReveal:@[[NSURL fileURLWithPath:selected]]];
}
- (void)activateFileViewerSelectingURLs:(NSArray *)urls { [self mineReveal:urls]; }
- (BOOL)performFileOperation:(NSString *)operation source:(NSString *)source
                destination:(NSString *)destination files:(NSArray *)files tag:(NSInteger *)tag {
    int status=[operation isEqual:NSWorkspaceRecycleOperation] ? 0 : ENOTSUP;
    if(!status && !source.length)status=EINVAL;
    for(NSString *file in files){
        if(status)break;
        status=mine_workspace_trash([source stringByAppendingPathComponent:file].fileSystemRepresentation);
    }
    if(tag)*tag=status;return !status;
}
- (NSArray *)mountedRemovableMedia {
    NSDictionary *all=volumes();NSMutableArray *paths=[NSMutableArray array];
    for(NSString *path in all)if([all[path][@"flags"] unsignedIntegerValue]&MINE_VOLUME_REMOVABLE)[paths addObject:path];
    return [[paths copy] autorelease];
}
- (NSArray *)mountedLocalVolumePaths {
    NSMutableArray *paths=[NSMutableArray arrayWithArray:volumes().allKeys];
    if(![paths containsObject:@"/"])[paths insertObject:@"/" atIndex:0];
    return [[paths copy] autorelease];
}
- (BOOL)getFileSystemInfoForPath:(NSString *)path isRemovable:(BOOL *)removable
                    isWritable:(BOOL *)writable isUnmountable:(BOOL *)unmountable
                   description:(NSString **)description type:(NSString **)type {
    struct mine_workspace_info info={};
    if(!path || mine_workspace_file(path.fileSystemRepresentation,&info))return NO;
    if(removable)*removable=!!(info.flags&MINE_VOLUME_REMOVABLE);
    if(writable)*writable=!!(info.flags&MINE_VOLUME_WRITABLE);
    if(unmountable)*unmountable=!!(info.flags&MINE_VOLUME_UNMOUNTABLE);
    if(description)*description=string(info.volume) ?: string(info.filesystem);
    if(type)*type=string(info.filesystem);releaseInfo(&info);return YES;
}
- (NSNotificationCenter *)notificationCenter {
    @synchronized(self){
        if(!_center){
            _center=[NSNotificationCenter new];_monitor=mine_workspace_monitor_open();
            _mounts=[volumes() copy];_apps=[self.runningApplications copy];
            _active=self.frontmostApplication!=nil;
            [self mineObserveSpaces];
            _poll=[[NSTimer timerWithTimeInterval:.25 target:self selector:@selector(minePoll:)
                userInfo:nil repeats:YES] retain];
            [NSRunLoop.mainRunLoop addTimer:_poll forMode:NSRunLoopCommonModes];
        }
        return _center;
    }
}
- (void)mineObserveSpaces {
    void *monitor=mine_workspace_spaces_open();
    if(!monitor)return;
    int fd=mine_workspace_spaces_fd(monitor);
    if(fd>=0)_spaceInput=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,fd,0,dispatch_get_main_queue());
    if(!_spaceInput){mine_workspace_spaces_close(monitor);return;}
    __weak NSWorkspace *weakSelf=self;
    dispatch_source_set_event_handler(_spaceInput,^{
        @autoreleasepool {
            [weakSelf mineDrainSpaces:fd];
        }
    });
    dispatch_source_set_cancel_handler(_spaceInput,^{mine_workspace_spaces_close(monitor);});
    dispatch_resume(_spaceInput);
}
- (void)mineDrainSpaces:(int)fd {
    uint64_t count=0;
    ssize_t result;
    do {result=read(fd,&count,sizeof(count));} while(result<0&&errno==EINTR);
    if(result!=sizeof(count))return;
    while(count--)
        [_center postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification object:self];
}
- (void)minePoll:(NSTimer *)timer {
    unsigned events=mine_workspace_monitor_poll(_monitor);
    if(events&MINE_WORKSPACE_SLEEP)[_center postNotificationName:NSWorkspaceWillSleepNotification object:self];
    if(events&MINE_WORKSPACE_WAKE)[_center postNotificationName:NSWorkspaceDidWakeNotification object:self];
    if(events&MINE_WORKSPACE_SHUTDOWN)[_center postNotificationName:NSWorkspaceWillPowerOffNotification object:self];
    if(events&MINE_WORKSPACE_SESSION_ACTIVE)
        [_center postNotificationName:NSWorkspaceSessionDidBecomeActiveNotification object:self];
    if(events&MINE_WORKSPACE_SESSION_INACTIVE)
        [_center postNotificationName:NSWorkspaceSessionDidResignActiveNotification object:self];
    char *unmountPath, *unmountName;
    while (!mine_workspace_monitor_take_unmount(_monitor,&unmountPath,&unmountName)) {
        NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:unmountPath length:strlen(unmountPath)];
        NSString *name = string(unmountName);
        free(unmountPath); free(unmountName);
        if (path) [_center postNotificationName:NSWorkspaceWillUnmountNotification object:self
            userInfo:@{NSWorkspaceVolumeURLKey:[NSURL fileURLWithPath:path isDirectory:YES],
                       NSWorkspaceVolumeLocalizedNameKey:name.length ? name : (path.lastPathComponent ?: path)}];
    }
    // GVolumeMonitor belongs to the desktop main context. Its change signals
    // eliminate the idle mount-table scan while keeping real updates there.
    if (!(events & MINE_WORKSPACE_VOLUMES_UNCHANGED) || !_mounts || _retryVolumeSnapshot) {
        NSDictionary *mounts = volumes();
        _retryVolumeSnapshot = !mounts;
        if (mounts && ![mounts isEqualToDictionary:_mounts]) [self mineUpdateMounts:mounts];
    }
    if (!_snapshotInFlight) {
        _snapshotInFlight = YES;
        NSArray *previousApps = _apps;
        // Keep at most one /proc walk in flight, irrespective of the timer cadence.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            @autoreleasepool {
                NSArray *apps = self.runningApplications;
                NSArray *changedApps = [apps isEqualToArray:previousApps] ? nil : apps;
                [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
                    @try {
                        if (changedApps) [self mineUpdateApplications:changedApps];
                    } @finally {
                        _snapshotInFlight = NO;
                    }
                }];
            }
        });
    }
    BOOL active=self.frontmostApplication!=nil;
    if(active && !_active)[_center postNotificationName:NSWorkspaceDidActivateApplicationNotification object:self
        userInfo:@{NSWorkspaceApplicationKey:self.frontmostApplication}];
    _active=active;
}
- (void)mineUpdateMounts:(NSDictionary *)mounts {
    NSMutableSet *renamed = [NSMutableSet set];
    for (NSString *path in mounts) {
        NSDictionary *volume = mounts[path];
        NSString *oldPath = _mounts[path] ? path : nil;
        if (!oldPath && [volume[@"identity"] count]) {
            for (NSString *candidate in _mounts) {
                if (mounts[candidate] || [renamed containsObject:candidate] || ![volume[@"identity"] isEqual:_mounts[candidate][@"identity"]]) continue;
                if (oldPath) { oldPath = nil; break; } // Multiple bind mounts make the move ambiguous.
                oldPath = candidate;
            }
        }
        if (!oldPath) continue;
        NSDictionary *oldVolume = _mounts[oldPath];
        if (![oldPath isEqual:path] || ![oldVolume[@"name"] isEqual:volume[@"name"]]) {
            [renamed addObject:oldPath]; [renamed addObject:path];
            [_center postNotificationName:NSWorkspaceDidRenameVolumeNotification object:self
                userInfo:@{NSWorkspaceVolumeURLKey:[NSURL fileURLWithPath:path isDirectory:YES],
                           NSWorkspaceVolumeLocalizedNameKey:volume[@"name"],
                           NSWorkspaceVolumeOldURLKey:[NSURL fileURLWithPath:oldPath isDirectory:YES],
                           NSWorkspaceVolumeOldLocalizedNameKey:oldVolume[@"name"]}];
        }
    }
    for(NSString *path in mounts)if(!_mounts[path] && ![renamed containsObject:path])[_center postNotificationName:NSWorkspaceDidMountNotification
        object:self userInfo:@{NSWorkspaceVolumeURLKey:[NSURL fileURLWithPath:path isDirectory:YES],
        NSWorkspaceVolumeLocalizedNameKey:mounts[path][@"name"]}];
    for(NSString *path in _mounts)if(!mounts[path] && ![renamed containsObject:path])[_center postNotificationName:NSWorkspaceDidUnmountNotification
        object:self userInfo:@{NSWorkspaceVolumeURLKey:[NSURL fileURLWithPath:path isDirectory:YES],
        NSWorkspaceVolumeLocalizedNameKey:_mounts[path][@"name"]}];
    [_mounts release];_mounts=[mounts copy];
}
- (void)mineUpdateApplications:(NSArray *)apps {
    for(NSRunningApplication *old in _apps)if(![apps containsObject:old] && old.terminated)[_center postNotificationName:NSWorkspaceDidTerminateApplicationNotification
        object:self userInfo:@{NSWorkspaceApplicationKey:old}];
    for(NSRunningApplication *app in apps)if(![_apps containsObject:app])[_center postNotificationName:NSWorkspaceDidLaunchApplicationNotification
        object:self userInfo:@{NSWorkspaceApplicationKey:app}];
    [_apps release];_apps=[apps copy];
}
- (void)dealloc {
    if(_spaceInput){dispatch_source_cancel(_spaceInput);dispatch_release(_spaceInput);}
    [_poll invalidate];[_poll release];if(_monitor)mine_workspace_monitor_close(_monitor);
    [_center release];[_mounts release];[_apps release];[super dealloc];
}
@end

#include "NSWorkspaceOpen.inc"
