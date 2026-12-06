// SPDX-License-Identifier: MIT -- value semantics over the shared coalesced NSIndexSet ranges.
@_exported import Foundation

public struct IndexSet: ReferenceConvertible, Hashable, BidirectionalCollection, SetAlgebra, Codable,
                        CustomReflectable, @unchecked Sendable {
    public typealias ReferenceType = NSIndexSet
    public typealias Element = Int
    public typealias _ObjectiveCType = NSIndexSet

    private var storage: NSIndexSet

    public struct Index: Comparable, CustomStringConvertible, Sendable {
        fileprivate let value: Int
        public static func < (lhs: Index, rhs: Index) -> Bool { lhs.value < rhs.value }
        public var description: String { value == NSNotFound ? "endIndex" : String(value) }
    }

    public struct RangeView: BidirectionalCollection, Equatable, Sendable {
        private let ranges: [Range<Int>]
        public let startIndex: Int
        public let endIndex: Int

        fileprivate init(ranges: [Range<Int>], startIndex: Int) {
            self.ranges = ranges
            self.startIndex = startIndex
            self.endIndex = startIndex + ranges.count
        }

        public subscript(index: Int) -> Range<Int> { ranges[index - startIndex] }
        public func index(after index: Int) -> Int { index + 1 }
        public func index(before index: Int) -> Int { index - 1 }
        public func makeIterator() -> IndexingIterator<RangeView> { IndexingIterator(_elements: self) }
        public static func == (lhs: RangeView, rhs: RangeView) -> Bool { lhs.ranges == rhs.ranges }
    }

    public init() { storage = NSIndexSet() }

    public init(integer: Int) {
        precondition(Self.domain.contains(integer))
        storage = NSIndexSet(index: integer)
    }

    public init(integersIn range: Range<Int>) {
        precondition(range.lowerBound >= 0)
        storage = NSIndexSet(indexesIn: NSRange(location: range.lowerBound, length: range.count))
    }

    public init<R: RangeExpression>(integersIn range: R) where R.Bound == Int {
        self.init(integersIn: range.relative(to: Self.domain))
    }

    public init(arrayLiteral elements: Int...) {
        let value: NSMutableIndexSet = NSMutableIndexSet()
        for element in elements {
            precondition(Self.domain.contains(element))
            value.add(element)
        }
        storage = value.copy() as! NSIndexSet
    }

    private init(_ storage: NSIndexSet) { self.storage = storage.copy() as! NSIndexSet }
    private static var domain: Range<Int> { 0..<NSNotFound }

    public var count: Int { storage.count }
    public var isEmpty: Bool { count == 0 }
    public var first: Int? { Self.member(storage.firstIndex) }
    public var last: Int? { Self.member(storage.lastIndex) }
    public var startIndex: Index { Index(value: storage.firstIndex) }
    public var endIndex: Index { Index(value: NSNotFound) }

    public subscript(index: Index) -> Int {
        precondition(index != endIndex)
        return index.value
    }

    public func index(after index: Index) -> Index {
        precondition(index != endIndex)
        return Index(value: storage.indexGreaterThanIndex(index.value))
    }

    public func index(before index: Index) -> Index {
        precondition(index != startIndex)
        return Index(value: storage.indexLessThanIndex(index.value))
    }

    public func makeIterator() -> IndexingIterator<IndexSet> { IndexingIterator(_elements: self) }

    private static func member(_ value: Int) -> Int? { value == NSNotFound ? nil : value }

    public func integerGreaterThan(_ integer: Int) -> Int? {
        integer < 0 ? first : Self.member(storage.indexGreaterThanIndex(integer))
    }

    public func integerGreaterThanOrEqualTo(_ integer: Int) -> Int? {
        Self.member(storage.indexGreaterThanOrEqualToIndex(Swift.max(0, integer)))
    }

    public func integerLessThan(_ integer: Int) -> Int? {
        integer <= 0 ? nil : Self.member(storage.indexLessThanIndex(integer))
    }

    public func integerLessThanOrEqualTo(_ integer: Int) -> Int? {
        integer < 0 ? nil : Self.member(storage.indexLessThanOrEqualToIndex(integer))
    }

    public var rangeView: RangeView { rangeView(of: Self.domain) }

    public func rangeView(of range: Range<Int>) -> RangeView {
        var ranges: [Range<Int>] = []
        var offset = 0
        if !range.isEmpty {
            storage.enumerateRanges { span, stop in
                let end = span.location + span.length
                if end <= range.lowerBound {
                    offset += 1
                } else if span.location >= range.upperBound {
                    stop?.pointee = true
                } else {
                    ranges.append(Swift.max(span.location, range.lowerBound)..<Swift.min(end, range.upperBound))
                }
            }
        }
        return RangeView(ranges: ranges, startIndex: ranges.isEmpty ? 0 : offset)
    }

    public func rangeView<R: RangeExpression>(of range: R) -> RangeView where R.Bound == Int {
        rangeView(of: range.relative(to: Self.domain))
    }

    public func indexRange(in range: Range<Int>) -> Range<Index> {
        guard !range.isEmpty, let lower = integerGreaterThanOrEqualTo(range.lowerBound),
              lower < range.upperBound else { return startIndex..<startIndex }
        let upper = integerGreaterThanOrEqualTo(range.upperBound) ?? NSNotFound
        return Index(value: lower)..<Index(value: upper)
    }

    public func indexRange<R: RangeExpression>(in range: R) -> Range<Index> where R.Bound == Int {
        indexRange(in: range.relative(to: Self.domain))
    }

    public func count(in range: Range<Int>) -> Int {
        guard range.upperBound > 0, !range.isEmpty else { return 0 }
        let start = Swift.max(0, range.lowerBound)
        return storage.countOfIndexes(in: NSRange(location: start, length: range.upperBound - start))
    }

    public func count<R: RangeExpression>(in range: R) -> Int where R.Bound == Int {
        count(in: range.relative(to: Self.domain))
    }

    public func contains(_ value: Int) -> Bool { value >= 0 && storage.contains(value) }
    public func contains(integersIn other: IndexSet) -> Bool { storage.contains(other.storage) }

    public func contains(integersIn range: Range<Int>) -> Bool {
        range.isEmpty || (range.lowerBound >= 0 && count(in: range) == range.count)
    }

    public func contains<R: RangeExpression>(integersIn range: R) -> Bool where R.Bound == Int {
        contains(integersIn: range.relative(to: Self.domain))
    }

    public func intersects(integersIn range: Range<Int>) -> Bool {
        integerGreaterThanOrEqualTo(range.lowerBound).map { $0 < range.upperBound } ?? false
    }

    public func intersects<R: RangeExpression>(integersIn range: R) -> Bool where R.Bound == Int {
        intersects(integersIn: range.relative(to: Self.domain))
    }

    private mutating func edit(_ operation: (NSMutableIndexSet) -> Void) {
        let changed = storage.mutableCopy() as! NSMutableIndexSet
        operation(changed)
        storage = changed.copy() as! NSIndexSet
    }

    @discardableResult public mutating func insert(_ value: Int) -> (inserted: Bool, memberAfterInsert: Int) {
        precondition(Self.domain.contains(value))
        if contains(value) { return (false, value) }
        edit { $0.add(value) }
        return (true, value)
    }

    @discardableResult public mutating func update(with value: Int) -> Int? {
        insert(value).inserted ? nil : value
    }

    @discardableResult public mutating func remove(_ value: Int) -> Int? {
        guard contains(value) else { return nil }
        edit { $0.remove(value) }
        return value
    }

    public mutating func removeAll() { storage = NSIndexSet() }

    public mutating func insert(integersIn range: Range<Int>) {
        precondition(range.lowerBound >= 0)
        edit { $0.add(in: NSRange(location: range.lowerBound, length: range.count)) }
    }

    public mutating func insert<R: RangeExpression>(integersIn range: R) where R.Bound == Int {
        insert(integersIn: range.relative(to: Self.domain))
    }

    public mutating func remove(integersIn range: Range<Int>) {
        let lower = Swift.max(0, range.lowerBound)
        guard lower < range.upperBound else { return }
        edit { $0.remove(in: NSRange(location: lower, length: range.upperBound - lower)) }
    }

    public mutating func remove(integersIn range: ClosedRange<Int>) {
        remove(integersIn: range.relative(to: Self.domain))
    }

    public mutating func shift(startingAt integer: Int, by delta: Int) {
        precondition(integer >= 0)
        edit { $0.shiftIndexesStarting(at: integer, by: delta) }
    }

    public mutating func formUnion(_ other: IndexSet) { edit { $0.add(other.storage) } }
    public mutating func subtract(_ other: IndexSet) { edit { $0.remove(other.storage) } }

    public func union(_ other: IndexSet) -> IndexSet {
        var value = self
        value.formUnion(other)
        return value
    }

    public func subtracting(_ other: IndexSet) -> IndexSet {
        var value = self
        value.subtract(other)
        return value
    }

    public func intersection(_ other: IndexSet) -> IndexSet {
        subtracting(subtracting(other))
    }

    public mutating func formIntersection(_ other: IndexSet) { self = intersection(other) }

    public func symmetricDifference(_ other: IndexSet) -> IndexSet {
        subtracting(other).union(other.subtracting(self))
    }

    public mutating func formSymmetricDifference(_ other: IndexSet) { self = symmetricDifference(other) }

    public func filteredIndexSet(in range: Range<Int>, includeInteger: (Int) throws -> Bool) rethrows -> IndexSet {
        let filtered: NSMutableIndexSet = NSMutableIndexSet()
        for value in self[indexRange(in: range)] where try includeInteger(value) { filtered.add(value) }
        return IndexSet(filtered)
    }

    public func filteredIndexSet(in range: ClosedRange<Int>, includeInteger: (Int) throws -> Bool) rethrows -> IndexSet {
        try filteredIndexSet(in: range.relative(to: Self.domain), includeInteger: includeInteger)
    }

    public func filteredIndexSet(includeInteger: (Int) throws -> Bool) rethrows -> IndexSet {
        try filteredIndexSet(in: Self.domain, includeInteger: includeInteger)
    }

    public static func == (lhs: IndexSet, rhs: IndexSet) -> Bool { lhs.storage.isEqual(to: rhs.storage) }
    public func hash(into hasher: inout Hasher) {
        for range in rangeView { hasher.combine(range) }
    }

    public var description: String { "\(count) indexes" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["ranges": Array(rangeView)], displayStyle: .struct)
    }

    public func _bridgeToObjectiveC() -> NSIndexSet { storage }
    public static func _getObjectiveCType() -> Any.Type { NSIndexSet.self }
    public static func _forceBridgeFromObjectiveC(_ source: NSIndexSet, result: inout IndexSet?) { result = IndexSet(source) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: NSIndexSet, result: inout IndexSet?) -> Bool {
        result = IndexSet(source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSIndexSet?) -> IndexSet {
        source.map(IndexSet.init) ?? IndexSet()
    }

    private enum CodingKeys: String, CodingKey { case indexes }
    private enum RangeKey: String, CodingKey { case location, length }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var ranges = try container.nestedUnkeyedContainer(forKey: .indexes)
        let decoded: NSMutableIndexSet = NSMutableIndexSet()
        while !ranges.isAtEnd {
            let entry = try ranges.nestedContainer(keyedBy: RangeKey.self)
            let location = try entry.decode(Int.self, forKey: .location)
            let length = try entry.decode(Int.self, forKey: .length)
            guard location >= 0, length >= 0, length <= NSNotFound - location else {
                throw DecodingError.dataCorruptedError(forKey: .length, in: entry, debugDescription: "Invalid index range")
            }
            decoded.add(in: NSRange(location: location, length: length))
        }
        self.init(decoded)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var ranges = container.nestedUnkeyedContainer(forKey: .indexes)
        for range in rangeView {
            var entry = ranges.nestedContainer(keyedBy: RangeKey.self)
            try entry.encode(range.lowerBound, forKey: .location)
            try entry.encode(range.count, forKey: .length)
        }
    }
}
