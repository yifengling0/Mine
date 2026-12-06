/* SPDX-License-Identifier: MIT */
#include <dispatch/dispatch.h>
#include <limits.h>
typedef int (*MineDesktopMenuExchange)(const char *, size_t, char *, size_t);
static void mineScheduleOpenDocument(NSApplication *app, NSString *path);

static BOOL desktopBundleAcceptsDocuments(void) {
    id types = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"];
    if (![types isKindOfClass:NSArray.class]) return NO;
    for (id type in types) {
        if (![type isKindOfClass:NSDictionary.class] || [type[@"CFBundleTypeRole"] isEqual:@"None"]) continue;
        for (NSString *key in @[@"LSItemContentTypes", @"CFBundleTypeExtensions", @"CFBundleTypeOSTypes"]) {
            id values = type[key];
            if (![values isKindOfClass:NSArray.class]) continue;
            for (id value in values)
                if ([value isKindOfClass:NSString.class] && [value length]) return YES;
        }
    }
    return NO;
}

static NSArray *desktopMenuRows(NSMenu *menu, BOOL heading) {
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *items = menu.itemArray;
    for (NSUInteger index = 0; index < items.count && rows.count < 100; ++index) {
        NSMenuItem *item = items[index];
        if (item.hidden || (heading && (item.sectionHeader || !item.submenu || !item.title.length))) continue;
        NSString *title = item.title ?: @"";
        if (title.length > 120) title = [title substringToIndex:120];
        [rows addObject:@{@"index": @(index), @"title": title, @"enabled": @(heading || item.enabled),
                          @"submenu": @(!item.sectionHeader && item.submenu != nil), @"separator": @(item.separatorItem),
                          @"checked": @(item.state != 0), @"shortcut": mineMenuShortcutTitle(item) ?: @""}];
    }
    return rows;
}

static NSMenuItem *desktopMenuItem(NSMenu *menu, NSString *index) {
    if (!menu || !index.length || index.length > 6 ||
        [index rangeOfCharacterFromSet:[NSCharacterSet.decimalDigitCharacterSet invertedSet]].location != NSNotFound)
        return nil;
    const NSInteger slot = index.integerValue;
    if (slot < 0 || slot >= menu.numberOfItems) return nil;
    NSMenuItem *item = [menu itemAtIndex:slot];
    return item.hidden || item.separatorItem || item.sectionHeader ? nil : item;
}

static void mineStartDesktopMenu(void) {
    static BOOL started = NO;
    static dispatch_source_t commandSource;
    if (started || !NSThread.isMainThread) return;
    MineDesktopMenuExchange exchange = (MineDesktopMenuExchange)dlsym(RTLD_DEFAULT, "mine_desktop_menu_exchange");
    if (!exchange) return;
    started = YES;
    const BOOL documentHandler = desktopBundleAcceptsDocuments();
    __block NSMenu *opened = nil;
    __block NSMenu *openedRoot = nil;
    __block NSString *path = nil;
    __block NSDictionary *last = nil;
    __block NSArray *displayed = nil;
    __block NSUInteger revision = 0;
    __block BOOL processing = NO;
    __block BOOL disconnected = NO;
    void (^close)(void) = ^{
        @try { [opened mineDidClose]; }
        @catch (NSException *error) {
            fprintf(stderr, "mine: Desktop menu close: %s\n", error.reason.UTF8String);
        }
        [opened release];
        [openedRoot release];
        [path release];
        [displayed release];
        opened = nil;
        openedRoot = nil;
        path = nil;
        displayed = nil;
    };
    void (^processMenu)(void) = ^{
        if (processing || disconnected) return;
        processing = YES;
        @try { @autoreleasepool {
            NSMenu *root = NSApp.mainMenu;
            if (opened && (root != openedRoot || ![NSApp mineAllowsInput:NSApp.keyWindow])) close();
            char message[PATH_MAX + 16];
            for (unsigned attempt = 0; attempt < 8; ++attempt) {
                int length = exchange(NULL, 0, message, sizeof(message));
                if (length < 0) {
                    disconnected = YES;
                    if (commandSource) dispatch_source_cancel(commandSource);
                    close();
                    return;
                }
                if (length <= 0) break;
                NSString *command = [[[NSString alloc] initWithBytes:message length:length
                                                           encoding:NSUTF8StringEncoding] autorelease];
                if ([command hasPrefix:@"document:"]) {
                    close();
                    mineScheduleOpenDocument(NSApp, [command substringFromIndex:9]);
                    continue;
                }
                if (getenv("MINE_TRACE_INPUT")) fprintf(stderr, "mine: menu command %s\n", command.UTF8String);
                NSArray<NSString *> *words = [command componentsSeparatedByString:@":"];
                NSString *verb = words.firstObject;
                if ([verb isEqualToString:@"close"]) {
                    close();
                } else if ([verb isEqualToString:@"quit"]) {
                    close();
                    [NSApp terminate:nil];
                } else if ([verb isEqualToString:@"minimize"]) {
                    close();
                    [NSApp.keyWindow miniaturize:nil];
                } else if ([verb isEqualToString:@"activate"]) {
                    NSWindow *candidate = nil;
                    for (NSWindow *window in NSApp.orderedWindows) {
                        if (!window.visible || window.parentWindow) continue;
                        if (!window.miniaturized) {
                            candidate = nil;
                            break;
                        }
                        if (!candidate) candidate = window;
                    }
                    [candidate deminiaturize:nil];
                } else if ([verb isEqualToString:@"open"] && words.count == 2 &&
                           [NSApp mineAllowsInput:NSApp.keyWindow]) {
                    NSArray *indices = [words[1] componentsSeparatedByString:@"/"];
                    if (!indices.count || indices.count > 6) continue;
                    NSMenu *menu = root;
                    for (NSString *index in indices) menu = desktopMenuItem(menu, index).submenu;
                    if (!menu) continue;
                    [menu retain];
                    close();
                    opened = menu;
                    openedRoot = [root retain];
                    path = [words[1] copy];
                    ++revision;
                    @try {
                        [opened minePrepareForTracking];
                        if (opened.autoenablesItems) {
                            for (NSMenuItem *item in opened.itemArray) {
                                if (item.action && !item.submenu && !item.hidden && !item.separatorItem)
                                    [opened mineUpdateEnabledForItem:item];
                            }
                        }
                        [opened mineWillOpen];
                        displayed = [opened.itemArray copy];
                    } @catch (NSException *error) {
                        fprintf(stderr, "mine: Desktop menu open: %s\n", error.reason.UTF8String);
                        close();
                    }
                } else if ([verb isEqualToString:@"invoke"] && words.count == 3 && opened &&
                           [words[1] isEqualToString:[NSString stringWithFormat:@"%lu", (unsigned long)revision]]) {
                    NSMenuItem *item = desktopMenuItem(opened, words[2]);
                    NSInteger index = words[2].integerValue;
                    if (!item || index >= (NSInteger)displayed.count || displayed[index] != item || item.submenu)
                        continue;
                    @try {
                        if (opened.autoenablesItems && item.action) [opened mineUpdateEnabledForItem:item];
                        if (item.enabled && !item.hidden && [NSApp mineAllowsInput:NSApp.keyWindow])
                            [opened performActionForItemAtIndex:index];
                    } @catch (NSException *error) {
                        fprintf(stderr, "mine: Desktop menu action: %s\n", error.reason.UTF8String);
                    }
                    close();
                }
            }
            BOOL acceptsDocuments = documentHandler && !NSApp.modalWindow && !NSApp.keyWindow.attachedSheet;
            NSDictionary *state = @{@"acceptsDocuments": @(acceptsDocuments),
                                      @"root": desktopMenuRows(root, YES), @"path": path ?: @"",
                                      @"items": desktopMenuRows(opened, NO), @"revision": @(revision)};
            if ([last isEqualToDictionary:state]) return;
            NSData *snapshot = [NSJSONSerialization dataWithJSONObject:state options:0 error:NULL];
            if (!snapshot.length || snapshot.length > 64 * 1024 ||
                exchange(snapshot.bytes, snapshot.length, NULL, 0) <= 0) return;
            [last release];
            last = [state retain];
        } } @finally { processing = NO; }
    };
    int (*getCommandFD)(void) = dlsym(RTLD_DEFAULT, "mine_desktop_menu_fd");
    int descriptor = getCommandFD ? getCommandFD() : -1;
    if (descriptor >= 0) {
        commandSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)descriptor,
                                               0, dispatch_get_main_queue());
        if (commandSource) {
            dispatch_source_set_event_handler(commandSource, processMenu);
            dispatch_resume(commandSource);
        }
    }
    // The timer also publishes menu headings changed by the app itself.
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *tick) {
        (void)tick;
        processMenu();
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
