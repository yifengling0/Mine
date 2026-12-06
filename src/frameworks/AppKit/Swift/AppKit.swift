// SPDX-License-Identifier: MIT
import Foundation
import CoreGraphics

public func NSApplicationMain(
    _ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
) -> Int32 {
    mineApplicationMain(argc, UnsafeMutableRawPointer(argv).assumingMemoryBound(to: UnsafePointer<CChar>?.self))
}

@available(macOS 14.0, *)
extension NSMenuItem {
    @available(*, deprecated, renamed: "sectionHeader(title:)")
    public static func sectionHeader(withTitle title: String) -> NSMenuItem {
        sectionHeader(title: title)
    }

    public static func sectionHeader(title: String) -> NSMenuItem {
        mineSectionHeader(title: title)
    }
}

extension NSStoryboard {
    public typealias Name = String
    public typealias SceneIdentifier = String

    @available(macOS 10.15, *)
    public func instantiateInitialController<Controller: NSViewController>(
        creator: ((NSCoder) -> Controller?)? = nil
    ) -> Controller? {
        mineInstantiateInitialController(creator: creator) as? Controller
    }

    @available(macOS 10.15, *)
    public func instantiateInitialController<Controller: NSWindowController>(
        creator: ((NSCoder) -> Controller?)? = nil
    ) -> Controller? {
        mineInstantiateInitialController(creator: creator) as? Controller
    }

    @available(macOS 10.15, *)
    public func instantiateController<Controller: NSViewController>(
        identifier: SceneIdentifier, creator: ((NSCoder) -> Controller?)? = nil
    ) -> Controller {
        mineInstantiateController(identifier: identifier, creator: creator) as! Controller
    }

    @available(macOS 10.15, *)
    public func instantiateController<Controller: NSWindowController>(
        identifier: SceneIdentifier, creator: ((NSCoder) -> Controller?)? = nil
    ) -> Controller {
        mineInstantiateController(identifier: identifier, creator: creator) as! Controller
    }
}

@available(macOS 12, *)
extension AttributeScopes {
    public var appKit: AppKitAttributes.Type { AppKitAttributes.self }

    public struct AppKitAttributes: AttributeScope {
        public let font: FontAttribute
        public let paragraphStyle: ParagraphStyleAttribute
        public let foregroundColor: ForegroundColorAttribute
        public let backgroundColor: BackgroundColorAttribute
        public let foundation: FoundationAttributes

        @frozen public enum FontAttribute: CodableAttributedStringKey {
            public typealias Value = NSFont
            public static let name = "NSFont"

            public static func encode(_ value: NSFont, to encoder: any Encoder) throws {
                try encodeAppKitAttribute(value, to: encoder)
            }

            public static func decode(from decoder: any Decoder) throws -> NSFont {
                try decodeAppKitAttribute(NSFont.self, from: decoder)
            }
        }

        @frozen public enum ParagraphStyleAttribute: CodableAttributedStringKey {
            public typealias Value = NSParagraphStyle
            public static let name = "NSParagraphStyle"

            public static func encode(_ value: NSParagraphStyle, to encoder: any Encoder) throws {
                try encodeAppKitAttribute(value, to: encoder)
            }

            public static func decode(from decoder: any Decoder) throws -> NSParagraphStyle {
                try decodeAppKitAttribute(NSParagraphStyle.self, from: decoder)
            }
        }

        @frozen public enum ForegroundColorAttribute: CodableAttributedStringKey {
            public typealias Value = NSColor
            public static let name = "NSColor"

            public static func encode(_ value: NSColor, to encoder: any Encoder) throws {
                try encodeAppKitAttribute(value, to: encoder)
            }

            public static func decode(from decoder: any Decoder) throws -> NSColor {
                try decodeAppKitAttribute(NSColor.self, from: decoder)
            }
        }

        @frozen public enum BackgroundColorAttribute: CodableAttributedStringKey {
            public typealias Value = NSColor
            public static let name = "NSBackgroundColor"

            public static func encode(_ value: NSColor, to encoder: any Encoder) throws {
                try encodeAppKitAttribute(value, to: encoder)
            }

            public static func decode(from decoder: any Decoder) throws -> NSColor {
                try decodeAppKitAttribute(NSColor.self, from: decoder)
            }
        }
    }
}

private func encodeAppKitAttribute(_ value: NSObject, to encoder: any Encoder) throws {
    let archive = try NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)
    var container = encoder.singleValueContainer()
    try container.encode(Data(referencing: archive))
}

private func decodeAppKitAttribute<Value: NSObject>(_ type: Value.Type, from decoder: any Decoder) throws -> Value {
    let container = try decoder.singleValueContainer()
    let archive = try container.decode(Data.self)
    guard let value = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [type], from: archive) as? Value else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid \(type) archive")
    }
    return value
}

@available(macOS 12, *)
extension AttributeDynamicLookup {
    @_disfavoredOverload public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.AppKitAttributes, T>) -> T {
        self[T.self]
    }
}

extension NSViewController {
    @propertyWrapper public struct ViewLoading<Value> {
        private var value: Value?

        @available(*, unavailable, message: "ViewLoading requires an NSViewController")
        public var wrappedValue: Value {
            get { fatalError("ViewLoading requires a view controller") }
            set { fatalError("ViewLoading requires a view controller") }
        }

        public init() {}
        public init(wrappedValue: Value) { value = wrappedValue }

        public static subscript<EnclosingSelf: NSViewController>(
            _enclosingInstance controller: EnclosingSelf,
            wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
            storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Self>
        ) -> Value {
            get {
                _ = controller.view
                if let value = controller[keyPath: storageKeyPath].value { return value }
                if let empty = (Optional<Any>.none as Any) as? Value { return empty }
                preconditionFailure("ViewLoading property was not initialized during view loading")
            }
            set {
                _ = controller.view
                controller[keyPath: storageKeyPath].value = newValue
            }
        }
    }
}

extension NSWindowController {
    @propertyWrapper public struct WindowLoading<Value> {
        private var value: Value?

        @available(*, unavailable, message: "WindowLoading requires an NSWindowController")
        public var wrappedValue: Value {
            get { fatalError("WindowLoading requires a window controller") }
            set { fatalError("WindowLoading requires a window controller") }
        }

        public init() {}
        public init(wrappedValue: Value) { value = wrappedValue }

        public static subscript<EnclosingSelf: NSWindowController>(
            _enclosingInstance controller: EnclosingSelf,
            wrapped wrappedKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Value>,
            storage storageKeyPath: ReferenceWritableKeyPath<EnclosingSelf, Self>
        ) -> Value {
            get {
                _ = controller.window
                if let value = controller[keyPath: storageKeyPath].value { return value }
                if let empty = (Optional<Any>.none as Any) as? Value { return empty }
                preconditionFailure("WindowLoading property was not initialized during window loading")
            }
            set {
                _ = controller.window
                controller[keyPath: storageKeyPath].value = newValue
            }
        }
    }
}

extension IndexPath {
    public init(item: Int, section: Int) {
        self.init(indexes: [section, item])
    }

    public var item: Int { self[1] }
    public var section: Int { self[0] }
}

public protocol _AppKitKitNumericRawRepresentable: RawRepresentable where RawValue: Numeric {}

extension _AppKitKitNumericRawRepresentable {
    public static func + (lhs: Self, rhs: RawValue) -> Self {
        Self(rawValue: lhs.rawValue + rhs)!
    }

    public static func - (lhs: Self, rhs: RawValue) -> Self {
        Self(rawValue: lhs.rawValue - rhs)!
    }
}

extension NSLayoutPriority: _AppKitKitNumericRawRepresentable {}
extension NSStackViewVisibilityPriority: _AppKitKitNumericRawRepresentable {}

extension NSCompositingOperation {
    @usableFromInline static var currentDrawingOperation: Self {
        if let value = NSGraphicsContext.current()?.compositingOperation,
           let rawValue = UInt(exactly: value),
           let operation = Self(rawValue: rawValue) {
            return operation
        }
        return .compositeSourceOver
    }
}

extension CGRect {
    public func fill(
        using operation: NSCompositingOperation = .currentDrawingOperation
    ) {
        NSRectFillUsingOperation(self, operation)
    }

    public func frame(
        withWidth width: CoreGraphics.CGFloat = 1,
        using operation: NSCompositingOperation = .currentDrawingOperation
    ) {
        NSFrameRectWithWidthUsingOperation(self, Double(width), operation)
    }

    public func clip() {
        NSRectClip(self)
    }
}

extension Sequence where Element == CGRect {
    public func fill(
        using operation: NSCompositingOperation = .currentDrawingOperation
    ) {
        for rect in self { rect.fill(using: operation) }
    }

    public func clip() {
        guard let path = NSBezierPath() else { return }
        path.windingRule = Int(NSNonZeroWindingRule)
        for rect in self { path.append(NSBezierPath(rect: rect)) }
        path.addClip()
    }
}

extension Sequence where Element == (CGRect, NSColor) {
    public func fill(
        using operation: NSCompositingOperation = .currentDrawingOperation
    ) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        for (rect, color) in self {
            color.set()
            rect.fill(using: operation)
        }
    }
}

extension Sequence where Element == (CGRect, gray: CoreGraphics.CGFloat) {
    public func fill(
        using operation: NSCompositingOperation = .currentDrawingOperation
    ) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        for (rect, gray) in self {
            NSColor(white: Double(gray), alpha: 1)?.set()
            rect.fill(using: operation)
        }
    }
}

extension NSSound {
    public class func beep() {
        NSBeep()
    }
}

extension NSImage {
    public convenience init(imageLiteralResourceName name: String) {
        self.init(mineImageLiteralResourceName: name)
    }
}

extension NSEvent {
    public struct SpecialKey: RawRepresentable, Hashable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public var unicodeScalar: Unicode.Scalar { Unicode.Scalar(rawValue)! }

        public static let upArrow = Self(rawValue: 0xf700)
        public static let downArrow = Self(rawValue: 0xf701)
        public static let leftArrow = Self(rawValue: 0xf702)
        public static let rightArrow = Self(rawValue: 0xf703)
        public static let f1 = Self(rawValue: 0xf704)
        public static let f2 = Self(rawValue: 0xf705)
        public static let f3 = Self(rawValue: 0xf706)
        public static let f4 = Self(rawValue: 0xf707)
        public static let f5 = Self(rawValue: 0xf708)
        public static let f6 = Self(rawValue: 0xf709)
        public static let f7 = Self(rawValue: 0xf70a)
        public static let f8 = Self(rawValue: 0xf70b)
        public static let f9 = Self(rawValue: 0xf70c)
        public static let f10 = Self(rawValue: 0xf70d)
        public static let f11 = Self(rawValue: 0xf70e)
        public static let f12 = Self(rawValue: 0xf70f)
        public static let f13 = Self(rawValue: 0xf710)
        public static let f14 = Self(rawValue: 0xf711)
        public static let f15 = Self(rawValue: 0xf712)
        public static let f16 = Self(rawValue: 0xf713)
        public static let f17 = Self(rawValue: 0xf714)
        public static let f18 = Self(rawValue: 0xf715)
        public static let f19 = Self(rawValue: 0xf716)
        public static let f20 = Self(rawValue: 0xf717)
        public static let f21 = Self(rawValue: 0xf718)
        public static let f22 = Self(rawValue: 0xf719)
        public static let f23 = Self(rawValue: 0xf71a)
        public static let f24 = Self(rawValue: 0xf71b)
        public static let f25 = Self(rawValue: 0xf71c)
        public static let f26 = Self(rawValue: 0xf71d)
        public static let f27 = Self(rawValue: 0xf71e)
        public static let f28 = Self(rawValue: 0xf71f)
        public static let f29 = Self(rawValue: 0xf720)
        public static let f30 = Self(rawValue: 0xf721)
        public static let f31 = Self(rawValue: 0xf722)
        public static let f32 = Self(rawValue: 0xf723)
        public static let f33 = Self(rawValue: 0xf724)
        public static let f34 = Self(rawValue: 0xf725)
        public static let f35 = Self(rawValue: 0xf726)
        public static let insert = Self(rawValue: 0xf727)
        public static let deleteForward = Self(rawValue: 0xf728)
        public static let home = Self(rawValue: 0xf729)
        public static let begin = Self(rawValue: 0xf72a)
        public static let end = Self(rawValue: 0xf72b)
        public static let pageUp = Self(rawValue: 0xf72c)
        public static let pageDown = Self(rawValue: 0xf72d)
        public static let printScreen = Self(rawValue: 0xf72e)
        public static let scrollLock = Self(rawValue: 0xf72f)
        public static let pause = Self(rawValue: 0xf730)
        public static let sysReq = Self(rawValue: 0xf731)
        public static let `break` = Self(rawValue: 0xf732)
        public static let reset = Self(rawValue: 0xf733)
        public static let stop = Self(rawValue: 0xf734)
        public static let menu = Self(rawValue: 0xf735)
        public static let user = Self(rawValue: 0xf736)
        public static let system = Self(rawValue: 0xf737)
        public static let print = Self(rawValue: 0xf738)
        public static let clearLine = Self(rawValue: 0xf739)
        public static let clearDisplay = Self(rawValue: 0xf73a)
        public static let insertLine = Self(rawValue: 0xf73b)
        public static let deleteLine = Self(rawValue: 0xf73c)
        public static let insertCharacter = Self(rawValue: 0xf73d)
        public static let deleteCharacter = Self(rawValue: 0xf73e)
        public static let prev = Self(rawValue: 0xf73f)
        public static let next = Self(rawValue: 0xf740)
        public static let select = Self(rawValue: 0xf741)
        public static let execute = Self(rawValue: 0xf742)
        public static let undo = Self(rawValue: 0xf743)
        public static let redo = Self(rawValue: 0xf744)
        public static let find = Self(rawValue: 0xf745)
        public static let help = Self(rawValue: 0xf746)
        public static let modeSwitch = Self(rawValue: 0xf747)
        public static let enter = Self(rawValue: 0x0003)
        public static let backspace = Self(rawValue: 0x0008)
        public static let tab = Self(rawValue: 0x0009)
        public static let newline = Self(rawValue: 0x000a)
        public static let formFeed = Self(rawValue: 0x000c)
        public static let carriageReturn = Self(rawValue: 0x000d)
        public static let backTab = Self(rawValue: 0x0019)
        public static let delete = Self(rawValue: 0x007f)
        public static let lineSeparator = Self(rawValue: 0x2028)
        public static let paragraphSeparator = Self(rawValue: 0x2029)
    }

    public var specialKey: SpecialKey? {
        guard type == NSEventTypeKeyDown || type == NSEventTypeKeyUp,
              let character = charactersIgnoringModifiers?.unicodeScalars.first else { return nil }
        switch character.value {
        case 0x03, 0x08...0x0a, 0x0c, 0x0d, 0x19, 0x7f, 0x2028, 0x2029, 0xf700...0xf8ff:
            return SpecialKey(rawValue: Int(character.value))
        default:
            return nil
        }
    }
}
