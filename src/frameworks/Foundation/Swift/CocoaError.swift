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
// Modified for Mine: CocoaError stores the existing NSError in NSCocoaErrorDomain.

@_exported import Foundation

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
public struct CocoaError : _BridgedStoredNSError {
    public let _nsError: NSError

    public init(_nsError error: NSError) {
        self._nsError = error
    }

    public static var errorDomain: String { NSCocoaErrorDomain as String }

    public struct Code : RawRepresentable, Hashable, _ErrorCodeProtocol {
        public typealias RawValue = Int
        public typealias _ErrorType = CocoaError
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static var fileNoSuchFile: Code { Code(rawValue: 4) }
        public static var fileLocking: Code { Code(rawValue: 255) }
        public static var fileReadUnknown: Code { Code(rawValue: 256) }
        public static var fileReadNoPermission: Code { Code(rawValue: 257) }
        public static var fileReadInvalidFileName: Code { Code(rawValue: 258) }
        public static var fileReadCorruptFile: Code { Code(rawValue: 259) }
        public static var fileReadNoSuchFile: Code { Code(rawValue: 260) }
        public static var fileReadInapplicableStringEncoding: Code { Code(rawValue: 261) }
        public static var fileReadUnsupportedScheme: Code { Code(rawValue: 262) }
        public static var fileReadTooLarge: Code { Code(rawValue: 263) }
        public static var fileReadUnknownStringEncoding: Code { Code(rawValue: 264) }
        public static var fileWriteUnknown: Code { Code(rawValue: 512) }
        public static var fileWriteNoPermission: Code { Code(rawValue: 513) }
        public static var fileWriteInvalidFileName: Code { Code(rawValue: 514) }
        public static var fileWriteFileExists: Code { Code(rawValue: 516) }
        public static var fileWriteInapplicableStringEncoding: Code { Code(rawValue: 517) }
        public static var fileWriteUnsupportedScheme: Code { Code(rawValue: 518) }
        public static var fileWriteOutOfSpace: Code { Code(rawValue: 640) }
        public static var fileWriteVolumeReadOnly: Code { Code(rawValue: 642) }
        public static var fileManagerUnmountUnknown: Code { Code(rawValue: 768) }
        public static var fileManagerUnmountBusy: Code { Code(rawValue: 769) }
        public static var keyValueValidation: Code { Code(rawValue: 1024) }
        public static var formatting: Code { Code(rawValue: 2048) }
        public static var userCancelled: Code { Code(rawValue: 3072) }
        public static var featureUnsupported: Code { Code(rawValue: 3328) }
        public static var executableNotLoadable: Code { Code(rawValue: 3584) }
        public static var executableArchitectureMismatch: Code { Code(rawValue: 3585) }
        public static var executableRuntimeMismatch: Code { Code(rawValue: 3586) }
        public static var executableLoad: Code { Code(rawValue: 3587) }
        public static var executableLink: Code { Code(rawValue: 3588) }
        public static var propertyListReadCorrupt: Code { Code(rawValue: 3840) }
        public static var propertyListReadUnknownVersion: Code { Code(rawValue: 3841) }
        public static var propertyListReadStream: Code { Code(rawValue: 3842) }
        public static var propertyListWriteStream: Code { Code(rawValue: 3843) }
        public static var propertyListWriteInvalid: Code { Code(rawValue: 3844) }
        public static var xpcConnectionInterrupted: Code { Code(rawValue: 4097) }
        public static var xpcConnectionInvalid: Code { Code(rawValue: 4099) }
        public static var xpcConnectionReplyInvalid: Code { Code(rawValue: 4101) }
        public static var ubiquitousFileUnavailable: Code { Code(rawValue: 4353) }
        public static var ubiquitousFileNotUploadedDueToQuota: Code { Code(rawValue: 4354) }
        public static var ubiquitousFileUbiquityServerNotAvailable: Code { Code(rawValue: 4355) }
        public static var userActivityHandoffFailed: Code { Code(rawValue: 4608) }
        public static var userActivityConnectionUnavailable: Code { Code(rawValue: 4609) }
        public static var userActivityRemoteApplicationTimedOut: Code { Code(rawValue: 4610) }
        public static var userActivityHandoffUserInfoTooLarge: Code { Code(rawValue: 4611) }
        public static var coderReadCorrupt: Code { Code(rawValue: 4864) }
        public static var coderValueNotFound: Code { Code(rawValue: 4865) }
        public static var coderInvalidValue: Code { Code(rawValue: 4866) }
    }
}

extension CocoaError {
    public static var fileNoSuchFile: Code { .fileNoSuchFile }
    public static var fileReadNoSuchFile: Code { .fileReadNoSuchFile }
    public static var fileWriteFileExists: Code { .fileWriteFileExists }

    public static func error(_ code: Code, userInfo: [AnyHashable: Any]? = nil,
                             url: URL? = nil) -> any Error {
        let info = NSMutableDictionary(capacity: (userInfo?.count ?? 0) + (url == nil ? 0 : 1))!
        for (key, value) in userInfo ?? [:] {
            if let object = (key.base as AnyObject) as? any NSCopying {
                info.setObject(value, forKey: object)
            }
        }
        if let url {
            info.setObject(url._bridgeToObjectiveC(), forKey: (NSURLErrorKey as String)._bridgeToObjectiveC())
        }
        let error = NSError(domain: errorDomain, code: code.rawValue, userInfo: info)!
        return CocoaError(_nsError: error)
    }

    public var isFileError: Bool {
        let value = code.rawValue
        return (4...1023).contains(value)
    }
}
