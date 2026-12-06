/* SPDX-License-Identifier: MIT */
static constexpr char storedQuarantineAttribute[] = "org.mine.quarantine-properties.v1";
static constexpr char importedQuarantineAttribute[] = "com.apple.quarantine";

static BOOL quarantineURLKey(NSString *key) {
    return [key isEqual:@"LSQuarantineDataURL"] || [key isEqual:@"LSQuarantineOriginURL"];
}

static NSDictionary *normalizedQuarantine(id properties, BOOL encoding) {
    if (![properties isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (id key in properties) {
        id value = properties[key];
        if (quarantineURLKey(key)) {
            if (encoding && [value isKindOfClass:NSURL.class]) value = [value absoluteString];
            else if (!encoding && [value isKindOfClass:NSString.class]) value = [NSURL URLWithString:value];
            else return nil;
        } else if ([key isEqual:@"LSQuarantineTimeStamp"]) {
            if (![value isKindOfClass:NSDate.class]) return nil;
        } else if ([key isEqual:@"LSQuarantineAgentName"] ||
                   [key isEqual:@"LSQuarantineAgentBundleIdentifier"] || [key isEqual:@"LSQuarantineType"]) {
            if (![value isKindOfClass:NSString.class]) return nil;
        } else return nil;
        if (!value) return nil;
        result[key] = value;
    }
    return [[result copy] autorelease];
}

static NSDictionary *importedQuarantine(NSData *data) {
    NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    NSArray *fields = [text componentsSeparatedByString:@";"];
    if (fields.count < 3) return nil;
    const char *start = [fields[1] UTF8String];
    if (!start || !*start) return nil;
    const char *end = start + strlen(start);
    uint64_t timestamp = 0;
    auto parsed = std::from_chars(start, end, timestamp, 16);
    if (parsed.ec != std::errc{} || parsed.ptr != end) return nil;
    NSMutableDictionary *properties = [NSMutableDictionary dictionaryWithObject:
        [NSDate dateWithTimeIntervalSince1970:timestamp] forKey:@"LSQuarantineTimeStamp"];
    NSString *agent = fields[2];
    if (agent.length) properties[@"LSQuarantineAgentName"] = agent;
    return [[properties copy] autorelease];
}

static BOOL quarantineProperties(NSURL *url, NSDictionary **properties, NSError **error) {
    NSData *data = nil;
    MetadataState state = readAttribute(url, storedQuarantineAttribute, &data, error);
    if (state == MetadataState::failed) return NO;
    if (state == MetadataState::present) {
        id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                            format:nullptr error:error];
        if (!plist) return NO;
        *properties = normalizedQuarantine(plist, NO);
        if (!*properties) mineFileError(error, url.path, EINVAL, NO);
        return *properties != nil;
    }
    state = readAttribute(url, importedQuarantineAttribute, &data, error);
    if (state == MetadataState::failed) return NO;
    if (state == MetadataState::present) *properties = importedQuarantine(data);
    return YES;
}

static BOOL setQuarantineProperties(NSURL *url, id value, NSError **error) {
    const char *path = url.fileSystemRepresentation;
    if (!value || value == NSNull.null) {
        for (const char *attribute : {importedQuarantineAttribute, storedQuarantineAttribute}) {
            if (mine_file_remove_attribute(path, attribute, 1) && errno != ENOATTR) {
                mineFileError(error, url.path, errno, YES);
                return NO;
            }
        }
        return YES;
    }
    NSDictionary *properties = normalizedQuarantine(value, YES);
    if (!properties) {
        mineFileError(error, url.path, EINVAL, YES);
        return NO;
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:properties
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data) return NO;
    if (mine_file_write_attribute(path, storedQuarantineAttribute, data.bytes, data.length, 1)) {
        mineFileError(error, url.path, errno, YES);
        return NO;
    }
    return YES;
}
