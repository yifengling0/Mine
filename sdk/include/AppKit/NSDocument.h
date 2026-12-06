/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSWindowController.h>
typedef NSUInteger NSDocumentChangeType;
enum { NSChangeDone=0,NSChangeUndone=1,NSChangeCleared=2,NSChangeReadOtherContents=3,
       NSChangeAutosaved=4,NSChangeRedone=5,NSChangeDiscardable=256 };
typedef NSUInteger NSSaveOperationType;
enum { NSSaveOperation=0,NSSaveAsOperation=1,NSSaveToOperation=2,NSAutosaveOperation=3,
       NSAutosaveInPlaceOperation=4,NSAutosaveElsewhereOperation=5 };
@class NSUndoManager, NSPrintInfo;
@interface NSDocument : NSObject
- (instancetype)initWithType:(NSString *)type error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error;
- (instancetype)initForURL:(nullable NSURL *)url withContentsOfURL:(NSURL *)contentsURL
                   ofType:(NSString *)type error:(NSError **)error;
@property(nonatomic,copy) NSURL *fileURL;
@property(copy, nullable) NSDate *fileModificationDate;
@property(copy, nullable) NSURL *autosavedContentsFileURL;
@property(copy) NSString *fileType,*displayName;
@property(retain) NSUndoManager *undoManager;
@property(copy) NSPrintInfo *printInfo;
@property BOOL hasUndoManager;
@property(readonly,getter=isDocumentEdited) BOOL documentEdited;
@property(readonly,copy) NSArray<NSWindowController *> *windowControllers;
- (void)addWindowController:(NSWindowController *)controller;
- (void)removeWindowController:(NSWindowController *)controller;
- (void)makeWindowControllers;
- (void)windowControllerWillLoadNib:(NSWindowController *)controller;
- (void)windowControllerDidLoadNib:(NSWindowController *)controller;
- (NSString *)windowNibName;
- (void)showWindows;
- (void)close;
@property(readonly,retain) NSWindow *windowForSheet;
- (void)canCloseDocumentWithDelegate:(id)delegate shouldCloseSelector:(SEL)selector contextInfo:(void *)context;
- (void)saveDocumentWithDelegate:(id)delegate didSaveSelector:(SEL)selector contextInfo:(void *)context;
- (void)updateChangeCount:(NSDocumentChangeType)change;
- (NSData *)dataOfType:(NSString *)type error:(NSError **)error;
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)type error:(NSError **)error;
- (BOOL)readFromURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error;
- (BOOL)revertToContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error;
- (void)saveToURL:(NSURL *)url ofType:(NSString *)type forSaveOperation:(NSSaveOperationType)operation
    completionHandler:(void (^)(NSError *))completion;
@end
