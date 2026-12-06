// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2016 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See http://swift.org/LICENSE.txt for license information
// See http://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//


@_spi(Foundation) import Swift

public var NSNotFound: Int { Int.max }

extension NSRange : Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(location)
        hasher.combine(length)
    }
    
    public static func==(_ lhs: NSRange, _ rhs: NSRange) -> Bool {
        return lhs.location == rhs.location && lhs.length == rhs.length
    }
}

extension NSRange: CustomStringConvertible {
    public var description: String { "{\(location), \(length)}" }
}

extension NSRange: _ObjectiveCBridgeable {
    public typealias _ObjectiveCType = NSValue

    public func _bridgeToObjectiveC() -> NSValue {
        NSValue(range: self)
    }

    public static func _conditionallyBridgeFromObjectiveC(_ source: NSValue, result: inout NSRange?) -> Bool {
        guard let type = source.objCType, String(cString: type) == "{_NSRange=QQ}" else {
            result = nil
            return false
        }
        result = source.rangeValue
        return true
    }

    public static func _forceBridgeFromObjectiveC(_ source: NSValue, result: inout NSRange?) {
        precondition(_conditionallyBridgeFromObjectiveC(source, result: &result), "Expected NSValue with NSRange")
    }

    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSValue?) -> NSRange {
        guard let source else { return NSRange(location: 0, length: 0) }
        var result: NSRange?
        _forceBridgeFromObjectiveC(source, result: &result)
        return result!
    }
}

extension NSRange {
    public var lowerBound: Int { return location }
    
    public var upperBound: Int { return location + length }
    
    public func contains(_ index: Int) -> Bool { return (!(index < location) && (index - location) < length) }

    public func intersection(_ other: NSRange) -> NSRange? {
        let (end, overflow) = location.addingReportingOverflow(length)
        let (otherEnd, otherOverflow) = other.location.addingReportingOverflow(other.length)
        guard !overflow, !otherOverflow, length >= 0, other.length >= 0,
              location < otherEnd, other.location < end else { return nil }
        let start = max(location, other.location)
        return NSRange(location: start, length: min(end, otherEnd) - start)
    }
    
}

extension NSRange {
    public init<R: RangeExpression>(_ region: R)
        where R.Bound: FixedWidthInteger {
            let r = region.relative(to: 0..<R.Bound.max)
            self.init(location: numericCast(r.lowerBound), length: numericCast(r.count))
    }
    
    public init<R: RangeExpression, S: StringProtocol>(_ region: R, in target: S)
        where R.Bound == S.Index {
            let r = region.relative(to: target)
            self.init(target._toUTF16Offsets(r))
    }
    
    @available(swift, deprecated: 4, renamed: "Range.init(_:)")
    public func toRange() -> Range<Int>? {
        if location == NSNotFound { return nil }
        return location..<(location+length)
    }
}

extension Range where Bound: BinaryInteger {
    public init?(_ range: NSRange) {
        guard range.location != NSNotFound else { return nil }
        self.init(uncheckedBounds: (numericCast(range.lowerBound), numericCast(range.upperBound)))
    }
}

// This additional overload will mean Range.init(_:) defaults to Range<Int> when
// no additional type context is provided:
extension Range where Bound == Int {
    public init?(_ range: NSRange) {
        guard range.location != NSNotFound else { return nil }
        self.init(uncheckedBounds: (range.lowerBound, range.upperBound))
    }
}

extension Range where Bound == String.Index {
    public init?(_ range: NSRange, in string: __shared String) {
        let u = string.utf16
        let (upper, overflow) = range.location.addingReportingOverflow(range.length)
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0, !overflow,
            let start = u.index(u.startIndex, offsetBy: range.location, limitedBy: u.endIndex),
            let end = u.index(u.startIndex, offsetBy: upper, limitedBy: u.endIndex),
            let lowerBound = String.Index(start, within: string),
            let upperBound = String.Index(end, within: string)
            else { return nil }
        
        self = lowerBound..<upperBound
    }
}

