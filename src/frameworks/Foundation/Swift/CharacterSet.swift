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
// Modified for Mine: CharacterSet wraps the existing NSCharacterSet storage.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct CharacterSet : ReferenceConvertible, Equatable, Hashable, SetAlgebra {
    public typealias ReferenceType = NSCharacterSet
    public typealias Element = Unicode.Scalar

    internal var _storage: NSMutableCharacterSet

    internal init(reference: NSCharacterSet) {
        _storage = (reference.mutableCopy() as? NSMutableCharacterSet) ?? NSMutableCharacterSet()
    }

    public init() {
        _storage = NSMutableCharacterSet()
    }

    public init(charactersIn string: __shared String) {
        _storage = NSMutableCharacterSet()
        _storage.addCharacters(in: string)
    }

    public init(charactersIn range: Range<Unicode.Scalar>) {
        self.init()
        let location = Int(range.lowerBound.value)
        let length = Int(range.upperBound.value) - location
        if length > 0 {
            _storage.addCharacters(in: NSRange(location: location, length: length))
        }
    }

    public var description: String { "CharacterSet" }
    public var debugDescription: String { description }

    public var inverted: CharacterSet { CharacterSet(reference: _storage.inverted) }

    public static var whitespaces: CharacterSet { CharacterSet(reference: NSCharacterSet.whitespace()) }
    public static var whitespacesAndNewlines: CharacterSet { CharacterSet(reference: NSCharacterSet.whitespaceAndNewline()) }
    public static var decimalDigits: CharacterSet { CharacterSet(reference: NSCharacterSet.decimalDigit()) }
    public static var letters: CharacterSet { CharacterSet(reference: NSCharacterSet.letter()) }
    public static var alphanumerics: CharacterSet { CharacterSet(reference: NSCharacterSet.alphanumeric()) }
    public static var alphanumeric: CharacterSet { alphanumerics }
    public static var newlines: CharacterSet { CharacterSet(reference: NSCharacterSet.newline()) }
    public static var controlCharacters: CharacterSet { CharacterSet(reference: NSCharacterSet.control()) }
    public static var punctuationCharacters: CharacterSet { CharacterSet(reference: NSCharacterSet.punctuation()) }
    public static var symbols: CharacterSet { CharacterSet(reference: NSCharacterSet.symbol()) }
    public static var illegalCharacters: CharacterSet { CharacterSet(reference: NSCharacterSet.illegal()) }
    public static var capitalizedLetters: CharacterSet { CharacterSet(reference: NSCharacterSet.capitalizedLetter()) }
    public static var lowercaseLetters: CharacterSet { CharacterSet(reference: NSCharacterSet.lowercaseLetter()) }
    public static var uppercaseLetters: CharacterSet { CharacterSet(reference: NSCharacterSet.uppercaseLetter()) }
    public static var nonBaseCharacters: CharacterSet { CharacterSet(reference: NSCharacterSet.nonBase()) }
    public static var decomposables: CharacterSet { CharacterSet(reference: NSCharacterSet.decomposable()) }
    public static var urlUserAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlUserAllowed()) }
    public static var urlPasswordAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlPasswordAllowed()) }
    public static var urlHostAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlHostAllowed()) }
    public static var urlPathAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlPathAllowed()) }
    public static var urlQueryAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlQueryAllowed()) }
    public static var urlFragmentAllowed: CharacterSet { CharacterSet(reference: NSCharacterSet.urlFragmentAllowed()) }

    public mutating func insert(charactersIn string: String) {
        uniqued()
        _storage.addCharacters(in: string)
    }

    public mutating func remove(charactersIn string: String) {
        uniqued()
        _storage.removeCharacters(in: string)
    }

    public func contains(_ member: Unicode.Scalar) -> Bool {
        _storage.longCharacterIsMember(member.value)
    }

    public func isSuperset(of other: CharacterSet) -> Bool {
        _storage.isSuperset(of: other._storage)
    }

    @discardableResult
    public mutating func insert(_ newMember: Unicode.Scalar) -> (inserted: Bool, memberAfterInsert: Unicode.Scalar) {
        let inserted = !contains(newMember)
        uniqued()
        _storage.addCharacters(in: NSRange(location: Int(newMember.value), length: 1))
        return (inserted, newMember)
    }

    @discardableResult
    public mutating func update(with newMember: Unicode.Scalar) -> Unicode.Scalar? {
        let had = contains(newMember)
        uniqued()
        _storage.addCharacters(in: NSRange(location: Int(newMember.value), length: 1))
        return had ? newMember : nil
    }

    @discardableResult
    public mutating func remove(_ member: Unicode.Scalar) -> Unicode.Scalar? {
        guard contains(member) else { return nil }
        uniqued()
        _storage.removeCharacters(in: NSRange(location: Int(member.value), length: 1))
        return member
    }

    public func union(_ other: CharacterSet) -> CharacterSet {
        var copy = self
        copy.formUnion(other)
        return copy
    }

    public mutating func formUnion(_ other: CharacterSet) {
        uniqued()
        _storage.formUnion(with: other._storage)
    }

    public func intersection(_ other: CharacterSet) -> CharacterSet {
        var copy = self
        copy.formIntersection(other)
        return copy
    }

    public mutating func formIntersection(_ other: CharacterSet) {
        uniqued()
        _storage.formIntersection(with: other._storage)
    }

    public func symmetricDifference(_ other: CharacterSet) -> CharacterSet {
        union(other).subtracting(intersection(other))
    }

    public mutating func formSymmetricDifference(_ other: CharacterSet) {
        self = symmetricDifference(other)
    }

    public static func == (lhs: CharacterSet, rhs: CharacterSet) -> Bool {
        lhs._storage.isEqual(rhs._storage)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(_storage.bitmapRepresentation.hash)
    }

    private mutating func uniqued() {
        if !isKnownUniquelyReferenced(&_storage) {
            _storage = (_storage.mutableCopy() as? NSMutableCharacterSet) ?? NSMutableCharacterSet()
        }
    }
}

extension CharacterSet : _ObjectiveCBridgeable {
    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSCharacterSet {
        return _storage.copy() as! NSCharacterSet
    }

    public static func _forceBridgeFromObjectiveC(_ x: NSCharacterSet, result: inout CharacterSet?) {
        if !_conditionallyBridgeFromObjectiveC(x, result: &result) {
            fatalError("Unable to bridge \(_ObjectiveCType.self) to \(self)")
        }
    }

    public static func _conditionallyBridgeFromObjectiveC(_ x: NSCharacterSet, result: inout CharacterSet?) -> Bool {
        result = CharacterSet(reference: x)
        return true
    }

    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSCharacterSet?) -> CharacterSet {
        var result: CharacterSet?
        _forceBridgeFromObjectiveC(source!, result: &result)
        return result!
    }
}

extension NSCharacterSet : _HasCustomAnyHashableRepresentation {
    @nonobjc
    public func _toCustomAnyHashable() -> AnyHashable? {
        return AnyHashable(CharacterSet._unconditionallyBridgeFromObjectiveC(self))
    }
}
