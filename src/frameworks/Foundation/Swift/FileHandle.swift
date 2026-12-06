// SPDX-License-Identifier: MIT
@_exported import Foundation

extension NSFileHandle {
    @nonobjc public func write<T: DataProtocol>(contentsOf data: T) throws {
        var error: NSError?
        for region in data.regions {
            let written = region.withUnsafeBytes { bytes in
                mineWriteBytes(bytes.baseAddress, length:bytes.count, error:&error)
            }
            if !written {
                if let error { throw error }
                throw CocoaError(_nsError:NSError(domain:NSCocoaErrorDomain,code:512,userInfo:nil))
            }
        }
    }

    @nonobjc public func readToEnd() throws -> Data? {
        var error: NSError?
        let result = mineReadToEnd(&error)
        if let error { throw error }
        return result.map { Data._unconditionallyBridgeFromObjectiveC($0) }
    }

    @nonobjc public func read(upToCount count: Int) throws -> Data? {
        guard count >= 0 else {
            throw POSIXError(.EINVAL)
        }
        var error: NSError?
        let result = mineRead(upToCount: count, error: &error)
        if let error { throw error }
        guard let result, result.length > 0 else { return nil }
        return Data._unconditionallyBridgeFromObjectiveC(result)
    }

    @discardableResult @nonobjc public func seekToEnd() throws -> UInt64 {
        var offset: UInt64 = 0
        var error: NSError?
        if !mineSeekToEnd(&offset,error:&error) {
            if let error { throw error }
            throw CocoaError(_nsError:NSError(domain:NSCocoaErrorDomain,code:256,userInfo:nil))
        }
        return offset
    }
}
