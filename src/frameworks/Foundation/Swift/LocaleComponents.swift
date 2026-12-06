// SPDX-License-Identifier: MIT
@_exported import Foundation

@available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *)
extension Locale {
    public struct LanguageCode: Hashable, Codable, Sendable, ExpressibleByStringLiteral {
        public var identifier: String
        public init(_ identifier: String) { self.identifier = identifier }
        public init(stringLiteral value: String) { self.init(value) }
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.identifier.lowercased() == rhs.identifier.lowercased() }
        public func hash(into hasher: inout Hasher) { hasher.combine(identifier.lowercased()) }
    }
    public struct Region: Hashable, Codable, Sendable, ExpressibleByStringLiteral {
        public var identifier: String
        public init(_ identifier: String) { self.identifier = identifier }
        public init(stringLiteral value: String) { self.init(value) }
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.identifier.lowercased() == rhs.identifier.lowercased() }
        public func hash(into hasher: inout Hasher) { hasher.combine(identifier.lowercased()) }
    }
    public struct Script: Hashable, Codable, Sendable, ExpressibleByStringLiteral {
        public var identifier: String
        public init(_ identifier: String) { self.identifier = identifier }
        public init(stringLiteral value: String) { self.init(value) }
        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.identifier.lowercased() == rhs.identifier.lowercased() }
        public func hash(into hasher: inout Hasher) { hasher.combine(identifier.lowercased()) }
    }

    public struct Language: Hashable, Codable, Sendable {
        public struct Components: Hashable, Codable, Sendable {
            public var languageCode: LanguageCode?
            public var script: Script?
            public var region: Region?
            public init(languageCode: LanguageCode? = nil, script: Script? = nil, region: Region? = nil) {
                self.languageCode = languageCode
                self.script = script
                self.region = region
            }
            public init(identifier: String) { self.init(NSLocale(localeIdentifier: identifier)) }
            public init(language: Language) { self = language.components }
            fileprivate init(_ locale: NSLocale) {
                languageCode = locale.languageCode.map { LanguageCode($0) }
                script = (locale.object(forKey: NSLocaleScriptCode) as? String).map { Script($0) }
                region = locale.countryCode.map { Region($0) }
            }
            fileprivate var identifier: String {
                var values: [String: String] = [:]
                values[NSLocaleLanguageCode] = languageCode?.identifier
                values[NSLocaleScriptCode] = script?.identifier
                values[NSLocaleCountryCode] = region?.identifier
                return NSLocale.localeIdentifier(fromComponents: values as NSDictionary)
            }
        }
        fileprivate let components: Components
        public init(components: Components) { self.components = components }
        public init(identifier: String) { self.init(components: Components(identifier: identifier)) }
        public init(languageCode: LanguageCode? = nil, script: Script? = nil, region: Region? = nil) {
            self.init(components: Components(languageCode: languageCode, script: script, region: region))
        }
        public var languageCode: LanguageCode? { components.languageCode }
        public var script: Script? { components.script }
        public var region: Region? { components.region }
        public var maximalIdentifier: String {
            NSLocale.mineLanguageIdentifier(components.identifier, maximize: true)
        }
        public var minimalIdentifier: String {
            NSLocale.mineLanguageIdentifier(components.identifier, maximize: false)
        }
        public func isEquivalent(to language: Language) -> Bool {
            maximalIdentifier == language.maximalIdentifier
        }
    }

    public init(languageComponents: Language.Components) {
        self.init(identifier: languageComponents.identifier)
    }

    public init(languageCode: LanguageCode? = nil, script: Script? = nil, languageRegion: Region? = nil) {
        self.init(languageComponents: Language.Components(languageCode: languageCode, script: script,
                                                          region: languageRegion))
    }

    public struct Components: Hashable, Codable, Sendable {
        public var languageComponents: Language.Components
        public var region: Region?
        public init(identifier: String) {
            let locale = NSLocale(localeIdentifier: identifier)!
            languageComponents = Language.Components(locale)
            region = Locale.regionOverride(locale)
        }
        public init(locale: Locale) { self.init(identifier: locale.identifier) }
        public init(languageCode: LanguageCode? = nil, script: Script? = nil, languageRegion: Region? = nil) {
            languageComponents = Language.Components(languageCode: languageCode, script: script, region: languageRegion)
        }
    }

    private static func regionOverride(_ locale: NSLocale) -> Region? {
        guard var code = locale.mineRegionOverride()?.uppercased() else { return nil }
        if code.hasSuffix("ZZZZ") { code.removeLast(4) }
        let ascii = code.utf8
        if ascii.count == 2 && ascii.allSatisfy({ (65...90).contains($0) }) ||
           ascii.count == 3 && ascii.allSatisfy({ (48...57).contains($0) }) { return Region(code) }
        return nil
    }
    public var language: Language { Language(components: Language.Components(_bridgeToObjectiveC())) }
    public var region: Region? {
        let locale = _bridgeToObjectiveC()
        return Self.regionOverride(locale) ?? locale.countryCode.map { Region($0) }
    }
}
