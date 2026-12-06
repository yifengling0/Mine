// SPDX-License-Identifier: MIT -- NSTimer's Combine publisher, matching the
// reference Foundation overlay.
//
// `Timer.publish(every:on:in:)` is the documented way to turn a run-loop timer
// into a ConnectablePublisher; SwiftUI clients use it for periodic refresh.
// The timer itself is the real NSTimer that runs on the caller's run loop, and
// each subscriber owns an independent demand counter.

@_exported import Foundation

#if canImport(Combine)
import Combine

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSTimer {
    /// Returns a publisher that repeatedly emits the current date on the given
    /// interval.
    ///
    /// - Parameters:
    ///   - interval: The interval on which to publish events.
    ///   - tolerance: The allowed timing variance when emitting events. The
    ///     reference implementation ignores this value for scheduling, and so
    ///     does this one; it is still stored for inspection.
    ///   - runLoop: The run loop on which the timer runs.
    ///   - mode: The run loop mode in which the timer runs.
    ///   - options: Scheduler options passed to the timer.
    public static func publish(every interval: TimeInterval,
                               tolerance: TimeInterval? = nil,
                               on runLoop: NSRunLoop,
                               in mode: NSRunLoop.Mode,
                               options: NSRunLoop.SchedulerOptions? = nil) -> NSTimer.TimerPublisher {
        NSTimer.TimerPublisher(interval: interval, tolerance: tolerance, runLoop: runLoop,
                               mode: mode, options: options)
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSRunLoop: Combine.Scheduler {
    public struct SchedulerOptions: Sendable {
        public init() {}
    }

    public struct SchedulerTimeType: Strideable, Codable, Hashable, Sendable {
        public var date: Date

        public init(_ date: Date) { self.date = date }

        public func distance(to other: Self) -> Stride {
            Stride(other.date.timeIntervalSince(date))
        }

        public func advanced(by stride: Stride) -> Self {
            Self(date.addingTimeInterval(stride.timeInterval))
        }

        public struct Stride: ExpressibleByFloatLiteral, Comparable, SignedNumeric, Codable,
                              Combine.SchedulerTimeIntervalConvertible, Sendable {
            public typealias FloatLiteralType = TimeInterval
            public typealias IntegerLiteralType = TimeInterval
            public typealias Magnitude = TimeInterval

            public var magnitude: TimeInterval
            public var timeInterval: TimeInterval { magnitude }

            public init(_ timeInterval: TimeInterval) { magnitude = timeInterval }
            public init(integerLiteral value: TimeInterval) { self.init(value) }
            public init(floatLiteral value: TimeInterval) { self.init(value) }

            public init?<T: BinaryInteger>(exactly source: T) {
                guard let value = TimeInterval(exactly: source) else { return nil }
                self.init(value)
            }

            public static func < (lhs: Self, rhs: Self) -> Bool { lhs.timeInterval < rhs.timeInterval }
            public static func + (lhs: Self, rhs: Self) -> Self { Self(lhs.timeInterval + rhs.timeInterval) }
            public static func - (lhs: Self, rhs: Self) -> Self { Self(lhs.timeInterval - rhs.timeInterval) }
            public static func * (lhs: Self, rhs: Self) -> Self { Self(lhs.timeInterval * rhs.timeInterval) }
            public static func += (lhs: inout Self, rhs: Self) { lhs = lhs + rhs }
            public static func -= (lhs: inout Self, rhs: Self) { lhs = lhs - rhs }
            public static func *= (lhs: inout Self, rhs: Self) { lhs = lhs * rhs }
            public mutating func negate() { magnitude.negate() }
            public static prefix func - (value: Self) -> Self { Self(-value.timeInterval) }

            public static func seconds(_ value: Int) -> Self { Self(TimeInterval(value)) }
            public static func seconds(_ value: Double) -> Self { Self(value) }
            public static func milliseconds(_ value: Int) -> Self { Self(TimeInterval(value) / 1_000) }
            public static func microseconds(_ value: Int) -> Self { Self(TimeInterval(value) / 1_000_000) }
            public static func nanoseconds(_ value: Int) -> Self { Self(TimeInterval(value) / 1_000_000_000) }
        }
    }

    public var now: SchedulerTimeType { SchedulerTimeType(Date()) }
    public var minimumTolerance: SchedulerTimeType.Stride { .zero }

    public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        perform(action)
    }

    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride,
                         options: SchedulerOptions?, _ action: @escaping () -> Void) {
        _ = scheduleTimer(date, interval: 0, tolerance: tolerance, repeats: false, action: action)
    }

    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> any Combine.Cancellable {
        let timer = scheduleTimer(date, interval: interval.timeInterval, tolerance: tolerance,
                                  repeats: true, action: action)
        return AnyCancellable { timer?.invalidate() }
    }

    private func scheduleTimer(_ date: SchedulerTimeType, interval: TimeInterval,
                               tolerance: SchedulerTimeType.Stride, repeats: Bool,
                               action: @escaping () -> Void) -> NSTimer? {
        guard date.date.timeIntervalSinceReferenceDate.isFinite, interval.isFinite,
              let timer = NSTimer(fireDate: date.date._bridgeToObjectiveC(), interval: interval,
                                  repeats: repeats, block: { _ in action() }) else { return nil }
        timer.tolerance = tolerance.timeInterval
        add(timer, forMode: NSRunLoop.Mode(rawValue: "kCFRunLoopDefaultMode"))
        return timer
    }
}

@available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
extension NSTimer {
    /// A publisher that repeatedly emits the current date on a given interval.
    public final class TimerPublisher: Combine.ConnectablePublisher {
        public typealias Output = Date
        public typealias Failure = Never

        public let interval: TimeInterval
        public let tolerance: TimeInterval?
        public let runLoop: NSRunLoop
        public let mode: NSRunLoop.Mode
        public let options: NSRunLoop.SchedulerOptions?

        private let lock = NSRecursiveLock()
        private var sides: [CombineIdentifier: (Date) -> Void] = [:]

        public init(interval: TimeInterval, tolerance: TimeInterval? = nil,
                    runLoop: NSRunLoop, mode: NSRunLoop.Mode,
                    options: NSRunLoop.SchedulerOptions? = nil) {
            self.interval = interval
            self.tolerance = tolerance
            self.runLoop = runLoop
            self.mode = mode
            self.options = options
        }

        public func receive<S: Combine.Subscriber>(subscriber: S)
        where S.Input == Date, S.Failure == Never {
            let inner = Inner(publisher: self, downstream: subscriber)
            lock.lock()
            sides[inner.combineIdentifier] = inner.send
            lock.unlock()
            subscriber.receive(subscription: inner)
        }

        public func connect() -> any Combine.Cancellable {
            // A repeating block timer is the real timer this publisher owns.
            guard let timer = NSTimer(fireDate: Date(timeIntervalSinceNow: interval)._bridgeToObjectiveC(),
                                      interval: interval, repeats: true,
                                      block: { [weak self] _ in self?.fire() }) else {
                return AnyCancellable {}
            }
            timer.tolerance = tolerance ?? 0
            // The ObjC run-loop method takes the bridgeable String spelling.
            runLoop.add(timer, forMode: mode)
            return TimerCancellation(timer: timer, publisher: self)
        }

        fileprivate func fire() {
            lock.lock()
            let senders = Array(sides.values)
            lock.unlock()
            let now = Date()
            for send in senders {
                send(now)
            }
        }

        fileprivate func disconnectAll() {
            lock.lock()
            sides.removeAll()
            lock.unlock()
        }

        fileprivate func disconnect(_ identifier: CombineIdentifier) {
            lock.lock()
            sides[identifier] = nil
            lock.unlock()
        }
    }

    private final class TimerCancellation: Combine.Cancellable {
        private let timer: NSTimer
        private weak var publisher: NSTimer.TimerPublisher?

        init(timer: NSTimer, publisher: NSTimer.TimerPublisher) {
            self.timer = timer
            self.publisher = publisher
        }

        func cancel() {
            publisher?.disconnectAll()
            timer.invalidate()
        }
    }

    private final class Inner<S: Combine.Subscriber>: Combine.Subscription
    where S.Input == Date, S.Failure == Never {
        private let identifier = CombineIdentifier()
        private let lock = NSRecursiveLock()
        private var downstream: S?
        private var pending = Subscribers.Demand.none
        private weak var publisher: NSTimer.TimerPublisher?

        init(publisher: NSTimer.TimerPublisher, downstream: S) {
            self.publisher = publisher
            self.downstream = downstream
        }

        var combineIdentifier: CombineIdentifier { identifier }

        func request(_ demand: Subscribers.Demand) {
            lock.lock()
            guard downstream != nil else {
                lock.unlock()
                return
            }
            pending = pending + demand
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            downstream = nil
            publisher?.disconnect(identifier)
            lock.unlock()
        }

        func send(_ date: Date) {
            lock.lock()
            guard let downstream, pending != .none else {
                lock.unlock()
                return
            }
            pending = pending - .max(1)
            lock.unlock()
            let additional = downstream.receive(date)
            if additional != .none {
                lock.lock()
                pending = pending + additional
                lock.unlock()
            }
        }
    }
}
#endif
