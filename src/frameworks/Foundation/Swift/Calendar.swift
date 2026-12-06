// SPDX-License-Identifier: MIT
@_exported import Foundation

public struct Calendar: Hashable, @unchecked Sendable {
    public enum Identifier: Hashable, Sendable {
        case gregorian, buddhist, chinese, coptic, ethiopicAmeteMihret, ethiopicAmeteAlem, hebrew, iso8601,
             indian, islamic, islamicCivil, japanese, persian, republicOfChina, islamicTabular, islamicUmmAlQura

        fileprivate var name: String {
            switch self {
            case .gregorian: return "gregorian"
            case .buddhist: return "buddhist"
            case .chinese: return "chinese"
            case .coptic: return "coptic"
            case .ethiopicAmeteMihret: return "ethiopic"
            case .ethiopicAmeteAlem: return "ethiopic-amete-alem"
            case .hebrew: return "hebrew"
            case .iso8601: return "iso8601"
            case .indian: return "indian"
            case .islamic: return "islamic"
            case .islamicCivil: return "islamic-civil"
            case .japanese: return "japanese"
            case .persian: return "persian"
            case .republicOfChina: return "roc"
            case .islamicTabular: return "islamic-tbla"
            case .islamicUmmAlQura: return "islamic-umalqura"
            }
        }
        fileprivate static func forName(_ name: String) -> Identifier {
            let identifiers: [Identifier] = [.gregorian, .buddhist, .chinese, .coptic, .ethiopicAmeteMihret,
                .ethiopicAmeteAlem, .hebrew, .iso8601, .indian, .islamic, .islamicCivil, .japanese,
                .persian, .republicOfChina, .islamicTabular, .islamicUmmAlQura]
            return identifiers.first { $0.name == name } ?? .gregorian
        }
    }

    public enum Component: Hashable, Sendable {
        case era, year, month, day, hour, minute, second, weekday, weekdayOrdinal, quarter, weekOfMonth,
             weekOfYear, yearForWeekOfYear, nanosecond, calendar, timeZone, isLeapMonth, dayOfYear
        fileprivate var unit: NSCalendarUnit {
            switch self {
            case .era: return 1<<1
            case .year: return 1<<2
            case .month: return 1<<3
            case .day: return 1<<4
            case .hour: return 1<<5
            case .minute: return 1<<6
            case .second: return 1<<7
            case .weekday: return 1<<9
            case .weekdayOrdinal: return 1<<10
            case .quarter: return 1<<11
            case .weekOfMonth: return 1<<12
            case .weekOfYear: return 1<<13
            case .yearForWeekOfYear: return 1<<14
            case .nanosecond: return 1<<15
            case .calendar: return 1<<20
            case .timeZone: return 1<<21
            case .isLeapMonth: return 1<<3
            case .dayOfYear: return 1<<16
            }
        }
    }

    public let identifier: Identifier
    private var storage: NSCalendar

    public init(identifier: __shared Identifier) {
        self.identifier = identifier
        self.storage = NSCalendar(identifier: identifier.name)!
    }
    public static var current: Calendar {
        Calendar(NSCalendar.mineCurrent()!)
    }
    private init(_ source: NSCalendar) {
        identifier = Identifier.forName(source.calendarIdentifier)
        storage = source.copy() as! NSCalendar
    }
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = storage.copy() as! NSCalendar }
    }
    public var timeZone: TimeZone {
        get { TimeZone._unconditionallyBridgeFromObjectiveC(storage.timeZone) }
        set { unique(); storage.timeZone = newValue._bridgeToObjectiveC() }
    }
    public var locale: Locale? {
        get { storage.locale.map { Locale(identifier:$0.localeIdentifier) } }
        set { unique(); storage.locale = newValue?._bridgeToObjectiveC() }
    }
    public var firstWeekday: Int {
        get { Int(storage.firstWeekday) }
        set { unique(); storage.firstWeekday = newValue }
    }
    public var minimumDaysInFirstWeek: Int {
        get { Int(storage.minimumDaysInFirstWeek) }
        set { unique(); storage.minimumDaysInFirstWeek = newValue }
    }
    public var shortWeekdaySymbols: [String] {
        guard let formatter = NSDateFormatter() else { return [] }
        formatter.locale = storage.locale
        formatter.calendar = storage
        return formatter.shortWeekdaySymbols as? [String] ?? []
    }
    public var standaloneWeekdaySymbols: [String] {
        guard let formatter = NSDateFormatter() else { return [] }
        formatter.locale = storage.locale
        formatter.calendar = storage
        return formatter.standaloneWeekdaySymbols as? [String] ?? []
    }
    public static func ==(a: Calendar, b: Calendar) -> Bool {
        a.identifier == b.identifier && a.timeZone == b.timeZone && a.locale == b.locale &&
            a.firstWeekday == b.firstWeekday && a.minimumDaysInFirstWeek == b.minimumDaysInFirstWeek
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier); hasher.combine(timeZone); hasher.combine(locale)
        hasher.combine(firstWeekday); hasher.combine(minimumDaysInFirstWeek)
    }
    public func startOfDay(for date: Date) -> Date {
        Date._unconditionallyBridgeFromObjectiveC(storage.startOfDay(for:date._bridgeToObjectiveC()))
    }
    public func date(byAdding component: Component, value: Int, to date: Date, wrappingComponents: Bool = false) -> Date? {
        storage.date(byAdding:component.unit,value:value,to:date._bridgeToObjectiveC(),options:wrappingComponents ? 1 : 0)
            .map { Date._unconditionallyBridgeFromObjectiveC($0) }
    }
    public func date(bySetting component: Component, value: Int, of date: Date) -> Date? {
        switch component {
        case .calendar, .timeZone, .isLeapMonth: return nil
        default:
            return storage.date(bySetting: component.unit, value: value, of: date._bridgeToObjectiveC())
                .map { Date._unconditionallyBridgeFromObjectiveC($0) }
        }
    }
    public func date(from components: DateComponents) -> Date? {
        storage.date(from: components._bridgeToObjectiveC())
            .map { Date._unconditionallyBridgeFromObjectiveC($0) }
    }
    public func date(byAdding components: DateComponents, to date: Date, wrappingComponents: Bool = false) -> Date? {
        storage.date(byAdding: components._bridgeToObjectiveC(), to: date._bridgeToObjectiveC(),
                     options: wrappingComponents ? 1 : 0)
            .map { Date._unconditionallyBridgeFromObjectiveC($0) }
    }
    public func component(_ component: Component, from date: Date) -> Int {
        storage.component(component.unit,from:date._bridgeToObjectiveC())
    }
    public func dateComponents(_ components: Set<Component>, from date: Date) -> DateComponents {
        var result = DateComponents()
        let requested = components.reduce(NSCalendarUnit(0)) { $0 | $1.unit }
        if let values = storage.components(requested,from:date._bridgeToObjectiveC()) {
            for component in components {
                switch component {
                case .calendar: result.calendar = self
                case .timeZone: result.timeZone = timeZone
                case .isLeapMonth: result.isLeapMonth = values.isLeapMonth
                case .dayOfYear: result.dayOfYear = self.component(.dayOfYear,from:date)
                default:
                    let value = values.value(forComponent:component.unit)
                    if value != Int.max { result.setValue(value,for:component) }
                }
            }
        }
        return result
    }
}

extension Calendar: _ObjectiveCBridgeable {
    public func _bridgeToObjectiveC() -> NSCalendar {
        storage.copy() as! NSCalendar
    }
    public static func _forceBridgeFromObjectiveC(_ source: NSCalendar, result: inout Calendar?) {
        result = Calendar(source)
    }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSCalendar, result: inout Calendar?) -> Bool {
        result = Calendar(source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSCalendar?) -> Calendar {
        source.map(Calendar.init) ?? .current
    }
}

public struct DateComponents: Hashable, Sendable {
    public var calendar: Calendar?
    public var timeZone: TimeZone?
    public var era, year, month, day, hour, minute, second, nanosecond: Int?
    public var weekday, weekdayOrdinal, quarter, weekOfMonth, weekOfYear, yearForWeekOfYear, dayOfYear: Int?
    public var isLeapMonth: Bool?
    public var date: Date? { calendar?.date(from: self) }
    public init(calendar: Calendar? = nil, timeZone: TimeZone? = nil, era: Int? = nil, year: Int? = nil,
                month: Int? = nil, day: Int? = nil, hour: Int? = nil, minute: Int? = nil, second: Int? = nil,
                nanosecond: Int? = nil, weekday: Int? = nil, weekdayOrdinal: Int? = nil, quarter: Int? = nil,
                weekOfMonth: Int? = nil, weekOfYear: Int? = nil, yearForWeekOfYear: Int? = nil) {
        self.calendar=calendar; self.timeZone=timeZone; self.era=era; self.year=year; self.month=month; self.day=day
        self.hour=hour; self.minute=minute; self.second=second; self.nanosecond=nanosecond
        self.weekday=weekday; self.weekdayOrdinal=weekdayOrdinal; self.quarter=quarter
        self.weekOfMonth=weekOfMonth; self.weekOfYear=weekOfYear; self.yearForWeekOfYear=yearForWeekOfYear
    }
    public mutating func setValue(_ value: Int?, for component: Calendar.Component) {
        switch component {
        case .era: era=value
        case .year: year=value
        case .month: month=value
        case .day: day=value
        case .hour: hour=value
        case .minute: minute=value
        case .second: second=value
        case .nanosecond: nanosecond=value
        case .weekday: weekday=value
        case .weekdayOrdinal: weekdayOrdinal=value
        case .quarter: quarter=value
        case .weekOfMonth: weekOfMonth=value
        case .weekOfYear: weekOfYear=value
        case .yearForWeekOfYear: yearForWeekOfYear=value
        case .dayOfYear: dayOfYear=value
        default: break
        }
    }

    fileprivate func _bridgeToObjectiveC() -> NSDateComponents {
        let result = NSDateComponents()!
        result.calendar = calendar?._bridgeToObjectiveC()
        result.timeZone = timeZone?._bridgeToObjectiveC()
        if let isLeapMonth { result.leapMonth = isLeapMonth }
        let values: [(Calendar.Component, Int?)] = [
            (.era, era), (.year, year), (.month, month), (.day, day), (.hour, hour),
            (.minute, minute), (.second, second), (.nanosecond, nanosecond),
            (.weekday, weekday), (.weekdayOrdinal, weekdayOrdinal), (.quarter, quarter),
            (.weekOfMonth, weekOfMonth), (.weekOfYear, weekOfYear), (.yearForWeekOfYear, yearForWeekOfYear),
        ]
        for (component, value) in values {
            if let value { result.setValue(value, forComponent: component.unit) }
        }
        return result
    }
}
