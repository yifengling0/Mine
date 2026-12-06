// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public struct DisclosureGroup<Label: View, Content: View>: View {
    private let label: Label
    private let content: () -> Content
    private let expansion: Binding<Bool>?
    @State private var expanded = false
    @Environment(\.disclosureGroupStyle) private var style

    nonisolated public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content
        self.label = label()
        expansion = nil
    }

    nonisolated public init(isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content,
                            @ViewBuilder label: () -> Label) {
        self.content = content
        self.label = label()
        expansion = isExpanded
    }

    public var body: some View {
        let configuration = DisclosureGroupStyleConfiguration(label: .init(view: AnyView(label)),
            content: .init(makeView: { AnyView(content()) }), isExpanded: expansion ?? $expanded)
        if let style {
            style(configuration)
        } else {
            AutomaticDisclosureGroupStyle().makeBody(configuration: configuration)
        }
    }
}

extension DisclosureGroup where Label == Text {
    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(title) }
    }

    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, isExpanded: Binding<Bool>,
                            @ViewBuilder content: @escaping () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }

    nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(titleKey) }
    }

    nonisolated public init(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>,
                            @ViewBuilder content: @escaping () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(titleKey) }
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol>(_ label: S, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(label) }
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol>(_ label: S, isExpanded: Binding<Bool>,
                            @ViewBuilder content: @escaping () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(label) }
    }
}

@MainActor @preconcurrency
public protocol DisclosureGroupStyle {
    associatedtype Body: View
    typealias Configuration = DisclosureGroupStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct DisclosureGroupStyleConfiguration {
    public struct Label: PrimitiveView {
        fileprivate let view: AnyView

        nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
            AnyView._makeView(view: view[\.view], inputs: inputs)
        }
    }

    public struct Content: PrimitiveView {
        fileprivate let makeView: @MainActor () -> AnyView

        nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
            MainActor.assumeIsolated {
                let content = view.value.value.makeView()
                return AnyView._makeView(view: inputs.context.source(content, path: inputs.path), inputs: inputs)
            }
        }
    }

    public let label: Label
    public let content: Content
    @Binding public var isExpanded: Bool

    fileprivate init(label: Label, content: Content, isExpanded: Binding<Bool>) {
        self.label = label
        self.content = content
        _isExpanded = isExpanded
    }
}

@MainActor @preconcurrency
public struct AutomaticDisclosureGroupStyle: DisclosureGroupStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: { configuration.isExpanded.toggle() }) {
                HStack(spacing: 5) {
                    DisclosureIndicator(expanded: configuration.isExpanded)
                        .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    configuration.label
                }
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))

            if configuration.isExpanded {
                configuration.content.padding(.leading, 15)
            }
        }
    }
}

extension DisclosureGroupStyle where Self == AutomaticDisclosureGroupStyle {
    public static var automatic: Self { Self() }
}

private struct DisclosureIndicator: Shape {
    let expanded: Bool
    @Environment(\.layoutDirection) private var direction

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.2)
        return Path { path in
            if expanded {
                path.move(to: CGPoint(x: inset.minX, y: inset.minY))
                path.addLine(to: CGPoint(x: inset.midX, y: inset.maxY))
                path.addLine(to: CGPoint(x: inset.maxX, y: inset.minY))
            } else {
                let start = direction == .rightToLeft ? inset.maxX : inset.minX
                let end = direction == .rightToLeft ? inset.minX : inset.maxX
                path.move(to: CGPoint(x: start, y: inset.minY))
                path.addLine(to: CGPoint(x: end, y: inset.midY))
                path.addLine(to: CGPoint(x: start, y: inset.maxY))
            }
        }
    }
}

private enum DisclosureGroupStyleKey: EnvironmentKey {
    static let defaultValue: (@MainActor (DisclosureGroupStyleConfiguration) -> AnyView)? = nil
}

private extension EnvironmentValues {
    var disclosureGroupStyle: (@MainActor (DisclosureGroupStyleConfiguration) -> AnyView)? {
        get { self[DisclosureGroupStyleKey.self] }
        set { self[DisclosureGroupStyleKey.self] = newValue }
    }
}

extension View {
    nonisolated public func disclosureGroupStyle<S: DisclosureGroupStyle>(_ style: S) -> some View {
        environment(\.disclosureGroupStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
}
