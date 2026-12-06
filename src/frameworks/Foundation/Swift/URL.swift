//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2017 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

// Modified for Mine: retain the NSURL-backed URL value core and its ownership;
// adapt the public Mine SDK and omit playground support. See swift-foundation.lock.json.
@_exported import Foundation // Clang module

/**
 A URL is a type that can potentially contain the location of a resource on a remote server, the path of a local file on disk, or even an arbitrary piece of encoded data.
 
 You can construct URLs and access their parts. For URLs that represent local files, you can also manipulate properties of those files directly, such as changing the file's last modification date. Finally, you can pass URLs to other APIs to retrieve the contents of those URLs. For example, you can use the URLSession classes to access the contents of remote resources, as described in URL Session Programming Guide.
 
 URLs are the preferred way to refer to local files. Most objects that read data from or write data to a file have methods that accept a URL instead of a pathname as the file reference. For example, you can get the contents of a local file URL as `String` by calling `func init(contentsOf:encoding) throws`, or as a `Data` by calling `func init(contentsOf:options) throws`.
*/
public struct URL : ReferenceConvertible, Equatable {
    public typealias ReferenceType = NSURL
    public typealias BookmarkCreationOptions = NSURLBookmarkCreationOptions
    public typealias BookmarkResolutionOptions = NSURLBookmarkResolutionOptions
    fileprivate var _url : NSURL

    public func resourceValues(forKeys keys: Set<URLResourceKey>) throws -> URLResourceValues {
        let values = try _url.resourceValues(forKeys: keys.map(\.rawValue)._bridgeToObjectiveC())
        var result: [URLResourceKey: Any] = [:]
        for key in keys {
            if let value = values.object(forKey: key.rawValue), !(value is NSNull) {
                result[key] = value
            }
        }
        return URLResourceValues(readValues: result)
    }

    public mutating func setResourceValues(_ values: URLResourceValues) throws {
        try _url.setResourceValues(values.updatedValues._bridgeToObjectiveC())
    }

    public mutating func removeCachedResourceValue(forKey key: URLResourceKey) {
        _url.removeCachedResourceValue(forKey: key)
    }

    public func bookmarkData(options: BookmarkCreationOptions = [],
                             includingResourceValuesForKeys keys: Set<URLResourceKey>? = nil,
                             relativeTo base: URL? = nil) throws -> Data {
        let data = try _url.bookmarkData(options: options,
            includingResourceValuesForKeys: keys.map { $0.map(\.rawValue)._bridgeToObjectiveC() },
            relativeTo: base?._bridgeToObjectiveC())
        return Data(referencing: data)
    }

    public init(resolvingBookmarkData bookmarkData: __shared Data, options: BookmarkResolutionOptions = [],
                relativeTo url: __shared URL? = nil, bookmarkDataIsStale: inout Bool) throws {
        var stale: ObjCBool = false
        defer { bookmarkDataIsStale = stale.boolValue }
        let resolved = try NSURL(byResolvingBookmarkData: bookmarkData._bridgeToObjectiveC(), options: options,
                                 relativeTo: url?._bridgeToObjectiveC(), bookmarkDataIsStale: &stale)
        self.init(reference: resolved)
    }

    public init(resolvingAliasFileAt url: __shared URL, options: BookmarkResolutionOptions = []) throws {
        let resolved = try NSURL(byResolvingAliasFileAt: url._bridgeToObjectiveC(), options: options)
        self.init(reference: resolved)
    }

    public func checkResourceIsReachable() throws -> Bool {
        try _url.checkResourceIsReachable()
        return true
    }

    public init(for directory: NSSearchPathDirectory, in domain: NSSearchPathDomainMask,
                appropriateFor url: URL? = nil, create: Bool = false) throws {
        guard let manager = NSFileManager.default() else { throw CocoaError(.fileReadUnknown) }
        let resolved = try manager.url(for: directory, in: domain,
                                       appropriateFor: url?._bridgeToObjectiveC(), create: create)
        self.init(reference: resolved)
    }

    @_disfavoredOverload
    public init(for directory: Int, in domain: Int, appropriateFor url: URL?, create: Bool) throws {
        guard let search = NSSearchPathDirectory(rawValue: UInt(bitPattern: directory)) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        try self.init(for: search, in: NSSearchPathDomainMask(rawValue: UInt(bitPattern: domain)),
                      appropriateFor: url, create: create)
    }

    public func startAccessingSecurityScopedResource() -> Bool {
        _url.startAccessingSecurityScopedResource()
    }

    public func stopAccessingSecurityScopedResource() {
        _url.stopAccessingSecurityScopedResource()
    }
    

    /// Initialize with string.
    ///
    /// Returns `nil` if a `URL` cannot be formed with the string (for example, if the string contains characters that are illegal in a URL, or is an empty string).
    public init?(string: __shared String) {
        guard !string.isEmpty else { return nil }
        
        if let inner = NSURL(string: string) {
            _url = URL._converted(from: inner)
        } else {
            return nil
        }
    }
    
    /// Initialize with string, relative to another URL.
    ///
    /// Returns `nil` if a `URL` cannot be formed with the string (for example, if the string contains characters that are illegal in a URL, or is an empty string).
    public init?(string: __shared String, relativeTo url: __shared URL?) {
        guard !string.isEmpty else { return nil }
        
        if let inner = NSURL(string: string, relativeTo: url?._bridgeToObjectiveC()) {
            _url = URL._converted(from: inner)
        } else {
            return nil
        }
    }
    
    /// Initializes a newly created file URL referencing the local file or directory at path, relative to a base URL.
    ///
    /// If an empty string is used for the path, then the path is assumed to be ".".
    /// - note: This function avoids an extra file system access to check if the file URL is a directory. You should use it if you know the answer already.
    @available(macOS 10.11, iOS 9.0, *)
    public init(fileURLWithPath path: __shared String, isDirectory: Bool, relativeTo base: __shared URL?) {
        _url = URL._converted(from: NSURL(fileURLWithPath: path.isEmpty ? "." : path, isDirectory: isDirectory, relativeTo: base?._bridgeToObjectiveC()))
    }
    
    /// Initializes a newly created file URL referencing the local file or directory at path, relative to a base URL.
    ///
    /// If an empty string is used for the path, then the path is assumed to be ".".
    @available(macOS 10.11, iOS 9.0, *)
    public init(fileURLWithPath path: __shared String, relativeTo base: __shared URL?) {
        _url = URL._converted(from: NSURL(fileURLWithPath: path.isEmpty ? "." : path, relativeTo: base?._bridgeToObjectiveC()))
    }
    
    /// Initializes a newly created file URL referencing the local file or directory at path.
    ///
    /// If an empty string is used for the path, then the path is assumed to be ".".
    /// - note: This function avoids an extra file system access to check if the file URL is a directory. You should use it if you know the answer already.
    public init(fileURLWithPath path: __shared String, isDirectory: Bool) {
        _url = URL._converted(from: NSURL(fileURLWithPath: path.isEmpty ? "." : path, isDirectory: isDirectory))
    }
    
    /// Initializes a newly created file URL referencing the local file or directory at path.
    ///
    /// If an empty string is used for the path, then the path is assumed to be ".".
    public init(fileURLWithPath path: __shared String) {
        _url = URL._converted(from: NSURL(fileURLWithPath: path.isEmpty ? "." : path))
    }
    
    /// Initializes a newly created URL referencing the local file or directory at the file system representation of the path. File system representation is a null-terminated C string with canonical UTF-8 encoding.
    public init(fileURLWithFileSystemRepresentation path: UnsafePointer<Int8>, isDirectory: Bool, relativeTo baseURL: __shared URL?) {
        _url = URL._converted(from: NSURL(fileURLWithPath: String(cString: path), isDirectory: isDirectory, relativeTo: baseURL?._bridgeToObjectiveC()))
    }
    
    public var hashValue: Int {
        return _url.hash
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(_url.hash)
    }
    
    // MARK: -
    
    // Future implementation note:
    // NSURL (really CFURL, which provides its implementation) has quite a few quirks in its processing of some more esoteric (and some not so esoteric) strings. We would like to move much of this over to the more modern NSURLComponents, but binary compat concerns have made this difficult.
    // Hopefully soon, we can replace some of the below delegation to NSURL with delegation to NSURLComponents instead. It cannot be done piecemeal, because otherwise we will get inconsistent results from the API.
    
    /// Returns the absolute string for the URL.
    public var absoluteString: String {
        if let string = _url.absoluteString {
            return string
        } else {
            // This should never fail for non-file reference URLs
            return ""
        }
    }
    
    /// The relative portion of a URL.
    ///
    /// If `baseURL` is nil, or if the receiver is itself absolute, this is the same as `absoluteString`.
    public var relativeString: String {
        return _url.relativeString
    }
    
    /// Returns the base URL.
    ///
    /// If the URL is itself absolute, then this value is nil.
    public var baseURL: URL? {
        return _url.base.map { URL(reference: $0) }
    }
    
    /// Returns the absolute URL.
    ///
    /// If the URL is itself absolute, this will return self.
    public var absoluteURL: URL {
        if let url = _url.absolute {
            return URL(reference: url)
        } else {
            // This should never fail for non-file reference URLs
            return self
        }
    }
    
    // MARK: -
    
    /// Returns the scheme of the URL.
    public var scheme: String? {
        return _url.scheme
    }
    
    /// Returns true if the scheme is `file:`.
    public var isFileURL: Bool {
        return _url.isFileURL
    }

    // This thing was never really part of the URL specs
    @available(*, unavailable, message: "Use `path`, `query`, and `fragment` instead")
    public var resourceSpecifier: String {
        fatalError()
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the host component of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var host: String? {
        return _url.host
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the port component of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var port: Int? {
        return _url.port.map { Int($0.intValue) }
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the user component of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var user: String? {
        return _url.user
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the password component of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var password: String? {
        return _url.password
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the path component of the URL; otherwise it returns an empty string.
    ///
    /// If the URL contains a parameter string, it is appended to the path with a `;`.
    /// - note: This function will resolve against the base `URL`.
    /// - returns: The path, or an empty string if the URL has an empty path.
    public var path: String {
        // Mine NSURL already includes the legacy semicolon parameter in this path.
        return _url.path ?? ""
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the relative path of the URL; otherwise it returns nil.
    ///
    /// This is the same as path if baseURL is nil.
    /// If the URL contains a parameter string, it is appended to the path with a `;`.
    ///
    /// - note: This function will resolve against the base `URL`.
    /// - returns: The relative path, or an empty string if the URL has an empty path.
    public var relativePath: String {
        // Mine NSURL already includes the legacy semicolon parameter in this path.
        return _url.relativePath ?? ""
    }

    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the fragment component of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var fragment: String? {
        return _url.fragment
    }
    
    @available(*, unavailable, message: "use the 'path' property")
    public var parameterString: String? {
        fatalError()
    }
    
    /// If the URL conforms to RFC 1808 (the most common form of URL), returns the query of the URL; otherwise it returns nil.
    ///
    /// - note: This function will resolve against the base `URL`.
    public var query: String? {
        return _url.query
    }
    
    /// Returns true if the URL path represents a directory.
    @available(macOS 10.11, iOS 9.0, *)
    public var hasDirectoryPath: Bool {
        return _url.hasDirectoryPath
    }
    
    /// Passes the URL's path in file system representation to `block`. 
    /// 
    /// File system representation is a null-terminated C string with canonical UTF-8 encoding.
    /// - note: The pointer is not valid outside the context of the block.
    @available(macOS 10.9, iOS 7.0, *)
    public func withUnsafeFileSystemRepresentation<ResultType>(_ block: (UnsafePointer<Int8>?) throws -> ResultType) rethrows -> ResultType {
        return try block(_url.fileSystemRepresentation)
    }
    
    // MARK: -
    // MARK: Path manipulation
    
    /// Returns the path components of the URL, or an empty array if the path is an empty string.
    public var pathComponents: [String] {
        // In accordance with our above change to never return a nil path, here we return an empty array.
        guard let components = _url.pathComponents else { return [] }
        return (0..<components.count).map { index in
            String._unconditionallyBridgeFromObjectiveC(components.object(at: index) as? NSString)
        }
    }
    
    /// Returns the last path component of the URL, or an empty string if the path is an empty string.
    public var lastPathComponent: String {
        return _url.lastPathComponent ?? ""
    }
    
    /// Returns the path extension of the URL, or an empty string if the path is an empty string.
    public var pathExtension: String {
        return _url.pathExtension ?? ""
    }
    
    /// Returns a URL constructed by appending the given path component to self.
    ///
    /// - parameter pathComponent: The path component to add.
    /// - parameter isDirectory: If `true`, then a trailing `/` is added to the resulting path.
    public func appendingPathComponent(_ pathComponent: String, isDirectory: Bool) -> URL {
        if let result = _url.appendingPathComponent(pathComponent, isDirectory: isDirectory) {
            return URL(reference: result)
        } else {
            // Now we need to do something more expensive
            if let c = NSURLComponents(url: _url, resolvingAgainstBaseURL: true) {
                c.path = ((c.path ?? "") as NSString).appendingPathComponent(pathComponent)
                
                if let result = c.url {
                    return URL(reference: result)
                } else {
                    // Couldn't get url from components
                    // Ultimate fallback:
                    return self
                }
            } else {
                return self
            }
        }
    }
    
    /// Returns a URL constructed by appending the given path component to self.
    ///
    /// - note: This function performs a file system operation to determine if the path component is a directory. If so, it will append a trailing `/`. If you know in advance that the path component is a directory or not, then use `func appendingPathComponent(_:isDirectory:)`.
    /// - parameter pathComponent: The path component to add.
    public func appendingPathComponent(_ pathComponent: String) -> URL {
        if let result = _url.appendingPathComponent(pathComponent) {
            return URL(reference: result)
        } else {
            // Now we need to do something more expensive
            if let c = NSURLComponents(url: _url, resolvingAgainstBaseURL: true) {
                c.path = ((c.path ?? "") as NSString).appendingPathComponent(pathComponent)
                
                if let result = c.url {
                    return URL(reference: result)
                } else {
                    // Couldn't get url from components
                    // Ultimate fallback:
                    return self
                }
            } else {
                // Ultimate fallback:
                return self
            }
        }
    }
    
    /// Returns a URL constructed by removing the last path component of self.
    ///
    /// This function may either remove a path component or append `/..`.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will return the URL unchanged.
    public func deletingLastPathComponent() -> URL {
        // This is a slight behavior change from NSURL, but better than returning "http://www.example.com../".
        if path.isEmpty {
            return self
        }
        
        if let result = _url.deletingLastPathComponent.map({ URL(reference: $0 as NSURL) }) {
            return result
        } else {
            return self
        }
    }
    
    /// Returns a URL constructed by appending the given path extension to self.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will return the URL unchanged.
    ///
    /// Certain special characters (for example, Unicode Right-To-Left marks) cannot be used as path extensions. If any of those are contained in `pathExtension`, the function will return the URL unchanged.
    /// - parameter pathExtension: The extension to append.
    public func appendingPathExtension(_ pathExtension: String) -> URL {
        if path.isEmpty {
            return self
        }
        
        if let result = _url.appendingPathExtension(pathExtension) {
            return URL(reference: result)
        } else {
            return self
        }
    }
    
    /// Returns a URL constructed by removing any path extension.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will return the URL unchanged.
    public func deletingPathExtension() -> URL {
        if path.isEmpty {
            return self
        }

        if let result = _url.deletingPathExtension.map({ URL(reference: $0 as NSURL) }) {
            return result
        } else {
            return self
        }
    }

    /// Appends a path component to the URL.
    ///
    /// - parameter pathComponent: The path component to add.
    /// - parameter isDirectory: Use `true` if the resulting path is a directory.
    public mutating func appendPathComponent(_ pathComponent: String, isDirectory: Bool) {
        self = appendingPathComponent(pathComponent, isDirectory: isDirectory)
    }
    
    /// Appends a path component to the URL.
    ///
    /// - note: This function performs a file system operation to determine if the path component is a directory. If so, it will append a trailing `/`. If you know in advance that the path component is a directory or not, then use `func appendingPathComponent(_:isDirectory:)`.
    /// - parameter pathComponent: The path component to add.
    public mutating func appendPathComponent(_ pathComponent: String) {
        self = appendingPathComponent(pathComponent)
    }
    
    /// Appends the given path extension to self.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will do nothing.
    /// Certain special characters (for example, Unicode Right-To-Left marks) cannot be used as path extensions. If any of those are contained in `pathExtension`, the function will return the URL unchanged.
    /// - parameter pathExtension: The extension to append.
    public mutating func appendPathExtension(_ pathExtension: String) {
        self = appendingPathExtension(pathExtension)
    }

    /// Returns a URL constructed by removing the last path component of self.
    ///
    /// This function may either remove a path component or append `/..`.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will do nothing.
    public mutating func deleteLastPathComponent() {
        self = deletingLastPathComponent()
    }
    

    /// Returns a URL constructed by removing any path extension.
    ///
    /// If the URL has an empty path (e.g., `http://www.example.com`), then this function will do nothing.
    public mutating func deletePathExtension() {
        self = deletingPathExtension()
    }
    
    /// Returns a `URL` with any instances of ".." or "." removed from its path.
    public var standardized : URL {
        // The NSURL API can only return nil in case of file reference URL, which we should not be
        if let result = _url.standardized.map({ URL(reference: $0 as NSURL) }) {
            return result
        } else {
            return self
        }
    }
    
    /// Standardizes the path of a file URL.
    ///
    /// If the `isFileURL` is false, this method does nothing.
    public mutating func standardize() {
        self = self.standardized
    }
    
    /// Standardizes the path of a file URL.
    ///
    /// If the `isFileURL` is false, this method returns `self`.
    public var standardizedFileURL : URL {
        // NSURL should not return nil here unless this is a file reference URL, which should be impossible
        if let result = _url.standardizingPath.map({ URL(reference: $0 as NSURL) }) {
            return result
        } else {
            return self
        }
    }
    
    /// Resolves any symlinks in the path of a file URL.
    ///
    /// If the `isFileURL` is false, this method returns `self`.
    public func resolvingSymlinksInPath() -> URL {
        // NSURL should not return nil here unless this is a file reference URL, which should be impossible
        if let result = _url.resolvingSymlinksInPath.map({ URL(reference: $0 as NSURL) }) {
            return result
        } else {
            return self
        }
    }

    /// Resolves any symlinks in the path of a file URL.
    ///
    /// If the `isFileURL` is false, this method does nothing.
    public mutating func resolveSymlinksInPath() {
        self = self.resolvingSymlinksInPath()
    }

    // MARK: - Bridging Support
    
    /// We must not store an NSURL without running it through this function. This makes sure that we do not hold a file reference URL, which changes the nullability of many NSURL functions.
    private static func _converted(from url: NSURL) -> NSURL {
        // Future readers: file reference URL here is not the same as playgrounds "file reference"
        // Swift URL stores a path snapshot. NSURL references keep a separate
        // directory-entry identity and resolve through the file-ID service.
        if url.isFileReferenceURL() {
            return url.filePathURL ?? NSURL(string: "com-apple-unresolvable-file-reference-url:")!
        }
        return url
    }
    
    fileprivate init(reference: __shared NSURL) {
        _url = URL._converted(from: reference).copy() as! NSURL
    }
    
    private var reference : NSURL {
        return _url
    }

    public static func ==(lhs: URL, rhs: URL) -> Bool {
        return lhs.reference.isEqual(rhs.reference)
    }
}

extension URL : _ObjectiveCBridgeable {
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSURL {
        return _url
    }
    
    public static func _forceBridgeFromObjectiveC(_ source: NSURL, result: inout URL?) {
        if !_conditionallyBridgeFromObjectiveC(source, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }
    
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSURL, result: inout URL?) -> Bool {
        result = URL(reference: source)
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSURL?) -> URL {
        var result: URL?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}

extension URL : CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        return _url.description
    }
    
    public var debugDescription: String {
        return _url.debugDescription
    }
}

extension NSURL : _HasCustomAnyHashableRepresentation {
    // Must be @nonobjc to avoid infinite recursion during bridging.
    @nonobjc
    public func _toCustomAnyHashable() -> AnyHashable? {
        return AnyHashable(self as URL)
    }
}

extension URL : Codable {
    private enum CodingKeys : Int, CodingKey {
        case base
        case relative
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let relative = try container.decode(String.self, forKey: .relative)
        let base = try container.decodeIfPresent(URL.self, forKey: .base)

        guard let url = URL(string: relative, relativeTo: base) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath,
                                                                    debugDescription: "Invalid URL string."))
        }

        self = url
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.relativeString, forKey: .relative)
        if let base = self.baseURL {
            try container.encode(base, forKey: .base)
        }
    }
}


@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension URL {
    public enum DirectoryHint: Sendable {
        case isDirectory, notDirectory, checkFileSystem, inferFromPath
    }

    public init(filePath path: String, directoryHint: DirectoryHint = .inferFromPath, relativeTo base: URL? = nil) {
        switch directoryHint {
        case .checkFileSystem: self.init(fileURLWithPath: path, relativeTo: base)
        case .isDirectory: self.init(fileURLWithPath: path, isDirectory: true, relativeTo: base)
        case .notDirectory, .inferFromPath:
            self.init(fileURLWithPath: path, isDirectory: directoryHint == .inferFromPath && path.hasSuffix("/"), relativeTo: base)
        }
    }

    public func path(percentEncoded: Bool = true) -> String {
        guard let parts = NSURLComponents(url: _url, resolvingAgainstBaseURL: true) else { return "" }
        return (percentEncoded ? parts.percentEncodedPath : parts.path) ?? ""
    }

    public func appending<S: StringProtocol>(path: S, directoryHint: DirectoryHint = .inferFromPath) -> URL {
        let string = String(path)
        if directoryHint == .checkFileSystem { return appendingPathComponent(string) }
        let directory = directoryHint == .isDirectory || (directoryHint == .inferFromPath && string.hasSuffix("/"))
        return appendingPathComponent(string, isDirectory: directory)
    }

    public func appending<S: StringProtocol>(component: S, directoryHint: DirectoryHint = .inferFromPath) -> URL {
        guard let parts = NSURLComponents(url: _url, resolvingAgainstBaseURL: false) else { return self }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/%")
        let string = String(component)
        guard let encoded = string.addingPercentEncoding(withAllowedCharacters: allowed) else { return self }
        var path = parts.percentEncodedPath ?? ""
        if !path.hasSuffix("/") && (!path.isEmpty || _url.host != nil) { path.append("/") }
        path.append(encoded)
        if directoryHint == .isDirectory && !path.hasSuffix("/") { path.append("/") }
        parts.percentEncodedPath = path
        guard let target = parts.string.flatMap({ NSURL(string: $0, relativeTo: _url.baseURL) }) else { return self }
        var result = URL(reference:target)
        if directoryHint == .checkFileSystem && result.isFileURL {
            var isDirectory: ObjCBool = false
            if NSFileManager.default()?.fileExists(atPath: result.path, isDirectory: &isDirectory) == true && isDirectory.boolValue && !path.hasSuffix("/") {
                parts.percentEncodedPath = path + "/"
                if let url = parts.string.flatMap({ NSURL(string: $0, relativeTo: _url.baseURL) }) { result = URL(reference:url) }
            }
        }
        return result
    }

    public func appending<S: StringProtocol>(components: S..., directoryHint: DirectoryHint = .inferFromPath) -> URL {
        var result = self
        for (index, component) in components.enumerated() {
            result = result.appending(component: component, directoryHint: index == components.count-1 ? directoryHint : .isDirectory)
        }
        return result
    }

    public static var applicationSupportDirectory: URL {
        if let url = NSFileManager.default()?.urls(for: .applicationSupportDirectory, inDomains: .userDomainMask)?.firstObject as? NSURL {
            return URL(reference:url)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory:true).appendingPathComponent("Library/Application Support", isDirectory:true)
    }

    public static var temporaryDirectory: URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    public static var applicationDirectory: URL {
        defaultLocalDirectory(.applicationDirectory, fallback: "/Applications")
    }

    public static var userDirectory: URL {
        defaultLocalDirectory(.userDirectory, fallback: "/Users")
    }

    private static func defaultLocalDirectory(_ directory: NSSearchPathDirectory, fallback: String) -> URL {
        (try? URL(for: directory, in: .localDomainMask)) ??
            URL(fileURLWithPath: fallback, isDirectory: true)
    }
}
