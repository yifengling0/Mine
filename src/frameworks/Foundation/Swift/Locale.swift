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
// Modified for Mine: Locale wraps the existing NSLocale identifier storage.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct Locale : Hashable, Equatable {
    public private(set) var identifier: String

    public init(identifier: String) {
        self.identifier = identifier
    }

    public static var current: Locale {
        Locale(identifier: NSLocale.current().localeIdentifier)
    }

    public static var system: Locale {
        Locale(identifier: NSLocale.system().localeIdentifier)
    }

    /// The locale the user has configured, following live changes made through
    /// the system locale service. `NSLocale.autoupdatingCurrentLocale` is the
    /// same underlying value, so both spellings agree.
    public static var autoupdatingCurrent: Locale {
        Locale(identifier: NSLocale.autoupdatingCurrentLocale().localeIdentifier)
    }

    public var languageCode: String? { NSLocale(localeIdentifier: identifier).languageCode }
    public var regionCode: String? { NSLocale(localeIdentifier: identifier).countryCode }
    public func localizedString(forIdentifier identifier: String) -> String? {
        _bridgeToObjectiveC().displayName(forKey: NSLocaleIdentifier, value: identifier)
    }
    public func localizedString(forLanguageCode languageCode: String) -> String? {
        _bridgeToObjectiveC().displayName(forKey: NSLocaleLanguageCode, value: languageCode)
    }
    public func localizedString(forRegionCode regionCode: String) -> String? {
        _bridgeToObjectiveC().displayName(forKey: NSLocaleCountryCode, value: regionCode)
    }
    public func localizedString(forScriptCode scriptCode: String) -> String? {
        _bridgeToObjectiveC().displayName(forKey: NSLocaleScriptCode, value: scriptCode)
    }
    public func localizedString(forVariantCode variantCode: String) -> String? {
        _bridgeToObjectiveC().displayName(forKey: NSLocaleVariantCode, value: variantCode)
    }
    public var decimalSeparator: String? {
        let value = _bridgeToObjectiveC().object(forKey: NSLocaleDecimalSeparator)
        if let string = value as? NSString {
            return String._unconditionallyBridgeFromObjectiveC(string)
        }
        return nil
    }

    public var description: String { identifier }
    public var debugDescription: String { identifier }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }

    public static func == (lhs: Locale, rhs: Locale) -> Bool {
        lhs.identifier == rhs.identifier
    }
}

extension Locale : _ObjectiveCBridgeable {
    public typealias _ObjectiveCType = NSLocale

    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSLocale {
        return NSLocale(localeIdentifier: identifier)
    }

    public static func _forceBridgeFromObjectiveC(_ x: NSLocale, result: inout Locale?) {
        if !_conditionallyBridgeFromObjectiveC(x, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }

    public static func _conditionallyBridgeFromObjectiveC(_ x: NSLocale, result: inout Locale?) -> Bool {
        result = Locale(identifier: x.localeIdentifier)
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSLocale?) -> Locale {
        var result: Locale?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}

extension NSLocale : _HasCustomAnyHashableRepresentation {
    @nonobjc
    public func _toCustomAnyHashable() -> AnyHashable? {
        return AnyHashable(Locale._unconditionallyBridgeFromObjectiveC(self))
    }
}
