/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSPanel.h>
@interface NSSavePanel : NSPanel
+ (NSSavePanel *)savePanel;
@property(nonatomic, copy) NSURL *directoryURL;
@property(nonatomic, copy) NSString *nameFieldStringValue, *prompt, *message;
@property(nonatomic, copy) NSArray<NSString *> *allowedFileTypes;
@property(nonatomic, retain) NSView *accessoryView;
@property(nonatomic) BOOL showsTagField;
@property(nonatomic, copy) NSArray<NSString *> *tagNames;
@property(nonatomic) BOOL canCreateDirectories, canSelectHiddenExtension, showsHiddenFiles,
    allowsOtherFileTypes;
@property(nonatomic, getter=isExtensionHidden) BOOL extensionHidden;
@property(readonly, copy) NSURL *URL;
- (NSModalResponse)runModal;
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))handler;
- (void)beginSheetModalForWindow:(NSWindow *)parent
               completionHandler:(void (^)(NSModalResponse))handler;
- (void)ok:(id)sender;
- (void)cancel:(id)sender;
@end
