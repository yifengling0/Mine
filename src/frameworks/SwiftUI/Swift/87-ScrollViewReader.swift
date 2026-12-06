// SPDX-License-Identifier: MIT
public import CoreGraphics

private final class ScrollPortReference {
    weak var port: MountedScrollView?
    init(_ port: MountedScrollView) { self.port = port }
}
final class ScrollReaderState: MountedLocation {
    private var ports: [ScrollPortReference] = []
    func detach() { ports.removeAll() }
    func add(_ port: MountedScrollView) {
        if !ports.contains(where: { $0.port === port }) { ports.append(ScrollPortReference(port)) }
    }
    func scroll(to id: AnyHashable, anchor: UnitPoint?) {
        for entry in ports where entry.port?.scroll(to: id, anchor: anchor) == true { return }
    }
}

public struct ScrollViewProxy {
    private let reader: ScrollReaderState
    fileprivate init(_ reader: ScrollReaderState) { self.reader = reader }
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        reader.scroll(to: AnyHashable(id), anchor: anchor)
    }
}

public struct ScrollViewReader<Content: View>: PrimitiveView {
    private var content: (ScrollViewProxy) -> Content
    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) { self.content = content }

    private nonisolated static func withContent<Output>(_ view: _GraphValue<Self>, inputs: _ViewInputs,
        _ body: (_GraphValue<Content>, _ViewInputs) -> Output) -> Output {
        let context = inputs.context
        context.active.insert(inputs.path)
        let key = inputs.path + "#scroll-reader"
        let reader: ScrollReaderState
        if let existing = context.locations[key] as? ScrollReaderState { reader = existing }
        else { reader = ScrollReaderState(); context.locations[key] = reader }
        reader.detach()
        let outer = context.scrollReader
        context.scrollReader = reader
        defer { context.scrollReader = outer }
        let childPath = inputs.path + "/reader-content"
        let value = MainActor.assumeIsolated { view.value.value.content(ScrollViewProxy(reader)) }
        return body(context.source(value, path: childPath), .init(context: context, path: childPath))
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        withContent(view, inputs: inputs) { Content._makeView(view: $0, inputs: $1) }
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        withContent(view, inputs: inputs.base) { Content._makeViewList(view: $0, inputs: .init(base: $1)) }
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        Content._viewListCount(inputs: inputs)
    }
}

private final class ExplicitViewIdentity<ID: Hashable>: MountedLocation {
    var id: ID
    var generation: UInt64 = 0
    init(_ id: ID) { self.id = id }
    func detach() {}
}

public struct IDView<Content: View, ID: Hashable>: PrimitiveView {
    let content: Content
    let id: ID

    private nonisolated static func child(_ value: Self, inputs: _ViewInputs) -> _ViewInputs {
        inputs.context.active.insert(inputs.path)
        let key = inputs.path + "#explicit-id"
        let identity: ExplicitViewIdentity<ID>
        if let old = inputs.context.locations[key] as? ExplicitViewIdentity<ID> {
            identity = old
            if identity.id != value.id { identity.id = value.id; identity.generation &+= 1 }
        } else {
            identity = ExplicitViewIdentity(value.id)
            inputs.context.locations[key] = identity
        }
        return .init(context: inputs.context, path: inputs.path + "/identified" + String(identity.generation))
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let result = Content._makeView(view: view[\.content], inputs: child(value, inputs: inputs))
        result.node.collectionIdentity = AnyHashable(value.id)
        return result
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let value = view.value.value
        let result = Content._makeViewList(view: view[\.content], inputs: .init(base: child(value, inputs: inputs.base)))
        for node in result.nodes { node.collectionIdentity = AnyHashable(value.id) }
        return result
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { Content._viewListCount(inputs: inputs) }
}

extension View {
    nonisolated public func id<ID: Hashable>(_ id: ID) -> some View { IDView(content: self, id: id) }
}

extension LayoutNode {
    func targetFrame(_ id: AnyHashable, origin: CGPoint = .zero) -> CGRect? {
        let rect = CGRectOffset(frame, origin.x, origin.y)
        if collectionIdentity == id { return rect }
        var hosted: CGRect?
        identifyPlatformViews?().forEach { view in
            if hosted == nil && view.identifier == id { hosted = view.boundingRect }
        }
        if let hosted { return CGRectOffset(hosted, rect.minX, rect.minY) }
        for child in children {
            if let result = child.targetFrame(id, origin: rect.origin) { return result }
        }
        if let estimated = lazyScrollTarget?(id) { return CGRectOffset(estimated, rect.minX, rect.minY) }
        return nil
    }
}
