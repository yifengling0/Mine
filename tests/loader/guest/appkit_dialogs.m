/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
typedef struct {
    uint64_t cookie;
    void *sheet;
    NSUInteger calls;
    NSModalResponse code;
    BOOL attachedDuringCallback;
} LegacySheetContext;
static NSUInteger legacyDelegateReleases;
@interface LegacySheetDelegate : NSObject
@property void *expectedContext;
- (void)sheetEnded:(NSWindow *)sheet code:(NSInteger)code context:(void *)context;
@end
@implementation LegacySheetDelegate
- (void)sheetEnded:(NSWindow *)sheet code:(NSInteger)code context:(void *)context {
    CHECK(context==_expectedContext);
    LegacySheetContext *value=context;
    CHECK(value->cookie==UINT64_C(0xfedcba9876543210) && value->sheet==(__bridge void *)sheet);
    CHECK((sheet.styleMask&NSWindowStyleMaskDocModalWindow) && sheet.frame.size.height==90);
    CHECK(sheet.visible && sheet.isSheet);
    value->calls++;value->code=code;value->attachedDuringCallback=sheet.sheetParent!=nil;
}
- (void)dealloc { legacyDelegateReleases++; }
@end
@interface ClickView : NSView
@property int clicks;
@end
@implementation ClickView
- (void)mouseDown:(NSEvent *)e {
    _clicks++;
}
@end
static NSWindow *window(NSString *title) {
    NSWindow *w =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 140, 90)
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                      backing:NSBackingStoreBuffered
                                        defer:YES];
    w.releasedWhenClosed = NO;
    w.title = title;
    w.contentView = [ClickView new];
    return w;
}
static NSWindow *panel(NSString *title,NSWindowStyleMask extras) {
    NSWindow *p=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,140,90)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|extras backing:NSBackingStoreBuffered defer:YES];
    p.releasedWhenClosed=NO;p.title=title;p.contentView=[ClickView new];p.contentMinSize=NSMakeSize(80,50);return p;
}
static void sheetGeometry(NSWindow *window,NSWindowStyleMask expected,CGFloat width,CGFloat height) {
    CHECK(window.styleMask==expected && window.isSheet && NSEqualSizes(window.frame.size,NSMakeSize(width,height)));
    CHECK(NSEqualSizes([window contentRectForFrameRect:window.frame].size,NSMakeSize(width,height)));
    CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(width,height)));
    CHECK(NSEqualSizes(window.contentView.frame.size,NSMakeSize(width,height)));
    CHECK(NSEqualSizes(window.minSize,NSMakeSize(80,50)) && ![window standardWindowButton:NSWindowCloseButton]);
}
static NSEvent *click(NSWindow *w) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                              location:NSMakePoint(8, 8)
                         modifierFlags:0
                             timestamp:1
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:1
                            clickCount:1
                              pressure:1];
}
static void pump(void) {
    [NSApp nextEventMatchingMask:0
                       untilDate:[NSDate dateWithTimeIntervalSinceNow:.03]
                          inMode:NSDefaultRunLoopMode
                         dequeue:NO];
}
static void legacySheets(NSApplication *app,NSWindow *doc) {
    NSWindow *sheet=window(@"Legacy asynchronous"),*peer=window(@"Other document");
    [peer orderFront:nil];
    int prior=((ClickView *)doc.contentView).clicks;
    LegacySheetContext context={.cookie=UINT64_C(0xfedcba9876543210),.sheet=(__bridge void *)sheet};
    __weak LegacySheetDelegate *weakDelegate;
    @autoreleasepool {
        LegacySheetDelegate *delegate=[LegacySheetDelegate new];delegate.expectedContext=&context;weakDelegate=delegate;
        [app beginSheet:sheet modalForWindow:doc modalDelegate:delegate didEndSelector:@selector(sheetEnded:code:context:) contextInfo:&context];
        delegate=nil;
        CHECK(weakDelegate && !context.calls && sheet.sheetParent==doc && doc.attachedSheet==sheet && !app.modalWindow);
        [app sendEvent:click(doc)];[app sendEvent:click(sheet)];[app sendEvent:click(peer)];
        CHECK(((ClickView *)doc.contentView).clicks==prior && ((ClickView *)sheet.contentView).clicks==1 && ((ClickView *)peer.contentView).clicks==1);
        [app endSheet:sheet returnCode:-23];
        CHECK(context.calls==1 && context.code==-23 && context.attachedDuringCallback && !sheet.sheetParent && !doc.attachedSheet);
        [app endSheet:sheet returnCode:77];CHECK(context.calls==1);
        [app sendEvent:click(doc)];CHECK(((ClickView *)doc.contentView).clicks==prior+1);
    }
    CHECK(!weakDelegate && legacyDelegateReleases==1);
    [app beginSheet:sheet modalForWindow:doc modalDelegate:nil didEndSelector:@selector(sheetEnded:code:context:) contextInfo:NULL];
    [app endSheet:sheet];CHECK(!doc.attachedSheet && context.calls==1);
    @autoreleasepool {
        LegacySheetDelegate *delegate=[LegacySheetDelegate new];weakDelegate=delegate;
        [app beginSheet:sheet modalForWindow:doc modalDelegate:delegate didEndSelector:NULL contextInfo:NULL];
        delegate=nil;CHECK(!weakDelegate);[app endSheet:sheet];
    }
    CHECK(legacyDelegateReleases==2);
    context.calls=0;context.attachedDuringCallback=NO;
    NSModalSession session=[app beginModalSessionForWindow:doc];
    @autoreleasepool {
        LegacySheetDelegate *delegate=[LegacySheetDelegate new];delegate.expectedContext=&context;weakDelegate=delegate;
        [app beginSheet:sheet modalForWindow:doc modalDelegate:delegate didEndSelector:@selector(sheetEnded:code:context:) contextInfo:&context];
        delegate=nil;CHECK(app.modalWindow==doc && doc.attachedSheet==sheet);
        [app endSheet:sheet];
        CHECK(context.calls==1 && context.code==NSModalResponseStop && context.attachedDuringCallback && !sheet.sheetParent && app.modalWindow==doc);
        CHECK([app runModalSession:session]==NSModalResponseContinue);
    }
    CHECK(!weakDelegate && legacyDelegateReleases==3);
    [app endModalSession:session];CHECK(!app.modalWindow);
    NSWindow *closing=window(@"Legacy parent close");
    context.calls=0;
    @autoreleasepool {
        LegacySheetDelegate *delegate=[LegacySheetDelegate new];delegate.expectedContext=&context;weakDelegate=delegate;
        [app beginSheet:sheet modalForWindow:closing modalDelegate:delegate didEndSelector:@selector(sheetEnded:code:context:) contextInfo:&context];
        delegate=nil;[closing close];
        CHECK(context.calls==1 && context.code==NSModalResponseAbort && context.attachedDuringCallback && !sheet.sheetParent && !closing.attachedSheet);
    }
    CHECK(!weakDelegate && legacyDelegateReleases==4);
    [sheet close];[peer close];
}
static void filePanels(NSWindow *parent) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSURL *dir=[NSURL fileURLWithPath:folder isDirectory:YES];
    CHECK([fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    @try {
        for (NSString *name in @[@"a.wav",@"b.wav",@"ignore.txt"])
            CHECK([fm createFileAtPath:[folder stringByAppendingPathComponent:name] contents:nil attributes:nil]);
        NSOpenPanel *open=NSOpenPanel.openPanel;
        open.directoryURL=dir; open.allowedFileTypes=@[@"wav"]; open.allowsMultipleSelection=YES;
        __block NSModalResponse result=-1;
        [open beginSheetModalForWindow:parent completionHandler:^(NSModalResponse code){ result=code; }];
        pump();
        NSTableView *table=nil;
        for (NSView *child in open.contentView.subviews)
            if ([child isKindOfClass:NSScrollView.class]) table=(NSTableView *)[(NSScrollView *)child documentView];
        CHECK(table.numberOfRows==2 && open.sheetParent==parent);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,2)] byExtendingSelection:NO];
        [open ok:nil];
        CHECK(result==NSModalResponseOK && open.URLs.count==2 &&
              [[open.URLs[0] lastPathComponent] isEqual:@"a.wav"] && [[open.URLs[1] lastPathComponent] isEqual:@"b.wav"]);
        [open beginSheetModalForWindow:parent completionHandler:^(NSModalResponse code){result=code;}];
        [open cancel:nil]; CHECK(result==NSModalResponseCancel && !open.URL && !open.URLs.count);
        __block NSUInteger modelessCompletions = 0;
        [open beginWithCompletionHandler:^(NSModalResponse code) {
            CHECK(code == NSModalResponseOK && !open.visible && open.URLs.count == 1);
            modelessCompletions++;
        }];
        CHECK(open.visible && !open.sheetParent && !NSApp.modalWindow && modelessCompletions == 0);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        [open ok:nil];
        CHECK(modelessCompletions == 1 && [open.URL.lastPathComponent isEqual:@"b.wav"]);
        [open beginWithCompletionHandler:^(NSModalResponse code) {
            CHECK(code == NSModalResponseCancel && !open.visible && !open.URL);
            modelessCompletions++;
        }];
        [open close];
        [open cancel:nil];
        CHECK(modelessCompletions == 2);
        NSSavePanel *save=NSSavePanel.savePanel;
        save.directoryURL=dir; save.allowedFileTypes=@[@"m3u"]; save.nameFieldStringValue=@"Playlist";
        [NSRunLoop.mainRunLoop performInModes:@[NSModalPanelRunLoopMode] block:^{ [save ok:nil]; }];
        CHECK([save runModal]==NSModalResponseOK && [save.URL.lastPathComponent isEqual:@"Playlist.m3u"]);
        CHECK(![fm fileExistsAtPath:save.URL.path]);
    } @finally { [fm removeItemAtURL:dir error:NULL]; }
}
int main(void) {
    @try {
        @autoreleasepool {
            NSApplication *app = NSApplication.sharedApplication;
            NSWindow *doc = window(@"Document"), *one = panel(@"One",NSWindowStyleMaskFullSizeContentView),
                     *two = panel(@"Two",NSWindowStyleMaskUtilityWindow), *critical = panel(@"Urgent",0);
            // macOS 26.6.2 public-state oracle: full-size frame/content are90,
            // while its layout area excludes28; the utility caption is19.
            CHECK(NSEqualSizes(one.frame.size,NSMakeSize(140,90)) && NSEqualSizes(one.contentLayoutRect.size,NSMakeSize(140,62)));
            CHECK(NSEqualSizes([one contentRectForFrameRect:one.frame].size,one.frame.size) && NSHeight(one.contentView.frame)==90);
            CHECK(NSHeight(two.frame)==109 && NSHeight(two.contentLayoutRect)==90 && two.minSize.height==69);
            CHECK(NSHeight(critical.frame)==118 && critical.minSize.height==78);
            NSButton *originalOneClose=[one standardWindowButton:NSWindowCloseButton];
            CHECK(doc.minSize.width==0 && doc.minSize.height==28 && NSEqualSizes(doc.contentMinSize,NSZeroSize));
            NSWindow *prestyled=panel(@"Prestyled",NSWindowStyleMaskDocModalWindow);
            CHECK(prestyled.isSheet && !prestyled.sheetParent && !prestyled.visible);
            sheetGeometry(prestyled,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskDocModalWindow,140,90);
            [prestyled close];
            [doc makeKeyAndOrderFront:nil];
            pump();
            NSMutableArray *codes = [NSMutableArray array];
            NSWindow *fromCompletion = window(@"From completion");
            [doc beginSheet:one
                completionHandler:^(NSModalResponse r) {
                  CHECK(one.sheetParent==doc && one.visible && one.isSheet);
                  [codes addObject:@(r)];
                  [doc beginSheet:fromCompletion completionHandler:nil];
                }];
            [doc beginSheet:two
                completionHandler:^(NSModalResponse r) {
                  [codes addObject:@(r)];
                }];
            [doc addChildWindow:one ordered:NSWindowAbove];
            [doc addChildWindow:two ordered:NSWindowAbove];
            CHECK(doc.sheets.count == 2 && doc.attachedSheet == one && one.sheetParent == doc &&
                  one.visible && !two.visible);
            CHECK([[one accessibilityAttributeValue:@"AXRole"] isEqual:NSAccessibilitySheetRole] &&
                  [one accessibilityAttributeValue:@"AXParent"] == doc &&
                  [one accessibilityAttributeValue:@"AXWindow"] == doc &&
                  one.contentView.accessibilityWindow == doc &&
                  one.contentView.accessibilityTopLevelUIElement == one &&
                  [doc.accessibilityChildren containsObject:one] &&
                  ![doc.accessibilityChildren containsObject:two]);
            sheetGeometry(one,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskFullSizeContentView|NSWindowStyleMaskDocModalWindow,140,90);
            [app sendEvent:click(doc)];
            [app sendEvent:click(one)];
            CHECK(((ClickView *)doc.contentView).clicks == 0 &&
                  ((ClickView *)one.contentView).clicks == 1);
            [doc beginCriticalSheet:critical
                  completionHandler:^(NSModalResponse r) {
                    [codes addObject:@(r)];
                  }];
            CHECK(doc.attachedSheet == critical && one.visible && critical.isKeyWindow);
            CHECK([doc.accessibilityChildren containsObject:one] &&
                  [doc.accessibilityChildren containsObject:critical]);
            sheetGeometry(critical,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskDocModalWindow,140,90);
            [critical setContentSize:NSMakeSize(150,100)];
            sheetGeometry(critical,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskDocModalWindow,150,100);
            [app sendEvent:click(one)];
            [app sendEvent:click(critical)];
            CHECK(((ClickView *)one.contentView).clicks == 1 &&
                  ((ClickView *)critical.contentView).clicks == 1);
            [doc endSheet:critical returnCode:9];
            CHECK(!critical.sheetParent && one.isKeyWindow);
            sheetGeometry(critical,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskDocModalWindow,150,100);
            [doc endSheet:one returnCode:23];
            CHECK(two.visible && two.isKeyWindow && !one.sheetParent);
            CHECK([[one accessibilityAttributeValue:@"AXRole"] isEqual:NSAccessibilityWindowRole] &&
                  ![doc.accessibilityChildren containsObject:one] &&
                  [doc.accessibilityChildren containsObject:two]);
            sheetGeometry(one,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskFullSizeContentView|NSWindowStyleMaskDocModalWindow,140,90);
            sheetGeometry(two,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskUtilityWindow|NSWindowStyleMaskDocModalWindow,140,90);
            [one orderOut:nil];CHECK(one.isSheet && !one.visible);
            [one orderFront:nil];
            CHECK(one.visible && !one.isSheet && !(one.styleMask&NSWindowStyleMaskDocModalWindow));
            CHECK(NSHeight(one.frame)==90 && NSHeight(one.contentLayoutRect)==62);
            CHECK([one standardWindowButton:NSWindowCloseButton] && [one standardWindowButton:NSWindowCloseButton]!=originalOneClose);
            [one orderOut:nil];
            [doc endSheet:two returnCode:41];
            CHECK(doc.attachedSheet == fromCompletion && fromCompletion.visible && !two.sheetParent);
            sheetGeometry(two,NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskUtilityWindow|NSWindowStyleMaskDocModalWindow,140,90);
            [doc endSheet:fromCompletion];
            CHECK(([codes isEqual:@[ @9, @23, @41 ]] && !doc.attachedSheet && !doc.sheets.count &&
                   doc.isKeyWindow));
            [app sendEvent:click(doc)];
            CHECK(((ClickView *)doc.contentView).clicks == 1);
            NSWindow *modal = window(@"Modal");
            NSModalSession token = [app beginModalSessionForWindow:modal];
            CHECK(app.modalWindow == modal && NSHeight(modal.frame)==118 && [modal standardWindowButton:NSWindowCloseButton]);
            [app postEvent:click(doc) atStart:NO];
            [app postEvent:click(modal) atStart:NO];
            CHECK([app runModalSession:token] == NSModalResponseContinue);
            CHECK(((ClickView *)doc.contentView).clicks == 1 &&
                  ((ClickView *)modal.contentView).clicks == 1);
            [app stopModalWithCode:52];
            CHECK([app runModalSession:token] == 52);
            [app endModalSession:token];
            [modal orderOut:nil];
            [NSRunLoop.mainRunLoop
                performInModes:@[ NSModalPanelRunLoopMode ]
                         block:^{
                           CHECK(app.modalWindow == modal);
                           NSModalSession nested = [app beginModalSessionForWindow:one];
                           CHECK(!one.isSheet && !(one.styleMask&NSWindowStyleMaskDocModalWindow));
                           CHECK(NSHeight(one.frame)==90 && NSHeight(one.contentLayoutRect)==62);
                           CHECK([one standardWindowButton:NSWindowCloseButton] && [one standardWindowButton:NSWindowCloseButton]!=originalOneClose);
                           [app abortModal];
                           CHECK([app runModalSession:nested] == NSModalResponseAbort);
                           [app endModalSession:nested];
                           [one orderOut:nil];
                           CHECK(app.modalWindow == modal);
                           [app stopModalWithCode:73];
                         }];
            CHECK([app runModalForWindow:modal] == 73 && !app.modalWindow);
            [modal orderOut:nil];
            NSError *error =
                [NSError errorWithDomain:@"probe"
                                    code:4
                                userInfo:@{
                                    NSLocalizedDescriptionKey : @"Question",
                                    NSLocalizedRecoverySuggestionErrorKey : @"Try again?",
                                    NSLocalizedRecoveryOptionsErrorKey : @[ @"Try", @"Cancel" ]
                                }];
            NSAlert *alert = [NSAlert alertWithError:error];
            CHECK(alert.buttons.count == 2 && [alert.informativeText isEqual:@"Try again?"]);
            NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 21)];
            alert.accessoryView = accessory;
            alert.showsSuppressionButton = YES;
            __block NSInteger answer = 0;
            [alert beginSheetModalForWindow:doc
                          completionHandler:^(NSModalResponse r) {
                            answer = r;
                          }];
            CHECK(accessory.window == alert.window &&
                  alert.suppressionButton.window == alert.window &&
                  doc.attachedSheet == alert.window);
            pump();
            [app sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                  location:NSZeroPoint
                                             modifierFlags:0
                                                 timestamp:1
                                              windowNumber:alert.window.windowNumber
                                                   context:nil
                                                characters:@"\r"
                               charactersIgnoringModifiers:@"\r"
                                                 isARepeat:NO
                                                   keyCode:36]];
            CHECK(answer == NSAlertFirstButtonReturn && !alert.window.visible);
            [NSRunLoop.mainRunLoop performInModes:@[ NSModalPanelRunLoopMode ]
                                            block:^{
                                              [alert.buttons[1] performClick:nil];
                                            }];
            CHECK([alert runModal] == NSAlertSecondButtonReturn);
            NSAlert *legacy=[NSAlert alertWithMessageText:@"Legacy" defaultButton:@"Proceed" alternateButton:@"Decline"
                otherButton:@"Later" informativeTextWithFormat:@"%@ %d",@"Detail",7];
            CHECK([legacy.informativeText isEqual:@"Detail 7"] && legacy.buttons.count==3);
            for(NSUInteger i=0;i<3;++i) {
                NSInteger expected[]={NSAlertDefaultReturn,NSAlertAlternateReturn,NSAlertOtherReturn};
                [NSRunLoop.mainRunLoop performInModes:@[NSModalPanelRunLoopMode] block:^{ [legacy.buttons[i] performClick:nil]; }];
                CHECK([legacy runModal]==expected[i]);
            }
            legacySheets(app,doc);
            filePanels(doc);
            NSWindow *cancelled = window(@"Pending");
            [doc beginSheet:cancelled
                completionHandler:^(NSModalResponse r) {
                  answer = r;
                }];
            [doc close];
            CHECK(answer == NSModalResponseAbort && !cancelled.visible);
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-dialogs:xdg parents sheet queue critical priority nested modal return alert keyboard legacy delegate context lifetime native DocModal geometry");
    return 0;
}
