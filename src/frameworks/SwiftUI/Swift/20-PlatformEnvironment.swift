// SPDX-License-Identifier: MIT
package import MineSwiftUIHosting
public import Foundation
public import AppKit

// Use the same real Foundation locale query as Mine's NSApplication.
// Further platform providers are installed when their View/rendering source
// closure is available; custom keys continue to use their declared defaults.
package func configureMinePlatformEnvironment(_ environment: inout EnvironmentValues) {
    environment.layoutDirection = mine_swiftui_platform_layout_direction() != 0
        ? .rightToLeft : .leftToRight
}

public enum ControlActiveState: Hashable, CaseIterable, Sendable {
    case key, active, inactive
}

public enum ColorSchemeContrast: Hashable, CaseIterable, Sendable {
    case standard, increased
}

private enum LocaleKey: EnvironmentKey {
    static var defaultValue: Locale { .current }
}

private enum ControlActiveStateKey: EnvironmentKey {
    static let defaultValue = ControlActiveState.key
}

private enum UndoManagerKey: EnvironmentKey {
    static let defaultValue: NSUndoManager? = nil
}

private enum ContrastKey: EnvironmentKey {
    static var defaultValue: ColorSchemeContrast {
        _cocoaBoolValue(NSWorkspace.shared().accessibilityDisplayShouldIncreaseContrast) ? .increased : .standard
    }
}

extension EnvironmentValues {
    public var locale: Locale {
        get { self[LocaleKey.self] }
        set { self[LocaleKey.self] = newValue }
    }

    public var controlActiveState: ControlActiveState {
        get { self[ControlActiveStateKey.self] }
        set { self[ControlActiveStateKey.self] = newValue }
    }

    public var colorSchemeContrast: ColorSchemeContrast { self[ContrastKey.self] }

    public var undoManager: NSUndoManager? { self[UndoManagerKey.self] }

    mutating func updateWindowEnvironment(activeState: ControlActiveState, undoManager: NSUndoManager?) {
        controlActiveState = activeState
        self[UndoManagerKey.self] = undoManager
    }
}
