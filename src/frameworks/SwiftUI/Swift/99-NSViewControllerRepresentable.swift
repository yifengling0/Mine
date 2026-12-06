// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
package import OpenAttributeGraphShims

@MainActor @preconcurrency
public protocol NSViewControllerRepresentable: View where Body == Never {
    associatedtype NSViewControllerType: NSViewController
    func makeNSViewController(context: Context) -> NSViewControllerType
    func updateNSViewController(_ nsViewController: NSViewControllerType, context: Context)
    static func dismantleNSViewController(_ nsViewController: NSViewControllerType, coordinator: Coordinator)
    associatedtype Coordinator = Void
    func makeCoordinator() -> Coordinator
    func _identifiedViewTree(in nsViewController: NSViewControllerType) -> _IdentifiedViewTree
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: NSViewControllerType, context: Context) -> CGSize?
    static var _invalidatesSizeOnConstraintChanges: Bool { get }
    static func _layoutOptions(_ provider: NSViewControllerType) -> LayoutOptions

    typealias Context = NSViewControllerRepresentableContext<Self>
    typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}

@MainActor @preconcurrency
public struct NSViewControllerRepresentableContext<ViewController: NSViewControllerRepresentable> {
    public let coordinator: ViewController.Coordinator
    public let transaction: Transaction
    public let environment: EnvironmentValues
}

extension NSViewControllerRepresentable where Coordinator == Void {
    public func makeCoordinator() -> Void {}
}

extension NSViewControllerRepresentable {
    public var body: Never { preconditionFailure("NSViewControllerRepresentable is a primitive view") }
    public static func dismantleNSViewController(_ nsViewController: NSViewControllerType, coordinator: Coordinator) {}
    public func _identifiedViewTree(in nsViewController: NSViewControllerType) -> _IdentifiedViewTree {
        nsViewController.view.map(identifyHostedViews) ?? .empty
    }
    public func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: NSViewControllerType, context: Context) -> CGSize? { nil }
    public static var _invalidatesSizeOnConstraintChanges: Bool { true }
    public static func _layoutOptions(_ provider: NSViewControllerType) -> LayoutOptions { .init(rawValue: 1) }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        var value = view.value.value
        let context = inputs.context
        context.mount(&value, container: view, path: inputs.path)
        return MainActor.assumeIsolated {
            let key = inputs.path + "/controller:" + String(reflecting: Self.self)
            context.active.insert(key)
            var transaction = Transaction.current
            if let animation = context.animation { transaction.animation = animation }
            let mount: RepresentedController<Self>
            if let existing = context.records[key] as? RepresentedController<Self> {
                mount = existing
            } else {
                mount = RepresentedController(value, environment: context.environment,
                                              transaction: transaction, context: context)
                context.records[key] = mount
            }
            let configuration = Context(coordinator: mount.coordinator, transaction: transaction,
                                        environment: context.environment)
            value.updateNSViewController(mount.controller, context: configuration)
            let view = mount.controller.view!
            let node = LayoutNode(.platform(view, { proposal in
                MainActor.assumeIsolated {
                    if let size = value.sizeThatFits(proposal, nsViewController: mount.controller, context: configuration) {
                        return size
                    }
                    let fitting = view.fittingSize
                    return proposal.replacingUnspecifiedDimensions(by: CGSize(width: max(0, fitting.width),
                                                                              height: max(0, fitting.height)))
                }
            }))
            node.placeInHost = { host, _ in MainActor.assumeIsolated { mount.attach(to: host) } }
            node.identifyPlatformViews = { MainActor.assumeIsolated { value._identifiedViewTree(in: mount.controller) } }
            return _ViewOutputs(node)
        }
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .init(nodes: [_makeView(view: view, inputs: inputs.base).node])
    }
}

private final class RepresentedController<Value: NSViewControllerRepresentable>: MountedRecord {
    let subgraph: Subgraph
    let controller: Value.NSViewControllerType
    let coordinator: Value.Coordinator
    private var valid = true

    @MainActor init(_ value: Value, environment: EnvironmentValues, transaction: Transaction, context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        coordinator = value.makeCoordinator()
        controller = value.makeNSViewController(context: .init(coordinator: coordinator, transaction: transaction,
                                                               environment: environment))
    }

    @MainActor func attach(to host: NSView) {
        var responder = host.next
        while let current = responder, !(current is NSViewController) { responder = current.next }
        let parent = responder as? NSViewController
        guard parent !== controller, controller.parent !== parent else { return }
        controller.removeFromParentViewController()
        parent?.addChildViewController(controller)
    }

    func invalidate() {
        guard valid else { return }
        valid = false
        Self.dismantle(controller, coordinator: coordinator)
        subgraph.invalidate()
    }

    private static func dismantle(_ controller: Value.NSViewControllerType, coordinator: Value.Coordinator) {
        MainActor.assumeIsolated {
            Value.dismantleNSViewController(controller, coordinator: coordinator)
            controller.view?.removeFromSuperview()
            controller.removeFromParentViewController()
        }
    }

    deinit {
        if valid { Self.dismantle(controller, coordinator: coordinator) }
    }
}
