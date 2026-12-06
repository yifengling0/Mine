// SPDX-License-Identifier: MIT -- real Foundation number format styles.
//
// FloatingPointFormatStyle, IntegerFormatStyle and Decimal.FormatStyle are the
// public API Final Cut Pro and other Swift clients link against. All actual
// digit shaping, grouping, percent placement, currency affixes, NaN/Infinity
// spelling and rounding are performed by the ICU-backed MineNumberFormatter, so
// these styles never re-implement locale data.
//
// Semantics:
//   * each configuration method copies the style,
//   * FloatingPointFormatStyle.Percent scales by 100 (0.42 -> "42%") and
//     IntegerFormatStyle.Percent scales by 1 (42 -> "42%"),
//   * ParseableFormatStyle provides a strategy that parses back through ICU,
//   * compact notation reports an explicit failure because this libicucore has
//     no number-skeleton API; it never masquerades as plain decimal.

@_exported import Foundation
import _MineFoundationNumberFormatShims

// MARK: - Configuration

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public enum NumberFormatStyleConfiguration {
    public typealias RoundingRule = FloatingPointRoundingRule

    public struct Grouping: Codable, Hashable, CustomStringConvertible, Sendable {
        enum Option: Int, Codable, Hashable {
            case automatic
            case hidden
        }
        var option: Option = .automatic

        public static var automatic: Self { Self(option: .automatic) }
        public static var never: Self { Self(option: .hidden) }

        public var description: String {
            option == .automatic ? "automatic" : "never"
        }
    }

    public struct Precision: Codable, Hashable, Sendable {
        enum Option: Hashable {
            case significantDigits(min: Int, max: Int?)
            case integerAndFractionalLength(minInt: Int?, maxInt: Int?, minFraction: Int?, maxFraction: Int?)
        }
        var option: Option

        init(option: Option) { self.option = option }

        // ICU accepts at most 999 digits in either category.
        static let validPartLength = 0..<999
        static let validSignificantDigits = 1..<999

        private enum CodingKeys: CodingKey {
            case minSignificantDigits, maxSignificantDigits
            case minIntegerLength, maxIntegerLength, minFractionalLength, maxFractionalLength
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let minSignificant = try container.decodeIfPresent(Int.self, forKey: .minSignificantDigits) {
                let maxSignificant = try container.decodeIfPresent(Int.self, forKey: .maxSignificantDigits)
                option = .significantDigits(min: minSignificant, max: maxSignificant)
            } else {
                option = .integerAndFractionalLength(
                    minInt: try container.decodeIfPresent(Int.self, forKey: .minIntegerLength),
                    maxInt: try container.decodeIfPresent(Int.self, forKey: .maxIntegerLength),
                    minFraction: try container.decodeIfPresent(Int.self, forKey: .minFractionalLength),
                    maxFraction: try container.decodeIfPresent(Int.self, forKey: .maxFractionalLength))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch option {
            case let .significantDigits(min, max):
                try container.encode(min, forKey: .minSignificantDigits)
                try container.encodeIfPresent(max, forKey: .maxSignificantDigits)
            case let .integerAndFractionalLength(minInt, maxInt, minFraction, maxFraction):
                try container.encodeIfPresent(minInt, forKey: .minIntegerLength)
                try container.encodeIfPresent(maxInt, forKey: .maxIntegerLength)
                try container.encodeIfPresent(minFraction, forKey: .minFractionalLength)
                try container.encodeIfPresent(maxFraction, forKey: .maxFractionalLength)
            }
        }

        public static func significantDigits<R: RangeExpression>(_ limits: R) -> Self where R.Bound == Int {
            let (lower, upper) = limits.mineBounds(validSignificantDigits)
            return Precision(option: .significantDigits(min: lower ?? validSignificantDigits.lowerBound,
                                                        max: upper))
        }

        public static func significantDigits(_ digits: Int) -> Self {
            Precision(option: .significantDigits(min: digits, max: digits))
        }

        public static func integerAndFractionLength<R1: RangeExpression, R2: RangeExpression>(
            integerLimits: R1, fractionLimits: R2
        ) -> Self where R1.Bound == Int, R2.Bound == Int {
            let (minInt, maxInt) = integerLimits.mineBounds(validPartLength)
            let (minFrac, maxFrac) = fractionLimits.mineBounds(validPartLength)
            return Precision(option: .integerAndFractionalLength(
                minInt: minInt, maxInt: maxInt, minFraction: minFrac, maxFraction: maxFrac))
        }

        public static func integerAndFractionLength(integer: Int, fraction: Int) -> Self {
            Precision(option: .integerAndFractionalLength(
                minInt: integer, maxInt: integer, minFraction: fraction, maxFraction: fraction))
        }

        public static func integerLength<R: RangeExpression>(_ limits: R) -> Self where R.Bound == Int {
            let (minInt, maxInt) = limits.mineBounds(validPartLength)
            return Precision(option: .integerAndFractionalLength(
                minInt: minInt, maxInt: maxInt, minFraction: nil, maxFraction: nil))
        }

        public static func integerLength(_ length: Int) -> Self {
            Precision(option: .integerAndFractionalLength(
                minInt: length, maxInt: length, minFraction: nil, maxFraction: nil))
        }

        public static func fractionLength<R: RangeExpression>(_ limits: R) -> Self where R.Bound == Int {
            let (minFrac, maxFrac) = limits.mineBounds(validPartLength)
            return Precision(option: .integerAndFractionalLength(
                minInt: nil, maxInt: nil, minFraction: minFrac, maxFraction: maxFrac))
        }

        public static func fractionLength(_ length: Int) -> Self {
            Precision(option: .integerAndFractionalLength(
                minInt: nil, maxInt: nil, minFraction: length, maxFraction: length))
        }
    }

    public struct DecimalSeparatorDisplayStrategy: Codable, Hashable, CustomStringConvertible, Sendable {
        enum Option: Int, Codable, Hashable {
            case automatic
            case always
        }
        var option: Option = .automatic

        public static var automatic: Self { Self(option: .automatic) }
        public static var always: Self { Self(option: .always) }

        public var description: String { option == .always ? "always" : "automatic" }
    }

    public struct SignDisplayStrategy: Codable, Hashable, CustomStringConvertible, Sendable {
        enum Option: Int, Codable, Hashable {
            case always
            case hidden
        }
        var positive: Option = .hidden
        var negative: Option = .always
        var zero: Option = .hidden

        public static var automatic: Self {
            SignDisplayStrategy(positive: .hidden, negative: .always, zero: .hidden)
        }

        public static var never: Self {
            SignDisplayStrategy(positive: .hidden, negative: .hidden, zero: .hidden)
        }

        public static func always(includingZero: Bool = true) -> Self {
            SignDisplayStrategy(positive: .always, negative: .always,
                                zero: includingZero ? .always : .hidden)
        }

        public var description: String {
            switch positive {
            case .always:
                return zero == .always ? "always(includingZero: true)" : "always(includingZero: false)"
            case .hidden:
                return negative == .always ? "automatic" : "never"
            }
        }
    }

    public struct Notation: Codable, Hashable, CustomStringConvertible, Sendable {
        enum Option: Int, Codable, Hashable {
            case automatic
            case scientific
            case compactName
        }
        var option: Option = .automatic

        public static var automatic: Self { Self(option: .automatic) }
        public static var scientific: Self { Self(option: .scientific) }
        public static var compactName: Self { Self(option: .compactName) }

        public var description: String {
            switch option {
            case .automatic: return "automatic"
            case .scientific: return "scientific"
            case .compactName: return "compact name"
            }
        }
    }

    struct Collection: Codable, Hashable {
        var scale: Double?
        var precision: Precision?
        var group: Grouping?
        var signDisplayStrategy: SignDisplayStrategy?
        var decimalSeparatorStrategy: DecimalSeparatorDisplayStrategy?
        var rounding: RoundingRule?
        var roundingIncrement: Double?
        var notation: Notation?
    }
}

extension CurrencyFormatStyleConfiguration.SignDisplayStrategy.Option {
    /// The currency and number sign strategies describe the same three display
    /// positions; this maps the currency spelling onto the shared option type.
    var mineNumberOption: NumberFormatStyleConfiguration.SignDisplayStrategy.Option {
        self == .always ? .always : .hidden
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public enum CurrencyFormatStyleConfiguration {
    public typealias Grouping = NumberFormatStyleConfiguration.Grouping
    public typealias Precision = NumberFormatStyleConfiguration.Precision
    public typealias DecimalSeparatorDisplayStrategy = NumberFormatStyleConfiguration.DecimalSeparatorDisplayStrategy
    public typealias RoundingRule = NumberFormatStyleConfiguration.RoundingRule
    public typealias Notation = NumberFormatStyleConfiguration.Notation

    public struct SignDisplayStrategy: Codable, Hashable, Sendable {
        enum Option: Int, Codable, Hashable {
            case always
            case hidden
        }
        var positive: Option = .hidden
        var negative: Option = .always
        var zero: Option = .hidden
        var accounting = false

        public static var automatic: Self {
            SignDisplayStrategy(positive: .hidden, negative: .always, zero: .hidden)
        }

        public static var never: Self {
            SignDisplayStrategy(positive: .hidden, negative: .hidden, zero: .hidden)
        }

        public static func always(showZero: Bool = true) -> Self {
            SignDisplayStrategy(positive: .always, negative: .always, zero: showZero ? .always : .hidden)
        }

        public static var accounting: Self {
            SignDisplayStrategy(positive: .hidden, negative: .always, zero: .hidden, accounting: true)
        }

        public static func accountingAlways(showZero: Bool = false) -> Self {
            SignDisplayStrategy(positive: .always, negative: .always,
                                zero: showZero ? .always : .hidden, accounting: true)
        }
    }

    public struct Presentation: Codable, Hashable, Sendable {
        enum Option: Int, Codable, Hashable {
            case narrow
            case standard
            case isoCode
            case fullName
        }
        var option: Option = .standard

        public static var narrow: Self { Self(option: .narrow) }
        public static var standard: Self { Self(option: .standard) }
        public static var isoCode: Self { Self(option: .isoCode) }
        public static var fullName: Self { Self(option: .fullName) }
    }

    struct Collection: Codable, Hashable {
        var scale: Double?
        var precision: Precision?
        var group: Grouping?
        var signDisplayStrategy: SignDisplayStrategy?
        var decimalSeparatorStrategy: DecimalSeparatorDisplayStrategy?
        var rounding: RoundingRule?
        var roundingIncrement: Double?
        var presentation: Presentation = .standard
        var notation: Notation?
    }
}

extension RangeExpression where Bound == Int {
    /// Clamps this range expression to `limits`. A nil upper bound means the
    /// range is unbounded above (matching ICU's "use the default maximum").
    func mineBounds(_ limits: Range<Int>) -> (Int?, Int?) {
        switch self {
        case let closed as ClosedRange<Int>:
            let lower = max(closed.lowerBound, limits.lowerBound)
            let upper = closed.upperBound < limits.upperBound ? max(closed.upperBound, lower) : nil
            return (lower, upper)
        case let halfOpen as Range<Int>:
            let lower = max(halfOpen.lowerBound, limits.lowerBound)
            let upper = halfOpen.upperBound > limits.upperBound ? nil : max(halfOpen.upperBound, lower)
            return (lower, upper)
        case let partial as PartialRangeFrom<Int>:
            return (max(partial.lowerBound, limits.lowerBound), nil)
        case let partial as PartialRangeThrough<Int>:
            let upper = partial.upperBound < limits.upperBound ? max(partial.upperBound, limits.lowerBound) : nil
            return (limits.lowerBound, upper)
        case let partial as PartialRangeUpTo<Int>:
            guard partial.upperBound > limits.lowerBound else { return (nil, nil) }
            return (limits.lowerBound, partial.upperBound > limits.upperBound ? nil : partial.upperBound)
        default:
            return (nil, nil)
        }
    }
}

// MARK: - Codable support shared with the configuration payloads

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointRoundingRule: Codable {
    private enum CodingValue: Int, Codable {
        case toNearestOrAwayFromZero
        case toNearestOrEven
        case up
        case down
        case towardZero
        case awayFromZero
    }

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(CodingValue.self) {
        case .toNearestOrAwayFromZero: self = .toNearestOrAwayFromZero
        case .toNearestOrEven: self = .toNearestOrEven
        case .up: self = .up
        case .down: self = .down
        case .towardZero: self = .towardZero
        case .awayFromZero: self = .awayFromZero
        }
    }

    public func encode(to encoder: Encoder) throws {
        let value: CodingValue
        switch self {
        case .toNearestOrAwayFromZero: value = .toNearestOrAwayFromZero
        case .toNearestOrEven: value = .toNearestOrEven
        case .up: value = .up
        case .down: value = .down
        case .towardZero: value = .towardZero
        case .awayFromZero: value = .awayFromZero
        @unknown default: value = .toNearestOrEven
        }
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// Locale archives as its identifier, which is what the reference Foundation
// format styles persist. Decoding validates the identifier through NSLocale.
extension Locale: Codable {
    public init(from decoder: Decoder) throws {
        let identifier = try decoder.singleValueContainer().decode(String.self)
        self.init(identifier: identifier)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(identifier)
    }
}

// MARK: - ICU backend bridge

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
private func mineRoundingCode(_ rule: FloatingPointRoundingRule?) -> Int32 {
    switch rule {
    case .awayFromZero?: return Int32(MineNumberFormatRoundingAwayFromZero)
    case .toNearestOrAwayFromZero?: return Int32(MineNumberFormatRoundingToNearestOrAwayFromZero)
    case .up?: return Int32(MineNumberFormatRoundingUp)
    case .down?: return Int32(MineNumberFormatRoundingDown)
    case .towardZero?: return Int32(MineNumberFormatRoundingTowardZero)
    default: return Int32(MineNumberFormatRoundingToNearestOrEven)
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
func minePresentationCode(_ presentation: CurrencyFormatStyleConfiguration.Presentation) -> Int32 {
    switch presentation.option {
    case .narrow: return Int32(MineCurrencyPresentationNarrow)
    case .isoCode: return Int32(MineCurrencyPresentationISOCode)
    case .fullName: return Int32(MineCurrencyPresentationFullName)
    case .standard: return Int32(MineCurrencyPresentationStandard)
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension NumberFormatStyleConfiguration.Collection {
    /// Copies this configuration into the shared C spec. Unset fields keep the
    /// ICU defaults, which is exactly what an unconfigured style must do.
    func mineSpec(style: Int32, scale: Double?,
                  currencyPresentation: Int32 = 0,
                  currencyAccounting: Bool = false) -> MineNumberFormatSpec {
        var spec = MineNumberFormatSpec()
        spec.style = style
        spec.grouping = (group ?? .automatic) == .automatic ? 1 : 0
        if let strategy = signDisplayStrategy {
            spec.signPositive = strategy.positive == .always ? 1 : 0
            spec.signNegative = strategy.negative == .always ? 1 : 0
            spec.signZero = strategy.zero == .always ? 1 : 0
        } else {
            spec.signPositive = 0
            spec.signNegative = 1
            spec.signZero = 0
        }
        spec.decimalSeparatorAlways = decimalSeparatorStrategy?.option == .always ? 1 : 0
        spec.roundingRule = mineRoundingCode(rounding)
        switch notation?.option {
        case .scientific?: spec.notation = Int32(MineNumberFormatNotationScientific)
        case .compactName?: spec.notation = Int32(MineNumberFormatNotationCompactName)
        default: spec.notation = Int32(MineNumberFormatNotationAutomatic)
        }
        switch precision?.option {
        case let .significantDigits(min, max)?:
            spec.precisionKind = Int32(MineNumberFormatPrecisionSignificantDigits)
            spec.significantMin = Int32(min)
            spec.significantMax = max.map(Int32.init) ?? -1
            spec.minInteger = -1; spec.maxInteger = -1
            spec.minFraction = -1; spec.maxFraction = -1
        case let .integerAndFractionalLength(minInt, maxInt, minFraction, maxFraction)?:
            spec.precisionKind = Int32(MineNumberFormatPrecisionIntegerAndFraction)
            spec.significantMin = -1; spec.significantMax = -1
            spec.minInteger = minInt.map(Int32.init) ?? -1
            spec.maxInteger = maxInt.map(Int32.init) ?? -1
            spec.minFraction = minFraction.map(Int32.init) ?? -1
            spec.maxFraction = maxFraction.map(Int32.init) ?? -1
        case nil:
            spec.precisionKind = Int32(MineNumberFormatPrecisionNone)
            spec.significantMin = -1; spec.significantMax = -1
            spec.minInteger = -1; spec.maxInteger = -1
            spec.minFraction = -1; spec.maxFraction = -1
        }
        let effectiveScale = scale ?? self.scale
        spec.hasScale = effectiveScale == nil ? 0 : 1
        spec.scale = effectiveScale ?? 1
        spec.hasIncrement = roundingIncrement == nil ? 0 : 1
        spec.increment = roundingIncrement ?? 0
        spec.currencyPresentation = currencyPresentation
        spec.currencyAccounting = currencyAccounting ? 1 : 0
        return spec
    }
}

/// Builds the ICU formatter for `spec`, or nil when ICU cannot express it.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
func mineMakeFormatter(_ spec: MineNumberFormatSpec, locale: Locale,
                       currencyCode: String?) -> MineNumberFormatter? {
    var spec = spec
    return locale.identifier.withCString { localeBytes -> MineNumberFormatter? in
        if let currencyCode {
            return currencyCode.withCString { codeBytes -> MineNumberFormatter? in
                spec.localeIdentifier = localeBytes
                spec.currencyCode = codeBytes
                return MineNumberFormatter(spec: &spec)
            }
        }
        spec.localeIdentifier = localeBytes
        spec.currencyCode = nil
        return MineNumberFormatter(spec: &spec)
    }
}

// MARK: - FloatingPointFormatStyle

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct FloatingPointFormatStyle<Value: BinaryFloatingPoint>: Codable, Hashable, Sendable {
    public var locale: Locale
    var collection = NumberFormatStyleConfiguration.Collection()

    public init(locale: Locale = .autoupdatingCurrent) {
        self.locale = locale
    }

    public var attributed: Attributed { Attributed(style: self) }
    public typealias Configuration = NumberFormatStyleConfiguration

    public func grouping(_ group: Configuration.Grouping) -> Self {
        var new = self; new.collection.group = group; return new
    }
    public func precision(_ p: Configuration.Precision) -> Self {
        var new = self; new.collection.precision = p; return new
    }
    public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
        var new = self; new.collection.signDisplayStrategy = strategy; return new
    }
    public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
        var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
    }
    public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                        increment: Double? = nil) -> Self {
        var new = self
        new.collection.rounding = rule
        if let increment { new.collection.roundingIncrement = increment }
        return new
    }
    public func scale(_ multiplicand: Double) -> Self {
        var new = self; new.collection.scale = multiplicand; return new
    }
    public func notation(_ notation: Configuration.Notation) -> Self {
        var new = self; new.collection.notation = notation; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle {
    public struct Percent: Codable, Hashable, Sendable {
        public var locale: Locale
        // 0.42 formats as "42%".
        var collection = NumberFormatStyleConfiguration.Collection(scale: 100)

        public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }

        public var attributed: FloatingPointFormatStyle<Value>.Attributed {
            FloatingPointFormatStyle<Value>.Attributed(style: self)
        }
        public typealias Configuration = NumberFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self; new.collection.signDisplayStrategy = strategy; return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Double? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = increment }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func notation(_ notation: Configuration.Notation) -> Self {
            var new = self; new.collection.notation = notation; return new
        }
    }

    public struct Currency: Codable, Hashable, Sendable {
        public var locale: Locale
        public let currencyCode: String
        var collection = NumberFormatStyleConfiguration.Collection()
        var presentation = CurrencyFormatStyleConfiguration.Presentation.standard
        var signStrategy: CurrencyFormatStyleConfiguration.SignDisplayStrategy?

        public init(code: String, locale: Locale = .autoupdatingCurrent) {
            self.locale = locale
            self.currencyCode = code
        }

        public var attributed: FloatingPointFormatStyle<Value>.Attributed {
            FloatingPointFormatStyle<Value>.Attributed(style: self)
        }
        public typealias Configuration = CurrencyFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self
            new.signStrategy = strategy
            new.collection.signDisplayStrategy = NumberFormatStyleConfiguration.SignDisplayStrategy(
                positive: strategy.positive.mineNumberOption,
                negative: strategy.negative.mineNumberOption,
                zero: strategy.zero.mineNumberOption)
            return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Double? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = increment }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func presentation(_ p: Configuration.Presentation) -> Self {
            var new = self; new.presentation = p; return new
        }
        public func notation(_ notation: NumberFormatStyleConfiguration.Notation) -> Self {
            var new = self; new.collection.notation = notation; return new
        }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStyleNumber),
                                       scale: collection.scale)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.stringFromDouble(Double(value)) {
            return result
        }
        return String(Double(value))
    }

    public func locale(_ locale: Locale) -> FloatingPointFormatStyle {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Percent: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                                       scale: collection.scale ?? 100)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.stringFromDouble(Double(value)) {
            return result
        }
        return String(Double(value))
    }

    public func locale(_ locale: Locale) -> FloatingPointFormatStyle.Percent {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Currency: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(
            style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
            currencyPresentation: minePresentationCode(presentation),
            currencyAccounting: signStrategy?.accounting ?? false)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: currencyCode),
           let result = formatter.stringFromDouble(Double(value)) {
            return result
        }
        return String(Double(value))
    }

    public func locale(_ locale: Locale) -> FloatingPointFormatStyle.Currency {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle {
    public struct Attributed: Codable, Hashable, FormatStyle, Sendable {
        enum Storage: Codable, Hashable {
            case number(FloatingPointFormatStyle<Value>)
            case percent(FloatingPointFormatStyle<Value>.Percent)
            case currency(FloatingPointFormatStyle<Value>.Currency)
        }
        var storage: Storage

        public init(style: FloatingPointFormatStyle<Value>) { storage = .number(style) }
        public init(style: FloatingPointFormatStyle<Value>.Percent) { storage = .percent(style) }
        public init(style: FloatingPointFormatStyle<Value>.Currency) { storage = .currency(style) }

        public func format(_ value: Value) -> AttributedString {
            let text: String
            switch storage {
            case let .number(style): text = style.format(value)
            case let .percent(style): text = style.format(value)
            case let .currency(style): text = style.format(value)
            }
            return AttributedString(text)
        }

        public func locale(_ locale: Locale) -> FloatingPointFormatStyle<Value>.Attributed {
            switch storage {
            case let .number(style): return .init(style: style.locale(locale))
            case let .percent(style): return .init(style: style.locale(locale))
            case let .currency(style): return .init(style: style.locale(locale))
            }
        }

        public typealias FormatInput = Value
        public typealias FormatOutput = AttributedString
    }
}

// MARK: - IntegerFormatStyle

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct IntegerFormatStyle<Value: BinaryInteger>: Codable, Hashable, Sendable {
    public var locale: Locale
    var collection = NumberFormatStyleConfiguration.Collection()

    public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }

    public var attributed: Attributed { Attributed(style: self) }
    public typealias Configuration = NumberFormatStyleConfiguration

    public func grouping(_ group: Configuration.Grouping) -> Self {
        var new = self; new.collection.group = group; return new
    }
    public func precision(_ p: Configuration.Precision) -> Self {
        var new = self; new.collection.precision = p; return new
    }
    public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
        var new = self; new.collection.signDisplayStrategy = strategy; return new
    }
    public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
        var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
    }
    public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                        increment: Int? = nil) -> Self {
        var new = self
        new.collection.rounding = rule
        if let increment { new.collection.roundingIncrement = Double(increment) }
        return new
    }
    public func scale(_ multiplicand: Double) -> Self {
        var new = self; new.collection.scale = multiplicand; return new
    }
    public func notation(_ notation: Configuration.Notation) -> Self {
        var new = self; new.collection.notation = notation; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle {
    public struct Percent: Codable, Hashable, Sendable {
        public var locale: Locale
        // 42 formats as "42%"; the integer percent style does not scale.
        var collection = NumberFormatStyleConfiguration.Collection(scale: 1)

        public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }

        public var attributed: IntegerFormatStyle<Value>.Attributed {
            IntegerFormatStyle<Value>.Attributed(style: self)
        }
        public typealias Configuration = NumberFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self; new.collection.signDisplayStrategy = strategy; return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Int? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = Double(increment) }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func notation(_ notation: Configuration.Notation) -> Self {
            var new = self; new.collection.notation = notation; return new
        }
    }

    public struct Currency: Codable, Hashable, Sendable {
        public var locale: Locale
        public let currencyCode: String
        var collection = NumberFormatStyleConfiguration.Collection()
        var presentation = CurrencyFormatStyleConfiguration.Presentation.standard
        var signStrategy: CurrencyFormatStyleConfiguration.SignDisplayStrategy?

        public init(code: String, locale: Locale = .autoupdatingCurrent) {
            self.locale = locale
            self.currencyCode = code
        }

        public var attributed: IntegerFormatStyle<Value>.Attributed {
            IntegerFormatStyle<Value>.Attributed(style: self)
        }
        public typealias Configuration = CurrencyFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self
            new.signStrategy = strategy
            new.collection.signDisplayStrategy = NumberFormatStyleConfiguration.SignDisplayStrategy(
                positive: strategy.positive.mineNumberOption,
                negative: strategy.negative.mineNumberOption,
                zero: strategy.zero.mineNumberOption)
            return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Int? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = Double(increment) }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func presentation(_ p: Configuration.Presentation) -> Self {
            var new = self; new.presentation = p; return new
        }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStyleNumber),
                                       scale: collection.scale)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.stringFromInteger(Int64(clamping: value)) {
            return result
        }
        return String(describing: value)
    }

    public func locale(_ locale: Locale) -> IntegerFormatStyle {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Percent: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                                       scale: collection.scale ?? 1)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.stringFromInteger(Int64(clamping: value)) {
            return result
        }
        return String(describing: value)
    }

    public func locale(_ locale: Locale) -> IntegerFormatStyle.Percent {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Currency: FormatStyle {
    public func format(_ value: Value) -> String {
        let spec = collection.mineSpec(
            style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
            currencyPresentation: minePresentationCode(presentation),
            currencyAccounting: signStrategy?.accounting ?? false)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: currencyCode),
           let result = formatter.stringFromInteger(Int64(clamping: value)) {
            return result
        }
        return String(describing: value)
    }

    public func locale(_ locale: Locale) -> IntegerFormatStyle.Currency {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle {
    public struct Attributed: Codable, Hashable, FormatStyle, Sendable {
        enum Storage: Codable, Hashable {
            case number(IntegerFormatStyle<Value>)
            case percent(IntegerFormatStyle<Value>.Percent)
            case currency(IntegerFormatStyle<Value>.Currency)
        }
        var storage: Storage

        public init(style: IntegerFormatStyle<Value>) { storage = .number(style) }
        public init(style: IntegerFormatStyle<Value>.Percent) { storage = .percent(style) }
        public init(style: IntegerFormatStyle<Value>.Currency) { storage = .currency(style) }

        public func format(_ value: Value) -> AttributedString {
            let text: String
            switch storage {
            case let .number(style): text = style.format(value)
            case let .percent(style): text = style.format(value)
            case let .currency(style): text = style.format(value)
            }
            return AttributedString(text)
        }

        public func locale(_ locale: Locale) -> IntegerFormatStyle<Value>.Attributed {
            switch storage {
            case let .number(style): return .init(style: style.locale(locale))
            case let .percent(style): return .init(style: style.locale(locale))
            case let .currency(style): return .init(style: style.locale(locale))
            }
        }

        public typealias FormatInput = Value
        public typealias FormatOutput = AttributedString
    }
}

// MARK: - Decimal.FormatStyle

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal {
    public struct FormatStyle: Codable, Hashable, Sendable {
        public var locale: Locale
        var collection = NumberFormatStyleConfiguration.Collection()

        public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }

        public var attributed: Attributed { Attributed(style: Decimal.FormatStyle(locale: locale)) }
        public typealias Configuration = NumberFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self; new.collection.signDisplayStrategy = strategy; return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Int? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = Double(increment) }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func notation(_ notation: Configuration.Notation) -> Self {
            var new = self; new.collection.notation = notation; return new
        }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle {
    public struct Percent: Codable, Hashable, Sendable {
        public var locale: Locale
        var collection = NumberFormatStyleConfiguration.Collection(scale: 100)

        public init(locale: Locale = .autoupdatingCurrent) { self.locale = locale }

        public var attributed: Decimal.FormatStyle.Attributed {
            Decimal.FormatStyle.Attributed(style: Decimal.FormatStyle.Percent(locale: locale))
        }
        public typealias Configuration = NumberFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self; new.collection.signDisplayStrategy = strategy; return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Int? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = Double(increment) }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func notation(_ notation: Configuration.Notation) -> Self {
            var new = self; new.collection.notation = notation; return new
        }
    }

    public struct Currency: Codable, Hashable, Sendable {
        public var locale: Locale
        public let currencyCode: String
        var collection = NumberFormatStyleConfiguration.Collection()
        var presentation = CurrencyFormatStyleConfiguration.Presentation.standard
        var signStrategy: CurrencyFormatStyleConfiguration.SignDisplayStrategy?

        public init(code: String, locale: Locale = .autoupdatingCurrent) {
            self.locale = locale
            self.currencyCode = code
        }

        public var attributed: Decimal.FormatStyle.Attributed {
            Decimal.FormatStyle.Attributed(style: Decimal.FormatStyle.Currency(code: currencyCode,
                                                                              locale: locale))
        }
        public typealias Configuration = CurrencyFormatStyleConfiguration

        public func grouping(_ group: Configuration.Grouping) -> Self {
            var new = self; new.collection.group = group; return new
        }
        public func precision(_ p: Configuration.Precision) -> Self {
            var new = self; new.collection.precision = p; return new
        }
        public func sign(strategy: Configuration.SignDisplayStrategy) -> Self {
            var new = self
            new.signStrategy = strategy
            new.collection.signDisplayStrategy = NumberFormatStyleConfiguration.SignDisplayStrategy(
                positive: strategy.positive.mineNumberOption,
                negative: strategy.negative.mineNumberOption,
                zero: strategy.zero.mineNumberOption)
            return new
        }
        public func decimalSeparator(strategy: Configuration.DecimalSeparatorDisplayStrategy) -> Self {
            var new = self; new.collection.decimalSeparatorStrategy = strategy; return new
        }
        public func rounded(rule: Configuration.RoundingRule = .toNearestOrEven,
                            increment: Int? = nil) -> Self {
            var new = self
            new.collection.rounding = rule
            if let increment { new.collection.roundingIncrement = Double(increment) }
            return new
        }
        public func scale(_ multiplicand: Double) -> Self {
            var new = self; new.collection.scale = multiplicand; return new
        }
        public func presentation(_ p: Configuration.Presentation) -> Self {
            var new = self; new.presentation = p; return new
        }
    }

    public struct Attributed: Codable, Hashable, FormatStyle, Sendable {
        enum Storage: Codable, Hashable {
            case number(Decimal.FormatStyle)
            case percent(Decimal.FormatStyle.Percent)
            case currency(Decimal.FormatStyle.Currency)
        }
        var storage: Storage

        public init(style: Decimal.FormatStyle) { storage = .number(style) }
        public init(style: Decimal.FormatStyle.Percent) { storage = .percent(style) }
        public init(style: Decimal.FormatStyle.Currency) { storage = .currency(style) }

        public func format(_ value: Decimal) -> AttributedString {
            let text: String
            switch storage {
            case let .number(style): text = style.format(value)
            case let .percent(style): text = style.format(value)
            case let .currency(style): text = style.format(value)
            }
            return AttributedString(text)
        }

        public func locale(_ locale: Locale) -> Decimal.FormatStyle.Attributed {
            switch storage {
            case let .number(style): return .init(style: style.locale(locale))
            case let .percent(style): return .init(style: style.locale(locale))
            case let .currency(style): return .init(style: style.locale(locale))
            }
        }

        public typealias FormatInput = Decimal
        public typealias FormatOutput = AttributedString
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle: FormatStyle {
    public func format(_ value: Decimal) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStyleNumber),
                                       scale: collection.scale)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.string(fromDecimalString: value.description) {
            return result
        }
        return value.description
    }

    public func locale(_ locale: Locale) -> Decimal.FormatStyle {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle.Percent: FormatStyle {
    public func format(_ value: Decimal) -> String {
        let spec = collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                                       scale: collection.scale ?? 100)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: nil),
           let result = formatter.string(fromDecimalString: value.description) {
            return result
        }
        return value.description
    }

    public func locale(_ locale: Locale) -> Decimal.FormatStyle.Percent {
        var new = self; new.locale = locale; return new
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle.Currency: FormatStyle {
    public func format(_ value: Decimal) -> String {
        let spec = collection.mineSpec(
            style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
            currencyPresentation: minePresentationCode(presentation),
            currencyAccounting: signStrategy?.accounting ?? false)
        if let formatter = mineMakeFormatter(spec, locale: locale, currencyCode: currencyCode),
           let result = formatter.string(fromDecimalString: value.description) {
            return result
        }
        return value.description
    }

    public func locale(_ locale: Locale) -> Decimal.FormatStyle.Currency {
        var new = self; new.locale = locale; return new
    }
}

// MARK: - Parse strategies

/// Describes a format style whose parsing must run through the same ICU
/// configuration it formats with. Conformances below pull that configuration
/// back out of the stored style, so the Codable payload of a strategy only has
/// to hold `formatStyle` and `lenient` (matching the reference archives).
protocol MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec { get }
    var mineLocale: Locale { get }
    var mineCurrencyCode: String? { get }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct FloatingPointParseStrategy<Format>: Codable, Hashable
where Format: FormatStyle, Format.FormatInput: BinaryFloatingPoint {
    public var formatStyle: Format
    public var lenient: Bool

    public init(format: Format, lenient: Bool = true) {
        self.formatStyle = format
        self.lenient = lenient
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointParseStrategy: Sendable where Format: Sendable {}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointParseStrategy: ParseStrategy {
    public func parse(_ value: String) throws -> Format.FormatInput {
        guard let style = formatStyle as? MineNumberFormatParsing else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). The format style has no numeric configuration"
            ])
        }
        guard let formatter = mineMakeFormatter(style.mineSpec, locale: style.mineLocale,
                                                currencyCode: style.mineCurrencyCode),
              let parsed = formatter.decimalStringFromString(value, lenient: lenient),
              let number = Double(parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). String should adhere to the specified format"
            ])
        }
        return Format.FormatInput(number)
    }

    public typealias ParseInput = String
    public typealias ParseOutput = Format.FormatInput
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct IntegerParseStrategy<Format>: Codable, Hashable
where Format: FormatStyle, Format.FormatInput: BinaryInteger {
    public var formatStyle: Format
    public var lenient: Bool

    public init(format: Format, lenient: Bool = true) {
        self.formatStyle = format
        self.lenient = lenient
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerParseStrategy: Sendable where Format: Sendable {}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerParseStrategy: ParseStrategy {
    public func parse(_ value: String) throws -> Format.FormatInput {
        guard let style = formatStyle as? MineNumberFormatParsing else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). The format style has no numeric configuration"
            ])
        }
        guard let formatter = mineMakeFormatter(style.mineSpec, locale: style.mineLocale,
                                                currencyCode: style.mineCurrencyCode),
              let parsed = formatter.decimalStringFromString(value, lenient: lenient),
              let number = Int64(parsed).flatMap({ Format.FormatInput(exactly: $0) }) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). String should adhere to the specified format"
            ])
        }
        return number
    }

    public typealias ParseInput = String
    public typealias ParseOutput = Format.FormatInput
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct DecimalParseStrategy<Format>: Codable, Hashable
where Format: FormatStyle, Format.FormatInput == Decimal {
    public var formatStyle: Format
    public var lenient: Bool

    public init(format: Format, lenient: Bool = true) {
        self.formatStyle = format
        self.lenient = lenient
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension DecimalParseStrategy: Sendable where Format: Sendable {}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension DecimalParseStrategy: ParseStrategy {
    public func parse(_ value: String) throws -> Decimal {
        guard let style = formatStyle as? MineNumberFormatParsing else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). The format style has no numeric configuration"
            ])
        }
        guard let formatter = mineMakeFormatter(style.mineSpec, locale: style.mineLocale,
                                                currencyCode: style.mineCurrencyCode),
              let parsed = formatter.decimalStringFromString(value, lenient: lenient),
              let number = Decimal(string: parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey:
                    "Cannot parse \(value). String should adhere to the specified format"
            ])
        }
        return number
    }

    public typealias ParseInput = String
    public typealias ParseOutput = Decimal
}

// MARK: - Parsing configuration of each style

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleNumber), scale: collection.scale)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Percent: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                            scale: collection.scale ?? 100)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Currency: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
                            currencyPresentation: minePresentationCode(presentation),
                            currencyAccounting: signStrategy?.accounting ?? false)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { currencyCode }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleNumber), scale: collection.scale)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Percent: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                            scale: collection.scale ?? 1)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Currency: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
                            currencyPresentation: minePresentationCode(presentation),
                            currencyAccounting: signStrategy?.accounting ?? false)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { currencyCode }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleNumber), scale: collection.scale)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle.Percent: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStylePercent),
                            scale: collection.scale ?? 100)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { nil }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle.Currency: MineNumberFormatParsing {
    var mineSpec: MineNumberFormatSpec {
        collection.mineSpec(style: Int32(MineNumberFormatStyleCurrency), scale: collection.scale,
                            currencyPresentation: minePresentationCode(presentation),
                            currencyAccounting: signStrategy?.accounting ?? false)
    }
    var mineLocale: Locale { locale }
    var mineCurrencyCode: String? { currencyCode }
}

// MARK: - ParseableFormatStyle membership

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle: ParseableFormatStyle {
    public var parseStrategy: FloatingPointParseStrategy<Self> {
        FloatingPointParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = FloatingPointParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Percent: ParseableFormatStyle {
    public var parseStrategy: FloatingPointParseStrategy<Self> {
        FloatingPointParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = FloatingPointParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FloatingPointFormatStyle.Currency: ParseableFormatStyle {
    public var parseStrategy: FloatingPointParseStrategy<Self> {
        FloatingPointParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = FloatingPointParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle: ParseableFormatStyle {
    public var parseStrategy: IntegerParseStrategy<Self> {
        IntegerParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = IntegerParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Percent: ParseableFormatStyle {
    public var parseStrategy: IntegerParseStrategy<Self> {
        IntegerParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = IntegerParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension IntegerFormatStyle.Currency: ParseableFormatStyle {
    public var parseStrategy: IntegerParseStrategy<Self> {
        IntegerParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = IntegerParseStrategy<Self>
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal.FormatStyle: ParseableFormatStyle {
    public var parseStrategy: DecimalParseStrategy<Self> {
        DecimalParseStrategy(format: self, lenient: true)
    }
    public typealias Strategy = DecimalParseStrategy<Self>
}

// MARK: - Static style accessors

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == FloatingPointFormatStyle<Double> {
    @_alwaysEmitIntoClient public static var number: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == FloatingPointFormatStyle<Float> {
    @_alwaysEmitIntoClient public static var number: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == FloatingPointFormatStyle<Double>.Percent {
    @_alwaysEmitIntoClient public static var percent: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == FloatingPointFormatStyle<Float>.Percent {
    @_alwaysEmitIntoClient public static var percent: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle {
    @_alwaysEmitIntoClient public static func currency<Value>(code: String) -> Self
    where Self == FloatingPointFormatStyle<Value>.Currency, Value: BinaryFloatingPoint {
        Self(code: code)
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == IntegerFormatStyle<Int> {
    @_alwaysEmitIntoClient public static var number: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == IntegerFormatStyle<Int64> {
    @_alwaysEmitIntoClient public static var number: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == IntegerFormatStyle<Int>.Percent {
    @_alwaysEmitIntoClient public static var percent: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == IntegerFormatStyle<Int64>.Percent {
    @_alwaysEmitIntoClient public static var percent: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle {
    @_alwaysEmitIntoClient public static func currency<Value>(code: String) -> Self
    where Self == IntegerFormatStyle<Value>.Currency, Value: BinaryInteger {
        Self(code: code)
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == Decimal.FormatStyle {
    @_alwaysEmitIntoClient public static var number: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == Decimal.FormatStyle.Percent {
    @_alwaysEmitIntoClient public static var percent: Self { Self() }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle {
    @_alwaysEmitIntoClient public static func currency(code: String) -> Self
    where Self == Decimal.FormatStyle.Currency {
        Self(code: code)
    }
}

// MARK: - formatted() overloads

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension BinaryFloatingPoint {
    public func formatted<S>(_ format: S) -> S.FormatOutput
    where Self == S.FormatInput, S: FormatStyle {
        format.format(self)
    }

    public func formatted<S>(_ format: S) -> S.FormatOutput
    where S: FormatStyle, S.FormatInput: BinaryFloatingPoint {
        format.format(S.FormatInput(self))
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension BinaryInteger {
    public func formatted<S>(_ format: S) -> S.FormatOutput
    where Self == S.FormatInput, S: FormatStyle {
        format.format(self)
    }

    public func formatted<S>(_ format: S) -> S.FormatOutput
    where S: FormatStyle, S.FormatInput: BinaryInteger {
        format.format(S.FormatInput(self))
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal {
    public func formatted<S>(_ format: S) -> S.FormatOutput
    where S: Foundation.FormatStyle, S.FormatInput == Decimal {
        format.format(self)
    }
}

// MARK: - Parsing initializers

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension BinaryFloatingPoint {
    public init<S: ParseStrategy>(_ value: S.ParseInput, strategy: S) throws
    where S.ParseOutput: BinaryFloatingPoint {
        self = Self(try strategy.parse(value))
    }

    public init<S: ParseStrategy>(_ value: S.ParseInput, strategy: S) throws
    where S.ParseOutput == Self {
        self = try strategy.parse(value)
    }

    public init(_ value: String, format: FloatingPointFormatStyle<Self>, lenient: Bool = true) throws {
        self = Self(try FloatingPointParseStrategy(format: format, lenient: lenient).parse(value))
    }

    public init(_ value: String, format: FloatingPointFormatStyle<Self>.Percent, lenient: Bool = true) throws {
        self = Self(try FloatingPointParseStrategy(format: format, lenient: lenient).parse(value))
    }

    public init(_ value: String, format: FloatingPointFormatStyle<Self>.Currency, lenient: Bool = true) throws {
        self = Self(try FloatingPointParseStrategy(format: format, lenient: lenient).parse(value))
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension BinaryInteger {
    public init<S: ParseStrategy>(_ value: S.ParseInput, strategy: S) throws
    where S.ParseOutput: BinaryInteger {
        let parsed = try strategy.parse(value)
        guard let converted = Self(exactly: parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey: "Parsed value \(parsed) does not fit \(Self.self)"
            ])
        }
        self = converted
    }

    public init(_ value: String, format: IntegerFormatStyle<Self>, lenient: Bool = true) throws {
        let parsed = try IntegerParseStrategy(format: format, lenient: lenient).parse(value)
        guard let converted = Self(exactly: parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey: "Parsed value \(parsed) does not fit \(Self.self)"
            ])
        }
        self = converted
    }

    public init(_ value: String, format: IntegerFormatStyle<Self>.Percent, lenient: Bool = true) throws {
        let parsed = try IntegerParseStrategy(format: format, lenient: lenient).parse(value)
        guard let converted = Self(exactly: parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey: "Parsed value \(parsed) does not fit \(Self.self)"
            ])
        }
        self = converted
    }

    public init(_ value: String, format: IntegerFormatStyle<Self>.Currency, lenient: Bool = true) throws {
        let parsed = try IntegerParseStrategy(format: format, lenient: lenient).parse(value)
        guard let converted = Self(exactly: parsed) else {
            throw CocoaError(.formatting, userInfo: [
                NSDebugDescriptionErrorKey: "Parsed value \(parsed) does not fit \(Self.self)"
            ])
        }
        self = converted
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Decimal {
    public init(_ value: String, format: Decimal.FormatStyle, lenient: Bool = true) throws {
        self = try DecimalParseStrategy(format: format, lenient: lenient).parse(value)
    }

    public init(_ value: String, format: Decimal.FormatStyle.Percent, lenient: Bool = true) throws {
        self = try DecimalParseStrategy(format: format, lenient: lenient).parse(value)
    }

    public init(_ value: String, format: Decimal.FormatStyle.Currency, lenient: Bool = true) throws {
        self = try DecimalParseStrategy(format: format, lenient: lenient).parse(value)
    }
}
