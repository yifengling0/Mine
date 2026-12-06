// SPDX-License-Identifier: MIT
@_exported import Foundation
import _MineFoundationValueShims

@available(macOS 12.0, *)
public struct ListFormatStyle<Style: FormatStyle, Base: Sequence>: FormatStyle
where Base.Element == Style.FormatInput, Style.FormatOutput == String {
    private(set) var memberStyle: Style
    public var width: Width = .standard
    public var listType: ListType = .and
    public var locale: Locale = .autoupdatingCurrent

    public enum Width: Int, Codable, Sendable { case standard, short, narrow }
    public enum ListType: Int, Codable, Sendable { case and, or }

    public init(memberStyle: Style) { self.memberStyle = memberStyle }

    public func format(_ value: Base) -> String {
        let members = value.map(memberStyle.format)
        let kind = listType == .or ? "or" : "standard"
        let style: String
        switch width {
        case .standard: style = kind
        case .short: style = kind + "-short"
        case .narrow: style = kind + "-narrow"
        }
        let array = members._bridgeToObjectiveC()
        return MineFormatList(array, locale.identifier, style) ??
            MineFormatList(array, locale.identifier, kind) ??
            MineFormatList(array, locale.identifier, "standard") ?? members.joined(separator: ", ")
    }

    public func locale(_ locale: Locale) -> Self {
        var copy = self
        copy.locale = locale
        return copy
    }
}

@available(macOS 12.0, *)
extension ListFormatStyle: Sendable where Style: Sendable {}

@available(macOS 12.0, *)
public struct StringStyle: FormatStyle, Sendable {
    public func format(_ value: String) -> String { value }
}

@available(macOS 12.0, *)
extension FormatStyle {
    public static func list<MemberStyle, Base>(memberStyle: MemberStyle, type: Self.ListType,
        width: Self.Width = .standard) -> Self where Self == ListFormatStyle<MemberStyle, Base> {
        var style = Self(memberStyle: memberStyle)
        style.width = width
        style.listType = type
        return style
    }

    public static func list<Base>(type: Self.ListType, width: Self.Width = .standard) -> Self
    where Self == ListFormatStyle<StringStyle, Base> {
        list(memberStyle: StringStyle(), type: type, width: width)
    }
}

@available(macOS 12.0, *)
extension Sequence {
    public func formatted<Style: FormatStyle>(_ style: Style) -> Style.FormatOutput where Style.FormatInput == Self {
        style.format(self)
    }
}

@available(macOS 12.0, *)
extension Sequence where Element == String {
    public func formatted() -> String { formatted(.list(type: .and)) }
}

@available(macOS 12.0, *)
public struct FormatStyleCapitalizationContext: Codable, Hashable, Sendable {
    fileprivate let value: Int
    public static var unknown: Self { Self(value: 0) }
    public static var standalone: Self { Self(value: 1) }
    public static var listItem: Self { Self(value: 2) }
    public static var beginningOfSentence: Self { Self(value: 3) }
    public static var middleOfSentence: Self { Self(value: 4) }
}

@available(macOS 12.0, *)
extension Date {
    public struct FormatStyle: ParseableFormatStyle, ParseStrategy, Sendable {
        public struct DateStyle: Codable, Hashable, Sendable {
            fileprivate let rawValue: UInt
            public static let omitted = Self(rawValue: 0)
            public static let numeric = Self(rawValue: 1)
            public static let abbreviated = Self(rawValue: 2)
            public static let long = Self(rawValue: 3)
            public static let complete = Self(rawValue: 4)
        }

        public struct TimeStyle: Codable, Hashable, Sendable {
            fileprivate let rawValue: UInt
            public static let omitted = Self(rawValue: 0)
            public static let shortened = Self(rawValue: 1)
            public static let standard = Self(rawValue: 2)
            public static let complete = Self(rawValue: 3)
        }

        private let dateStyle: DateStyle?
        private let timeStyle: TimeStyle?
        public var locale: Locale
        public var calendar: Calendar
        public var timeZone: TimeZone
        public var capitalizationContext: FormatStyleCapitalizationContext

        public init(date: DateStyle? = nil, time: TimeStyle? = nil,
                    locale: Locale = .autoupdatingCurrent, calendar: Calendar = .current,
                    timeZone: TimeZone = .autoupdatingCurrent,
                    capitalizationContext: FormatStyleCapitalizationContext = .unknown) {
            dateStyle = date
            timeStyle = time
            self.locale = locale
            self.calendar = calendar
            self.timeZone = timeZone
            self.capitalizationContext = capitalizationContext
        }

        public func locale(_ locale: Locale) -> Self {
            var copy = self
            copy.locale = locale
            return copy
        }

        public func format(_ value: Date) -> String {
            MineFormatDateWithContext(makeFormatter(), value._bridgeToObjectiveC(), capitalizationContext.value) ?? ""
        }

        public var parseStrategy: Self { self }

        public func parse(_ value: String) throws -> Date {
            guard let date = makeFormatter().date(from: value) else {
                throw NSError(domain: NSCocoaErrorDomain as String, code: 2048, userInfo: nil)!
            }
            return date as Date
        }

        private func makeFormatter() -> NSDateFormatter {
            let formatter = NSDateFormatter()!
            formatter.locale = locale._bridgeToObjectiveC()
            formatter.calendar = calendar._bridgeToObjectiveC()
            formatter.timeZone = timeZone._bridgeToObjectiveC()
            let defaults = dateStyle == nil && timeStyle == nil
            formatter.dateStyle = Int((dateStyle ?? (defaults ? .numeric : .omitted)).rawValue)
            formatter.timeStyle = Int((timeStyle ?? (defaults ? .shortened : .omitted)).rawValue)
            return formatter
        }

        private enum CodingKeys: String, CodingKey {
            case dateStyle, timeStyle, locale, timeZone, calendar, capitalizationContext
        }

        private struct CalendarValue: Codable {
            let identifier: String
            let locale: Locale?
            let timeZone: TimeZone
            let firstWeekday: Int
            let minimumDaysInFirstWeek: Int

            init(_ calendar: Calendar) {
                identifier = calendar._bridgeToObjectiveC().calendarIdentifier
                locale = calendar.locale
                timeZone = calendar.timeZone
                firstWeekday = calendar.firstWeekday
                minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
            }

            func make() -> Calendar? {
                guard let native = NSCalendar(identifier: identifier) else { return nil }
                var result = Calendar._unconditionallyBridgeFromObjectiveC(native)
                result.locale = locale
                result.timeZone = timeZone
                result.firstWeekday = firstWeekday
                result.minimumDaysInFirstWeek = minimumDaysInFirstWeek
                return result
            }
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let encodedCalendar = try values.decode(CalendarValue.self, forKey: .calendar)
            guard let calendar = encodedCalendar.make() else {
                throw DecodingError.dataCorruptedError(forKey: .calendar, in: values, debugDescription: "Unknown calendar")
            }
            self.init(date: try values.decodeIfPresent(DateStyle.self, forKey: .dateStyle),
                      time: try values.decodeIfPresent(TimeStyle.self, forKey: .timeStyle),
                      locale: try values.decode(Locale.self, forKey: .locale), calendar: calendar,
                      timeZone: try values.decode(TimeZone.self, forKey: .timeZone),
                      capitalizationContext: try values.decode(FormatStyleCapitalizationContext.self, forKey: .capitalizationContext))
        }

        public func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encodeIfPresent(dateStyle, forKey: .dateStyle)
            try values.encodeIfPresent(timeStyle, forKey: .timeStyle)
            try values.encode(locale, forKey: .locale)
            try values.encode(timeZone, forKey: .timeZone)
            try values.encode(CalendarValue(calendar), forKey: .calendar)
            try values.encode(capitalizationContext, forKey: .capitalizationContext)
        }
    }

    public func formatted(date: FormatStyle.DateStyle, time: FormatStyle.TimeStyle) -> String {
        FormatStyle(date: date, time: time).format(self)
    }

    public func formatted() -> String { FormatStyle().format(self) }
}

@available(macOS 12.0, *)
extension FormatStyle where Self == Date.FormatStyle {
    public static var dateTime: Self { Self() }
}

@available(macOS 12.0, *)
extension ParseableFormatStyle where Self == Date.FormatStyle {
    public static var dateTime: Self { Self() }
}

@available(macOS 12.0, *)
public struct ByteCountFormatStyle: FormatStyle, Sendable {
    public enum Style: Int, Codable, Hashable, Sendable { case file, memory, decimal, binary }

    public struct Units: OptionSet, Codable, Hashable, Sendable {
        public var rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static var bytes: Self { Self(rawValue: 1 << 0) }
        public static var kb: Self { Self(rawValue: 1 << 1) }
        public static var mb: Self { Self(rawValue: 1 << 2) }
        public static var gb: Self { Self(rawValue: 1 << 3) }
        public static var tb: Self { Self(rawValue: 1 << 4) }
        public static var pb: Self { Self(rawValue: 1 << 5) }
        public static var eb: Self { Self(rawValue: 1 << 6) }
        public static var zb: Self { Self(rawValue: 1 << 7) }
        public static var ybOrHigher: Self { Self(rawValue: 0xff << 8) }
        public static var all: Self { Self(rawValue: 0xffff) }
        public static var `default`: Self { .all }
    }

    public var attributed: Attributed
    public var style: Style {
        get { attributed.style }
        set { attributed.style = newValue }
    }
    public var allowedUnits: Units {
        get { attributed.allowedUnits }
        set { attributed.allowedUnits = newValue }
    }
    public var spellsOutZero: Bool {
        get { attributed.spellsOutZero }
        set { attributed.spellsOutZero = newValue }
    }
    public var includesActualByteCount: Bool {
        get { attributed.includesActualByteCount }
        set { attributed.includesActualByteCount = newValue }
    }
    public var locale: Locale {
        get { attributed.locale }
        set { attributed.locale = newValue }
    }

    public init(style: Style = .file, allowedUnits: Units = .all, spellsOutZero: Bool = true,
                includesActualByteCount: Bool = false, locale: Locale = .autoupdatingCurrent) {
        attributed = Attributed(style: style, allowedUnits: allowedUnits, spellsOutZero: spellsOutZero,
                                includesActualByteCount: includesActualByteCount, locale: locale)
    }

    public func format(_ value: Int64) -> String {
        var parts = MineByteCountParts()
        return attributed.formatParts(value, parts: &parts)
    }

    public func locale(_ locale: Locale) -> Self {
        var copy = self
        copy.locale = locale
        return copy
    }

    public struct Attributed: FormatStyle, Sendable {
        public var style: Style
        public var allowedUnits: Units
        public var spellsOutZero: Bool
        public var includesActualByteCount: Bool
        public var locale: Locale

        fileprivate func formatParts(_ value: Int64, parts: inout MineByteCountParts) -> String {
            MineFormatByteCount(value, style.rawValue, Int(truncatingIfNeeded: allowedUnits.rawValue),
                                spellsOutZero, includesActualByteCount, locale._bridgeToObjectiveC(), &parts) ?? ""
        }

        public func format(_ value: Int64) -> AttributedString {
            var parts = MineByteCountParts()
            let text = formatParts(value, parts: &parts)
            var result = AttributedString(text)
            typealias Key = AttributeScopes.FoundationAttributes.ByteCountAttribute
            func assign(_ range: NSRange, _ component: Key.Component) {
                guard range.length > 0, let span = Range(range, in: text),
                      let lower = AttributedString.Index(span.lowerBound, within: result),
                      let upper = AttributedString.Index(span.upperBound, within: result) else { return }
                result[lower..<upper][Key.self] = component
            }
            let units: [Key.Unit] = [.byte, .kb, .mb, .gb, .tb, .pb, .eb, .zb, .yb]
            assign(parts.count, parts.countSpelledOut.boolValue ? .spelledOutValue : .value)
            assign(parts.unit, .unit(units[min(parts.unitIndex, units.count - 1)]))
            assign(parts.actual, .actualByteCount)
            return result
        }

        public func locale(_ locale: Locale) -> Self {
            var copy = self
            copy.locale = locale
            return copy
        }
    }
}

@available(macOS 12.0, *)
extension FormatStyle where Self == ByteCountFormatStyle {
    public static func byteCount(style: Self.Style, allowedUnits: Self.Units = .all, spellsOutZero: Bool = true,
                                 includesActualByteCount: Bool = false) -> Self {
        Self(style: style, allowedUnits: allowedUnits, spellsOutZero: spellsOutZero,
             includesActualByteCount: includesActualByteCount)
    }
}
