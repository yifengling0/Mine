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
// Modified for Mine: IndexPath is a value array of indexes with NSIndexPath bridging.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct IndexPath : ReferenceConvertible, Equatable, Hashable, MutableCollection, RandomAccessCollection, Comparable {
    public typealias ReferenceType = NSIndexPath
    public typealias Index = Int
    public typealias Element = Int

    internal var _indexes: [Int]

    public init() { _indexes = [] }
    public init(index: Int) { _indexes = [index] }
    public init(indexes: [Int]) { _indexes = indexes }

    public var startIndex: Int { 0 }
    public var endIndex: Int { _indexes.count }
    public var count: Int { _indexes.count }

    public subscript(index: Int) -> Int {
        get { _indexes[index] }
        set { _indexes[index] = newValue }
    }

    public subscript(range: Range<Int>) -> IndexPath {
        get { IndexPath(indexes: Array(_indexes[range])) }
        set { _indexes.replaceSubrange(range, with: newValue._indexes) }
    }

    public func index(after i: Int) -> Int { i + 1 }
    public func index(before i: Int) -> Int { i - 1 }

    public mutating func append(_ index: Int) { _indexes.append(index) }
    public func appending(_ index: Int) -> IndexPath {
        var copy = self
        copy.append(index)
        return copy
    }

    public var description: String { _indexes.description }
    public var debugDescription: String { description }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(_indexes)
    }

    public static func == (lhs: IndexPath, rhs: IndexPath) -> Bool {
        lhs._indexes == rhs._indexes
    }

    public static func < (lhs: IndexPath, rhs: IndexPath) -> Bool {
        lhs._indexes.lexicographicallyPrecedes(rhs._indexes)
    }
    public static func > (lhs: IndexPath, rhs: IndexPath) -> Bool {
        rhs < lhs
    }
}

extension IndexPath : _ObjectiveCBridgeable {
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSIndexPath {
        if _indexes.isEmpty {
            return NSIndexPath()
        }
        var values = _indexes.map { UInt($0) }
        return values.withUnsafeMutableBufferPointer { buffer in
            NSIndexPath(indexes: buffer.baseAddress, length: buffer.count)
        }
    }

    public static func _forceBridgeFromObjectiveC(_ x: NSIndexPath, result: inout IndexPath?) {
        if !_conditionallyBridgeFromObjectiveC(x, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }

    public static func _conditionallyBridgeFromObjectiveC(_ x: NSIndexPath, result: inout IndexPath?) -> Bool {
        let length = Int(x.length)
        var values = Array<UInt>(repeating: 0, count: length)
        if length > 0 {
            values.withUnsafeMutableBufferPointer { buffer in
                x.getIndexes(buffer.baseAddress!)
            }
        }
        result = IndexPath(indexes: values.map { Int($0) })
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSIndexPath?) -> IndexPath {
        var result: IndexPath?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}

extension NSIndexPath : _HasCustomAnyHashableRepresentation {
    @nonobjc
    public func _toCustomAnyHashable() -> AnyHashable? {
        return AnyHashable(IndexPath._unconditionallyBridgeFromObjectiveC(self))
    }
}
