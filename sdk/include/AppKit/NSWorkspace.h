/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/NSAppKitConstants.h>
#import <AppKit/NSRunningApplication.h>
#include <mach-o/loader.h>
@class NSAppleEventDescriptor;
typedef NSUInteger NSWorkspaceLaunchOptions;
enum {
    NSWorkspaceLaunchAndPrint=0x2, NSWorkspaceLaunchWithErrorPresentation=0x40,
    NSWorkspaceLaunchInhibitingBackgroundOnly=0x80, NSWorkspaceLaunchWithoutAddingToRecents=0x100,
    NSWorkspaceLaunchWithoutActivation=0x200, NSWorkspaceLaunchAsync=0x10000,
    NSWorkspaceLaunchNewInstance=0x80000, NSWorkspaceLaunchAndHide=0x100000,
    NSWorkspaceLaunchAndHideOthers=0x200000, NSWorkspaceLaunchDefault=NSWorkspaceLaunchAsync
};
typedef NSString *NSWorkspaceLaunchConfigurationKey;
FOUNDATION_EXPORT NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationEnvironment;
FOUNDATION_EXPORT NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationAppleEvent;
FOUNDATION_EXPORT NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationArchitecture;
@interface NSWorkspaceOpenConfiguration : NSObject <NSCopying>
+ (instancetype)configuration;
@property BOOL activates, addsToRecentItems, allowsRunningApplicationSubstitution, createsNewApplicationInstance;
@property BOOL hides, hidesOthers, promptsUserIfNeeded;
@property cpu_type_t architecture;
@property(copy) NSArray<NSString *> *arguments;
@property(copy) NSDictionary<NSString *, NSString *> *environment;
@property(copy) NSAppleEventDescriptor *appleEvent;
@end
@class NSImage;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceDidWakeNotification;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceDidLaunchApplicationNotification;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceActiveSpaceDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceSessionDidBecomeActiveNotification;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceSessionDidResignActiveNotification;
FOUNDATION_EXPORT NSString *const NSWorkspaceVolumeURLKey;
FOUNDATION_EXPORT NSString *const NSWorkspaceVolumeLocalizedNameKey;
FOUNDATION_EXPORT NSNotificationName const NSWorkspaceDidRenameVolumeNotification, NSWorkspaceWillUnmountNotification;
FOUNDATION_EXPORT NSString *const NSWorkspaceVolumeOldURLKey, *const NSWorkspaceVolumeOldLocalizedNameKey;
@interface NSWorkspace : NSObject
+ (NSWorkspace *)sharedWorkspace;
@property(readonly,retain) NSNotificationCenter *notificationCenter;
@property(readonly,copy) NSArray<NSRunningApplication *> *runningApplications;
@property(readonly,retain) NSRunningApplication *frontmostApplication;
@property(readonly,retain) NSRunningApplication *menuBarOwningApplication;
@property(readonly,getter=isVoiceOverEnabled) BOOL voiceOverEnabled;
@property(readonly,getter=isSwitchControlEnabled) BOOL switchControlEnabled;
@property(readonly) BOOL accessibilityDisplayShouldDifferentiateWithoutColor;
@property(readonly) BOOL accessibilityDisplayShouldIncreaseContrast;
@property(readonly) BOOL accessibilityDisplayShouldInvertColors;
@property(readonly) BOOL accessibilityDisplayShouldReduceMotion;
@property(readonly) BOOL accessibilityDisplayShouldReduceTransparency;
- (NSString *)fullPathForApplication:(NSString *)name;
- (NSString *)absolutePathForAppBundleWithIdentifier:(NSString *)identifier;
- (NSURL *)URLForApplicationWithBundleIdentifier:(NSString *)identifier;
- (NSArray<NSURL *> *)URLsForApplicationsWithBundleIdentifier:(NSString *)identifier;
- (NSURL *)URLForApplicationToOpenURL:(NSURL *)url;
- (BOOL)isFilePackageAtPath:(NSString *)path;
- (NSImage *)iconForFile:(NSString *)path;
- (NSImage *)iconForFileType:(NSString *)type;
- (NSString *)preferredFilenameExtensionForType:(NSString *)type;
- (BOOL)unmountAndEjectDeviceAtPath:(NSString *)path;
- (BOOL)openURL:(NSURL *)url;
- (BOOL)openFile:(NSString *)path;
- (void)noteFileSystemChanged:(NSString *)path;
- (BOOL)selectFile:(NSString *)path inFileViewerRootedAtPath:(NSString *)root;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)urls;
- (BOOL)performFileOperation:(NSString *)operation source:(NSString *)source
                destination:(NSString *)destination files:(NSArray<NSString *> *)files tag:(NSInteger *)tag;
- (NSArray<NSString *> *)mountedRemovableMedia;
- (NSArray<NSString *> *)mountedLocalVolumePaths;
- (BOOL)getFileSystemInfoForPath:(NSString *)path isRemovable:(BOOL *)removable
                    isWritable:(BOOL *)writable isUnmountable:(BOOL *)unmountable
                   description:(NSString **)description type:(NSString **)type;
@end

@interface NSWorkspace (MineConfiguredLaunch)
- (NSRunningApplication *)launchApplicationAtURL:(NSURL *)url options:(NSWorkspaceLaunchOptions)options
                                  configuration:(NSDictionary *)configuration error:(NSError **)error;
- (void)openApplicationAtURL:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *app, NSError *error))completionHandler;
@end
