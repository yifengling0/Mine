// SPDX-License-Identifier: MIT
@_exported import Foundation
import _MineFoundationValueShims
#if MINE_FOUNDATION_FRAMEWORK
import CoreGraphics
#endif

public protocol _FormatSpecifiable: Equatable, Sendable {
    associatedtype _Arg: CVarArg, Sendable
    var _arg: _Arg { get }
}

extension Int: _FormatSpecifiable { public var _arg: Int64 { Int64(self) } }
extension Int8: _FormatSpecifiable { public var _arg: Int32 { Int32(self) } }
extension Int16: _FormatSpecifiable { public var _arg: Int32 { Int32(self) } }
extension Int32: _FormatSpecifiable { public var _arg: Int32 { self } }
extension Int64: _FormatSpecifiable { public var _arg: Int64 { self } }
extension UInt: _FormatSpecifiable { public var _arg: UInt64 { UInt64(self) } }
extension UInt8: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) } }
extension UInt16: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) } }
extension UInt32: _FormatSpecifiable { public var _arg: UInt32 { self } }
extension UInt64: _FormatSpecifiable { public var _arg: UInt64 { self } }
extension Float: _FormatSpecifiable { public var _arg: Float { self } }
extension Double: _FormatSpecifiable { public var _arg: Double { self } }
#if MINE_FOUNDATION_FRAMEWORK
extension CoreGraphics.CGFloat: _FormatSpecifiable { public var _arg: Self { self } }
#endif

private func localizationSpecifier<T>(_ type: T.Type) -> String? {
    switch type {
    case is Int.Type, is Int64.Type: return "%lld"
    case is Int8.Type, is Int16.Type, is Int32.Type: return "%d"
    case is UInt.Type, is UInt64.Type: return "%llu"
    case is UInt8.Type, is UInt16.Type, is UInt32.Type: return "%u"
    case is Float.Type: return "%f"
    case is Double.Type: return "%lf"
    default:
        #if MINE_FOUNDATION_FRAMEWORK
        if type is CoreGraphics.CGFloat.Type { return "%lf" }
        #endif
        return nil
    }
}

private struct LocalizedArgument: Sendable, Equatable {
    let identity: [String]
    let type: String
    let resolve: @Sendable (Locale) -> any CVarArg

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.type == rhs.type && lhs.identity == rhs.identity }
}

extension String {
    public struct LocalizationValue: Equatable, ExpressibleByStringInterpolation, Sendable {
        fileprivate let key: String
        private let arguments: [LocalizedArgument]

        public init(_ value: String) {
            key = value
            arguments = []
        }

        public init(stringLiteral value: String) { self.init(value) }

        public init(stringInterpolation: StringInterpolation) {
            arguments = stringInterpolation.arguments
            let joined = stringInterpolation.segments.joined()
            key = arguments.isEmpty ? joined.replacingOccurrences(of: "%%", with: "%") : joined
        }

        public struct StringInterpolation: StringInterpolationProtocol, Sendable {
            fileprivate var segments: [String] = []
            fileprivate var arguments: [LocalizedArgument] = []

            public init(literalCapacity: Int, interpolationCount: Int) {
                segments.reserveCapacity(interpolationCount)
                arguments.reserveCapacity(interpolationCount)
            }

            public mutating func appendLiteral(_ literal: String) {
                segments.append(literal.replacingOccurrences(of: "%", with: "%%"))
            }

            private mutating func append(_ specifier: String, _ argument: LocalizedArgument) {
                segments.append(specifier)
                arguments.append(argument)
            }

            public mutating func appendInterpolation(_ string: String) {
                append("%@", LocalizedArgument(identity: [string], type: "%@", resolve: { _ in string }))
            }

            public mutating func appendInterpolation(_ substring: Substring) { appendInterpolation(String(substring)) }

            public mutating func appendInterpolation<T>(_ value: T) {
                appendInterpolation(String(describing: value))
            }

            public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T) {
                if let specifier = localizationSpecifier(T.self) {
                    appendInterpolation(value, specifier: specifier)
                } else {
                    appendInterpolation(String(describing: value))
                }
            }

            public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T, specifier: String) {
                guard let type = localizationSpecifier(T._Arg.self) else {
                    appendInterpolation(String(describing: value))
                    return
                }
                let argument = value._arg
                append(specifier, LocalizedArgument(identity: [String(reflecting: T.self), String(describing: value)],
                    type: type, resolve: { _ in argument }))
            }

            @preconcurrency
            public mutating func appendInterpolation<T: Sendable, F: FormatStyle & Sendable>(_ value: T, format: F)
                where F.FormatInput == T, F.FormatOutput: StringProtocol {
                append("%@", LocalizedArgument(
                    identity: [String(reflecting: value), String(reflecting: format)], type: "%@",
                    resolve: { locale in String(format.locale(locale).format(value)) }))
            }

            public mutating func appendInterpolation<T: CustomLocalizedStringResourceConvertible>(_ value: T) {
                let resource = value.localizedStringResource
                append("%@", LocalizedArgument(identity: [resource.key, resource.locale.identifier], type: "%@",
                    resolve: { _ in String(localized: resource) }))
            }
        }

        fileprivate func render(key: String, table: String?, bundle: NSBundle?, locale: Locale,
                                selectLanguage: Bool, replacements: NSMutableArray? = nil) -> String {
            let format: String?
            if selectLanguage {
                format = bundle?.localizedString(forKey: key, value: self.key, table: table,
                                                 localizations: [locale.identifier])
            } else {
                format = bundle?.localizedString(forKey: key, value: self.key, table: table)
            }
            let value = format ?? self.key
            guard !arguments.isEmpty else { return value }
            let values = arguments.map { $0.resolve(locale) }
            let types = arguments.map(\.type)._bridgeToObjectiveC()
            func resolve(_ format: String) -> String? {
                replacements?.removeAllObjects()
                return withVaList(values) {
                    MineFormatLocalizedString(format, locale._bridgeToObjectiveC(), $0, types, replacements)
                }
            }
            return resolve(value) ?? resolve(self.key) ?? self.key
        }
    }

    public init(localized keyAndValue: LocalizationValue, table: String? = nil, bundle: NSBundle? = nil,
                locale: Locale = .current, comment: StaticString? = nil) {
        self = keyAndValue.render(key: keyAndValue.key, table: table, bundle: bundle ?? NSBundle.main(),
                                  locale: locale, selectLanguage: false)
    }

    public init(localized key: StaticString, defaultValue: LocalizationValue, table: String? = nil,
                bundle: NSBundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = defaultValue.render(key: key.description, table: table, bundle: bundle ?? NSBundle.main(),
                                   locale: locale, selectLanguage: false)
    }

    @_disfavoredOverload
    public init(localized resource: LocalizedStringResource) {
        self = resource.defaultValue.render(key: resource.key, table: resource.table,
            bundle: resource.bundle.resolve(), locale: resource.locale, selectLanguage: true)
    }
}

public protocol CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { get }
}

public struct LocalizedStringResource: Equatable, ExpressibleByStringInterpolation,
                                       CustomLocalizedStringResourceConvertible, @unchecked Sendable {
    public let key: String
    public let defaultValue: String.LocalizationValue
    public let table: String?
    public var locale: Locale
    public let bundle: BundleDescription

    public enum BundleDescription: Sendable {
        case main
        case forClass(AnyClass)
        case atURL(URL)

        fileprivate func resolve() -> NSBundle? {
            switch self {
            case .main: return NSBundle.main()
            case let .forClass(type): return NSBundle(for: type)
            case let .atURL(url): return NSBundle(url: url._bridgeToObjectiveC())
            }
        }

        fileprivate func matches(_ other: Self) -> Bool {
            switch (self, other) {
            case (.main, .main): return true
            case let (.forClass(lhs), .forClass(rhs)): return ObjectIdentifier(lhs) == ObjectIdentifier(rhs)
            case let (.atURL(lhs), .atURL(rhs)): return lhs == rhs
            default: return false
            }
        }
    }

    public init(_ keyAndValue: String.LocalizationValue, table: String? = nil, locale: Locale = .current,
                bundle: BundleDescription = .main, comment: StaticString? = nil) {
        key = keyAndValue.key
        defaultValue = keyAndValue
        self.table = table
        self.locale = locale
        self.bundle = bundle
    }

    public init(_ key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil,
                locale: Locale = .current, bundle: BundleDescription = .main, comment: StaticString? = nil) {
        self.key = key.description
        self.defaultValue = defaultValue
        self.table = table
        self.locale = locale
        self.bundle = bundle
    }

    @_disfavoredOverload
    public init(_ keyAndValue: String.LocalizationValue, table: String? = nil, locale: Locale = .current,
                bundle: NSBundle, comment: StaticString? = nil) {
        self.init(keyAndValue, table: table, locale: locale,
                  bundle: .atURL(URL._unconditionallyBridgeFromObjectiveC(bundle.bundleURL)), comment: comment)
    }

    @_disfavoredOverload
    public init(_ key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil,
                locale: Locale = .current, bundle: NSBundle, comment: StaticString? = nil) {
        self.init(key, defaultValue: defaultValue, table: table, locale: locale,
                  bundle: .atURL(URL._unconditionallyBridgeFromObjectiveC(bundle.bundleURL)), comment: comment)
    }

    public init(stringLiteral value: String) { self.init(.init(value)) }

    public init(stringInterpolation: String.LocalizationValue.StringInterpolation) {
        self.init(.init(stringInterpolation: stringInterpolation))
    }

    public var localizedStringResource: Self { self }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key && lhs.defaultValue == rhs.defaultValue && lhs.table == rhs.table &&
            lhs.locale == rhs.locale && lhs.bundle.matches(rhs.bundle)
    }
}

#if MINE_FOUNDATION_FRAMEWORK
extension AttributedString {
    public struct FormattingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let applyReplacementIndexAttribute = Self(rawValue: 1)
    }

    public init(localized key: String.LocalizationValue, options: FormattingOptions = [],
                table: String? = nil, bundle: NSBundle? = nil, locale: Locale? = nil,
                comment: StaticString? = nil) {
        self = Self.localizedText(key.key, value: key, options: options, table: table,
                                  bundle: bundle ?? NSBundle.main(), locale: locale ?? .current,
                                  selectLanguage: false)
    }

    public init(localized key: StaticString, defaultValue: String.LocalizationValue,
                options: FormattingOptions = [], table: String? = nil, bundle: NSBundle? = nil,
                locale: Locale? = nil, comment: StaticString? = nil) {
        self = Self.localizedText(key.description, value: defaultValue, options: options, table: table,
                                  bundle: bundle ?? NSBundle.main(), locale: locale ?? .current,
                                  selectLanguage: false)
    }

    @_disfavoredOverload
    public init(localized resource: LocalizedStringResource) {
        self = Self.localizedText(resource.key, value: resource.defaultValue, options: [], table: resource.table,
                                  bundle: resource.bundle.resolve(), locale: resource.locale, selectLanguage: true)
    }

    private static func localizedText(_ key: String, value: String.LocalizationValue, options: FormattingOptions,
                                      table: String?, bundle: NSBundle?, locale: Locale,
                                      selectLanguage: Bool) -> AttributedString {
        let ranges = NSMutableArray()
        let text = value.render(key: key, table: table, bundle: bundle, locale: locale,
                                selectLanguage: selectLanguage, replacements: ranges)
        let markdown = MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var prefix = "\u{E000}"
        while text.contains(prefix) { prefix += "\u{E000}" }
        var marked = text
        var replacements: [(marker: String, text: String, position: Int)] = []
        for index in (0..<(ranges?.count ?? 0)).reversed() {
            guard let record = ranges?.object(at: index) as? NSArray, record.count == 3,
                  let position = record.object(at: 0) as? NSNumber,
                  let offset = record.object(at: 1) as? NSNumber,
                  let length = record.object(at: 2) as? NSNumber,
                  let range = Range(NSRange(location: offset.intValue, length: length.intValue), in: marked)
            else { continue }
            // Keep replacement strings literal when parsing translator-supplied Markdown.
            let marker = "\(prefix)\(index)\u{E001}"
            replacements.append((marker, String(marked[range]), position.intValue))
            marked.replaceSubrange(range, with: marker)
        }
        guard var result = try? AttributedString(markdown: marked, options: markdown) else {
            return AttributedString(text)
        }
        for replacement in replacements {
            guard let range = result.range(of: replacement.marker) else {
                return (try? AttributedString(markdown: text, options: markdown)) ?? AttributedString(text)
            }
            var attributes = result[range].runs.first?.attributes ?? AttributeContainer()
            if options.contains(.applyReplacementIndexAttribute) {
                attributes[AttributeScopes.FoundationAttributes.ReplacementIndexAttribute.self] = replacement.position
            }
            result.replaceSubrange(range, with: AttributedString(replacement.text, attributes: attributes))
        }
        return result
    }
}
#endif
