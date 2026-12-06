// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

@frozen public struct SubmitTriggers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static var text: Self { Self(rawValue: 1) }
    public static var search: Self { Self(rawValue: 2) }
}

private struct SubmitHandler {
    var triggers: SubmitTriggers
    var action: () -> Void
}
private enum SubmitHandlerKey: EnvironmentKey { static let defaultValue: [SubmitHandler] = [] }

private struct SubmitWriter<Content: View>: PrimitiveView {
    let handler: SubmitHandler
    let content: Content

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[SubmitHandlerKey.self].append(view.value.value.handler)
        defer { inputs.context.environment = environment }
        return Content._makeView(view: view[\.content], inputs: .init(context: inputs.context,
            path: inputs.path + "/submit"))
    }
}
extension View {
    nonisolated public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View {
        SubmitWriter(handler: SubmitHandler(triggers: triggers, action: action), content: self)
    }
}

public protocol TextFieldStyle {
    associatedtype Body: View
    @ViewBuilder func _body(configuration: TextField<_Label>) -> Body
}

@frozen public struct _Label: PrimitiveView {
    @usableFromInline var content: AnyView
    package init<V: View>(_ content: V) { self.content = AnyView(content) }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        AnyView._makeView(view: view[\.content], inputs: inputs)
    }
}

private enum PlainFieldKey: EnvironmentKey { static let defaultValue = false }
private struct StyledField: PrimitiveView {
    var field: TextField<_Label>
    var plain: Bool
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[PlainFieldKey.self] = view.value.value.plain
        defer { inputs.context.environment = environment }
        return TextField<_Label>._makeView(view: view[\.field], inputs: inputs)
    }
}

public struct PlainTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<_Label>) -> some View { StyledField(field: configuration, plain: true) }
}
public struct RoundedBorderTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<_Label>) -> some View { StyledField(field: configuration, plain: false) }
}
extension TextFieldStyle where Self == PlainTextFieldStyle {
    public static var plain: Self { .init() }
}
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle {
    public static var roundedBorder: Self { .init() }
}

private enum TextFieldStyleKey: EnvironmentKey {
    static let defaultValue: ((TextField<_Label>) -> AnyView)? = nil
}
private enum DisableAutocorrectionKey: EnvironmentKey { static let defaultValue: Bool? = nil }

extension EnvironmentValues {
    public var disableAutocorrection: Bool? {
        get { self[DisableAutocorrectionKey.self] }
        set { self[DisableAutocorrectionKey.self] = newValue }
    }
}
extension View {
    nonisolated public func disableAutocorrection(_ disable: Bool?) -> some View {
        environment(\.disableAutocorrection, disable)
    }
    nonisolated public func autocorrectionDisabled(_ disable: Bool = true) -> some View {
        disableAutocorrection(disable)
    }
}
extension EnvironmentValues {
    fileprivate var fieldStyle: ((TextField<_Label>) -> AnyView)? {
        get { self[TextFieldStyleKey.self] }
        set { self[TextFieldStyleKey.self] = newValue }
    }
}
extension View {
    nonisolated public func textFieldStyle<S: TextFieldStyle>(_ style: S) -> some View {
        environment(\.fieldStyle, { AnyView(style._body(configuration: $0)) })
    }
}

public struct TextField<Label: View>: PrimitiveView {
    var text: Binding<String>
    var label: Label
    var prompt: Text?
    var axis: Axis
    var restoresFormattedValue: Bool
    var editing: (Bool) -> Void
    var commit: () -> Void

    fileprivate init(text: Binding<String>, label: Label, prompt: Text?, axis: Axis = .horizontal,
                     restoresFormattedValue: Bool = false, editing: @escaping (Bool) -> Void = { _ in },
                     commit: @escaping () -> Void = {}) {
        self.text = text
        self.label = label
        self.prompt = prompt
        self.axis = axis
        self.restoresFormattedValue = restoresFormattedValue
        self.editing = editing
        self.commit = commit
    }

    nonisolated public init(text: Binding<String>, @ViewBuilder label: () -> Label) {
        self.init(text: text, prompt: nil, label: label)
    }

    nonisolated public init(text: Binding<String>, prompt: Text? = nil, @ViewBuilder label: () -> Label) {
        self.init(text: text, label: label(), prompt: prompt)
    }

    nonisolated public init(text: Binding<String>, prompt: Text? = nil, axis: Axis,
                            @ViewBuilder label: () -> Label) {
        self.init(text: text, label: label(), prompt: prompt, axis: axis)
    }

    nonisolated public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput>, format: F,
                                                     prompt: Text? = nil, @ViewBuilder label: () -> Label)
    where F.FormatOutput == String {
        let text = Binding<String>(get: { format.format(value.wrappedValue) }, set: { string, transaction in
            guard let parsed = try? format.parseStrategy.parse(string) else { return }
            var binding = value
            binding.transaction = transaction
            binding.wrappedValue = parsed
        })
        self.init(text: text, label: label(), prompt: prompt, restoresFormattedValue: true)
    }

    nonisolated public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput?>, format: F,
                                                     prompt: Text? = nil, @ViewBuilder label: () -> Label)
    where F.FormatOutput == String {
        let text = Binding<String>(get: { value.wrappedValue.map(format.format) ?? "" }, set: { string, transaction in
            var binding = value
            binding.transaction = transaction
            if string.isEmpty {
                binding.wrappedValue = nil
            } else if let parsed = try? format.parseStrategy.parse(string) {
                binding.wrappedValue = parsed
            }
        })
        self.init(text: text, label: label(), prompt: prompt, restoresFormattedValue: true)
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let environment = inputs.context.environment
        if let style = environment.fieldStyle {
            inputs.context.environment.fieldStyle = nil
            defer { inputs.context.environment = environment }
            let field = TextField<_Label>(text: value.text, label: _Label(value.label), prompt: value.prompt,
                                          axis: value.axis, restoresFormattedValue: value.restoresFormattedValue,
                                          editing: value.editing, commit: value.commit)
            return AnyView._makeView(view: inputs.context.source(style(field), path: inputs.path + "/text-field-style"),
                                     inputs: .init(context: inputs.context, path: inputs.path + "/text-field-style"))
        }
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/text-field-label")).node
        let title = label.frames().filter { $0.kind == "text" }.map(\.text).joined(separator: " ")
        let prompt = value.prompt?.plainString ?? title
        let field = inputs.context.textField(path: inputs.path)
        field.configure(text: value.text, prompt: prompt, axis: value.axis, editing: value.editing,
                        commit: value.commit, restoresFormattedValue: value.restoresFormattedValue, environment: environment)
        let node = LayoutNode(.textField(field.view))
        node.controlScale = environment.controlSize.scale
        if value.axis == .vertical, let font = field.view.font {
            let lineHeight = ceil(font.ascender - font.descender + font.leading)
            node.minimumTextFieldHeight = environment.textLineBounds.reservedHeight(
                singleLine: max(lineHeight, 20 * node.controlScale), lineHeight: lineHeight)
        }
        return .init(node)
    }
}

extension TextField where Label == Text {
    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, text: Binding<String>) {
        self.init(title, text: text, prompt: nil)
    }

    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, text: Binding<String>, prompt: Text?) {
        self.init(text: text, label: Text(title), prompt: prompt, editing: { _ in }, commit: {})
    }

    public init<S: StringProtocol>(_ title: S, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void = { _ in },
                                  onCommit: @escaping () -> Void = {}) {
        self.init(text: text, label: Text(title), prompt: nil, editing: onEditingChanged, commit: onCommit)
    }
    public init(_ titleKey: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void,
                onCommit: @escaping () -> Void) {
        self.init(text: text, label: Text(titleKey), prompt: nil, editing: onEditingChanged, commit: onCommit)
    }
    public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.init(text: text, label: Text(titleKey), prompt: prompt, editing: { _ in }, commit: {})
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, prompt: Text?) {
        self.init(text: text, prompt: prompt) { Text(title) }
    }

    nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, axis: Axis) {
        self.init(titleKey, text: text, prompt: nil, axis: axis)
    }

    nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text?, axis: Axis) {
        self.init(text: text, prompt: prompt, axis: axis) { Text(titleKey) }
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, axis: Axis) {
        self.init(title, text: text, prompt: nil, axis: axis)
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, prompt: Text?, axis: Axis) {
        self.init(text: text, prompt: prompt, axis: axis) { Text(title) }
    }

    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, text: Binding<String>, axis: Axis) {
        self.init(title, text: text, prompt: nil, axis: axis)
    }

    @_disfavoredOverload
    nonisolated public init(_ title: LocalizedStringResource, text: Binding<String>, prompt: Text?, axis: Axis) {
        self.init(text: text, prompt: prompt, axis: axis) { Text(title) }
    }

    nonisolated public init<F: ParseableFormatStyle>(_ titleKey: LocalizedStringKey, value: Binding<F.FormatInput>,
                                                     format: F, prompt: Text? = nil) where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(titleKey) }
    }

    nonisolated public init<F: ParseableFormatStyle>(_ titleKey: LocalizedStringKey, value: Binding<F.FormatInput?>,
                                                     format: F, prompt: Text? = nil) where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(titleKey) }
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol, F: ParseableFormatStyle>(_ title: S, value: Binding<F.FormatInput>,
                                                                       format: F, prompt: Text? = nil)
    where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(title) }
    }

    @_disfavoredOverload
    nonisolated public init<S: StringProtocol, F: ParseableFormatStyle>(_ title: S, value: Binding<F.FormatInput?>,
                                                                       format: F, prompt: Text? = nil)
    where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(title) }
    }

    @_disfavoredOverload
    nonisolated public init<F: ParseableFormatStyle>(_ title: LocalizedStringResource, value: Binding<F.FormatInput>,
                                                     format: F, prompt: Text? = nil) where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(title) }
    }

    @_disfavoredOverload
    nonisolated public init<F: ParseableFormatStyle>(_ title: LocalizedStringResource, value: Binding<F.FormatInput?>,
                                                     format: F, prompt: Text? = nil) where F.FormatOutput == String {
        self.init(value: value, format: format, prompt: prompt) { Text(title) }
    }
}

extension Text {
    var plainString: String {
        switch storage {
        case let .verbatim(text): text
        case let .anyTextStorage(text): text.runs.map(\.string).joined()
        }
    }
}

package final class MountedTextField: NSObject, NSTextFieldDelegate, MountedRecord {
    package let subgraph: Subgraph
    let view: NSTextField
    private var value: Binding<String>?
    private var editing: ((Bool) -> Void)?
    private var submitted: (() -> Void)?
    private var font: Font?
    private var plain: Bool?
    private var valid = true
    private var disableAutocorrection: Bool?
    private var restoresFormattedValue = false

    init(context: HostingContext) {
        subgraph = Subgraph(graph: context.graph)
        view = NSTextField(frame: .zero)
        super.init()
        view.delegate = self
        view.target = self
        view.action = NSSelectorFromString("commitText:")
        view.isContinuous = _cocoaBool(true)
    }

    func configure(text: Binding<String>, prompt: String, axis: Axis, editing: @escaping (Bool) -> Void,
                   commit: @escaping () -> Void, restoresFormattedValue: Bool, environment: EnvironmentValues) {
        value = text
        self.editing = editing
        self.restoresFormattedValue = restoresFormattedValue
        disableAutocorrection = environment.disableAutocorrection
        applyAutocorrection()
        view.isEnabled = _cocoaBool(environment.isEnabled)
        view.controlSize = environment.controlSize.appKitSize
        view.usesSingleLineMode = _cocoaBool(axis == .horizontal)
        view.wraps = _cocoaBool(axis == .vertical)
        view.maximumNumberOfLines = axis == .vertical ? (environment.lineLimit ?? 0) : 1
        let actions = environment[SubmitHandlerKey.self].filter { $0.triggers.contains(.text) }
        submitted = { actions.forEach { $0.action() }; commit() }
        if view.placeholderString != prompt { view.placeholderString = prompt }
        if view.currentEditor == nil && view.stringValue != text.wrappedValue { view.stringValue = text.wrappedValue }
        let desiredFont = environment.font ?? (environment.controlSize == .regular
            ? .body : .system(size: 13 * environment.controlSize.scale))
        if font != desiredFont { font = desiredFont; view.font = desiredFont.platformFont() }
        let desiredPlain = environment[PlainFieldKey.self]
        if plain != desiredPlain {
            plain = desiredPlain
            view.isBezeled = _cocoaBool(!desiredPlain)
            view.isBordered = _cocoaBool(false)
            view.drawsBackground = _cocoaBool(!desiredPlain)
        }
    }

    private func applyAutocorrection() {
        guard let editor = view.currentEditor as? NSTextView else { return }
        let enabled = disableAutocorrection.map { !$0 } ??
            (_cocoaBoolValue(NSUserDefaults.standard().bool(forKey: "NSAutomaticSpellingCorrectionEnabled")))
        editor.isAutomaticSpellingCorrectionEnabled = _cocoaBool(enabled)
    }

    @objc package func controlTextDidBeginEditing(_ notification: NSNotification) {
        applyAutocorrection()
        editing?(true)
    }
    @objc package func controlTextDidChange(_ notification: NSNotification) { synchronize() }
    @objc package func controlTextDidEndEditing(_ notification: NSNotification) {
        finishEditing()
        editing?(false)
    }
    @objc private func commitText(_ sender: NSTextField) {
        finishEditing()
        submitted?()
    }

    private func finishEditing() {
        synchronize()
        if restoresFormattedValue, let value, view.currentEditor == nil {
            view.stringValue = value.wrappedValue
        }
    }

    private func synchronize() {
        if let value, let text = view.stringValue, value.wrappedValue != text { value.wrappedValue = text }
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        view.delegate = nil; view.target = nil; view.removeFromSuperview()
        subgraph.invalidate()
    }
}
