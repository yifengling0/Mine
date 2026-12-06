// SPDX-License-Identifier: MIT
import Foundation

func members<T: BidirectionalCollection>(_ set: T) -> [T.Element] {
    Array(set.reversed())
}

func verifyAlgebra<T: SetAlgebra>(_ lhs: T, _ rhs: T, union: T, intersection: T) {
    precondition(lhs.union(rhs) == union)
    precondition(lhs.intersection(rhs) == intersection)
}

let original: IndexSet = [1, 2, 5, 6, 7, 10]
precondition(members(original) == [10, 7, 6, 5, 2, 1])
precondition(Array(original.rangeView) == [1..<3, 5..<8, 10..<11])
precondition(Array(original.rangeView(of: 6...10)) == [6..<8, 10..<11])
precondition(Array(original[original.indexRange(in: 3...9)]) == [5, 6, 7])
precondition(original.rangeView(of: 3..<5).isEmpty && original.count(in: 2...6) == 3)
precondition(original.integerGreaterThan(2) == 5 && original.integerLessThanOrEqualTo(9) == 7)
precondition(original.contains(integersIn: 5..<8) && original.intersects(integersIn: 3..<6))
let other: IndexSet = [2, 3, 6, 12]
verifyAlgebra(original, other, union: [1, 2, 3, 5, 6, 7, 10, 12], intersection: [2, 6])
precondition(original.symmetricDifference(other) == [1, 3, 5, 7, 10, 12])
let compact = IndexSet(integersIn: 0..<1_000_000_000)
precondition(compact.subtracting(IndexSet(integersIn: 1..<999_999_999)) == [0, 999_999_999])

var changed = original
changed.insert(integersIn: 8...9)
changed.shift(startingAt: 5, by: 3)
precondition(Array(changed.rangeView) == [1..<3, 8..<14])
precondition(original.last == 10)
let bridged = NSMutableIndexSet(index: 4)!
let snapshot = IndexSet._unconditionallyBridgeFromObjectiveC(bridged)
bridged.add(9)
precondition(snapshot == [4])
let encoded = try JSONEncoder().encode(original)
let decoded = try JSONDecoder().decode(IndexSet.self, from: encoded)
precondition(decoded == original)
let malformed = Data("{\"indexes\":[{\"location\":9223372036854775807,\"length\":1}]}".utf8)
precondition((try? JSONDecoder().decode(IndexSet.self, from: malformed)) == nil)
print("Swift IndexSet ranges, set algebra, value semantics and Codable passed")
