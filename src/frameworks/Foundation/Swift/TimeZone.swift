// SPDX-License-Identifier: MIT

public struct TimeZone: ReferenceConvertible, Hashable, Codable, @unchecked Sendable {
    public typealias ReferenceType = NSTimeZone

    private let storage: NSTimeZone
    private let updatesWithSystem: Bool

    private init(_ reference: NSTimeZone, updatesWithSystem: Bool = false) {
        storage = reference
        self.updatesWithSystem = updatesWithSystem
    }

    private var reference: NSTimeZone {
        updatesWithSystem ? (NSTimeZone.system() ?? storage) : storage
    }

    public init?(identifier: __shared String) {
        guard let value = NSTimeZone(name: identifier) else { return nil }
        self.init(value)
    }

    public init?(secondsFromGMT seconds: Int) {
        guard let value = NSTimeZone(forSecondsFromGMT: seconds) else { return nil }
        self.init(value)
    }

    public init?(abbreviation: __shared String) {
        let abbreviations = NSTimeZone.abbreviationDictionary()
        if let name = abbreviations?.object(forKey: abbreviation) as? String {
            self.init(identifier: name)
            return
        }
        // The standard GMT and UTC signed offsets are themselves valid identifiers.
        guard abbreviation.hasPrefix("GMT+") || abbreviation.hasPrefix("GMT-") ||
              abbreviation.hasPrefix("UTC+") || abbreviation.hasPrefix("UTC-") else { return nil }
        self.init(identifier: abbreviation.hasPrefix("UTC") ? "GMT" + abbreviation.dropFirst(3) : abbreviation)
    }

    public static var current: TimeZone { TimeZone(NSTimeZone.system() ?? gmt.storage) }
    public static var autoupdatingCurrent: TimeZone { TimeZone(current.storage, updatesWithSystem: true) }
    public static var gmt: TimeZone { TimeZone(secondsFromGMT: 0)! }

    public var identifier: String { reference.name ?? "GMT" }
    public var description: String { identifier }
    public var debugDescription: String { identifier }

    public func secondsFromGMT(for date: Date = Date()) -> Int { reference.secondsFromGMT(for: date._bridgeToObjectiveC()) }
    public func abbreviation(for date: Date = Date()) -> String? { reference.abbreviation(for: date._bridgeToObjectiveC()) }
    public func isDaylightSavingTime(for date: Date = Date()) -> Bool { reference.isDaylightSavingTime(for: date._bridgeToObjectiveC()) }
    public func daylightSavingTimeOffset(for date: Date = Date()) -> TimeInterval {
        reference.daylightSavingTimeOffset(for: date._bridgeToObjectiveC())
    }
    public func nextDaylightSavingTimeTransition(after date: Date) -> Date? {
        reference.nextDaylightSavingTimeTransition(after: date._bridgeToObjectiveC()).map { $0 as Date }
    }
    public var nextDaylightSavingTimeTransition: Date? { nextDaylightSavingTimeTransition(after: Date()) }

    public func localizedName(for style: NSTimeZoneNameStyle, locale: Locale?) -> String? {
        reference.localizedName(style, locale: locale?._bridgeToObjectiveC())
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.updatesWithSystem || rhs.updatesWithSystem {
            return lhs.updatesWithSystem && rhs.updatesWithSystem
        }
        return lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(updatesWithSystem)
        if !updatesWithSystem { hasher.combine(identifier) }
    }

    private enum CodingKeys: Int, CodingKey {
        case identifier
        case autoupdating
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if try values.decodeIfPresent(Bool.self, forKey: .autoupdating) == true {
            self = .autoupdatingCurrent
            return
        }
        let identifier = try values.decode(String.self, forKey: .identifier)
        guard let result = TimeZone(identifier: identifier) else {
            throw DecodingError.dataCorruptedError(forKey: .identifier, in: values,
                                                   debugDescription: "Unknown time zone \(identifier)")
        }
        self = result
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(identifier, forKey: .identifier)
        if updatesWithSystem { try values.encode(true, forKey: .autoupdating) }
    }
}

extension TimeZone: _ObjectiveCBridgeable {
    public func _bridgeToObjectiveC() -> NSTimeZone { reference }
    public static func _forceBridgeFromObjectiveC(_ source: NSTimeZone, result: inout TimeZone?) {
        result = TimeZone(source)
    }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSTimeZone, result: inout TimeZone?) -> Bool {
        result = TimeZone(source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSTimeZone?) -> TimeZone {
        source.map { TimeZone($0) } ?? .gmt
    }
}
