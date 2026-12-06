/* SPDX-License-Identifier: MIT */
#import <AppKit/NSDocumentController.h>
#import <AppKit/AppKit.h>
#import <Foundation/NSUserDefaults.h>
#import <CoreServices/UTType.h>
#include <objc/message.h>

static NSString *const recentKey = @"org.mine.AppKit.recentDocumentURLs";
static NSDocumentController *shared;
static NSError *unsupportedDocumentOperation(NSInteger code,NSURL *url,NSString *description);
static NSArray *documentTypeDeclarations(void) {
    id declarations=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"];
    return [declarations isKindOfClass:NSArray.class] ? declarations : @[];
}
@implementation NSDocumentController {
    NSMutableArray<NSDocument *> *_documents;
    NSTimeInterval _autosavingDelay;
}
- (NSError *)willPresentError:(NSError *)error { return error; }
- (BOOL)presentError:(NSError *)error {
    return [NSApplication.sharedApplication presentError:[self willPresentError:error]];
}
- (instancetype)init {
    if ((self = [super init])) {
        _documents=[NSMutableArray new];
        @synchronized(NSDocumentController.class) {
            if (!shared)
                shared = [self retain];
        }
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self init];
}
+ (NSDocumentController *)sharedDocumentController {
    @synchronized(NSDocumentController.class) {
        if (!shared)
            [[self new] release];
        return shared;
    }
}
- (void)dealloc { [_documents release]; [super dealloc]; }
- (NSArray *)documents {
    @synchronized(self) { return [[_documents copy] autorelease]; }
}
- (void)addDocument:(NSDocument *)document {
    @synchronized(self) {
        if (document && [_documents indexOfObjectIdenticalTo:document]==NSNotFound) [_documents addObject:document];
    }
}
- (void)removeDocument:(NSDocument *)document {
    @synchronized(self) { [_documents removeObjectIdenticalTo:document]; }
}
- (NSDocument *)documentForWindow:(NSWindow *)window {
    return window.windowController.document;
}
- (NSDocument *)currentDocument {
    return NSApp.isActive ? [self documentForWindow:NSApp.mainWindow] : nil;
}
- (NSDocument *)documentForURL:(NSURL *)url {
    if (!url) return nil;
    NSURL *target=url.standardizedURL;
    for (NSDocument *document in self.documents)
        if ([document.fileURL.standardizedURL isEqual:target]) return document;
    return nil;
}
- (Class)documentClassForType:(NSString *)typeName {
    if (!typeName.length) return Nil;
    Class fallback=Nil;
    NSString *fallbackIdentifier=nil;
    for (NSDictionary *entry in documentTypeDeclarations()) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        if ([entry[@"CFBundleTypeRole"] isEqual:@"None"]) continue;
        NSString *className=entry[@"NSDocumentClass"];
        if (![className isKindOfClass:NSString.class] || !className.length) continue;
        Class documentClass=NSClassFromString(className);
        if (!documentClass) continue;
        NSArray *identifiers=entry[@"LSItemContentTypes"];
        if ([identifiers isKindOfClass:NSArray.class] && identifiers.count) {
            for (NSString *identifier in identifiers) {
                if (![identifier isKindOfClass:NSString.class]) continue;
                if (UTTypeEqual((CFStringRef)identifier,(CFStringRef)typeName)) return documentClass;
                if (UTTypeConformsTo((CFStringRef)typeName,(CFStringRef)identifier) &&
                    (!fallbackIdentifier ||
                     (UTTypeConformsTo((CFStringRef)identifier,(CFStringRef)fallbackIdentifier) &&
                      !UTTypeConformsTo((CFStringRef)fallbackIdentifier,(CFStringRef)identifier)))) {
                    fallback=documentClass;
                    fallbackIdentifier=identifier;
                }
            }
        } else if ([entry[@"CFBundleTypeName"] isEqual:typeName]) {
            return documentClass;
        }
    }
    return fallback;
}
- (NSString *)defaultType {
    for (NSDictionary *entry in documentTypeDeclarations()) {
        if (![entry isKindOfClass:NSDictionary.class] ||
            ![entry[@"CFBundleTypeRole"] isEqual:@"Editor"]) continue;
        NSArray *identifiers=entry[@"LSItemContentTypes"];
        if ([identifiers isKindOfClass:NSArray.class] && identifiers.count)
            return [identifiers.firstObject isKindOfClass:NSString.class] ? identifiers.firstObject : nil;
        NSString *name=entry[@"CFBundleTypeName"];
        return [name isKindOfClass:NSString.class] ? name : nil;
    }
    return nil;
}
- (NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError **)error {
    if (error) *error=nil;
    if (!url) {
        if (error) *error=unsupportedDocumentOperation(258,nil,@"A document URL is required.");
        return nil;
    }
    // A package's declared extension is more specific than a resource
    // provider's generic directory identifier. Reading remains the document
    // subclass's responsibility, including its choice of URL provider.
    NSString *resourceType=nil;
    NSError *resourceError=nil;
    if (url.isFileURL) [url getResourceValue:&resourceType forKey:NSURLTypeIdentifierKey error:&resourceError];
    NSString *extension=url.pathExtension;
    if (extension.length) {
        NSString *tagType=[(NSString *)UTTypeCreatePreferredIdentifierForTag(
            kUTTagClassFilenameExtension,(CFStringRef)extension,NULL) autorelease];
        if (tagType && [self documentClassForType:tagType]) return tagType;
        // Older document declarations identify a type by name and extensions
        // rather than by a UTI. Keep that independent mapping for old apps.
        for (NSDictionary *entry in documentTypeDeclarations()) {
            if (![entry isKindOfClass:NSDictionary.class] || [entry[@"CFBundleTypeRole"] isEqual:@"None"])
                continue;
            NSArray *identifiers=entry[@"LSItemContentTypes"];
            if ([identifiers isKindOfClass:NSArray.class] && identifiers.count) continue;
            NSArray *extensions=entry[@"CFBundleTypeExtensions"];
            if (![extensions isKindOfClass:NSArray.class]) continue;
            for (NSString *candidate in extensions) {
                if (![candidate isKindOfClass:NSString.class] ||
                    [candidate caseInsensitiveCompare:extension]!=NSOrderedSame) continue;
                NSString *name=entry[@"CFBundleTypeName"];
                if ([name isKindOfClass:NSString.class] && [self documentClassForType:name]) return name;
            }
        }
    }
    if (resourceType && [self documentClassForType:resourceType]) return resourceType;
    if (error) *error=resourceError ?: unsupportedDocumentOperation(256,url,@"The document type is not supported by this application.");
    return nil;
}
- (NSDocument *)makeDocumentForURL:(NSURL *)url withContentsOfURL:(NSURL *)contentsURL
                            ofType:(NSString *)type error:(NSError **)error {
    if (error) *error=nil;
    Class documentClass=[self documentClassForType:type];
    if (!documentClass) {
        if (error) *error=unsupportedDocumentOperation(256,contentsURL,@"The application has no document class for this type.");
        return nil;
    }
    NSDocument *document=[[[documentClass alloc] initForURL:url withContentsOfURL:contentsURL
                                                  ofType:type error:error] autorelease];
    if (!document && error && !*error)
        *error=unsupportedDocumentOperation(256,contentsURL,@"The document could not be read.");
    return document;
}
- (NSDocument *)makeDocumentWithContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    if(error)*error=nil;
    Class documentClass=[self documentClassForType:type];
    if(!documentClass) {
        if(error)*error=unsupportedDocumentOperation(256,url,@"The application has no document class for this type.");
        return nil;
    }
    NSDocument *document=[[[documentClass alloc]initWithContentsOfURL:url ofType:type error:error]autorelease];
    if(!document&&error&&!*error)*error=unsupportedDocumentOperation(256,url,@"The document could not be read.");
    return document;
}
- (NSDocument *)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error {
    if(error)*error=nil;
    NSDocument *document=[self documentForURL:url];
    if(document) {
        if(display)[document showWindows];
        return document;
    }
    NSString *type=[self typeForContentsOfURL:url error:error];
    if(!type)return nil;
    document=[self makeDocumentWithContentsOfURL:url ofType:type error:error];
    if(!document)return nil;
    [self addDocument:document];
    @try {
        if(display) {
            [document makeWindowControllers];
            [document showWindows];
        }
    } @catch(id exception) {
        [self removeDocument:document];
        @throw;
    }
    return document;
}
- (void)openDocumentWithContentsOfURL:(NSURL *)url
                              display:(BOOL)display
                    completionHandler:(void (^)(NSDocument *, BOOL, NSError *))completionHandler {
    NSDocument *existing=[self documentForURL:url];
    if(existing) {
        if(display)[existing showWindows];
        if(completionHandler)completionHandler(existing,YES,nil);
        return;
    }
    NSError *error=nil;
    NSString *type=[self typeForContentsOfURL:url error:&error];
    NSDocument *document=type ? [self makeDocumentWithContentsOfURL:url ofType:type error:&error] : nil;
    if(document) {
        [self addDocument:document];
        @try {
            if(display) {
                [document makeWindowControllers];
                [document showWindows];
            }
        } @catch(id exception) {
            [self removeDocument:document];
            @throw;
        }
        [self noteNewRecentDocumentURL:url];
    }
    if(completionHandler)completionHandler(document,NO,error);
}
- (void)reopenDocumentForURL:(NSURL *)url
           withContentsOfURL:(NSURL *)contentsURL
                     display:(BOOL)display
           completionHandler:(void (^)(NSDocument *, BOOL, NSError *))completionHandler {
    NSDocument *existing=[self documentForURL:url];
    if(existing) {
        if(display)[existing showWindows];
        if(completionHandler)completionHandler(existing,YES,nil);
        return;
    }
    NSError *error=nil;
    NSString *type=[self typeForContentsOfURL:contentsURL error:&error];
    NSDocument *document=type ? [self makeDocumentForURL:url withContentsOfURL:contentsURL ofType:type error:&error] : nil;
    if(document) {
        [self addDocument:document];
        @try {
            if(display) {
                [document makeWindowControllers];
                [document showWindows];
            }
        } @catch(id exception) {
            [self removeDocument:document];
            @throw;
        }
    }
    if(completionHandler)completionHandler(document,NO,error);
}
- (NSDocument *)makeUntitledDocumentOfType:(NSString *)type error:(NSError **)error {
    if(error)*error=nil;
    Class documentClass=[self documentClassForType:type];
    if(!documentClass) {
        if(error)*error=unsupportedDocumentOperation(256,nil,@"The application has no document class for this type.");
        return nil;
    }
    return [[[documentClass alloc] initWithType:type error:error] autorelease];
}
- (NSDocument *)openUntitledDocumentAndDisplay:(BOOL)display error:(NSError **)error {
    if(error)*error=nil;
    NSString *type=self.defaultType;
    NSDocument *document=type ? [self makeUntitledDocumentOfType:type error:error] : nil;
    if(!document)return nil;
    [self addDocument:document];
    @try {
        if(display) {
            [document makeWindowControllers];
            [document showWindows];
        }
    } @catch(id exception) {
        [self removeDocument:document];
        @throw;
    }
    return document;
}
- (void)newDocument:(id)sender { (void)sender; [self openUntitledDocumentAndDisplay:YES error:NULL]; }
- (NSTimeInterval)autosavingDelay { return _autosavingDelay; }
- (void)setAutosavingDelay:(NSTimeInterval)delay { _autosavingDelay=delay; }
- (NSArray<NSString *> *)documentClassNames {
    NSMutableArray *names=[NSMutableArray array];
    for(NSDictionary *entry in documentTypeDeclarations()) {
        if(![entry isKindOfClass:NSDictionary.class])continue;
        NSString *cls=entry[@"NSDocumentClass"];
        if([cls isKindOfClass:NSString.class] && cls.length && ![names containsObject:cls])
            [names addObject:cls];
    }
    return [[names copy] autorelease];
}
- (NSString *)displayNameForType:(NSString *)typeName { return typeName; }
- (NSString *)currentDirectory { return NSFileManager.defaultManager.currentDirectoryPath; }
- (BOOL)reopenDocumentForURL:(NSURL *)url withContentsOfURL:(NSURL *)contentsURL error:(NSError **)error {
    if (error) *error=nil;
    NSDocument *document=[self documentForURL:url];
    if (document) { [document showWindows];return YES; }
    NSString *type=[self typeForContentsOfURL:contentsURL error:error];
    if (!type) return NO;
    document=[self makeDocumentForURL:url withContentsOfURL:contentsURL ofType:type error:error];
    if (!document) return NO;
    [self addDocument:document];
    @try {
        [document makeWindowControllers];
        [document showWindows];
    } @catch (id exception) {
        [self removeDocument:document];
        @throw;
    }
    return YES;
}
- (BOOL)hasEditedDocuments {
    for (NSDocument *document in self.documents) if (document.isDocumentEdited) return YES;
    return NO;
}
- (NSUInteger)maximumRecentDocumentCount {
    NSNumber *limit = [NSUserDefaults.standardUserDefaults objectForKey:@"NSRecentDocumentsLimit"];
    if (!limit)
        return 10;
    NSInteger n = limit.integerValue;
    return n > 0 ? (NSUInteger)n : 0;
}
- (NSArray *)recentDocumentURLs {
    NSMutableArray *urls = [NSMutableArray array];
    NSArray *items = [NSUserDefaults.standardUserDefaults stringArrayForKey:recentKey];
    for (NSString *s in items) {
        if (urls.count >= self.maximumRecentDocumentCount)
            break;
        NSURL *url = [NSURL URLWithString:s];
        if (url)
            [urls addObject:url];
    }
    return [[urls copy] autorelease];
}
- (void)noteNewRecentDocumentURL:(NSURL *)url {
    NSString *address = url.absoluteString;
    if (!address.length)
        return;
    @synchronized(NSDocumentController.class) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSMutableArray *items =
            [NSMutableArray arrayWithArray:[defaults stringArrayForKey:recentKey] ?: @[]];
        [items removeObject:address];
        [items insertObject:address atIndex:0];
        NSUInteger limit = self.maximumRecentDocumentCount;
        while (items.count > limit)
            [items removeLastObject];
        [defaults setObject:items forKey:recentKey];
        [defaults synchronize];
    }
}
- (void)clearRecentDocuments:(id)sender {
    @synchronized(NSDocumentController.class) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:recentKey];
        [NSUserDefaults.standardUserDefaults synchronize];
    }
}
@end

static NSError *unsupportedDocumentOperation(NSInteger code,NSURL *url,NSString *description) {
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithDictionary:@{NSLocalizedDescriptionKey:description}];
    if (url) info[NSURLErrorKey]=url;
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}

@implementation NSDocument {
    NSMutableArray<NSWindowController *> *_controllers;
    NSPrintInfo *_printInfo;
    NSString *_displayName;
    NSInteger _changes;
    BOOL _hasUndoManager;
}
@synthesize fileURL=_fileURL,fileType=_fileType,undoManager=_undoManager;
@synthesize fileModificationDate=_fileModificationDate,autosavedContentsFileURL=_autosavedContentsFileURL;
- (instancetype)init {
    if ((self=[super init])) { _hasUndoManager=YES;_controllers=[NSMutableArray new]; }
    return self;
}
- (instancetype)initWithType:(NSString *)type error:(NSError **)error {
    if (error) *error=nil;
    if ((self=[self init])) self.fileType=type;
    return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    if (error) *error=nil;
    if (!(self=[self init])) return nil;
    if (![self readFromURL:url ofType:type error:error]) { [self release];return nil; }
    self.fileURL=url;
    self.fileType=type;
    NSDate *modified=nil;
    if (url.isFileURL) [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
    self.fileModificationDate=modified;
    return self;
}
- (instancetype)initForURL:(NSURL *)url withContentsOfURL:(NSURL *)contentsURL
                   ofType:(NSString *)type error:(NSError **)error {
    if (!(self=[self initWithContentsOfURL:contentsURL ofType:type error:error])) return nil;
    self.fileURL=url;
    self.autosavedContentsFileURL=contentsURL;
    NSDate *modified=nil;
    if (url.isFileURL) [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
    self.fileModificationDate=modified;
    [self updateChangeCount:NSChangeReadOtherContents];
    return self;
}
- (void)setFileURL:(NSURL *)url {
    if ([_fileURL isEqual:url]) return;
    NSURL *copy=[url copy];[_fileURL release];_fileURL=copy;
    for (NSWindowController *controller in self.windowControllers) [controller synchronizeWindowTitleWithDocumentName];
}
- (NSString *)displayName { return _displayName ?: _fileURL.lastPathComponent ?: @"Untitled"; }
- (NSPrintInfo *)printInfo { return _printInfo ?: NSPrintInfo.sharedPrintInfo; }
- (void)setPrintInfo:(NSPrintInfo *)info {
    NSPrintInfo *copy = [info copy];
    [_printInfo release];
    _printInfo = copy;
}
- (void)setDisplayName:(NSString *)name {
    NSString *copy=[name copy];[_displayName release];_displayName=copy;
    for (NSWindowController *controller in self.windowControllers) [controller synchronizeWindowTitleWithDocumentName];
}
- (NSUndoManager *)undoManager {
    if (!_undoManager && _hasUndoManager) _undoManager=[NSUndoManager new];
    return _undoManager;
}
- (void)setUndoManager:(NSUndoManager *)manager {
    [manager retain];[_undoManager release];_undoManager=manager;
    _hasUndoManager=manager!=nil;
}
- (BOOL)hasUndoManager { return _hasUndoManager; }
- (void)setHasUndoManager:(BOOL)value {
    _hasUndoManager=value;
    if (!value) { [_undoManager release];_undoManager=nil; }
}
- (BOOL)isDocumentEdited { return _changes!=0; }
- (void)updateChangeCount:(NSDocumentChangeType)change {
    switch (change & ~NSChangeDiscardable) {
        case NSChangeDone: case NSChangeRedone: if (_changes<NSIntegerMax) ++_changes;break;
        case NSChangeUndone: if (_changes>NSIntegerMin) --_changes;break;
        case NSChangeReadOtherContents: _changes=1;break;
        case NSChangeCleared: case NSChangeAutosaved: _changes=0;break;
        default: return;
    }
}
- (NSArray *)windowControllers { return [[_controllers copy] autorelease]; }
- (void)addWindowController:(NSWindowController *)controller {
    if (!controller || [_controllers indexOfObjectIdenticalTo:controller]!=NSNotFound) return;
    [controller retain];
    @try {
        NSDocument *previous=controller.document;
        if ([previous isKindOfClass:NSDocument.class] && previous!=self) [previous removeWindowController:controller];
        [_controllers addObject:controller];controller.document=self;
    } @finally { [controller release]; }
}
- (void)removeWindowController:(NSWindowController *)controller {
    if (controller.document==self) controller.document=nil;
    [_controllers removeObjectIdenticalTo:controller];
}
- (NSString *)windowNibName { return nil; }
- (void)makeWindowControllers {
    NSString *name=self.windowNibName;
    if (!name.length || _controllers.count) return;
    NSWindowController *controller=[[NSWindowController alloc] initWithWindowNibName:name owner:self];
    [self addWindowController:controller];[controller release];
}
// NSDocument exposes these overridable lifecycle hooks independently of the
// controller callbacks. Their public default behavior intentionally does nothing.
- (void)windowControllerWillLoadNib:(NSWindowController *)controller {}
- (void)windowControllerDidLoadNib:(NSWindowController *)controller {}
- (void)showWindows {
    if (!_controllers.count) [self makeWindowControllers];
    for (NSWindowController *controller in self.windowControllers) [controller showWindow:self];
}
- (NSWindow *)windowForSheet {
    return ((NSWindowController *)self.windowControllers.firstObject).window ?: NSApp.mainWindow;
}
- (void)canCloseDocumentWithDelegate:(id)delegate shouldCloseSelector:(SEL)selector contextInfo:(void *)context {
    void (^reply)(BOOL)=^(BOOL permitted) {
        if(delegate && selector)
            ((void (*)(id,SEL,id,BOOL,void *))objc_msgSend)(delegate,selector,self,permitted,context);
    };
    if(!self.isDocumentEdited) {reply(YES);return;}
    NSAlert *alert=[NSAlert alert];
    alert.messageText=[NSString stringWithFormat:@"Do you want to save the changes made to the document “%@”?",self.displayName];
    alert.informativeText=@"Your changes will be lost if you don't save them.";
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    NSButton *discard=[alert addButtonWithTitle:@"Don't Save"];
    discard.keyEquivalent=@"d";discard.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    void (^answered)(NSModalResponse)=^(NSModalResponse response) {
        if(response==NSAlertFirstButtonReturn)
            [self saveDocumentWithDelegate:delegate didSaveSelector:selector contextInfo:context];
        else reply(response==NSAlertThirdButtonReturn);
    };
    NSWindow *parent=self.windowForSheet;
    if(parent)[alert beginSheetModalForWindow:parent completionHandler:answered];
    else answered([alert runModal]);
}
- (void)saveDocumentWithDelegate:(id)delegate didSaveSelector:(SEL)selector contextInfo:(void *)context {
    void (^reply)(BOOL)=^(BOOL saved) {
        if(delegate && selector)
            ((void (*)(id,SEL,id,BOOL,void *))objc_msgSend)(delegate,selector,self,saved,context);
    };
    void (^save)(NSURL *,NSString *)=^(NSURL *url,NSString *type) {
        if(!type.length) {
            [NSApplication.sharedApplication presentError:unsupportedDocumentOperation(512,url,@"The document has no writable file type.")];
            reply(NO);return;
        }
        void (^write)(void)=^{
            [self saveToURL:url ofType:type forSaveOperation:NSSaveOperation completionHandler:^(NSError *error) {
                if(error)[NSApplication.sharedApplication presentError:error];
                else {
                    NSDate *modified=nil;
                    if(url.isFileURL)[url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
                    self.fileModificationDate=modified;
                }
                reply(error==nil);
            }];
        };
        NSDate *modified=nil;
        if(self.fileModificationDate && [self.fileURL.standardizedURL isEqual:url.standardizedURL] && url.isFileURL)
            [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL];
        if(modified && ![modified isEqual:self.fileModificationDate]) {
            NSAlert *conflict=[NSAlert alert];
            conflict.messageText=[NSString stringWithFormat:@"The file “%@” has been changed by another application.",url.lastPathComponent];
            conflict.informativeText=@"Save to replace its contents with this document's changes.";
            [conflict addButtonWithTitle:@"Save Anyway"];[conflict addButtonWithTitle:@"Cancel"];
            void (^resolved)(NSModalResponse)=^(NSModalResponse response) {if(response==NSAlertFirstButtonReturn)write();else reply(NO);};
            NSWindow *parent=self.windowForSheet;
            if(parent)[conflict beginSheetModalForWindow:parent completionHandler:resolved];else resolved([conflict runModal]);
        } else write();
    };
    if(self.fileURL && self.fileType.length) {save(self.fileURL,self.fileType);return;}
    NSSavePanel *panel=[NSSavePanel savePanel];
    panel.canCreateDirectories=YES;panel.nameFieldStringValue=self.displayName;
    NSString *type=self.fileType ?: NSDocumentController.sharedDocumentController.defaultType;
    if(type.length)panel.allowedFileTypes=@[type];
    if(self.fileURL.isFileURL)panel.directoryURL=[self.fileURL URLByDeletingLastPathComponent];
    void (^selected)(NSModalResponse)=^(NSModalResponse response) {
        if(response==NSModalResponseOK)save(panel.URL,type);else reply(NO);
    };
    NSWindow *parent=self.windowForSheet;
    if(parent)[panel beginSheetModalForWindow:parent completionHandler:selected];else selected([panel runModal]);
}
- (void)close {
    for (NSWindowController *controller in self.windowControllers) {
        [controller close];[self removeWindowController:controller];
    }
    [shared removeDocument:self];
}
- (NSData *)dataOfType:(NSString *)type error:(NSError **)error {
    if (error) *error=unsupportedDocumentOperation(512,_fileURL,@"The document class does not provide a data representation.");
    return nil;
}
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)type error:(NSError **)error {
    if (error) *error=unsupportedDocumentOperation(256,_fileURL,@"The document class does not read a data representation.");
    return NO;
}
- (BOOL)readFromURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    NSData *data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
    return data && [self readFromData:data ofType:type error:error];
}
- (BOOL)writeToURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    NSData *data=[self dataOfType:type error:error];
    return data && [data writeToURL:url options:NSDataWritingAtomic error:error];
}
- (BOOL)revertToContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    if (![self readFromURL:url ofType:type error:error]) return NO;
    [_undoManager removeAllActions];
    [self updateChangeCount:[url.standardizedURL isEqual:_fileURL.standardizedURL] ? NSChangeCleared : NSChangeReadOtherContents];
    return YES;
}
- (void)saveToURL:(NSURL *)url ofType:(NSString *)type forSaveOperation:(NSSaveOperationType)operation
    completionHandler:(void (^)(NSError *))completion {
    NSError *error=nil;
    if ([self writeToURL:url ofType:type error:&error]) {
        if (operation==NSSaveOperation || operation==NSSaveAsOperation || operation==NSAutosaveInPlaceOperation) {
            self.fileURL=url;self.fileType=type;[self updateChangeCount:NSChangeCleared];
        }
        if (completion) completion(nil);
    } else if (completion) completion(error ?: unsupportedDocumentOperation(512,url,@"The document could not be written."));
}
- (void)dealloc {
    for (NSWindowController *controller in _controllers) if (controller.document==self) controller.document=nil;
    [_controllers release];[_fileURL release];[_fileType release];[_displayName release];[_undoManager release];
    [_printInfo release];
    [_fileModificationDate release];[_autosavedContentsFileURL release];
    [super dealloc];
}
@end
