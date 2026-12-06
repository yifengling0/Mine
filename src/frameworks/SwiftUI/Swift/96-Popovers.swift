// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

private final class MountedPopover: NSObject, NSPopoverDelegate, MountedLocation {
    private let popup = NSPopover()!
    private var controller: NSHostingController<AnyView>?
    private var onDismiss: (() -> Void)?
    private var revision = 0, applied = -1
    private var arrow: NSRectEdge?
    var updateCount: Int { revision += 1; return revision }

    @MainActor func place(host: NSView, source: CGRect, edge: NSRectEdge, binding: Binding<Bool>,
                          revision: Int, detachable: Bool, content: () -> AnyView) {
        guard binding.wrappedValue else {
            if _cocoaBoolValue(popup.isShown) { popup.close() }
            return
        }
        guard host.window != nil else { return }
        if controller == nil || applied != revision {
            let root = AnyView(content().environment(\.isPresented,true)
                .environment(\.dismiss,DismissAction { binding.wrappedValue = false }))
            if let controller { controller.rootView = root }
            else { controller = NSHostingController(rootView: root) }
            popup.contentViewController = controller
            let size = controller!.view.fittingSize
            let resolved = CGSize(width: max(size.width,1), height: max(size.height,1))
            if popup.contentSize != resolved { popup.contentSize = resolved }
            applied = revision
        }
        onDismiss = { if binding.wrappedValue { binding.wrappedValue = false } }
        if !_cocoaBoolValue(popup.isShown) {
            popup.behavior = NSPopoverBehaviorTransient
            popup.delegate = self
            popup.show(relativeTo: source, of: host, preferredEdge: edge)
        } else if arrow != edge {
            popup.show(relativeTo: source, of: host, preferredEdge: edge)
        } else if popup.positioningRect != source { popup.positioningRect = source }
        arrow = edge
    }
    func popoverDidClose(_ notification: NSNotification!) {
        onDismiss?()
        controller = nil
        applied = -1
    }
    func detach() {
        onDismiss = nil
        popup.delegate = nil
        if _cocoaBoolValue(popup.isShown) { popup.close() }
        controller = nil
    }
}
private struct PopoverView<Base: View, Content: View>: PrimitiveView {
    let base: Base
    let binding: Binding<Bool>
    let anchor: PopoverAttachmentAnchor
    let arrows: Edge.Set?
    let detachable: Bool
    let build: () -> Content
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let result = Base._makeView(view: view[\.base], inputs: .init(context: inputs.context,
                                                                    path: inputs.path + "/popover-body"))
        let key = inputs.path + "#popover"
        let context = inputs.context
        context.active.insert(inputs.path)
        let mount: MountedPopover
        if let existing = context.locations[key] as? MountedPopover { mount = existing }
        else { mount = MountedPopover(); context.locations[key] = mount }
        let value = view.value.value, direction = context.environment.layoutDirection
        let revision = mount.updateCount
        let previous = result.node.placeInHost
        result.node.placeInHost = { host, frame in
            previous?(host,frame)
            let source: CGRect
            switch value.anchor {
            case .point(let point):
                source = CGRect(x: frame.minX + point.x*frame.width, y: frame.minY + point.y*frame.height,
                                width: 0, height: 0)
            case .rect(let rect): source = rect.resolve(in: frame)
            }
            // AppKit's preferred edge is the side of the anchor on which the panel appears.
            let arrows = value.arrows ?? .all
            let edge: NSRectEdge = arrows.contains(.top) ? .rectEdgeMinY :
                arrows.contains(.bottom) ? .rectEdgeMaxY :
                arrows.contains(.leading) ? (direction == .leftToRight ? .rectEdgeMaxX : .rectEdgeMinX) :
                                            (direction == .leftToRight ? .rectEdgeMinX : .rectEdgeMaxX)
            MainActor.assumeIsolated {
                mount.place(host: host, source: source, edge: edge, binding: value.binding,
                            revision: revision, detachable: value.detachable) { AnyView(value.build()) }
            }
        }
        return result
    }
}
extension View {
    nonisolated public func popoverCore<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor,
        arrowEdges: Edge.Set?, isDetachable: Bool, @ViewBuilder content: @escaping () -> Content) -> some View {
        PopoverView(base: self, binding: isPresented, anchor: attachmentAnchor, arrows: arrowEdges,
                    detachable: isDetachable, build: content)
    }
    nonisolated public func popover<Content: View>(isPresented: Binding<Bool>,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        popoverCore(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdges: Edge.Set(arrowEdge),
                    isDetachable: false, content: content)
    }
}

@MainActor
private final class MountedSheet: MountedLocation {
    private var sheet: NSWindow?
    private weak var parent: NSWindow?
    private var controller: NSHostingController<AnyView>?
    private var appliedRevision = -1
    private var onDismiss: (() -> Void)?
    private var presentationChanged: ((Bool) -> Void)?
    private var closing = false
    var revision = 0

    func place(in window: NSWindow?, binding: Binding<Bool>, revision: Int,
               onDismiss: (() -> Void)?, content: () -> AnyView) {
        guard !closing else { return }
        guard binding.wrappedValue, let window else {
            close()
            return
        }
        if let sheet, let parent, parent !== window { parent.endSheet(sheet) }
        guard binding.wrappedValue else { return }
        self.onDismiss = onDismiss
        presentationChanged = { if binding.wrappedValue != $0 { binding.wrappedValue = $0 } }
        if sheet != nil && appliedRevision == revision { return }
        appliedRevision = revision

        let root = AnyView(content().environment(\.isPresented, true)
            .environment(\.dismiss, DismissAction { [weak self] in self?.close() }))
        let controller: NSHostingController<AnyView>
        if let existing = self.controller {
            controller = existing
            controller.rootView = root
        } else {
            controller = NSHostingController(rootView: root)
            self.controller = controller
        }
        let fitted = controller.view.fittingSize
        let size = CGSize(width: fitted.width.isFinite ? max(1, fitted.width) : 1,
                          height: fitted.height.isFinite ? max(1, fitted.height) : 1)
        if let sheet {
            if sheet.contentView.frame.size != size { sheet.setContentSize(size) }
            return
        }
        guard let sheet = NSWindow(contentRect: CGRect(origin: .zero, size: size),
            styleMask: Int(NSWindowStyleMaskTitled | NSWindowStyleMaskDocModalWindow),
            backing: NSBackingStoreBuffered, defer: _cocoaBool(false)) else { return }
        sheet.isReleasedWhenClosed = _cocoaBool(false)
        sheet.contentViewController = controller
        self.sheet = sheet
        parent = window
        window.beginSheet(sheet) { [weak self, weak sheet] _ in
            MainActor.assumeIsolated {
                guard let self, let sheet, self.sheet === sheet else { return }
                self.closing = true
                self.sheet = nil
                self.parent = nil
                self.controller = nil
                self.appliedRevision = -1
                let change = self.presentationChanged
                let dismissed = self.onDismiss
                self.presentationChanged = nil
                self.onDismiss = nil
                change?(false)
                dismissed?()
                self.closing = false
            }
        }
    }

    private func close() {
        guard let sheet else { return }
        parent?.endSheet(sheet)
    }

    nonisolated func detach() {
        MainActor.assumeIsolated { close() }
    }
}

private struct SheetView<Base: View, Content: View>: PrimitiveView {
    let base: Base
    let binding: Binding<Bool>
    let onDismiss: (() -> Void)?
    let build: () -> Content

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let context = inputs.context
        let path = inputs.path
        let result = Base._makeView(view: view[\.base], inputs: .init(context: context, path: path + "/sheet-base"))
        context.active.insert(path)
        let key = path + "#sheet"
        let value = view.value.value
        let previous = result.node.placeInHost
        return MainActor.assumeIsolated {
            let mount: MountedSheet
            if let existing = context.locations[key] as? MountedSheet { mount = existing }
            else { mount = MountedSheet(); context.locations[key] = mount }
            mount.revision += 1
            let revision = mount.revision
            result.node.placeInHost = { host, frame in
                previous?(host, frame)
                MainActor.assumeIsolated {
                    mount.place(in: host.window, binding: value.binding, revision: revision, onDismiss: value.onDismiss) {
                        AnyView(value.build())
                    }
                }
            }
            return result
        }
    }
}

extension View {
    nonisolated public func sheet<Content: View>(isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        SheetView(base: self, binding: isPresented, onDismiss: onDismiss, build: content)
    }
}
