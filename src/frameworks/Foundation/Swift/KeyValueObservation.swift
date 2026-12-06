// SPDX-License-Identifier: MIT -- typed observation over the shared Objective-C KVO graph.
@_exported import Foundation
public protocol _KeyValueCodingAndObserving {}
extension NSObject: _KeyValueCodingAndObserving {}

private protocol KVOOptionalValue { static var nilObservedValue: Any { get } }
extension Optional: KVOOptionalValue { static var nilObservedValue: Any { Self.none as Any } }
private func typedObservedValue<Value>(_ raw: Any?) -> Value? {
    guard let raw else { return nil }
    if raw is NSNull, let optional=Value.self as? KVOOptionalValue.Type {
        return optional.nilObservedValue as? Value
    }
    return raw as? Value
}

public struct NSKeyValueObservedChange<Value> {
    public typealias Kind=NSKeyValueChange
    public let kind: Kind
    public let newValue: Value?
    public let oldValue: Value?
    public let indexes: IndexSet?
    public let isPrior: Bool
}

private final class TypedKVOObserver: NSObject {
    let callback: (NSObject,NSDictionary) -> Void
    init(callback: @escaping (NSObject,NSDictionary) -> Void) { self.callback=callback;super.init() }
    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: NSDictionary?, context: UnsafeMutableRawPointer?) {
        if let object=object as? NSObject, let change { callback(object,change) }
    }
}

@objc(_NSKeyValueObservation)
public class NSKeyValueObservation: NSObject {
    private let lock=NSRecursiveLock()
    private weak var subject: NSObject?
    private let path: String
    private var callback: ((NSObject,NSDictionary) -> Void)?
    private var observer: TypedKVOObserver?
    private var active=true
    fileprivate init(subject: NSObject, path: String, options: NSKeyValueObservingOptions,
                     callback: @escaping (NSObject,NSDictionary) -> Void) {
        self.subject=subject;self.path=path;self.callback=callback
        super.init()
        let helper=TypedKVOObserver { [weak self] object,change in self?.receive(object,change) }
        observer=helper
        subject.addObserver(helper, forKeyPath: path, options: options, context: nil)
    }
    @objc public func invalidate() {
        lock.lock()
        let wasActive=active; active=false; callback=nil
        let object=subject; subject=nil
        let helper=observer; observer=nil
        lock.unlock()
        if wasActive, let object, let helper { object.removeObserver(helper, forKeyPath: path, context: nil) }
    }
    deinit { invalidate() }
    private func receive(_ object: NSObject,_ change: NSDictionary) {
        lock.lock();let handler=active ? callback : nil;lock.unlock()
        handler?(object,change)
    }
}

extension _KeyValueCodingAndObserving {
    public func observe<Value>(_ keyPath: KeyPath<Self,Value>, options: NSKeyValueObservingOptions = [],
                               changeHandler: @escaping (Self,NSKeyValueObservedChange<Value>) -> Void) -> NSKeyValueObservation {
        guard let object=self as? NSObject, let path=keyPath._kvcKeyPathString else {
            preconditionFailure("Observation requires an Objective-C key path")
        }
        return NSKeyValueObservation(subject: object,path: path,options: options) { observed,raw in
            guard let typed=observed as? Self else { return }
            let kind=(raw.object(forKey: NSKeyValueChangeKindKey) as? NSNumber)?.uintValue ?? 1
            let indexes=(raw.object(forKey: NSKeyValueChangeIndexesKey) as? NSIndexSet).map(IndexSet._unconditionallyBridgeFromObjectiveC)
            let prior=(raw.object(forKey: NSKeyValueChangeNotificationIsPriorKey) as? NSNumber)?.boolValue ?? false
            let change=NSKeyValueObservedChange<Value>(kind: NSKeyValueChange(rawValue: kind) ?? .setting,
                newValue: typedObservedValue(raw.object(forKey: NSKeyValueChangeNewKey)),
                oldValue: typedObservedValue(raw.object(forKey: NSKeyValueChangeOldKey)),
                indexes: indexes, isPrior: prior)
            changeHandler(typed,change)
        }
    }
    private func changeTarget<Value>(for keyPath: KeyPath<Self, Value>) -> (NSObject, String) {
        guard let object = self as? NSObject, let path = keyPath._kvcKeyPathString else {
            preconditionFailure("An Objective-C key path is required")
        }
        return (object, path)
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func willChangeValue<Value>(for keyPath: __owned KeyPath<Self, Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.willChangeValue(forKey: path)
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func didChangeValue<Value>(for keyPath: __owned KeyPath<Self, Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.didChangeValue(forKey: path)
    }

    // Retain the borrowed-key-path entry points from earlier Mine SDK builds.
    @usableFromInline
    @_silgen_name("$s10Foundation27_KeyValueCodingAndObservingPAAE010willChangeC03forys0B4PathCyxqd__G_tlF")
    internal func mineWillChangeValue<Value>(for keyPath: KeyPath<Self, Value>) {
        willChangeValue(for: keyPath)
    }

    @usableFromInline
    @_silgen_name("$s10Foundation27_KeyValueCodingAndObservingPAAE09didChangeC03forys0B4PathCyxqd__G_tlF")
    internal func mineDidChangeValue<Value>(for keyPath: KeyPath<Self, Value>) {
        didChangeValue(for: keyPath)
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func willChange<Value>(_ changeKind: NSKeyValueChange, valuesAt indexes: IndexSet,
                                  for keyPath: __owned KeyPath<Self, Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.willChange(changeKind, valuesAt: indexes._bridgeToObjectiveC(), forKey: path)
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func didChange<Value>(_ changeKind: NSKeyValueChange, valuesAt indexes: IndexSet,
                                 for keyPath: __owned KeyPath<Self, Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.didChange(changeKind, valuesAt: indexes._bridgeToObjectiveC(), forKey: path)
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func willChangeValue<Value: Hashable>(for keyPath: __owned KeyPath<Self, Value>,
                                                  withSetMutation mutation: NSKeyValueSetMutationKind,
                                                  using set: Set<Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.willChangeValue(forKey: path, withSetMutation: mutation, using: observationObjects(set))
    }

    @available(*, noasync, message: "Keep a key-value change notification pair in synchronous code.")
    public func didChangeValue<Value: Hashable>(for keyPath: __owned KeyPath<Self, Value>,
                                                 withSetMutation mutation: NSKeyValueSetMutationKind,
                                                 using set: Set<Value>) {
        let (object, path) = changeTarget(for: keyPath)
        object.didChangeValue(forKey: path, withSetMutation: mutation, using: observationObjects(set))
    }
}

private func observationObjects<Value: Hashable>(_ values: Set<Value>) -> NSSet {
    let objects = NSMutableSet(capacity: values.count)!
    for value in values { objects.add(_bridgeAnythingToObjectiveC(value)) }
    return objects
}
