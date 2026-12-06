/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

NSString *const WebArchivePboardType = @"Apple Web Archive pasteboard type";

static NSString *const mainKey = @"WebMainResource";
static NSString *const resourcesKey = @"WebSubresources";
static NSString *const framesKey = @"WebSubframeArchives";
static NSString *const dataKey = @"WebResourceData";
static NSString *const urlKey = @"WebResourceURL";
static NSString *const typeKey = @"WebResourceMIMEType";
static NSString *const encodingKey = @"WebResourceTextEncodingName";
static NSString *const nameKey = @"WebResourceFrameName";

static BOOL arrayContainsOnly(id array, Class itemClass) {
    if (!array) return YES;
    if (![array isKindOfClass:NSArray.class]) return NO;
    for (id item in array) {
        if (![item isKindOfClass:itemClass]) return NO;
    }
    return YES;
}

@implementation WebResource
- (instancetype)initWithData:(NSData *)data URL:(NSURL *)url MIMEType:(NSString *)type
            textEncodingName:(NSString *)encoding frameName:(NSString *)name {
    if ((self = [super init])) {
        _data = [data copy];
        _URL = [url copy];
        _MIMEType = [type copy];
        _textEncodingName = [encoding copy];
        _frameName = [name copy];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) {
        [self release];
        return nil;
    }
    return [self initWithData:[coder decodeObjectOfClass:NSData.class forKey:dataKey]
                        URL:[coder decodeObjectOfClass:NSURL.class forKey:urlKey]
                   MIMEType:[coder decodeObjectOfClass:NSString.class forKey:typeKey]
           textEncodingName:[coder decodeObjectOfClass:NSString.class forKey:encodingKey]
                  frameName:[coder decodeObjectOfClass:NSString.class forKey:nameKey]];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.data forKey:dataKey];
    [coder encodeObject:self.URL forKey:urlKey];
    [coder encodeObject:self.MIMEType forKey:typeKey];
    [coder encodeObject:self.textEncodingName forKey:encodingKey];
    [coder encodeObject:self.frameName forKey:nameKey];
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }

- (void)dealloc {
    [_data release];
    [_URL release];
    [_MIMEType release];
    [_textEncodingName release];
    [_frameName release];
    [super dealloc];
}
@end

static NSDictionary *resourceRecord(WebResource *resource) {
    NSString *url = resource.URL.absoluteString;
    if (!resource.data || !url.length || !resource.MIMEType) return nil;
    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:
        @{dataKey: resource.data, urlKey: url, typeKey: resource.MIMEType}];
    if (resource.textEncodingName) record[encodingKey] = resource.textEncodingName;
    if (resource.frameName) record[nameKey] = resource.frameName;
    return record;
}

static WebResource *resourceFromRecord(NSDictionary *record) {
    if (![record isKindOfClass:NSDictionary.class]) return nil;
    NSData *data = record[dataKey];
    NSString *url = record[urlKey], *type = record[typeKey];
    NSString *encoding = record[encodingKey], *name = record[nameKey];
    if (![data isKindOfClass:NSData.class] || ![url isKindOfClass:NSString.class] ||
        !url.length || ![type isKindOfClass:NSString.class] ||
        (encoding && ![encoding isKindOfClass:NSString.class]) ||
        (name && ![name isKindOfClass:NSString.class])) return nil;
    NSURL *resourceURL = [NSURL URLWithString:url];
    if (!resourceURL) return nil;
    return [[[WebResource alloc] initWithData:data URL:resourceURL MIMEType:type
                            textEncodingName:encoding frameName:name] autorelease];
}

static const NSUInteger archiveDepthLimit = 128;

static NSDictionary *archiveRecord(WebArchive *archive, NSUInteger depth) {
    if (depth >= archiveDepthLimit) return nil;
    NSDictionary *main = resourceRecord(archive.mainResource);
    if (!main) return nil;
    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithObject:main forKey:mainKey];
    NSMutableArray *resources = [NSMutableArray array];
    for (WebResource *resource in archive.subresources) {
        NSDictionary *entry = resourceRecord(resource);
        if (!entry) return nil;
        [resources addObject:entry];
    }
    if (resources.count) record[resourcesKey] = resources;
    NSMutableArray *frames = [NSMutableArray array];
    for (WebArchive *frame in archive.subframeArchives) {
        NSDictionary *entry = archiveRecord(frame, depth + 1);
        if (!entry) return nil;
        [frames addObject:entry];
    }
    if (frames.count) record[framesKey] = frames;
    return record;
}

@implementation WebArchive {
    NSData *_sourceData;
}

- (instancetype)initWithMainResource:(WebResource *)resource subresources:(NSArray *)resources
                     subframeArchives:(NSArray *)frames {
    if (![resource isKindOfClass:WebResource.class] ||
        !arrayContainsOnly(resources, WebResource.class) ||
        !arrayContainsOnly(frames, WebArchive.class)) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _mainResource = [resource retain];
        _subresources = resources.count ? [resources copy] : nil;
        _subframeArchives = frames ? [frames copy] : [[NSArray alloc] init];
    }
    return self;
}

- (instancetype)initWithRecord:(NSDictionary *)record depth:(NSUInteger)depth {
    if (depth >= archiveDepthLimit || ![record isKindOfClass:NSDictionary.class]) {
        [self release];
        return nil;
    }
    WebResource *main = resourceFromRecord(record[mainKey]);
    NSArray *entries = record[resourcesKey], *children = record[framesKey];
    if (!main || !arrayContainsOnly(entries, NSDictionary.class) ||
        !arrayContainsOnly(children, NSDictionary.class)) {
        [self release];
        return nil;
    }
    NSMutableArray *resources = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSDictionary *entry in entries) {
        WebResource *resource = resourceFromRecord(entry);
        if (!resource) {
            [self release];
            return nil;
        }
        [resources addObject:resource];
    }
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:children.count];
    for (NSDictionary *child in children) {
        WebArchive *frame = [[[WebArchive alloc] initWithRecord:child depth:depth + 1] autorelease];
        if (!frame) {
            [self release];
            return nil;
        }
        [frames addObject:frame];
    }
    return [self initWithMainResource:main subresources:resources subframeArchives:frames];
}

- (instancetype)initWithData:(NSData *)data {
    NSData *source = [data isKindOfClass:NSData.class] ? [data copy] : nil;
    NSDictionary *record = source.length ? [NSPropertyListSerialization propertyListWithData:source
        options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    self = [self initWithRecord:record depth:0];
    if (self) _sourceData = source;
    else [source release];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) {
        [self release];
        return nil;
    }
    NSSet *resourceClasses = [NSSet setWithObjects:NSArray.class, WebResource.class, nil];
    NSSet *frameClasses = [NSSet setWithObjects:NSArray.class, WebArchive.class, nil];
    return [self initWithMainResource:[coder decodeObjectOfClass:WebResource.class forKey:mainKey]
                        subresources:[coder decodeObjectOfClasses:resourceClasses forKey:resourcesKey]
                    subframeArchives:[coder decodeObjectOfClasses:frameClasses forKey:framesKey]];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.mainResource forKey:mainKey];
    [coder encodeObject:self.subresources forKey:resourcesKey];
    [coder encodeObject:self.subframeArchives forKey:framesKey];
}

- (NSData *)data {
    if (_sourceData) return _sourceData;
    NSDictionary *record = archiveRecord(self, 0);
    return record ? [NSPropertyListSerialization dataWithPropertyList:record
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] : nil;
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }

- (void)dealloc {
    [_sourceData release];
    [_mainResource release];
    [_subresources release];
    [_subframeArchives release];
    [super dealloc];
}
@end
