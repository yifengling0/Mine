// SPDX-License-Identifier: MIT -- Color/Divider/Toggle/Image and layout modifiers with real measure/draw.
public import Foundation
public import CoreGraphics
public import AppKit
import MineSwiftUIHosting

public enum Edge: Int8, Hashable, CaseIterable {
    case top, leading, bottom, trailing

    public struct Set: OptionSet, Hashable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ edge: Edge) {
            switch edge {
            case .top: self = .top
            case .leading: self = .leading
            case .bottom: self = .bottom
            case .trailing: self = .trailing
            }
        }
        public static let top = Set(rawValue: 1 << 0)
        public static let leading = Set(rawValue: 1 << 1)
        public static let bottom = Set(rawValue: 1 << 2)
        public static let trailing = Set(rawValue: 1 << 3)
        public static let all: Set = [.top, .leading, .bottom, .trailing]
        public static let horizontal: Set = [.leading, .trailing]
        public static let vertical: Set = [.top, .bottom]
    }
}

@frozen public enum VerticalEdge: Int8, CaseIterable, Codable, Sendable {
    case top, bottom

    @frozen public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ edge: VerticalEdge) { rawValue = 1 << edge.rawValue }
        public static let top = Set(VerticalEdge.top)
        public static let bottom = Set(VerticalEdge.bottom)
        public static let all: Set = [.top, .bottom]
    }
}

public struct Color: Hashable, Sendable, PrimitiveView {
    package var red, green, blue, opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }
    public init(white: Double, opacity: Double = 1) { self.init(red: white, green: white, blue: white, opacity: opacity) }
    public init(nsColor: NSColor) {
        self.init(red: Double(nsColor.redComponent), green: Double(nsColor.greenComponent),
                  blue: Double(nsColor.blueComponent), opacity: Double(nsColor.alphaComponent))
    }
    public init(_ color: NSColor) { self.init(nsColor: color) }
    public init(_ name: String, bundle: NSBundle? = nil) {
        let library = bundle ?? NSBundle.main()
        if let asset = NSColor(named: name, bundle: library) { self.init(nsColor: asset) }
        else if let path = library?.path(forResource: name, ofType: "clr"),
           let data = NSData(contentsOfFile: path),
           let color = (try? NSKeyedUnarchiver.unarchivedObject(of: NSColor.self, from: data)) as? NSColor {
            self.init(nsColor: color)
        } else if let color = NSColor(catalogName: "System", colorName: name) {
            self.init(nsColor: color)
        } else { self = .clear }
    }
    public func opacity(_ value: Double) -> Color { Color(red: red, green: green, blue: blue, opacity: opacity * value) }

    public static let black = Color(white: 0)
    public static let white = Color(white: 1)
    public static let gray = Color(white: 0.5)
    public static let red = Color(red: 1, green: 0.23, blue: 0.19)
    public static let green = Color(red: 0.2, green: 0.78, blue: 0.35)
    public static let blue = Color(red: 0, green: 0.48, blue: 1)
    public static let cyan = Color(red: 0.2, green: 0.68, blue: 0.9)
    public static let orange = Color(red: 1, green: 0.58, blue: 0)
    public static let yellow = Color(red: 1, green: 0.8, blue: 0)
    public static let pink = Color(red: 1, green: 0.18, blue: 0.33)
    public static let purple = Color(red: 0.69, green: 0.32, blue: 0.87)
    public static let clear = Color(white: 0, opacity: 0)
    public static let primary = Color(white: 0)
    public static let secondary = Color(white: 0.45)
    public static let accentColor = Color.blue

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let color = view.value.value
        return .init(LayoutNode(.color(color.red, color.green, color.blue, color.opacity)))
    }
}

public struct Divider: PrimitiveView {
    public init() {}
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        .init(LayoutNode(.divider))
    }
}

public struct Toggle<Label: View>: PrimitiveView {
    package var isOn: Binding<Bool>
    package var label: Label
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self.isOn = isOn
        self.label = label()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let toggle = view.value.value
        let isOn = toggle.isOn
        let environment = inputs.context.environment
        if let style = environment.toggleStyle {
            inputs.context.environment.toggleStyle = nil
            defer { inputs.context.environment = environment }
            let configuration = ToggleStyleConfiguration(label: .init(content: AnyView(toggle.label)), isOn: isOn)
            let result = style(configuration)
            return AnyView._makeView(view: inputs.context.source(result, path: inputs.path + "/toggle-style"),
                                     inputs: inputs)
        }
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context, path: inputs.path + "/label")).node
        let node = LayoutNode(.toggle({ isOn.wrappedValue }, { isOn.wrappedValue = $0 }), children: [label])
        node.controlTint = environment.tintColor
        node.controlScale = environment.controlSize.scale
        node.enabled = environment.isEnabled
        node.focusTarget = FocusTarget(path: inputs.path, enabled: node.enabled, activate: { isOn.wrappedValue.toggle() })
        return .init(node)
    }
}
extension Toggle where Label == Text {
    public init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(title) }
    }
    public init<S>(_ title: S, isOn: Binding<Bool>) where S: StringProtocol {
        self.init(isOn: isOn) { Text(title) }
    }
}

public struct Image: PrimitiveView, Equatable {
    nonisolated public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.nsImage === rhs.nsImage && lhs.stretches == rhs.stretches && lhs.isSystemSymbol == rhs.isSystemSymbol &&
        lhs.explicitRendering == rhs.explicitRendering && lhs.symbolMode == rhs.symbolMode
    }
    public enum Orientation: UInt8, Hashable {
        case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored
    }
    package var nsImage: NSImage
    package var stretches: Bool
    package var isSystemSymbol = false
    private var explicitRendering: TemplateRenderingMode?
    private var symbolMode: SymbolRenderingMode?
    public init(nsImage: NSImage) {
        self.nsImage = nsImage
        self.stretches = false
    }
    public init(_ name: String, bundle: NSBundle? = nil) {
        self.nsImage = Self.load(name: name, bundle: bundle) ?? NSImage(size: .zero)
        self.stretches = false
    }
    public init(decorative name: String, bundle: NSBundle? = nil) { self.init(name, bundle: bundle) }
    public init(_ cgImage: CGImage, scale: CGFloat, orientation: Orientation = .up) {
        _ = orientation
        let size = CGSize(width: CGFloat(CGImageGetWidth(cgImage)) / max(scale, 0.0001),
                          height: CGFloat(CGImageGetHeight(cgImage)) / max(scale, 0.0001))
        self.nsImage = NSImage(cgImage: cgImage, size: size)
        self.stretches = false
    }
    private static func load(name: String, bundle: NSBundle?) -> NSImage? {
        guard let bundle else { return NSImage(named: name) }
        guard let object = name.withCString({ mine_hosting_bundle_image($0, Unmanaged.passUnretained(bundle).toOpaque()) })
        else { return nil }
        return Unmanaged<NSImage>.fromOpaque(object).takeUnretainedValue()
    }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let image = view.value.value
        let environment = inputs.context.environment
        let size = image.nsImage.size
        let ratio = image.isSystemSymbol ? environment.imageScale.multiplier * CGFloat((environment.font ?? .body).size) / 16 : 1
        let mode = image.symbolMode ?? environment.symbolRenderingMode
        let useTemplate = image.explicitRendering.map { $0 == .template } ??
                          (_cocoaBoolValue(image.nsImage.isTemplate()) && mode != .multicolor)
        return .init(LayoutNode(.image(image.nsImage, image.stretches,
            CGSize(width: size.width * ratio, height: size.height * ratio), useTemplate,
            environment.foregroundColor)))
    }

    public enum ResizingMode: Sendable { case tile, stretch }
    public enum TemplateRenderingMode: Sendable { case template, original }
    public enum Scale: Hashable, Sendable {
        case small, medium, large
        var multiplier: CGFloat { switch self { case .small: 0.8; case .medium: 1; case .large: 1.25 } }
    }

    public func resizable() -> Image { resizable(capInsets: EdgeInsets(), resizingMode: .stretch) }

    public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image {
        var result = self
        result.stretches = true
        if capInsets == EdgeInsets(), resizingMode == .stretch { return result }
        guard let configured = nsImage.copy() as? NSImage else { return result }
        func inset(_ value: CGFloat) -> CGFloat { value.isFinite ? max(0, value) : 0 }
        configured.capInsets = NSEdgeInsets(top: inset(capInsets.top), left: inset(capInsets.leading),
                                           bottom: inset(capInsets.bottom), right: inset(capInsets.trailing))
        configured.resizingMode = resizingMode == .tile ? NSImageResizingModeTile : NSImageResizingModeStretch
        result.nsImage = configured
        return result
    }

    public func renderingMode(_ mode: TemplateRenderingMode?) -> Image {
        var result = self; result.explicitRendering = mode; return result
    }

    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> Image {
        var result = self; result.symbolMode = mode; return result
    }
}

package struct SliderPresentation {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double?
    let editing: (Bool) -> Void

    func set(_ input: Double) {
        let amount = step.map { range.lowerBound + ((input-range.lowerBound)/$0).rounded()*$0 } ?? input
        value.wrappedValue = min(range.upperBound,max(range.lowerBound,amount))
    }
}

public struct Slider<Label: View, ValueLabel: View>: PrimitiveView {
    var presentation: SliderPresentation
    var label: Label
    var minimumValueLabel, maximumValueLabel: ValueLabel

    private init<V: BinaryFloatingPoint>(value: Binding<V>, range: ClosedRange<V>, step: Double?,
        editing: @escaping (Bool) -> Void, label: Label, minimum: ValueLabel, maximum: ValueLabel) {
        let lower = Double(range.lowerBound), upper = Double(range.upperBound)
        presentation = SliderPresentation(value: Binding(get: { Double(value.wrappedValue) },
            set: { value.wrappedValue = V($0) }), range: lower.isFinite && upper.isFinite ? lower...upper : 0...1,
            step: step.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, editing: editing)
        self.label = label
        minimumValueLabel = minimum
        maximumValueLabel = maximum
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context, path: inputs.path + "/label")).node
        let node = LayoutNode(.slider(view.value.value.presentation), children: [label])
        node.enabled = inputs.context.environment.isEnabled
        node.controlScale = inputs.context.environment.controlSize.scale
        return .init(node)
    }
}

extension Slider where ValueLabel == EmptyView {
    nonisolated public init<V>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
        onEditingChanged: @escaping (Bool) -> Void, @ViewBuilder label: () -> Label)
        where V: BinaryFloatingPoint, V.Stride: BinaryFloatingPoint {
        self.init(value: value, range: bounds, step: nil, editing: onEditingChanged,
                  label: label(), minimum: EmptyView(), maximum: EmptyView())
    }

    nonisolated public init<V>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
        @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in })
        where V: BinaryFloatingPoint, V.Stride: BinaryFloatingPoint {
        self.init(value: value, in: bounds, onEditingChanged: onEditingChanged, label: label)
    }
}

extension Slider where Label == EmptyView, ValueLabel == EmptyView {
    nonisolated public init<V>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V: BinaryFloatingPoint, V.Stride: BinaryFloatingPoint {
        self.init(value: value, in: bounds, onEditingChanged: onEditingChanged) { EmptyView() }
    }

    nonisolated public init<V>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V: BinaryFloatingPoint, V.Stride: BinaryFloatingPoint {
        self.init(value: value, range: bounds, step: Double(step), editing: onEditingChanged,
                  label: EmptyView(), minimum: EmptyView(), maximum: EmptyView())
    }
}

public struct ProgressView<Label: View, CurrentValueLabel: View>: PrimitiveView {
    private let fraction: Double?
    private let label: Label
    private let currentValueLabel: CurrentValueLabel

    private nonisolated init(fraction: Double?, label: Label, currentValueLabel: CurrentValueLabel) {
        self.fraction = fraction
        self.label = label
        self.currentValueLabel = currentValueLabel
    }

    nonisolated public init<Value: BinaryFloatingPoint>(value: Value?, total: Value = 1,
        @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel) {
        let fraction = value.flatMap { value -> Double? in
            guard total.isFinite, total > 0, !value.isNaN else { return nil }
            return Double(min(1, max(0, value / total)))
        }
        self.init(fraction: fraction, label: label(), currentValueLabel: currentValueLabel())
    }

    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let label = Label._makeView(view: view[\.label], inputs: .init(context: inputs.context,
                                                                  path: inputs.path + "/label")).node
        let currentValueLabel = CurrentValueLabel._makeView(view: view[\.currentValueLabel],
            inputs: .init(context: inputs.context, path: inputs.path + "/value-label")).node
        let environment = inputs.context.environment
        let node = LayoutNode(.progress(view.value.value.fraction ?? -1, environment.layoutDirection),
                              children: [label, currentValueLabel])
        node.controlScale = environment.controlSize.scale
        return .init(node)
    }
}

extension ProgressView where CurrentValueLabel == EmptyView {
    nonisolated public init() where Label == EmptyView { self.init { EmptyView() } }

    nonisolated public init(@ViewBuilder label: () -> Label) {
        self.init(fraction: nil, label: label(), currentValueLabel: EmptyView())
    }

    nonisolated public init<Value: BinaryFloatingPoint>(value: Value?, total: Value = 1,
        @ViewBuilder label: () -> Label) {
        self.init(value: value, total: total, label: label) { EmptyView() }
    }
}

extension ProgressView where Label == EmptyView, CurrentValueLabel == EmptyView {
    nonisolated public init<Value: BinaryFloatingPoint>(value: Value?, total: Value = 1) {
        self.init(value: value, total: total) { EmptyView() }
    }
}

extension ProgressView where Label == Text, CurrentValueLabel == EmptyView {
    nonisolated public init(_ titleKey: LocalizedStringKey) { self.init { Text(titleKey) } }

    @_disfavoredOverload nonisolated public init<Title: StringProtocol>(_ title: Title) {
        self.init { Text(title) }
    }

    nonisolated public init<Value: BinaryFloatingPoint>(_ titleKey: LocalizedStringKey,
        value: Value?, total: Value = 1) {
        self.init(value: value, total: total) { Text(titleKey) }
    }

    @_disfavoredOverload nonisolated public init<Title: StringProtocol, Value: BinaryFloatingPoint>(
        _ title: Title, value: Value?, total: Value = 1) {
        self.init(value: value, total: total) { Text(title) }
    }
}

private struct LayoutWrap<Content: View>: PrimitiveView {
    var kind: LayoutNode.Kind
    var content: Content
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let environment = inputs.context.environment
        if case let .foreground(red, green, blue, alpha) = value.kind {
            inputs.context.environment.foregroundColor = Color(red: red, green: green, blue: blue, opacity: alpha)
            inputs.context.environment.secondaryForegroundColor = nil
        }
        defer { inputs.context.environment = environment }
        let child = Content._makeView(view: view[\.content],
                                      inputs: .init(context: inputs.context, path: inputs.path + "/wrap")).node
        return .init(LayoutNode(value.kind, children: [child]))
    }
}

extension View {
    public func padding(_ insets: EdgeInsets) -> some View {
        modifier(_PaddingLayout(insets: insets))
    }
    public func padding(_ length: CGFloat) -> some View {
        padding(EdgeInsets(top: length, leading: length, bottom: length, trailing: length))
    }
    public func padding() -> some View { padding(16) }
    public func padding(_ edges: Edge.Set, _ length: CGFloat? = nil) -> some View {
        modifier(_PaddingLayout(edges: edges, insets: length.map { EdgeInsets(_all: $0) }))
    }
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        modifier(_FrameLayout(width: width, height: height, alignment: alignment))
    }
    @inlinable nonisolated public func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil,
                                          minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil,
                                          alignment: Alignment = .center) -> some View {
        modifier(_FlexFrameLayout(minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth,
                                  minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight, alignment: alignment))
    }
    public func opacity(_ value: Double) -> some View {
        modifier(_OpacityEffect(opacity: value))
    }
    public func foregroundColor(_ color: Color?) -> some View {
        LayoutWrap(kind: color.map { .foreground($0.red, $0.green, $0.blue, $0.opacity) } ?? .opacity(1), content: self)
    }
    public func foregroundStyle(_ color: Color) -> some View { foregroundColor(color) }
}
