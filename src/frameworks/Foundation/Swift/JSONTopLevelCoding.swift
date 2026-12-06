// SPDX-License-Identifier: MIT
#if canImport(Combine)
import Combine

extension JSONEncoder: TopLevelEncoder, @unchecked Sendable {
    public typealias Output = Data
}

extension JSONDecoder: TopLevelDecoder, @unchecked Sendable {
    public typealias Input = Data
}
#endif
