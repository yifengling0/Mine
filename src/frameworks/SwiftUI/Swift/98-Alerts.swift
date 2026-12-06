// SPDX-License-Identifier: MIT
public import AppKit
public import Foundation

private struct AlertButton {
    var title: String
    var enabled: Bool
    var role: ButtonRole?
    var action: () -> Void
}
private extension LayoutNode {
    func alertButtons(enabled inherited: Bool = true) -> [AlertButton] {
        switch kind {
        case .button(let button):
            return [AlertButton(title: controlTitle, enabled: inherited && enabled, role: button.role,
                                action: button.action)]
        case .hidden: return []
        default: return children.flatMap { $0.alertButtons(enabled: inherited && enabled) }
        }
    }
}
private final class MountedAlert: MountedLocation {
    var alert: NSAlert?
    weak var parent: NSWindow?
    func display(host: NSView, binding: Binding<Bool>, title: String?, message: String, buttons: [AlertButton]) {
        guard binding.wrappedValue, let title else { dismiss(); return }
        guard alert == nil, let window = host.window, let dialog = NSAlert() else { return }
        dialog.messageText = title; dialog.informativeText = message
        for button in buttons {
            let item = dialog.addButton(withTitle: button.title)
            item?.isEnabled = _cocoaBool(button.enabled)
            if button.role == .cancel { item?.keyEquivalent = "\u{1b}" }
        }
        if buttons.isEmpty { _ = dialog.addButton(withTitle: "OK") }
        self.alert = dialog
        self.parent = window
        dialog.beginSheetModal(for: window) { [weak self, weak dialog] response in
            guard let self, let dialog, self.alert === dialog else { return }
            self.alert = nil
            self.parent = nil
            if binding.wrappedValue { binding.wrappedValue = false }
            let index = Int(response) - Int(NSAlertFirstButtonReturn)
            if buttons.indices.contains(index), buttons[index].enabled { buttons[index].action() }
        }
    }
    private func dismiss() {
        guard let alert else { return }
        self.alert = nil
        if alert.window.sheetParent === parent { parent?.endSheet(alert.window) }
        parent = nil
    }
    func detach() { dismiss() }
}
private struct AlertView<Base: View, Actions: View, Message: View>: PrimitiveView {
    let base: Base
    let title: Text?
    let active: Binding<Bool>
    let actions: Actions
    let message: Message
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let context = inputs.context, path = inputs.path
        let result = Base._makeView(view: view[\.base], inputs: .init(context: context,path:path + "/alert-base"))
        context.active.insert(path)
        let key = path + "#alert"
        let mounted: MountedAlert
        if let previous = context.locations[key] as? MountedAlert { mounted = previous }
        else { mounted = MountedAlert(); context.locations[key] = mounted }
        let binding = view.value.value.active
        var title: String?
        var message = "", buttons = [AlertButton]()
        if binding.wrappedValue, let alertTitle = view.value.value.title {
            let titlePath = path + "/alert-title"
            let titleNode = Text._makeView(view: context.source(alertTitle, path: titlePath),
                                          inputs: .init(context: context, path: titlePath)).node
            title = titleNode.controlTitle
            let messages = Message._makeViewList(view: view[\.message], inputs: .init(base:
                .init(context:context,path:path + "/alert-message"))).nodes
            message = messages.map(\.controlTitle).filter { !$0.isEmpty }.joined(separator:"\n")
            let actions = Actions._makeViewList(view: view[\.actions], inputs: .init(base:
                .init(context:context,path:path + "/alert-actions"))).nodes
            buttons = actions.flatMap { $0.alertButtons() }
        }
        let previous = result.node.placeInHost
        result.node.placeInHost = { host, frame in
            previous?(host,frame)
            mounted.display(host:host,binding:binding,title:title,message:message,buttons:buttons)
        }
        return result
    }
}
extension View {
    nonisolated public func alert<A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
        AlertView(base:self,title:Text(title),active:isPresented,actions:actions(),message:message())
    }
    nonisolated public func alert<A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
        @ViewBuilder actions: () -> A) -> some View {
        AlertView(base:self,title:Text(title),active:isPresented,actions:actions(),message:EmptyView())
    }

    @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View, M: View>(
        _ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A,
        @ViewBuilder message: () -> M
    ) -> some View {
        AlertView(base: self, title: Text(verbatim: String(title)), active: isPresented,
                  actions: actions(), message: message())
    }

    nonisolated public func alert<A: View, M: View, T>(
        _ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?,
        @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M
    ) -> some View {
        AlertView(base: self, title: data.map { _ in Text(title) }, active: isPresented,
                  actions: data.map(actions), message: data.map(message))
    }

    @_disfavoredOverload nonisolated public func alert<S: StringProtocol, A: View, M: View, T>(
        _ title: S, isPresented: Binding<Bool>, presenting data: T?,
        @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M
    ) -> some View {
        AlertView(base: self, title: data.map { _ in Text(verbatim: String(title)) }, active: isPresented,
                  actions: data.map(actions), message: data.map(message))
    }

    nonisolated public func alert<E: LocalizedError, A: View, M: View>(
        isPresented: Binding<Bool>, error: E?, @ViewBuilder actions: (E) -> A,
        @ViewBuilder message: (E) -> M
    ) -> some View {
        AlertView(base: self, title: error.map { Text(verbatim: $0.errorDescription ?? $0.localizedDescription) },
                  active: isPresented, actions: error.map(actions), message: error.map(message))
    }
}
