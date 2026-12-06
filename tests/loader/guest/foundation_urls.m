/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
        CHECK([letters characterIsMember:'A'] && [letters longCharacterIsMember:0x10428] &&
              [letters hasMemberInPlane:1] && ![letters hasMemberInPlane:17]);
        NSMutableCharacterSet *spaces =
            [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
        [spaces addCharactersInString:@"🧪"];
        CHECK([[@"🧪  café\n" stringByTrimmingCharactersInSet:spaces] isEqual:@"café"]);
        NSRange r = [@"a🧪b" rangeOfCharacterFromSet:spaces];
        CHECK(r.location == 1 && r.length == 2);
        CHECK([[@"a /é?"
            stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet
                                                                   .URLPathAllowedCharacterSet]
            isEqual:@"a%20/%C3%A9%3F"]);
        CHECK([@"%FF" stringByRemovingPercentEncoding] == nil &&
              [@"%2" stringByRemovingPercentEncoding] == nil);
        CHECK([[@"中+%E9%20x" stringByReplacingPercentEscapesUsingEncoding:NSISOLatin1StringEncoding]
               isEqual:@"中+é x"]);
        CHECK([[@"café /" stringByAddingPercentEscapesUsingEncoding:NSISOLatin1StringEncoding]
               isEqual:@"caf%E9%20/"]);
        CHECK([@"%3中" stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding] == nil);
        NSURL *base = [NSURL URLWithString:@"http://u:p@example.test:8010/a/b/c?old"];
        NSData *relativeData = [@"../%E4%B8%AD?q=%26" dataUsingEncoding:NSUTF8StringEncoding];
        NSURL *dataURL = [NSURL URLWithDataRepresentation:relativeData relativeToURL:base];
        CHECK([dataURL.absoluteString isEqual:@"http://u:p@example.test:8010/a/%E4%B8%AD?q=%26"]);
        CHECK(dataURL.baseURL == base && [dataURL.dataRepresentation isEqual:relativeData]);
        CHECK(![NSURL URLWithDataRepresentation:[NSData dataWithBytes:"\xff" length:1] relativeToURL:nil]);
        NSDictionary *cases = @{
            @"../d" : @"http://u:p@example.test:8010/a/d",
            @"./" : @"http://u:p@example.test:8010/a/b/",
            @"../../../z" : @"http://u:p@example.test:8010/z",
            @"?" : @"http://u:p@example.test:8010/a/b/c?",
            @"#f" : @"http://u:p@example.test:8010/a/b/c?old#f",
            @"//another/a//b" : @"http://another/a//b",
            @"/x/.//y" : @"http://u:p@example.test:8010/x//y"
        };
        for (NSString *key in cases) {
            NSURL *u = [NSURL URLWithString:key relativeToURL:base];
            CHECK([u.absoluteString isEqual:cases[key]] && [u.relativeString isEqual:key] &&
                  u.baseURL == base);
        }
        CHECK([base.host isEqual:@"example.test"] && base.port.intValue == 8010 &&
              [base.password isEqual:@"p"]);
        CHECK(![NSURL URLWithString:@"http://host/%XZ"] && ![NSURL URLWithString:@"http://[bad"]);
        NSURLComponents *c =
            [NSURLComponents componentsWithString:@"https://[::1]/m?flag&empty=&q=a+b&q=a%26b#ok"];
        NSArray *items = c.queryItems;
        CHECK(items.count == 4 && [items[0] value] == nil && [[items[1] value] isEqual:@""] &&
              [[items[2] value] isEqual:@"a+b"] && [[items[3] value] isEqual:@"a&b"]);
        c.path = @"/中 文";
        c.queryItems = @[
            [NSURLQueryItem queryItemWithName:@"x&y" value:@"a=b+"],
            [NSURLQueryItem queryItemWithName:@"x" value:nil]
        ];
        CHECK([c.string isEqual:@"https://[::1]/%E4%B8%AD%20%E6%96%87?x%26y=a%3Db+&x#ok"]);
        CHECK([c.percentEncodedQueryItems[0].name isEqual:@"x%26y"] &&
              [c.percentEncodedQueryItems[0].value isEqual:@"a%3Db+"]);
        c.percentEncodedQueryItems = @[[NSURLQueryItem queryItemWithName:@"x%2By" value:@"a=b%26c"]];
        CHECK([c.percentEncodedQuery isEqual:@"x%2By=a=b%26c"] &&
              [c.queryItems[0].name isEqual:@"x+y"] && [c.queryItems[0].value isEqual:@"a=b&c"]);
        NSURL *u = [NSURL fileURLWithPath:@"a b/../c#1"
                              isDirectory:NO
                            relativeToURL:[NSURL fileURLWithPath:@"/tmp/f" isDirectory:YES]];
        CHECK([u.absoluteString isEqual:@"file:///tmp/f/c%231"] && [u.path isEqual:@"/tmp/f/c#1"] &&
              u.isFileURL);
        NSURL *ext = [u URLByAppendingPathExtension:@"archive"];
        CHECK([ext.pathExtension isEqual:@"archive"] && [ext.URLByDeletingPathExtension isEqual:u]);
        CHECK([[[@"/a//.hidden/" stringByDeletingLastPathComponent] lastPathComponent]
                  isEqual:@"a"] &&
              [@"/a/.hidden".pathExtension isEqual:@""]);
        CHECK([[@"/a/b/../c/." stringByStandardizingPath] isEqual:@"/a/c"]);
    }
    puts("foundation-urls:unicode planes paths RFC3986 relatives percent query-items file-urls");
    return 0;
}
