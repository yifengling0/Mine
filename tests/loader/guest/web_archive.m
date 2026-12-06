/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

int main(void) {
    @autoreleasepool {
        NSData *body = [@"<p>中文</p>" dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *main = @{@"WebResourceData": body,
            @"WebResourceURL": @"https://example.test/index.html",
            @"WebResourceMIMEType": @"text/html", @"WebResourceTextEncodingName": @"UTF-8"};
        NSDictionary *image = @{@"WebResourceData": [NSData data],
            @"WebResourceURL": @"https://example.test/picture.png", @"WebResourceMIMEType": @"image/png"};
        NSDictionary *child = @{@"WebMainResource": main};
        NSDictionary *fixture = @{@"WebMainResource": main, @"WebSubresources": @[image],
                                @"WebSubframeArchives": @[child]};
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:fixture
            format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        CHECK(xml);
        WebArchive *decoded = [[[WebArchive alloc] initWithData:xml] autorelease];
        CHECK([decoded.mainResource.data isEqual:body]);
        CHECK([decoded.mainResource.textEncodingName isEqual:@"UTF-8"]);
        CHECK([decoded.mainResource.URL.absoluteString isEqual:main[@"WebResourceURL"]]);
        CHECK(decoded.subresources.count == 1 && decoded.subframeArchives.count == 1);
        CHECK([[[decoded.subresources firstObject] MIMEType] isEqual:@"image/png"]);
        CHECK(![[decoded.subframeArchives firstObject] subresources]);
        CHECK([decoded.data isEqual:xml]);

        WebArchive *created = [[[WebArchive alloc] initWithMainResource:decoded.mainResource
            subresources:decoded.subresources subframeArchives:decoded.subframeArchives] autorelease];
        NSPropertyListFormat format = 0;
        NSDictionary *parsed = [NSPropertyListSerialization propertyListWithData:created.data
            options:NSPropertyListImmutable format:&format error:NULL];
        CHECK(format == NSPropertyListBinaryFormat_v1_0);
        CHECK([fixture isEqual:parsed]);
        NSData *keyed = [NSKeyedArchiver archivedDataWithRootObject:created];
        WebArchive *unkeyed = [NSKeyedUnarchiver unarchiveObjectWithData:keyed];
        CHECK([unkeyed.mainResource.URL isEqual:decoded.mainResource.URL]);
        CHECK([unkeyed.mainResource.data isEqual:body]);
        CHECK(unkeyed.subresources.count == 1 && unkeyed.subframeArchives.count == 1);
        CHECK(![[[WebArchive alloc] initWithData:[NSData data]] autorelease]);
        CHECK(![[[WebArchive alloc] initWithMainResource:decoded.mainResource
            subresources:@[@"invalid"] subframeArchives:nil] autorelease]);
        puts("web archive: resources, nested frames, and keyed coding");
    }
    return 0;
}
