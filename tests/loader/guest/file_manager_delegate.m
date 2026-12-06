/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "NSFileManager delegate line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

@interface FixtureDelegate : NSObject <NSFileManagerDelegate>
@property BOOL copyChildFiltered, moveFiltered, linkAllowed, copyErrorAccepted, removeChildFiltered;
@property BOOL removeErrorAccepted, throwOnRemove;
@end

@implementation FixtureDelegate
- (BOOL)fileManager:(NSFileManager *)manager shouldCopyItemAtPath:(NSString *)source toPath:(NSString *)destination {
    if (![source.lastPathComponent isEqual:@"skip"]) return YES;
    self.copyChildFiltered = [destination.lastPathComponent isEqual:@"skip"];
    return NO;
}
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    copyingItemAtPath:(NSString *)source toPath:(NSString *)destination {
    self.copyErrorAccepted = error && [destination.lastPathComponent isEqual:@"copy"];
    return self.copyErrorAccepted;
}
- (BOOL)fileManager:(NSFileManager *)manager shouldMoveItemAtPath:(NSString *)source toPath:(NSString *)destination {
    self.moveFiltered = YES;
    return NO;
}
- (BOOL)fileManager:(NSFileManager *)manager shouldLinkItemAtURL:(NSURL *)source toURL:(NSURL *)destination {
    self.linkAllowed = source.fileURL && destination.fileURL;
    return self.linkAllowed;
}
- (BOOL)fileManager:(NSFileManager *)manager shouldRemoveItemAtURL:(NSURL *)path {
    if (self.throwOnRemove && [path.lastPathComponent isEqual:@"keep"])
        @throw [NSException exceptionWithName:@"FixtureDelegate" reason:@"stop removal" userInfo:nil];
    if (![path.lastPathComponent isEqual:@"keep"]) return YES;
    self.removeChildFiltered = YES;
    return NO;
}
- (BOOL)fileManager:(NSFileManager *)manager shouldProceedAfterError:(NSError *)error
    removingItemAtURL:(NSURL *)path {
    self.removeErrorAccepted = error && [path.lastPathComponent isEqual:@"missing"];
    return self.removeErrorAccepted;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        NSFileManager *manager = [NSFileManager new];
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        NSString *source = [root stringByAppendingPathComponent:@"source"];
        NSString *dest = [root stringByAppendingPathComponent:@"copy"];
        NSString *linked = [root stringByAppendingPathComponent:@"linked"];
        NSString *keep = [source stringByAppendingPathComponent:@"keep"];
        NSString *skip = [source stringByAppendingPathComponent:@"skip"];
        CHECK([manager createDirectoryAtPath:source withIntermediateDirectories:NO attributes:nil error:NULL]);
        CHECK([manager createFileAtPath:keep contents:nil attributes:nil]);
        CHECK([manager createFileAtPath:skip contents:nil attributes:nil]);
        FixtureDelegate *delegate = [FixtureDelegate new];
        @autoreleasepool {
            manager.delegate = delegate;
            CHECK([manager copyItemAtPath:source toPath:dest error:NULL] && delegate.copyChildFiltered);
            CHECK([manager fileExistsAtPath:[dest stringByAppendingPathComponent:@"keep"]]);
            CHECK(![manager fileExistsAtPath:[dest stringByAppendingPathComponent:@"skip"]]);
            CHECK([manager copyItemAtPath:source toPath:dest error:NULL] && delegate.copyErrorAccepted);
            CHECK([manager moveItemAtPath:source toPath:[root stringByAppendingPathComponent:@"moved"] error:NULL]);
            CHECK(delegate.moveFiltered && [manager fileExistsAtPath:source]);
            CHECK([manager linkItemAtURL:[NSURL fileURLWithPath:keep]
                                   toURL:[NSURL fileURLWithPath:linked] error:NULL] && delegate.linkAllowed);
            NSDictionary *a = [manager attributesOfItemAtPath:keep error:NULL];
            NSDictionary *b = [manager attributesOfItemAtPath:linked error:NULL];
            CHECK(a && [a[NSFileSystemFileNumber] isEqual:b[NSFileSystemFileNumber]]);
            NSURL *sourceURL = [NSURL fileURLWithPath:source];
            delegate.throwOnRemove = YES;
            BOOL caught = NO;
            @try {
                [manager removeItemAtURL:sourceURL error:NULL];
            } @catch (NSException *exception) {
                caught = [exception.name isEqual:@"FixtureDelegate"];
            }
            CHECK(caught && [manager fileExistsAtPath:keep]);
            delegate.throwOnRemove = NO;
            CHECK([manager removeItemAtURL:sourceURL error:NULL]);
            CHECK(delegate.removeChildFiltered && [manager fileExistsAtPath:keep] && ![manager fileExistsAtPath:skip]);
            CHECK([manager removeItemAtURL:[sourceURL URLByAppendingPathComponent:@"missing"] error:NULL]);
            CHECK(delegate.removeErrorAccepted);
        }
        [delegate release];
        CHECK(manager.delegate == nil);
        [manager release];
        puts("NSFileManager copy, move, link and remove delegates passed");
    }
    return 0;
}
