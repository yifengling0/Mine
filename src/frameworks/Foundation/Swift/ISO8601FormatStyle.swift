// SPDX-License-Identifier: MIT

@available(macOS 12.0, *)
extension Date {
    public struct ISO8601FormatStyle: Sendable {
        public enum TimeZoneSeparator: String, Codable, Sendable {
            case colon = ":"
            case omitted = ""
        }
        public enum DateSeparator: String, Codable, Sendable {
            case dash = "-"
            case omitted = ""
        }
        public enum TimeSeparator: String, Codable, Sendable {
            case colon = ":"
            case omitted = ""
        }
        public enum DateTimeSeparator: String, Codable, Sendable {
            case space = " "
            case standard = "'T'"
        }

        private struct Fields: OptionSet, Hashable, Sendable {
            let rawValue: UInt
            static let year = Self(rawValue: 1 << 0)
            static let month = Self(rawValue: 1 << 1)
            static let weekOfYear = Self(rawValue: 1 << 2)
            static let day = Self(rawValue: 1 << 3)
            static let time = Self(rawValue: 1 << 4)
            static let timeZone = Self(rawValue: 1 << 5)
            static let full: Self = [.year, .month, .day, .time, .timeZone]
        }

        public private(set) var dateSeparator: DateSeparator
        public private(set) var dateTimeSeparator: DateTimeSeparator
        public private(set) var timeSeparator: TimeSeparator
        public private(set) var timeZoneSeparator: TimeZoneSeparator
        public private(set) var includingFractionalSeconds: Bool
        public var timeZone: TimeZone
        private var fields: Fields = []

        @_disfavoredOverload
        public init(
            dateSeparator: DateSeparator = .dash, dateTimeSeparator: DateTimeSeparator = .standard,
            timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!
        ) {
            self.init(dateSeparator: dateSeparator, dateTimeSeparator: dateTimeSeparator,
                      timeSeparator: .colon, timeZoneSeparator: .omitted, timeZone: timeZone)
        }

        public init(
            dateSeparator: DateSeparator = .dash, dateTimeSeparator: DateTimeSeparator = .standard,
            timeSeparator: TimeSeparator = .colon, timeZoneSeparator: TimeZoneSeparator = .omitted,
            includingFractionalSeconds: Bool = false, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!
        ) {
            self.dateSeparator = dateSeparator
            self.dateTimeSeparator = dateTimeSeparator
            self.timeSeparator = timeSeparator
            self.timeZoneSeparator = timeZoneSeparator
            self.includingFractionalSeconds = includingFractionalSeconds
            self.timeZone = timeZone
        }

        private func adding(_ field: Fields) -> Self {
            var copy = self
            copy.fields.insert(field)
            return copy
        }

        public func year() -> Self { adding(.year) }
        public func weekOfYear() -> Self { adding(.weekOfYear) }
        public func month() -> Self { adding(.month) }
        public func day() -> Self { adding(.day) }

        public func time(includingFractionalSeconds: Bool) -> Self {
            var copy = adding(.time)
            copy.includingFractionalSeconds = includingFractionalSeconds
            return copy
        }

        public func timeZone(separator: TimeZoneSeparator) -> Self {
            adding(.timeZone).timeZoneSeparator(separator)
        }

        public func dateSeparator(_ separator: DateSeparator) -> Self {
            var copy = self
            copy.dateSeparator = separator
            return copy
        }

        public func dateTimeSeparator(_ separator: DateTimeSeparator) -> Self {
            var copy = self
            copy.dateTimeSeparator = separator
            return copy
        }

        public func timeSeparator(_ separator: TimeSeparator) -> Self {
            var copy = self
            copy.timeSeparator = separator
            return copy
        }

        public func timeZoneSeparator(_ separator: TimeZoneSeparator) -> Self {
            var copy = self
            copy.timeZoneSeparator = separator
            return copy
        }

        private enum CodingKeys: String, CodingKey {
            case dateSeparator, dateTimeSeparator, timeSeparator, timeZoneSeparator
            case includingFractionalSeconds, timeZone, fields
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                dateSeparator: try values.decode(DateSeparator.self, forKey: .dateSeparator),
                dateTimeSeparator: try values.decode(DateTimeSeparator.self, forKey: .dateTimeSeparator),
                timeSeparator: try values.decode(TimeSeparator.self, forKey: .timeSeparator),
                timeZoneSeparator: try values.decode(TimeZoneSeparator.self, forKey: .timeZoneSeparator),
                includingFractionalSeconds: try values.decode(Bool.self, forKey: .includingFractionalSeconds),
                timeZone: try values.decode(TimeZone.self, forKey: .timeZone))
            fields = Fields(rawValue: try values.decode(UInt.self, forKey: .fields))
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(dateSeparator, forKey: .dateSeparator)
            try values.encode(dateTimeSeparator, forKey: .dateTimeSeparator)
            try values.encode(timeSeparator, forKey: .timeSeparator)
            try values.encode(timeZoneSeparator, forKey: .timeZoneSeparator)
            try values.encode(includingFractionalSeconds, forKey: .includingFractionalSeconds)
            try values.encode(timeZone, forKey: .timeZone)
            try values.encode(fields.rawValue, forKey: .fields)
        }

        private func makeFormatter() -> NSISO8601DateFormatter {
            let selection = fields.isEmpty ? Fields.full : fields
            var options: NSISO8601DateFormatOptions = []
            if selection.contains(.year) { options.insert(.withYear) }
            if selection.contains(.month) { options.insert(.withMonth) }
            if selection.contains(.weekOfYear) { options.insert(.withWeekOfYear) }
            if selection.contains(.day) { options.insert(.withDay) }
            if selection.contains(.time) { options.insert(.withTime) }
            if selection.contains(.timeZone) { options.insert(.withTimeZone) }
            if dateSeparator == .dash { options.insert(.withDashSeparatorInDate) }
            if dateTimeSeparator == .space { options.insert(.withSpaceBetweenDateAndTime) }
            if timeSeparator == .colon { options.insert(.withColonSeparatorInTime) }
            if timeZoneSeparator == .colon { options.insert(.withColonSeparatorInTimeZone) }
            if includingFractionalSeconds { options.insert(.withFractionalSeconds) }
            let formatter = NSISO8601DateFormatter()!
            formatter.formatOptions = options
            formatter.timeZone = timeZone._bridgeToObjectiveC()
            return formatter
        }
    }

    public func ISO8601Format(_ style: ISO8601FormatStyle = .init()) -> String {
        style.format(self)
    }

    public func formatted<S: Foundation.FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == Date {
        style.format(self)
    }
}

@available(macOS 12.0, *)
extension Date.ISO8601FormatStyle: ParseableFormatStyle, ParseStrategy {
    public func format(_ value: Date) -> String {
        makeFormatter().string(from: value._bridgeToObjectiveC()) ?? ""
    }

    public var parseStrategy: Self { self }

    public func parse(_ value: String) throws -> Date {
        guard let date = makeFormatter().date(from: value) else {
            throw NSError(domain: NSCocoaErrorDomain as String, code: 2048, userInfo: nil)!
        }
        return date as Date
    }
}

@available(macOS 12.0, *)
extension FormatStyle where Self == Date.ISO8601FormatStyle {
    public static var iso8601: Self { .init() }
}

@available(macOS 12.0, *)
extension ParseableFormatStyle where Self == Date.ISO8601FormatStyle {
    public static var iso8601: Self { .init() }
}

@available(macOS 12.0, *)
extension ParseStrategy where Self == Date.ISO8601FormatStyle {
    @_disfavoredOverload public static var iso8601: Self { .init() }
}
