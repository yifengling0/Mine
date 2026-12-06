// SPDX-License-Identifier: MIT
// Public SwiftUI storage, localization, and text-selection types with real
// UserDefaults / Binding behavior. Selection highlighting is not implemented.

public import Foundation
public import Combine

@frozen public struct LocalizedStringKey: Equatable, ExpressibleByStringInterpolation {
    @usableFromInline var string: String
    @usableFromInline var hasFormatting: Bool
    @usableFromInline var arguments: [FormatArgument]

    @usableFromInline struct FormatArgument: Equatable {
        let value: any CVarArg
        let equality: (Any) -> Bool
        let identity: Any

        init<T: CVarArg & Equatable>(_ value: T) {
            self.value = value
            identity = value
            equality = { ($0 as? T) == value }
        }

        init<T: _FormatSpecifiable>(_ source: T) {
            value = source._arg
            identity = source
            equality = { ($0 as? T) == source }
        }

        @usableFromInline static func == (lhs: Self, rhs: Self) -> Bool { lhs.equality(rhs.identity) }
    }

    public init(stringLiteral value: String) { string = value; hasFormatting = false; arguments = [] }
    public init(_ value: String) { self.init(stringLiteral: value) }
    public init(stringInterpolation: StringInterpolation) {
        string = stringInterpolation.key
        hasFormatting = true
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [FormatArgument] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
            arguments.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) {
            key.append(literal.replacingOccurrences(of: "%", with: "%%"))
        }
        public mutating func appendInterpolation(_ string: String) {
            key.append("%@")
            arguments.append(FormatArgument(string))
        }
        public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T) {
            appendInterpolation(value, specifier: value._specifier)
        }
        public mutating func appendInterpolation<T: _FormatSpecifiable>(_ value: T, specifier: String) {
            key.append(specifier)
            arguments.append(FormatArgument(value))
        }
    }
}

public protocol _FormatSpecifiable: Equatable {
    associatedtype _Arg: CVarArg
    var _arg: _Arg { get }
    var _specifier: String { get }
}

extension Int: _FormatSpecifiable { public var _arg: Int64 { Int64(self) }; public var _specifier: String { "%lld" } }
extension Int8: _FormatSpecifiable { public var _arg: Int32 { Int32(self) }; public var _specifier: String { "%d" } }
extension Int16: _FormatSpecifiable { public var _arg: Int32 { Int32(self) }; public var _specifier: String { "%d" } }
extension Int32: _FormatSpecifiable { public var _arg: Int32 { self }; public var _specifier: String { "%d" } }
extension Int64: _FormatSpecifiable { public var _arg: Int64 { self }; public var _specifier: String { "%lld" } }
extension UInt: _FormatSpecifiable { public var _arg: UInt64 { UInt64(self) }; public var _specifier: String { "%llu" } }
extension UInt8: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) }; public var _specifier: String { "%u" } }
extension UInt16: _FormatSpecifiable { public var _arg: UInt32 { UInt32(self) }; public var _specifier: String { "%u" } }
extension UInt32: _FormatSpecifiable { public var _arg: UInt32 { self }; public var _specifier: String { "%u" } }
extension UInt64: _FormatSpecifiable { public var _arg: UInt64 { self }; public var _specifier: String { "%llu" } }
extension Float: _FormatSpecifiable { public var _arg: Float { self }; public var _specifier: String { "%f" } }
extension Double: _FormatSpecifiable { public var _arg: Double { self }; public var _specifier: String { "%lf" } }

extension Text {
    @_disfavoredOverload
    public init(_ resource: LocalizedStringResource) {
        self.init(verbatim: String(localized: resource))
    }

    public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: NSBundle? = nil,
                comment: StaticString? = nil) {
        let format = (bundle ?? NSBundle.main())?.localizedString(forKey: key.string, value: nil,
                                                                 table: tableName) ?? key.string
        let value = key.hasFormatting ? withVaList(key.arguments.map(\.value)) { arguments in
            String._unconditionallyBridgeFromObjectiveC(NSString(format: format, arguments: arguments))
        } : format
        self.init(verbatim: value)
    }
}

extension Button where Label == Text {
    public init(_ titleKey: LocalizedStringKey, action: @escaping () -> Void) {
        self.init(action: action) { Text(titleKey) }
    }
}

@frozen @propertyWrapper
public struct Environment<Value>: DynamicProperty {
    @usableFromInline @frozen enum Content {
        case keyPath(KeyPath<EnvironmentValues, Value>)
        case value(Value)
    }
    @usableFromInline var content: Content

    @inlinable public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
        content = .keyPath(keyPath)
    }
    public var wrappedValue: Value {
        switch content {
        case let .keyPath(keyPath): return EnvironmentValues()[keyPath: keyPath]
        case let .value(value): return value
        }
    }
    public mutating func update() {
        if case let .keyPath(keyPath) = content, let environment = BodyUpdate.environment {
            content = .value(environment[keyPath: keyPath])
        }
    }
}

@frozen public struct _EnvironmentKeyWritingModifier<Value>: ViewModifier {
    public var keyPath: WritableKeyPath<EnvironmentValues, Value>
    public var value: Value

    @inlinable public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, value: Value) {
        self.keyPath = keyPath
        self.value = value
    }

    public func body(content: Content) -> Never { preconditionFailure("Environment is a primitive modifier") }

    private static func update<T>(_ modifier: Self, context: HostingContext, body: () -> T) -> T {
        let previous = context.environment
        context.environment[keyPath: modifier.keyPath] = modifier.value
        defer { context.environment = previous }
        return body()
    }

    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        update(modifier.value.value, context: inputs.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        update(modifier.value.value, context: inputs.base.context) { body(_Graph(), inputs) }
    }

    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs,
                                                 body: (_ViewListCountInputs) -> Int?) -> Int? {
        body(inputs)
    }
}

@propertyWrapper
public struct ObservedObject<ObjectType: ObservableObject>: DynamicProperty {
    public var wrappedValue: ObjectType
    public init(wrappedValue: ObjectType) { self.wrappedValue = wrappedValue }
    public var projectedValue: Wrapper { Wrapper(object: wrappedValue) }
    public mutating func update() {
        BodyUpdate.context?.watch(wrappedValue)
    }

    @dynamicMemberLookup
    public struct Wrapper {
        public var object: ObjectType
        public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Value>) -> Binding<Value> {
            Binding(get: { object[keyPath: keyPath] }, set: { object[keyPath: keyPath] = $0 })
        }
    }
}

@propertyWrapper
public struct StateObject<ObjectType: ObservableObject>: DynamicProperty {
    package var thunk: () -> ObjectType
    package var storage: AnyLocation<ObjectType>?
    public var wrappedValue: ObjectType { storage?.get() ?? thunk() }
    public init(wrappedValue object: @autoclosure @escaping () -> ObjectType) { thunk = object }
    public var projectedValue: ObservedObject<ObjectType>.Wrapper {
        ObservedObject.Wrapper(object: wrappedValue)
    }
    public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs) {
        let context = inputs.context, path = inputs.path
        buffer.updates.append { pointer in
            let field = pointer.advanced(by: fieldOffset).assumingMemoryBound(to: Self.self)
            if let existing: HostingLocation<ObjectType> = context.existingState(path: path, offset: fieldOffset) {
                field.pointee.storage = existing
            } else {
                field.pointee.storage = context.state(field.pointee.thunk(), path: path, offset: fieldOffset)
            }
            field.pointee.update()
        }
    }
    public mutating func update() {
        BodyUpdate.context?.watch(wrappedValue)
    }
}

@usableFromInline final class DefaultsLocation<Value>: AnyLocation<Value> {
    let key: String
    let explicitStore: NSUserDefaults?
    let store: NSUserDefaults
    let defaultValue: Value
    let read: (NSUserDefaults, String) -> Value?
    let write: (NSUserDefaults, String, Value) -> Void
    private var readFlag = false

    init(key: String, explicitStore: NSUserDefaults?, store: NSUserDefaults, defaultValue: Value,
         read: @escaping (NSUserDefaults, String) -> Value?,
         write: @escaping (NSUserDefaults, String, Value) -> Void) {
        self.key = key
        self.explicitStore = explicitStore
        self.store = store
        self.defaultValue = defaultValue
        self.read = read
        self.write = write
        super.init()
    }

    override var wasRead: Bool {
        get { readFlag }
        set { readFlag = newValue }
    }
    override func get() -> Value {
        readFlag = true
        guard store.object(forKey: key) != nil else { return defaultValue }
        return read(store, key) ?? defaultValue
    }
    override func set(_ value: Value, transaction: Transaction) {
        write(store, key, value)
    }
}

@frozen @propertyWrapper public struct AppStorage<Value>: DynamicProperty {
    @usableFromInline var location: DefaultsLocation<Value>

    private init(key: String, store: NSUserDefaults?, defaultValue: Value,
                 read: @escaping (NSUserDefaults, String) -> Value?,
                 write: @escaping (NSUserDefaults, String, Value) -> Void) {
        location = DefaultsLocation(key: key, explicitStore: store, store: store ?? .standard(),
                                    defaultValue: defaultValue, read: read, write: write)
    }

    public var wrappedValue: Value {
        get { location.get() }
        nonmutating set { location.set(newValue, transaction: Transaction()) }
    }
    public var projectedValue: Binding<Value> { Binding(value: wrappedValue, location: location) }

    public mutating func update() {
        let store = location.explicitStore ?? BodyUpdate.environment?.defaultAppStorage ?? .standard()
        if store !== location.store {
            location = DefaultsLocation(key: location.key, explicitStore: location.explicitStore, store: store,
                                        defaultValue: location.defaultValue, read: location.read, write: location.write)
        }
        BodyUpdate.context?.watchDefaults(store)
    }

    public init(wrappedValue: Bool, _ key: String, store: NSUserDefaults? = nil) where Value == Bool {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { _cocoaBoolValue($0.bool(forKey: $1)) },
                  write: { $0.setBool(_cocoaBool($2), forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == Int {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.integer(forKey: $1) }, write: { $0.setInteger($2, forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == Double {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.double(forKey: $1) }, write: { $0.setDouble($2, forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == String {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.string(forKey: $1) }, write: { $0.setObject($2, forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == URL {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.url(forKey: $1).map { URL._unconditionallyBridgeFromObjectiveC($0) } },
                  write: { $0.setURL($2._bridgeToObjectiveC(), forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == Date {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { ($0.object(forKey: $1) as? NSDate).map { Date._unconditionallyBridgeFromObjectiveC($0) } },
                  write: { $0.setObject($2._bridgeToObjectiveC(), forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil) where Value == Data {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.data(forKey: $1).map { Data._unconditionallyBridgeFromObjectiveC($0) } },
                  write: { $0.setObject($2._bridgeToObjectiveC(), forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == Int {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { Value(rawValue: $0.integer(forKey: $1)) },
                  write: { $0.setInteger($2.rawValue, forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: NSUserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == String {
        self.init(key: key, store: store, defaultValue: wrappedValue,
                  read: { $0.string(forKey: $1).flatMap(Value.init(rawValue:)) },
                  write: { $0.setObject($2.rawValue, forKey: $1) })
    }

    private init<Stored>(_ key: String, store: NSUserDefaults?, using prototype: AppStorage<Stored>)
        where Value == Stored? {
        let read = prototype.location.read
        let write = prototype.location.write
        self.init(key: key, store: store, defaultValue: nil,
                  read: { read($0, $1) },
                  write: { store, key, value in
                      if let value { write(store, key, value) }
                      else { store.removeObject(forKey: key) }
                  })
    }

    public init<R>(_ key: String, store: NSUserDefaults? = nil)
        where Value == R?, R: RawRepresentable, R.RawValue == String {
        self.init(key: key, store: store, defaultValue: nil,
                  read: { $0.string(forKey: $1).flatMap(R.init(rawValue:)) },
                  write: { store, key, value in
                      if let value { store.setObject(value.rawValue, forKey: key) }
                      else { store.removeObject(forKey: key) }
                  })
    }

    public init<R>(_ key: String, store: NSUserDefaults? = nil)
        where Value == R?, R: RawRepresentable, R.RawValue == Int {
        self.init(key: key, store: store, defaultValue: nil,
                  read: { R(rawValue: $0.integer(forKey: $1)) },
                  write: { store, key, value in
                      if let value { store.setInteger(value.rawValue, forKey: key) }
                      else { store.removeObject(forKey: key) }
                  })
    }
}

extension AppStorage where Value: ExpressibleByNilLiteral {
    public init(_ key: String, store: NSUserDefaults? = nil) where Value == Bool? {
        self.init(key, store: store, using: AppStorage<Bool>(wrappedValue: false, key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == Int? {
        self.init(key, store: store, using: AppStorage<Int>(wrappedValue: 0, key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == Double? {
        self.init(key, store: store, using: AppStorage<Double>(wrappedValue: 0, key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == String? {
        self.init(key, store: store, using: AppStorage<String>(wrappedValue: "", key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == URL? {
        self.init(key, store: store, using: AppStorage<URL>(wrappedValue: URL(fileURLWithPath: "/"), key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == Date? {
        self.init(key, store: store, using: AppStorage<Date>(wrappedValue: Date(timeIntervalSinceReferenceDate: 0),
                                                             key, store: store))
    }

    public init(_ key: String, store: NSUserDefaults? = nil) where Value == Data? {
        self.init(key, store: store, using: AppStorage<Data>(wrappedValue: Data(), key, store: store))
    }
}

private enum DefaultAppStorageKey: EnvironmentKey {
    static var defaultValue: NSUserDefaults { .standard() }
}
extension EnvironmentValues {
    fileprivate var defaultAppStorage: NSUserDefaults {
        get { self[DefaultAppStorageKey.self] }
        set { self[DefaultAppStorageKey.self] = newValue }
    }
}
extension View {
    nonisolated public func defaultAppStorage(_ store: NSUserDefaults) -> some View {
        environment(\.defaultAppStorage, store)
    }
}

public struct LabeledContent<Label, Content> {
    private var label: Label
    private var content: Content
}

extension LabeledContent: View where Label: View, Content: View {
    nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.content = content()
    }

    public var body: some View {
        StyledLabeledContent(label: label, content: content)
    }
}

extension LabeledContent where Label == Text, Content: View {
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }

    @_disfavoredOverload
    public init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

extension LabeledContent where Label == Text, Content == Text {
    public init<S>(_ title: LocalizedStringKey, value: S) where S: StringProtocol {
        self.init(content: { Text(String(value)) }, label: { Text(title) })
    }
    @_disfavoredOverload
    public init<S>(_ title: LocalizedStringResource, value: S) where S: StringProtocol {
        self.init(content: { Text(String(value)) }, label: { Text(title) })
    }
    @_disfavoredOverload
    public init<S, V>(_ title: S, value: V) where S: StringProtocol, V: StringProtocol {
        self.init(content: { Text(String(value)) }, label: { Text(title) })
    }

    public init<F: FormatStyle>(_ title: LocalizedStringKey, value: F.FormatInput, format: F)
        where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(title, value: format.format(value))
    }

    @_disfavoredOverload
    public init<F: FormatStyle>(_ title: LocalizedStringResource, value: F.FormatInput, format: F)
        where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(title, value: format.format(value))
    }

    @_disfavoredOverload
    public init<S: StringProtocol, F: FormatStyle>(_ title: S, value: F.FormatInput, format: F)
        where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(title, value: format.format(value))
    }
}

@MainActor @preconcurrency
public protocol LabeledContentStyle {
    associatedtype Body: View
    typealias Configuration = LabeledContentStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct LabeledContentStyleConfiguration {
    public struct Label: PrimitiveView {
        fileprivate var contentView: AnyView
        nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
            AnyView._makeView(view: view[\.contentView], inputs: inputs)
        }
    }

    public struct Content: PrimitiveView {
        fileprivate var contentView: AnyView
        nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
            AnyView._makeView(view: view[\.contentView], inputs: inputs)
        }
    }

    public let label: Label
    public let content: Content
}

extension LabeledContent where Label == LabeledContentStyleConfiguration.Label,
                             Content == LabeledContentStyleConfiguration.Content {
    public init(_ configuration: LabeledContentStyleConfiguration) {
        self.init(content: { configuration.content }, label: { configuration.label })
    }
}

public struct AutomaticLabeledContentStyle: LabeledContentStyle {
    public nonisolated init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            configuration.content
        }
    }
}

extension LabeledContentStyle where Self == AutomaticLabeledContentStyle {
    public static var automatic: Self { Self() }
}

private enum LabeledContentStyleKey: EnvironmentKey {
    static let defaultValue: (@MainActor (LabeledContentStyleConfiguration) -> AnyView)? = nil
}

private extension EnvironmentValues {
    var labeledContentStyle: (@MainActor (LabeledContentStyleConfiguration) -> AnyView)? {
        get { self[LabeledContentStyleKey.self] }
        set { self[LabeledContentStyleKey.self] = newValue }
    }
}

private struct StyledLabeledContent<Label: View, Content: View>: View {
    let label: Label
    let content: Content
    @Environment(\.labeledContentStyle) private var style

    var body: some View {
        if let style {
            let configuration = LabeledContentStyleConfiguration(label: .init(contentView: AnyView(label)),
                                                                 content: .init(contentView: AnyView(content)))
            style(configuration).environment(\.labeledContentStyle, nil)
        } else {
            HStack(spacing: 8) {
                label
                content
            }
        }
    }
}

extension View {
    nonisolated public func labeledContentStyle<S: LabeledContentStyle>(_ style: S) -> some View {
        environment(\.labeledContentStyle, { AnyView(style.makeBody(configuration: $0)) })
    }
}

public protocol TextSelectability {
    static var allowsSelection: Bool { get }
}

public struct EnabledTextSelectability: TextSelectability {
    public init() {}
    public static var allowsSelection: Bool { true }
}

extension View {
    public func textSelection<S: TextSelectability>(_ selectability: S) -> some View {
        _ = S.allowsSelection
        return self
    }
}
