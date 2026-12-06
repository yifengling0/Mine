/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <unistd.h>

@interface GenericDataDocument : NSDocument @end
@implementation GenericDataDocument @end
@interface PlainTextDocument : NSDocument @end
static NSUInteger contentReads,typedInitializers,windowMakes,windowShows;
@interface RecoveryWindowController : NSWindowController @end
@implementation RecoveryWindowController
// A deferred real window lets this fixture test document/controller ownership
// without opening a desktop window. The original-app smoke covers presentation.
- (void)showWindow:(id)sender { windowShows++; }
@end
@interface PlainTextDocument ()
@property(copy) NSData *loadedData;
@end
@implementation PlainTextDocument
- (instancetype)initWithType:(NSString *)type error:(NSError **)error {
    typedInitializers++;
    return [super initWithType:type error:error];
}
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)type error:(NSError **)error {
    contentReads++;
    if (error) *error=nil;
    self.loadedData=data;
    return YES;
}
- (void)makeWindowControllers {
    if (self.windowControllers.count) return;
    windowMakes++;
    NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,160,90)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    [self addWindowController:[[RecoveryWindowController alloc] initWithWindow:window]];
}
@end
@interface AuthoredNoteDocument : NSDocument @end
@implementation AuthoredNoteDocument @end
@interface LegacyNoteDocument : NSDocument @end
@implementation LegacyNoteDocument @end

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSDocumentController *controller=NSDocumentController.sharedDocumentController;
        if (argc == 2) {
            NSString *path = [NSString stringWithUTF8String:argv[1]];
            NSURL *url = [NSURL fileURLWithPath:path];
            CHECK(setenv("MINE_OPEN_DOCUMENT", path.fileSystemRepresentation, 1) == 0);
            [NSApplication.sharedApplication finishLaunching];
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
            while (![controller documentForURL:url] && deadline.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
            PlainTextDocument *opened = (id)[controller documentForURL:url];
            CHECK([opened isKindOfClass:PlainTextDocument.class] && controller.documents.count == 1);
            CHECK([opened.loadedData isEqual:[NSData dataWithContentsOfURL:url]]);
            CHECK(windowMakes == 1 && windowShows == 1);
            [opened close];
            puts("documents:launch opens the document through the declared controller");
            return 0;
        }
        for (NSString *type in @[@"public.data", @"public.plain-text", @"PUBLIC.PLAIN-TEXT",
                                 @"public.utf8-plain-text", @"org.mine.compat.note",
                                 @"org.mine.compat.detailed-note", @"Authored Note", @"Legacy Note",
                                 @"org.mine.not-declared", @"org.mine.unavailable"]) {
            Class selected=[controller documentClassForType:type];
            printf("document-class|%s|%s\n",type.UTF8String,
                   selected ? NSStringFromClass(selected).UTF8String : "(nil)");
        }
        fflush(stdout);
        CHECK([controller documentClassForType:@"public.data"]==GenericDataDocument.class);
        CHECK([controller documentClassForType:@"public.plain-text"]==PlainTextDocument.class);
        CHECK([controller documentClassForType:@"org.mine.compat.note"]==PlainTextDocument.class);
        CHECK([controller documentClassForType:@"org.mine.compat.detailed-note"]==PlainTextDocument.class);
        CHECK([controller documentClassForType:@"Legacy Note"]==LegacyNoteDocument.class);
        CHECK([controller documentClassForType:@"org.mine.not-declared"]==Nil);
        CHECK([controller documentClassForType:@"org.mine.unavailable"]==Nil);
        CHECK([controller.defaultType isEqual:@"Legacy Note"]);

        NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"mine-document-reopen-%d",getpid()]];
        NSFileManager *files=NSFileManager.defaultManager;
        CHECK([files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
        NSURL *source=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"autosaved.txt"]];
        NSURL *original=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"original.txt"]];
        NSURL *missing=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"missing.txt"]];
        NSData *data=[@"actual autosaved contents" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *old=[@"old on-disk contents" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([data writeToURL:source options:0 error:NULL]);
        CHECK([old writeToURL:original options:0 error:NULL]);
        NSError *error=[NSError errorWithDomain:@"fixture" code:1 userInfo:nil];
        CHECK([[controller typeForContentsOfURL:source error:&error] isEqual:@"public.plain-text"]);
        CHECK(error==nil);
        PlainTextDocument *made=(id)[controller makeDocumentForURL:original withContentsOfURL:source
            ofType:@"public.plain-text" error:&error];
        CHECK(made!=nil&&error==nil);
        CHECK([made.loadedData isEqual:data]);
        CHECK([made.fileURL isEqual:original]&&[made.autosavedContentsFileURL isEqual:source]);
        CHECK([made.fileType isEqual:@"public.plain-text"]&&made.fileModificationDate!=nil);
        CHECK(made.isDocumentEdited&&made.windowControllers.count==0);
        CHECK(controller.documents.count==0&&typedInitializers==0);
        [made close];

        CHECK([controller reopenDocumentForURL:original withContentsOfURL:source error:&error]);
        CHECK(error==nil&&controller.documents.count==1);
        PlainTextDocument *opened=(id)[controller documentForURL:original];
        CHECK([opened.loadedData isEqual:data]&&opened.windowControllers.count==1);
        NSWindowController *windowController=opened.windowControllers.firstObject;
        CHECK(windowController.document==opened&&windowController.window.windowController==windowController);
        CHECK([controller documentForWindow:windowController.window]==opened);
        CHECK(windowMakes==1&&windowShows==1);
        NSUInteger before=contentReads;
        CHECK([controller reopenDocumentForURL:original withContentsOfURL:missing error:&error]);
        CHECK(error==nil&&contentReads==before&&windowMakes==1&&windowShows==2);
        CHECK(controller.documents.count==1);
        [opened close];
        CHECK(controller.documents.count==0&&windowController.document==nil);
        CHECK(![controller reopenDocumentForURL:original withContentsOfURL:missing error:&error]);
        CHECK(error!=nil&&controller.documents.count==0&&windowMakes==1);
        CHECK([files fileExistsAtPath:missing.path]==NO);
        CHECK([controller makeDocumentForURL:original withContentsOfURL:source
            ofType:@"org.mine.not-declared" error:&error]==nil);
        CHECK(error!=nil&&controller.documents.count==0);
        CHECK([controller typeForContentsOfURL:nil error:&error]==nil&&error!=nil);
        CHECK([controller reopenDocumentForURL:nil withContentsOfURL:source error:&error]);
        CHECK(error==nil&&controller.documents.count==1);
        opened=(id)controller.documents.firstObject;
        CHECK(opened.fileURL==nil&&[opened.autosavedContentsFileURL isEqual:source]);
        CHECK([opened.loadedData isEqual:data]&&opened.isDocumentEdited);
        [opened close];
        PlainTextDocument *direct=[[PlainTextDocument alloc] initWithContentsOfURL:source
            ofType:@"public.plain-text" error:&error];
        CHECK(direct!=nil&&error==nil&&[direct.loadedData isEqual:data]);
        CHECK(!direct.isDocumentEdited&&[direct.fileURL isEqual:source]&&direct.fileModificationDate!=nil);
        CHECK(typedInitializers==0);
        CHECK([files removeItemAtPath:directory error:NULL]);
        puts("documents:real read recovery identity errors controller ownership");
    }
    return 0;
}
