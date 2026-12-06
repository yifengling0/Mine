// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
public import AppKit
package import OpenAttributeGraphShims

public struct ScrollView<Content: View>: PrimitiveView {
    var content: Content
    var axes: Axis.Set
    var showsIndicators: Bool

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let viewport = inputs.context.scrollView(path: inputs.path)
        viewport.tracksViewport = false
        let previous = inputs.context.scrollViewport
        inputs.context.scrollViewport = value.axes.contains(.vertical) ? viewport : nil
        defer { inputs.context.scrollViewport = previous }
        let nodes = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/scroll-content"))).nodes
        return .init(viewport.node(nodes: nodes, axes: value.axes,
            showsIndicators: value.showsIndicators, spacing: 0, direction: inputs.context.environment.layoutDirection))
    }
}

public protocol ListStyle {}
@frozen public struct PlainListStyle: ListStyle { public init() {} }
@frozen public struct DefaultListStyle: ListStyle { public init() {} }
public struct BorderedListStyle: ListStyle {
    fileprivate let alternates: Bool
    public init() { self.init(alternatesRowBackgrounds: false) }
    public init(alternatesRowBackgrounds: Bool) { alternates = alternatesRowBackgrounds }
}
public struct SidebarListStyle: ListStyle { public init() {} }

public enum SidebarRowSize: Hashable, Sendable {
    case small, medium, large

    fileprivate var rowHeight: CGFloat {
        switch self {
        case .small: return 23
        case .medium: return 28
        case .large: return 34
        }
    }
}

public struct AlternatingRowBackgroundBehavior: Hashable, Sendable {
    private let setting: Bool?
    public static let automatic = Self(setting: nil)
    public static let enabled = Self(setting: true)
    public static let disabled = Self(setting: false)

    func applies(styleDefault: Bool) -> Bool { setting ?? styleDefault }
}
extension ListStyle where Self == PlainListStyle {
    public static var plain: Self { PlainListStyle() }
}
extension ListStyle where Self == DefaultListStyle {
    public static var automatic: Self { DefaultListStyle() }
}
extension ListStyle where Self == BorderedListStyle {
    public static var bordered: Self { .init() }
    public static func bordered(alternatesRowBackgrounds: Bool) -> Self {
        .init(alternatesRowBackgrounds: alternatesRowBackgrounds)
    }
}
extension ListStyle where Self == SidebarListStyle {
    public static var sidebar: Self { .init() }
}

private enum ListAppearance {
    case automatic, plain, bordered(alternates: Bool), sidebar
}
private enum ListAppearanceKey: EnvironmentKey { static let defaultValue = ListAppearance.automatic }
private enum SidebarRowSizeKey: EnvironmentKey { static let defaultValue = SidebarRowSize.medium }
private enum MinimumListRowHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 18 }
private enum AlternatingRowsKey: EnvironmentKey { static let defaultValue = AlternatingRowBackgroundBehavior.automatic }

extension EnvironmentValues {
    fileprivate var listAppearance: ListAppearance {
        get { self[ListAppearanceKey.self] }
        set { self[ListAppearanceKey.self] = newValue }
    }
    public var sidebarRowSize: SidebarRowSize {
        get { self[SidebarRowSizeKey.self] }
        set { self[SidebarRowSizeKey.self] = newValue }
    }
    public var defaultMinListRowHeight: CGFloat {
        get { self[MinimumListRowHeightKey.self] }
        set { self[MinimumListRowHeightKey.self] = newValue.isFinite ? max(0, newValue) : 18 }
    }
    var alternatingRowBackgroundBehavior: AlternatingRowBackgroundBehavior {
        get { self[AlternatingRowsKey.self] }
        set { self[AlternatingRowsKey.self] = newValue }
    }
}
extension View {
    nonisolated public func listStyle<Style: ListStyle>(_ style: Style) -> some View {
        let appearance: ListAppearance
        switch style {
        case is PlainListStyle: appearance = .plain
        case let bordered as BorderedListStyle: appearance = .bordered(alternates: bordered.alternates)
        case is SidebarListStyle: appearance = .sidebar
        default: appearance = .automatic
        }
        return modifier(_EnvironmentKeyWritingModifier(keyPath: \.listAppearance, value: appearance))
    }

    nonisolated public func alternatingRowBackgrounds(_ behavior: AlternatingRowBackgroundBehavior = .enabled) -> some View {
        modifier(_EnvironmentKeyWritingModifier(keyPath: \.alternatingRowBackgroundBehavior, value: behavior))
    }
}

struct CollectionSelection<ID: Hashable> {
    let contains: (ID) -> Bool
    let select: (ID) -> Void
    let values: () -> Set<ID>

    init(_ binding: Binding<ID>) {
        contains = { binding.wrappedValue == $0 }
        select = { binding.wrappedValue = $0 }
        values = { [binding.wrappedValue] }
    }

    init(_ binding: Binding<ID?>) {
        contains = { binding.wrappedValue == $0 }
        select = { binding.wrappedValue = $0 }
        values = { binding.wrappedValue.map { [$0] } ?? [] }
    }

    init(_ binding: Binding<Set<ID>>) {
        contains = { binding.wrappedValue.contains($0) }
        values = { binding.wrappedValue }
        select = { id in
            if NSEvent.modifierFlags() & Int(NSEventModifierFlagCommand) == 0 {
                binding.wrappedValue = [id]
            } else {
                var values = binding.wrappedValue
                if values.remove(id) == nil { values.insert(id) }
                binding.wrappedValue = values
            }
        }
    }
}

public struct List<SelectionValue: Hashable, Content: View>: PrimitiveView {
    var content: Content
    private var selection: CollectionSelection<SelectionValue>?

    @_disfavoredOverload nonisolated public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = CollectionSelection(selection)
    }

    nonisolated public init(selection: Binding<SelectionValue?>?, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = selection.map(CollectionSelection.init)
    }

    nonisolated public init(selection: Binding<Set<SelectionValue>>?, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = selection.map(CollectionSelection.init)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let context = inputs.context
        let environment = context.environment
        let selection = view.value.value.selection
        let nodes = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: context, path: inputs.path + "/list-rows"))).nodes
        let horizontalInset: CGFloat
        let minimum: CGFloat
        let bordered: Bool, sidebar: Bool, styleAlternates: Bool
        switch environment.listAppearance {
        case .automatic:
            (horizontalInset, minimum, bordered, sidebar, styleAlternates) =
                (8, environment.defaultMinListRowHeight, false, false, false)
        case .plain:
            (horizontalInset, minimum, bordered, sidebar, styleAlternates) =
                (0, environment.defaultMinListRowHeight, false, false, false)
        case .bordered(let alternates):
            (horizontalInset, minimum, bordered, sidebar, styleAlternates) =
                (8, environment.defaultMinListRowHeight, true, false, alternates)
        case .sidebar:
            (horizontalInset, minimum, bordered, sidebar, styleAlternates) =
                (12, max(environment.defaultMinListRowHeight, environment.sidebarRowSize.rowHeight), false, true, false)
        }
        let alternating = environment.alternatingRowBackgroundBehavior.applies(styleDefault: styleAlternates)
        let ink = environment.tintColor ?? .accentColor
        let rows = nodes.enumerated().map { index, row in
            let padding = LayoutNode(.padding(EdgeInsets(top: 5, leading: horizontalInset, bottom: 5, trailing: horizontalInset)), children: [row])
            var inset = LayoutNode(.custom { _, proposal, direction in
                let size = padding.measure(width: proposal.width, height: nil, direction: direction)
                let height = max(size.height, minimum)
                padding.frame.origin = CGPoint(x: 0, y: (height - size.height) / 2)
                return CGSize(width: max(size.width, proposal.width ?? 0), height: height)
            }, children: [padding])
            if let background = row.viewTraits[ObjectIdentifier(ListRowBackgroundTraitKey.self)] as? AnyView {
                let path = inputs.path + "/row-background" + String(index)
                let decoration = AnyView._makeView(view: context.source(background, path: path),
                                                   inputs: .init(context: context, path: path)).node
                inset = LayoutNode(.secondaryLayer(.center, true), children: [decoration, inset])
            } else if alternating && !index.isMultiple(of: 2) {
                let stripe = LayoutNode(.color(0.5, 0.5, 0.5, 0.08))
                inset = LayoutNode(.secondaryLayer(.center, true), children: [stripe, inset])
            }
            if let selection, !row.accessibility.added.contains(.isHeader),
               let id = selectionID(row) {
                if selection.contains(id) {
                    let highlight = LayoutNode(.color(ink.red, ink.green, ink.blue, 0.22))
                    inset = LayoutNode(.secondaryLayer(.center, false), children: [inset, highlight])
                }
                let path = inputs.path + "/row-selection/\(index)"
                let activate = { [weak context] in
                    selection.select(id)
                    context?.notify?()
                }
                let button = ButtonPresentation(path: path, action: activate, inset: .zero, bezel: false,
                                                border: .automatic, repeats: false)
                inset = LayoutNode(.button(button), children: [inset])
                inset.enabled = row.enabled && environment.isEnabled
                inset.focusTarget = FocusTarget(path: path, enabled: inset.enabled, activate: activate)
            }
            inset.collectionIdentity = row.collectionIdentity
            if let id = selectionID(row), !row.accessibility.added.contains(.isHeader) {
                environment.collectionMenu?.attach(to: inset, id: id, selection: selection, environment: environment)
            }
            let next = index + 1 < nodes.count ? nodes[index+1].sectionStart : nil
            let top = index == 0 && row.sectionStart == .visible
            let bottom = (row.sectionEnd == .visible || next == .visible) ||
                (!sidebar && index < nodes.count-1 && row.sectionEnd != .hidden && next != .hidden)
            if top { inset = LayoutNode(.stack(.leading,0),children:[LayoutNode(.divider),inset]) }
            guard bottom else { return inset }
            let divider = LayoutNode(.divider)
            return LayoutNode(.custom { _, proposal, direction in
                let size = inset.measure(width: proposal.width, height: nil, direction: direction)
                inset.frame.origin = .zero
                let leading = max(0, min(size.width, inset.dimensions[.listRowSeparatorLeading]))
                let trailing = max(leading, min(size.width, inset.dimensions[.listRowSeparatorTrailing]))
                _ = divider.measure(width: trailing - leading, height: 1, direction: direction)
                divider.frame.origin = CGPoint(x: direction == .rightToLeft ? size.width - trailing : leading, y: size.height)
                return CGSize(width: size.width, height: size.height + 1)
            }, children: [inset, divider])
        }
        let direction = environment.layoutDirection
        let scroll = context.scrollView(path: inputs.path).node(nodes: rows, axes: .vertical,
            showsIndicators: true, spacing: 0, direction: direction,
            contextMenuProvider: environment.collectionMenu.map { menu in { menu.render([], environment) } })
        guard bordered else { return .init(scroll) }
        let outline = _StrokedShape(shape: Rectangle().inset(by: 0.5), style: StrokeStyle())
        let presentation = ShapePresentation(outline, fill: .init(), color: Color.gray.opacity(0.45), direction: direction)
        return .init(LayoutNode(.secondaryLayer(.center, false), children: [scroll, LayoutNode(.vectorShape(presentation))]))
    }

    private nonisolated static func selectionID(_ row: LayoutNode) -> SelectionValue? {
        let tag = row.viewTraits[ObjectIdentifier(TagValueTraitKey<SelectionValue>.self)]
            as? TagValueTraitKey<SelectionValue>.Value
        if case .tagged(let value) = tag { return value }
        return row.collectionIdentity?.base as? SelectionValue
    }
}

extension List where SelectionValue == Never {
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
}

public struct Section<Parent, Content, Footer> {
    var header: Parent
    var content: Content
    var footer: Footer
    var isExpanded: Binding<Bool>?
}

extension Section: View, PrimitiveView where Parent: View, Content: View, Footer: View {
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(LayoutNode(.stack(.leading, 5), children: _makeViewList(view: view, inputs: .init(base: inputs)).nodes))
    }

    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        func region<Region: View>(_ value: _GraphValue<Region>, _ name: String) -> [LayoutNode] {
            Region._makeViewList(view: value, inputs: .init(base:
                .init(context: inputs.base.context, path: inputs.base.path + name))).nodes
        }
        let header = region(view[\.header], "/header")
        for row in header { row.accessibility.added.insert(.isHeader) }
        let content = view.value.value.isExpanded?.wrappedValue == false ? [] : region(view[\.content], "/rows")
        let footer = region(view[\.footer], "/footer")
        if let placement = inputs.base.context.pinnedSection {
            return .init(nodes: [placement.section(header: header, content: content, footer: footer)])
        }
        let rows = header + content + footer
        let separators = inputs.base.context.environment.sectionSeparators
        rows.first?.sectionStart = separators.top
        rows.last?.sectionEnd = separators.bottom
        return .init(nodes: rows)
    }
}

extension Section where Parent: View, Content: View, Footer: View {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) {
        self.init(header: header(), content: content(), footer: footer(), isExpanded: nil)
    }
}
extension Section where Parent == EmptyView, Content: View, Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content) {
        self.init(header: EmptyView(), content: content(), footer: EmptyView(), isExpanded: nil)
    }
}
extension Section where Parent == Text, Content: View, Footer == EmptyView {
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(header: Text(verbatim: String(title)), content: content(), footer: EmptyView(), isExpanded: nil)
    }
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: nil)
    }
}

private struct ScrollBody: PrimitiveView {
    let nodes: [LayoutNode]
    let spacing: Double
    var contextMenuProvider: (() -> NSMenu?)? = nil

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let node = LayoutNode(.stack(.leading, value.spacing), children: value.nodes)
        node.contextMenuProvider = value.contextMenuProvider
        node.contextMenuOutsideContent = value.contextMenuProvider
        return .init(node)
    }
}

private final class HostingScrollSurface: NSScrollView {
    private var restoreTimer: NSTimer?
    override func scrollWheel(_ event: NSEvent!) {
        guard let clip = contentView as? HostingElasticClip else { super.scrollWheel(event); return }
        restoreTimer?.invalidate()
        clip.elastic = true
        super.scrollWheel(event)
        restoreTimer = NSTimer.scheduledTimer(withTimeInterval: 0.09, repeats: _cocoaBool(false)) { [weak self, weak clip] _ in
            guard let self, let clip else { return }
            clip.elastic = false
            clip.scroll(to: clip.bounds.origin)
            self.restoreTimer = nil
        }
    }
    var viewportChanged: (() -> Void)?
    private var lastVisible = CGRect.zero

    override func reflectScrolledClipView(_ clip: NSClipView!) {
        super.reflectScrolledClipView(clip)
        let visible = documentVisibleRect
        if visible != lastVisible {
            lastVisible = visible
            viewportChanged?()
        }
    }
}

package final class MountedScrollView: MountedRecord {
    package let subgraph: Subgraph
    private let scroll = HostingScrollSurface(frame: .zero)!
    private let document = MineViewHost(rootView: ScrollBody(nodes: [], spacing: 0))
    private var valid = true
    private var rows: [LayoutNode] = []
    var tracksViewport = false
    var scrollSettings = ScrollSettings()
    var hasFlashed = false
    var visible: CGRect { scroll.documentVisibleRect }

    init(context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        scroll.contentView = HostingElasticClip(frame: .zero)
        scroll.drawsBackground = _cocoaBool(false)
        scroll.autohidesScrollers = _cocoaBool(true)
        scroll.documentView = document.nsView
        scroll.viewportChanged = { [weak self, weak context] in
            if self?.tracksViewport == true { context?.notify?() }
        }
    }

    func node(nodes: [LayoutNode], axes: Axis.Set, showsIndicators: Bool, spacing: Double,
              direction: LayoutDirection, contextMenuProvider: (() -> NSMenu?)? = nil) -> LayoutNode {
        rows = nodes
        let settings = scrollSettings
        if let clip = scroll.contentView as? HostingElasticClip { clip.settings = settings; clip.axes = axes }
        scroll.hasVerticalScroller = _cocoaBool(axes.contains(.vertical) && settings.verticalIndicator.shows(showsIndicators))
        scroll.hasHorizontalScroller = _cocoaBool(axes.contains(.horizontal) && settings.horizontalIndicator.shows(showsIndicators))
        document.rootView = ScrollBody(nodes: nodes, spacing: spacing, contextMenuProvider: contextMenuProvider)
        document.environment.layoutDirection = direction
        let scrollNode = LayoutNode(.platform(scroll, { [weak self, document, scroll] proposal in
            let natural = document.layout(width: axes.contains(.horizontal) ? nil : proposal.width,
                                          height: axes.contains(.vertical) ? nil : proposal.height)
            let viewport = proposal.replacingUnspecifiedDimensions(by: natural)
            let extent = CGSize(width: max(natural.width, viewport.width), height: max(natural.height, viewport.height))
            let oldOrigin = scroll.contentView?.bounds.origin ?? .zero
            let frame = CGRect(origin: .zero, size: extent)
            if document.nsView.frame != frame { document.nsView.frame = frame }
            if let clip = scroll.contentView {
                clip.scroll(to: oldOrigin)
                scroll.reflectScrolledClipView(clip)
            }
            if let self, settings.flashOnAppear, !self.hasFlashed {
                self.hasFlashed = true
                scroll.flashScrollers()
            }
            return viewport
        }))
        scrollNode.hostedSubhost = HostedSubhost(
            frames: { [weak scroll, document] origin in
                guard let scroll else { return [] }
                let offset = CGPoint(x: origin.x - scroll.contentView.bounds.origin.x,
                                     y: origin.y - scroll.contentView.bounds.origin.y)
                return document.frameSnapshot().map { frame in
                    var copy = frame
                    copy.rect = copy.rect.offsetBy(dx: offset.x, dy: offset.y)
                    return copy
                }
            },
            mouse: { [weak scroll, document] point, phase, modifiers, clickCount in
                guard let scroll else { return }
                let local = CGPoint(x: point.x - scroll.frame.minX + scroll.contentView.bounds.origin.x,
                                    y: point.y - scroll.frame.minY + scroll.contentView.bounds.origin.y)
                document.mouse(x: local.x, y: local.y, phase: phase, modifiers: modifiers, clickCount: clickCount)
            },
            menu: { [weak scroll, document] point, rect in
                guard let clip = scroll?.contentView else { return nil }
                let local = CGPoint(x: point.x - rect.minX + clip.bounds.minX,
                                    y: point.y - rect.minY + clip.bounds.minY)
                return document.contextMenu(at: local)
            })
        return scrollNode
    }

    func scroll(to id: AnyHashable, anchor: UnitPoint?) -> Bool {
        guard valid, let clip = scroll.contentView else { return false }
        for row in rows {
            guard let rect = row.targetFrame(id) else { continue }
            if let anchor {
                let size = visible.size
                clip.scroll(to: CGPoint(x: rect.minX + anchor.x * (rect.width - size.width),
                                        y: rect.minY + anchor.y * (rect.height - size.height)))
            } else {
                _ = document.nsView.scrollRectToVisible(rect)
            }
            return true
        }
        return false
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        scroll.viewportChanged = nil
        scroll.documentView = nil
        scroll.removeFromSuperview()
        subgraph.invalidate()
    }
}

extension HostingContext {
    func scrollView(path: String) -> MountedScrollView {
        let key = path + "/scroll-view"
        active.insert(key)
        if let existing = records[key] as? MountedScrollView {
            existing.scrollSettings = environment.scrollSettings
            scrollReader?.add(existing)
            return existing
        }
        let created = MountedScrollView(context: self)
        records[key] = created
        created.scrollSettings = environment.scrollSettings
        scrollReader?.add(created)
        return created
    }
}

public struct ListRowBackgroundTraitKey: _ViewTraitKey {
    public static var defaultValue: AnyView? { nil }
}
extension View {
    nonisolated public func listRowBackground<V: View>(_ view: V?) -> some View {
        _trait(ListRowBackgroundTraitKey.self, view.map { AnyView($0) })
    }
}
