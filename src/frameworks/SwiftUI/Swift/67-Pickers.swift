// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation
package import OpenAttributeGraphShims

public protocol PickerStyle { static var _usesSegments: Bool { get } }
public struct MenuPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { false }
}
public struct SegmentedPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { true }
}
public struct DefaultPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { false }
}
public struct RadioGroupPickerStyle: PickerStyle {
    public init() {}
    public static var _usesSegments: Bool { false }
}
extension PickerStyle where Self == MenuPickerStyle { public static var menu: Self { .init() } }
extension PickerStyle where Self == SegmentedPickerStyle { public static var segmented: Self { .init() } }
extension PickerStyle where Self == DefaultPickerStyle { public static var automatic: Self { .init() } }
extension PickerStyle where Self == RadioGroupPickerStyle { public static var radioGroup: Self { .init() } }

package enum PickerPresentation: UInt8 { case menu, segmented, pullDown, radioVertical, radioHorizontal }
private enum PickerPresentationKey: EnvironmentKey { static let defaultValue = PickerPresentation.menu }
private enum HorizontalRadioGroupKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var pickerPresentation: PickerPresentation {
        get { self[PickerPresentationKey.self] }
        set { self[PickerPresentationKey.self] = newValue }
    }
    var horizontalRadioGroup: Bool {
        get { self[HorizontalRadioGroupKey.self] }
        set { self[HorizontalRadioGroupKey.self] = newValue }
    }
}
extension View {
    nonisolated public func pickerStyle<S: PickerStyle>(_ style: S) -> some View {
        let presentation: PickerPresentation = style is RadioGroupPickerStyle ? .radioVertical
            : S._usesSegments ? .segmented : .menu
        return environment(\.pickerPresentation, presentation)
    }

    nonisolated public func horizontalRadioGroupLayout() -> some View {
        environment(\.horizontalRadioGroup, true)
    }
}

@frozen public struct _TraitWritingModifier<Trait: _ViewTraitKey>: ViewModifier {
    public let value: Trait.Value
    public init(value: Trait.Value) { self.value = value }
    public func body(content: Content) -> Never { preconditionFailure("View trait is a primitive modifier") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let result = body(_Graph(), inputs)
        apply(modifier.value.value.value, to: result.node)
        return result
    }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let result = body(_Graph(), inputs)
        let value = modifier.value.value.value
        for node in result.nodes { apply(value, to: node) }
        return result
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }

    private static func apply(_ value: Trait.Value, to node: LayoutNode) {
        let key = ObjectIdentifier(Trait.self)
        node.viewTraits[key] = value
        if key == ObjectIdentifier(LayoutPriorityTraitKey.self), let priority = value as? Double {
            node.layoutPriority = priority
        }
    }
}

public struct TagValueTraitKey<V: Hashable>: _ViewTraitKey {
    @frozen public enum Value { case untagged, tagged(V) }
    public static var defaultValue: Value { .untagged }
}
extension View {
    nonisolated public func _trait<Trait: _ViewTraitKey>(_ key: Trait.Type, _ value: Trait.Value) -> some View {
        modifier(_TraitWritingModifier<Trait>(value: value))
    }
    nonisolated public func tag<V: Hashable>(_ tag: V) -> some View {
        _trait(TagValueTraitKey<V>.self, .tagged(tag))
    }
}

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: PrimitiveView {
    var selection: Binding<SelectionValue>
    var label: Label
    var content: Content

    public init(selection: Binding<SelectionValue>, label: Label, @ViewBuilder content: () -> Content) {
        self.selection = selection; self.label = label; self.content = content()
    }
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(selection: selection, label: label(), content: content)
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let selection = view.value.value.selection
        let environment = inputs.context.environment
        let options = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/options"))).nodes
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/picker-label")).node
        var values: [SelectionValue] = [], titles: [String] = []
        for (index, option) in options.enumerated() {
            let tag = option.viewTraits[ObjectIdentifier(TagValueTraitKey<SelectionValue>.self)]
                as? TagValueTraitKey<SelectionValue>.Value
            let value: SelectionValue?
            if case let .tagged(explicit) = tag { value = explicit }
            else { value = option.collectionIdentity?.base as? SelectionValue ?? (index as? SelectionValue) }
            guard let value else { continue }
            titles.append(option.controlTitle); values.append(value)
        }
        let presentation = environment.pickerPresentation
        let mode = presentation == .radioVertical && environment.horizontalRadioGroup ? .radioHorizontal : presentation
        let native = inputs.context.picker(path: inputs.path, mode: mode)
        native.configure(titles: titles, selected: values.firstIndex(of: selection.wrappedValue),
                         environment: environment) { index in
            if values.indices.contains(index) { selection.wrappedValue = values[index] }
        }
        return .init(LayoutNode(.row(.center, 8), children: [label, native.node()]))
    }
}
extension Picker where Label == Text {
    public init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, label: Text(titleKey), content: content)
    }
    public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, label: Text(title), content: content)
    }
}

public protocol MenuStyle { static var _hasBezel: Bool { get } }
public struct BorderlessButtonMenuStyle: MenuStyle {
    public init() {}
    public static var _hasBezel: Bool { false }
}
public struct ButtonMenuStyle: MenuStyle {
    public init() {}
    public static var _hasBezel: Bool { true }
}
extension MenuStyle where Self == BorderlessButtonMenuStyle { public static var borderlessButton: Self { .init() } }
extension MenuStyle where Self == ButtonMenuStyle { public static var button: Self { .init() } }
private enum MenuIndicatorKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
private enum MenuBezelKey: EnvironmentKey { static let defaultValue = true }
@available(macOS 13.0, *)
public struct MenuOrder: Hashable, Sendable {
    private let value: UInt8
    public static let automatic = Self(value: 0)
    public static let fixed = Self(value: 1)
}
@available(macOS 13.0, *)
private enum MenuOrderKey: EnvironmentKey { static let defaultValue = MenuOrder.automatic }
@available(macOS 13.0, *)
extension EnvironmentValues {
    public var menuOrder: MenuOrder {
        get { self[MenuOrderKey.self] }
        set { self[MenuOrderKey.self] = newValue }
    }
}
extension EnvironmentValues {
    public var menuIndicatorVisibility: Visibility {
        get { self[MenuIndicatorKey.self] }
        set { self[MenuIndicatorKey.self] = newValue }
    }
}
extension View {
    nonisolated public func menuStyle<S: MenuStyle>(_ style: S) -> some View {
        MenuStyleWriter(content: self, hasBezel: S._hasBezel)
    }
    nonisolated public func menuIndicator(_ visibility: Visibility) -> some View { environment(\.menuIndicatorVisibility, visibility) }
    @available(macOS 13.0, *)
    nonisolated public func menuOrder(_ order: MenuOrder) -> some View { environment(\.menuOrder, order) }
}

private struct MenuStyleWriter<Content: View>: PrimitiveView {
    var content: Content
    var hasBezel: Bool
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let environment = inputs.context.environment
        inputs.context.environment[MenuBezelKey.self] = view.value.value.hasBezel
        defer { inputs.context.environment = environment }
        return Content._makeView(view: view[\.content], inputs: inputs)
    }
}

public struct Menu<Label: View, Content: View>: PrimitiveView {
    var label: Label
    var content: Content
    private var primaryAction: (() -> Void)?
    nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label(); self.content = content()
    }
    nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label,
                            primaryAction: @escaping () -> Void) {
        self.init(content: content, label: label)
        self.primaryAction = primaryAction
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                      path: inputs.path + "/menu-label")).node
        let list = Content._makeViewList(view: view[\.content], inputs: .init(base:
            .init(context: inputs.context, path: inputs.path + "/menu-options"))).nodes
        let items = list.flatMap { $0.menuActions }
        let native = inputs.context.picker(path: inputs.path, mode: .pullDown)
        let environment = inputs.context.environment
        let primary = view.value.value.primaryAction
        native.configure(titles: [primary == nil ? label.controlTitle : ""] + items.map(\.0), selected: nil,
                         separators: items.enumerated().compactMap { $0.element.1 == nil ? $0.offset + 1 : nil },
                         environment: environment) { index in
            if items.indices.contains(index - 1) { items[index - 1].1?() }
        }
        native.configureMenuStyle(bezel: environment[MenuBezelKey.self], indicator: environment.menuIndicatorVisibility != .hidden)
        let menu = native.node()
        guard let primary else { return .init(menu) }
        let button = Button(action: primary) { view.value.value.label }
        let path = inputs.path + "/menu-primary"
        let primaryNode = Button<Label>._makeView(view: inputs.context.source(button, path: path),
                                                 inputs: .init(context: inputs.context, path: path)).node
        return .init(LayoutNode(.row(.center, 2), children: [primaryNode, menu]))
    }
}
extension Menu {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(content: content) { Text(titleKey) }
    }
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) where Label == Text {
        self.init(content: content) { Text(title) }
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content,
                            primaryAction: @escaping () -> Void) where Label == Text {
        self.init(content: content, label: { Text(titleKey) }, primaryAction: primaryAction)
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content,
                            primaryAction: @escaping () -> Void) where Label == Text {
        self.init(content: content, label: { Text(title) }, primaryAction: primaryAction)
    }
}

extension LayoutNode {
    var controlTitle: String { frames().filter { $0.kind == "text" }.map(\.text).joined(separator: " ") }
    var menuActions: [(String, (() -> Void)?)] {
        switch kind {
        case let .button(button): [(controlTitle, button.action)]
        case .divider: [("", nil)]
        default: children.flatMap(\.menuActions)
        }
    }
}

package final class MountedPicker: NSObject, MountedRecord {
    package let subgraph: Subgraph
    private let control: NSControl
    private let mode: PickerPresentation
    private var titles: [String] = []
    private var action: ((Int) -> Void)?
    private var separators: [Int] = []
    private var valid = true

    init(context: HostingContext, mode: PickerPresentation) {
        subgraph = Subgraph(graph: context.graph)
        self.mode = mode
        switch mode {
        case .segmented:
            control = NSSegmentedControl(frame: .zero)
        case .radioVertical, .radioHorizontal:
            let cell = NSButtonCell(textCell: "")
            cell?.buttonType = NSButtonTypeRadio
            let matrix = NSMatrix(frame: .zero, mode: NSRadioModeMatrix, prototype: cell,
                                  numberOfRows: 0, numberOfColumns: 0)!
            matrix.allowsEmptySelection = _cocoaBool(true)
            matrix.intercellSpacing = CGSize(width: 8, height: 3)
            control = matrix
        case .menu, .pullDown:
            control = NSPopUpButton(frame: .zero, pullsDown: _cocoaBool(mode == .pullDown))
        }
        super.init()
        control.target = self
        control.action = NSSelectorFromString("choose:")
    }

    func configure(titles: [String], selected: Int?, separators: [Int] = [],
                   environment: EnvironmentValues, action: @escaping (Int) -> Void) {
        self.action = action
        control.isEnabled = _cocoaBool(environment.isEnabled)
        control.controlSize = environment.controlSize.appKitSize
        if titles != self.titles || separators != self.separators {
            self.titles = titles
            self.separators = separators
            if let popup = control as? NSPopUpButton, let menu = NSMenu(title: "") {
                let separatorIndices = Set(separators)
                for (index, title) in titles.enumerated() {
                    if separatorIndices.contains(index) {
                        menu.add(NSMenuItem.separator())
                    } else if let item = NSMenuItem(title: title, action: nil, keyEquivalent: "") {
                        menu.add(item)
                    }
                }
                popup.menu = menu
            } else if let segments = control as? NSSegmentedControl {
                segments.segmentCount = titles.count
                for (index, title) in titles.enumerated() { segments.setLabel(title, forSegment: index) }
            } else if let matrix = control as? NSMatrix {
                let horizontal = mode == .radioHorizontal
                matrix.renewRows(horizontal ? min(1, titles.count) : titles.count,
                                 columns: horizontal ? titles.count : min(1, titles.count))
                for (index, title) in titles.enumerated() {
                    let cell = matrix.cell(atRow: horizontal ? 0 : index, column: horizontal ? index : 0)
                    (cell as? NSButtonCell)?.title = title
                }
            }
        }
        if let popup = control as? NSPopUpButton, let selected, popup.indexOfSelectedItem != selected {
            popup.selectItem(at: selected)
        } else if let segments = control as? NSSegmentedControl {
            segments.selectedSegment = selected ?? -1
        } else if let matrix = control as? NSMatrix {
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize(forControlSize: environment.controlSize.appKitSize))
            var size = CGSize(width: 18, height: 18)
            for case let cell as NSButtonCell in matrix.cells ?? [] {
                if cell.font !== font { cell.font = font }
                if _cocoaBoolValue(cell.isEnabled) != environment.isEnabled {
                    cell.isEnabled = _cocoaBool(environment.isEnabled)
                }
                size.width = max(size.width, cell.cellSize.width)
                size.height = max(size.height, cell.cellSize.height)
            }
            if matrix.cellSize != size { matrix.cellSize = size }
            let horizontal = mode == .radioHorizontal
            if let selected, (horizontal ? matrix.selectedColumn : matrix.selectedRow) != selected {
                matrix.selectCell(atRow: horizontal ? 0 : selected, column: horizontal ? selected : 0)
            } else if selected == nil, matrix.selectedRow >= 0 {
                matrix.deselectAllCells()
            }
        }
    }

    func configureMenuStyle(bezel: Bool, indicator: Bool) {
        guard let popup = control as? NSPopUpButton else { return }
        popup.isBordered = _cocoaBool(bezel)
        if let cell = popup.cell as? NSPopUpButtonCell {
            cell.showsBorderOnlyWhileMouseInside = _cocoaBool(!bezel && indicator)
        }
    }
    @objc private func choose(_ sender: NSControl) {
        guard _cocoaBoolValue(sender.isEnabled) else { return }
        if let popup = sender as? NSPopUpButton { action?(popup.indexOfSelectedItem) }
        else if let segments = sender as? NSSegmentedControl { action?(segments.selectedSegment) }
        else if let matrix = sender as? NSMatrix {
            action?(mode == .radioHorizontal ? matrix.selectedColumn : matrix.selectedRow)
        }
    }

    func node() -> LayoutNode {
        LayoutNode(.platform(control, { [control] proposal in
            let natural = (control as? NSMatrix)?.intrinsicContentSize ?? control.fittingSize
            return CGSize(width: proposal.width ?? max(38, natural.width), height: max(20, natural.height))
        }))
    }

    package func invalidate() {
        guard valid else { return }
        valid = false
        control.target = nil; control.removeFromSuperview(); subgraph.invalidate()
    }
}

public struct ColorPicker<Label: View>: View {
    private let label: Label
    private let selection: Binding<NSColor>
    private let supportsOpacity: Bool

    nonisolated public init(selection: Binding<Color>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.supportsOpacity = supportsOpacity
        self.selection = Binding(get: {
            let value = selection.wrappedValue
            return NSColor(red: value.red, green: value.green, blue: value.blue, alpha: value.opacity)
        }, set: { selection.wrappedValue = Color(nsColor: $0) })
    }

    nonisolated public init(selection: Binding<CGColor>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.supportsOpacity = supportsOpacity
        self.selection = Binding(get: {
            NSColor(cgColor: selection.wrappedValue) ?? NSColor(red: 0, green: 0, blue: 0, alpha: 1)
        }, set: { color in
            if let value = color.cgColor { selection.wrappedValue = value }
        })
    }

    public var body: some View {
        HStack {
            label
            HostedColorWell(selection: selection, supportsOpacity: supportsOpacity)
        }
    }
}

extension ColorPicker where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Color>, supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(titleKey) }
    }
    @_disfavoredOverload nonisolated public init(_ title: LocalizedStringResource, selection: Binding<Color>,
                                                  supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(title) }
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Color>,
                                                                    supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(verbatim: String(title)) }
    }
    nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<CGColor>, supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(titleKey) }
    }
    @_disfavoredOverload nonisolated public init(_ title: LocalizedStringResource, selection: Binding<CGColor>,
                                                  supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(title) }
    }
    @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<CGColor>,
                                                                    supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(verbatim: String(title)) }
    }
}

private struct HostedColorWell: NSViewRepresentable {
    let selection: Binding<NSColor>
    let supportsOpacity: Bool

    final class Coordinator: NSObject {
        var update: ((NSColor) -> Void)?

        @objc func choose(_ sender: NSColorWell) {
            guard _cocoaBoolValue(sender.isEnabled), let color = sender.color else { return }
            update?(color)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(frame: .zero)!
        well.target = context.coordinator
        well.action = NSSelectorFromString("choose:")
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        well.isEnabled = _cocoaBool(context.environment.isEnabled)
        well.supportsAlpha = _cocoaBool(supportsOpacity)
        let selected = selection.wrappedValue
        let color = supportsOpacity ? selected : selected.withAlphaComponent(1)
        if well.color.map({ _cocoaBoolValue($0.isEqual(color)) }) != true { well.color = color }
        context.coordinator.update = { value in
            selection.wrappedValue = supportsOpacity ? value : value.withAlphaComponent(1)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSColorWell, context: Context) -> CGSize? {
        let scale = context.environment.controlSize.scale
        return CGSize(width: 44 * scale, height: 26 * scale)
    }

    static func dismantleNSView(_ well: NSColorWell, coordinator: Coordinator) {
        well.deactivate()
        well.target = nil
        coordinator.update = nil
    }
}
