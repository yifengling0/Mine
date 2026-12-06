/* SPDX-License-Identifier: MIT */
#import <AppKit/NSPasteboard.h>
#include <mine/pasteboard_abi.h>
#import <CoreServices/UTType.h>
#include <stdlib.h>
#include <string.h>

@interface NSObject (MinePasteboardOwner)
- (void)pasteboard:(NSPasteboard *)board provideDataForType:(NSString *)type;
@end
extern void minePasteboardReleaseFilePromises(NSPasteboard *);
static NSString *const plain = @"text/plain;charset=utf-8";
static NSString *const files = @"text/uri-list";
static NSString *const tagged = @"application/x-mine-pasteboard-";
NSPasteboardName const NSPasteboardNameFind=@"Apple CFPasteboard find";
NSPasteboardType const NSPasteboardTypePNG=@"public.png";
NSPasteboardName const NSPasteboardNameGeneral = @"Apple CFPasteboard general";
NSPasteboardType const NSFilesPromisePboardType = @"NSFilesPromisePboardType";
static NSMutableDictionary *boards;
static NSData *encode(id list) {
    return [NSPropertyListSerialization dataWithPropertyList:list
                                                      format:NSPropertyListBinaryFormat_v1_0
                                                     options:0
                                                       error:NULL];
}
static id decode(NSData *bytes) {
    return bytes ? [NSPropertyListSerialization propertyListWithData:bytes
                                                             options:0
                                                              format:NULL
                                                               error:NULL]
                 : nil;
}

@implementation NSPasteboardItem {
    NSMutableDictionary<NSPasteboardType,NSData *> *_contents;
    NSMutableArray<NSPasteboardType> *_orderedTypes;
}
- (NSArray<NSPasteboardType> *)types {
    @synchronized(self){return _orderedTypes ? [[_orderedTypes copy]autorelease] : @[];}
}
- (NSPasteboardType)availableTypeFromArray:(NSArray<NSPasteboardType> *)types {
    @synchronized(self){for(NSPasteboardType type in types)if(_contents[type])return type;}
    return nil;
}
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type {
    if(![type isKindOfClass:NSString.class]||!type.length||![data isKindOfClass:NSData.class])return NO;
    @synchronized(self){
        if(!_contents){_contents=[NSMutableDictionary new];_orderedTypes=[NSMutableArray new];}
        if(!_contents[type])[_orderedTypes addObject:[[type copy]autorelease]];
        _contents[type]=[[data copy]autorelease];
    }
    return YES;
}
- (NSData *)dataForType:(NSPasteboardType)type {
    @synchronized(self){return [[_contents[type] retain]autorelease];}
}
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type {
    return [self setData:[string dataUsingEncoding:NSUTF8StringEncoding] forType:type];
}
- (NSString *)stringForType:(NSPasteboardType)type {
    NSData *data=[self dataForType:type];
    return data ? [[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]autorelease] : nil;
}
- (BOOL)setPropertyList:(id)value forType:(NSPasteboardType)type {return value&&[self setData:encode(value) forType:type];}
- (id)propertyListForType:(NSPasteboardType)type {return decode([self dataForType:type]);}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {return self.types;}
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {return [self dataForType:type];}
- (void)dealloc {[_contents release];[_orderedTypes release];[super dealloc];}
@end
static NSString *mimeForType(NSString *type) {
    if ([type isEqual:NSPasteboardTypePNG]) return @"image/png";
    if ([type isEqual:NSPasteboardTypeString] || [type isEqual:NSStringPboardType])
        return plain;
    if ([type isEqual:NSFilenamesPboardType] || [type isEqual:NSPasteboardTypeURL] || [type isEqual:NSPasteboardTypeFileURL])
        return files;
    return [tagged stringByAppendingString:[type stringByAddingPercentEncodingWithAllowedCharacters:
                                                     NSCharacterSet.alphanumericCharacterSet]];
}
static NSString *typeForMime(NSString *mime) {
    if ([mime isEqual:@"image/png"]) return NSPasteboardTypePNG;
    if ([mime isEqual:plain] || [mime isEqual:@"text/plain"])
        return NSPasteboardTypeString;
    if ([mime isEqual:files])
        return NSFilenamesPboardType;
    if ([mime hasPrefix:tagged])
        return [[mime substringFromIndex:tagged.length] stringByRemovingPercentEncoding];
    return nil;
}
static NSArray *urisToPaths(NSData *data) {
    NSString *text = [[[NSString alloc] initWithData:data
                                            encoding:NSUTF8StringEncoding] autorelease];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *s =
            [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!s.length || [s hasPrefix:@"#"])
            continue;
        NSURL *url = [NSURL URLWithString:s];
        if (url.fileURL && url.path)
            [paths addObject:url.path];
    }
    return paths;
}
static NSData *remote(NSString *mime, int64_t *revision) {
    void *bytes = NULL;
    size_t length = 0;
    *revision = mine_clipboard_read(mime.UTF8String, &bytes, &length);
    return bytes ? [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES] : nil;
}
@implementation NSPasteboard {
    NSString *_name;
    NSArray *_items, *_declared;
    __weak id _owner;
    int64_t _revision;
    NSInteger _change;
    BOOL _desktop, _owned;
}
@synthesize name = _name;
+ (NSPasteboard *)generalPasteboard {
    return [self pasteboardWithName:NSPasteboardNameGeneral];
}
+ (NSPasteboard *)pasteboardWithName:(NSString *)name {
    if (!name.length)
        return nil;
    @synchronized(NSPasteboard.class) {
        if (!boards)
            boards = [NSMutableDictionary new];
        NSPasteboard *b = boards[name];
        if (!b) {
            b = [[[self alloc] init] autorelease];
            b->_name = [name copy];
            b->_desktop = [name isEqual:NSPasteboardNameGeneral] && !getenv("MINE_PASTEBOARD_LOCAL");
            b->_revision = -1;
            b->_items = [@[] retain];
            boards[name] = b;
        }
        return b;
    }
}
+ (NSPasteboard *)pasteboardWithUniqueName {
    return [self pasteboardWithName:NSUUID.UUID.UUIDString];
}
- (void)releaseGlobally {
    @synchronized(NSPasteboard.class) {
        if (![_name isEqual:NSPasteboardNameGeneral] && boards[_name] == self)
            [boards removeObjectForKey:_name];
    }
}
- (NSArray *)mineRemoteTypes {
    int64_t revision;
    NSData *list = remote(nil, &revision);
    if (_revision != revision) {
        minePasteboardReleaseFilePromises(self);
        _revision = revision;
        _change++;
        _owned = NO;
        _owner = nil;
        [_declared release];
        _declared = nil;
        minePasteboardReleaseFilePromises(self);
        [_items release];
        _items = [@[] retain];
    }
    NSMutableArray *result = [NSMutableArray array];
    const char *bytes = list.bytes;
    for (size_t off = 0; off < list.length;) {
        NSString *mime = [NSString stringWithUTF8String:bytes + off];
        if (mime)
            [result addObject:mime];
        off += strlen(bytes + off) + 1;
    }
    return result;
}
- (NSInteger)changeCount {
    @synchronized(self) {
        if (_desktop)
            [self mineRemoteTypes];
        return _change;
    }
}
- (NSArray *)types {
    @synchronized(self) {
        NSMutableArray *types = [NSMutableArray array];
        NSArray *mimes = _desktop ? [self mineRemoteTypes] : nil;
        if (_desktop && !_owned) {
            for (NSString *mime in mimes) {
                NSString *t = typeForMime(mime);
                if (t && ![types containsObject:t])
                    [types addObject:t];
                if ([mime isEqual:files]) { [types addObject:NSPasteboardTypeURL];[types addObject:NSPasteboardTypeFileURL]; }
            }
        } else {
            if (_declared)
                [types addObjectsFromArray:_declared];
            for (NSDictionary *item in _items)
                for (NSString *t in item)
                    if (![types containsObject:t])
                        [types addObject:t];
        }
        return [[types copy] autorelease];
    }
}
- (NSString *)availableTypeFromArray:(NSArray *)types {
    NSArray *offered = self.types;
    for (NSString *type in types)
        if ([offered containsObject:type])
            return type;
    return nil;
}
- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner {
    @synchronized(self) {
        if (_desktop && (_revision = mine_clipboard_set(NULL, 0, -1)) < 0)
            return -1;
        [_items release];
        _items = [@[] retain];
        [_declared release];
        _declared = [types copy];
        _owner = owner;
        _owned = YES;
        return ++_change;
    }
}
- (NSInteger)clearContents {
    return [self declareTypes:@[] owner:nil];
}
- (BOOL)mineStoreItems:(NSArray *)items {
    if (_desktop) {
        if (!_owned)
            return NO;
        NSMutableDictionary *formats = [NSMutableDictionary dictionary];
        NSMutableArray *strings = [NSMutableArray array], *urls = [NSMutableArray array];
        for (NSDictionary *item in items) {
            for (NSString *type in item) {
                NSData *data = item[type];
                if ([type isEqual:NSPasteboardTypeString] || [type isEqual:NSStringPboardType]) {
                    NSString *s =
                        [[[NSString alloc] initWithData:data
                                               encoding:NSUTF8StringEncoding] autorelease];
                    if (s)
                        [strings addObject:s];
                    else
                        return NO;
                } else if ([type isEqual:NSFilenamesPboardType]) {
                    NSArray *paths = decode(data);
                    if (![paths isKindOfClass:NSArray.class])
                        return NO;
                    for (NSString *path in paths) {
                        if (![path isKindOfClass:NSString.class])
                            return NO;
                        NSString *url=[NSURL fileURLWithPath:path].absoluteString;
                        if (![urls containsObject:url])[urls addObject:url];
                    }
                } else if ([type isEqual:NSPasteboardTypeURL] || [type isEqual:NSPasteboardTypeFileURL]) {
                    NSString *text=[[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding]autorelease];
                    NSURL *url=[NSURL URLWithString:text];
                    if (!url || ([type isEqual:NSPasteboardTypeFileURL] && !url.isFileURL))return NO;
                    if (![urls containsObject:url.absoluteString])[urls addObject:url.absoluteString];
                } else if (!formats[mimeForType(type)])
                    formats[mimeForType(type)] = data;
            }
        }
        if (strings.count)
            formats[@"text/plain"] = formats[plain] =
                [[strings componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        if (urls.count)
            formats[files] = [[[urls componentsJoinedByString:@"\r\n"]
                stringByAppendingString:@"\r\n"] dataUsingEncoding:NSUTF8StringEncoding];
        NSMutableData *storage =
            [NSMutableData dataWithLength:sizeof(struct mine_clip_entry) * formats.count];
        struct mine_clip_entry *entries = storage.mutableBytes;
        NSUInteger i = 0;
        for (NSString *mime in formats) {
            NSData *data = formats[mime];
            entries[i++] = (struct mine_clip_entry){mime.UTF8String, data.bytes, data.length};
        }
        int64_t revision = mine_clipboard_set(entries, i, _revision);
        if (revision < 0)
            return NO;
        _revision = revision;
    }
    NSArray *copy = [items copy];
    [_items release];
    _items = copy;
    return YES;
}
- (BOOL)setData:(NSData *)data forType:(NSString *)type {
    if (!type.length || !data)
        return NO;
    @synchronized(self) {
        NSMutableArray *items = [[_items mutableCopy] autorelease];
        NSMutableDictionary *first =
            [NSMutableDictionary dictionaryWithDictionary:items.firstObject ?: @{}];
        first[type] = [[data copy] autorelease];
        if (items.count)
            items[0] = first;
        else
            [items addObject:first];
        return [self mineStoreItems:items];
    }
}
- (NSData *)dataForType:(NSString *)type {
    @synchronized(self) {
        NSArray *mimes = _desktop ? [self mineRemoteTypes] : nil;
        if (_desktop && !_owned) {
            NSString *mime = mimeForType(type);
            if ([mime isEqual:plain] && ![mimes containsObject:plain])
                mime = @"text/plain";
            if (![mimes containsObject:mime])
                return nil;
            int64_t revision;
            NSData *bytes = remote(mime, &revision);
            if(bytes && [mime isEqual:files]) {
                if([type isEqual:NSFilenamesPboardType])return encode(urisToPaths(bytes));
                NSString *list=[[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding]autorelease];
                for(NSString *line in [list componentsSeparatedByString:@"\n"]) {
                    NSString *value=[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if(!value.length || [value hasPrefix:@"#"])continue;
                    NSURL *url=[NSURL URLWithString:value];
                    if(url && (![type isEqual:NSPasteboardTypeFileURL]||url.isFileURL))return[url.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
                }
                return nil;
            }
            return bytes;
        }
        NSData *result = _items.firstObject[type];
        if(!result && [type isEqual:NSStringPboardType])result=_items.firstObject[NSPasteboardTypeString];
        if(!result && [type isEqual:NSPasteboardTypeString])result=_items.firstObject[NSStringPboardType];
        if (!result && [_declared containsObject:type] &&
            [_owner respondsToSelector:@selector(pasteboard:provideDataForType:)]) {
            [_owner pasteboard:self provideDataForType:type];
            result = _items.firstObject[type];
        }
        return result;
    }
}
- (BOOL)setString:(NSString *)s forType:(NSString *)type {
    return [self setData:[s dataUsingEncoding:NSUTF8StringEncoding] forType:type];
}
- (NSString *)stringForType:(NSString *)type {
    NSData *d = [self dataForType:type];
    return d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : nil;
}
- (BOOL)setPropertyList:(id)value forType:(NSString *)type {
    return value && [self setData:encode(value) forType:type];
}
- (id)propertyListForType:(NSString *)type {
    return decode([self dataForType:type]);
}
- (BOOL)writeObjects:(NSArray *)objects {
    @synchronized(self) {
        NSMutableArray *items = [[_items mutableCopy] autorelease];
        for (id obj in objects) {
            if ([obj isKindOfClass:NSString.class])
                [items addObject:@{
                    NSPasteboardTypeString : [obj dataUsingEncoding:NSUTF8StringEncoding]
                }];
            else if ([obj isKindOfClass:NSURL.class]) {
                NSData *url=[[obj absoluteString] dataUsingEncoding:NSUTF8StringEncoding];
                if(!url)return NO;
                [items addObject:[obj isFileURL]?@{NSFilenamesPboardType:encode(@[[obj path]]),NSPasteboardTypeFileURL:url,NSPasteboardTypeURL:url}:@{NSPasteboardTypeURL:url}];
            }
            else if ([obj respondsToSelector:@selector(writableTypesForPasteboard:)] &&
                     [obj respondsToSelector:@selector(pasteboardPropertyListForType:)]) {
                NSMutableDictionary *item=[NSMutableDictionary dictionary];
                for(NSString *type in [obj writableTypesForPasteboard:self]) {
                    if(![type isKindOfClass:NSString.class]||!type.length)return NO;
                    id value=[obj pasteboardPropertyListForType:type];
                    NSData *bytes=[value isKindOfClass:NSData.class]?value:
                        [value isKindOfClass:NSString.class]?[value dataUsingEncoding:NSUTF8StringEncoding]:encode(value);
                    if(!bytes)return NO;
                    item[type]=bytes;
                }
                if(!item.count)return NO;
                [items addObject:item];
            } else
                return NO;
        }
        return [self mineStoreItems:items];
    }
}
- (NSArray *)mineItemRecords {
    // Desktop offers describe formats. Named boards retain all item
    // boundaries, and declared providers resolve the first item on demand.
    NSArray *types=self.types;
    NSMutableArray *records=[[_items mutableCopy]autorelease];
    NSMutableDictionary *first=[NSMutableDictionary dictionaryWithDictionary:records.firstObject ?: @{}];
    NSArray *requested=_desktop&&!_owned ? types : _declared;
    for(NSPasteboardType type in requested) {
        NSData *data=[self dataForType:type];
        if(data)first[type]=data;
    }
    if(records.count)records[0]=first;
    else if(first.count)[records addObject:first];
    return records;
}
- (NSArray<NSPasteboardItem *> *)pasteboardItems {
    @synchronized(self) {
        NSMutableArray *result=[NSMutableArray array];
        for(NSDictionary *record in [self mineItemRecords]) {
            NSPasteboardItem *item=[NSPasteboardItem new];
            for(NSPasteboardType type in record)[item setData:record[type] forType:type];
            [result addObject:item];
            [item release];
        }
        return result.count ? [[result copy]autorelease] : nil;
    }
}
- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classes options:(NSDictionary *)options {
    @synchronized(self) {
        NSMutableArray *result=[NSMutableArray array];
        for(NSDictionary *item in [self mineItemRecords]) {
            BOOL accepted=NO;
            for(Class cls in classes) {
                if(cls==NSURL.class) {
                    NSMutableArray *urls=[NSMutableArray array];
                    for(NSString *path in decode(item[NSFilenamesPboardType]))if([path isKindOfClass:NSString.class])[urls addObject:[NSURL fileURLWithPath:path]];
                    for(NSString *type in @[NSPasteboardTypeFileURL,NSPasteboardTypeURL]) {
                        NSData *bytes=item[type];NSString *text=bytes?[[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding]autorelease]:nil;
                        NSURL *url=text?[NSURL URLWithString:text]:nil;if(url && ![urls containsObject:url])[urls addObject:url];
                    }
                    for(NSURL *url in urls) {
                        if([options[NSPasteboardURLReadingFileURLsOnlyKey]boolValue]&&!url.isFileURL)continue;
                        NSArray *required=options[NSPasteboardURLReadingContentsConformToTypesKey];
                        if(required.count) {
                            if(!url.isFileURL)continue;
                            BOOL directory=NO;[NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&directory];
                            CFStringRef actual=directory?CFRetain(kUTTypeDirectory):UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,(CFStringRef)url.pathExtension,NULL);
                            BOOL match=NO;for(NSString *type in required)if(actual&&UTTypeConformsTo(actual,(CFStringRef)type)){match=YES;break;}if(actual)CFRelease(actual);if(!match)continue;
                        }
                        [result addObject:url];accepted=YES;
                    }
                    if(accepted)break;continue;
                }
                if(cls==NSString.class) {
                    NSData *bytes=item[NSPasteboardTypeString];NSString *text=bytes?[[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding]autorelease]:nil;
                    if(text){[result addObject:text];accepted=YES;break;}continue;
                }
                if(![cls respondsToSelector:@selector(readableTypesForPasteboard:)])continue;
                for(NSString *type in [cls readableTypesForPasteboard:self]) {
                    NSData *bytes=item[type];if(!bytes)continue;
                    NSPasteboardReadingOptions reading=[cls respondsToSelector:@selector(readingOptionsForType:pasteboard:)]?[cls readingOptionsForType:type pasteboard:self]:NSPasteboardReadingAsData;
                    id value=bytes;
                    if(reading==NSPasteboardReadingAsString)value=[[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding]autorelease];
                    else if(reading==NSPasteboardReadingAsPropertyList)value=decode(bytes);
                    else if(reading!=NSPasteboardReadingAsData)continue;
                    if(!value)continue;
                    id object=[[[cls alloc]initWithPasteboardPropertyList:value ofType:type]autorelease];
                    if(object){[result addObject:object];accepted=YES;break;}
                }
                if(accepted)break;
            }
        }
        return result.count?[[result copy]autorelease]:nil;
    }
}
- (void)dealloc {
    minePasteboardReleaseFilePromises(self);
    [_items release];
    [_declared release];
    [_name release];
    [super dealloc];
}
@end
