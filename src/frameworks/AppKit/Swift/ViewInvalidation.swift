// SPDX-License-Identifier: MIT
import Foundation

@available(macOS 12, *)
public protocol NSViewInvalidating {
    func invalidate(view: NSView)
}

@available(macOS 12, *)
extension NSView {
    public enum Invalidations {
        public struct Display: NSViewInvalidating {
            public init() {}
            public func invalidate(view: NSView) { view.needsDisplay = true }
        }

        public struct Layout: NSViewInvalidating {
            public init() {}
            public func invalidate(view: NSView) { view.needsLayout = true }
        }

        public struct Constraints: NSViewInvalidating {
            public init() {}
            public func invalidate(view: NSView) { view.needsUpdateConstraints = true }
        }

        public struct IntrinsicContentSize: NSViewInvalidating {
            public init() {}
            public func invalidate(view: NSView) { view.invalidateIntrinsicContentSize() }
        }

        public struct RestorableState: NSViewInvalidating {
            public init() {}
            public func invalidate(view: NSView) { view.window?.invalidateRestorableState() }
        }

        public struct Tuple<First: NSViewInvalidating, Second: NSViewInvalidating>: NSViewInvalidating {
            private let first: First
            private let second: Second

            public init(_ first: First, _ second: Second) {
                self.first = first
                self.second = second
            }

            public func invalidate(view: NSView) {
                first.invalidate(view: view)
                second.invalidate(view: view)
            }
        }
    }

    @propertyWrapper
    public struct Invalidating<Value: Equatable, InvalidationType: NSViewInvalidating> {
        private var value: Value
        private let invalidation: InvalidationType

        @available(*, unavailable, message: "@NSView.Invalidating can only be used on subclasses of NSView")
        public var wrappedValue: Value {
            get { fatalError("A view is required to access this property wrapper") }
            set { fatalError("A view is required to access this property wrapper") }
        }

        public init(wrappedValue: Value, _ invalidation: InvalidationType) {
            value = wrappedValue
            self.invalidation = invalidation
        }

        public static subscript<EnclosingSelf: NSView>(
            _enclosingInstance view: EnclosingSelf,
            wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
            storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Self>
        ) -> Value {
            get { view[keyPath: storageKeyPath].value }
            set {
                let previous = view[keyPath: storageKeyPath]
                guard previous.value != newValue else { return }
                view[keyPath: storageKeyPath].value = newValue
                previous.invalidation.invalidate(view: view)
            }
        }
    }
}

@available(macOS 12, *)
extension NSViewInvalidating where Self == NSView.Invalidations.Display {
    @_alwaysEmitIntoClient public static var display: Self { .init() }
}

@available(macOS 12, *)
extension NSViewInvalidating where Self == NSView.Invalidations.Layout {
    @_alwaysEmitIntoClient public static var layout: Self { .init() }
}

@available(macOS 12, *)
extension NSViewInvalidating where Self == NSView.Invalidations.Constraints {
    @_alwaysEmitIntoClient public static var constraints: Self { .init() }
}

@available(macOS 12, *)
extension NSViewInvalidating where Self == NSView.Invalidations.IntrinsicContentSize {
    @_alwaysEmitIntoClient public static var intrinsicContentSize: Self { .init() }
}

@available(macOS 12, *)
extension NSViewInvalidating where Self == NSView.Invalidations.RestorableState {
    @_alwaysEmitIntoClient public static var restorableState: Self { .init() }
}

@available(macOS 12, *)
extension NSView.Invalidating {
    public init<A: NSViewInvalidating, B: NSViewInvalidating>(
        wrappedValue: Value, _ a: A, _ b: B
    ) where InvalidationType == NSView.Invalidations.Tuple<A, B> {
        self.init(wrappedValue: wrappedValue, .init(a, b))
    }

    public init<A: NSViewInvalidating, B: NSViewInvalidating, C: NSViewInvalidating>(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, C> {
        self.init(wrappedValue: wrappedValue, .init(.init(a, b), c))
    }

    public init<A: NSViewInvalidating, B: NSViewInvalidating, C: NSViewInvalidating, D: NSViewInvalidating>(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>> {
        self.init(wrappedValue: wrappedValue, .init(.init(a, b), .init(c, d)))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, E> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(a, b), .init(c, d)), e))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating,
        F: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, NSView.Invalidations.Tuple<E, F>> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(a, b), .init(c, d)), .init(e, f)))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating,
        F: NSViewInvalidating,
        G: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<E, F>, G>> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(a, b), .init(c, d)), .init(.init(e, f), g)))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating,
        F: NSViewInvalidating,
        G: NSViewInvalidating,
        H: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<E, F>, NSView.Invalidations.Tuple<G, H>>> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(a, b), .init(c, d)), .init(.init(e, f), .init(g, h))))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating,
        F: NSViewInvalidating,
        G: NSViewInvalidating,
        H: NSViewInvalidating,
        I: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H, _ i: I
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<E, F>, NSView.Invalidations.Tuple<G, H>>>, I> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(.init(a, b), .init(c, d)), .init(.init(e, f), .init(g, h))), i))
    }

    public init<
        A: NSViewInvalidating,
        B: NSViewInvalidating,
        C: NSViewInvalidating,
        D: NSViewInvalidating,
        E: NSViewInvalidating,
        F: NSViewInvalidating,
        G: NSViewInvalidating,
        H: NSViewInvalidating,
        I: NSViewInvalidating,
        J: NSViewInvalidating
    >(
        wrappedValue: Value, _ a: A, _ b: B, _ c: C, _ d: D, _ e: E, _ f: F, _ g: G, _ h: H, _ i: I, _ j: J
    ) where InvalidationType == NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<A, B>, NSView.Invalidations.Tuple<C, D>>, NSView.Invalidations.Tuple<NSView.Invalidations.Tuple<E, F>, NSView.Invalidations.Tuple<G, H>>>, NSView.Invalidations.Tuple<I, J>> {
        self.init(wrappedValue: wrappedValue, .init(.init(.init(.init(a, b), .init(c, d)), .init(.init(e, f), .init(g, h))), .init(i, j)))
    }
}
