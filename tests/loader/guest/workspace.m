/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <CoreServices/LaunchServices.h>
#import <CoreServices/UTType.h>
#import <CoreFoundation/CFPreferences.h>
#include <string.h>
int main(int argc,char **argv) {
    @autoreleasepool {
        NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
        CHECK(workspace==NSWorkspace.sharedWorkspace);
        CHECK(workspace.notificationCenter!=NSNotificationCenter.defaultCenter);
        CHECK(![workspace absolutePathForAppBundleWithIdentifier:@"org.mine.nonexistent.workspace"]);
        CHECK(![workspace openURL:nil] && ![workspace selectFile:@"/mine-nonexistent-72312" inFileViewerRootedAtPath:nil]);
        NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm=NSFileManager.defaultManager;
        CHECK([fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
        @try {
            NSString *file=[folder stringByAppendingPathComponent:@"readme.txt"];
            CHECK([@"Mine workspace\n" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            BOOL removable=YES,writable=NO,unmountable=YES;NSString *description=nil,*type=nil;
            CHECK([workspace getFileSystemInfoForPath:folder isRemovable:&removable isWritable:&writable
                isUnmountable:&unmountable description:&description type:&type]);
            CHECK(writable && type.length && description.length);
            CHECK(![workspace getFileSystemInfoForPath:[folder stringByAppendingPathComponent:@"missing"]
                isRemovable:NULL isWritable:NULL isUnmountable:NULL description:NULL type:NULL]);
            CHECK([[workspace mountedLocalVolumePaths] containsObject:@"/"]);
            NSString *app=[folder stringByAppendingPathComponent:@"WorkspaceProbe.app"];
            NSString *contents=[app stringByAppendingPathComponent:@"Contents"];
            NSString *macos=[contents stringByAppendingPathComponent:@"MacOS"];
            CHECK([fm createDirectoryAtPath:macos withIntermediateDirectories:YES attributes:nil error:NULL]);
            NSString *identifier = [@"org.mine.workspace-" stringByAppendingString:NSUUID.UUID.UUIDString];
            NSString *scheme = [@"mine-workspace-" stringByAppendingString:NSUUID.UUID.UUIDString.lowercaseString];
            NSString *archiveType = [@"org.mine.archive-" stringByAppendingString:NSUUID.UUID.UUIDString.lowercaseString];
            NSDictionary *info=@{@"CFBundleIdentifier":identifier,@"CFBundleName":@"WorkspaceProbe",@"CFBundleExecutable":@"probe",
                @"CFBundlePackageType":@"APPL",
                @"CFBundleDocumentTypes":@[@{@"LSItemContentTypes":@[archiveType, @"com.pkware.zip-archive"],
                                             @"CFBundleTypeRole":@"Viewer", @"LSHandlerRank":@"Owner"}],
                @"CFBundleURLTypes":@[@{@"CFBundleURLSchemes":@[scheme]}]};
            CHECK([info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES]);
            NSString *exe=[macos stringByAppendingPathComponent:@"probe"];
            CHECK([@"#!/bin/sh\nexit 0\n" writeToFile:exe atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            CHECK([fm setAttributes:@{NSFilePosixPermissions:@(0755)} ofItemAtPath:exe error:NULL]);
            CHECK([[workspace fullPathForApplication:app] isEqual:app]);
            @try {
                NSURL *appURL = [NSURL fileURLWithPath:app isDirectory:YES];
                OSStatus status = LSRegisterURL((CFURLRef)appURL, true);
                if (status != 0) {
                    NSBundle *bundle = [NSBundle bundleWithPath:app];
                    fprintf(stderr, "LSRegisterURL: %d, executable: %d, bundle: %d\n", (int)status,
                            [fm isExecutableFileAtPath:exe], bundle.bundleIdentifier.length != 0);
                }
                CHECK(status == 0);
                CHECK([workspace isFilePackageAtPath:app]);
                CHECK(![workspace isFilePackageAtPath:folder]);
                CFArrayRef handlers = LSCopyAllRoleHandlersForContentType((CFStringRef)archiveType, kLSRolesAll);
                CHECK([(NSArray *)handlers containsObject:identifier]);
                CFRelease(handlers);
                CHECK(!LSCopyDefaultRoleHandlerForContentType((CFStringRef)archiveType, kLSRolesEditor));
                CHECK(LSSetDefaultRoleHandlerForContentType((CFStringRef)archiveType, kLSRolesViewer, (CFStringRef)identifier) == 0);
                CFStringRef choice = LSCopyDefaultRoleHandlerForContentType((CFStringRef)archiveType, kLSRolesViewer);
                CHECK([(NSString *)choice isEqual:identifier]);
                CFRelease(choice);
                CHECK(LSSetDefaultHandlerForURLScheme((CFStringRef)scheme, (CFStringRef)identifier) == 0);
                choice = LSCopyDefaultHandlerForURLScheme((CFStringRef)scheme);
                CHECK([(NSString *)choice isEqual:identifier]);
                CFRelease(choice);
                NSURL *target = [NSURL URLWithString:[scheme stringByAppendingString:@"://example/path"]];
                CHECK([[[workspace URLForApplicationToOpenURL:target] path] isEqual:app]);
                CFStringRef zip = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, CFSTR("zip"), NULL);
                CHECK(UTTypeEqual(zip, CFSTR("com.pkware.zip-archive")) && UTTypeConformsTo(zip, CFSTR("public.archive")));
                CFRelease(zip);
            } @finally {
                CFStringRef apps = CFSTR("org.mine.launchservices.applications");
                CFStringRef handlers = CFSTR("org.mine.launchservices.handlers");
                NSString *roleKey = [@"content.2." stringByAppendingString:archiveType];
                CFPreferencesSetAppValue((CFStringRef)roleKey, NULL, handlers);
                CFPreferencesSetAppValue((CFStringRef)[@"scheme." stringByAppendingString:scheme], NULL, handlers);
                CFPreferencesSetAppValue((CFStringRef)identifier, NULL, apps);
                CFPreferencesAppSynchronize(handlers);
                CFPreferencesAppSynchronize(apps);
            }
            if(argc>1 && !strcmp(argv[1],"desktop")){
                NSImage *icon=[workspace iconForFile:file];
                CHECK(icon.valid && NSEqualSizes(icon.size,NSMakeSize(32,32)));
                CHECK([workspace iconForFileType:@"mp3"].valid);
                __block unsigned notices=0;
                NSArray *names=@[NSWorkspaceWillSleepNotification,NSWorkspaceDidWakeNotification,
                    NSWorkspaceWillPowerOffNotification,NSWorkspaceSessionDidResignActiveNotification,
                    NSWorkspaceSessionDidBecomeActiveNotification];
                NSMutableArray *tokens=[NSMutableArray array];
                for(NSUInteger i=0;i<names.count;++i){
                    id token=[workspace.notificationCenter addObserverForName:names[i] object:workspace queue:nil usingBlock:^(NSNotification *n){
                        CHECK(NSThread.isMainThread);
                        CHECK(!(notices & (1u<<i)));
                        notices |= 1u<<i;
                        if (i == 3) {
                            puts("workspace:session-inactive");
                            fflush(stdout);
                        }
                        if (i == 4) CHECK(notices & (1u<<3));
                    }];[tokens addObject:token];
                }
                printf("ready:%s\n",[NSURL fileURLWithPath:file].absoluteString.UTF8String);fflush(stdout);
                NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:8];
                while(notices!=31 && limit.timeIntervalSinceNow>0)
                    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:limit];
                CHECK(notices==31);
                CHECK([workspace selectFile:file inFileViewerRootedAtPath:nil]);
                CHECK([workspace openURL:[NSURL URLWithString:@"mine-workspace-probe:///media"]]);
                NSString *trash=[folder stringByAppendingPathComponent:@"trash.txt"];
                CHECK([@"Trash probe\n" writeToFile:trash atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
                NSInteger tag=-1;
                CHECK([workspace performFileOperation:NSWorkspaceRecycleOperation source:folder destination:nil files:@[@"trash.txt"] tag:&tag]);
                CHECK(tag==0 && ![fm fileExistsAtPath:trash] && [fm fileExistsAtPath:file]);
                for(id token in tokens)[workspace.notificationCenter removeObserver:token];
            }
        } @finally { [fm removeItemAtPath:folder error:NULL]; }
    }
    puts("workspace:volume metadata application lookup and desktop service contracts");return 0;
}
