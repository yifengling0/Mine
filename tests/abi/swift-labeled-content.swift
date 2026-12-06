// SPDX-License-Identifier: MIT
import SwiftUI
import AppKit
import CoreGraphics
import Foundation
import Accessibility
#if MINE_HAS_SWIFT_UTI
import UniformTypeIdentifiers

private struct DialogDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        bytes = configuration.file.regularFileContents as Data? ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> NSFileWrapper {
        precondition(configuration.contentType == .plainText && configuration.existingFile == nil)
        return NSFileWrapper(regularFileWithContents: bytes as NSData)!
    }
}

private func cocoaBool(_ value: Bool) -> Bool { value }
private func cocoaBool(_ value: Bool) -> Int8 { value ? 1 : 0 }
#endif

@MainActor
private struct StackedStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 3) {
            configuration.content
            configuration.label
        }
    }
}

@MainActor
private struct PaddedStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent(configuration).padding(5)
    }
}

@MainActor
private struct TestDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(action: { configuration.$isExpanded.wrappedValue.toggle() }) {
                configuration.label
            }
            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

@MainActor
private struct RepresentedController: NSViewControllerRepresentable {
    func makeNSViewController(context: Context) -> NSViewController {
        makeController()
    }

    func updateNSViewController(_ controller: NSViewController, context: Context) {}

    func makeController() -> NSViewController {
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 80))!
        root.identifier = "root"
        let item = NSView(frame: CGRect(x: 12, y: 9, width: 20, height: 15))!
        item.identifier = "item"
        root.addSubview(item)
        let controller = NSViewController(nibName: nil, bundle: nil)!
        controller.view = root
        return controller
    }
}

private enum StorageStyle: String {
    case basic, detailed
}

private enum StorageCount: Int {
    case one = 1, two = 2
}

@MainActor
private struct StoredWidth: View {
    @AppStorage("width") var width = 12.0

    var body: some View {
        Color.red.frame(width: width, height: 10)
    }
}

@MainActor
private func checkAppStorage() {
    let suite = "org.mine.tests.swiftui.app-storage"
    let defaults = NSUserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    let width = AppStorage(wrappedValue: 16.0, "width", store: defaults)
    let count = AppStorage(wrappedValue: 9, "count", store: defaults)
    let title = AppStorage(wrappedValue: "default", "title", store: defaults)
    let style = AppStorage(wrappedValue: StorageStyle.basic, "style", store: defaults)
    let optionalCount = AppStorage<StorageCount?>("enum-count", store: defaults)
    let optionalTitle = AppStorage<String?>("optional-title", store: defaults)
    let optionalStyle = AppStorage<StorageStyle?>("optional-style", store: defaults)
    let payload = AppStorage<Data?>("payload", store: defaults)
    let date = AppStorage<Date?>("date", store: defaults)
    let location = AppStorage<URL?>("location", store: defaults)

    precondition(width.wrappedValue == 16 && count.wrappedValue == 9)
    precondition(title.wrappedValue == "default" && style.wrappedValue == .basic)
    precondition(optionalCount.wrappedValue == nil && optionalTitle.wrappedValue == nil &&
                 optionalStyle.wrappedValue == nil && payload.wrappedValue == nil &&
                 location.wrappedValue == nil && date.wrappedValue == nil)
    width.projectedValue.wrappedValue = 32
    count.wrappedValue = 42
    title.wrappedValue = "设置"
    style.wrappedValue = .detailed
    optionalCount.wrappedValue = .two
    optionalTitle.wrappedValue = "stored"
    optionalStyle.wrappedValue = .detailed
    payload.wrappedValue = Data([1, 0, 255])
    date.wrappedValue = Date(timeIntervalSinceReferenceDate: 42)
    location.wrappedValue = URL(string: "https://example.com/a?value=1")
    precondition(width.wrappedValue == 32 && count.wrappedValue == 42 && title.wrappedValue == "设置")
    precondition(style.wrappedValue == .detailed && optionalCount.wrappedValue == .two &&
                 optionalTitle.wrappedValue == "stored" && optionalStyle.wrappedValue == .detailed)
    precondition(payload.wrappedValue == Data([1, 0, 255]))
    precondition(date.wrappedValue?.timeIntervalSinceReferenceDate == 42)
    precondition(location.wrappedValue?.absoluteString == "https://example.com/a?value=1")
    location.wrappedValue = URL(fileURLWithPath: "/mine-app-storage")
    precondition(location.wrappedValue?.path == "/mine-app-storage")
    optionalTitle.wrappedValue = nil
    optionalStyle.wrappedValue = nil
    optionalCount.wrappedValue = nil
    payload.wrappedValue = nil
    date.wrappedValue = nil
    location.wrappedValue = nil
    precondition(defaults.object(forKey: "payload") == nil && defaults.object(forKey: "location") == nil &&
                 optionalTitle.wrappedValue == nil && optionalStyle.wrappedValue == nil &&
                 optionalCount.wrappedValue == nil && date.wrappedValue == nil)

    defaults.setObject("unrecognized", forKey: "style")
    precondition(style.wrappedValue == .basic)
    let hosted = NSHostingView(rootView: StoredWidth().defaultAppStorage(defaults))
    precondition(hosted.fittingSize.width == 32)
}

@MainActor
private func checkAccessibilityNotifications() {
    let app = NSApplication.shared()!
    let center = NSNotificationCenter.default()!
    var messages: [String] = []
    var layoutChanged = false
    var screenChanged = false
    let announcementObserver = center.addObserver(forName: NSNotification.Name.NSAccessibilityAnnouncementRequested.rawValue,
                                                   object: app, queue: nil) { note in
        if let message = note?.userInfo?.object(forKey: NSAccessibilityAnnouncementKey) as? String {
            messages.append(message)
        }
    }
    let layoutObserver = center.addObserver(forName: NSNotification.Name.NSAccessibilityLayoutChanged.rawValue,
                                             object: app, queue: nil) { _ in layoutChanged = true }
    let focusObserver = center.addObserver(forName: NSNotification.Name.NSAccessibilityFocusedUIElementChanged.rawValue,
                                            object: app, queue: nil) { _ in screenChanged = true }
    defer {
        center.removeObserver(announcementObserver)
        center.removeObserver(layoutObserver)
        center.removeObserver(focusObserver)
    }
    AccessibilityNotification.Announcement("打开文档").post()
    AccessibilityNotification.Announcement("").post()
    AccessibilityNotification.LayoutChanged().post()
    AccessibilityNotification.ScreenChanged().post()
    AccessibilityNotification.PageScrolled(AttributedString("第 2 页")).post()
    precondition(messages == ["打开文档", "第 2 页"] && layoutChanged && screenChanged)
}

@main
struct LabeledContentProbe {
    @MainActor
    static func main() {
        checkAppStorage()
        checkAccessibilityNotifications()
        checkAttributedText()
        checkTextFormatting()
        checkShapeStyles()
        checkListSelection()
        checkMenuActions()
#if MINE_HAS_SWIFT_UTI
        if CommandLine.arguments.count == 2 {
            do {
                try checkFileDialogs(in: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
                checkPresentations()
            } catch {
                NSLog("File dialog probe failed: %@", String(describing: error))
                preconditionFailure("File dialog probe failed")
            }
        }
#endif
        checkTable()
        checkColorPicker()
        let value = LabeledContent {
            Color.red.frame(width: 61, height: 22)
        } label: {
            Color.blue.frame(width: 17, height: 11)
        }
        let plain = NSHostingView(rootView: value).fittingSize
        precondition(plain.width == 86 && plain.height == 22, "default label row: \(plain)")
        let stack = NSHostingView(rootView: value.labeledContentStyle(StackedStyle())).fittingSize
        precondition(stack.width == 61 && stack.height == 36, "custom label layout: \(stack)")
        let padded = NSHostingView(rootView: value.labeledContentStyle(PaddedStyle())).fittingSize
        precondition(padded.width == 96 && padded.height == 32, "style delegation: \(padded)")
        let toggle = Toggle(isOn: .constant(true)) { EmptyView() }
        let mini = NSHostingView(rootView: toggle.controlSize(.mini)).fittingSize
        let regular = NSHostingView(rootView: toggle).fittingSize
        let large = NSHostingView(rootView: toggle.controlSize(.extraLarge)).fittingSize
        precondition(mini.width < regular.width && regular.width < large.width)
        precondition(mini.height < regular.height && regular.height < large.height)
        let provider = RepresentedController()
        let controller = provider.makeController()
        var bounds: [AnyHashable: CGRect] = [:]
        provider._identifiedViewTree(in: controller).forEach { bounds[$0.identifier] = $0.boundingRect }
        precondition(bounds["root"] == CGRect(x: 0, y: 0, width: 100, height: 80))
        precondition(bounds["item"] == CGRect(x: 12, y: 56, width: 20, height: 15))
        checkDisclosureGroup()
        checkNavigationSplitView()
        checkContainerControls()
        checkRadioGroup()
        checkStepper()
        checkCommands()
        checkHostingSizing()
        checkProgressView()
        checkTabView()
        let title = LocalizedStringResource("probe label", defaultValue: "Localized label")
        let localized = MineViewHost(rootView: LabeledContent(title, value: "123")).frameSnapshot()
        precondition(localized.contains { $0.text == "Localized label" })
        let fieldHost = MineViewHost(rootView: TextField(title, text: .constant("")))
        fieldHost.layout()
        let field = fieldHost.nsView.subviews.compactMap { $0 as? NSTextField }.first
        precondition(field?.placeholderString == "Localized label")
        checkTextFieldFamilies()
        checkLineBounds()
        print("labeled content: default row, custom layout and style delegation")
        print("control size: mini, default and extra-large toggle measurements")
        print("represented controller: identifiers and child bounds")
        print("disclosure group: lazy content, pointer activation and external binding")
    }

    @MainActor
    private static func checkTextFieldFamilies() {
        func verify(_ condition: Bool, _ description: String) {
            if !condition {
                NSLog("Text field check failed: %@", description)
                preconditionFailure(description)
            }
        }
        let initial = "one two three four five six seven eight nine"
        var text = initial
        let binding = Binding(get: { text }, set: { text = $0 })
        let fieldView = TextField(text: binding, prompt: Text("Type here"), axis: .vertical) {
            Text("Notes")
        }.textFieldStyle(.plain)
        let host = MineViewHost(rootView: fieldView.frame(width: 92))
        let multiline = host.frameSnapshot(width: 92, height: 140).first { $0.kind == "textField" }!
        let field = host.nsView.subviews.compactMap { $0 as? NSTextField }.first!
        verify(field.placeholderString == "Type here" && field.stringValue == initial, "prompt and value")
        verify(multiline.rect.height > 32, "wrapping field height: \(multiline.rect.height)")

        let limited = MineViewHost(rootView: fieldView.lineLimit(1).frame(width: 92))
        let singleLine = limited.frameSnapshot(width: 92, height: 140).first { $0.kind == "textField" }!
        verify(singleLine.rect.height < multiline.rect.height, "lineLimit constrains field height")

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 92, height: 140),
            styleMask: Int(NSWindowStyleMaskTitled), backing: NSBackingStoreBuffered, defer: cocoaBool(false))!
        window.isReleasedWhenClosed = cocoaBool(false)
        window.contentView = host.nsView
        defer { _ = window.makeFirstResponder(nil) }
        verify(window.makeFirstResponder(field) == cocoaBool(true), "vertical text field becomes first responder")
        guard let editor = field.currentEditor as? NSTextView else {
            preconditionFailure("vertical text field has no field editor")
        }
        editor.selectedRange = NSRange(location: initial.utf16.count, length: 0)
        editor.insertNewline(nil)
        verify(editor.string == initial + "\n" && text == initial + "\n", "Return inserts a line break")

        var number = 7
        var submitted: Int?
        let numberBinding = Binding(get: { number }, set: { number = $0 })
        let style = IntegerFormatStyle<Int>(locale: Locale(identifier: "en_US"))
        let formattedHost = MineViewHost(rootView: TextField(value: numberBinding, format: style,
            prompt: Text("Digits")) { Text("Count") }.onSubmit { submitted = number })
        formattedHost.layout()
        let formatted = formattedHost.nsView.subviews.compactMap { $0 as? NSTextField }.first!
        verify(formatted.stringValue == "7" && formatted.placeholderString == "Digits", "formatted prompt and value")
        formatted.stringValue = "42"
        _ = formatted.sendAction(formatted.action, to: formatted.target)
        verify(number == 42 && submitted == 42, "valid value updates before submit")
        formatted.stringValue = "unparseable"
        _ = formatted.sendAction(formatted.action, to: formatted.target)
        verify(number == 42 && formatted.stringValue == "42", "invalid input restores the formatted value")

        var optional: Int? = 9
        let optionalBinding = Binding(get: { optional }, set: { optional = $0 })
        let optionalHost = MineViewHost(rootView: TextField(value: optionalBinding, format: style) { Text("Optional") })
        optionalHost.layout()
        let optionalField = optionalHost.nsView.subviews.compactMap { $0 as? NSTextField }.first!
        verify(optionalField.stringValue == "9", "optional formatted value")
        optionalField.stringValue = ""
        _ = optionalField.sendAction(optionalField.action, to: optionalField.target)
        verify(optional == nil && optionalField.stringValue == "", "empty input clears optional value")
    }

#if MINE_HAS_SWIFT_UTI
    @MainActor
    private static func checkFileDialogs(in directory: URL) throws {
        func verify(_ condition: Bool, _ description: String) {
            if !condition {
                NSLog("File dialog check failed: %@", description)
                preconditionFailure(description)
            }
        }
        let sample = directory.appendingPathComponent("source.txt")
        let another = directory.appendingPathComponent("second.txt")
        let excluded = directory.appendingPathComponent("unmatched.wav")
        let destination = directory.appendingPathComponent("export.txt")
        let bytes = Data("dialog document\n".utf8)
        defer {
            try? NSFileManager.default()?.removeItem(at: sample as NSURL)
            try? NSFileManager.default()?.removeItem(at: another as NSURL)
            try? NSFileManager.default()?.removeItem(at: excluded as NSURL)
            try? NSFileManager.default()?.removeItem(at: destination as NSURL)
        }
        try bytes.write(to: sample, options: .atomic)
        try bytes.write(to: another, options: .atomic)
        try bytes.write(to: excluded, options: .atomic)

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500),
                              styleMask: Int(NSWindowStyleMaskTitled), backing: NSBackingStoreBuffered,
                              defer: cocoaBool(false))!
        window.isReleasedWhenClosed = cocoaBool(false)
        var importing = true, exporting = false, cancellations = 0
        var imported: Result<[URL], Error>?, exported: Result<URL, Error>?
        let importer = Binding(get: { importing }, set: { importing = $0 })
        let exporter = Binding(get: { exporting }, set: { exporting = $0 })
        let host = MineViewHost(rootView: Text("File dialogs")
            .fileImporter(isPresented: importer, allowedContentTypes: [.plainText], allowsMultipleSelection: true,
                          onCompletion: { imported = $0 }, onCancellation: { cancellations += 1 })
            .fileExporter(isPresented: exporter, document: DialogDocument(bytes: bytes), contentType: .plainText,
                          defaultFilename: "export", onCompletion: { exported = $0 })
            .fileDialogDefaultDirectory(directory).fileDialogConfirmationLabel(Text("Choose"))
            .fileDialogMessage(Text("Select plain text files")))
        window.contentView = host.nsView
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        host.layout(width: 600, height: 500)
        verify(window.attachedSheet is NSOpenPanel, "initial importer sheet")
        let initial = window.attachedSheet as! NSOpenPanel
        verify(initial.prompt == "Choose" && (initial.directoryURL as URL?)?.path == directory.path, "prompt and directory")
        verify((initial.accessoryView as? NSTextField)?.stringValue == "Select plain text files", "visible dialog message")
        initial.cancel(nil)
        verify(!importing && imported == nil && cancellations == 1 && window.attachedSheet == nil, "cancel importer")

        importing = true
        host.layout(width: 600, height: 500)
        verify(window.attachedSheet is NSOpenPanel, "reopen importer")
        let open = window.attachedSheet as! NSOpenPanel
        let table = open.contentView?.subviews?.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first
        verify(table?.numberOfRows == 2, "content type filter")
        table?.selectRowIndexes(NSIndexSet(indexesIn: NSRange(location: 0, length: 2)), byExtendingSelection: cocoaBool(false))
        open.ok(nil)
        let selected = try imported?.get()
        verify(!importing && Set(selected?.map(\.path) ?? []) == [sample.path, another.path] && cancellations == 1,
               "receive selected paths")

        exporting = true
        host.layout(width: 600, height: 500)
        verify(window.attachedSheet is NSSavePanel, "exporter sheet")
        let save = window.attachedSheet as! NSSavePanel
        verify(save.nameFieldStringValue == "export", "export filename")
        save.ok(nil)
        let result = try exported?.get()
        let contents = try Data(contentsOf: destination)
        verify(!exporting && result?.path == destination.path && contents == bytes, "exported URL and bytes")
        print("file dialogs: directory and prompt, cancel, select, export and atomic file contents")
    }
#endif

    @MainActor
    private static func checkPresentations() {
        struct TestError: LocalizedError { var errorDescription: String? { "Cannot read document" } }
        func requireSheet(_ window: NSWindow, _ name: String) -> NSWindow {
            guard let sheet = window.attachedSheet else {
                NSLog("Expected sheet: %@", name)
                preconditionFailure("Missing presentation")
            }
            return sheet
        }
        func verify(_ condition: Bool, _ name: String) {
            guard condition else {
                NSLog("Presentation check failed: %@", name)
                preconditionFailure(name)
            }
        }
        func buttons(in view: NSView?) -> [NSButton] {
            guard let view else { return [] }
            if let button = view as? NSButton { return [button] }
            return (view.subviews ?? []).flatMap { buttons(in: $0 as? NSView) }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: Int(NSWindowStyleMaskTitled), backing: NSBackingStoreBuffered, defer: cocoaBool(false))!
        window.isReleasedWhenClosed = cocoaBool(false)
        defer { window.close() }
        var showSheet = false, showAlert = true, showError = false
        var dismissed = 0, chosen: String?
        var data: String?
        let sheetBinding = Binding(get: { showSheet }, set: { showSheet = $0 })
        let alertBinding = Binding(get: { showAlert }, set: { showAlert = $0 })
        let errorBinding = Binding(get: { showError }, set: { showError = $0 })
        let title = "Existing document"
        func content() -> some View {
            Text("Document")
                .sheet(isPresented: sheetBinding, onDismiss: { dismissed += 1 }) {
                    Color.red.frame(width: 216, height: 96)
                }
                .alert(title, isPresented: alertBinding, presenting: data) { name in
                    Button("Open", action: { chosen = name })
                    Button("Back", role: .cancel, action: {})
                } message: { name in
                    Text(verbatim: name)
                }
                .alert(isPresented: errorBinding, error: TestError()) { _ in
                    Button("Close", action: {})
                } message: { _ in
                    Text("The document is unavailable")
                }
        }
        let host = MineViewHost(rootView: content())
        window.contentView = host.nsView
        window.makeKeyAndOrderFront(nil)
        host.layout(width: 600, height: 500)
        verify(showAlert && window.attachedSheet == nil, "missing optional data leaves the alert closed")
        data = "稿件.txt"
        host.rootView = content()
        host.layout(width: 600, height: 500)
        let alert = requireSheet(window, "optional data alert")
        verify(buttons(in: alert.contentView).contains { $0.title == "Back" && $0.keyEquivalent == "\u{1b}" },
               "cancel role assigns Escape independently of the button title")
        window.endSheet(alert, returnCode: NSAlertFirstButtonReturn)
        verify(!showAlert && chosen == data && window.attachedSheet == nil, "alert action received the data")

        showSheet = true
        host.layout(width: 600, height: 500)
        let sheet = requireSheet(window, "content sheet")
        verify(sheet.contentView?.frame.size == CGSize(width: 216, height: 96), "content sheet uses its fitting size")
        host.layout(width: 600, height: 500)
        verify(window.attachedSheet === sheet, "same sheet after layout")
        showSheet = false
        host.layout(width: 600, height: 500)
        verify(dismissed == 1 && window.attachedSheet == nil, "binding dismisses the sheet once")
        showSheet = true
        host.layout(width: 600, height: 500)
        window.endSheet(requireSheet(window, "reopened content sheet"))
        verify(!showSheet && dismissed == 2 && window.attachedSheet == nil, "window dismissal updates the binding")

        showError = true
        host.layout(width: 600, height: 500)
        let error = requireSheet(window, "localized error alert")
        let labels = error.contentView?.subviews?.compactMap { ($0 as? NSTextField)?.stringValue } ?? []
        verify(labels.contains("Cannot read document"), "localized error text")
        window.endSheet(error, returnCode: NSAlertFirstButtonReturn)
        verify(!showError && window.attachedSheet == nil, "error alert reports dismissal")
        print("presentations: optional data, localized error, cancel key and sheet dismissal")
    }

    @MainActor
    private static func checkShapeStyles() {
        func pixels<V: View>(_ view: V) -> [UInt32] {
            MineViewHost(rootView: view).cpuSnapshot(width: 32, height: 16)
        }
        func verify<V: View, W: View>(_ actual: V, _ expected: W, _ message: String) {
            let a = pixels(actual), b = pixels(expected)
            guard a == b, b.contains(where: { $0 != 0 }) else {
                NSLog("Shape style snapshot mismatch: %@", message)
                preconditionFailure(message)
            }
        }
        func verifyAppearance<S: ShapeStyle>(_ style: S, against color: NSColor) {
            for scheme in [ColorScheme.light, .dark] {
                let name = scheme == .dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua
                var expected = Color.clear
                NSAppearance(named: name)!.perform(asCurrentDrawingAppearance: { expected = Color(nsColor: color) })
                let actual = Rectangle().fill(style).environment(\.colorScheme, scheme)
                verify(actual, Rectangle().fill(expected), "\(S.self) in \(scheme) appearance")
            }
        }

        verifyAppearance(TintShapeStyle(), against: .controlAccent())
        verifyAppearance(FillShapeStyle(), against: .quaternaryLabel())
        verifyAppearance(SeparatorShapeStyle(), against: .separator())
        verifyAppearance(PlaceholderTextShapeStyle(), against: .placeholderText())
        verifyAppearance(WindowBackgroundShapeStyle(), against: .windowBackground())
        verifyAppearance(HierarchicalShapeStyle.secondary, against: .secondaryLabel())

        let solid = Rectangle().fill(Color.red.opacity(0.25))
        verify(Rectangle().fill(.tint.opacity(0.5).opacity(0.5)).tint(.red), solid, "scoped tint with nested opacity")
        verify(Rectangle().fill(.opacity(0.25)).foregroundStyle(.red), solid, "implicit foreground opacity")
        let gradient = LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
        let faded = LinearGradient(colors: [.red.opacity(0.6), .blue.opacity(0.6)],
                                   startPoint: .leading, endPoint: .trailing)
        verify(Rectangle().fill(AnyShapeStyle(gradient).secondary), Rectangle().fill(faded), "type-erased gradient")
        verify(Rectangle().stroke(.tint, lineWidth: 3).tint(.green), Rectangle().stroke(Color.green, lineWidth: 3),
               "stroke tint")
        let text = Text(verbatim: "Ink")
        verify(text.foregroundStyle(.tint).tint(.green), text.foregroundColor(.green), "text tint")
        print("shape styles: semantic appearance, tint, opacity, gradient, stroke and text")
    }

    @MainActor
    private static func checkNavigationSplitView() {
        var visibility = NavigationSplitViewVisibility.all
        var compact = NavigationSplitViewColumn.sidebar
        let binding = Binding(get: { visibility }, set: { visibility = $0 })
        let preference = Binding(get: { compact }, set: { compact = $0 })
        func splitView() -> some View {
            NavigationSplitView(columnVisibility: binding, preferredCompactColumn: preference) {
                Text("Sidebar").navigationSplitViewColumnWidth(120)
            } content: {
                Text("Content")
            } detail: {
                Text("Detail")
            }
        }
        let host = MineViewHost(rootView: splitView())
        func labels(width: CGFloat = 720) -> Set<String> {
            Set(host.frameSnapshot(width: width, height: 240).map(\.text))
        }
        precondition(labels().isSuperset(of: ["Sidebar", "Content", "Detail"]))
        visibility = .doubleColumn
        host.rootView = splitView()
        precondition(!labels().contains("Sidebar") && labels().isSuperset(of: ["Content", "Detail"]))
        visibility = .detailOnly
        host.rootView = splitView()
        precondition(!labels().contains("Content") && labels().contains("Detail"))
        visibility = .automatic
        host.rootView = splitView()
        precondition(labels(width: 320).contains("Sidebar") && !labels(width: 320).contains("Detail"))
        compact = .content
        host.rootView = splitView()
        precondition(labels(width: 320).contains("Content") && !labels(width: 320).contains("Sidebar"))
        print("navigation split: regular, collapsed and compact columns")
    }

    @MainActor
    private static func checkLineBounds() {
        let short = Text(verbatim: "One line")
        let long = Text(verbatim: "First line\nSecond line\nThird line\nFourth line")
        let tight = MineViewHost(rootView: short).layout(width: 180).height
        let reserved = MineViewHost(rootView: short.lineLimit(3, reservesSpace: true)).layout(width: 180).height
        let lowerBound = MineViewHost(rootView: short.lineLimit(3...)).layout(width: 180).height
        let range = MineViewHost(rootView: short.lineLimit(3...4)).layout(width: 180).height
        let upperBound = MineViewHost(rootView: long.lineLimit(...2)).layout(width: 180).height
        let rangeUpper = MineViewHost(rootView: long.lineLimit(1...2)).layout(width: 180).height
        let unlimited = MineViewHost(rootView: long.lineLimit(3...)).layout(width: 180).height
        precondition(tight < upperBound && upperBound == rangeUpper && upperBound < reserved)
        precondition(reserved == lowerBound && lowerBound == range && range < unlimited)
        precondition(MineViewHost(rootView: short.lineLimit(3, reservesSpace: false)).layout(width: 180).height == tight)
        let restored = MineViewHost(rootView: short.lineLimit(1).lineLimit(3...)).layout(width: 180).height
        precondition(restored == tight)

        let field = TextField("Description", text: .constant("one"), axis: .vertical)
        let compact = MineViewHost(rootView: field).layout(width: 120).height
        let expanded = MineViewHost(rootView: field.lineLimit(3...4)).layout(width: 120).height
        precondition(expanded > compact)
    }

    @MainActor
    private static func checkContainerControls() {
        let destination = URL(string: "https://example.com/mine")!
        var opened: URL?
        let link = MineViewHost(rootView: Link("Documentation", destination: destination)
            .environment(\.openURL, OpenURLAction { opened = $0; return .handled }))
        let target = link.frameSnapshot().first { $0.kind == "button" }!.rect
        link.mouse(x: target.midX, y: target.midY, phase: 0)
        link.mouse(x: target.midX, y: target.midY, phase: 1)
        precondition(opened == destination)

        var accepted: Bool?
        OpenURLAction { _ in .discarded }(destination, completion: { accepted = $0 })
        precondition(accepted == false)

        var values = EnvironmentValues()
        values.locale = Locale(identifier: "zh_Hans_CN")
        values.controlActiveState = .inactive
        values.menuIndicatorVisibility = .hidden
        precondition(values.locale.identifier == "zh_Hans_CN")
        precondition(values.controlActiveState == .inactive && values.menuIndicatorVisibility == .hidden)
        precondition(ColorSchemeContrast.allCases == [.standard, .increased])

        let form = MineViewHost(rootView: Form {
            Section("Editor") {
                GroupBox("Appearance") { Text("Theme") }
                ControlGroup {
                    Button("Light") {}
                    Button("Dark") {}
                }
            }
        }.formStyle(.grouped))
        let layout = form.frameSnapshot(width: 280, height: 160)
        let labels = layout.filter { $0.kind == "text" }
        precondition(labels.map(\.text) == ["Editor", "Appearance", "Theme", "Light", "Dark"])
        precondition(labels[1].rect.midY < labels[2].rect.midY && labels[2].rect.midY < labels[3].rect.midY)
        precondition(labels[3].rect.midY == labels[4].rect.midY && labels[3].rect.midX < labels[4].rect.midX)

        let vertical = MineViewHost(rootView: VSplitView {
            Text("Top")
            Text("Bottom")
        })
        vertical.layout(width: 180, height: 100)
        let native = vertical.nsView.subviews.compactMap { $0 as? NSSplitView }.first!
        let views = native.arrangedSubviews.compactMap { $0 as? NSView }
        precondition(views.count == 2 && views[0].frame.maxY < views[1].frame.minY)
        native.setPosition(66, ofDividerAt: 0)
        vertical.layout(width: 180, height: 100)
        precondition(views[0].frame.height == 66)
        let horizontal = MineViewHost(rootView: HSplitView {
            Text("Left")
            Text("Right")
        })
        let panes = horizontal.frameSnapshot(width: 160, height: 60).filter { $0.kind == "text" }
        precondition(panes.count == 2 && panes[0].rect.midX < panes[1].rect.midX)
    }

    @MainActor
    private static func checkRadioGroup() {
        var selection = 20
        let binding = Binding(get: { selection }, set: { selection = $0 })
        let picker = Picker("Format", selection: binding) {
            Text("Plain text").tag(10)
            Text("Rich text").tag(20)
        }.pickerStyle(.radioGroup)
        let vertical = MineViewHost(rootView: picker)
        vertical.layout()
        let rows = vertical.nsView.subviews.compactMap { $0 as? NSMatrix }.first!
        precondition(rows.numberOfRows == 2 && rows.numberOfColumns == 1 && rows.selectedRow == 1)
        rows.selectCell(atRow: 0, column: 0)
        _ = rows.sendAction(rows.action, to: rows.target)
        precondition(selection == 10)

        let horizontal = MineViewHost(rootView: picker.horizontalRadioGroupLayout())
        horizontal.layout()
        let columns = horizontal.nsView.subviews.compactMap { $0 as? NSMatrix }.first!
        precondition(columns.numberOfRows == 1 && columns.numberOfColumns == 2 && columns.selectedColumn == 0)
        columns.selectCell(atRow: 0, column: 1)
        _ = columns.sendAction(columns.action, to: columns.target)
        precondition(selection == 20)
        vertical.layout(width: 300)
        precondition(rows.selectedRow == 1)
        selection = 99
        vertical.layout(width: 310)
        precondition(rows.selectedRow == -1)
    }

    @MainActor
    private static func checkStepper() {
        var count = Int.max - 1
        let binding = Binding(get: { count }, set: { count = $0 })
        let host = MineViewHost(rootView: Stepper(value: binding, in: Int.min...Int.max, step: 2) {
            Text("Documents")
        })
        host.layout()
        let control = host.nsView.subviews.compactMap { $0 as? NSStepper }.first!
        control.performClick(nil)
        precondition(count == Int.max)
        control.performClick(nil)
        precondition(count == Int.max)
        control.doubleValue = -1
        _ = control.sendAction(control.action, to: control.target)
        precondition(count == Int.max - 2)

        var amount = 1.5
        let value = Binding(get: { amount }, set: { amount = $0 })
        let decimal = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US"))
        let formatted = MineViewHost(rootView: Stepper(value: value, in: 1...2, step: 0.25, format: decimal) {
            Text("Line height")
        })
        formatted.layout()
        let stepper = formatted.nsView.subviews.compactMap { $0 as? NSStepper }.first!
        let field = formatted.nsView.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(field.stringValue == "1.5")
        stepper.performClick(nil)
        formatted.layout(width: 200)
        precondition(amount == 1.75 && field.stringValue == "1.75")
    }

    @MainActor
    private static func checkCommands() {
        let app = NSApplication.shared()!
        let custom = NSSelectorFromString("selectVisibleDocuments:")!
        let exit = NSSelectorFromString("cancelOperation:")!
        let delete = NSSelectorFromString("delete:")!
        var received = [String]()
        let host = MineViewHost(rootView: Text("Visible documents")
            .onCommand(custom) { received.append("select") }
            .onExitCommand { received.append("exit") }
            .onDeleteCommand { received.append("delete") })
        host.layout()
        precondition(host.nsView.responds(to: custom) == cocoaBool(true))
        precondition(app.sendAction(custom, to: host.nsView, from: nil) == cocoaBool(true))
        precondition(app.sendAction(exit, to: host.nsView, from: nil) == cocoaBool(true))
        precondition(app.sendAction(delete, to: host.nsView, from: nil) == cocoaBool(true))
        precondition(received == ["select", "exit", "delete"])

        let disabled = MineViewHost(rootView: Text("Disabled")
            .onCommand(custom) { received.append("disabled") }
            .disabled(true))
        disabled.layout()
        precondition(app.sendAction(custom, to: disabled.nsView, from: nil) == cocoaBool(false))
        precondition(received == ["select", "exit", "delete"])
    }

    @MainActor
    private static func checkHostingSizing() {
        let view = NSHostingView(rootView: Color.red.frame(
            minWidth: 48, idealWidth: 80, maxWidth: 120,
            minHeight: 22, idealHeight: 32, maxHeight: .infinity))
        precondition(view.fittingSize == CGSize(width: 80, height: 32))
        precondition(view.intrinsicContentSize == view.fittingSize)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.updateConstraintsForSubtreeIfNeeded()
        let installed = view.constraints as? [NSLayoutConstraint] ?? []
        precondition(installed.count == 3)
        precondition(installed.contains { $0.relation == NSLayoutRelationGreaterThanOrEqual &&
            $0.firstAttribute == NSLayoutAttributeWidth && $0.constant == 48 })
        precondition(installed.contains { $0.relation == NSLayoutRelationLessThanOrEqual &&
            $0.firstAttribute == NSLayoutAttributeWidth && $0.constant == 120 })

        view.sizingOptions = []
        view.updateConstraintsForSubtreeIfNeeded()
        precondition((view.constraints as? [NSLayoutConstraint] ?? []).isEmpty)
        precondition(view.intrinsicContentSize == CGSize(width: -1, height: -1))
        precondition(view.fittingSize == CGSize(width: 80, height: 32))

        let controller = NSHostingController(rootView: Color.red.frame(width: 76, height: 25))
        controller.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        precondition(controller.preferredContentSize == CGSize(width: 76, height: 25))
        precondition(controller.sizeThatFits(in: CGSize(width: 200, height: 200)) ==
                     CGSize(width: 76, height: 25))
        controller.rootView = Color.red.frame(width: 100, height: 35)
        precondition(controller.preferredContentSize == CGSize(width: 100, height: 35))
        controller.sizingOptions = []
        precondition(controller.view.intrinsicContentSize == CGSize(width: -1, height: -1))
        controller.preferredContentSize = CGSize(width: 44, height: 55)
        precondition(controller.preferredContentSize == CGSize(width: 44, height: 55))
        let popover = NSPopover()!
        popover.contentViewController = controller
        precondition(popover.contentSize == controller.preferredContentSize)
        popover.contentSize = CGSize(width: 52, height: 63)
        precondition(popover.contentSize == CGSize(width: 52, height: 63))
        print("hosting sizing: intrinsic size, limits, controller preference and popover size")
    }

    private static func checkProgressView() {
        func progress(_ fraction: Float, direction: LayoutDirection) -> some View {
            ProgressView(value: fraction, total: Float(100)) {
                Text(verbatim: "Exporting")
            } currentValueLabel: {
                Text(verbatim: "25 percent")
            }.environment(\.layoutDirection, direction)
        }
        let host = MineViewHost(rootView: progress(25, direction: .leftToRight))
        let left = host.frameSnapshot(width: 240, height: 48)
        let name = left.first { $0.text == "Exporting" }!.rect
        let value = left.first { $0.text == "25 percent" }!.rect
        precondition(left.contains { $0.kind == "progress" } && name.maxX < value.minX)
        precondition(abs(name.midY - value.midY) < 1)
        host.rootView = progress(25, direction: .rightToLeft)
        let right = host.frameSnapshot(width: 240, height: 48)
        precondition(right.first { $0.text == "25 percent" }!.rect.maxX <
                     right.first { $0.text == "Exporting" }!.rect.minX)

        let standalone = MineViewHost(rootView: VStack {
            ProgressView()
            ProgressView { Text(verbatim: "Preparing") }
            ProgressView("Saving", value: 2.0, total: 4.0)
            ProgressView(value: Float(0.5))
        })
        let frames = standalone.frameSnapshot(width: 240, height: 120)
        precondition(frames.filter { $0.kind == "progress" }.count == 4)
        precondition(Set(frames.map(\.text)).isSuperset(of: ["Preparing", "Saving"]))
        func pixels(_ value: Double?) -> [UInt32] {
            MineViewHost(rootView: ProgressView(value: value)).cpuSnapshot(width: 48, height: 16)
        }
        let empty = pixels(0), full = pixels(1)
        precondition(empty != full && pixels(-1) == empty && pixels(5) == full)
        precondition(pixels(0.25) != empty && pixels(0.25) != full)
        print("progress view: numeric initializers, two labels and layout direction")
    }

    @MainActor
    private static func checkTabView() {
        var selection = 42
        let external = Binding(get: { selection }, set: { selection = $0 })
        func tabs(alternate: Bool, extra: Bool) -> some View {
            TabView(selection: external) {
                if alternate {
                    Tab(value: 7) { Text("Alternate contents") } label: { Text("Alternate tab") }
                } else {
                    Tab(value: 7) { Text("First contents") } label: { Text("First tab") }
                }
                Tab(value: 42) { Text("Second contents") } label: { Text("Second tab") }
                if extra {
                    Tab(value: 99) { Text("Extra contents") } label: { Text("Extra tab") }
                }
            }.tabViewStyle(.tabBarOnly)
        }
        let host = MineViewHost(rootView: tabs(alternate: false, extra: false))
        let before = Set(host.frameSnapshot(width: 320, height: 180).map(\.text))
        precondition(before.contains("Second contents") && !before.contains("First contents"))
        let control = host.nsView.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        precondition(control.segmentCount == 2 && control.selectedSegment == 1)
        precondition(control.label(forSegment: 0) == "First tab")
        control.selectedSegment = 0
        _ = control.sendAction(control.action, to: control.target)
        let after = Set(host.frameSnapshot(width: 320, height: 180).map(\.text))
        precondition(selection == 7 && after.contains("First contents") && !after.contains("Second contents"))
        host.rootView = tabs(alternate: true, extra: true)
        let updated = Set(host.frameSnapshot(width: 320, height: 180).map(\.text))
        precondition(control.segmentCount == 3 && control.label(forSegment: 2) == "Extra tab")
        precondition(selection == 7 && updated.contains("Alternate contents") && !updated.contains("Extra contents"))

        let legacy = MineViewHost(rootView: TabView {
            Text("Legacy contents").tabItem { Text("Legacy tab") }
            Text("Another page").tabItem { Text("Second tab") }
        })
        precondition(legacy.frameSnapshot().contains { $0.text == "Legacy contents" })
        print("tab view: tagged selection changes the mounted contents and updates its binding")
    }

    @MainActor
    private static func checkAttributedText() {
        let sample = "MMMMMMMM"
        let plain = MineViewHost(rootView: Text(verbatim: sample)).layout()
        let red = Color(red: 1, green: 0, blue: 0)
        let green = Color(red: 0, green: 1, blue: 0)
        let blue = Color(red: 0, green: 0, blue: 1)
        var rich = AttributedString(sample)
        rich.swiftUI.backgroundColor = red
        rich.swiftUI.underlineStyle = .init(pattern: .dot, color: blue)
        rich.swiftUI.strikethroughStyle = .init(pattern: .dashDotDot, color: green)
        rich.swiftUI.tracking = 3
        rich.swiftUI.baselineOffset = 4
        let host = MineViewHost(rootView: Text(rich))
        let size = host.layout()
        precondition(size.width > plain.width + 12 && size.height > plain.height)

        func pixels<V: View>(_ view: V) -> [UInt32] {
            MineViewHost(rootView: view).cpuSnapshot(width: 180, height: 44)
        }
        func count(_ image: [UInt32], channel: UInt32) -> Int {
            image.filter { ($0 >> channel) & 255 > 32 }.count
        }
        let image = pixels(Text(rich))
        precondition(count(image, channel: 16) > 300, "missing attributed background")
        precondition(count(image, channel: 0) > 0, "missing patterned underline")
        precondition(count(image, channel: 8) > 0, "missing patterned strikethrough")

        let solid: Text = Text(verbatim: sample).underline(color: blue)
        let dashed: Text = Text(verbatim: sample).underline(pattern: .dash, color: blue)
        let cleared: Text = dashed.underline(false)
        precondition(count(pixels(solid), channel: 0) > count(pixels(dashed), channel: 0))
        precondition(count(pixels(cleared), channel: 0) == 0)
        let group = VStack { Text(verbatim: sample) }.strikethrough(pattern: .dashDot, color: green)
        precondition(count(pixels(group), channel: 8) > 0, "view text decoration did not reach its child")

        precondition(Text.LineStyle.single == .init(pattern: .solid))
        precondition(Set([Text.LineStyle.single, .init(pattern: .dash), .init(pattern: .dash)]).count == 2)
        print("attributed text: scope, metrics, background color and patterned drawing")
    }

    @MainActor
    private static func checkTextFormatting() {
        let text = Text(verbatim: "Swift UI")
        func measure<V: View>(_ view: V) -> CGSize { MineViewHost(rootView: view).layout() }
        func pixels<V: View>(_ view: V) -> [UInt32] {
            MineViewHost(rootView: view).cpuSnapshot(width: 160, height: 44)
        }
        let regular = pixels(text)
        precondition(pixels(text.bold()) != regular)
        precondition(pixels(text.italic()) != regular)
        precondition(pixels(text.italic().italic(false)) == regular)
        precondition(pixels(VStack { text }.bold()) == pixels(VStack { text.bold() }))
        let size = measure(text)
        precondition(measure(text.kerning(3)).width > size.width)
        precondition(measure(text.kerning(8).tracking(1)) == measure(text.tracking(1)))
        precondition(measure(text.baselineOffset(4)).height > size.height)
        precondition(measure(text.textScale(.secondary)).width < size.width)
        precondition(measure(text.textScale(.secondary, isEnabled: false)) == size)
        print("text formatting: native font traits, character spacing, baseline and scale")
    }

    @MainActor
    private static func checkMenuActions() {
        var mainAction = 0
        var alternative = 0
        let menu = MineViewHost(rootView: Menu("Document", content: {
            Button("Second") { alternative += 2 }
            Divider()
            Button("First", role: .cancel) { alternative += 1 }
        }, primaryAction: { mainAction += 1 }).menuOrder(.fixed))
        let frames = menu.frameSnapshot(width: 220)
        let primary = frames.first { $0.text == "Document" }!.rect
        menu.mouse(x: primary.midX, y: primary.midY, phase: 0)
        menu.mouse(x: primary.midX, y: primary.midY, phase: 1)
        precondition(mainAction == 1 && alternative == 0)
        let popup = menu.nsView.subviews.compactMap { $0 as? NSPopUpButton }.first!
        precondition(popup.item(at: 1)?.title == "Second" && popup.item(at: 3)?.title == "First")
        popup.selectItem(at: 3)
        _ = popup.sendAction(popup.action, to: popup.target)
        precondition(alternative == 1 && mainAction == 1)
        var selection: Set<Int> = [7, 8]
        var opened: Set<Int> = []
        let items = MineViewHost(rootView: List(selection: Binding(get: { selection }, set: { selection = $0 })) {
            ForEach([7, 8, 9], id: \.self) { value in Text(verbatim: "File \(value)") }
        }.contextMenu(forSelectionType: Int.self, menu: { items in
            Button("Items \(items.count)") {}
        }, primaryAction: { opened = $0 }))
        let rows = items.frameSnapshot(width: 180, height: 150)
        let selected = rows.first { $0.text == "File 7" }!.rect
        let other = rows.first { $0.text == "File 9" }!.rect
        let selectedTitle = items.contextMenu(at: CGPoint(x: selected.midX, y: selected.midY))?.item(at: 0)?.title
        let otherTitle = items.contextMenu(at: CGPoint(x: other.midX, y: other.midY))?.item(at: 0)?.title
        precondition(selectedTitle == "Items 2", "selected context menu title: \(selectedTitle ?? "nil")")
        precondition(otherTitle == "Items 1", "unselected context menu title: \(otherTitle ?? "nil")")
        precondition(selection == [7, 8])
        items.mouse(x: selected.midX, y: selected.midY, phase: 0, modifiers: 0, clickCount: 2)
        items.mouse(x: selected.midX, y: selected.midY, phase: 1, modifiers: 0, clickCount: 2)
        precondition(opened == [7, 8])
        print("menu: independent primary action, fixed item order, and alternative selection")
    }

    @MainActor
    private static func checkListSelection() {
        func click<V: View>(_ label: String, on host: MineViewHost<V>) {
            guard let row = host.frameSnapshot(width: 180, height: 150).first(where: { $0.text == label }) else {
                NSLog("List row missing: %@", label)
                preconditionFailure("Missing list row")
            }
            host.mouse(x: row.rect.midX, y: row.rect.midY, phase: 0)
            host.mouse(x: row.rect.midX, y: row.rect.midY, phase: 1)
        }

        var selected: Int?
        let binding: Binding<Int?>? = Binding(get: { selected }, set: { selected = $0 })
        let list = MineViewHost(rootView: List(selection: binding) {
            ForEach([7, 8], id: \.self) { value in Text(verbatim: "File \(value)") }
            Text("Tagged row").tag(42)
        }.listStyle(.bordered).alternatingRowBackgrounds())
        click("File 8", on: list)
        precondition(selected == 8)
        click("Tagged row", on: list)
        precondition(selected == 42)

        var selectedSet: Set<Int> = [7, 42]
        let setBinding: Binding<Set<Int>>? = Binding(get: { selectedSet }, set: { selectedSet = $0 })
        let multi = MineViewHost(rootView: List(selection: setBinding) {
            Text("Select 8").tag(8)
        }.listStyle(.sidebar))
        click("Select 8", on: multi)
        precondition(selectedSet == [8])

        func distance(_ rowSize: SidebarRowSize, minimum: CGFloat) -> CGFloat {
            let host = MineViewHost(rootView: List {
                Text("First")
                Text("Second")
            }.listStyle(.sidebar).environment(\.sidebarRowSize, rowSize).environment(\.defaultMinListRowHeight, minimum))
            let rows = host.frameSnapshot(width: 180, height: 150)
            let first = rows.first(where: { $0.text == "First" })!.rect
            let second = rows.first(where: { $0.text == "Second" })!.rect
            return second.midY - first.midY
        }
        precondition(distance(.large, minimum: 0) > distance(.small, minimum: 0))
        precondition(distance(.small, minimum: 47) == 47)
        print("list: row identity and tags, single and set selection, sidebar size and minimum height")
    }

    @MainActor
    private static func checkTable() {
        struct Row: Identifiable {
            let id: Int
            let name: String
            let size: Int
        }
        let rows = [Row(id: 1, name: "File 2", size: 9), Row(id: 2, name: "File 10", size: 6)]
        var selection: Int? = nil
        var order = [KeyPathComparator(\Row.name)]
        let host = MineViewHost(rootView: Table(rows,
            selection: Binding(get: { selection }, set: { selection = $0 }),
            sortOrder: Binding(get: { order }, set: { order = $0 })) {
            TableColumn("Name", value: \.name).width(110)
            TableColumn("Size", value: \.size) { row in Text(verbatim: String(row.size)) }
                .width(58).alignment(.trailing)
        })
        func frame(_ label: String, file: StaticString = #file, line: UInt = #line) -> CGRect {
            guard let rect = host.frameSnapshot(width: 168, height: 100).first(where: { $0.text == label })?.rect
            else { preconditionFailure("Missing table cell \(label)", file: file, line: line) }
            return rect
        }
        func click(_ rect: CGRect) {
            host.mouse(x: rect.midX, y: rect.midY, phase: 0)
            host.mouse(x: rect.midX, y: rect.midY, phase: 1)
        }
        precondition(frame("File 2").minX == frame("File 10").minX)
        precondition(frame("File 2").midY < frame("File 10").midY)
        click(frame("File 10"))
        precondition(selection == 2, "row selection did not update its binding")
        click(frame("Name"))
        precondition(order.first?.order == .reverse, "header did not reverse its comparator")
        click(frame("Size"))
        precondition(order.first?.keyPath == \Row.size && order.first?.order == .forward)
        let grouped = MineViewHost(rootView: Table(selection: Binding(get: { selection }, set: { selection = $0 })) {
            TableColumn("Name", value: \Row.name).width(110)
        } rows: {
            Section("Documents") {
                ForEach(rows, id: \.id) { TableRow($0) }
            }
        }.tableStyle(.bordered))
        let groupedLabels = grouped.frameSnapshot(width: 110, height: 110).map(\.text)
        precondition(groupedLabels.contains("Documents") && groupedLabels.contains("File 10"))

        struct Branch: Identifiable {
            let id: Int
            let label: String
            var children: [Branch]? = nil
        }
        let projects = [Branch(id: 1, label: "Folder", children: [Branch(id: 2, label: "Report")])]
        let tree = MineViewHost(rootView: Table(columns: {
            TableColumn("Name", value: \Branch.label).width(130)
        }, rows: {
            OutlineGroup(projects, children: \.children)
        }))
        let closed = tree.frameSnapshot(width: 130, height: 100)
        precondition(!closed.contains { $0.text == "Report" })
        let expand = closed.first { $0.text == "▸" }!.rect
        tree.mouse(x: expand.midX, y: expand.midY, phase: 0)
        tree.mouse(x: expand.midX, y: expand.midY, phase: 1)
        let opened = tree.frameSnapshot(width: 130, height: 100)
        precondition(opened.contains { $0.text == "Report" } && opened.contains { $0.text == "▾" })
        print("table: columns, selection, comparator bindings, sections and outline expansion")
    }

    @MainActor
    private static func checkColorPicker() {
        var selection = Color(red: 1, green: 0, blue: 0, opacity: 0.5)
        let host = MineViewHost(rootView: ColorPicker("Tint",
            selection: Binding(get: { selection }, set: { selection = $0 }), supportsOpacity: false))
        host.layout()
        let well = host.nsView.subviews.compactMap { $0 as? NSColorWell }.first!
        precondition(well.color.redComponent == 1 && well.color.alphaComponent == 1)
        well.color = NSColor(red: 0, green: 1, blue: 0, alpha: 0.3)
        _ = well.sendAction(well.action, to: well.target)
        precondition(selection == Color(red: 0, green: 1, blue: 0))
        let native = CGColorCreateGenericRGB(0, 0, 1, 0.5)!.takeRetainedValue()
        var selected = native
        let cgHost = MineViewHost(rootView: ColorPicker("Native",
            selection: Binding(get: { selected }, set: { selected = $0 })))
        cgHost.layout()
        let cgWell = cgHost.nsView.subviews.compactMap { $0 as? NSColorWell }.first!
        precondition(cgWell.color.blueComponent == 1 && cgWell.color.alphaComponent == 0.5)
        cgWell.color = NSColor(red: 1, green: 0, blue: 0, alpha: 0.75)
        _ = cgWell.sendAction(cgWell.action, to: cgWell.target)
        precondition(CGColorGetAlpha(selected) == 0.75)
        print("color picker: AppKit action, color bindings and opacity")
    }

    @MainActor
    private static func checkDisclosureGroup() {
        var contentBuilds = 0
        let defaultGroup = MineViewHost(rootView: DisclosureGroup {
            disclosureContent(built: { contentBuilds += 1 })
        } label: {
            Text(verbatim: "Default")
        })
        let collapsed = defaultGroup.layout()
        precondition(contentBuilds == 0, "collapsed content was built")
        defaultGroup.mouse(x: 4, y: 4, phase: 0)
        defaultGroup.mouse(x: 4, y: 4, phase: 1)
        precondition(defaultGroup.layout().height > collapsed.height && contentBuilds > 0)
        defaultGroup.mouse(x: 4, y: 4, phase: 0)
        defaultGroup.mouse(x: 4, y: 4, phase: 1)
        let expandedBuilds = contentBuilds
        precondition(defaultGroup.layout() == collapsed && contentBuilds == expandedBuilds)

        var expanded = true
        let binding = Binding(get: { expanded }, set: { expanded = $0 })
        let label: String = "Custom"
        let customGroup = MineViewHost(rootView: DisclosureGroup(label, isExpanded: binding) {
            Color.blue.frame(width: 100, height: 50)
        }.disclosureGroupStyle(TestDisclosureStyle()))
        let openSize = customGroup.layout()
        customGroup.mouse(x: 4, y: 4, phase: 0)
        customGroup.mouse(x: 4, y: 4, phase: 1)
        precondition(!expanded && customGroup.layout().height < openSize.height)
    }

    private static func disclosureContent(built: () -> Void) -> some View {
        built()
        return Color.blue.frame(width: 100, height: 50)
    }
}
