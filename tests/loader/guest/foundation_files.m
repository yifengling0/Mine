/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <sys/xattr.h>
#include <unistd.h>

static void checkFileHandleReadiness(NSData *payload, NSURL *fileURL) {
    NSPipe *pipe = [NSPipe pipe];
    NSFileHandle *reader = pipe.fileHandleForReading;
    NSFileHandle *writer = pipe.fileHandleForWriting;
    dispatch_semaphore_t readDone = dispatch_semaphore_create(0);
    dispatch_semaphore_t writeDone = dispatch_semaphore_create(0);
    reader.readabilityHandler = ^(NSFileHandle *handle) {
        CHECK(handle == reader && handle.readabilityHandler);
        CHECK([handle.availableData isEqual:payload]);
        handle.readabilityHandler = nil;
        dispatch_semaphore_signal(readDone);
    };
    writer.writeabilityHandler = ^(NSFileHandle *handle) {
        CHECK(handle == writer && handle.writeabilityHandler);
        handle.writeabilityHandler = nil;
        [handle writeData:payload];
        dispatch_semaphore_signal(writeDone);
    };
    CHECK(dispatch_semaphore_wait(writeDone, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0);
    CHECK(dispatch_semaphore_wait(readDone, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0);
    CHECK(!reader.readabilityHandler && !writer.writeabilityHandler);

    // Replacing a pending pipe handler leaves no stale callback after EOF.
    reader.readabilityHandler = ^(NSFileHandle *handle) { CHECK(NO); };
    reader.readabilityHandler = ^(NSFileHandle *handle) {
        CHECK(handle.availableData.length == 0);
        [handle closeFile];
        dispatch_semaphore_signal(readDone);
    };
    [writer closeFile];
    CHECK(dispatch_semaphore_wait(readDone, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0);
    CHECK(!reader.readabilityHandler);

    NSFileHandle *regular = [NSFileHandle fileHandleForReadingFromURL:fileURL error:NULL];
    regular.readabilityHandler = ^(NSFileHandle *handle) {
        CHECK([handle.availableData isEqual:payload]);
        [handle closeFile];
        dispatch_semaphore_signal(readDone);
    };
    CHECK(dispatch_semaphore_wait(readDone, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0);
    CHECK(!regular.readabilityHandler);
#if !OS_OBJECT_USE_OBJC
    dispatch_release(readDone);
    dispatch_release(writeDone);
#endif
}

int main(void) {
    @autoreleasepool {
        char tmp[] = "/tmp/mine-files-XXXXXX";
        CHECK(mkdtemp(tmp));
        NSString *root = [NSString stringWithUTF8String:tmp];
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *base = [NSURL fileURLWithPath:root isDirectory:YES];
        NSURL *sub = [base URLByAppendingPathComponent:@"d/子" isDirectory:YES];
        NSError *e = nil;
        CHECK([fm createDirectoryAtURL:sub
            withIntermediateDirectories:YES
                             attributes:@{
                                 NSFilePosixPermissions : @0700
                             }
                                  error:&e]);
        NSURL *f = [sub URLByAppendingPathComponent:@"value"];
        NSData *d = [@"abcdef" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([d writeToURL:f options:NSDataWritingWithoutOverwriting error:&e]);
        checkFileHandleReadiness(d, f);
        NSArray *displayComponents = [fm componentsToDisplayForPath:f.path];
        CHECK([displayComponents isEqual:f.path.pathComponents]);
        CHECK([displayComponents[displayComponents.count - 2] isEqualToString:@"子"]);
        CHECK([[fm componentsToDisplayForPath:@"/"] isEqual:@[@"/"]]);
        CHECK(![fm componentsToDisplayForPath:[sub.path stringByAppendingPathComponent:@"missing"]]);
        NSFileHandle *h = [NSFileHandle fileHandleForUpdatingURL:f error:&e];
        CHECK(h && [[h readDataOfLength:2] isEqual:[d subdataWithRange:NSMakeRange(0, 2)]]);
        [h seekToFileOffset:1];
        [h writeData:[@"Z" dataUsingEncoding:NSUTF8StringEncoding]];
        [h truncateFileAtOffset:3];
        [h synchronizeFile];
        CHECK([h seekToEndOfFile] == 3);
        [h closeFile];
        @try {
            [h readDataOfLength:1];
            CHECK(0);
        } @catch (NSException *ex) {
            CHECK([ex.name isEqual:NSFileHandleOperationException]);
        }
        CHECK([[NSString stringWithContentsOfURL:f encoding:NSUTF8StringEncoding
                                           error:&e] isEqual:@"aZc"]);
        id value = nil;
        CHECK([f getResourceValue:&value forKey:NSURLFileSizeKey error:&e] &&
              [value intValue] == 3);
        CHECK([fm setAttributes:@{NSFileBusy:@YES} ofItemAtPath:f.path error:&e]);
        CHECK([[fm attributesOfItemAtPath:f.path error:&e][NSFileBusy] boolValue]);
        CHECK([fm setAttributes:@{NSFileBusy:@NO} ofItemAtPath:f.path error:&e]);
        CHECK([[fm attributesOfItemAtPath:f.path error:&e][NSFileBusy] isEqual:@NO]);
        const char imported[] = "0083;65000000;Archive Browser;00000000-0000-0000-0000-000000000001";
        CHECK(!setxattr(f.fileSystemRepresentation, "com.apple.quarantine", imported, sizeof(imported) - 1, 0, 0));
        CHECK([f getResourceValue:&value forKey:NSURLQuarantinePropertiesKey error:&e]);
        CHECK([value[@"LSQuarantineAgentName"] isEqual:@"Archive Browser"]);
        CHECK([value[@"LSQuarantineTimeStamp"] timeIntervalSince1970] == 0x65000000);
        NSDictionary *quarantine = @{@"LSQuarantineAgentName":@"Archive 拷贝",
            @"LSQuarantineTimeStamp":[NSDate dateWithTimeIntervalSince1970:1700000000],
            @"LSQuarantineType":@"LSQuarantineTypeWebDownload",
            @"LSQuarantineOriginURL":[NSURL URLWithString:@"https://example.invalid/"]};
        CHECK([f setResourceValue:quarantine forKey:NSURLQuarantinePropertiesKey error:&e]);
        NSURL *sameFile = [NSURL fileURLWithPath:f.path];
        CHECK([sameFile getResourceValue:&value forKey:NSURLQuarantinePropertiesKey error:&e]);
        CHECK([value isEqual:quarantine]);
        CHECK(![f setResourceValue:@{@"LSQuarantineOriginURL":@1}
                           forKey:NSURLQuarantinePropertiesKey error:&e]);
        CHECK([f setResourceValue:NSNull.null forKey:NSURLQuarantinePropertiesKey error:&e]);
        CHECK([sameFile getResourceValue:&value forKey:NSURLQuarantinePropertiesKey error:&e] && !value);
        CHECK([fm attributesOfItemAtPath:sub.path error:&e].filePosixPermissions == 0700);
        NSString *symlink = [sub.path stringByAppendingPathComponent:@"again"];
        CHECK([fm createSymbolicLinkAtPath:symlink withDestinationPath:@".." error:&e]);
        NSURL *relativeLink=[sub URLByAppendingPathComponent:@"url-link"];
        CHECK([fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"."] error:&e]);
        CHECK([[fm destinationOfSymbolicLinkAtPath:relativeLink.path error:&e] isEqual:@"."]);
        CHECK([fm removeItemAtURL:relativeLink error:&e]);
        CHECK([fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"value" relativeToURL:sub] error:&e]);
        CHECK([[fm destinationOfSymbolicLinkAtPath:relativeLink.path error:&e] isEqual:f.path]);
        CHECK([fm removeItemAtURL:relativeLink error:&e]);
        CHECK(![fm createSymbolicLinkAtURL:relativeLink withDestinationURL:[NSURL URLWithString:@"https://example.invalid/value"] error:&e]);
        CHECK(![fm fileExistsAtPath:relativeLink.path]);
        CHECK([fm subpathsOfDirectoryAtPath:root error:&e].count == 4);
        NSURL *copy = [base URLByAppendingPathComponent:@"copy" isDirectory:YES];
        CHECK([fm copyItemAtURL:sub toURL:copy error:&e] && [fm contentsEqualAtPath:copy.path
                                                                            andPath:sub.path]);
        NSURL *inner = [copy URLByAppendingPathComponent:@"inner" isDirectory:YES];
        CHECK(![fm copyItemAtURL:copy toURL:inner error:&e] && ![fm fileExistsAtPath:inner.path]);
        CHECK(![fm moveItemAtURL:sub toURL:copy error:&e] && e.code == 516);
        NSURL *renamed = [base URLByAppendingPathComponent:@"renamed" isDirectory:YES];
        CHECK([fm moveItemAtURL:copy toURL:renamed error:&e] && ![fm fileExistsAtPath:copy.path]);
        NSURLRelationship relation = NSURLRelationshipOther;
        CHECK([fm getRelationship:&relation ofDirectoryAtURL:base toItemAtURL:renamed error:&e] &&
              relation == NSURLRelationshipContains);
        NSPipe *pipe = [NSPipe pipe];
        NSFileHandle *input = pipe.fileHandleForReading;
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        __block NSUInteger ready = 0;
        id observer = [center addObserverForName:NSFileHandleDataAvailableNotification object:input
            queue:nil usingBlock:^(NSNotification *note) {
                CHECK(note.object == input && !note.userInfo[NSFileHandleNotificationDataItem]);
                ++ready;
            }];
        [input waitForDataInBackgroundAndNotify];
        [pipe.fileHandleForWriting writeData:d];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (!ready && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline];
        [center removeObserver:observer];
        CHECK(ready == 1);
        CHECK([pipe.fileHandleForWriting closeAndReturnError:&e]);
        CHECK([input.readDataToEndOfFile isEqual:d]);
        CHECK([fm removeItemAtURL:renamed error:&e] && [fm fileExistsAtPath:sub.path]);
        CHECK([fm removeItemAtURL:base error:&e] && ![fm fileExistsAtPath:root]);
    }
    puts("foundation-files:descriptors pipe tree symlink no-overwrite move attributes");
    return 0;
}
