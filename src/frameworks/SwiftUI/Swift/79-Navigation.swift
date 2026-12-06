// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

public struct NavigationPath: Equatable {
    fileprivate var entries: [AnyHashable] = []
    public init() {}
    public init<S: Sequence>(_ elements: S) where S.Element: Hashable { entries = elements.map(AnyHashable.init) }
    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public mutating func append<T: Hashable>(_ value: T) { entries.append(AnyHashable(value)) }
    public mutating func removeLast(_ k: Int = 1) { entries.removeLast(k) }
}

private struct NavigationPage {
    let value: AnyView
    let name: String?
}

private final class NavigationState: MountedLocation {
    weak var context: HostingContext?
    var pages: [NavigationPage] = []
    var destinations: [ObjectIdentifier: (AnyHashable) -> AnyView?] = [:]
    var path: Binding<NavigationPath>?

    init(context: HostingContext) { self.context = context }
    func push(_ replacement: AnyView) {
        pages.append(NavigationPage(value: replacement, name: nil))
        context?.notify?()
    }
    func pop() {
        if !pages.isEmpty { pages.removeLast() }
        else if let path, !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() }
        else { return }
        context?.notify?()
    }
    func detach() { context = nil; pages.removeAll(); destinations.removeAll(); path = nil }
}

private enum NavigationStateKey: EnvironmentKey { static let defaultValue: NavigationState? = nil }
private enum NavigationTitleKey: PreferenceKey { static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

private func navigationRoot<Root: View>(_ root: _GraphValue<Root>, path: Binding<NavigationPath>?,
                                        inputs: _ViewInputs) -> _ViewOutputs {
    let context = inputs.context
    let key = inputs.path + "/navigation"
    context.active.insert(key)
    let stateKey = key + "#state"
    let state: NavigationState
    if let existing = context.locations[stateKey] as? NavigationState { state = existing }
    else { state = NavigationState(context: context); context.locations[stateKey] = state }
    state.path = path
    state.destinations.removeAll(keepingCapacity: true)
    let environment = context.environment
    context.environment[NavigationStateKey.self] = state
    defer { context.environment = environment }
    let first = Root._makeView(view: root, inputs: .init(context: context, path: key + "/root"))
    let selected = state.pages.last?.value ?? path?.wrappedValue.entries.last.flatMap { item in
        state.destinations[ObjectIdentifier(type(of: item.base))]?(item)
    }
    guard let selected else { return first }
    let depth = state.pages.count + (path?.wrappedValue.count ?? 0)
    let destinationPath = key + "/destination/\(depth)"
    context.environment.isPresented = true
    context.environment.dismiss = DismissAction { [weak state] in state?.pop() }
    let output = AnyView._makeView(view: context.source(selected, path: destinationPath),
                                  inputs: .init(context: context, path: destinationPath)).node
    let title = output.preference(for: NavigationTitleKey.self)?.value ?? ""
    let headerPath = key + "/navigation-bar"
    let header = HStack {
        Button("Back") { [weak state] in state?.pop() }
        Text(verbatim: title)
        Spacer()
    }
    let navigationBar = type(of: header)._makeView(view: context.source(header, path: headerPath),
         inputs: .init(context: context, path: headerPath)).node
    return .init(LayoutNode(.stack(.leading, 8), children: [navigationBar, output]))
}

public struct NavigationStack<Data, Root: View>: PrimitiveView {
    private var root: Root
    private var path: Binding<NavigationPath>?

    nonisolated public init(@ViewBuilder root: () -> Root) where Data == NavigationPath {
        self.root = root(); path = nil
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        navigationRoot(view[\.root], path: view.value.value.path, inputs: inputs)
    }
}

extension NavigationStack where Data == NavigationPath {
    nonisolated public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) {
        self.root = root(); self.path = path
    }
}

public struct NavigationView<Content: View>: PrimitiveView {
    var content: Content
    nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        navigationRoot(view[\.content], path: nil, inputs: inputs)
    }
}

@available(macOS 13.0, *)
public struct NavigationSplitViewVisibility: Equatable, Codable, Sendable {
    private enum Value: String, Codable, Sendable { case automatic, all, doubleColumn, detailOnly }
    private let value: Value

    public static var automatic: Self { Self(value: .automatic) }
    public static var all: Self { Self(value: .all) }
    public static var doubleColumn: Self { Self(value: .doubleColumn) }
    public static var detailOnly: Self { Self(value: .detailOnly) }
}

@available(macOS 14.0, *)
public struct NavigationSplitViewColumn: Hashable, Sendable {
    fileprivate let value: SplitNavigationColumn

    public static var sidebar: Self { Self(value: .sidebar) }
    public static var content: Self { Self(value: .content) }
    public static var detail: Self { Self(value: .detail) }
}

fileprivate enum SplitNavigationColumn: Hashable, Sendable { case sidebar, content, detail }

@available(macOS 13.0, *)
public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
    private let sidebar: Sidebar
    private let content: Content
    private let detail: Detail
    private let visibility: Binding<NavigationSplitViewVisibility>
    private let compact: (() -> SplitNavigationColumn)?

    nonisolated private init(visibility: Binding<NavigationSplitViewVisibility>,
                             compact: (() -> SplitNavigationColumn)? = nil,
                             sidebar: () -> Sidebar, content: () -> Content, detail: () -> Detail) {
        self.visibility = visibility
        self.compact = compact
        self.sidebar = sidebar()
        self.content = content()
        self.detail = detail()
    }

    nonisolated public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content,
                            @ViewBuilder detail: () -> Detail) {
        self.init(columnVisibility: .constant(.automatic), sidebar: sidebar, content: content, detail: detail)
    }

    nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content,
                            @ViewBuilder detail: () -> Detail) {
        self.init(visibility: columnVisibility, sidebar: sidebar, content: content, detail: detail)
    }

    nonisolated public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail)
    where Content == EmptyView {
        self.init(columnVisibility: .constant(.automatic), sidebar: sidebar, detail: detail)
    }

    nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail)
    where Content == EmptyView {
        self.init(visibility: columnVisibility, sidebar: sidebar, content: { EmptyView() }, detail: detail)
    }

    public var body: some View {
        SplitNavigationColumns(sidebar: sidebar, content: content, detail: detail, visibility: visibility,
                               compactColumn: compact)
    }
}

@available(macOS 14.0, *)
extension NavigationSplitView {
    nonisolated public init(preferredCompactColumn: Binding<NavigationSplitViewColumn>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content,
                            @ViewBuilder detail: () -> Detail) {
        self.init(columnVisibility: .constant(.automatic), preferredCompactColumn: preferredCompactColumn,
                  sidebar: sidebar, content: content, detail: detail)
    }

    nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>,
                            preferredCompactColumn: Binding<NavigationSplitViewColumn>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content,
                            @ViewBuilder detail: () -> Detail) {
        self.init(visibility: columnVisibility, compact: {
            preferredCompactColumn.wrappedValue.value
        }, sidebar: sidebar, content: content, detail: detail)
    }

    nonisolated public init(preferredCompactColumn: Binding<NavigationSplitViewColumn>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail)
    where Content == EmptyView {
        self.init(columnVisibility: .constant(.automatic), preferredCompactColumn: preferredCompactColumn,
                  sidebar: sidebar, detail: detail)
    }

    nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>,
                            preferredCompactColumn: Binding<NavigationSplitViewColumn>,
                            @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail)
    where Content == EmptyView {
        self.init(columnVisibility: columnVisibility, preferredCompactColumn: preferredCompactColumn,
                  sidebar: sidebar, content: { EmptyView() }, detail: detail)
    }
}

@available(macOS 13.0, *)
private struct SplitNavigationColumns<Sidebar: View, Content: View, Detail: View>: PrimitiveView {
    let sidebar: Sidebar
    let content: Content
    let detail: Detail
    let visibility: Binding<NavigationSplitViewVisibility>
    let compactColumn: (() -> SplitNavigationColumn)?

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let hasContent = Content.self != EmptyView.self
        let visibility = value.visibility.wrappedValue
        let context = inputs.context
        let path = inputs.path + "/navigation-split"
        let detail = { navigationRoot(view[\.detail], path: nil, inputs: .init(context: context, path: path + "/detail")).node }
        let sidebar = { Sidebar._makeView(view: view[\.sidebar], inputs: .init(context: context, path: path + "/sidebar")).node }
        let content = { Content._makeView(view: view[\.content], inputs: .init(context: context, path: path + "/content")).node }
        if visibility == .detailOnly { return .init(detail()) }
        if visibility == .automatic, let width = context.proposal.width, width < 400 {
            switch value.compactColumn?() ?? .detail {
            case .sidebar: return .init(sidebar())
            case .content where hasContent: return .init(content())
            case .content, .detail: return .init(detail())
            }
        }
        var columns: [LayoutNode] = []
        if visibility != .doubleColumn || !hasContent {
            columns.append(sidebar())
            columns.append(LayoutNode(.divider))
        }
        if hasContent {
            columns.append(content())
            columns.append(LayoutNode(.divider))
        }
        columns.append(detail())
        return .init(LayoutNode(.row(.top, 0), children: columns))
    }
}

@available(macOS 13.0, *)
extension View {
    nonisolated public func navigationSplitViewColumnWidth(_ width: CGFloat) -> some View {
        frame(width: width)
    }

    nonisolated public func navigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat,
                                                          max: CGFloat? = nil) -> some View {
        frame(minWidth: min, idealWidth: ideal, maxWidth: max)
    }
}

public struct NavigationLink<Label: View, Destination: View>: PrimitiveView {
    var destination: Destination
    var label: Label

    public init(destination: Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination; self.label = label()
    }
    public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.init(destination: destination(), label: label)
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let state = inputs.context.environment[NavigationStateKey.self]
        let button = Button(action: { [weak state] in state?.push(AnyView(value.destination)) }, label: { value.label })
        return Button<Label>._makeView(view: inputs.context.source(button, path: inputs.path + "/navigation-link"), inputs: inputs)
    }
}

extension NavigationLink where Label == Text {
    public init(_ title: LocalizedStringKey, destination: Destination) {
        self.init(destination: destination) { Text(title) }
    }
}

private struct NavigationDestinationWriter<Value: Hashable, Destination: View>: ViewModifier {
    let destination: (Value) -> Destination
    func body(content: Content) -> Never { preconditionFailure("Navigation is a graph modifier") }
    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let destination = modifier.value.value.destination
        inputs.context.environment[NavigationStateKey.self]?.destinations[ObjectIdentifier(Value.self)] = { token in
            (token.base as? Value).map { AnyView(destination($0)) }
        }
        return body(_Graph(), inputs)
    }
}

extension View {
    nonisolated public func navigationTitle(_ title: String) -> some View { preference(key: NavigationTitleKey.self, value: title) }
    nonisolated public func navigationDestination<Value: Hashable, Destination: View>(for type: Value.Type,
        @ViewBuilder destination: @escaping (Value) -> Destination) -> some View {
        modifier(NavigationDestinationWriter(destination: destination))
    }
}
