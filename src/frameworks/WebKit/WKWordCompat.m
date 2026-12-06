/* SPDX-License-Identifier: MIT -- WebKit constants & classes compat for Office 16.55. */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <WebKit/WKProcessPool.h>

NSString *const WKWebsiteDataTypeCookies = @"WKWebsiteDataTypeCookies";
NSString *const WKWebsiteDataTypeDiskCache = @"WKWebsiteDataTypeDiskCache";
NSString *const WKWebsiteDataTypeLocalStorage = @"WKWebsiteDataTypeLocalStorage";
NSString *const WKWebsiteDataTypeMemoryCache = @"WKWebsiteDataTypeMemoryCache";
NSString *const WKWebsiteDataTypeOfflineWebApplicationCache = @"WKWebsiteDataTypeOfflineWebApplicationCache";
NSString *const WKWebsiteDataTypeSessionStorage = @"WKWebsiteDataTypeSessionStorage";
NSString *const WKWebsiteDataTypeWebSQLDatabases = @"WKWebsiteDataTypeWebSQLDatabases";
NSString *const WKWebsiteDataTypeIndexedDBDatabases = @"WKWebsiteDataTypeIndexedDBDatabases";
NSString *const WKWebsiteDataTypeServiceWorkerRegistrations = @"WKWebsiteDataTypeServiceWorkerRegistrations";
NSString *const WKWebsiteDataTypeFetchCache = @"WKWebsiteDataTypeFetchCache";
NSString *const WebActionNavigationTypeKey = @"WebActionNavigationTypeKey";
NSString *const WebElementLinkURLKey = @"WebElementLinkURL";

@implementation WKProcessPool
@end

@interface WKSnapshotConfiguration : NSObject <NSCopying> {
    CGRect _rect;
    NSNumber *_snapshotWidth;
    BOOL _afterScreenUpdates;
}
@property CGRect rect;
@property (copy) NSNumber *snapshotWidth;
@property BOOL afterScreenUpdates;
@end
@implementation WKSnapshotConfiguration
@synthesize rect = _rect, snapshotWidth = _snapshotWidth, afterScreenUpdates = _afterScreenUpdates;
- (instancetype)init {
    if ((self = [super init])) { _rect = CGRectNull; _afterScreenUpdates = YES; }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    WKSnapshotConfiguration *c = [[[self class] allocWithZone:zone] init];
    c->_rect = _rect; c->_snapshotWidth = [_snapshotWidth copy]; c->_afterScreenUpdates = _afterScreenUpdates;
    return c;
}
- (void)dealloc { [_snapshotWidth release]; [super dealloc]; }
@end

@interface WebUndefined : NSObject <NSCopying>
+ (WebUndefined *)undefined;
@end
@implementation WebUndefined
+ (WebUndefined *)undefined {
    static WebUndefined *u = nil;
    @synchronized(self) { if (!u) u = [[self alloc] init]; }
    return u;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end
