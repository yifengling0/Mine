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
// Modified for Mine: value-type Notification over the existing NSNotification object.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct Notification : ReferenceConvertible, Equatable, Hashable {
    public typealias ReferenceType = NSNotification

    public struct Name : RawRepresentable, Equatable, Hashable, Sendable {
        public private(set) var rawValue: String
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public init(rawValue: String) { self.rawValue = rawValue }
    }

    public var name: Name
    public var object: Any?
    public var userInfo: [AnyHashable : Any]?

    public init(name: Name, object: Any? = nil, userInfo: [AnyHashable : Any]? = nil) {
        self.name = name
        self.object = object
        self.userInfo = userInfo
    }

    public init(name: NSString, object: Any? = nil, userInfo: [AnyHashable : Any]? = nil) {
        self.init(name: Name(rawValue: name as String), object: object, userInfo: userInfo)
    }

    public init(name: NSNotification.Name, object: Any? = nil, userInfo: [AnyHashable : Any]? = nil) {
        self.init(name: Name(rawValue: name.rawValue), object: object, userInfo: userInfo)
    }

    public var description: String { name.rawValue }
    public var debugDescription: String { description }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        if let object = object as AnyObject? {
            hasher.combine(ObjectIdentifier(object))
        }
    }

    public static func == (lhs: Notification, rhs: Notification) -> Bool {
        guard lhs.name == rhs.name else { return false }
        switch (lhs.object as AnyObject?, rhs.object as AnyObject?) {
        case (nil, nil): break
        case let (a?, b?) where a === b: break
        default: return false
        }
        return true
    }
}

extension Notification : _ObjectiveCBridgeable {
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSNotification {
        let info = userInfo as NSDictionary?
        return NSNotification(name: name.rawValue, object: object as AnyObject?, userInfo: info)
    }

    public static func _forceBridgeFromObjectiveC(_ x: NSNotification, result: inout Notification?) {
        if !_conditionallyBridgeFromObjectiveC(x, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }

    public static func _conditionallyBridgeFromObjectiveC(_ x: NSNotification, result: inout Notification?) -> Bool {
        var info: [AnyHashable : Any]?
        if let userInfo = x.userInfo {
            info = Dictionary._unconditionallyBridgeFromObjectiveC(userInfo)
        }
        result = Notification(name: Name(rawValue: x.name), object: x.object, userInfo: info)
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSNotification?) -> Notification {
        var result: Notification?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}

extension NSNotification : _HasCustomAnyHashableRepresentation {
    @nonobjc
    public func _toCustomAnyHashable() -> AnyHashable? {
        return AnyHashable(Notification._unconditionallyBridgeFromObjectiveC(self))
    }
}
