/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFURL.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "URL content type line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 2);
        NSString *root = [NSString stringWithUTF8String:argv[1]];
        NSString *path = [root stringByAppendingPathComponent:@"archive.zip"];
        CHECK([[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil]);
        NSURL *file = [NSURL fileURLWithPath:path];
        UTType *contentType = nil;
        NSString *identifier = nil;
        CHECK([file getResourceValue:&contentType forKey:NSURLContentTypeKey error:NULL]);
        CHECK(contentType && [contentType respondsToSelector:@selector(identifier)]);
        CHECK([file getResourceValue:&identifier forKey:NSURLTypeIdentifierKey error:NULL]);
        CHECK([identifier isEqualToString:@"com.pkware.zip-archive"] && [identifier isEqual:contentType.identifier]);
        NSURL *directory = [NSURL fileURLWithPath:root isDirectory:YES];
        CHECK([directory getResourceValue:&contentType forKey:NSURLContentTypeKey error:NULL]);
        CHECK([contentType.identifier isEqualToString:@"public.folder"]);
        CFArrayRef keys = (CFArrayRef)@[NSURLContentTypeKey, NSURLTypeIdentifierKey];
        CFDictionaryRef values = CFURLCopyResourcePropertiesForKeys((CFURLRef)file, keys, NULL);
        CHECK(values);
        NSDictionary *properties = (NSDictionary *)values;
        CHECK([[(UTType *)properties[NSURLContentTypeKey] identifier] isEqual:identifier]);
        CHECK([properties[NSURLTypeIdentifierKey] isEqual:identifier]);
        CFRelease(values);
        puts("NSURL and CFURL content-type resource values passed");
    }
    return 0;
}
