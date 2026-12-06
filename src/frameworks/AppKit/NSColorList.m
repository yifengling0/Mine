/* SPDX-License-Identifier: MIT */
#import <AppKit/NSColor.h>
#import <AppKit/NSColorList.h>
#include <dispatch/dispatch.h>

NSNotificationName const NSColorListDidChangeNotification = @"NSColorListDidChangeNotification";
extern NSArray *mineSystemColorNames(void);

static NSMutableDictionary *registeredLists;
static const NSInteger invalidFileName = 514;

static NSString *privateColorDirectory(void) {
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
    return [library stringByAppendingPathComponent:@"Colors"];
}

@implementation NSColorList {
    NSMutableArray *_keys;
    NSMutableDictionary *_colors;
    NSString *_registeredPath;
    BOOL _editable;
}

+ (void)mineLoadColorLists {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @autoreleasepool {
            registeredLists = [NSMutableDictionary new];
            NSColorList *system = [[NSColorList alloc] initWithName:@"System"];
            for (NSString *key in mineSystemColorNames()) {
                NSColor *color = [NSColor colorWithCatalogName:@"System" colorName:key];
                if (!color) continue;
                [system->_keys addObject:key];
                system->_colors[key] = color;
            }
            system->_editable = NO;
            registeredLists[system.name] = system;
            [system release];
            for (NSString *library in NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSAllDomainsMask, YES)) {
                NSString *directory = [library stringByAppendingPathComponent:@"Colors"];
                NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:NULL];
                for (NSString *file in files) {
                    if (![file.pathExtension.lowercaseString isEqual:@"clr"]) continue;
                    NSString *name = file.stringByDeletingPathExtension;
                    if (registeredLists[name]) continue;
                    NSString *path = [directory stringByAppendingPathComponent:file];
                    NSColorList *palette = [[NSColorList alloc] initWithName:name fromFile:path];
                    if (palette) {
                        if ([directory isEqualToString:privateColorDirectory()]) palette->_registeredPath = [path copy];
                        registeredLists[name] = palette;
                        [palette release];
                    }
                }
            }
        }
    });
}

+ (NSArray<NSColorList *> *)availableColorLists {
    [self mineLoadColorLists];
    @synchronized(registeredLists) {
        return [registeredLists.allValues sortedArrayUsingComparator:^NSComparisonResult(NSColorList *left, NSColorList *right) {
            return [left.name compare:right.name];
        }];
    }
}

+ (instancetype)colorListNamed:(NSColorListName)name {
    if (!name) return nil;
    [self mineLoadColorLists];
    @synchronized(registeredLists) {
        return [[registeredLists[name] retain] autorelease];
    }
}

- (instancetype)initWithName:(NSColorListName)name {
    return [self initWithName:name fromFile:nil];
}

- (instancetype)initWithName:(NSColorListName)name fromFile:(NSString *)path {
    if (!(self = [super init])) return nil;
    _name = [name copy];
    _keys = [NSMutableArray new];
    _colors = [NSMutableDictionary new];
    _editable = YES;
    if (!path) return self;
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSColorList *list = data ? [NSKeyedUnarchiver unarchivedObjectOfClass:NSColorList.class fromData:data error:NULL] : nil;
    if (!list) { [self release]; return nil; }
    if (!_name.length) { [_name release]; _name = [list.name copy]; }
    [_keys addObjectsFromArray:list->_keys];
    [_colors addEntriesFromDictionary:list->_colors];
    _editable = [NSFileManager.defaultManager isWritableFileAtPath:path];
    return self;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"NSName"];
    NSSet *keyClasses = [NSSet setWithArray:@[NSArray.class, NSString.class]];
    NSSet *colorClasses = [NSSet setWithArray:@[NSDictionary.class, NSString.class, NSColor.class]];
    NSArray *keys = [coder decodeObjectOfClasses:keyClasses forKey:@"NSKeys"];
    NSDictionary *colors = [coder decodeObjectOfClasses:colorClasses forKey:@"NSColors"];
    if (!keys || !colors || keys.count != colors.count) { [self release]; return nil; }
    if (!(self = [self initWithName:name])) return nil;
    for (NSString *key in keys) {
        NSColor *color = colors[key];
        if (![key isKindOfClass:NSString.class] || ![color isKindOfClass:NSColor.class] || _colors[key]) {
            [self release];
            return nil;
        }
        [_keys addObject:key];
        _colors[key] = color;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    @synchronized(self) {
        [coder encodeObject:_name forKey:@"NSName"];
        [coder encodeObject:[[_keys copy] autorelease] forKey:@"NSKeys"];
        [coder encodeObject:[[_colors copy] autorelease] forKey:@"NSColors"];
    }
}

- (BOOL)isEditable { return _editable; }

- (NSArray<NSColorName> *)allKeys {
    @synchronized(self) { return [[_keys copy] autorelease]; }
}

- (NSColor *)colorWithKey:(NSColorName)key {
    if (!key) return nil;
    @synchronized(self) { return [[_colors[key] retain] autorelease]; }
}

- (void)mineCheckEditable {
    if (!_editable) [NSException raise:@"NSColorListNotEditableException" format:@"Color list %@ is read-only", _name];
}

- (void)minePostChange {
    [NSNotificationCenter.defaultCenter postNotificationName:NSColorListDidChangeNotification object:self];
}

- (void)setColor:(NSColor *)color forKey:(NSColorName)key {
    [self mineCheckEditable];
    if (!color || !key) [NSException raise:NSInvalidArgumentException format:@"Color and key are required"];
    @synchronized(self) {
        if (!_colors[key]) [_keys addObject:[[key copy] autorelease]];
        _colors[key] = color;
    }
    [self minePostChange];
}

- (void)insertColor:(NSColor *)color key:(NSColorName)key atIndex:(NSUInteger)index {
    [self mineCheckEditable];
    if (!color || !key) [NSException raise:NSInvalidArgumentException format:@"Color and key are required"];
    @synchronized(self) {
        if (index > _keys.count) [NSException raise:NSRangeException format:@"Color index %lu", (unsigned long)index];
        NSUInteger previous = [_keys indexOfObject:key];
        if (previous != NSNotFound) [_keys removeObjectAtIndex:previous];
        [_keys insertObject:[[key copy] autorelease] atIndex:index < _keys.count ? index : _keys.count];
        _colors[key] = color;
    }
    [self minePostChange];
}

- (void)removeColorWithKey:(NSColorName)key {
    [self mineCheckEditable];
    if (!key) return;
    @synchronized(self) {
        if (!_colors[key]) return;
        [_colors removeObjectForKey:key];
        [_keys removeObject:key];
    }
    [self minePostChange];
}

- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
    BOOL registerList = !url;
    if (registerList) {
        if (!_name.length || ![_name.lastPathComponent isEqualToString:_name] ||
            [_name isEqualToString:@"."] || [_name isEqualToString:@".."] || [_name isEqualToString:@"System"]) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:invalidFileName userInfo:nil];
            return NO;
        }
        NSString *directory = privateColorDirectory();
        if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES
            attributes:nil error:error]) return NO;
        url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:[_name stringByAppendingPathExtension:@"clr"]]];
    }
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:error];
    if (!data || ![data writeToURL:url options:NSDataWritingAtomic error:error]) return NO;
    if (registerList) {
        [NSColorList mineLoadColorLists];
        @synchronized(registeredLists) {
            NSString *path = [url.path copy];
            [_registeredPath release];
            _registeredPath = path;
            registeredLists[_name] = self;
        }
    }
    return YES;
}

- (BOOL)writeToFile:(NSString *)path {
    return [self writeToURL:path ? [NSURL fileURLWithPath:path] : nil error:NULL];
}

- (void)removeFile {
    [NSColorList mineLoadColorLists];
    @synchronized(registeredLists) {
        if (!_registeredPath || registeredLists[_name] != self) return;
        if ([NSFileManager.defaultManager removeItemAtPath:_registeredPath error:NULL]) {
            [[self retain] autorelease];
            [registeredLists removeObjectForKey:_name];
            [_registeredPath release];
            _registeredPath = nil;
        }
    }
}

- (void)dealloc {
    [_name release];
    [_keys release];
    [_colors release];
    [_registeredPath release];
    [super dealloc];
}
@end
