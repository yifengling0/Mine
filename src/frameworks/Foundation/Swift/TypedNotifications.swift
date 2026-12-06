// SPDX-License-Identifier: MIT
@_exported import Foundation

#if canImport(_Concurrency)
import _Concurrency

@_silgen_name("objc_getAssociatedObject")
private func notificationAssociation(_ object: UnsafeRawPointer, _ key: UnsafeRawPointer) -> UnsafeRawPointer?
@_silgen_name("objc_setAssociatedObject")
private func setNotificationAssociation(_ object: UnsafeRawPointer, _ key: UnsafeRawPointer,
                                        _ value: UnsafeRawPointer, _ policy: UInt)
@_silgen_name("pthread_main_np")
private func notificationIsOnMainThread() -> Int32
@_silgen_name("pthread_self")
private func notificationCurrentThread() -> UInt

private let typedNotificationKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))

private final class TypedNotificationPayload: NSObject {
    let value: Any
    private let lock = NSLock()
    private var postingThread: UInt?

    init(_ value: Any, postedOnMainActor: Bool) {
        self.value = value
        postingThread = postedOnMainActor ? notificationCurrentThread() : nil
        super.init()
    }

    var isPostingFromCurrentMainActor: Bool {
        lock.lock()
        defer { lock.unlock() }
        return postingThread == notificationCurrentThread()
    }

    func didPost() {
        lock.lock()
        postingThread = nil
        lock.unlock()
    }
}

@available(macOS 26.0, *)
extension NSNotificationCenter {
    public protocol AsyncMessage: Sendable {
        associatedtype Subject
        static var name: Notification.Name { get }
        static func makeMessage(_ notification: Notification) -> Self?
        static func makeNotification(_ message: Self) -> Notification
    }

    public protocol MainActorMessage {
        associatedtype Subject
        static var name: Notification.Name { get }
        @MainActor static func makeMessage(_ notification: Notification) -> Self?
        @MainActor static func makeNotification(_ message: Self) -> Notification
    }

    public protocol MessageIdentifier {
        associatedtype MessageType
    }

    public struct BaseMessageIdentifier<MessageType>: MessageIdentifier, Sendable {
        public init() where MessageType: MainActorMessage {}
        public init() where MessageType: AsyncMessage {}
    }

    public struct ObservationToken: Hashable, Sendable {
        private let observation: TypedNotificationObservation

        fileprivate init(_ observation: TypedNotificationObservation) { self.observation = observation }
        public static func == (a: Self, b: Self) -> Bool { a.observation === b.observation }
        public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(observation)) }

        fileprivate func remove(from center: NSNotificationCenter) {
            if observation.center === center { observation.cancel() }
        }
    }

    public func removeObserver(_ token: ObservationToken) {
        token.remove(from: self)
    }

    public func addObserver<Identifier, Message>(of subject: Message.Subject, for identifier: Identifier,
        using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken
    where Identifier: MessageIdentifier, Message: AsyncMessage, Message == Identifier.MessageType,
          Message.Subject: AnyObject {
        observeAsyncMessage(Message.self, object: subject, using: observer)
    }

    public func addObserver<Identifier, Message>(of subject: Message.Subject.Type, for identifier: Identifier,
        using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken
    where Identifier: MessageIdentifier, Message: AsyncMessage, Message == Identifier.MessageType {
        observeAsyncMessage(Message.self, object: nil, using: observer)
    }

    public func addObserver<Message>(of subject: Message.Subject? = nil, for messageType: Message.Type,
        using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken
    where Message: AsyncMessage, Message.Subject: AnyObject {
        observeAsyncMessage(messageType, object: subject, using: observer)
    }

    private func observeAsyncMessage<Message: AsyncMessage>(_ message: Message.Type, object: AnyObject?,
        using observer: @escaping @Sendable (Message) async -> Void) -> ObservationToken {
        let channel = AsyncStream<Message>.makeStream()
        let task = Task {
            for await message in channel.stream {
                if Task.isCancelled { break }
                await observer(message)
            }
        }
        let native = addObserver(forName: Message.name.rawValue, object: object, queue: nil) { incoming in
            guard let incoming else { return }
            let value = (Self.typedPayload(in: incoming)?.value as? Message) ??
                Message.makeMessage(Notification._unconditionallyBridgeFromObjectiveC(incoming))
            if let value { channel.continuation.yield(value) }
        }
        return ObservationToken(TypedNotificationObservation(center: self, native: native) {
            channel.continuation.finish()
            task.cancel()
        })
    }

    public func addObserver<Identifier, Message>(of subject: Message.Subject, for identifier: Identifier,
        using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken
    where Identifier: MessageIdentifier, Message: MainActorMessage, Message == Identifier.MessageType,
          Message.Subject: AnyObject {
        observeMainActorMessage(Message.self, object: subject, using: observer)
    }

    public func addObserver<Identifier, Message>(of subject: Message.Subject.Type, for identifier: Identifier,
        using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken
    where Identifier: MessageIdentifier, Message: MainActorMessage, Message == Identifier.MessageType {
        observeMainActorMessage(Message.self, object: nil, using: observer)
    }

    public func addObserver<Message>(of subject: Message.Subject? = nil, for messageType: Message.Type,
        using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken
    where Message: MainActorMessage, Message.Subject: AnyObject {
        observeMainActorMessage(messageType, object: subject, using: observer)
    }

    private func observeMainActorMessage<Message: MainActorMessage>(_ message: Message.Type, object: AnyObject?,
        using observer: @escaping @MainActor (Message) -> Void) -> ObservationToken {
        let observation = TypedNotificationObservation(center: self)
        let native = addObserver(forName: Message.name.rawValue, object: object, queue: nil) { [weak observation] incoming in
            guard let incoming, let observation else { return }
            let payload = Self.typedPayload(in: incoming)
            let deliver: @MainActor () -> Void = {
                guard observation.isActive else { return }
                let value = (payload?.value as? Message) ??
                    Message.makeMessage(Notification._unconditionallyBridgeFromObjectiveC(incoming))
                if let value { observer(value) }
            }
            if payload?.isPostingFromCurrentMainActor == true || notificationIsOnMainThread() != 0 {
                MainActor.assumeIsolated(deliver)
            } else {
                Task { @MainActor in deliver() }
            }
        }
        observation.install(native)
        return ObservationToken(observation)
    }

    public func post<Message>(_ message: Message) where Message: AsyncMessage {
        postTypedValue(message, as: Message.makeNotification(message), named: Message.name, subject: nil)
    }

    public func post<Message>(_ message: Message, subject: Message.Subject)
    where Message: AsyncMessage, Message.Subject: AnyObject {
        postTypedValue(message, as: Message.makeNotification(message), named: Message.name, subject: subject)
    }

    @MainActor public func post<Message>(_ message: Message) where Message: MainActorMessage {
        postTypedValue(message, as: Message.makeNotification(message), named: Message.name,
                       subject: nil, postedOnMainActor: true)
    }

    @MainActor public func post<Message>(_ message: Message, subject: Message.Subject)
    where Message: MainActorMessage, Message.Subject: AnyObject {
        postTypedValue(message, as: Message.makeNotification(message), named: Message.name,
                       subject: subject, postedOnMainActor: true)
    }

    private func postTypedValue<Message>(_ message: Message, as legacy: Notification,
        named name: Notification.Name, subject: AnyObject?, postedOnMainActor: Bool = false) {
        var notification = legacy
        notification.name = name
        if let subject { notification.object = subject }
        let note = notification._bridgeToObjectiveC()
        let payload = TypedNotificationPayload(message, postedOnMainActor: postedOnMainActor)
        setNotificationAssociation(Unmanaged.passUnretained(note).toOpaque(), typedNotificationKey,
                                   Unmanaged.passUnretained(payload).toOpaque(), 1)
        defer { payload.didPost() }
        post(note)
    }

    private static func typedPayload(in note: NSNotification) -> TypedNotificationPayload? {
        withExtendedLifetime(note) {
            guard let pointer = notificationAssociation(Unmanaged.passUnretained(note).toOpaque(),
                                                        typedNotificationKey) else { return nil }
            return Unmanaged<TypedNotificationPayload>.fromOpaque(pointer).takeUnretainedValue()
        }
    }
}

private final class TypedNotificationObservation: @unchecked Sendable {
    weak var center: NSNotificationCenter?
    private let lock = NSLock()
    private var native: AnyObject?
    private var active = true
    private let cancelDelivery: (() -> Void)?

    init(center: NSNotificationCenter, native: AnyObject? = nil, cancelDelivery: (() -> Void)? = nil) {
        self.center = center
        self.native = native
        self.cancelDelivery = cancelDelivery
    }

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    func install(_ token: AnyObject?) {
        lock.lock()
        native = token
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let wasActive = active
        active = false
        let token = native
        native = nil
        lock.unlock()
        if let token { center?.removeObserver(token) }
        if wasActive { cancelDelivery?() }
    }

    deinit { cancel() }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.AsyncMessage {
    public static var name: Notification.Name { .init(String(reflecting: Self.self)) }
    public static func makeMessage(_ notification: Notification) -> Self? { nil }
    public static func makeNotification(_ message: Self) -> Notification { Notification(name: name) }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.MainActorMessage {
    public static var name: Notification.Name { .init(String(reflecting: Self.self)) }
    @MainActor public static func makeMessage(_ notification: Notification) -> Self? { nil }
    @MainActor public static func makeNotification(_ message: Self) -> Notification { Notification(name: name) }
}

@available(macOS 26.0, *)
extension NSMetadataQuery {
    public struct DidStartGatheringMessage: NSNotificationCenter.AsyncMessage {
        public typealias Subject = NSMetadataQuery
        public static var name: Notification.Name { .init("NSMetadataQueryDidStartGatheringNotification") }
        public init() {}
        public static func makeMessage(_ notification: Notification) -> Self? {
            notification.name == name ? Self() : nil
        }
    }

    public struct DidFinishGatheringMessage: NSNotificationCenter.AsyncMessage {
        public typealias Subject = NSMetadataQuery
        public static var name: Notification.Name { .init("NSMetadataQueryDidFinishGatheringNotification") }
        public init() {}
        public static func makeMessage(_ notification: Notification) -> Self? {
            notification.name == name ? Self() : nil
        }
    }
}

@available(macOS 26.0, *)
extension NSUserDefaults {
    public struct DidChangeMessage: NSNotificationCenter.AsyncMessage {
        public typealias Subject = NSUserDefaults
        public static var name: Notification.Name { .init("NSUserDefaultsDidChangeNotification") }
        public init() {}
        public static func makeMessage(_ notification: Notification) -> Self? {
            notification.name == name ? Self() : nil
        }
    }
}

@available(macOS 26.0, *)
extension NSFileManager {
    public struct UbiquityIdentityDidChangeMessage: NSNotificationCenter.MainActorMessage, Sendable {
        public typealias Subject = NSFileManager
        public static var name: Notification.Name { .init("NSUbiquityIdentityDidChangeNotification") }
        public init() {}
        @MainActor public static func makeMessage(_ notification: Notification) -> Self? {
            notification.name == name ? Self() : nil
        }
    }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.MessageIdentifier where Self == NSNotificationCenter.BaseMessageIdentifier<NSMetadataQuery.DidStartGatheringMessage> {
    public static var didStartGathering: Self { .init() }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.MessageIdentifier where Self == NSNotificationCenter.BaseMessageIdentifier<NSMetadataQuery.DidFinishGatheringMessage> {
    public static var didFinishGathering: Self { .init() }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.MessageIdentifier where Self == NSNotificationCenter.BaseMessageIdentifier<NSUserDefaults.DidChangeMessage> {
    public static var didChange: Self { .init() }
}

@available(macOS 26.0, *)
extension NSNotificationCenter.MessageIdentifier where Self == NSNotificationCenter.BaseMessageIdentifier<NSFileManager.UbiquityIdentityDidChangeMessage> {
    public static var ubiquityIdentityDidChange: Self { .init() }
}
#endif
