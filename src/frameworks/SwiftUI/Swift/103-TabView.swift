// SPDX-License-Identifier: MIT
public import Foundation
package import OpenAttributeGraphShims

private enum TabLabelTrait: _ViewTraitKey {
    static let defaultValue: AnyView? = nil
}

extension View {
    nonisolated public func tabItem<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        _trait(TabLabelTrait.self, AnyView(label()))
    }

    nonisolated public func tabViewStyle<S: TabViewStyle>(_ style: S) -> some View {
        environment(\.tabViewStyleValue, style)
    }
}

public protocol TabViewStyle {
    nonisolated static func _makeView<Value: Hashable>(value: _GraphValue<_TabViewValue<Self, Value>>,
                                                        inputs: _ViewInputs) -> _ViewOutputs
    nonisolated static func _makeViewList<Value: Hashable>(value: _GraphValue<_TabViewValue<Self, Value>>,
                                                            inputs: _ViewListInputs) -> _ViewListOutputs
}

public struct _TabViewValue<Style: TabViewStyle, Value: Hashable> {
    fileprivate let options: [LayoutNode]
    fileprivate let selection: Binding<Value>?
}

extension TabViewStyle {
    nonisolated public static func _makeView<Value: Hashable>(value: _GraphValue<_TabViewValue<Self, Value>>,
                                                               inputs: _ViewInputs) -> _ViewOutputs {
        renderTabView(value.value.value.options, selection: value.value.value.selection, inputs: inputs)
    }

    nonisolated public static func _makeViewList<Value: Hashable>(value: _GraphValue<_TabViewValue<Self, Value>>,
                                                                   inputs: _ViewListInputs) -> _ViewListOutputs {
        .init(nodes: [_makeView(value: value, inputs: inputs.base).node])
    }
}

public struct DefaultTabViewStyle: TabViewStyle {
    public init() {}
}

@available(macOS 15.0, *)
public struct TabBarOnlyTabViewStyle: TabViewStyle {
    public init() {}
}

extension TabViewStyle where Self == DefaultTabViewStyle {
    public static var automatic: Self { .init() }
}

@available(macOS 15.0, *)
extension TabViewStyle where Self == TabBarOnlyTabViewStyle {
    public static var tabBarOnly: Self { .init() }
}

private enum TabViewStyleKey: EnvironmentKey {
    static let defaultValue: any TabViewStyle = DefaultTabViewStyle()
}

private extension EnvironmentValues {
    var tabViewStyleValue: any TabViewStyle {
        get { self[TabViewStyleKey.self] }
        set { self[TabViewStyleKey.self] = newValue }
    }
}

private final class TabSelection: MountedLocation {
    var index = 0
    func detach() {}
}

private func renderTabView<Value: Hashable>(_ options: [LayoutNode], selection: Binding<Value>?,
                                             inputs: _ViewInputs) -> _ViewOutputs {
    guard !options.isEmpty else { return .init(LayoutNode(.empty)) }
    let context = inputs.context
    let path = inputs.path + "/tab-selection"
    context.active.insert(path)
    let state = (context.locations[path] as? TabSelection) ?? TabSelection()
    context.locations[path] = state
    var values: [Value?] = []
    var titles: [String] = []
    for (index, option) in options.enumerated() {
        let tag = option.viewTraits[ObjectIdentifier(TagValueTraitKey<Value>.self)]
            as? TagValueTraitKey<Value>.Value
        if case let .tagged(explicit) = tag {
            values.append(explicit)
        } else {
            values.append(option.collectionIdentity?.base as? Value ?? (index as? Value))
        }
        if let label = option.viewTraits[ObjectIdentifier(TabLabelTrait.self)] as? AnyView {
            let labelPath = path + "/label/\(index)"
            let node = AnyView._makeView(view: context.source(label, path: labelPath),
                                         inputs: .init(context: context, path: labelPath)).node
            titles.append(node.controlTitle)
        } else {
            titles.append(option.controlTitle)
        }
    }
    let selected = selection.flatMap { values.firstIndex(of: $0.wrappedValue) }
        ?? min(state.index, options.count - 1)
    let native = context.picker(path: path + "/tabs", mode: .segmented)
    native.configure(titles: titles, selected: selected, environment: context.environment) { [weak context] index in
        if values.indices.contains(index) {
            state.index = index
            if let value = values[index] { selection?.wrappedValue = value }
            context?.notify?()
        }
    }
    return .init(LayoutNode(.stack(.leading, 8), children: [native.node(), options[selected]]))
}

public struct TabView<SelectionValue: Hashable, Content: View>: View {
    fileprivate let selection: Binding<SelectionValue>?
    fileprivate let content: Content

    public init(selection: Binding<SelectionValue>?, @ViewBuilder content: () -> Content) {
        self.selection = selection
        self.content = content()
    }

    public var body: some View { TabViewBody(selection: selection, content: content) }
}

extension TabView where SelectionValue == Int {
    nonisolated public init(@ViewBuilder content: () -> Content) {
        self.init(selection: nil, content: content)
    }
}

private struct TabViewBody<Value: Hashable, Content: View>: PrimitiveView {
    let selection: Binding<Value>?
    let content: Content

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let context = inputs.context
        let options = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: context, path: inputs.path + "/tab-content"))).nodes
        func styled<S: TabViewStyle>(_ style: S) -> _ViewOutputs {
            let path = inputs.path + "/tab-style"
            let value = _TabViewValue<S, Value>(options: options, selection: view.value.value.selection)
            return S._makeView(value: context.source(value, path: path), inputs: inputs)
        }
        return styled(context.environment.tabViewStyleValue)
    }
}

@available(macOS 15.0, *)
public protocol TabContent<TabValue> {
    associatedtype TabValue: Hashable where TabValue == Body.TabValue
    associatedtype _IdentifiedView: View = _TabContentBodyAdaptor<Self>
    @MainActor @preconcurrency var _identifiedView: _IdentifiedView { get }
    associatedtype Body: TabContent
    @TabContentBuilder<TabValue> @MainActor @preconcurrency var body: Body { get }
}

@available(macOS 15.0, *)
extension TabContent where _IdentifiedView == _TabContentBodyAdaptor<Self> {
    @MainActor @preconcurrency public var _identifiedView: _TabContentBodyAdaptor<Self> {
        _TabContentBodyAdaptor(content: self)
    }
}

@available(macOS 15.0, *)
public struct _TabContentBodyAdaptor<C: TabContent>: View {
    fileprivate let content: C
    @MainActor @preconcurrency public var body: C.Body._IdentifiedView { content.body._identifiedView }
}

@available(macOS 15.0, *)
@resultBuilder public struct TabContentBuilder<TabValue: Hashable> {
    public struct Content<C: TabContent>: View {
        fileprivate let content: C
        @MainActor @preconcurrency public var body: some View { content._identifiedView }

        nonisolated public static func _makeViewList(view: _GraphValue<Self>,
                                                     inputs: _ViewListInputs) -> _ViewListOutputs {
            let base = inputs.base
            let body: Attribute<Body> = base.context.body(view, path: base.path)
            let child = _ViewInputs(context: base.context, path: base.path + "/body")
            return Body._makeViewList(view: _GraphValue(body), inputs: .init(base: child))
        }
    }

    @MainActor @preconcurrency public static func buildExpression<C: TabContent>(_ content: C) -> C
    where C.TabValue == TabValue { content }

    @MainActor @preconcurrency public static func buildBlock<C: TabContent>(_ content: C) -> C
    where C.TabValue == TabValue { content }

    @MainActor @preconcurrency public static func buildBlock<each C: TabContent>(
        _ content: repeat each C
    ) -> some TabContent<TabValue> {
        _TupleTabContent<TabValue, (repeat (each C)._IdentifiedView)>((repeat (each content)._identifiedView))
    }

    @MainActor @preconcurrency public static func buildEither<T: TabContent, F: TabContent>(first: T)
    -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue {
        _ConditionalContent(_storage: .trueContent(first))
    }

    @MainActor @preconcurrency public static func buildEither<T: TabContent, F: TabContent>(second: F)
    -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue {
        _ConditionalContent(_storage: .falseContent(second))
    }

    @MainActor @preconcurrency public static func buildIf<C: TabContent>(_ content: C?) -> C?
    where C.TabValue == TabValue { content }

    @MainActor @preconcurrency public static func buildLimitedAvailability<C: TabContent>(_ content: C)
    -> AnyTabContent<C.TabValue> {
        AnyTabContent(content)
    }
}

@available(macOS 15.0, *)
extension _ConditionalContent: TabContent
where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue {
    public typealias TabValue = TrueContent.TabValue

    @MainActor @preconcurrency public var _identifiedView: _ConditionalContent<TrueContent._IdentifiedView, FalseContent._IdentifiedView> {
        switch storage {
        case let .trueContent(content): return .init(storage: .trueContent(content._identifiedView))
        case let .falseContent(content): return .init(storage: .falseContent(content._identifiedView))
        }
    }

    @MainActor @preconcurrency public var body: Self { return self }
}

@available(macOS 15.0, *)
extension Optional: TabContent where Wrapped: TabContent {
    public typealias TabValue = Wrapped.TabValue

    @MainActor @preconcurrency public var _identifiedView: Wrapped._IdentifiedView? {
        map { $0._identifiedView }
    }

    @MainActor @preconcurrency public var body: Self { return self }
}

@available(macOS 15.0, *)
public struct AnyTabContent<TabValue: Hashable>: TabContent {
    private let content: AnyView

    @MainActor @preconcurrency public init<C: TabContent>(_ value: C) where C.TabValue == TabValue {
        content = AnyView(value._identifiedView)
    }

    @MainActor @preconcurrency public var _identifiedView: AnyView { content }
    @MainActor @preconcurrency public var body: Self { return self }
}

@available(macOS 15.0, *)
@usableFromInline @frozen internal struct _TupleTabContent<T: Hashable, U>: TabContent {
    @usableFromInline internal typealias TabValue = T
    @usableFromInline @MainActor @preconcurrency internal let _identifiedView: TupleView<U>
    @MainActor @preconcurrency internal init(_ content: U) { _identifiedView = TupleView(content) }
    @usableFromInline @MainActor @preconcurrency internal var body: Self { return self }
}

@available(macOS 15.0, *)
public struct Tab<Value, Content, Label> {
    private let content: Content
    private let label: Label
    private let value: Value?
}

@available(macOS 15.0, *)
extension Tab: TabContent where Value: Hashable, Content: View, Label: View {
    public typealias TabValue = Value
    nonisolated public init(value: Value, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
        self.value = value
    }

    @MainActor @preconcurrency public var _identifiedView: some View {
        content.tabItem { label }
            ._trait(TagValueTraitKey<Value>.self, value.map { .tagged($0) } ?? .untagged)
    }

    @MainActor @preconcurrency public var body: Self { return self }
}

@available(macOS 15.0, *)
extension Tab where Value == Never, Content: View, Label: View {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
        self.value = nil
    }
}

@available(macOS 15.0, *)
extension TabView {
    public init<C>(selection: Binding<SelectionValue>, @TabContentBuilder<SelectionValue> content: () -> C)
    where Content == TabContentBuilder<SelectionValue>.Content<C>, C: TabContent {
        self.selection = selection
        self.content = .init(content: content())
    }

    public init<C>(@TabContentBuilder<Never> content: () -> C)
    where SelectionValue == Never, Content == TabContentBuilder<Never>.Content<C>, C: TabContent {
        self.selection = nil
        self.content = .init(content: content())
    }
}
