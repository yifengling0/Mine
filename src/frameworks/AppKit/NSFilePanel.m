/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <CoreServices/UTType.h>
#include <Block.h>
@interface NSSavePanel () <NSTableViewDataSource,NSTextFieldDelegate> {
    NSArray *_selection, *_entries;
    NSTableView *_table;
    NSTextField *_name, *_status, *_location,*_tags,*_tagsLabel;
    NSScrollView *_fileScroll;
    NSButton *_accept, *_newFolder, *_hideExtension,*_up;
    NSArray *_tagNames;
    BOOL _showsTagField;
    NSString *_hiddenSuffix;
    BOOL _presenting, _modeless;
    void (^_modelessCompletion)(NSModalResponse);
}
- (NSArray *)mineSelection;
- (void)mineLayoutTagField;
- (void)mineTagsChanged:(id)sender;
- (void)mineEndModelessPanel:(NSModalResponse)response;
@end
static NSButton *button(NSView *parent, NSString *title, NSRect frame, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.frame = frame;
    [parent addSubview:b];
    return b;
}
@implementation NSSavePanel
@synthesize allowedFileTypes=_allowedFileTypes;
+ (NSSavePanel *)savePanel {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super initWithContentRect:NSMakeRect(0, 0, 540, 398)
                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                   backing:NSBackingStoreBuffered
                                     defer:YES])) {
        self.releasedWhenClosed = NO;
        _canCreateDirectories = YES;
        _showsTagField=YES;
        _directoryURL = [[NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES] retain];
        BOOL open = [self isKindOfClass:NSOpenPanel.class];
        self.title = open ? @"Open" : @"Save";
        self.prompt = self.title;
        self.nameFieldStringValue = @"";
        NSView *v = self.contentView;
        _location = [NSTextField textFieldWithString:@""];
        _location.frame = NSMakeRect(12, 354, 450, 28);
        _location.target = self;
        _location.action = @selector(mineGoToFolder:);
        [v addSubview:_location];
        _up=button(v, @"Up", NSMakeRect(470, 354, 58, 28), self, @selector(mineUp:));
        NSScrollView *scroll =
            [[[NSScrollView alloc] initWithFrame:NSMakeRect(12, 106, 516, 238)] autorelease];
        _fileScroll=scroll;
        scroll.hasVerticalScroller = YES;
        _table = [[[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 496, 238)] autorelease];
        NSTableColumn *column = [[[NSTableColumn alloc] initWithIdentifier:@"Name"] autorelease];
        column.width = 496;
        [_table addTableColumn:column];
        _table.headerView = nil;
        _table.dataSource = self;
        _table.target = self;
        _table.action = @selector(minePicked:);
        _table.doubleAction = @selector(mineDoubleClick:);
        _table.allowsEmptySelection = YES;
        scroll.documentView = _table;
        [v addSubview:scroll];
        _status = [NSTextField labelWithString:@""];
        _status.frame = NSMakeRect(12, 78, 516, 22);
        [v addSubview:_status];
        _name = [NSTextField textFieldWithString:@""];
        _name.placeholderString = open ? @"File or folder" : @"File name";
        _name.frame = NSMakeRect(12, 46, 516, 26);
        _name.target = self;
        _name.action = @selector(ok:);
        // Traversing the filename field commits its text; Return invokes Save.
        _name.cell.sendsActionOnEndEditing=NO;
        [v addSubview:_name];
        _tagsLabel=[NSTextField labelWithString:@"Tags:"];
        _tagsLabel.frame=NSMakeRect(12,78,48,22);[v addSubview:_tagsLabel];
        _tags=[NSTextField textFieldWithString:@""];_tags.placeholderString=@"Tags, separated by commas";
        _tags.frame=NSMakeRect(64,76,464,26);_tags.target=self;_tags.action=@selector(mineTagsChanged:);_tags.delegate=self;
        [v addSubview:_tags];
        _newFolder =
            button(v, @"New Folder", NSMakeRect(12, 8, 116, 28), self, @selector(mineNewFolder:));
        _hideExtension = [NSButton checkboxWithTitle:@"Hide extension"
                                              target:self
                                              action:@selector(mineToggleExtension:)];
        _hideExtension.frame = NSMakeRect(138, 8, 174, 28);
        [v addSubview:_hideExtension];
        NSButton *cancel =
            button(v, @"Cancel", NSMakeRect(348, 8, 86, 28), self, @selector(cancel:));
        cancel.keyEquivalent = @"\033";
        cancel.keyEquivalentModifierMask = 0;
        _accept = button(v, self.prompt, NSMakeRect(442, 8, 86, 28), self, @selector(ok:));
        _accept.keyEquivalent = @"\r";
        _accept.keyEquivalentModifierMask = 0;
        [self mineLayoutTagField];
        self.autorecalculatesKeyViewLoop=YES;
    }
    return self;
}
- (BOOL)showsTagField {return _showsTagField;}
- (void)setShowsTagField:(BOOL)show {_showsTagField=show;[self mineLayoutTagField];}
- (NSArray *)tagNames {return _tagNames;}
- (void)setTagNames:(NSArray *)names {
    if(names&&![names isKindOfClass:NSArray.class])mineRaise(NSInvalidArgumentException,@"Save-panel tag names require an array");
    for(id name in names)if(![name isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"Save-panel tags must be strings");
    id held=[names copy];[_tagNames release];_tagNames=held;
    NSString *display=[names componentsJoinedByString:@", "]?:@"";
    _tags.stringValue=display;
}
- (void)mineTagsChanged:(id)sender {
    NSString *text=_tags.currentEditor?_tags.currentEditor.string:_tags.stringValue;
    NSMutableArray *names=[NSMutableArray array];
    for(NSString *part in [text componentsSeparatedByString:@","]){NSString *name=[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];if(name.length)[names addObject:name];}
    if([_tagNames isEqualToArray:names])return;
    id held=[names copy];
    [self willChangeValueForKey:@"tagNames"];[_tagNames release];_tagNames=held;[self didChangeValueForKey:@"tagNames"];
}
- (void)controlTextDidChange:(NSNotification *)note {if(note.object==_tags)[self mineTagsChanged:_tags];}
- (void)controlTextDidEndEditing:(NSNotification *)note {if(note.object==_tags)[self mineTagsChanged:_tags];}
- (void)mineLayoutTagField {
    if(!_tags)return;
    BOOL visible=_showsTagField&&![self isKindOfClass:NSOpenPanel.class];CGFloat offset=visible?32:0;
    _tags.hidden=!visible;_tagsLabel.hidden=!visible;
    _status.frame=NSMakeRect(12,78+offset,516,22);_fileScroll.frame=NSMakeRect(12,106+offset,516,238);
    _location.frame=NSMakeRect(12,354+offset,450,28);_up.frame=NSMakeRect(470,354+offset,58,28);
    CGFloat accessory=_accessoryView?_accessoryView.frame.size.height+8:0;
    [self setContentSize:NSMakeSize(540,398+offset+accessory)];
    if(_accessoryView){[_accessoryView setFrameOrigin:NSMakePoint(12,394+offset)];[self.contentView addSubview:_accessoryView];}
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSString *characters=event.charactersIgnoringModifiers;
    unichar key=characters.length==1 ? [characters characterAtIndex:0] : 0;
    NSText *editor=_location.currentEditor;
    if (event.type==NSEventTypeKeyDown && (key=='\r' || key=='\n' || key==3) &&
        !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                 NSEventModifierFlagOption)) && editor && self.firstResponder==editor) {
        // The location editor owns Return; its existing submit path commits
        // the field and invokes navigation before the default Save/Open button.
        [editor keyDown:event];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (NSOpenPanel *)mineOpen {
    return [self isKindOfClass:NSOpenPanel.class] ? (NSOpenPanel *)self : nil;
}
- (NSURL *)URL {
    return _selection.firstObject;
}
- (NSArray *)mineSelection {
    return _selection ?: @[];
}
- (void)setAllowedFileTypes:(NSArray *)types {
    if(types&&![types isKindOfClass:NSArray.class])
        mineRaise(NSInvalidArgumentException,@"Allowed file types require an array or nil");
    // Validate the whole input first. A rejected object must not commit a
    // partially normalized list or change the previous allowed file types.
    for(id type in types)if(![type isKindOfClass:NSString.class]) {
        mineRaise(NSInvalidArgumentException,@"Allowed file types must be strings");
    }
    NSArray *held=nil;
    if(types) {
        NSMutableArray *normalized=[NSMutableArray arrayWithCapacity:types.count];
        for(NSString *type in types) {
            NSString *value=[[type copy]autorelease];
            if(!value.length) {
                continue;
            }
            BOOL usable=NO;
            // Dotted entries denote UTI identifiers; bare entries are
            // extensions. Reuse the shared known/imported/dynamic type graph.
            if([value rangeOfString:@"."].location!=NSNotFound) {
                CFDictionaryRef declaration=UTTypeCopyDeclaration((CFStringRef)value);
                usable=declaration!=NULL;
                if(declaration)CFRelease(declaration);
            } else {
                CFStringRef identifier=UTTypeCreatePreferredIdentifierForTag(
                    kUTTagClassFilenameExtension,(CFStringRef)value,NULL);
                usable=identifier!=NULL;
                if(identifier)CFRelease(identifier);
            }
            if(usable)[normalized addObject:value];
        }
        held=[normalized copy];
    }
    [_allowedFileTypes release];_allowedFileTypes=held;
    if(_presenting)[self mineReload];
}
- (NSString *)minePreferredSaveExtension {
    for(NSString *type in _allowedFileTypes) {
        NSDictionary *declaration=(id)UTTypeCopyDeclaration((CFStringRef)type);
        BOOL identifier=declaration!=nil;[declaration release];
        if(!identifier)return type;
        NSString *extension=[(id)UTTypeCopyPreferredTagWithClass((CFStringRef)type,kUTTagClassFilenameExtension) autorelease];
        if(extension.length)return extension;
    }
    return nil;
}
- (BOOL)mineAcceptsType:(NSString *)name {
    if (!_allowedFileTypes.count || _allowsOtherFileTypes)return YES;
    NSString *extension=name.pathExtension;
    NSArray *identifiers=extension.length ? [(id)UTTypeCreateAllIdentifiersForTag(
        kUTTagClassFilenameExtension,(CFStringRef)extension,NULL) autorelease] : nil;
    for(NSString *type in _allowedFileTypes) {
        NSDictionary *declaration=(id)UTTypeCopyDeclaration((CFStringRef)type);
        BOOL identifier=declaration!=nil;[declaration release];
        if(identifier) {
            for(NSString *candidate in identifiers)
                if(UTTypeConformsTo((CFStringRef)candidate,(CFStringRef)type))return YES;
        } else if([name.lowercaseString hasSuffix:[@"." stringByAppendingString:type.lowercaseString]])return YES;
    }
    return NO;
}
- (void)mineReload {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    NSArray *files = [fm contentsOfDirectoryAtPath:_directoryURL.path error:&error];
    NSMutableArray *dirs = [NSMutableArray array], *names = [NSMutableArray array];
    for (NSString *name in [files sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
        if (!_showsHiddenFiles && [name hasPrefix:@"."])
            continue;
        BOOL dir = NO;
        if (![fm fileExistsAtPath:[_directoryURL.path stringByAppendingPathComponent:name]
                      isDirectory:&dir])
            continue;
        if (dir)
            [dirs addObject:name];
        else if ((!self.mineOpen || self.mineOpen.canChooseFiles) && [self mineAcceptsType:name])
            [names addObject:name];
    }
    [_entries release];
    _entries = [[dirs arrayByAddingObjectsFromArray:names] retain];
    [_table deselectAll:nil];
    [_table reloadData];
    _location.stringValue = _directoryURL.path;
    _status.stringValue = error.localizedDescription ?: _message ?: @"";
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return _entries.count;
}
- (id)tableView:(NSTableView *)table
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row {
    NSString *name = _entries[row];
    BOOL dir = NO;
    [NSFileManager.defaultManager
        fileExistsAtPath:[_directoryURL.path stringByAppendingPathComponent:name]
             isDirectory:&dir];
    return dir ? [name stringByAppendingString:@"/"] : name;
}
- (NSString *)minePath:(NSString *)input {
    NSString *path = input.stringByExpandingTildeInPath;
    if (!path.absolutePath)
        path = [_directoryURL.path stringByAppendingPathComponent:path];
    return path.stringByStandardizingPath;
}
- (void)mineNavigate:(NSString *)path {
    BOOL dir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir] || !dir) {
        _status.stringValue = @"Folder could not be opened.";
        return;
    }
    self.directoryURL = [NSURL fileURLWithPath:path isDirectory:YES];
    [self mineDisplayFilename:self.mineOpen ? @"" : _nameFieldStringValue];
    [self mineReload];
}
- (void)mineGoToFolder:(id)sender {
    [self mineNavigate:[self minePath:_location.stringValue]];
}
- (void)mineUp:(id)sender {
    [self mineNavigate:_directoryURL.path.stringByDeletingLastPathComponent];
}
- (void)minePicked:(id)sender {
    NSInteger i = _table.selectedRow;
    if (i >= 0)
        [self mineDisplayFilename:_entries[i]];
}
- (void)mineDoubleClick:(id)sender {
    NSInteger i = _table.clickedRow;
    if (i < 0)
        return;
    NSString *path = [self minePath:_entries[i]];
    BOOL dir = NO;
    [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir];
    if (dir)
        [self mineNavigate:path];
    else {
        [self minePicked:sender];
        [self ok:self];
    }
}
- (void)mineNewFolder:(id)sender {
    [self makeFirstResponder:nil];
    NSString *name = _name.stringValue;
    if (!name.length || ![name.lastPathComponent isEqual:name] || [name isEqual:@"."] ||
        [name isEqual:@".."]) {
        _status.stringValue = @"Enter a new folder name in the name field.";
        return;
    }
    NSString *path = [self minePath:name];
    NSError *error = nil;
    if ([NSFileManager.defaultManager createDirectoryAtPath:path
                                withIntermediateDirectories:NO
                                                 attributes:nil
                                                      error:&error])
        [self mineNavigate:path];
    else
        _status.stringValue = error.localizedDescription ?: @"Could not create folder.";
}
- (void)mineDisplayFilename:(NSString *)name {
    [_hiddenSuffix release];
    _hiddenSuffix = nil;
    if (!self.mineOpen && _extensionHidden && name.pathExtension.length) {
        _hiddenSuffix = [name.pathExtension copy];
        name = name.stringByDeletingPathExtension;
    }
    _name.stringValue = name ?: @"";
}
- (NSString *)mineFullFilename {
    NSString *name = _name.stringValue;
    if (_hiddenSuffix.length && name.length && !name.pathExtension.length)
        return [name stringByAppendingPathExtension:_hiddenSuffix];
    return name;
}
- (void)mineToggleExtension:(id)sender {
    [self makeFirstResponder:nil];
    NSString *full = [self mineFullFilename];
    _extensionHidden = _hideExtension.state != 0;
    [self mineDisplayFilename:full];
}
- (void)minePrepare {
    if (_presenting)
        mineRaise(NSInternalInconsistencyException, @"File panel is already presented");
    if (!_directoryURL.fileURL)
        self.directoryURL = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    [_selection release];
    _selection = nil;
    _table.allowsMultipleSelection = self.mineOpen.allowsMultipleSelection;
    [self mineDisplayFilename:_nameFieldStringValue];
    _hideExtension.hidden = self.mineOpen || !_canSelectHiddenExtension;
    _hideExtension.state = _extensionHidden;
    _accept.title = self.prompt;
    _newFolder.hidden = !self.canCreateDirectories;
    [self mineLayoutTagField];
    [self mineReload];
    _presenting = YES;
}
- (void)setAccessoryView:(NSView *)view {
    if (view == _accessoryView)
        return;
    [view retain];
    [_accessoryView removeFromSuperview];
    [_accessoryView release];
    _accessoryView = view;
    [self mineLayoutTagField];
}
- (NSModalResponse)runModal {
    [self minePrepare];
    @try {
        return [NSApplication.sharedApplication runModalForWindow:self];
    } @finally {
        [self orderOut:nil];
        _presenting = NO;
    }
}
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))handler {
    [self minePrepare];
    _modeless = YES;
    _modelessCompletion = Block_copy(handler);
    [self retain];
    @try {
        [self makeKeyAndOrderFront:nil];
    } @catch (id exception) {
        [self mineEndModelessPanel:NSModalResponseAbort];
        @throw;
    }
    if (_modeless && !self.visible) [self mineEndModelessPanel:NSModalResponseAbort];
}
- (void)mineEndModelessPanel:(NSModalResponse)response {
    void (^handler)(NSModalResponse) = _modelessCompletion;
    _modelessCompletion = nil;
    _modeless = NO;
    @try {
        @try {
            [self orderOut:nil];
        } @finally {
            _presenting = NO;
        }
        if (handler) handler(response);
    } @finally {
        if (handler) Block_release(handler);
        [self release];
    }
}
- (void)beginSheetModalForWindow:(NSWindow *)parent
               completionHandler:(void (^)(NSModalResponse))handler {
    if (!parent)
        mineRaise(NSInvalidArgumentException, @"A file panel sheet needs a parent window");
    [self minePrepare];
    @try {
        [parent beginSheet:self
            completionHandler:^(NSModalResponse code) {
              self->_presenting = NO;
              if (handler)
                  handler(code);
            }];
    } @catch (id ex) {
        _presenting = NO;
        @throw;
    }
}
- (void)mineFinish:(NSArray *)urls {
    if (!_presenting || (!_modeless && !self.sheetParent && NSApp.modalWindow != self))
        return;
    [_selection release];
    _selection = [urls copy];
    NSModalResponse response = urls ? NSModalResponseOK : NSModalResponseCancel;
    if (_modeless)
        [self mineEndModelessPanel:response];
    else if (self.sheetParent)
        [self.sheetParent endSheet:self returnCode:response];
    else
        [NSApp stopModalWithCode:response];
}
- (void)cancel:(id)sender {
    [self mineFinish:nil];
}
- (void)performClose:(id)sender {
    if (_presenting)
        [self cancel:sender];
    else
        [super performClose:sender];
}
- (void)close {
    if (_modeless) [self cancel:nil];
    else [super close];
}
- (void)ok:(id)sender {
    if (!_presenting || ![self makeFirstResponder:nil])
        return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSOpenPanel *open = self.mineOpen;
    NSString *name = [self mineFullFilename];
    if (open) {
        NSMutableArray *paths = [NSMutableArray array], *urls = [NSMutableArray array];
        NSIndexSet *rows = _table.selectedRowIndexes;
        if (rows.count && (!name.length || [name isEqual:_entries[rows.firstIndex]])) {
            for (NSUInteger i = rows.firstIndex; i != NSNotFound;
                 i = [rows indexGreaterThanIndex:i])
                [paths addObject:[self minePath:_entries[i]]];
        } else if (name.length || open.canChooseDirectories)
            [paths addObject:[self minePath:name]];
        for (NSString *path in paths) {
            BOOL dir = NO;
            if (![fm fileExistsAtPath:path isDirectory:&dir] ||
                (!dir && (!open.canChooseFiles || ![self mineAcceptsType:path]))) {
                _status.stringValue = @"Select an available file of an allowed type.";
                return;
            }
            if (dir && !open.canChooseDirectories) {
                if (paths.count == 1)
                    [self mineNavigate:path];
                else
                    _status.stringValue = @"Select files only.";
                return;
            }
            NSURL *u = [NSURL fileURLWithPath:path isDirectory:dir];
            [urls addObject:open.resolvesAliases ? u.URLByResolvingSymlinksInPath : u];
        }
        if (urls.count)
            [self mineFinish:urls];
        return;
    }
    if (!name.length) {
        _status.stringValue = @"Enter a file name.";
        return;
    }
    NSString *path = [self minePath:name];
    BOOL dir = NO;
    if ([fm fileExistsAtPath:path isDirectory:&dir] && dir) {
        [self mineNavigate:path];
        return;
    }
    NSString *preferred=[self minePreferredSaveExtension];
    // An extensionless name uses the configured preferred extension even when
    // arbitrary explicit extensions are allowed. A UTI is never a suffix.
    if(!path.pathExtension.length&&preferred.length)
        path=[path stringByAppendingPathExtension:preferred];
    if(path.pathExtension.length&&![self mineAcceptsType:path]) {
        _status.stringValue = @"Choose an allowed file extension.";
        return;
    }
    if (![fm fileExistsAtPath:path.stringByDeletingLastPathComponent isDirectory:&dir] || !dir) {
        _status.stringValue = @"The destination folder does not exist.";
        return;
    }
    if ([fm fileExistsAtPath:path]) {
        NSAlert *alert = [NSAlert alert];
        alert.messageText = [NSString stringWithFormat:@"Replace %@?", path.lastPathComponent];
        [alert addButtonWithTitle:@"Cancel"];
        [alert addButtonWithTitle:@"Replace"];
        if ([alert runModal] != NSAlertSecondButtonReturn)
            return;
    }
    self.nameFieldStringValue = path.lastPathComponent;
    [self mineFinish:@[ [NSURL fileURLWithPath:path isDirectory:NO] ]];
}
- (void)dealloc {
    [_hiddenSuffix release];
    [_tagNames release];
    [_entries release];
    [_selection release];
    [_directoryURL release];
    [_nameFieldStringValue release];
    [_prompt release];
    [_message release];
    [_allowedFileTypes release];
    [_accessoryView release];
    [super dealloc];
}
@end
@implementation NSOpenPanel
+ (NSOpenPanel *)openPanel {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        _canChooseFiles = YES;
        _resolvesAliases = YES;
    }
    return self;
}
- (NSArray *)URLs {
    return [self mineSelection];
}
@end
