// SPDX-License-Identifier: MIT
import AppKit
public import Foundation

public struct OpenURLAction {
    public struct Result: Sendable {
        fileprivate enum Action: Sendable { case handled, discarded, system(URL?) }
        fileprivate let action: Action

        public static let handled = Self(action: .handled)
        public static let discarded = Self(action: .discarded)
        public static let systemAction = Self(action: .system(nil))
        public static func systemAction(_ url: URL) -> Self { Self(action: .system(url)) }
    }

    private let handler: (URL) -> Result

    public init(handler: @escaping (URL) -> Result) { self.handler = handler }

    @MainActor public func callAsFunction(_ url: URL) {
        callAsFunction(url, completion: { _ in })
    }

    @MainActor public func callAsFunction(_ url: URL, completion: @escaping (Bool) -> Void) {
        switch handler(url).action {
        case .handled:
            completion(true)
        case .discarded:
            completion(false)
        case .system(let replacement):
            completion(_cocoaBoolValue(NSWorkspace.shared().open((replacement ?? url) as NSURL)))
        }
    }
}

private enum OpenURLKey: EnvironmentKey {
    static var defaultValue: OpenURLAction { OpenURLAction { _ in .systemAction } }
}

extension EnvironmentValues {
    public var openURL: OpenURLAction {
        get { self[OpenURLKey.self] }
        set { self[OpenURLKey.self] = newValue }
    }
}

@MainActor @preconcurrency
public struct Link<Label: View>: View {
    @Environment(\.openURL) private var openURL
    private let destination: URL
    private let label: Label

    nonisolated public init(destination: URL, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    public var body: some View {
        Button(action: { openURL(destination) }) { label }
            .buttonStyle(LinkButtonStyle())
    }
}

extension Link where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, destination: URL) {
        self.init(destination: destination) { Text(titleKey) }
    }

    nonisolated public init<S: StringProtocol>(_ title: S, destination: URL) {
        self.init(destination: destination) { Text(title) }
    }
}

public struct GroupBox<Label: View, Content: View>: View {
    private let label: Label
    private let content: Content

    public init(label: Label, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(label: label(), content: content)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            label.fontWeight(.semibold)
            content
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.055)))
    }
}

extension GroupBox where Label == EmptyView {
    public init(@ViewBuilder content: () -> Content) { self.init(label: EmptyView(), content: content) }
}

extension GroupBox where Label == Text {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(label: Text(titleKey), content: content)
    }

    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(label: Text(title), content: content)
    }
}

public struct ControlGroup<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        HStack(spacing: 1) { content }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.075)))
    }
}

public struct Form<Content: View>: View {
    @Environment(\.formStyle) private var style
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        let configuration = FormStyleConfiguration(content: .init(content))
        return style?(configuration) ?? AnyView(GroupedFormStyle().makeBody(configuration: configuration))
    }
}

public struct FormStyleConfiguration {
    public struct Content: PrimitiveView {
        private let makeList: (_ViewListInputs) -> _ViewListOutputs

        init<V: View>(_ content: V) {
            makeList = { inputs in
                V._makeViewList(view: inputs.base.context.source(content, path: inputs.base.path),
                                inputs: inputs)
            }
        }

        nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
            .init(LayoutNode(.stack(.leading, 9), children: _makeViewList(view: view, inputs: .init(base: inputs)).nodes))
        }

        nonisolated public static func _makeViewList(view: _GraphValue<Self>,
            inputs: _ViewListInputs) -> _ViewListOutputs {
            view.value.value.makeList(inputs)
        }
    }

    public let content: Content
}

@MainActor @preconcurrency
public protocol FormStyle {
    typealias Configuration = FormStyleConfiguration
    associatedtype Body: View
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct GroupedFormStyle: FormStyle {
    nonisolated public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) { configuration.content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
    }
}

extension FormStyle where Self == GroupedFormStyle {
    nonisolated public static var grouped: Self { Self() }
}

private enum FormStyleKey: EnvironmentKey {
    static let defaultValue: (@MainActor (FormStyleConfiguration) -> AnyView)? = nil
}

private extension EnvironmentValues {
    var formStyle: (@MainActor (FormStyleConfiguration) -> AnyView)? {
        get { self[FormStyleKey.self] }
        set { self[FormStyleKey.self] = newValue }
    }
}

extension View {
    nonisolated public func formStyle<S: FormStyle>(_ style: S) -> some View {
        environment(\.formStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
}
