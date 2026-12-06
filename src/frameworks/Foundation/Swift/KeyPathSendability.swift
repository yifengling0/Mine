// SPDX-License-Identifier: MIT

extension KeyPath {
    // Swift 6.0 has the Sendable key path type but lacks the convenience
    // used by Foundation's ABI-preserving, unconstrained initializers.
    var _unsafeAssumeSendable: KeyPath<Root, Value> & Sendable {
        unsafeBitCast(self, to: (KeyPath<Root, Value> & Sendable).self)
    }
}
