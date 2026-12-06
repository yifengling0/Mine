// SPDX-License-Identifier: MIT
import AppKit
import CoreGraphics
import OpenAttributeGraphShims

public struct HSplitView<Content: View>: PrimitiveView {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        mountSplitView(view[\.content], axis: .horizontal, inputs: inputs)
    }
}

public struct VSplitView<Content: View>: PrimitiveView {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        mountSplitView(view[\.content], axis: .vertical, inputs: inputs)
    }
}

private func mountSplitView<Content: View>(_ content: _GraphValue<Content>, axis: Axis,
    inputs: _ViewInputs) -> _ViewOutputs {
    let context = inputs.context
    let path = inputs.path + "/split-view"
    context.active.insert(path)
    let mounted: MountedSplitView
    if let existing = context.records[path] as? MountedSplitView {
        mounted = existing
    } else {
        mounted = MountedSplitView(context: context, axis: axis)
        context.records[path] = mounted
    }
    let panes = Content._makeViewList(view: content, inputs: .init(base:
        .init(context: context, path: path + "/panes"))).nodes
    return .init(mounted.node(panes, direction: context.environment.layoutDirection))
}

private struct SplitPane: PrimitiveView {
    let node: LayoutNode

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(view.value.value.node)
    }
}

private final class MountedSplitView: MountedRecord {
    let subgraph: Subgraph
    private let view = NSSplitView(frame: .zero)!
    private let axis: Axis
    private var panes: [MineViewHost<SplitPane>] = []

    init(context: HostingContext, axis: Axis) {
        subgraph = Subgraph(graph: context.graph)
        self.axis = axis
        view.isVertical = _cocoaBool(axis == .horizontal)
        view.dividerStyle = NSSplitViewDividerStyleThin
    }

    func node(_ children: [LayoutNode], direction: LayoutDirection) -> LayoutNode {
        let ordered = axis == .horizontal && direction == .rightToLeft ? Array(children.reversed()) : children
        while panes.count > ordered.count {
            panes.removeLast().nsView.removeFromSuperview()
        }
        for (index, child) in ordered.enumerated() {
            let root = SplitPane(node: child)
            if index < panes.count {
                panes[index].rootView = root
            } else {
                let host = MineViewHost(rootView: root)
                panes.append(host)
                view.addArrangedSubview(host.nsView)
            }
            if panes[index].environment.layoutDirection != direction {
                panes[index].environment.layoutDirection = direction
            }
        }
        let output = LayoutNode(.platform(view, { [self] proposal in
            let idealSizes = ordered.map { child in
                child.measure(width: axis == .vertical ? proposal.width : nil,
                              height: axis == .horizontal ? proposal.height : nil, direction: direction)
            }
            let spacing = CGFloat(max(0, ordered.count - 1)) * view.dividerThickness
            let ideal: CGSize
            if axis == .horizontal {
                ideal = CGSize(width: idealSizes.map(\.width).reduce(spacing, +),
                               height: idealSizes.map(\.height).max() ?? 0)
            } else {
                ideal = CGSize(width: idealSizes.map(\.width).max() ?? 0,
                               height: idealSizes.map(\.height).reduce(spacing, +))
            }
            return proposal.replacingUnspecifiedDimensions(by: ideal)
        }))
        output.hostedSubhost = HostedSubhost(
            frames: { [self] origin in
                panes.flatMap { pane in
                    let frame = pane.nsView.frame
                    return pane.frameSnapshot(width: frame.width, height: frame.height).map {
                        MineHostingFrame(kind: $0.kind, text: $0.text,
                            rect: $0.rect.offsetBy(dx: origin.x + frame.minX, dy: origin.y + frame.minY))
                    }
                }
            },
            mouse: { [self] point, phase, modifiers, clickCount in
                let local = CGPoint(x: point.x - view.frame.minX, y: point.y - view.frame.minY)
                guard let pane = panes.first(where: { $0.nsView.frame.contains(local) }) else { return }
                let frame = pane.nsView.frame
                pane.mouse(x: local.x - frame.minX, y: local.y - frame.minY, phase: phase,
                           modifiers: modifiers, clickCount: clickCount)
            },
            menu: { [self] point, rect in
                let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
                guard let pane = panes.first(where: { $0.nsView.frame.contains(local) }) else { return nil }
                let frame = pane.nsView.frame
                return pane.contextMenu(at: CGPoint(x: local.x - frame.minX, y: local.y - frame.minY))
            })
        return output
    }

    func invalidate() {
        view.removeFromSuperview()
        panes.removeAll()
        subgraph.invalidate()
    }
}
