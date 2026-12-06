// SPDX-License-Identifier: MIT
import AppKit
public import Foundation

public struct Stepper<Label: View>: View {
    private let label: Label
    private let editor: AnyView?
    private let increment: (() -> Void)?
    private let decrement: (() -> Void)?
    private let editing: (Bool) -> Void

    private init(label: Label, editor: AnyView? = nil, increment: (() -> Void)?,
                 decrement: (() -> Void)?, editing: @escaping (Bool) -> Void) {
        self.label = label
        self.editor = editor
        self.increment = increment
        self.decrement = decrement
        self.editing = editing
    }

    public init(onIncrement: (() -> Void)?, onDecrement: (() -> Void)?,
                onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) {
        self.init(label: label(), increment: onIncrement, decrement: onDecrement, editing: onEditingChanged)
    }

    public init(@ViewBuilder label: () -> Label, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?,
                onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.init(onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged, label: label)
    }

    public init<V: Strideable>(value: Binding<V>, step: V.Stride = 1,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) {
        self.init(value: value, bounds: nil, step: step, label: label(), editing: onEditingChanged)
    }

    public init<V: Strideable>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) {
        self.init(value: value, bounds: bounds, step: step, label: label(), editing: onEditingChanged)
    }

    @available(macOS 13.0, *)
    public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput>, step: F.FormatInput.Stride = 1,
        format: F, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where F.FormatInput: BinaryFloatingPoint, F.FormatOutput == String {
        self.init(value: value, bounds: nil, step: step, label: label(), editing: onEditingChanged,
                  editor: AnyView(TextField(value: value, format: format) { EmptyView() }))
    }

    @available(macOS 13.0, *)
    public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput>, in bounds: ClosedRange<F.FormatInput>,
        step: F.FormatInput.Stride = 1, format: F, @ViewBuilder label: () -> Label,
        onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where F.FormatInput: BinaryFloatingPoint, F.FormatOutput == String {
        let constrained = Binding(get: { value.wrappedValue }, set: { newValue, transaction in
            guard !newValue.isNaN else { return }
            var binding = value
            binding.transaction = transaction
            binding.wrappedValue = min(bounds.upperBound, max(bounds.lowerBound, newValue))
        })
        self.init(value: value, bounds: bounds, step: step, label: label(), editing: onEditingChanged,
                  editor: AnyView(TextField(value: constrained, format: format) { EmptyView() }))
    }

    private init<V: Strideable>(value: Binding<V>, bounds: ClosedRange<V>?, step: V.Stride,
        label: Label, editing: @escaping (Bool) -> Void, editor: AnyView? = nil) {
        self.init(label: label, editor: editor,
                  increment: { updateStep(value, bounds: bounds, step: step, increment: true) },
                  decrement: { updateStep(value, bounds: bounds, step: step, increment: false) },
                  editing: editing)
    }

    public var body: some View {
        HStack(spacing: 6) {
            label
            editor
            StepperControl(increment: increment, decrement: decrement, editing: editing)
        }
    }
}

private func updateStep<Value: Strideable>(_ value: Binding<Value>, bounds: ClosedRange<Value>?,
    step: Value.Stride, increment: Bool) {
    guard step > 0 else { return }
    let current = value.wrappedValue
    let next: Value
    if let integer = current as? any FixedWidthInteger, let amount = step as? any BinaryInteger,
       let updated = integer.stepping(by: amount, increment: increment) as? Value {
        next = updated
    } else {
        next = current.advanced(by: increment ? step : -step)
    }
    let bounded = bounds.map { min($0.upperBound, max($0.lowerBound, next)) } ?? next
    if bounded != current { value.wrappedValue = bounded }
}

private extension FixedWidthInteger {
    func stepping<Step: BinaryInteger>(by step: Step, increment: Bool) -> Self {
        let boundary = increment ? Self.max : Self.min
        let distance = increment ? boundary &- self : self &- boundary
        guard let amount = Magnitude(exactly: step), amount <= Magnitude(truncatingIfNeeded: distance) else {
            return boundary
        }
        let bits = Self(truncatingIfNeeded: amount)
        return increment ? self &+ bits : self &- bits
    }
}

private struct StepperControl: NSViewRepresentable {
    let increment: (() -> Void)?
    let decrement: (() -> Void)?
    let editing: (Bool) -> Void

    func makeNSView(context: Context) -> StepperButton {
        let view = StepperButton(frame: .zero)!
        view.minValue = -1
        view.maxValue = 1
        view.valueWraps = _cocoaBool(false)
        view.target = view
        view.action = NSSelectorFromString("step:")
        return view
    }

    func updateNSView(_ view: StepperButton, context: Context) {
        view.incrementAction = increment
        view.decrementAction = decrement
        view.editing = editing
        view.isEnabled = _cocoaBool(context.environment.isEnabled && (increment != nil || decrement != nil))
        view.controlSize = context.environment.controlSize.appKitSize
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StepperButton, context: Context) -> CGSize? {
        let scale = context.environment.controlSize.scale
        let size = nsView.cell?.cellSize ?? .zero
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    static func dismantleNSView(_ view: StepperButton, coordinator: Void) {
        view.finishEditing()
        view.incrementAction = nil
        view.decrementAction = nil
        view.editing = nil
    }
}

private final class StepperButton: NSStepper {
    var incrementAction: (() -> Void)?
    var decrementAction: (() -> Void)?
    var editing: ((Bool) -> Void)?
    private var activeEditing: ((Bool) -> Void)?

    @objc func step(_ sender: NSStepper) {
        let direction = sender.doubleValue
        sender.doubleValue = 0
        if direction > 0 { incrementAction?() }
        if direction < 0 { decrementAction?() }
    }

    override func mouseDown(_ event: NSEvent!) {
        finishEditing()
        if _cocoaBoolValue(isEnabled), let editing {
            activeEditing = editing
            editing(true)
        }
        super.mouseDown(event)
    }

    override func mouseUp(_ event: NSEvent!) {
        super.mouseUp(event)
        finishEditing()
    }

    override func viewWillMove(to newWindow: NSWindow!) {
        if newWindow == nil { finishEditing() }
        super.viewWillMove(to: newWindow)
    }

    func finishEditing() {
        let callback = activeEditing
        activeEditing = nil
        callback?(false)
    }
}
