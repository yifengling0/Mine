// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation

public protocol LabelStyle {
    associatedtype Body: View
    typealias Configuration = LabelStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
public protocol PrimitiveButtonStyle {
    associatedtype Body: View
    typealias Configuration = PrimitiveButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
public protocol ToggleStyle {
    associatedtype Body: View
    typealias Configuration = ToggleStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct LabelStyleConfiguration {
    public struct Title: View {
        package let content: AnyView
        public var body: some View { content }
    }
    public struct Icon: View {
        package let content: AnyView
        public var body: some View { content }
    }
    public let title: Title
    public let icon: Icon
}

public struct ButtonRole: Equatable, Hashable, Sendable {
    private let kind: UInt8
    public static var cancel: Self { Self(kind: 0) }
    public static var destructive: Self { Self(kind: 1) }
    @available(macOS 26.0, *)
    public static let confirm = Self(kind: 2)
    @available(macOS 26.0, *)
    public static let close = Self(kind: 3)
}

public struct ButtonRepeatBehavior: Hashable, Sendable {
    private let kind: UInt8
    public static let automatic = Self(kind: 0)
    public static let enabled = Self(kind: 1)
    public static let disabled = Self(kind: 2)
}

private enum ButtonRepeatKey: EnvironmentKey { static let defaultValue = ButtonRepeatBehavior.automatic }
extension EnvironmentValues {
    public internal(set) var buttonRepeatBehavior: ButtonRepeatBehavior {
        get { self[ButtonRepeatKey.self] }
        set { self[ButtonRepeatKey.self] = newValue }
    }
}

extension View {
    nonisolated public func buttonRepeatBehavior(_ behavior: ButtonRepeatBehavior) -> some View {
        environment(\.buttonRepeatBehavior, behavior)
    }
}

public struct ButtonStyleConfiguration {
    public struct Label: View {
        package let content: AnyView
        public var body: some View { content }
    }
    public let label: Label
    public let isPressed: Bool
    public let role: ButtonRole?
}

public struct PrimitiveButtonStyleConfiguration {
    public struct Label: View {
        package let content: AnyView
        public var body: some View { content }
    }
    public let label: Label
    public let role: ButtonRole?
    package let action: () -> Void
    public func trigger() { action() }
}

public struct ToggleStyleConfiguration {
    public struct Label: View {
        package let content: AnyView
        public var body: some View { content }
    }
    public let label: Label
    @Binding public var isOn: Bool
    public var isMixed: Bool { false }

    package init(label: Label, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }
}

public struct Label<Title: View, Icon: View>: PrimitiveView {
    package var title: Title
    package var icon: Icon

    public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {
        self.title = title()
        self.icon = icon()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let configuration = LabelStyleConfiguration(title: .init(content: AnyView(value.title)),
                                                     icon: .init(content: AnyView(value.icon)))
        let style = inputs.context.environment.labelStyle
        let result = style?(configuration) ?? AnyView(DefaultLabelStyle().makeBody(configuration: configuration))
        return AnyView._makeView(view: inputs.context.source(result, path: inputs.path + "/label-style"),
                                 inputs: inputs)
    }
}
extension Label where Title == Text, Icon == Image {
    public init(_ title: LocalizedStringKey, systemImage: String) {
        self.init(title: { Text(title) }, icon: { Image(systemName: systemImage) })
    }
    public init<S: StringProtocol>(_ title: S, systemImage: String) {
        self.init(title: { Text(title) }, icon: { Image(systemName: systemImage) })
    }
}

public struct DefaultLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}
public struct TitleOnlyLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.title }
}
public struct IconOnlyLabelStyle: LabelStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.icon }
}
extension LabelStyle where Self == DefaultLabelStyle { public static var automatic: Self { Self() } }
extension LabelStyle where Self == TitleOnlyLabelStyle { public static var titleOnly: Self { Self() } }
extension LabelStyle where Self == IconOnlyLabelStyle { public static var iconOnly: Self { Self() } }

private struct PrimitiveButton<Label: View>: PrimitiveView {
    let action: () -> Void
    let role: ButtonRole?
    let label: Label
    let padding: CGSize
    let bezel: Bool
    var prominent = false
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let child = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                        path: inputs.path + "/primitive-label")).node
        let environment = inputs.context.environment
        let scale = environment.controlSize.scale
        let inset = CGSize(width: value.padding.width * scale, height: value.padding.height * scale)
        let layout = ButtonPresentation(path: inputs.path, action: value.action,
            inset: inset, bezel: value.bezel, border: environment._buttonBorderShape,
            repeats: environment.buttonRepeatBehavior == .enabled, role: value.role)
        let node = LayoutNode(.button(layout), children: [child])
        node.enabled = inputs.context.environment.isEnabled
        if value.prominent { node.controlTint = inputs.context.environment.tintColor ?? .accentColor }
        if let shortcut = inputs.context.environment.keyboardShortcut {
            node.keyboardShortcut = (shortcut, inputs.context.environment.layoutDirection)
        }
        node.focusTarget = FocusTarget(path: inputs.path, enabled: node.enabled, activate: value.action)
        return .init(node)
    }
}

public struct PlainButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role,
                        label: configuration.label, padding: .zero, bezel: false)
    }
}
public struct BorderlessButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role, label: configuration.label,
                        padding: CGSize(width: 3, height: 2), bezel: false)
    }
}

public struct LinkButtonStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role,
                        label: configuration.label.foregroundStyle(Color.accentColor),
                        padding: .zero, bezel: false)
    }
}
public struct BorderedButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role,
                        label: configuration.label, padding: CGSize(width: 10, height: 6), bezel: true)
    }
}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role,
                        label: configuration.label, padding: CGSize(width: 10, height: 6),
                        bezel: true, prominent: true)
    }
}
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { public static var bordered: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { Self() } }

public struct DefaultButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PrimitiveButton(action: configuration.action, role: configuration.role, label: configuration.label,
                        padding: CGSize(width: 10, height: 6), bezel: true)
    }
}
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { public static var borderless: Self { Self() } }
extension PrimitiveButtonStyle where Self == LinkButtonStyle { public static var link: Self { Self() } }
extension PrimitiveButtonStyle where Self == DefaultButtonStyle { public static var automatic: Self { Self() } }

struct DefaultToggle<Label: View>: PrimitiveView {
    let isOn: Binding<Bool>
    let label: Label
    var drawsSwitch = false
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                        path: inputs.path + "/default-label")).node
        let node = LayoutNode(.toggle({ value.isOn.wrappedValue }, { value.isOn.wrappedValue = $0 }),
                              children: [label])
        node.enabled = inputs.context.environment.isEnabled
        node.drawsSwitch = value.drawsSwitch
        node.controlTint = inputs.context.environment.tintColor
        node.controlScale = inputs.context.environment.controlSize.scale
        node.focusTarget = FocusTarget(path: inputs.path, enabled: node.enabled, activate: { value.isOn.wrappedValue.toggle() })
        return .init(node)
    }
}
public struct DefaultToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        DefaultToggle(isOn: configuration.$isOn, label: configuration.label)
    }
}
extension ToggleStyle where Self == DefaultToggleStyle { public static var automatic: Self { Self() } }

private enum LabelStyleKey: EnvironmentKey {
    static let defaultValue: ((LabelStyleConfiguration) -> AnyView)? = nil
}
private enum ButtonStyleKey: EnvironmentKey {
    static let defaultValue: ((ButtonStyleConfiguration) -> AnyView)? = nil
}
private enum PrimitiveButtonStyleKey: EnvironmentKey {
    static let defaultValue: ((PrimitiveButtonStyleConfiguration) -> AnyView)? = nil
}
private enum ToggleStyleKey: EnvironmentKey {
    static let defaultValue: ((ToggleStyleConfiguration) -> AnyView)? = nil
}

extension EnvironmentValues {
    package var labelStyle: ((LabelStyleConfiguration) -> AnyView)? {
        get { self[LabelStyleKey.self] }
        set { self[LabelStyleKey.self] = newValue }
    }
    package var buttonStyle: ((ButtonStyleConfiguration) -> AnyView)? {
        get { self[ButtonStyleKey.self] }
        set { self[ButtonStyleKey.self] = newValue }
    }
    package var primitiveButtonStyle: ((PrimitiveButtonStyleConfiguration) -> AnyView)? {
        get { self[PrimitiveButtonStyleKey.self] }
        set { self[PrimitiveButtonStyleKey.self] = newValue }
    }
    package var toggleStyle: ((ToggleStyleConfiguration) -> AnyView)? {
        get { self[ToggleStyleKey.self] }
        set { self[ToggleStyleKey.self] = newValue }
    }
}

extension View {
    public func labelStyle<S: LabelStyle>(_ style: S) -> some View {
        environment(\.labelStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
    public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View {
        environment(\.primitiveButtonStyle, nil)
            .environment(\.buttonStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
    public func buttonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View {
        environment(\.buttonStyle, nil)
            .environment(\.primitiveButtonStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
    public func toggleStyle<S: ToggleStyle>(_ style: S) -> some View {
        environment(\.toggleStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
}

package struct ButtonPresentation {
    let path: String
    let action: () -> Void
    let inset: CGSize
    let bezel: Bool
    let border: ButtonBorderShape
    let repeats: Bool
    var role: ButtonRole? = nil
}
