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


// Modified for Mine: select only the actual NSError/Error bridge conformance.
extension NSError : Error {
  @nonobjc
  public var _domain: String { return domain }

  @nonobjc
  public var _code: Int { return code }

  @nonobjc
  public var _userInfo: AnyObject? { return userInfo as NSDictionary }

  /// The "embedded" NSError is itself.
  @nonobjc
  public func _getEmbeddedNSError() -> AnyObject? {
    return self
  }
}

// An error value to use when an Objective-C API indicates error
// but produces a nil error object.
// This is 'internal' rather than 'private' for no other reason but to make the
// type print more nicely. It's not part of the ABI, so if type printing of
// private things improves we can change it.
internal enum _GenericObjCError : Error {
  case nilError
}
// A cached instance of the above in order to save on the conversion to Error.
private let _nilObjCError: Error = _GenericObjCError.nilError

private final class RecoveryAttempter: NSObject {
  private let original: any RecoverableError

  init(_ original: any RecoverableError) {
    self.original = original
    super.init()
  }

  @objc(attemptRecoveryFromError:optionIndex:)
  func attemptRecovery(from error: NSError, optionIndex: Int) -> Bool {
    original.attemptRecovery(optionIndex: optionIndex)
  }
}

public func _getErrorDefaultUserInfo<T: Error>(_ error: T) -> AnyObject? {
  var values = (error as? CustomNSError)?.errorUserInfo ?? [:]
  if let localized = error as? LocalizedError {
    if let description = localized.errorDescription {
      values[NSLocalizedDescriptionKey as String] = description
    }
    if let reason = localized.failureReason {
      values[NSLocalizedFailureReasonErrorKey as String] = reason
    }
    if let suggestion = localized.recoverySuggestion {
      values[NSLocalizedRecoverySuggestionErrorKey as String] = suggestion
    }
    if let anchor = localized.helpAnchor {
      values[NSHelpAnchorErrorKey as String] = anchor
    }
  }
  if let recoverable = error as? RecoverableError {
    values[NSLocalizedRecoveryOptionsErrorKey as String] = recoverable.recoveryOptions
    values[NSRecoveryAttempterErrorKey as String] = RecoveryAttempter(recoverable)
  }
  return values.isEmpty ? nil : mineStringDictionary(values)
}


public // COMPILER_INTRINSIC
func _convertNSErrorToError(_ error: NSError?) -> Error {
  if let error = error {
    return error
  }
  return _nilObjCError
}

public // COMPILER_INTRINSIC
func _convertErrorToNSError(_ error: Error) -> NSError {
  // Modified for Mine/Swift6: concrete CF errors can be boxed when erased.
  // Respect the real public Error embedded-object witness, as the Swift6
  // runtime's dynamicCastValueToNSError does, before creating a native box.
  if let embedded = error._getEmbeddedNSError() {
    return unsafeDowncast(embedded, to: NSError.self)
  }
  if let custom = error as? CustomNSError {
    return NSError(domain: type(of: custom).errorDomain, code: custom.errorCode,
                   userInfo: _getErrorDefaultUserInfo(error) as? NSDictionary)
  }
  return unsafeDowncast(_bridgeErrorToNSError(error), to: NSError.self)
}


// Modified for Mine: select the complete official CFError:Error conformance,
// forwarding actual CFError getters over the existing NSError object family.
extension CFError : Error {
  public var _domain: String {
    return String._unconditionallyBridgeFromObjectiveC(unsafeBitCast(CFErrorGetDomain(self), to: NSString.self))
  }

  public var _code: Int {
    return CFErrorGetCode(self)
  }

  public var _userInfo: AnyObject? {
    return unsafeBitCast(CFErrorCopyUserInfo(self), to: NSDictionary.self)
  }

  /// The "embedded" NSError is itself.
  public func _getEmbeddedNSError() -> AnyObject? {
    return self
  }
}


public extension Error {
  var localizedDescription: String {
    return _convertErrorToNSError(self).localizedDescription
  }
}
