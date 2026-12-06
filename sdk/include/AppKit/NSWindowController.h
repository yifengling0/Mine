/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSNib.h>
#import <AppKit/NSWindow.h>
@class NSStoryboard;
@interface NSWindowController : NSResponder
- (instancetype)initWithWindow:(NSWindow *)window;
- (instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithWindowNibName:(NSNibName)name;
- (instancetype)initWithWindowNibName:(NSNibName)name owner:(id)owner;
- (instancetype)initWithWindowNibPath:(NSString *)path owner:(id)owner;
@property(retain) NSWindow *window;
@property(retain) NSViewController *contentViewController;
@property(readonly, getter=isWindowLoaded) BOOL windowLoaded;
@property(readonly, copy) NSString *windowNibName, *windowNibPath;
@property(readonly, retain) NSStoryboard *storyboard;
@property(readonly, assign) id owner;
@property BOOL shouldCascadeWindows;
@property(copy) NSString *windowFrameAutosaveName;
@property(assign) id document;
@property BOOL shouldCloseDocument;
- (void)setDocumentEdited:(BOOL)dirtyFlag;
- (void)dismissController:(id)sender;
- (NSString *)windowTitleForDocumentDisplayName:(NSString *)displayName;
- (void)synchronizeWindowTitleWithDocumentName;
- (void)loadWindow;
- (void)windowWillLoad;
- (void)windowDidLoad;
- (void)showWindow:(id)sender;
- (void)close;
@end
