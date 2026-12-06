// SPDX-License-Identifier: MIT
@_exported import Foundation

public typealias NotificationCenter = NSNotificationCenter

#if canImport(_Concurrency)
import _Concurrency

@available(macOS 12.0, *)
extension NSNotificationCenter {
    @preconcurrency
    public func notifications(named name: NSNotification.Name,
                             object: (any AnyObject & Sendable)? = nil) -> Notifications {
        Notifications(center: self, name: name.rawValue, object: object)
    }

    @preconcurrency
    public func notifications(named name: Notification.Name,
                             object: (any AnyObject & Sendable)? = nil) -> Notifications {
        Notifications(center: self, name: name.rawValue, object: object)
    }

    public final class Notifications: AsyncSequence, @unchecked Sendable {
        public typealias Element = Notification
        public typealias AsyncIterator = Iterator

        private let center: NSNotificationCenter
        private let name: String
        private let object: AnyObject?

        fileprivate init(center: NSNotificationCenter, name: String, object: AnyObject?) {
            self.center = center
            self.name = name
            self.object = object
        }

        public __consuming func makeAsyncIterator() -> Iterator {
            Iterator(observation: NotificationStream(center: center, name: name, object: object))
        }

        public struct Iterator: AsyncIteratorProtocol {
            public typealias Element = Notification
            fileprivate let observation: NotificationStream

            public func next() async -> Notification? {
                var iterator = observation.stream.makeAsyncIterator()
                return await iterator.next()
            }
        }
    }
}

@available(macOS 12.0, *)
fileprivate final class NotificationStream: @unchecked Sendable {
    let stream: AsyncStream<Notification>
    private let center: NSNotificationCenter
    private let lock = NSLock()
    private var token: AnyObject?

    init(center: NSNotificationCenter, name: String, object: AnyObject?) {
        self.center = center
        let channel = AsyncStream<Notification>.makeStream(bufferingPolicy: .bufferingNewest(16))
        stream = channel.stream
        token = center.addObserver(forName: name, object: object, queue: nil) { incoming in
            if let incoming {
                channel.continuation.yield(Notification._unconditionallyBridgeFromObjectiveC(incoming))
            }
        }
        channel.continuation.onTermination = { [weak self] _ in self?.cancel() }
    }

    deinit { cancel() }

    private func cancel() {
        lock.lock()
        let observer = token
        token = nil
        lock.unlock()
        if let observer { center.removeObserver(observer) }
    }
}
#endif

#if canImport(Combine)
import Combine

@available(macOS 10.15, *)
extension NSNotificationCenter {
    public func publisher(for name: NSNotification.Name, object: AnyObject? = nil) -> Publisher {
        Publisher(center: self, name: name, object: object)
    }

    public func publisher(for name: Notification.Name, object: AnyObject? = nil) -> Publisher {
        publisher(for: NSNotification.Name(rawValue: name.rawValue), object: object)
    }

    public struct Publisher: Combine.Publisher, Equatable {
        public typealias Output = Notification
        public typealias Failure = Never

        public let center: NSNotificationCenter
        public let name: NSNotification.Name
        public let object: AnyObject?

        public init(center: NSNotificationCenter, name: NSNotification.Name, object: AnyObject? = nil) {
            self.center = center
            self.name = name
            self.object = object
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.center === rhs.center && lhs.name == rhs.name && lhs.object === rhs.object
        }

        public func receive<S: Subscriber>(subscriber: S) where S.Input == Notification, S.Failure == Never {
            let subscription = NotificationSubscription(center: center, name: name.rawValue, object: object,
                                                         downstream: subscriber)
            subscriber.receive(subscription: subscription)
        }
    }
}

@available(macOS 10.15, *)
private final class NotificationSubscription<Downstream: Subscriber>: Subscription
    where Downstream.Input == Notification, Downstream.Failure == Never {
    private let center: NSNotificationCenter
    private let lock = NSLock()
    private let delivery = NSRecursiveLock()
    private var observer: AnyObject?
    private var downstream: Downstream?
    private var demand: Subscribers.Demand = .none

    init(center: NSNotificationCenter, name: String, object: AnyObject?, downstream: Downstream) {
        self.center = center
        self.downstream = downstream
        observer = center.addObserver(forName: name, object: object, queue: nil) { [weak self] incoming in
            if let incoming { self?.receive(incoming) }
        }
    }

    deinit { cancel() }

    func request(_ additional: Subscribers.Demand) {
        lock.lock()
        if downstream != nil { demand += additional }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let token = observer
        observer = nil
        downstream = nil
        lock.unlock()
        if let token { center.removeObserver(token) }
    }

    private func receive(_ incoming: NSNotification) {
        delivery.lock()
        defer { delivery.unlock() }
        lock.lock()
        guard let downstream, demand > .none else {
            lock.unlock()
            return
        }
        demand -= .max(1)
        lock.unlock()
        let additional = downstream.receive(Notification._unconditionallyBridgeFromObjectiveC(incoming))
        lock.lock()
        if self.downstream != nil { demand += additional }
        lock.unlock()
    }
}
#endif
