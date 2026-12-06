// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

private final class ContextMenuAction: NSObject {
    let perform: () -> Void
    init(_ action: @escaping () -> Void) { perform = action }
    @objc func choose(_ sender: AnyObject?) { perform() }
}
private struct ContextMenuView<Content: View, Items: View>: PrimitiveView {
    var content: Content
    var items: Items
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let child = Content._makeView(view: view[\.content], inputs:
            .init(context: inputs.context, path: inputs.path + "/menu-content")).node
        let entries = Items._makeViewList(view: view[\.items], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/menu-items"))).nodes
        let node = LayoutNode(.overlay(.center), children: [child])
        node.contextMenuItems = entries
        return .init(node)
    }
}
extension View {
    nonisolated public func contextMenu<Items: View>(@ViewBuilder menuItems: () -> Items) -> some View {
        ContextMenuView(content: self, items: menuItems())
    }

    @available(macOS 13.0, *)
    nonisolated public func contextMenu<I: Hashable, M: View>(forSelectionType itemType: I.Type = I.self,
        @ViewBuilder menu: @escaping (Set<I>) -> M, primaryAction: ((Set<I>) -> Void)? = nil) -> some View {
        environment(\.collectionMenu, CollectionMenu(itemType, menu: menu, primaryAction: primaryAction))
    }
}

struct CollectionMenu {
    let idType: ObjectIdentifier
    let render: (Set<AnyHashable>, EnvironmentValues) -> NSMenu?
    let perform: ((Set<AnyHashable>) -> Void)?

    init<I: Hashable, M: View>(_ type: I.Type, menu: @escaping (Set<I>) -> M,
                              primaryAction: ((Set<I>) -> Void)?) {
        idType = ObjectIdentifier(type)
        func ids(_ values: Set<AnyHashable>) -> Set<I> {
            Set(values.compactMap { $0.base as? I })
        }
        render = { values, environment in
            let context = HostingContext()
            context.environment = environment
            context.environment.collectionMenu = nil
            let path = "selection-menu"
            let content = menu(ids(values))
            let nodes = context.root.apply {
                M._makeViewList(view: context.source(content, path: path),
                    inputs: .init(base: .init(context: context, path: path))).nodes
            }
            return LayoutNode.makeContextMenu(nodes)
        }
        perform = primaryAction.map { action in { action(ids($0)) } }
    }

    func attach<I: Hashable>(to node: LayoutNode, id: I, selection: CollectionSelection<I>?,
                             environment: EnvironmentValues) {
        guard idType == ObjectIdentifier(I.self) else { return }
        func target() -> Set<AnyHashable> {
            let values = selection?.values() ?? []
            return Set((values.contains(id) ? values : [id]).map { AnyHashable($0) })
        }
        node.contextMenuProvider = { render(target(), environment) }
        node.collectionPrimaryAction = perform.map { action in { action(target()) } }
    }
}

private enum CollectionMenuKey: EnvironmentKey { static var defaultValue: CollectionMenu? { nil } }
extension EnvironmentValues {
    var collectionMenu: CollectionMenu? {
        get { self[CollectionMenuKey.self] }
        set { self[CollectionMenuKey.self] = newValue }
    }
}

extension LayoutNode {
    func contextMenu(at point: CGPoint, origin: CGPoint = .zero) -> NSMenu? {
        let rect = CGRectOffset(frame, origin.x, origin.y)
        guard enabled, let point = contentPoint(point, in: rect) else { return nil }
        for child in children.reversed() {
            if let menu = child.contextMenu(at: point, origin: rect.origin) { return menu }
        }
        guard rect.contains(point) else { return contextMenuOutsideContent?() }
        if let menu = hostedSubhost?.menu(point, rect) { return menu }
        if let contextMenuProvider { return contextMenuProvider() }
        return contextMenuItems.flatMap(Self.makeContextMenu)
    }

    static func makeContextMenu(_ entries: [LayoutNode]) -> NSMenu? {
        guard let menu = NSMenu(title: "") else { return nil }
        menu.autoenablesItems = _cocoaBool(false)
        for item in entries { item.appendMenuItems(to: menu, enabled: true) }
        return menu.numberOfItems == 0 ? nil : menu
    }

    func collectionPrimaryAction(at point: CGPoint, origin: CGPoint = .zero) -> (() -> Void)? {
        let rect = frame.offsetBy(dx: origin.x, dy: origin.y)
        guard enabled, let point = contentPoint(point, in: rect), rect.contains(point) else { return nil }
        for child in children.reversed() {
            if let action = child.collectionPrimaryAction(at: point, origin: rect.origin) { return action }
        }
        return collectionPrimaryAction
    }
    private func appendMenuItems(to menu: NSMenu, enabled parentEnabled: Bool) {
        switch kind {
        case .button(let button):
            let target = ContextMenuAction(button.action)
            guard let item = NSMenuItem(title: controlTitle, action: NSSelectorFromString("choose:"), keyEquivalent: "") else { return }
            item.target = target
            item.representedObject = target
            item.isEnabled = _cocoaBool(enabled && parentEnabled)
            menu.add(item)
        case .divider: menu.add(NSMenuItem.separator())
        case .hidden: break
        default: for child in children { child.appendMenuItems(to: menu, enabled: enabled && parentEnabled) }
        }
    }
}
