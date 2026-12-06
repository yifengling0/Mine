/* SPDX-License-Identifier: MIT */
#import <FinderSync/FinderSync.h>
#import <Foundation/NSExtensionItem.h>

@interface FIFinderSyncController () {
    NSMutableDictionary *_badges, *_badgeIdentifiers;
    NSURL *_requestedURL;
    NSArray *_selection;
}
- (BOOL)observesURL:(NSURL *)url;
- (NSDictionary *)badgeForURL:(NSURL *)url;
- (void)withTarget:(NSURL *)target selection:(NSArray *)selection perform:(void (^)(void))work;
@end

static NSURL *fileURL(id value) {
    if (![value isKindOfClass:NSURL.class] || ![value isFileURL]) return nil;
    NSURL *url = [value URLByResolvingSymlinksInPath];
    return url.path.isAbsolutePath ? url : nil;
}

@implementation FIFinderSyncController {
    NSSet *_directoryURLs;
}
+ (instancetype)defaultController {
    static FIFinderSyncController *shared;
    @synchronized (FIFinderSyncController.class) {
        if (!shared) shared = [FIFinderSyncController new];
        return shared;
    }
}
+ (BOOL)isExtensionEnabled {
    FIFinderSyncController *controller = [self defaultController];
    @synchronized (controller) { return controller->_selection != nil; }
}
- (instancetype)init {
    if ((self = [super init])) {
        _directoryURLs = [NSSet new];
        _badges = [NSMutableDictionary new];
        _badgeIdentifiers = [NSMutableDictionary new];
    }
    return self;
}
- (void)dealloc {
    [_directoryURLs release];
    [_badges release];
    [_badgeIdentifiers release];
    [super dealloc];
}
- (NSSet *)directoryURLs { @synchronized (self) { return [[_directoryURLs retain] autorelease]; } }
- (void)setDirectoryURLs:(NSSet *)urls {
    NSMutableSet *normalized = [NSMutableSet set];
    for (id value in urls) {
        NSURL *url = fileURL(value);
        if (url) [normalized addObject:url];
    }
    @synchronized (self) {
        [_directoryURLs release];
        _directoryURLs = [normalized copy];
    }
}
- (BOOL)observesURL:(NSURL *)url {
    NSString *path = url.path;
    for (NSURL *directory in self.directoryURLs) {
        NSString *root = directory.path;
        if ([root isEqual:path] || [path hasPrefix:[root hasSuffix:@"/"] ? root :
                                                  [root stringByAppendingString:@"/"]]) return YES;
    }
    return NO;
}
- (NSURL *)targetedURL { @synchronized (self) { return [[_requestedURL retain] autorelease]; } }
- (NSArray *)selectedItemURLs { @synchronized (self) { return [[_selection retain] autorelease]; } }
- (void)withTarget:(NSURL *)target selection:(NSArray *)selection perform:(void (^)(void))work {
    NSURL *previousTarget;
    NSArray *previousSelection;
    @synchronized (self) {
        previousTarget = _requestedURL;
        previousSelection = _selection;
        _requestedURL = target;
        _selection = selection;
    }
    @try { work(); }
    @finally {
        @synchronized (self) {
            _requestedURL = previousTarget;
            _selection = previousSelection;
        }
    }
}
- (void)setBadgeImage:(NSImage *)image label:(NSString *)label forBadgeIdentifier:(NSString *)identifier {
    if (!identifier.length || !image) return;
    @synchronized (self) { _badges[identifier] = @{@"image":image, @"label":label ?: @""}; }
}
- (void)setBadgeIdentifier:(NSString *)identifier forURL:(NSURL *)url {
    url = fileURL(url);
    if (![self observesURL:url]) return;
    @synchronized (self) {
        if (!identifier.length) [_badgeIdentifiers removeObjectForKey:url.path];
        else if (_badges[identifier]) _badgeIdentifiers[url.path] = identifier;
    }
}
- (NSDictionary *)badgeForURL:(NSURL *)url {
    @synchronized (self) {
        NSString *identifier = _badgeIdentifiers[url.path];
        return identifier ? [[_badges[identifier] retain] autorelease] : nil;
    }
}
@end

static NSArray *menuItems(NSMenu *menu, NSUInteger depth) {
    if (depth >= 8) return @[];
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger index = 0; index < menu.itemArray.count; ++index) {
        NSMenuItem *item = [menu itemAtIndex:index];
        if (item.hidden) continue;
        NSMutableDictionary *row = [NSMutableDictionary dictionaryWithDictionary:@{
            @"title": item.title ?: @"", @"index": @(index),
            @"enabled": @(item.enabled), @"separator": @(item.separatorItem),
        }];
        if (item.submenu) row[@"children"] = menuItems(item.submenu, depth + 1);
        [items addObject:row];
    }
    return items;
}

static BOOL invokeMenuItem(NSMenu *menu, NSArray *indices) {
    if (![indices isKindOfClass:NSArray.class] || !indices.count || indices.count > 8) return NO;
    for (NSUInteger depth = 0; depth < indices.count; ++depth) {
        id value = indices[depth];
        if (![value isKindOfClass:NSNumber.class]) return NO;
        NSInteger index = [value integerValue];
        if (index < 0 || index >= menu.numberOfItems) return NO;
        NSMenuItem *item = [menu itemAtIndex:index];
        if (!item.enabled || item.hidden || item.separatorItem) return NO;
        if (depth + 1 == indices.count) {
            if (!item.action || item.submenu) return NO;
            [menu performActionForItemAtIndex:index];
            return YES;
        }
        menu = item.submenu;
    }
    return NO;
}

@implementation FIFinderSync
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {
    NSArray *inputs = context.inputItems;
    NSDictionary *request = inputs.count == 1 && [inputs.firstObject isKindOfClass:NSExtensionItem.class] ?
                            [inputs.firstObject userInfo] : nil;
    id operation = request[@"operation"], kind = request[@"kind"], selected = request[@"selection"];
    NSURL *target = fileURL(request[@"target"]);
    FIFinderSyncController *controller = FIFinderSyncController.defaultController;
    NSMutableArray *selection = [NSMutableArray array];
    if ([selected isKindOfClass:NSArray.class]) {
        for (id value in selected) {
            NSURL *url = fileURL(value);
            if (url && [controller observesURL:url]) [selection addObject:url];
        }
    }
    if (!NSThread.isMainThread || ![controller observesURL:target] ||
        (selected && (![selected isKindOfClass:NSArray.class] || [selected count] != selection.count))) {
        [context cancelRequestWithError:[NSError errorWithDomain:NSCocoaErrorDomain
                                                            code:256 userInfo:nil]];
        return;
    }
    __block NSDictionary *reply = nil;
    [controller withTarget:target selection:selection perform:^{
        if ([operation isEqual:@"begin"] || [operation isEqual:@"end"]) {
            if ([operation isEqual:@"begin"] && [self respondsToSelector:@selector(beginObservingDirectoryAtURL:)])
                [self beginObservingDirectoryAtURL:target];
            if ([operation isEqual:@"end"] && [self respondsToSelector:@selector(endObservingDirectoryAtURL:)])
                [self endObservingDirectoryAtURL:target];
            reply = @{};
        } else if ([operation isEqual:@"badge"]) {
            if ([self respondsToSelector:@selector(requestBadgeIdentifierForURL:)])
                [self requestBadgeIdentifierForURL:target];
            NSDictionary *badge = [controller badgeForURL:target];
            NSData *image = [badge[@"image"] TIFFRepresentation];
            reply = image ? @{@"image":image, @"label":badge[@"label"]} : @{};
        } else if ([kind isKindOfClass:NSNumber.class] &&
                   [kind unsignedIntegerValue] <= FIMenuKindToolbarItemMenu &&
                   [self respondsToSelector:@selector(menuForMenuKind:)]) {
            NSMenu *menu = [self menuForMenuKind:[kind unsignedIntegerValue]];
            if ([operation isEqual:@"menu"]) reply = @{@"items":menuItems(menu, 0)};
            if ([operation isEqual:@"invoke"] && invokeMenuItem(menu, request[@"indices"])) reply = @{};
        }
    }];
    if (!reply) {
        [context cancelRequestWithError:[NSError errorWithDomain:NSCocoaErrorDomain code:256 userInfo:nil]];
        return;
    }
    NSExtensionItem *item = [[[NSExtensionItem alloc] init] autorelease];
    item.userInfo = reply;
    [context completeRequestReturningItems:@[item]];
}
@end
