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

// Modified for Mine: select complete data encoding/decoding APIs; explicit existing
// NSData bridges for this SDK. No lossy substitution on decode failure.
@_spi(Foundation) import Swift
extension String {
  public func data(using encoding: Encoding, allowLossyConversion: Bool = false) -> Data? {
    guard let result = _bridgeToObjectiveC().data(usingEncoding: encoding.rawValue,
                                                   allowLossyConversion: allowLossyConversion) else { return nil }
    return Data(referencing: result)
  }

  public init?(data: __shared Data, encoding: Encoding) {
    if encoding == .utf8,
       let str = data.withUnsafeBytes({
         String._tryFromUTF8($0.bindMemory(to: UInt8.self))
    }) {
      self = str
      return
    }

    guard let s = NSString(data: data._bridgeToObjectiveC(), encoding: encoding.rawValue) else { return nil }
    self = String._unconditionallyBridgeFromObjectiveC(s)
  }

  public init?<S: Sequence>(bytes: __shared S, encoding: Encoding) where S.Element == UInt8 {
    self.init(data: Data(bytes), encoding: encoding)
  }

  public init(utf16CodeUnits: UnsafePointer<UInt16>, count: Int) {
    self.init(decoding: UnsafeBufferPointer(start: utf16CodeUnits, count: count), as: UTF16.self)
  }

}
extension StringProtocol {
  public func canBeConverted(to encoding: String.Encoding) -> Bool {
    String(self).data(using: encoding) != nil
  }
  public func lengthOfBytes(using encoding: String.Encoding) -> Int {
    String(self)._bridgeToObjectiveC().lengthOfBytes(usingEncoding: encoding.rawValue)
  }
  public func maximumLengthOfBytes(using encoding: String.Encoding) -> Int {
    String(self)._bridgeToObjectiveC().maximumLengthOfBytes(usingEncoding: encoding.rawValue)
  }
}
extension StringProtocol where Index == String.Index {
  public func data(
    using encoding: String.Encoding,
    allowLossyConversion: Bool = false
  ) -> Data? {
    return _ephemeralString.data(using: encoding, allowLossyConversion: allowLossyConversion)
  }

}
