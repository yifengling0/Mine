// SPDX-License-Identifier: MIT
public import Combine
public import Foundation
import MineSwiftUIHosting

private struct ObjectEnvironmentKey<Object: ObservableObject>: EnvironmentKey {
    static var defaultValue: Object? { nil }
}
package struct ObjectEnvironmentIndex<Object: ObservableObject>: Hashable {}
extension EnvironmentValues {
    package subscript<Object: ObservableObject>(object index: ObjectEnvironmentIndex<Object>) -> Object? {
        get { self[ObjectEnvironmentKey<Object>.self] }
        set { self[ObjectEnvironmentKey<Object>.self] = newValue }
    }
}

extension ObservableObject {
    public static var environmentStores: WritableKeyPath<EnvironmentValues, Self?> {
        \EnvironmentValues.[object: ObjectEnvironmentIndex<Self>()]
    }
}

extension View {
    public func environmentObject<Object: ObservableObject>(_ object: Object) -> some View {
        environment(Object.environmentStores, object)
    }
}

@propertyWrapper public struct EnvironmentObject<ObjectType: ObservableObject>: DynamicProperty {
    package var object: ObjectType?
    public init() {}
    public var wrappedValue: ObjectType {
        if let object { return object }
        error()
    }
    public var projectedValue: Wrapper { Wrapper(object: wrappedValue) }

    public mutating func update() {
        object = BodyUpdate.environment?[keyPath: ObjectType.environmentStores]
        if let object { BodyUpdate.context?.watch(object) }
    }
    public func error() -> Never {
        fatalError("No ObservableObject of type \(ObjectType.self) is available in this view's environment")
    }

    @dynamicMemberLookup public struct Wrapper {
        fileprivate var object: ObjectType
        public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Value>) -> Binding<Value> {
            Binding(get: { object[keyPath: keyPath] }, set: { object[keyPath: keyPath] = $0 })
        }
    }
}

public enum ColorScheme: Hashable, Sendable { case light, dark }
@frozen public enum Visibility: Hashable, CaseIterable, Sendable { case automatic, visible, hidden }
public struct DismissAction {
    private var action: (() -> Void)?
    package init(_ action: (() -> Void)? = nil) { self.action = action }
    @MainActor public func callAsFunction() { action?() }
}
private enum DismissActionKey: EnvironmentKey { static let defaultValue = DismissAction() }
private enum PresentedKey: EnvironmentKey { static let defaultValue = false }
private enum EnabledKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    public internal(set) var dismiss: DismissAction {
        get { self[DismissActionKey.self] }
        set { self[DismissActionKey.self] = newValue }
    }
    public internal(set) var isPresented: Bool {
        get { self[PresentedKey.self] }
        set { self[PresentedKey.self] = newValue }
    }
    public var isEnabled: Bool {
        get { self[EnabledKey.self] }
        set { self[EnabledKey.self] = newValue }
    }
}

@frozen public struct _EnvironmentKeyTransformModifier<Value>: ViewModifier {
    public var keyPath: WritableKeyPath<EnvironmentValues, Value>
    public var transform: (inout Value) -> Void

    @inlinable public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void) {
        self.keyPath = keyPath
        self.transform = transform
    }

    public func body(content: Content) -> Never { preconditionFailure("Environment is a primitive modifier") }

    private static func apply<T>(_ modifier: Self, context: HostingContext, _ body: () -> T) -> T {
        let previous = context.environment
        modifier.transform(&context.environment[keyPath: modifier.keyPath])
        defer { context.environment = previous }
        return body()
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        apply(modifier.value.value, context: inputs.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        apply(modifier.value.value, context: inputs.base.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

extension View {
    @inlinable nonisolated public func transformEnvironment<Value>(_ keyPath: WritableKeyPath<EnvironmentValues, Value>,
        transform: @escaping (inout Value) -> Void) -> some View {
        modifier(_EnvironmentKeyTransformModifier(keyPath: keyPath, transform: transform))
    }

    @inlinable nonisolated public func disabled(_ disabled: Bool) -> some View {
        transformEnvironment(\.isEnabled) { $0 = $0 && !disabled }
    }
}
public struct PreferredColorSchemeKey: PreferenceKey {
    public static var defaultValue: ColorScheme? { nil }
    public static func reduce(value: inout ColorScheme?, nextValue: () -> ColorScheme?) {
        if let next = nextValue() { value = next }
    }
}
private enum ColorSchemeKey: EnvironmentKey {
    static var defaultValue: ColorScheme { mine_hosting_dark_appearance(nil) != 0 ? .dark : .light }
}
extension EnvironmentValues {
    public var colorScheme: ColorScheme {
        get { self[ColorSchemeKey.self] }
        set { self[ColorSchemeKey.self] = newValue }
    }
}
extension View {
    public func preferredColorScheme(_ colorScheme: ColorScheme?) -> some View {
        PreferredColorSchemeWriter(scheme: colorScheme, content: self)
    }
}
private struct PreferredColorSchemeWriter<Content: View>: PrimitiveView {
    let scheme: ColorScheme?
    let content: Content
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let scheme = view.value.value.scheme
        let previous = inputs.context.environment
        if let scheme { inputs.context.environment.colorScheme = scheme }
        defer { inputs.context.environment = previous }
        let output = Content._makeView(view: view[\.content], inputs: inputs)
        output.node.preferredColorScheme = scheme
        return output
    }
}
extension LayoutNode {
    func resolvedColorScheme() -> ColorScheme? {
        if let preferredColorScheme { return preferredColorScheme }
        for child in children {
            if let scheme = child.resolvedColorScheme() { return scheme }
        }
        return nil
    }
}
