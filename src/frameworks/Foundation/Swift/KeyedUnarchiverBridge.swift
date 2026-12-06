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

// Modified for Mine: select actual Data top-level public method, forwarding the
// existing typed NSError decoder through the small explicit public-operation shim.
import _MineFoundationValueShims

private func archiveCollectionError() -> NSError {
  CocoaError.error(.coderReadCorrupt) as NSError
}

private func isArchiveMember(_ object: Any, of classes: [AnyClass]) -> Bool {
  guard let object = object as? NSObject else { return false }
  return classes.contains(where: { object.isKind(of: $0) })
}

private func checkedArchiveArray(_ object: Any, classes: [AnyClass]) -> [Any]? {
  guard let array = object as? NSArray else { return nil }
  let elements = Array(array)
  return elements.allSatisfy { isArchiveMember($0, of: classes) } ? elements : nil
}

private func checkedArchiveDictionary(_ object: Any, keyClasses: [AnyClass],
                                      objectClasses: [AnyClass]) -> [AnyHashable: Any]? {
  guard let dictionary = object as? NSDictionary,
        dictionary.allSatisfy({ isArchiveMember($0.key, of: keyClasses) &&
                               isArchiveMember($0.value, of: objectClasses) }) else { return nil }
  return dictionary as? [AnyHashable: Any]
}

extension NSKeyedUnarchiver {
  @nonobjc
  @available(swift, introduced: 4)
  @available(macOS 10.11, iOS 9.0, *)
  public class func unarchiveTopLevelObjectWithData(_ data: Data) throws -> Any? {
    var error: NSError?
    let result = MineUnarchiveTopLevel(self, data._bridgeToObjectiveC(), &error)
    if let error = error, error.code != 4865 { throw error }
    return result
  }

  @nonobjc
  @available(macOS 10.13, iOS 11.0, watchOS 4.0, tvOS 11.0, *)
  public class func unarchivedObject<DecodedObjectType>(
    ofClass cls: DecodedObjectType.Type,
    from data: Data
  ) throws -> DecodedObjectType? where DecodedObjectType : NSObject, DecodedObjectType : NSCoding {
    var error: NSError?
    let result = MineUnarchivedObjectOfClass(self, cls, data._bridgeToObjectiveC(), &error)
    if let error = error { throw error }
    return result as? DecodedObjectType
  }

  @nonobjc
  @available(macOS 10.13, iOS 11.0, watchOS 4.0, tvOS 11.0, *)
  public class func unarchivedObject(ofClasses classes: [AnyClass], from data: Data) throws -> Any? {
    var error: NSError?
    let boxed = NSMutableArray()!
    for cls in classes { boxed.add(cls) }
    let result = MineUnarchivedObjectOfClasses(
      self, NSSet(array: boxed), data._bridgeToObjectiveC(), &error)
    if let error = error { throw error }
    return result
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public static func unarchivedArrayOfObjects<DecodedObject: NSObject & NSSecureCoding>(
    ofClass cls: DecodedObject.Type, from data: Data
  ) throws -> [DecodedObject]? {
    try unarchivedArrayOfObjects(ofClasses: [cls], from: data) as? [DecodedObject]
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public static func unarchivedArrayOfObjects(ofClasses classes: [AnyClass], from data: Data) throws -> [Any]? {
    guard let object = try unarchivedObject(ofClasses: [NSArray.self] + classes, from: data) else { return nil }
    guard let array = checkedArchiveArray(object, classes: classes) else { throw archiveCollectionError() }
    return array
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public static func unarchivedDictionary<DecodedKey: NSObject & NSCopying & NSSecureCoding,
                                          DecodedObject: NSObject & NSSecureCoding>(
    ofKeyClass keyClass: DecodedKey.Type, objectClass: DecodedObject.Type, from data: Data
  ) throws -> [DecodedKey: DecodedObject]? {
    try unarchivedDictionary(keysOfClasses: [keyClass], objectsOfClasses: [objectClass], from: data)
      as? [DecodedKey: DecodedObject]
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public class func unarchivedDictionary(
    keysOfClasses keyClasses: [AnyClass],
    objectsOfClasses objectClasses: [AnyClass],
    from data: Data
  ) throws -> [AnyHashable : Any]? {
    let allowed = [NSDictionary.self] + keyClasses + objectClasses
    guard let object = try unarchivedObject(ofClasses: allowed, from: data) else { return nil }
    guard let dictionary = checkedArchiveDictionary(object, keyClasses: keyClasses, objectClasses: objectClasses)
    else { throw archiveCollectionError() }
    return dictionary
  }

}

extension NSCoder {
  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public func decodeArrayOfObjects<DecodedObject: NSObject & NSSecureCoding>(
    ofClass cls: DecodedObject.Type, forKey key: String
  ) -> [DecodedObject]? {
    decodeArrayOfObjects(ofClasses: [cls], forKey: key) as? [DecodedObject]
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public func decodeArrayOfObjects(ofClasses classes: [AnyClass], forKey key: String) -> [Any]? {
    guard let object = decodeObject(of: [NSArray.self] + classes, forKey: key) else { return nil }
    guard let array = checkedArchiveArray(object, classes: classes) else {
      failWithError(archiveCollectionError())
      return nil
    }
    return array
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public func decodeDictionary<DecodedKey: NSObject & NSCopying & NSSecureCoding,
                               DecodedObject: NSObject & NSSecureCoding>(
    withKeyClass keyClass: DecodedKey.Type, objectClass: DecodedObject.Type, forKey key: String
  ) -> [DecodedKey: DecodedObject]? {
    decodeDictionary(withKeysOfClasses: [keyClass], objectsOfClasses: [objectClass], forKey: key)
      as? [DecodedKey: DecodedObject]
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public func decodeDictionary(withKeysOfClasses keyClasses: [AnyClass], objectsOfClasses classes: [AnyClass],
                               forKey key: String) -> [AnyHashable: Any]? {
    let allowed = [NSDictionary.self] + keyClasses + classes
    guard let object = decodeObject(of: allowed, forKey: key) else { return nil }
    guard let dictionary = checkedArchiveDictionary(object, keyClasses: keyClasses, objectClasses: classes) else {
      failWithError(archiveCollectionError())
      return nil
    }
    return dictionary
  }

  @nonobjc
  public func decodeObject<DecodedObjectType>(
    of cls: DecodedObjectType.Type,
    forKey key: String
  ) -> DecodedObjectType? where DecodedObjectType : NSObject, DecodedObjectType : NSCoding {
    MineDecodeObjectOfClass(self, cls, key) as? DecodedObjectType
  }

  @nonobjc
  public func decodeObject(of classes: [AnyClass]?, forKey key: String) -> Any? {
    var allowed: NSSet?
    if let classes = classes {
      let boxed = NSMutableArray()!
      for cls in classes { boxed.add(cls) }
      allowed = NSSet(array: boxed)
    }
    return MineDecodeObjectOfClasses(self, allowed, key)
  }
}
