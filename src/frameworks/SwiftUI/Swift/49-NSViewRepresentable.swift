// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
package import OpenAttributeGraphShims

public struct _ProposedSize {
    public var width, height: CGFloat?
    public init(width: CGFloat?, height: CGFloat?) {
        self.width = width
        self.height = height
    }
}

public struct _LayoutTraits {
    public var minimumSize: CGSize = .zero
    public var idealSize: CGSize = .zero
    public var maximumSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    public init() {}
}

public struct _IdentifiedViewProxy {
    public var identifier: AnyHashable
    public let boundingRect: CGRect
}

public enum _IdentifiedViewTree {
    case empty
    case proxy(_IdentifiedViewProxy)
    case array([_IdentifiedViewTree])

    public func forEach(_ body: (_IdentifiedViewProxy) -> Void) {
        switch self {
        case .empty: break
        case let .proxy(proxy): body(proxy)
        case let .array(children):
            for child in children { child.forEach(body) }
        }
    }
}

public struct _IdentifiedViewsKey: PreferenceKey {
    public static let defaultValue = _IdentifiedViewTree.empty

    public static func reduce(value: inout _IdentifiedViewTree, nextValue: () -> _IdentifiedViewTree) {
        let next = nextValue()
        if case .empty = value {
            value = next
        } else if case .empty = next {
            return
        } else if case let .array(children) = value {
            value = .array(children + [next])
        } else {
            value = .array([value, next])
        }
    }
}

@MainActor
func identifyHostedViews(_ root: NSView) -> _IdentifiedViewTree {
    func identify(_ view: NSView) -> _IdentifiedViewTree {
        var result = _IdentifiedViewTree.empty
        if let identifier = view.identifier {
            var bounds = view.convert(view.bounds, to: root)
            bounds.origin.x -= root.bounds.minX
            bounds.origin.y = _cocoaBoolValue(root.isFlipped)
                ? bounds.minY - root.bounds.minY : root.bounds.maxY - bounds.maxY
            result = .proxy(.init(identifier: AnyHashable(identifier), boundingRect: bounds))
        }
        for case let child as NSView in view.subviews ?? [] {
            _IdentifiedViewsKey.reduce(value: &result) { identify(child) }
        }
        return result
    }
    return identify(root)
}

public struct _PlatformViewRepresentableLayoutOptions: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
}

@MainActor @preconcurrency
public protocol NSViewRepresentable: View where Body == Never {
    associatedtype NSViewType: NSView
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ nsView: NSViewType, context: Context)
    func _resetNSView(_ nsView: NSViewType, coordinator: Coordinator, destroy: () -> Void)
    static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator)
    associatedtype Coordinator = Void
    func makeCoordinator() -> Coordinator
    func _identifiedViewTree(in nsView: NSViewType) -> _IdentifiedViewTree
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize?
    func _overrideSizeThatFits(_ size: inout CGSize, in proposal: _ProposedSize, nsView: NSViewType)
    func _overrideLayoutTraits(_ traits: inout _LayoutTraits, for nsView: NSViewType)
    static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs)
    static var _invalidatesSizeOnConstraintChanges: Bool { get }
    static func _layoutOptions(_ provider: NSViewType) -> LayoutOptions

    typealias Context = NSViewRepresentableContext<Self>
    typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

@MainActor @preconcurrency
public struct NSViewRepresentableContext<View: NSViewRepresentable> {
    public let coordinator: View.Coordinator
    public let transaction: Transaction
    public let environment: EnvironmentValues
}

extension NSViewRepresentable where Coordinator == Void {
    public func makeCoordinator() -> Coordinator { () }
}

extension NSViewRepresentable {
    public var body: Never { preconditionFailure("NSViewRepresentable is a primitive view") }
    public func _resetNSView(_ nsView: NSViewType, coordinator: Coordinator, destroy: () -> Void) { destroy() }
    public static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator) {}
    public func _identifiedViewTree(in nsView: NSViewType) -> _IdentifiedViewTree {
        identifyHostedViews(nsView)
    }
    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? { nil }
    public func _overrideSizeThatFits(_ size: inout CGSize, in proposal: _ProposedSize, nsView: NSViewType) {}
    public func _overrideLayoutTraits(_ traits: inout _LayoutTraits, for nsView: NSViewType) {}
    public static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs) {}
    public static var _invalidatesSizeOnConstraintChanges: Bool { true }
    public static func _layoutOptions(_ provider: NSViewType) -> LayoutOptions { .init(rawValue: 1) }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        var value = view.value.value
        inputs.context.mount(&value, container: view, path: inputs.path)
        return MainActor.assumeIsolated {
            var inputs = inputs
            _modifyBridgedViewInputs(&inputs)
            let key = inputs.path + "/appkit:" + String(reflecting: Self.self)
            let context = inputs.context
            context.active.insert(key)
            let mounted: RepresentedView<Self>
            if let previous = context.records[key] as? RepresentedView<Self> {
                mounted = previous
            } else {
                mounted = RepresentedView(value, context: context)
                context.records[key] = mounted
            }
            let configuration = mounted.configure(value, context: context)
            let node = LayoutNode(.platform(mounted.view, { proposal in
                MainActor.assumeIsolated { mounted.measure(value, proposal: proposal, context: configuration) }
            }))
            node.identifyPlatformViews = { MainActor.assumeIsolated { value._identifiedViewTree(in: mounted.view) } }
            return _ViewOutputs(node)
        }
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .init(nodes: [_makeView(view: view, inputs: inputs.base).node])
    }
}

private final class RepresentedView<Value: NSViewRepresentable>: MountedRecord {
    let subgraph: Subgraph
    let coordinator: Value.Coordinator
    let view: Value.NSViewType
    private var valid = true

    @MainActor init(_ value: Value, context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        coordinator = value.makeCoordinator()
        view = value.makeNSView(context: .init(coordinator: coordinator,
            transaction: .current, environment: context.environment))
    }

    @MainActor func configure(_ value: Value, context: HostingContext) -> Value.Context {
        var transaction = Transaction.current
        if let animation = context.animation { transaction.animation = animation }
        let configuration = Value.Context(coordinator: coordinator, transaction: transaction,
                                          environment: context.environment)
        value.updateNSView(view, context: configuration)
        return configuration
    }

    @MainActor func measure(_ value: Value, proposal: ProposedViewSize, context: Value.Context) -> CGSize {
        if let size = value.sizeThatFits(proposal, nsView: view, context: context) { return size }
        let fitting = view.fittingSize
        var traits = _LayoutTraits()
        traits.idealSize = CGSize(width: max(fitting.width, 0), height: max(fitting.height, 0))
        value._overrideLayoutTraits(&traits, for: view)
        var size = proposal.replacingUnspecifiedDimensions(by: traits.idealSize)
        size.width = max(traits.minimumSize.width, min(traits.maximumSize.width, size.width))
        size.height = max(traits.minimumSize.height, min(traits.maximumSize.height, size.height))
        value._overrideSizeThatFits(&size, in: .init(width: proposal.width, height: proposal.height), nsView: view)
        return size
    }

    func invalidate() {
        guard valid else { return }
        valid = false
        MainActor.assumeIsolated {
            Value.dismantleNSView(view, coordinator: coordinator)
            view.removeFromSuperview()
        }
        subgraph.invalidate()
    }

    deinit {
        if valid {
            let view = view, coordinator = coordinator
            MainActor.assumeIsolated {
                Value.dismantleNSView(view, coordinator: coordinator)
                view.removeFromSuperview()
            }
        }
    }
}
