// SPDX-License-Identifier: MIT
public import CoreGraphics
public import Foundation
import MineSwiftUIHosting

public struct ShadowStyle: Equatable {
    fileprivate let color: Color
    fileprivate let radius, x, y: CGFloat
    fileprivate let isInner: Bool

    public static func drop(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat,
                            x: CGFloat = 0, y: CGFloat = 0) -> ShadowStyle {
        ShadowStyle(color: color, radius: radius, x: x, y: y, isInner: false)
    }
    public static func inner(color: Color = Color(white: 0, opacity: 0.55), radius: CGFloat,
                             x: CGFloat = 0, y: CGFloat = 0) -> ShadowStyle {
        ShadowStyle(color: color, radius: radius, x: x, y: y, isInner: true)
    }

    func command(opacity: Double) -> MineHostingEffect {
        MineHostingEffect(radius: Double(radius), offsetX: Double(x), offsetY: Double(y), red: color.red,
                          green: color.green, blue: color.blue, alpha: color.opacity * opacity,
                          kind: UInt32(isInner ? MineHostingInnerShadow : MineHostingDropShadow), options: 0)
    }
}

package protocol PaintProvidingShapeStyle: ShapeStyle {
    func paint(in environment: EnvironmentValues) -> ShapePaint
}

@frozen public struct _ShadowShapeStyle<Style: ShapeStyle>: PaintProvidingShapeStyle {
    @usableFromInline var style: Style
    @usableFromInline var shadowStyle: ShadowStyle

    @inlinable init(style: Style, shadowStyle: ShadowStyle) {
        self.style = style
        self.shadowStyle = shadowStyle
    }

    package func paint(in environment: EnvironmentValues) -> ShapePaint {
        var paint = shapePaint(style, in: environment)
        paint.shadows.append(shadowStyle)
        return paint
    }
}

extension ShapeStyle {
    @inlinable public func shadow(_ style: ShadowStyle) -> some ShapeStyle { _ShadowShapeStyle(style: self, shadowStyle: style) }

    @inlinable public func opacity(_ opacity: Double) -> some ShapeStyle {
        _OpacityShapeStyle(style: self, opacity: Float(opacity))
    }
}

@frozen public struct _OpacityShapeStyle<Style: ShapeStyle>: PaintProvidingShapeStyle {
    public var style: Style
    public var opacity: Float

    @inlinable public init(style: Style, opacity: Float) {
        self.style = style
        self.opacity = opacity
    }

    package func paint(in environment: EnvironmentValues) -> ShapePaint {
        shapePaint(style, in: environment).applyingOpacity(Double(opacity))
    }
}

@usableFromInline
final class AnyShapeStyleBox {
    let paint: (EnvironmentValues) -> ShapePaint

    init<S: ShapeStyle>(_ style: S) {
        paint = { shapePaint(style, in: $0) }
    }
}

@frozen public struct AnyShapeStyle: PaintProvidingShapeStyle {
    @usableFromInline let box: AnyShapeStyleBox

    public init<S: ShapeStyle>(_ style: S) {
        box = (style as? AnyShapeStyle)?.box ?? AnyShapeStyleBox(style)
    }

    package func paint(in environment: EnvironmentValues) -> ShapePaint { box.paint(environment) }
}

extension ShapeStyle where Self == AnyShapeStyle {
    @_alwaysEmitIntoClient public static func opacity(_ opacity: Double) -> some ShapeStyle {
        _OpacityShapeStyle(style: _ImplicitShapeStyle(), opacity: Float(opacity))
    }
}

package struct ShapePaint {
    var color: Color? = nil
    var gradient: GradientPaint? = nil
    var shadows: [ShadowStyle] = []

    func applyingOpacity(_ opacity: Double) -> Self {
        let factor = opacity.isNaN ? 0 : min(1, max(0, opacity))
        guard factor != 1 else { return self }
        var paint = self
        paint.color = color?.opacity(factor)
        if var gradient = gradient {
            for index in gradient.gradient.stops.indices {
                let color = gradient.gradient.stops[index].color
                gradient.gradient.stops[index].color = color.opacity(factor)
            }
            paint.gradient = gradient
        }
        return paint
    }
}

package func shapePaint<Style: ShapeStyle>(_ style: Style, in environment: EnvironmentValues) -> ShapePaint {
    if let color = style as? Color { return ShapePaint(color: color) }
    if let resolved = style as? Color.Resolved { return ShapePaint(color: resolved.displayColor) }
    if let gradient = style as? any GradientShapeStyle { return ShapePaint(gradient: gradient.paint) }
    if let style = style as? any PaintProvidingShapeStyle { return style.paint(in: environment) }
    if Style.Resolved.self == Never.self { return ShapePaint() }
    return shapePaint(style.resolve(in: environment), in: environment)
}

private struct EffectDrawing {
    let content: () -> Void
    let mask: (() -> Void)?
}

func drawHostingBlend(_ mode: Int32, in bounds: CGRect, content: () -> Void) {
    guard mode > kCGBlendModeNormal, mode <= kCGBlendModePlusLighter else { content(); return }
    let effect = MineHostingEffect(radius: 0, offsetX: 0, offsetY: 0, red: 0, green: 0, blue: 0, alpha: 0,
                                   kind: UInt32(MineHostingBlend), options: UInt32(mode))
    drawHostingEffect(effect, in: bounds, content: content)
}

func drawHostingGroup(in bounds: CGRect, opacity: Double, drawing: Bool = false, opaque: Bool = false,
                      mode: ColorRenderingMode = .nonLinear, content: () -> Void) {
    guard opacity > 0 else { return }
    let effect = MineHostingEffect(radius: 0, offsetX: 0, offsetY: 0, red: 0, green: 0, blue: 0, alpha: opacity,
                                   kind: UInt32(MineHostingGroup), options: (opaque ? 1 : 0) | (mode == .nonLinear ? 0 : 2) | (drawing ? 8 : 0))
    drawHostingEffect(effect, in: bounds, content: content)
}

func drawHostingEffect(_ effect: MineHostingEffect, in bounds: CGRect, mask: (() -> Void)? = nil,
                               content: () -> Void) {
    withoutActuallyEscaping(content) { draw in
        var commands = EffectDrawing(content: draw, mask: mask)
        withUnsafeMutablePointer(to: &commands) { context in
            let drawMask: (@convention(c) (UnsafeMutableRawPointer?) -> Void)? = mask == nil ? nil : {
                $0!.assumingMemoryBound(to: EffectDrawing.self).pointee.mask?()
            }
            mine_hosting_draw_effect(effect, bounds, context, {
                $0!.assumingMemoryBound(to: EffectDrawing.self).pointee.content()
            }, drawMask)
        }
    }
}

package func drawHostingClip(_ path: Path, in rect: CGRect, evenOdd: Bool, content: () -> Void) {
    withoutActuallyEscaping(content) { draw in
        var draw = draw
        withUnsafeMutablePointer(to: &draw) { context in
            mine_hosting_draw_clipped(path.nativePath, Double(rect.minX), Double(rect.minY), evenOdd ? 1 : 0,
                                       context) { $0!.assumingMemoryBound(to: (() -> Void).self).pointee() }
        }
    }
}

package func drawHostingTransform(_ transform: CGAffineTransform, content: () -> Void) {
    withoutActuallyEscaping(content) { draw in
        var draw = draw
        withUnsafeMutablePointer(to: &draw) { context in
            mine_hosting_draw_transformed(Double(transform.a), Double(transform.b), Double(transform.c),
                                          Double(transform.d), Double(transform.tx), Double(transform.ty), context) {
                $0!.assumingMemoryBound(to: (() -> Void).self).pointee()
            }
        }
    }
}

public struct _BlurEffect: ViewModifier {
    public var radius: CGFloat
    public var opaque: Bool
    public init(radius: CGFloat, opaque: Bool = false) { self.radius = radius; self.opaque = opaque }
    public func body(content: Content) -> Never { preconditionFailure("Blur is a primitive effect") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        let output = body(_Graph(), inputs)
        guard value.radius.isFinite, value.radius > 0 else { return output }
        return .init(LayoutNode(.blur(value.radius, value.opaque), children: [output.node]))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let value = modifier.value.value
        let output = body(_Graph(), inputs)
        guard value.radius.isFinite, value.radius > 0 else { return output }
        return .init(nodes: output.nodes.map { LayoutNode(.blur(value.radius, value.opaque), children: [$0]) })
    }
}

public struct _ClipEffect<ClipShape: Shape>: ViewModifier {
    public var shape: ClipShape
    public var style: FillStyle
    public init(shape: ClipShape, style: FillStyle = .init()) { self.shape = shape; self.style = style }
    public func body(content: Content) -> Never { preconditionFailure("Clip is a primitive effect") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let value = modifier.value.value
        let kind = clip(value, inputs: inputs)
        return .init(LayoutNode(kind, children: [body(_Graph(), inputs).node]))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let kind = clip(modifier.value.value, inputs: inputs.base)
        return .init(nodes: body(_Graph(), inputs).nodes.map { LayoutNode(kind, children: [$0]) })
    }

    private nonisolated static func clip(_ value: Self, inputs: _ViewInputs) -> LayoutNode.Kind {
        let direction = inputs.context.environment.layoutDirection
        return .clip({ rect in
            let path = value.shape.path(in: rect)
            guard value.shape.layoutDirectionBehavior == .mirrors(in: direction) else { return path }
            return path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
        }, value.style)
    }
}

@frozen public struct _MaskEffect<Mask: View>: ViewModifier {
    public var mask: Mask
    @inlinable public init(mask: Mask) { self.mask = mask }
    public func body(content: Content) -> Never { preconditionFailure("Mask is a primitive effect") }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(makeMask(modifier, content: body(_Graph(), inputs).node, inputs: inputs))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let base = inputs.base
        return .init(nodes: body(_Graph(), inputs).nodes.enumerated().map { index, content in
            makeMask(modifier, content: content, inputs: .init(context: base.context, path: base.path + "/\(index)"))
        })
    }

    private nonisolated static func makeMask(_ modifier: _GraphValue<Self>, content: LayoutNode, inputs: _ViewInputs)
        -> LayoutNode {
        maskNode(modifier[\.mask], content: content, alignment: .center, inputs: inputs)
    }
}

@frozen public struct _MaskAlignmentEffect<Mask: View>: ViewModifier {
    public var alignment: Alignment
    public var mask: Mask

    @inlinable public init(alignment: Alignment, mask: Mask) {
        self.mask = mask
        self.alignment = alignment
    }

    public func body(content: Content) -> Never { preconditionFailure("Mask is a primitive effect") }

    private static func wrap(_ value: _GraphValue<Self>, content: LayoutNode, inputs: _ViewInputs) -> LayoutNode {
        maskNode(value[\.mask], content: content, alignment: value.value.value.alignment, inputs: inputs)
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        .init(wrap(modifier, content: body(_Graph(), inputs).node, inputs: inputs))
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let base = inputs.base
        return .init(nodes: body(_Graph(), inputs).nodes.enumerated().map { index, content in
            wrap(modifier, content: content, inputs: .init(context: base.context, path: base.path + "/\(index)"))
        })
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

private func maskNode<Mask: View>(_ mask: _GraphValue<Mask>, content: LayoutNode, alignment: Alignment,
                                 inputs: _ViewInputs) -> LayoutNode {
    let layer = Mask._makeView(view: mask, inputs: .init(context: inputs.context, path: inputs.path + "/mask")).node
    return LayoutNode(.mask(alignment, layer), children: [content])
}

extension View {
    nonisolated public func blur(radius: CGFloat, opaque: Bool = false) -> some View {
        modifier(_BlurEffect(radius: radius, opaque: opaque))
    }
    nonisolated public func clipShape<S: Shape>(_ shape: S, style: FillStyle = .init()) -> some View {
        modifier(_ClipEffect(shape: shape, style: style))
    }
    nonisolated public func cornerRadius(_ radius: CGFloat, antialiased: Bool = true) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius), style: FillStyle(antialiased: antialiased))
    }
    nonisolated public func clipped(antialiased: Bool = false) -> some View {
        clipShape(Rectangle(), style: FillStyle(antialiased: antialiased))
    }
    nonisolated public func mask<M: View>(_ mask: M) -> some View { modifier(_MaskEffect(mask: mask)) }
    nonisolated public func mask<M: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> M) -> some View {
        modifier(_MaskAlignmentEffect(alignment: alignment, mask: mask()))
    }
}
