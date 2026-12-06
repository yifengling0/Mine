// SPDX-License-Identifier: MIT -- executable primitive backend for the pinned public View contract.
public import Foundation
public import CoreGraphics
public import AppKit
import MineSwiftUIHosting
package import OpenAttributeGraphShims

@frozen public struct HorizontalAlignment: Equatable, Sendable {
    @usableFromInline let guide: UInt
    public static var leading: Self { Self(guide: 2) }
    public static var center: Self { Self(guide: 4) }
    public static var trailing: Self { Self(guide: 6) }
    public init(_ id: any AlignmentID.Type) { guide = alignmentKey(id, horizontal: true) }
    package init(guide: UInt) { self.guide = guide }
    package var fraction: Double { guide == 2 ? 0 : guide == 6 ? 1 : 0.5 }
}
public protocol _VariadicView_Root { static var _viewListOptions:Int {get} }
extension _VariadicView_Root { public static var _viewListOptions:Int{0} }
public protocol _VariadicView_ViewRoot: _VariadicView_Root {
    nonisolated static func _makeView<Content: View>(root: _GraphValue<Self>,
        content: _GraphValue<Content>, inputs: _ViewInputs) -> _ViewOutputs
}
public enum _VariadicView {
    public typealias Root=_VariadicView_Root
    public typealias ViewRoot = _VariadicView_ViewRoot
    @frozen public struct Tree<Root,Content> where Root:_VariadicView_Root {
        public var root:Root
        public var content:Content
        public init(_ root:Root,@ViewBuilder content:()->Content){self.root=root;self.content=content()}
    }
}
extension _VariadicView.Tree: View, PrimitiveView where Root: _VariadicView_ViewRoot, Content: View {
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        Root._makeView(root: view[\.root], content: view[\.content], inputs: inputs)
    }
}
public struct _VStackLayout: _VariadicView_Root {
    public var alignment:HorizontalAlignment
    public var spacing:CGFloat?
    public init(alignment:HorizontalAlignment = .center,spacing:CGFloat? = nil){self.alignment=alignment;self.spacing=spacing}
}
public struct VStack<Content:View>:PrimitiveView {
    package var _tree:_VariadicView.Tree<_VStackLayout,Content>
    public init(alignment:HorizontalAlignment = .center,spacing:CGFloat? = nil,@ViewBuilder content:()->Content){_tree = .init(_VStackLayout(alignment:alignment,spacing:spacing),content:content)}
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{
        let value=view.value.value
        let children=Content._makeViewList(view:view[\._tree.content],inputs:.init(base:.init(context:inputs.context,path:inputs.path+"/children"))).nodes
        return .init(LayoutNode(.stack(value._tree.root.alignment,Double(value._tree.root.spacing ?? 8)),children:children))
    }
}
@usableFromInline package final class AnyTextStorage:Equatable {
    let runs: [TextRun]
    init(runs: [TextRun]) { self.runs = runs }
    @usableFromInline package static func ==(a:AnyTextStorage,b:AnyTextStorage)->Bool{a.runs==b.runs}
}
@frozen public struct Text:Equatable,PrimitiveView {
    @usableFromInline @frozen package enum Storage:Equatable{case verbatim(String),anyTextStorage(AnyTextStorage)}
    @usableFromInline package enum Modifier: Equatable {
        case pointSize(CGFloat), font(Font?), weight(Font.Weight?), foregroundColor(Color?)
        case foregroundStyle(AnyTextShapeStyle), monospacedDigit, accessibilityLabel(String)
        case underline(LineStyle?), strikethrough(LineStyle?)
        case formatting(TextFormatting)
    }
    @usableFromInline package var storage:Storage
    @usableFromInline package var modifiers:[Modifier]=[]
    @inlinable public init(verbatim content:String){storage = .verbatim(content)}
    public init<S>(_ content:S)where S:StringProtocol{storage = .verbatim(String(content))}
    @_spi(MinePlatform) public func pointSize(_ size:CGFloat)->Text {
        precondition(size>0 && size.isFinite);var result=self;result.modifiers.append(.pointSize(size));return result
    }
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{
        let value = view.value.value
        let environment = inputs.context.environment
        let runs: [TextRun]
        switch value.storage {
        case let .verbatim(text): runs = [TextRun(string: text, font: nil, color: nil)]
        case let .anyTextStorage(storage): runs = storage.runs
        }
        var font = environment.font ?? .body
        var color = environment.foregroundColor
        var tabularDigits = environment.monospacedDigits
        var accessibilityLabel: String?
        var formatting: [Modifier] = []
        for modifier in value.modifiers {
            switch modifier {
            case let .pointSize(size): font.size = Double(size)
            case let .font(next): font = next ?? environment.font ?? .body
            case let .weight(weight): font.weight = weight ?? environment.font?.weight
            case let .foregroundColor(next): color = next ?? environment.foregroundColor
            case let .foregroundStyle(style): color = style.color(environment) ?? color
            case .monospacedDigit: tabularDigits = true
            case .underline, .strikethrough, .formatting: formatting.append(modifier)
            case let .accessibilityLabel(label): accessibilityLabel = label
            }
        }
        if tabularDigits { font = font.monospacedDigit() }
        let node = LayoutNode(.text(TextPresentation(runs: runs, font: font, color: color, environment: environment,
                                                    formatting: formatting)))
        node.accessibility.label = accessibilityLabel
        return .init(node)
    }
}

public struct Button<Label:View>:PrimitiveView {
    package var action:()->Void
    package var label:Label
    package var role: ButtonRole?
    public init(action:@escaping()->Void,@ViewBuilder label:()->Label){self.init(role:nil,action:action,label:label)}
    public init(role: ButtonRole?, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action; self.label = label(); self.role = role
    }
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{
        let button = view.value.value
        let environment = inputs.context.environment
        let label = AnyView(button.label)
        let path = inputs.path + "/button-style"
        if let style = environment.buttonStyle {
            inputs.context.environment.buttonStyle = nil
            defer { inputs.context.environment = environment }
            let config = ButtonStyleConfiguration(label: .init(content: label),
                isPressed: inputs.context.pressedButtonPath == inputs.path, role: button.role)
            let source = style(config)
            let child = AnyView._makeView(view: inputs.context.source(source, path: path), inputs: inputs).node
            let node = LayoutNode(.button(ButtonPresentation(path: inputs.path, action: button.action,
                inset: .zero, bezel: false, border: environment._buttonBorderShape,
                repeats: environment.buttonRepeatBehavior == .enabled, role: button.role)), children: [child])
            node.enabled = environment.isEnabled
            if let shortcut = environment.keyboardShortcut { node.keyboardShortcut = (shortcut, environment.layoutDirection) }
            node.focusTarget = FocusTarget(path: inputs.path, enabled: node.enabled, activate: button.action)
            return .init(node)
        }
        let config = PrimitiveButtonStyleConfiguration(label: .init(content: label),
                                                        role: button.role, action: button.action)
        inputs.context.environment.primitiveButtonStyle = nil
        defer { inputs.context.environment = environment }
        let source = environment.primitiveButtonStyle?(config)
            ?? AnyView(DefaultButtonStyle().makeBody(configuration: config))
        return AnyView._makeView(view: inputs.context.source(source, path: path), inputs: inputs)
    }
}
extension Button where Label==Text {
    public init<S>(_ title:S,action:@escaping()->Void)where S:StringProtocol{self.init(action:action){Text(title)}}
    public init(_ title: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}
public struct EmptyView:PrimitiveView {
    public init(){}
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{.init(LayoutNode(.empty))}
    nonisolated public static func _makeViewList(view:_GraphValue<Self>,inputs:_ViewListInputs)->_ViewListOutputs{.init(nodes:[])}
    nonisolated public static func _viewListCount(inputs:_ViewListCountInputs)->Int?{0}
}
public struct TupleView<T>:PrimitiveView {
    public var value:T
    public init(_ value:T){self.value=value}
    nonisolated public static func _makeViewList(view:_GraphValue<Self>,inputs:_ViewListInputs)->_ViewListOutputs{
        let children=Mirror(reflecting:view.value.value.value).children
        var nodes:[LayoutNode]=[]
        for(index,child)in children.enumerated(){
            guard let child=child.value as? any View else{preconditionFailure("Tuple contains non-View")}
            nodes += makeExistential(child,inputs:.init(context:inputs.base.context,path:inputs.base.path+"/\(index)"))
        }
        return .init(nodes:nodes)
    }
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{
        .init(LayoutNode(.stack(.leading,0),children:_makeViewList(view:view,inputs:.init(base:inputs)).nodes))
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { nil }
}
private func makeExistential<V:View>(_ value:V,inputs:_ViewInputs)->[LayoutNode]{
    V._makeViewList(view:inputs.context.source(value,path:inputs.path),inputs:.init(base:inputs)).nodes
}
private func transitionOutput(_ nodes: [LayoutNode]) -> _ViewOutputs {
    guard let first = nodes.first else { return .init(LayoutNode(.empty)) }
    return .init(nodes.count == 1 ? first : LayoutNode(.overlay(.center), children: nodes))
}
private func makeTransitionBranch<V: View>(_ content: V, name: String, inputs: _ViewInputs) -> _ViewOutputs {
    let child = _ViewInputs(context: inputs.context, path: inputs.path + "/" + name)
    let result = V._makeView(view: inputs.context.source(content, path: child.path), inputs: child)
    return transitionOutput(inputs.context.transitionNodes([result.node], branch: name, at: inputs.path))
}
@frozen public struct _ConditionalContent<TrueContent,FalseContent> {
    @frozen public enum Storage {case trueContent(TrueContent),falseContent(FalseContent)}
    public let storage:Storage
    @inlinable public init(_storage: Storage) { storage = _storage }
}
extension _ConditionalContent: View, PrimitiveView where TrueContent: View, FalseContent: View {
    public init(storage:Storage){self.storage=storage}
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        switch view.value.value.storage {
        case let .trueContent(content): return makeTransitionBranch(content, name: "true", inputs: inputs)
        case let .falseContent(content): return makeTransitionBranch(content, name: "false", inputs: inputs)
        }
    }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let base = inputs.base
        func branch<V: View>(_ content: V, _ name: String) -> _ViewListOutputs {
            let child = _ViewInputs(context: base.context, path: base.path + "/" + name)
            let nodes = V._makeViewList(view: base.context.source(content, path: child.path), inputs: .init(base: child)).nodes
            return .init(nodes: base.context.transitionNodes(nodes, branch: name, at: base.path))
        }
        switch view.value.value.storage {
        case let .trueContent(content): return branch(content, "true")
        case let .falseContent(content): return branch(content, "false")
        }
    }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? {
        let count = TrueContent._viewListCount(inputs: inputs)
        return count == FalseContent._viewListCount(inputs: inputs) ? count : nil
    }
}
extension Optional:View where Wrapped:View {
    public var body:Never{preconditionFailure("Optional is a primitive")}
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        if let content = view.value.value { return makeTransitionBranch(content, name: "some", inputs: inputs) }
        return transitionOutput(inputs.context.transitionNodes([], branch: "none", at: inputs.path))
    }
    nonisolated public static func _makeViewList(view:_GraphValue<Self>,inputs:_ViewListInputs)->_ViewListOutputs{
        let base = inputs.base
        guard let value = view.value.value else {
            return .init(nodes: base.context.transitionNodes([], branch: "none", at: base.path))
        }
        let child = _ViewInputs(context: base.context, path: base.path + "/some")
        let nodes = Wrapped._makeViewList(view:base.context.source(value,path:child.path), inputs:.init(base:child)).nodes
        return .init(nodes: base.context.transitionNodes(nodes, branch: "some", at: base.path))
    }
    nonisolated public static func _viewListCount(inputs:_ViewListCountInputs)->Int?{nil}
}
package class AnyViewStorage {func make(_ inputs:_ViewInputs)->_ViewOutputs{preconditionFailure("Abstract view storage")}}
package final class TypedViewStorage<V:View>:AnyViewStorage {
    var content:V
    init(_ content:V){self.content=content}
    override func make(_ inputs:_ViewInputs)->_ViewOutputs{
        V._makeView(view:inputs.context.source(content,path:inputs.path+"/"+String(reflecting:V.self)),inputs:.init(context:inputs.context,path:inputs.path+"/"+String(reflecting:V.self)))
    }
}
public struct AnyView:PrimitiveView {
    package var storage:AnyViewStorage
    public init<V:View>(_ view:V){storage=TypedViewStorage(view)}
    public init<V:View>(erasing view:V){self.init(view)}
    nonisolated public static func _makeView(view:_GraphValue<Self>,inputs:_ViewInputs)->_ViewOutputs{view.value.value.storage.make(inputs)}
}

package final class LayoutNode {
    enum Kind {
        case projective(_Rotation3DEffect), colorShader(Shader?), drawingGroup(Bool, ColorRenderingMode)
        case empty, text(TextPresentation), button(ButtonPresentation)
        case stack(HorizontalAlignment, Double), row(VerticalAlignment, CGFloat), overlay(Alignment), spacer(CGFloat)
        case color(Double, Double, Double, Double), divider
        case toggle(() -> Bool, (Bool) -> Void)
        case image(NSImage, Bool, CGSize, Bool, Color?)
        case padding(EdgeInsets)
        case frame(CGFloat?, CGFloat?, Alignment), flexFrame(_FlexFrameLayout), fixedSize(Bool, Bool), aspectRatio(_AspectRatioLayout)
        case secondaryLayer(Alignment, Bool)
        case opacity(Double), blend(Int32), foreground(Double, Double, Double, Double)
        case compositingGroup
        case matchedGeometry(MatchedGeometryInfo)
        case blur(CGFloat, Bool), clip((CGRect) -> Path, FillStyle), mask(Alignment, LayoutNode)
        case contentShape((CGRect) -> Path, Bool)
        case hover(String, (Bool) -> Void)
        case accessibilityRepresentation(LayoutNode)
        case hitTesting(Bool)
        case shadow(ShadowStyle), transform((CGRect, LayoutDirection) -> CGAffineTransform)
        case hidden, position(CGPoint)
        case slider(SliderPresentation)
        case textField(NSTextField)
        case progress(Double, LayoutDirection)
        case vectorShape(ShapePresentation)
        case canvas((CGRect, Double) -> Void)
        case gesture(MountedGesture), coordinateSpace(AnyHashable)
        case geometry
        case platform(NSView, (ProposedViewSize) -> CGSize)
        case custom((LayoutNode, ProposedViewSize, LayoutDirection) -> CGSize)
        case fitting(Axis.Set, [LayoutNode])
    }
    var kind:Kind,children:[LayoutNode],frame=CGRect.zero
    var hostedSubhost: HostedSubhost?
    var viewTraits: [ObjectIdentifier: Any] = [:]
    var preferenceValues: [ObjectIdentifier: Any] = [:]
    var preferenceObservers: [(LayoutNode) -> Void] = []
    var drawsSwitch = false
    var controlTint: Color?
    var controlScale: CGFloat = 1
    var minimumTextFieldHeight: CGFloat = 0
    var keyboardShortcut: (key: KeyboardShortcut, direction: LayoutDirection)?
    var commands: [String: () -> Void] = [:]
    var collectionIdentity: AnyHashable?
    var identifyPlatformViews: (() -> _IdentifiedViewTree)?
    var lazyScrollTarget: ((AnyHashable) -> CGRect?)?
    var dropTarget: DropTarget?
    var sectionStart: Visibility?, sectionEnd: Visibility?
    var dragSource: (() -> NSItemProvider)?
    var contextMenuItems: [LayoutNode]?
    var contextMenuProvider: (() -> NSMenu?)?
    var contextMenuOutsideContent: (() -> NSMenu?)?
    var collectionPrimaryAction: (() -> Void)?
    var placeInDocument: ((CGPoint) -> Void)?
    var layoutPriority = 0.0
    var layoutSpacing = ViewSpacing.uniform(8)
    var layoutGuides: [UInt: CGFloat] = [:]
    var layoutGuideOverrides: [UInt: (ViewDimensions) -> CGFloat] = [:]
    var layoutAlignment: ((UInt) -> CGFloat?)?
    var focusTarget: FocusTarget?
    var accessibility = AccessibilityPresentation()
    var accessibilityRepresentation: LayoutNode? {
        if case let .accessibilityRepresentation(representation) = kind { return representation }
        return nil
    }
    var geometry: GeometryLocation?
    var placeInHost: ((NSView, CGRect) -> Void)?
    var geometryAction: ((GeometryProxy) -> Void)?
    var matchedTransform: CGAffineTransform?
    var preferredColorScheme: ColorScheme?
    var gridRow = false
    var enabled = true
    var gridVerticalAlignment: VerticalAlignment?
    var direction = LayoutDirection.leftToRight
    init(_ kind:Kind,children:[LayoutNode]=[]){self.kind=kind;self.children=children}

    private func finite(_ proposed: CGFloat?, ideal: CGFloat) -> CGFloat {
        guard let proposed, proposed.isFinite else { return max(0, ideal) }
        return max(0, proposed)
    }
    func measure(width: CGFloat?, height: CGFloat?, direction: LayoutDirection, spacerAxis: StackAxis? = nil) -> CGSize {
        self.direction = direction
        let size: CGSize
        switch kind {
        case .empty:
            size = .zero
        case let .text(text):
            size = text.measure(width)
            let baselines = text.baselines()
            layoutGuides[VerticalAlignment.firstTextBaseline.guide] = baselines.0
            layoutGuides[VerticalAlignment.lastTextBaseline.guide] = baselines.1
        case let .stack(alignment, spacing):
            size = stackSize(axis: .vertical, spacing: CGFloat(spacing), alignment: alignment.guide,
                             width: width, height: height, direction: direction)
        case let .row(alignment, spacing):
            size = stackSize(axis: .horizontal, spacing: spacing, alignment: alignment.guide,
                             width: width, height: height, direction: direction)
        case let .overlay(alignment):
            size = overlaySize(alignment: alignment, width: width, height: height, direction: direction)
        case let .spacer(minimum):
            size = CGSize(width: spacerAxis == .vertical ? 0 : max(minimum, width ?? 0),
                          height: spacerAxis == .horizontal ? 0 : max(minimum, height ?? 0))
        case let .button(button):
            let label = children[0]
            let inset = button.inset
            let content = label.measure(width: width.map { max(0, $0 - 2 * inset.width) },
                                        height: height.map { max(0, $0 - 2 * inset.height) }, direction: direction)
            let padded = CGSize(width: content.width + 2 * inset.width, height: content.height + 2 * inset.height)
            if button.bezel && button.border.enforcesSquare {
                let diameter = max(padded.width, padded.height)
                size = CGSize(width: diameter, height: diameter)
            } else { size = padded }
            label.frame.origin = CGPoint(x: (size.width - content.width) / 2, y: (size.height - content.height) / 2)
        case .color:
            size = CGSize(width: max(0, width ?? 0), height: max(0, height ?? 0))
        case .divider:
            size = spacerAxis == .horizontal
                ? CGSize(width: 1, height: max(1, height ?? 0))
                : CGSize(width: max(1, width ?? 0), height: 1)
        case .toggle:
            let label = children[0]
            let inset = (drawsSwitch ? 38 : 20) * controlScale
            let content = label.measure(width: width.map { max(0, $0 - inset) }, height: height, direction: direction)
            let box = (drawsSwitch ? 18 : 14) * controlScale
            size = CGSize(width: content.width + inset, height: max(box, content.height))
            label.frame.origin = CGPoint(x: inset, y: (size.height - content.height) / 2)
        case let .image(_, resizable, intrinsic, _, _):
            size = resizable
                ? CGSize(width: width ?? intrinsic.width, height: height ?? intrinsic.height)
                : CGSize(width: max(0, intrinsic.width), height: max(0, intrinsic.height))
        case let .padding(insets):
            let child = children[0]
            let childSize = child.measure(width: width.map { max(0, $0 - insets.leading - insets.trailing) },
                                          height: height.map { max(0, $0 - insets.top - insets.bottom) },
                                          direction: direction, spacerAxis: spacerAxis)
            let left = direction == .leftToRight ? insets.leading : insets.trailing
            child.frame.origin = CGPoint(x: left, y: insets.top)
            size = CGSize(width: childSize.width + insets.leading + insets.trailing,
                          height: childSize.height + insets.top + insets.bottom)
        case let .frame(exactWidth, exactHeight, alignment):
            let child = children[0]
            let childSize = child.measure(width: exactWidth ?? width, height: exactHeight ?? height,
                                          direction: direction, spacerAxis: spacerAxis)
            size = CGSize(width: exactWidth ?? childSize.width, height: exactHeight ?? childSize.height)
            place(child, in: size, alignment: alignment)
        case let .flexFrame(frame):
            let child = children[0]
            size = frame.measure(child, width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            place(child, in: size, alignment: frame.alignment)
        case let .fixedSize(horizontal, vertical):
            let child = children[0]
            size = child.measure(width: horizontal ? nil : width, height: vertical ? nil : height,
                                 direction: direction, spacerAxis: spacerAxis)
            child.frame.origin = .zero
            inheritGuides(from: child)
        case let .aspectRatio(aspect):
            let child = children[0]
            size = aspect.measure(child, width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            child.frame.origin = .zero
            inheritGuides(from: child)
        case let .secondaryLayer(alignment, behind):
            let primary = children[behind ? 1 : 0], secondary = children[behind ? 0 : 1]
            size = primary.measure(width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            primary.frame.origin = .zero
            _ = secondary.measure(width: size.width, height: size.height, direction: direction)
            place(secondary, in: size, alignment: alignment, relativeTo: primary.dimensions)
            inheritGuides(from: primary)
        case .opacity, .blend, .compositingGroup, .drawingGroup, .matchedGeometry, .foreground, .gesture, .coordinateSpace, .blur, .clip, .contentShape,
             .mask, .shadow, .transform, .projective, .colorShader, .hidden, .hover, .hitTesting, .accessibilityRepresentation:
            size = children[0].measure(width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            children[0].frame.origin = .zero
            if case let .mask(alignment, mask) = kind {
                let measured = mask.measure(width: size.width, height: size.height, direction: direction)
                let horizontal = CGFloat(alignment.horizontal.fraction)
                let x = direction == .leftToRight ? horizontal : 1 - horizontal
                mask.frame.origin = CGPoint(x: (size.width - measured.width) * x,
                                            y: (size.height - measured.height) * alignment.vertical.fraction)
            }
            if let representation = accessibilityRepresentation {
                _ = representation.measure(width: size.width, height: size.height, direction: direction)
                representation.frame.origin = .zero
            }
        case let .position(position):
            let child = children[0]
            let childSize = child.measure(width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            size = CGSize(width: finite(width, ideal: childSize.width), height: finite(height, ideal: childSize.height))
            child.frame.origin = CGPoint(x: position.x - childSize.width / 2, y: position.y - childSize.height / 2)
        case .slider:
            let label = children[0]
            let content = label.measure(width: width, height: height, direction: direction)
            let track = 22 * controlScale
            size = CGSize(width: max(content.width, width ?? 120), height: content.height + track)
            label.frame.origin = .zero
        case let .textField(field):
            let natural = field.fittingSize
            let fieldWidth = width ?? max(natural.width, 80)
            let cellSize = _cocoaBoolValue(field.wraps)
                ? field.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: fieldWidth, height: 10_000))
                : nil
            size = CGSize(width: fieldWidth,
                          height: max(20 * controlScale, minimumTextFieldHeight, cellSize?.height ?? natural.height))
        case let .progress(_, progressDirection):
            let label = children[0], currentValue = children[1]
            let valueSize = currentValue.measure(width: width, height: height, direction: progressDirection)
            let gap = valueSize.width > 0 ? 6 * controlScale : 0
            let labelWidth = width.map { max(0, $0 - valueSize.width - gap) }
            let labelSize = label.measure(width: labelWidth, height: height, direction: progressDirection)
            let usedGap = labelSize.width > 0 ? gap : 0
            let progressWidth = max(labelSize.width + usedGap + valueSize.width, width ?? 120 * controlScale)
            let labelHeight = max(labelSize.height, valueSize.height)
            size = CGSize(width: progressWidth, height: labelHeight + 10 * controlScale)
            let rightToLeft = progressDirection == .rightToLeft
            label.frame.origin = CGPoint(x: rightToLeft ? progressWidth - labelSize.width : 0,
                                         y: (labelHeight - labelSize.height) / 2)
            currentValue.frame.origin = CGPoint(x: rightToLeft ? 0 : progressWidth - valueSize.width,
                                                y: (labelHeight - valueSize.height) / 2)
        case let .vectorShape(shape):
            size = shape.measure(ProposedViewSize(width: width, height: height))
        case .canvas:
            size = CGSize(width: finite(width, ideal: 10), height: finite(height, ideal: 10))
        case .geometry:
            let child = children[0]
            let childSize = child.measure(width: width, height: height, direction: direction, spacerAxis: spacerAxis)
            child.frame.origin = .zero
            size = CGSize(width: finite(width, ideal: childSize.width), height: finite(height, ideal: childSize.height))
        case let .custom(layout):
            size = layout(self, ProposedViewSize(width: width, height: height), direction)
        case let .fitting(axes, candidates):
            let choice = candidates.first { candidate in
                let ideal = candidate.measure(width: axes.contains(.horizontal) ? nil : width,
                    height: axes.contains(.vertical) ? nil : height, direction: direction, spacerAxis: spacerAxis)
                return (!axes.contains(.horizontal) || width.map { ideal.width <= $0 } != false) &&
                       (!axes.contains(.vertical) || height.map { ideal.height <= $0 } != false)
            } ?? candidates.last
            if let choice {
                children = [choice]
                size = choice.measure(width: width, height: height, direction: direction, spacerAxis: spacerAxis)
                choice.frame.origin = .zero
            } else {
                size = .zero
            }
        case let .platform(_, layout):
            size = layout(ProposedViewSize(width: width, height: height))
        }
        frame.size = size
        let base = ViewDimensions(size: size, explicit: layoutGuides.filter { layoutGuideOverrides[$0.key] == nil },
                                  alignment: layoutAlignment)
        for (key, calculate) in layoutGuideOverrides { layoutGuides[key] = calculate(base) }
        return size
    }
    var dimensions: ViewDimensions {
        ViewDimensions(size: frame.size, explicit: layoutGuides, alignment: layoutAlignment)
    }
    private func place(_ child: LayoutNode, in size: CGSize, alignment: Alignment,
                       relativeTo reference: ViewDimensions? = nil) {
        let reference = reference ?? ViewDimensions(size: size, explicit: [:])
        let horizontal = reference[alignment.horizontal] - child.dimensions[alignment.horizontal]
        let vertical = reference[alignment.vertical] - child.dimensions[alignment.vertical]
        child.frame.origin = CGPoint(x: direction == .leftToRight ? horizontal : size.width-child.frame.width-horizontal,
                                     y: vertical)
        if case .secondaryLayer = kind { return }
        inheritGuides(from: child, horizontalOffset: horizontal, verticalOffset: vertical)
    }
    private func inheritGuides(from child: LayoutNode, horizontalOffset: CGFloat = 0, verticalOffset: CGFloat = 0) {
        layoutAlignment = { key in
            let dimensions = child.dimensions
            if key & 1 == 0 {
                return dimensions[explicit: HorizontalAlignment(guide: key)].map { $0 + horizontalOffset }
            }
            return dimensions[explicit: VerticalAlignment(guide: key)].map { $0 + verticalOffset }
        }
    }
    func draw(origin: CGPoint, pressed: String?, focused: String? = nil, opacity: Double = 1,
              foreground: (Double, Double, Double, Double)? = nil) {
        let p = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        var nextForeground = foreground
        let opacity = enabled ? opacity : opacity * 0.5
        var nextOpacity = opacity
        switch kind {
        case let .text(text):
            text.draw(CGRect(origin: p, size: frame.size), opacity: opacity, foreground: foreground)
        case let .button(button):
            if button.bezel {
                mine_hosting_draw_button(Double(p.x), Double(p.y), Double(frame.width),
                                         Double(frame.height), button.path == pressed ? 1 : 0, Double(button.border.cornerRadius(size: frame.size)),
                                         controlTint?.red ?? 0, controlTint?.green ?? 0, controlTint?.blue ?? 0, controlTint?.opacity ?? -1)
                if controlTint != nil { nextForeground = (1, 1, 1, 1) }
            }
        case let .color(r, g, b, a):
            mine_hosting_fill_rect(Double(p.x), Double(p.y), Double(frame.width), Double(frame.height), r, g, b, a * opacity)
        case .divider:
            mine_hosting_fill_rect(Double(p.x), Double(p.y), Double(frame.width), Double(frame.height), 0.5, 0.5, 0.5, 0.45 * opacity)
        case let .toggle(get, _):
            let tint = controlTint ?? .accentColor
            let scale = Double(controlScale)
            if drawsSwitch {
                mine_hosting_draw_switch(p.x, p.y + (frame.height - 18 * controlScale) / 2, scale, get() ? 1 : 0,
                                         tint.red, tint.green, tint.blue, tint.opacity * opacity)
                break
            }
            let boxY = Double(p.y) + Double((frame.height - 14 * controlScale) / 2)
            mine_hosting_fill_rect(Double(p.x), boxY, 14 * scale, 14 * scale, 0.55, 0.55, 0.55, opacity)
            mine_hosting_fill_rect(Double(p.x) + scale, boxY + scale, 12 * scale, 12 * scale, 1, 1, 1, opacity)
            if get() {
                mine_hosting_fill_rect(Double(p.x) + 3 * scale, boxY + 3 * scale, 8 * scale, 8 * scale,
                                       tint.red, tint.green, tint.blue, tint.opacity * opacity)
            }
        case let .image(image, _, _, template, tint):
            let bounds = CGRect(origin: p, size: frame.size)
            let source = Unmanaged.passUnretained(image).toOpaque()
            func render(_ alpha: Double) {
                mine_hosting_draw_image(source, Double(p.x), Double(p.y), Double(frame.width), Double(frame.height), alpha)
            }
            if template {
                let mask = MineHostingEffect(radius: 0, offsetX: 0, offsetY: 0, red: 0, green: 0, blue: 0,
                                             alpha: 0, kind: UInt32(MineHostingAlphaMask), options: 0)
                let resolved = tint ?? (mine_hosting_dark_appearance(nil) == 0 ? Color.black : .white)
                let color = foreground ?? (resolved.red, resolved.green, resolved.blue, resolved.opacity)
                drawHostingEffect(mask, in: bounds, mask: { render(1) }) {
                    mine_hosting_fill_rect(Double(p.x), Double(p.y), Double(frame.width), Double(frame.height),
                                           color.0, color.1, color.2, color.3 * opacity)
                }
            } else { render(opacity) }
        case let .opacity(value):
            nextOpacity = opacity * max(0, min(1, value))
        case let .drawingGroup(opaque, mode):
            drawHostingGroup(in: CGRect(origin:p,size:frame.size), opacity:opacity, drawing:true, opaque:opaque, mode:mode) {
                children[0].draw(origin:p,pressed:pressed,focused:focused,foreground:foreground)
            }
            return
        case .compositingGroup:
            drawHostingGroup(in: CGRect(origin: p, size: frame.size), opacity: opacity) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, foreground: foreground)
            }
            return
        case .matchedGeometry where matchedTransform != nil:
            drawHostingTransform(matchedTransform!) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .blend(mode):
            drawHostingBlend(mode, in: CGRect(origin: p, size: frame.size)) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .foreground(r, g, b, a):
            nextForeground = (r, g, b, a)
        case let .blur(radius, opaque):
            let kind = UInt32(opaque ? MineHostingOpaqueBlur : MineHostingBlur)
            let effect = MineHostingEffect(radius: Double(radius), offsetX: 0, offsetY: 0,
                                           red: 0, green: 0, blue: 0, alpha: 0, kind: kind, options: 0)
            drawHostingEffect(effect, in: CGRect(origin: p, size: frame.size)) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .clip(path, style):
            drawHostingClip(path(CGRect(origin: .zero, size: frame.size)),
                            in: CGRect(origin: p, size: frame.size), evenOdd: style.isEOFilled) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .mask(_, mask):
            let effect = MineHostingEffect(radius: 0, offsetX: 0, offsetY: 0, red: 0, green: 0, blue: 0,
                                           alpha: 0, kind: UInt32(MineHostingAlphaMask), options: 0)
            drawHostingEffect(effect, in: CGRect(origin: p, size: frame.size), mask: {
                mask.draw(origin: p, pressed: nil)
            }) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .shadow(shadow):
            drawHostingEffect(shadow.command(opacity: opacity), in: CGRect(origin: p, size: frame.size)) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .colorShader(shader):
            let bounds = CGRect(origin: p, size: frame.size)
            if let shader {
                shader.draw(in: bounds) {
                    children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
                }
            } else {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .projective(effect):
            let bounds = CGRect(origin: p, size: frame.size)
            effect.projection(in: bounds, direction: direction).draw(in: bounds) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case let .transform(resolve):
            let matrix = resolve(CGRect(origin: p, size: frame.size), direction)
            drawHostingTransform(matrix) {
                children[0].draw(origin: p, pressed: pressed, focused: focused, opacity: opacity, foreground: foreground)
            }
            return
        case .hidden:
            return
        case let .slider(slider):
            let scale = Double(controlScale)
            let trackY = Double(p.y + frame.height) - 10 * scale
            mine_hosting_fill_rect(Double(p.x), trackY, Double(frame.width), 4 * scale, 0.7, 0.7, 0.7, opacity)
            let lo = slider.range.lowerBound, hi = slider.range.upperBound
            let span = max(hi - lo, 0.0001)
            let fraction = min(1, max(0, (slider.value.wrappedValue - lo) / span))
            mine_hosting_fill_rect(Double(p.x) + Double(frame.width) * fraction - 5 * scale, trackY - 4 * scale,
                                   10 * scale, 12 * scale, 0.2, 0.47, 0.95, opacity)
        case let .progress(fraction, progressDirection):
            let scale = Double(controlScale)
            let barY = Double(p.y + frame.height) - 8 * scale
            mine_hosting_fill_rect(Double(p.x), barY, Double(frame.width), 6 * scale, 0.8, 0.8, 0.8, opacity)
            let filled = fraction < 0 ? 0.35 : min(1, max(0, fraction))
            let fillWidth = Double(frame.width) * filled
            let fillX = Double(p.x) + (progressDirection == .rightToLeft ? Double(frame.width) - fillWidth : 0)
            mine_hosting_fill_rect(fillX, barY, fillWidth, 6 * scale, 0.2, 0.47, 0.95, opacity)
        case let .vectorShape(shape):
            shape.draw(in: CGRect(origin: p, size: frame.size), foreground: foreground, opacity: opacity)
        case let .canvas(draw):
            draw(CGRect(origin: p, size: frame.size), opacity)
        default:
            break
        }
        for child in children {
            child.draw(origin: p, pressed: pressed, focused: focused, opacity: nextOpacity, foreground: nextForeground)
        }
        if let target = focusTarget, target.enabled, target.path == focused {
            mine_hosting_draw_focus(Double(p.x), Double(p.y), Double(frame.width), Double(frame.height))
        }
    }
    func contentPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint? {
        switch kind {
        case .hidden: return nil
        case .hitTesting(false): return nil
        case let .clip(path, style):
            let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
            return path(CGRect(origin: .zero, size: rect.size)).contains(local, eoFill: style.isEOFilled) ? point : nil
        case let .contentShape(path, evenOdd):
            let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
            return path(CGRect(origin: .zero, size: rect.size)).contains(local, eoFill: evenOdd) ? point : nil
        case let .projective(effect):
            return effect.projection(in: rect, direction: direction).unproject(point)
        case let .transform(resolve):
            let transform = resolve(rect, direction)
            let determinant = transform.a * transform.d - transform.b * transform.c
            guard determinant.isFinite, abs(determinant) > .ulpOfOne else { return nil }
            return CGPointApplyAffineTransform(point, CGAffineTransformInvert(transform))
        case .matchedGeometry where matchedTransform != nil:
            let transform = matchedTransform!
            return transform.a * transform.d != 0 ? CGPointApplyAffineTransform(point, CGAffineTransformInvert(transform)) : nil
        default: return point
        }
    }
    func hit(_ point:CGPoint,origin:CGPoint = .zero)->(LayoutNode, CGRect)?{
        let p=CGPoint(x:origin.x+frame.minX,y:origin.y+frame.minY)
        let bounds = CGRect(origin: p, size: frame.size)
        guard let local = contentPoint(point, in: bounds) else { return nil }
        for child in children.reversed(){if let hit=child.hit(local,origin:p){return hit}}
        guard enabled, bounds.contains(local) else { return nil }
        switch kind {
        case .button, .toggle, .slider, .textField: return (self, bounds)
        default: return nil
        }
    }
    func gestureHits(_ point: CGPoint, origin: CGPoint = .zero,
                     namedSpaces: [AnyHashable: CGRect] = [:])
        -> [(MountedGesture, CGRect, [AnyHashable: CGRect])] {
        let position = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let rect = CGRect(origin: position, size: frame.size)
        guard let point = contentPoint(point, in: rect) else { return [] }
        var spaces = namedSpaces
        if case let .coordinateSpace(name) = kind { spaces[name] = rect }
        var result: [(MountedGesture, CGRect, [AnyHashable: CGRect])] = []
        var explore = true
        if case let .gesture(gesture) = kind {
            if gesture.mask.contains(.gesture), rect.contains(point) { result.append((gesture, rect, spaces)) }
            explore = gesture.mask.contains(.subviews)
        }
        if explore {
            for child in children.reversed() {
                let childHits = child.gestureHits(point, origin: position, namedSpaces: spaces)
                if !childHits.isEmpty { result += childHits; break }
            }
        }
        return result
    }
    func frames(origin:CGPoint = .zero)->[MineHostingFrame]{
        let p=CGPoint(x:origin.x+frame.minX,y:origin.y+frame.minY),rect=CGRect(origin:p,size:frame.size)
        var result:[MineHostingFrame]=[]
        switch kind {
        case let .text(text): result.append(.init(kind: "text", text: text.string, rect: rect))
        case .button: result.append(.init(kind: "button", text: "", rect: rect))
        case .color: result.append(.init(kind: "color", text: "", rect: rect))
        case .divider: result.append(.init(kind: "divider", text: "", rect: rect))
        case .toggle: result.append(.init(kind: "toggle", text: "", rect: rect))
        case .image: result.append(.init(kind: "image", text: "", rect: rect))
        case .slider: result.append(.init(kind: "slider", text: "", rect: rect))
        case let .textField(field): result.append(.init(kind: "textField", text: field.stringValue ?? "", rect: rect))
        case .progress: result.append(.init(kind: "progress", text: "", rect: rect))
        case .vectorShape: result.append(.init(kind: "shape", text: "", rect: rect))
        case .canvas: result.append(.init(kind: "canvas", text: "", rect: rect))
        case .platform: result.append(.init(kind: "platform", text: "", rect: rect))
        default: break
        }
        if let hostedSubhost { result += hostedSubhost.frames(rect.origin) }
        for child in children{result+=child.frames(origin:p)};return result
    }
    func hostedMouse(_ point: CGPoint, origin: CGPoint = .zero, phase: UInt32, modifiers: UInt, clickCount: UInt32) -> Bool {
        let position = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let rect = CGRect(origin: position, size: frame.size)
        guard rect.contains(point) else { return false }
        if let hostedSubhost {
            hostedSubhost.mouse(point, phase, modifiers, clickCount)
            return true
        }
        for child in children.reversed() where child.hostedMouse(point, origin: position, phase: phase,
                                                                modifiers: modifiers, clickCount: clickCount) {
            return true
        }
        return false
    }
    func layoutPlatformViews(in host: NSView, origin: CGPoint = .zero, namedSpaces: [AnyHashable: CGRect] = [:]) {
        let position = CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY)
        let rect = CGRect(origin: position, size: frame.size)
        placeInDocument?(position)
        placeInHost?(host,rect)
        var spaces = namedSpaces
        if case let .coordinateSpace(name) = kind { spaces[name] = rect }
        if geometry != nil || geometryAction != nil {
            let named = spaces.mapValues { CGRect(x: position.x - $0.minX, y: position.y - $0.minY, width: frame.width, height: frame.height) }
            geometry?.update(global: rect, named: named)
            geometryAction?(GeometryProxy(global: rect, named: named))
        }
        let nativeView: NSView? = switch kind {
        case let .platform(view, _): view
        case let .textField(field): field
        default: nil
        }
        if let view = nativeView {
            if view.superview !== host { host.addSubview(view) }
            let y = _cocoaBoolValue(host.isFlipped) ? position.y : host.bounds.height - position.y - frame.height
            let proposed = CGRect(x: position.x, y: y, width: frame.width, height: frame.height)
            if view.frame != proposed { view.frame = proposed }
        }
        for child in children { child.layoutPlatformViews(in: host, origin: position, namedSpaces: spaces) }
    }
}
public struct MineHostingFrame {public var kind:String;public var text:String;public var rect:CGRect}
package protocol HostingOwner: AnyObject {
    func draw(width: Double, height: Double)
    func mouse(x: Double, y: Double, phase: UInt32, modifiers: UInt, clickCount: UInt32)
    func key(_ code: UInt16, modifiers: UInt, characters: String?, handlesFocus: Bool) -> Bool
    func command(_ selector: String, execute: Bool) -> Bool
    func focusChanged(_ focused: Bool)
    func provider(at point: CGPoint) -> NSItemProvider?
    func contextMenu(at point: CGPoint) -> NSMenu?
    func drop(_ phase: UInt32, point: CGPoint, providers: NSArray?) -> UInt
}
package final class HostingScheduledWork {let work:()->Void;init(_ work:@escaping()->Void){self.work=work}}
package final class HostingWeakBox {weak var owner:(any HostingOwner)?;init(_ owner:any HostingOwner){self.owner=owner}}

package final class HostedSubhost {
    let frames: (CGPoint) -> [MineHostingFrame]
    let mouse: (CGPoint, UInt32, UInt, UInt32) -> Void
    let menu: (CGPoint, CGRect) -> NSMenu?
    init(frames: @escaping (CGPoint) -> [MineHostingFrame], mouse: @escaping (CGPoint, UInt32, UInt, UInt32) -> Void,
         menu: @escaping (CGPoint, CGRect) -> NSMenu?) {
        self.frames = frames
        self.mouse = mouse
        self.menu = menu
    }
}

/// A Mine platform adapter over genuine View/_GraphValue; not an Apple NSHostingView ABI promise.
public final class MineViewHost<Content:View>:HostingOwner {
    public var rootView:Content {didSet{invalidate()}}
    public var environment=EnvironmentValues(){didSet{invalidate()}}
    package let context=HostingContext()
    package var surface:UnsafeMutableRawPointer!
    private var node:LayoutNode?,pressed:LayoutNode?,dirty=true,scheduled=false
    private var gestures: [ActiveGesture] = []
    private var lastGestureEvent: GestureEvent?
    private var gestureTimer: NSTimer?
    private var gestureConsumed = false
    private var buttonRepeatTimer: NSTimer?
    private var buttonDidRepeat = false
    private var draggingSlider: (SliderPresentation, CGRect)?
    private var pointerPosition = CGPoint.zero
    private var hoverPosition: CGPoint?
    private var hovered: [String: (Bool) -> Void] = [:]
    private var tracksHover = false
    private let dropSession = HostingDropSession()
    private var registeredDropTypes = Set<String>()
    private var focusedPath: String?
    private var restoringFocus = false
    private var preferredColorScheme: ColorScheme?
    private weak var currentWindow: NSWindow?
    private var windowIsSheet = false
    private var activeState: ControlActiveState?
    private weak var undoManager: NSUndoManager?
    private var accessibilityLayout: AccessibilityLayout?
    private let toolbar = HostingToolbar()!
    var onLayoutInvalidated: (() -> Void)?
    public private(set) var updateCount=0
    public var bodyEvaluationCount:Int{context.bodyEvaluations}
    public var nsView:NSView{Unmanaged<NSView>.fromOpaque(surface).takeUnretainedValue()}
    public init(rootView:Content){
        precondition(mine_hosting_is_main_thread() != 0);self.rootView=rootView
        let box=Unmanaged.passRetained(HostingWeakBox(self)).toOpaque()
        let callbacks = MineHostingCallbacks(draw: { p, w, h in
            Unmanaged<HostingWeakBox>.fromOpaque(p!).takeUnretainedValue().owner?.draw(width: w, height: h)
        }, mouse: { p, x, y, phase, modifiers, count in
            Unmanaged<HostingWeakBox>.fromOpaque(p!).takeUnretainedValue().owner?.mouse(
                x: x, y: y, phase: phase, modifiers: modifiers, clickCount: count)
        }, release: { p in Unmanaged<HostingWeakBox>.fromOpaque(p!).release() }, key: { p, code, modifiers, chars, focus in
            Unmanaged<HostingWeakBox>.fromOpaque(p!).takeUnretainedValue().owner?.key(code, modifiers: modifiers,
                characters: chars.map { String(cString: $0) }, handlesFocus: focus != 0) == true ? 1 : 0
        }, focus: { p, focused in
            Unmanaged<HostingWeakBox>.fromOpaque(p!).takeUnretainedValue().owner?.focusChanged(focused != 0)
        })
        surface = mine_hosting_surface_create(box, callbacks)
        mine_hosting_surface_command_handler(surface) { context, command, execute in
            guard let context, let command,
                  let owner = Unmanaged<HostingWeakBox>.fromOpaque(context).takeUnretainedValue().owner else { return 0 }
            return owner.command(String(cString: command), execute: execute != 0) ? 1 : 0
        }
        mine_hosting_surface_drop_handler(surface) { context, phase, x, y, array in
            let owner = Unmanaged<HostingWeakBox>.fromOpaque(context!).takeUnretainedValue().owner
            let providers = array.map { Unmanaged<NSArray>.fromOpaque($0).takeUnretainedValue() }
            return owner?.drop(phase, point: CGPoint(x: x, y: y), providers: providers) ?? NSDragOperationNone
        }
        mine_hosting_surface_drag_handler(surface) { context, x, y in
            let owner = Unmanaged<HostingWeakBox>.fromOpaque(context!).takeUnretainedValue().owner
            guard let provider = owner?.provider(at: CGPoint(x:x,y:y)) else { return nil }
            return Unmanaged.passRetained(provider).toOpaque()
        }
        mine_hosting_surface_menu_handler(surface) { context, x, y in
            let owner = Unmanaged<HostingWeakBox>.fromOpaque(context!).takeUnretainedValue().owner
            guard let menu = owner?.contextMenu(at: CGPoint(x: x, y: y)) else { return nil }
            return Unmanaged.passRetained(menu).toOpaque()
        }
        context.notify={[weak self] in self?.invalidate()}
    }
    private func invalidate(){
        precondition(mine_hosting_is_main_thread() != 0);dirty=true
        guard !scheduled else{return};scheduled=true
        let request=HostingScheduledWork {
            self.scheduled = false
            self.onLayoutInvalidated?()
            mine_hosting_surface_invalidate(self.surface)
        }
        mine_hosting_enqueue(Unmanaged.passRetained(request).toOpaque(),{p in
            Unmanaged<HostingScheduledWork>.fromOpaque(p!).takeUnretainedValue().work()
        },{p in Unmanaged<HostingScheduledWork>.fromOpaque(p!).release()})
    }
    @discardableResult public func layout(width: CGFloat? = nil) -> CGSize {
        layout(width: width, height: nil)
    }
    @discardableResult public func layout(width: CGFloat?, height: CGFloat?) -> CGSize {
        layout(width: width, height: height, placeSubviews: true)
    }

    func measure(_ proposal: ProposedViewSize) -> CGSize {
        layout(width: proposal.width, height: proposal.height, placeSubviews: false)
    }

    private func layout(width: CGFloat?, height: CGFloat?, placeSubviews: Bool) -> CGSize {
        precondition(mine_hosting_is_main_thread() != 0)
        let proposal = ProposedViewSize(width: width, height: height)
        let window = nsView.window
        let sheet = window?.sheetParent != nil
        let state = window.map { window -> ControlActiveState in
            if _cocoaBoolValue(window.isKeyWindow) { return .key }
            return _cocoaBoolValue(NSApplication.shared().isActive) ? .active : .inactive
        }
        let manager = (window?.firstResponder as? NSTextView)?.undoManager
            ?? (window?.windowController?.document as? NSDocument)?.undoManager
        if window !== currentWindow || sheet != windowIsSheet || state != activeState || manager !== undoManager {
            currentWindow = window
            windowIsSheet = sheet
            activeState = state
            undoManager = manager
            dirty = true
        }
        if dirty || node==nil || proposal != context.proposal {
            context.environment=environment
            if let state { context.environment.updateWindowEnvironment(activeState: state, undoManager: manager) }
            context.environment.isPresented = sheet || environment.isPresented
            if sheet, let window {
                context.environment.dismiss = DismissAction { [weak window] in
                    guard let window, let parent = window.sheetParent else { return }
                    parent.endSheet(window)
                }
            }
            context.proposal=proposal
            context.begin()
            node=context.root.apply{Content._makeView(view:context.source(rootView,path:"root"),inputs:.init(context:context,path:"root")).node}
            context.end();updateCount+=1;dirty=false
            var types = Set<String>()
            node?.collectDropTypes(into: &types)
            if types != registeredDropTypes {
                registeredDropTypes = types
                nsView.unregisterDraggedTypes()
                if !types.isEmpty { nsView.register(forDraggedTypes: Array(types) as NSArray) }
            }
            let preferred = node?.resolvedColorScheme()
            if preferred != preferredColorScheme {
                preferredColorScheme = preferred
                mine_hosting_set_appearance(surface, preferred == nil ? -1 : preferred == .dark ? 1 : 0)
            }
        }
        let size=node!.measure(width: width, height: height, direction: environment.layoutDirection)
        guard placeSubviews else { return size }
        if context.hasMatchedGeometry { node?.resolveMatchedGeometry() }
        node?.layoutPlatformViews(in: nsView)
        let needsHover = node?.hasHoverRegions() == true
        if needsHover != tracksHover {
            tracksHover = needsHover
            mine_hosting_surface_set_hover_tracking(surface, needsHover ? 1 : 0)
        }
        if hoverPosition != nil { reconcileHover() }
        toolbar.update(context.toolbarItems, window: window, revision: updateCount)
        reconcileFocus()
        let revision = AccessibilityLayout(revision: updateCount, proposal: proposal, focused: focusedPath)
        if accessibilityLayout != revision {
            accessibilityLayout = revision
            node?.installAccessibility(on: surface, focused: focusedPath)
        }
        if !context.pendingViewActions.isEmpty {
            let actions = context.pendingViewActions
            context.pendingViewActions.removeAll(keepingCapacity: true)
            actions.forEach { $0() }
        }
        if context.hasPreferenceObservers { node?.notifyPreferenceObservers() }
        return size
    }
    public func frameSnapshot(width:CGFloat? = nil)->[MineHostingFrame]{layout(width:width);return node!.frames()}
    public func frameSnapshot(width: CGFloat?, height: CGFloat?) -> [MineHostingFrame] {
        layout(width: width, height: height)
        return node!.frames()
    }
    package func provider(at point: CGPoint) -> NSItemProvider? { node?.provider(at:point) }
    package func contextMenu(at point: CGPoint) -> NSMenu? {
        if node == nil { layout(width: nsView.bounds.width, height: nsView.bounds.height) }
        return node?.contextMenu(at: point)
    }
    package func drop(_ phase: UInt32, point: CGPoint, providers: NSArray?) -> UInt {
        let offered = providers?.compactMap { $0 as? NSItemProvider } ?? []
        return MainActor.assumeIsolated { dropSession.event(phase, point: point, providers: offered, node: node) }
    }
    public func draw(width: Double, height: Double) {
        layout(width: CGFloat(width), height: CGFloat(height))
        node?.draw(origin: .zero, pressed: context.pressedButtonPath, focused: focusedPath)
    }
    public func mouse(x:Double,y:Double,phase:UInt32){
        mouse(x: x, y: y, phase: phase, modifiers: 0, clickCount: 1)
    }
    package func mouse(x: Double, y: Double, phase: UInt32, modifiers: UInt, clickCount: UInt32) {
        precondition(mine_hosting_is_main_thread() != 0)
        let point = CGPoint(x:x,y:y)
        if phase == 3 || phase == 4 {
            hoverPosition = phase == 3 ? point : nil
            reconcileHover()
            return
        }
        if let node, node.hostedMouse(point, phase: phase, modifiers: modifiers, clickCount: clickCount) { return }
        pointerPosition = point
        let event = GestureEvent(phase: phase == 0 ? .down : phase == 1 ? .up : .moved, point: point,
                                 time: Date.timeIntervalSinceReferenceDate,
                                 modifiers: EventModifiers(rawValue: Int(truncatingIfNeeded: modifiers)),
                                 clickCount: Int(clickCount))
        if phase==0 {
            stopButtonRepeating()
            buttonDidRepeat = false
            if let target = node?.focusHit(point) { setFocus(target) }
            else { setFocus(nil) }
            finishGestures()
            gestureConsumed = false
            let mounted = node?.gestureHits(point) ?? []
            let high = mounted.filter { $0.0.priority == .high }
            let ordinary = mounted.reversed().filter { $0.0.priority == .ordinary }
            let concurrent = mounted.filter { $0.0.priority == .simultaneous }
            context.root.apply {
                gestures = (high + ordinary + concurrent).map { $0.0.build($0.1, $0.2) }
            }
            sendGesture(event)
            if !gestures.isEmpty {
                gestureTimer = NSTimer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: _cocoaBool(true)) { [weak self] _ in
                    guard let self, let latest = self.lastGestureEvent else { return }
                    self.sendGesture(GestureEvent(phase: .timer, point: latest.point,
                        time: Date.timeIntervalSinceReferenceDate, modifiers: latest.modifiers,
                        clickCount: latest.clickCount))
                }
            }
            let hit = node?.hit(point)
            pressed = hit?.0
            if let hit, case let .slider(slider) = hit.0.kind {
                draggingSlider = (slider, hit.1)
                slider.editing(true)
                moveSlider(slider, in: hit.1, point: point)
            }
            if let pressed, case let .button(button) = pressed.kind {
                context.pressedButtonPath = button.path
                dirty = true
                if button.repeats { scheduleButtonRepeat(after: 0.5) }
            }
            mine_hosting_surface_invalidate(surface)
        } else if phase==1 {
            stopButtonRepeating()
            sendGesture(event)
            finishGestures()
            let target = pressed
            if let (slider, rect) = draggingSlider {
                draggingSlider = nil
                moveSlider(slider, in: rect, point: point)
                slider.editing(false)
            }
            let buttonPath = context.pressedButtonPath
            pressed = nil
            if buttonPath != nil {
                context.pressedButtonPath = nil
                dirty = true
            }
            mine_hosting_surface_invalidate(surface)
            if !gestureConsumed, clickCount == 2, target != nil,
               let action = node?.collectionPrimaryAction(at: point) {
                action()
                return
            }
            if !gestureConsumed, let target, let (current, _) = node?.hit(point) {
                switch target.kind {
                case .button:
                    if !buttonDidRepeat, case let .button(button) = current.kind, button.path == buttonPath { button.action() }
                case let .toggle(get, set) where current === target: set(!get())
                default: break
                }
            }
        } else {
            sendGesture(event)
            if let (slider, rect) = draggingSlider { moveSlider(slider, in: rect, point: point) }
        }
    }
    private func moveSlider(_ slider: SliderPresentation, in rect: CGRect, point: CGPoint) {
        let fraction = min(1, max(0, Double(point.x - rect.minX) / max(Double(rect.width), 1)))
        let lo = slider.range.lowerBound, hi = slider.range.upperBound
        slider.set(lo + (hi-lo)*fraction)
        mine_hosting_surface_invalidate(surface)
    }
    private func stopButtonRepeating() {
        buttonRepeatTimer?.invalidate()
        buttonRepeatTimer = nil
    }
    private func reconcileHover() {
        var next: [String: (Bool) -> Void] = [:]
        if let hoverPosition, tracksHover { node?.hoveredRegions(at: hoverPosition, into: &next) }
        let previous = hovered
        hovered = next
        for (key, callback) in previous where next[key] == nil { callback(false) }
        for (key, callback) in next where previous[key] == nil { callback(true) }
    }
    private func scheduleButtonRepeat(after interval: TimeInterval) {
        buttonRepeatTimer = NSTimer.scheduledTimer(withTimeInterval: interval, repeats: _cocoaBool(false)) { [weak self] _ in
            guard let self, let path = self.context.pressedButtonPath, !self.gestureConsumed else { return }
            if let hit = self.node?.hit(self.pointerPosition), case let .button(button) = hit.0.kind, button.path == path {
                self.buttonDidRepeat = true
                button.action()
            }
            self.scheduleButtonRepeat(after: 0.1)
        }
    }
    private func sendGesture(_ event: GestureEvent) {
        lastGestureEvent = event
        var selected: ActiveGesture?
        for gesture in gestures {
            if gesture.priority == .simultaneous || selected == nil {
                if gesture.receive(event), gesture.priority != .simultaneous { selected = gesture }
            }
        }
        if let selected {
            gestureConsumed = true
            for gesture in gestures where gesture !== selected && gesture.priority != .simultaneous {
                gesture.cancel()
            }
        }
    }
    private func finishGestures() {
        gestureTimer?.invalidate()
        gestureTimer = nil
        for gesture in gestures { gesture.cancel() }
        gestures.removeAll(keepingCapacity: true)
        lastGestureEvent = nil
    }
    private func reconcileFocus() {
        let targets = node?.focusTargets() ?? []
        if let requested = targets.first(where: { $0.binding?.isFocused() == true }) {
            if focusedPath != requested.path { setFocus(requested) }
        } else if let focusedPath {
            let target = targets.first { $0.path == focusedPath }
            if target == nil || target?.binding != nil { setFocus(nil) }
        }
    }
    private func setFocus(_ next: FocusTarget?) {
        let previous = focusedPath
        guard next?.path != previous else { return }
        focusedPath = next?.path
        if let previous {
            node?.focusTargets().first(where: { $0.path == previous })?.binding?.set(false)
        }
        next?.binding?.set(true)
        if next != nil {
            restoringFocus = true
            mine_hosting_request_focus(surface, 1)
            restoringFocus = false
        } else if previous != nil && !restoringFocus {
            mine_hosting_request_focus(surface, 0)
        }
        mine_hosting_surface_invalidate(surface)
    }
    package func key(_ code: UInt16, modifiers: UInt, characters: String?, handlesFocus: Bool) -> Bool {
        let shortcut: KeyEquivalent?
        switch code {
        case 36, 76: shortcut = .return
        case 53: shortcut = .escape
        case 51: shortcut = .delete
        default: shortcut = characters?.first.map { KeyEquivalent($0) }
        }
        if let shortcut, node?.activateShortcut(shortcut, flags: modifiers) == true { return true }
        guard handlesFocus else { return false }
        let commandModifiers = EventModifiers.shift.rawValue | EventModifiers.command.rawValue
            | EventModifiers.option.rawValue | EventModifiers.control.rawValue
        if Int(modifiers) & commandModifiers == 0 {
            switch code {
            case 53: if command("cancelOperation:", execute: true) { return true }
            case 51, 117: if command("delete:", execute: true) { return true }
            default: break
            }
        }
        let targets = node?.focusTargets() ?? []
        guard !targets.isEmpty else { return false }
        let index = targets.firstIndex { $0.path == focusedPath }
        if code == 48 {
            let backward = modifiers & (1 << 17) != 0
            let next = index.map { $0 + (backward ? -1 : 1) } ?? (backward ? targets.count - 1 : 0)
            guard targets.indices.contains(next) else { setFocus(nil); return false }
            setFocus(targets[next])
            return true
        }
        if (code == 36 || code == 49 || code == 76), let index, let activate = targets[index].activate {
            activate()
            return true
        }
        return false
    }
    package func command(_ selector: String, execute: Bool) -> Bool {
        guard let action = node?.action(forCommand: selector) else { return false }
        if execute { action() }
        return true
    }
    package func focusChanged(_ focused: Bool) {
        if !focused && !restoringFocus {
            stopButtonRepeating()
            if let slider = draggingSlider?.0 { draggingSlider = nil; slider.editing(false) }
            restoringFocus = true
            setFocus(nil)
            restoringFocus = false
        }
    }
    public func sendMouse(x:CGFloat,y:CGFloat,phase:UInt32){mine_hosting_surface_mouse(surface,Double(x),Double(y),phase)}
    public func cpuSnapshot(width:UInt32,height:UInt32)->[UInt32]{
        var pixels=[UInt32](repeating:0,count:Int(width)*Int(height))
        pixels.withUnsafeMutableBufferPointer{mine_hosting_surface_snapshot(surface,$0.baseAddress,width,height)};return pixels
    }
    deinit {
        finishGestures()
        stopButtonRepeating()
        mine_hosting_surface_release(surface)
    }
}
