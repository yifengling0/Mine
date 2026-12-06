// SPDX-License-Identifier: MIT
import Foundation
public import ObjectiveC
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral value: Character) { character = value }
    public static let `return` = Self("\r"), escape = Self("\u{1b}"), tab = Self("\t"), space = Self(" ")
    public static let delete = Self("\u{8}"), deleteForward = Self("\u{f728}"), clear = Self("\u{f739}")
    public static let upArrow = Self("\u{f700}"), downArrow = Self("\u{f701}"), leftArrow = Self("\u{f702}"), rightArrow = Self("\u{f703}")
    public static let home = Self("\u{f729}"), end = Self("\u{f72b}"), pageUp = Self("\u{f72c}"), pageDown = Self("\u{f72d}")
}

public struct KeyboardShortcut: Hashable, Sendable {
    public var key: KeyEquivalent
    public var modifiers: EventModifiers
    public struct Localization: Hashable, Sendable {
        private let mode: UInt8
        public static let automatic = Self(mode: 0), withoutMirroring = Self(mode: 1), custom = Self(mode: 2)
    }
    public var localization: Localization
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
        self.init(key, modifiers: modifiers, localization: .automatic)
    }
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command, localization: Localization) {
        self.key = key; self.modifiers = modifiers; self.localization = localization
    }
    public static let defaultAction = Self(.return, modifiers: [])
    public static let cancelAction = Self(.escape, modifiers: [])

    fileprivate func matches(_ key: KeyEquivalent, flags: UInt, direction: LayoutDirection) -> Bool {
        let mask: EventModifiers = [.shift, .command, .option, .control]
        guard (Int(flags) & mask.rawValue) == (modifiers.rawValue & mask.rawValue) else { return false }
        let target: KeyEquivalent
        if localization == .automatic && direction == .rightToLeft && self.key == .leftArrow { target = .rightArrow }
        else if localization == .automatic && direction == .rightToLeft && self.key == .rightArrow { target = .leftArrow }
        else { target = self.key }
        return String(target.character).lowercased() == String(key.character).lowercased()
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(key); hasher.combine(modifiers.rawValue); hasher.combine(localization)
    }
}

private enum ShortcutEnvironmentKey: EnvironmentKey { static let defaultValue: KeyboardShortcut? = nil }
extension EnvironmentValues {
    public internal(set) var keyboardShortcut: KeyboardShortcut? {
        get { self[ShortcutEnvironmentKey.self] }
        set { self[ShortcutEnvironmentKey.self] = newValue }
    }
}
extension View {
    nonisolated public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        environment(\.keyboardShortcut, KeyboardShortcut(key, modifiers: modifiers))
    }
    nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View {
        environment(\.keyboardShortcut, shortcut)
    }
    nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        environment(\.keyboardShortcut, shortcut)
    }
    nonisolated public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command,
                                             localization: KeyboardShortcut.Localization) -> some View {
        environment(\.keyboardShortcut, KeyboardShortcut(key, modifiers: modifiers, localization: localization))
    }
}

extension LayoutNode {
    func activateShortcut(_ key: KeyEquivalent, flags: UInt) -> Bool {
        guard enabled else { return false }
        if case .hidden = kind { return false }
        if let shortcut = keyboardShortcut, shortcut.key.matches(key, flags: flags, direction: shortcut.direction),
           case let .button(button) = kind {
            button.action()
            return true
        }
        return children.contains { $0.activateShortcut(key, flags: flags) }
    }

    func action(forCommand selector: String) -> (() -> Void)? {
        guard enabled else { return nil }
        if case .hidden = kind { return nil }
        for child in children {
            if let action = child.action(forCommand: selector) { return action }
        }
        return commands[selector]
    }
}

private struct CommandModifier: ViewModifier {
    let selector: String
    let action: (() -> Void)?

    func body(content: Content) -> Never { preconditionFailure("Commands are graph modifiers") }

    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
        body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let output = body(_Graph(), inputs)
        if inputs.context.environment.isEnabled {
            let command = modifier.value.value
            if let action = command.action { output.node.commands[command.selector] = action }
        }
        return output
    }

    nonisolated static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
        body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let output = body(_Graph(), inputs)
        if inputs.base.context.environment.isEnabled {
            let command = modifier.value.value
            if let action = command.action { for node in output.nodes { node.commands[command.selector] = action } }
        }
        return output
    }

    nonisolated static func _viewListCount(inputs: _ViewListCountInputs,
        body: (_ViewListCountInputs) -> Int?) -> Int? { body(inputs) }
}

extension View {
    nonisolated public func onCommand(_ selector: Selector, perform action: (() -> Void)?) -> some View {
        let name = NSStringFromSelector(selector) ?? ""
        let valid = name.filter { $0 == ":" }.count <= 1
        return modifier(CommandModifier(selector: name, action: valid ? action : nil))
    }

    nonisolated public func onExitCommand(perform action: (() -> Void)?) -> some View {
        modifier(CommandModifier(selector: "cancelOperation:", action: action))
    }

    nonisolated public func onDeleteCommand(perform action: (() -> Void)?) -> some View {
        modifier(CommandModifier(selector: "delete:", action: action))
    }
}
