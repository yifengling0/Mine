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
// Modified for Mine: URLResourceValues stores keyed resource values from NSURL.

@_exported import Foundation

public typealias URLResourceKey = NSURLResourceKey

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct URLResourceValues {
    public var allValues: [URLResourceKey : Any]

    private var updatedKeys: Set<URLResourceKey>

    public init() { self.init(allValues: [:]) }
    public init(allValues: [URLResourceKey : Any]) {
        self.allValues = allValues
        updatedKeys = Set(allValues.keys)
    }

    init(readValues: [URLResourceKey: Any]) {
        allValues = readValues
        updatedKeys = []
    }

    var updatedValues: [String: Any] {
        var values: [String: Any] = [:]
        for key in updatedKeys {
            values[key.rawValue] = allValues[key]
        }
        return values
    }

    private mutating func update(_ value: Any?, for key: URLResourceKey) {
        allValues[key] = value
        updatedKeys.insert(key)
    }

    public var name: String? {
        get { allValues[.nameKey] as? String }
        set { update(newValue, for: .nameKey) }
    }

    public var isDirectory: Bool? {
        get { allValues[.isDirectoryKey] as? Bool }
        set { allValues[.isDirectoryKey] = newValue }
    }

    public var isRegularFile: Bool? {
        get { allValues[.isRegularFileKey] as? Bool }
        set { allValues[.isRegularFileKey] = newValue }
    }

    public var fileSize: Int? {
        get { allValues[.fileSizeKey] as? Int }
        set { allValues[.fileSizeKey] = newValue }
    }

    public var path: String? {
        get { allValues[.pathKey] as? String }
        set { allValues[.pathKey] = newValue }
    }

    public var isReadable: Bool? { allValues[.isReadableKey] as? Bool }
    public var isWritable: Bool? { allValues[.isWritableKey] as? Bool }
    public var isExecutable: Bool? { allValues[.isExecutableKey] as? Bool }
    public var isAliasFile: Bool? { allValues[.isAliasFileKey] as? Bool }
    public var isSymbolicLink: Bool? { allValues[.isSymbolicLinkKey] as? Bool }

    public var isUserImmutable: Bool? {
        get { allValues[.isUserImmutableKey] as? Bool }
        set { update(newValue, for: .isUserImmutableKey) }
    }
    public var isHidden: Bool? {
        get { allValues[.isHiddenKey] as? Bool }
        set { update(newValue, for: .isHiddenKey) }
    }
    public var hasHiddenExtension: Bool? {
        get { allValues[.hasHiddenExtensionKey] as? Bool }
        set { update(newValue, for: .hasHiddenExtensionKey) }
    }
    public var creationDate: Date? {
        get { allValues[.creationDateKey] as? Date }
        set { update(newValue, for: .creationDateKey) }
    }
    public var contentModificationDate: Date? {
        get { allValues[.contentModificationDateKey] as? Date }
        set { update(newValue, for: .contentModificationDateKey) }
    }
}
