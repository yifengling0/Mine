/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/AppKit.h>
#import <Foundation/NSExtensionContext.h>

typedef NS_ENUM(NSUInteger, FIMenuKind) {
    FIMenuKindContextualMenuForItems = 0,
    FIMenuKindContextualMenuForContainer = 1,
    FIMenuKindContextualMenuForSidebar = 2,
    FIMenuKindToolbarItemMenu = 3,
};

@interface FIFinderSyncController : NSExtensionContext
+ (instancetype)defaultController;
+ (BOOL)isExtensionEnabled;
@property(copy) NSSet<NSURL *> *directoryURLs;
- (NSURL *)targetedURL;
- (NSArray<NSURL *> *)selectedItemURLs;
- (void)setBadgeImage:(NSImage *)image label:(NSString *)label forBadgeIdentifier:(NSString *)identifier;
- (void)setBadgeIdentifier:(NSString *)identifier forURL:(NSURL *)url;
@end

@protocol FIFinderSync <NSObject>
@optional
- (NSMenu *)menuForMenuKind:(FIMenuKind)menuKind;
- (void)beginObservingDirectoryAtURL:(NSURL *)url;
- (void)endObservingDirectoryAtURL:(NSURL *)url;
- (void)requestBadgeIdentifierForURL:(NSURL *)url;
@property(readonly, copy) NSString *toolbarItemName, *toolbarItemToolTip;
@property(readonly, copy) NSImage *toolbarItemImage;
@end

@interface FIFinderSync : NSObject <FIFinderSync, NSExtensionRequestHandling>
@end
