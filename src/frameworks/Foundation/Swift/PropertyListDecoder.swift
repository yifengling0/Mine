//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2021 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//
// Modified for Mine: shared Codable traversal over the Foundation plist serializer.

@_exported import Foundation
@_implementationOnly import CoreFoundation

public typealias PropertyListSerialization = NSPropertyListSerialization

extension NSPropertyListSerialization {
    public typealias PropertyListFormat = NSPropertyListFormat
    public typealias ReadOptions = NSPropertyListReadOptions
    public typealias WriteOptions = NSPropertyListWriteOptions

    public class func data(fromPropertyList plist: Any, format: PropertyListFormat,
                           options: WriteOptions) throws -> Data {
        var error: NSError?
        guard let encoded = mineData(with: plist, format: format, options: options, error: &error) else {
            throw CocoaError(_nsError: error ?? NSError(domain: NSCocoaErrorDomain, code: 3851, userInfo: nil))
        }
        return Data._unconditionallyBridgeFromObjectiveC(encoded)
    }

    public class func propertyList(from data: Data, options: ReadOptions = 0,
                                   format: UnsafeMutablePointer<PropertyListFormat>?) throws -> Any {
        var error: NSError?
        guard let value = minePropertyList(data: data._bridgeToObjectiveC(), options: options,
                                           format: format, error: &error) else {
            throw CocoaError(_nsError: error ?? NSError(domain: NSCocoaErrorDomain, code: 3840, userInfo: nil))
        }
        return value
    }
}

@_objcRuntimeName(_TtC10Foundation20_PropertyListDecoder)
@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
open class PropertyListDecoder {
    public typealias PropertyListFormat = PropertyListSerialization.PropertyListFormat
    private let settingsLock = NSLock()
    private var context: [CodingUserInfoKey: Any] = [:]

    open var userInfo: [CodingUserInfoKey: Any] {
        get {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            return context
        }
        set {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            context = newValue
        }
    }

    public init() {}

    open func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        var format: PropertyListFormat = .binary
        do {
            return try decode(type, from: data, format: &format)
        } catch let error as DecodingError {
            // Earlier Mine builds stored JSON through this overload.
            // This path has no format parameter to report for legacy data.
            let legacy = JSONDecoder()
            legacy.userInfo = userInfo
            do { return try legacy.decode(type, from: data) }
            catch { throw error }
        }
    }

    open func decode<T: Decodable>(_ type: T.Type, from data: Data, format: inout PropertyListFormat) throws -> T {
        var detected = format
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, format: &detected)
        } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: [],
                debugDescription: "The given data was not a valid property list.", underlyingError: error))
        }
        let decoder = JSONDecoder()
        decoder.userInfo = userInfo
        let result = try decoder.decodePropertyListValue(type, from: plistValue(object))
        format = detected
        return result
    }
}

@_objcRuntimeName(_TtC10Foundation20_PropertyListEncoder)
@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
open class PropertyListEncoder {
    private let settingsLock = NSLock()
    private var context: [CodingUserInfoKey: Any] = [:]
    private var format: PropertyListSerialization.PropertyListFormat = .binary

    open var outputFormat: PropertyListSerialization.PropertyListFormat {
        get {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            return format
        }
        set {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            format = newValue
        }
    }

    open var userInfo: [CodingUserInfoKey: Any] {
        get {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            return context
        }
        set {
            settingsLock.lock()
            defer { settingsLock.unlock() }
            context = newValue
        }
    }

    public init() {}

    open func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.userInfo = userInfo
        do {
            let root = try encoder.encodeAsJSONValue(value, usesPropertyListTypes: true)
            switch root {
            case .array, .object, .data, .null:
                return try PropertyListSerialization.data(fromPropertyList: plistObject(root),
                                                          format: outputFormat, options: 0)
            default:
                throw EncodingError.invalidValue(value, .init(codingPath: [],
                    debugDescription: "Top-level \(T.self) encoded as a property list fragment."))
            }
        } catch {
            throw EncodingError.invalidValue(value, .init(codingPath: [],
                debugDescription: "Unable to encode the given top-level value as a property list.",
                underlyingError: error))
        }
    }
}

private func plistObject(_ value: JSONValue) throws -> AnyObject {
    switch value {
    case .null: return "$null"._bridgeToObjectiveC()
    case .string(let value): return value._bridgeToObjectiveC()
    case .bool(let value): return NSNumber(value: value)
    case .number(let value):
        if let integer = Int64(value) { return NSNumber(value: integer) }
        if let integer = UInt64(value) { return NSNumber(value: integer) }
        guard let real = Double(value) else {
            throw CocoaError(_nsError: NSError(domain: NSCocoaErrorDomain, code: 3851, userInfo: nil))
        }
        return NSNumber(value: real)
    case .date(let value): return value._bridgeToObjectiveC()
    case .data(let value): return value._bridgeToObjectiveC()
    case .array(let values): return try values.map(plistObject)._bridgeToObjectiveC()
    case .object(let values): return try values.mapValues(plistObject)._bridgeToObjectiveC()
    }
}

private func plistValue(_ value: Any) throws -> JSONValue {
    switch value {
    case let number as NSNumber:
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            return .bool(number.boolValue)
        }
        return .number(number.stringValue)
    case let string as String:
        return string == "$null" ? .null : .string(string)
    case let date as Date: return .date(date)
    case let data as Data: return .data(data)
    case let array as NSArray:
        return .array(try array.map(plistValue))
    case let dictionary as NSDictionary:
        var values: [String: JSONValue] = [:]
        for (key, value) in dictionary {
            guard let key = key as? String else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid property list key."))
            }
            values[key] = try plistValue(value)
        }
        return .object(values)
    default:
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid property list value."))
    }
}

#if canImport(Combine)
import Combine

extension PropertyListEncoder: TopLevelEncoder, @unchecked Sendable {
    public typealias Output = Data
}

extension PropertyListDecoder: TopLevelDecoder, @unchecked Sendable {
    public typealias Input = Data
}
#endif
