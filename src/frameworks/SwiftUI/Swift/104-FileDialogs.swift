// SPDX-License-Identifier: MIT
#if MINE_HAS_SWIFT_UTI
public import AppKit
public import Foundation
public import Combine
public import UniformTypeIdentifiers
#if MINE_HAS_SWIFT_TRANSFERABLE
public import CoreTransferable
#endif

public struct FileDocumentReadConfiguration {
    public let contentType: UTType
    public let file: NSFileWrapper
}

public struct FileDocumentWriteConfiguration {
    public let contentType: UTType
    public let existingFile: NSFileWrapper?
}

@preconcurrency public protocol FileDocument: Sendable {
    typealias ReadConfiguration = FileDocumentReadConfiguration
    typealias WriteConfiguration = FileDocumentWriteConfiguration
    static var readableContentTypes: [UTType] { get }
    static var writableContentTypes: [UTType] { get }
    init(configuration: ReadConfiguration) throws
    func fileWrapper(configuration: WriteConfiguration) throws -> NSFileWrapper
}

extension FileDocument {
    public static var writableContentTypes: [UTType] { readableContentTypes }
}

@preconcurrency public protocol ReferenceFileDocument: ObservableObject, Sendable {
    associatedtype Snapshot
    typealias ReadConfiguration = FileDocumentReadConfiguration
    typealias WriteConfiguration = FileDocumentWriteConfiguration
    static var readableContentTypes: [UTType] { get }
    static var writableContentTypes: [UTType] { get }
    init(configuration: ReadConfiguration) throws
    func snapshot(contentType: UTType) throws -> Snapshot
    func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> NSFileWrapper
}

extension ReferenceFileDocument {
    public static var writableContentTypes: [UTType] { readableContentTypes }
}

private enum FileDialogDirectoryKey: EnvironmentKey { static let defaultValue: URL? = nil }
private enum FileDialogPromptKey: EnvironmentKey { static let defaultValue: Text? = nil }
private enum FileDialogMessageKey: EnvironmentKey { static let defaultValue: Text? = nil }

private extension EnvironmentValues {
    var fileDialogDirectory: URL? {
        get { self[FileDialogDirectoryKey.self] }
        set { self[FileDialogDirectoryKey.self] = newValue }
    }
    var fileDialogPrompt: Text? {
        get { self[FileDialogPromptKey.self] }
        set { self[FileDialogPromptKey.self] = newValue }
    }
    var fileDialogMessage: Text? {
        get { self[FileDialogMessageKey.self] }
        set { self[FileDialogMessageKey.self] = newValue }
    }
}

private final class MountedFileDialog: MountedLocation {
    private var panel: NSSavePanel?
    private weak var parent: NSWindow?

    func display(in window: NSWindow?, binding: Binding<Bool>, makePanel: () -> NSSavePanel?,
                 complete: @escaping (NSSavePanel) -> Void, cancel: @escaping () -> Void) {
        guard binding.wrappedValue else { detach(); return }
        guard panel == nil, let window, let dialog = makePanel() else { return }
        panel = dialog
        parent = window
        dialog.beginSheetModal(for: window) { [weak self, weak dialog] response in
            guard let self, let dialog, self.panel === dialog else { return }
            self.panel = nil
            self.parent = nil
            guard binding.wrappedValue else { return }
            binding.wrappedValue = false
            if response == NSModalResponseOK { complete(dialog) }
            else { cancel() }
        }
    }

    func detach() {
        guard let dialog = panel else { return }
        panel = nil
        parent?.endSheet(dialog)
        parent = nil
    }
}

private struct FileDialogView<Base: View>: PrimitiveView {
    let base: Base
    let binding: Binding<Bool>
    let makePanel: () -> NSSavePanel?
    let complete: (NSSavePanel) -> Void
    let cancel: () -> Void

    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let value = view.value.value
        let context = inputs.context, path = inputs.path
        let output = Base._makeView(view: view[\.base], inputs: .init(context: context, path: path + "/file-dialog"))
        context.active.insert(path)
        let key = path + "#file-dialog"
        let mounted = context.locations[key] as? MountedFileDialog ?? MountedFileDialog()
        context.locations[key] = mounted
        let directory = context.environment.fileDialogDirectory
        func label(_ text: Text?, component: String) -> String? {
            guard value.binding.wrappedValue, let text else { return nil }
            let inputs = _ViewInputs(context: context, path: path + "/" + component)
            return Text._makeView(view: context.source(text, path: inputs.path), inputs: inputs).node.controlTitle
        }
        let prompt = label(context.environment.fileDialogPrompt, component: "prompt")
        let message = label(context.environment.fileDialogMessage, component: "message")
        let previous = output.node.placeInHost
        output.node.placeInHost = { host, bounds in
            previous?(host, bounds)
            mounted.display(in: host.window, binding: value.binding, makePanel: { () -> NSSavePanel? in
                guard let panel = value.makePanel() else { return nil }
                if let directory, directory.isFileURL { panel.directoryURL = directory as NSURL }
                if let prompt { panel.prompt = prompt }
                if let message, !message.isEmpty, let note = NSTextField(frame: .zero) {
                    let width = max(1, (panel.contentView?.bounds.width ?? 540) - 24)
                    note.stringValue = message
                    note.isEditable = _cocoaBool(false)
                    note.isSelectable = _cocoaBool(false)
                    note.isBordered = _cocoaBool(false)
                    note.isBezeled = _cocoaBool(false)
                    note.drawsBackground = _cocoaBool(false)
                    note.wraps = _cocoaBool(true)
                    note.usesSingleLineMode = _cocoaBool(false)
                    note.preferredMaxLayoutWidth = width
                    note.frame = CGRect(x: 0, y: 0, width: width, height: max(20, note.fittingSize.height))
                    panel.message = message
                    panel.accessoryView = note
                }
                return panel
            }, complete: value.complete, cancel: value.cancel)
        }
        return output
    }
}

private func openPanel(types: [UTType], multiple: Bool) -> NSOpenPanel? {
    guard let panel = NSOpenPanel() else { return nil }
    let acceptsAny = types.contains { $0 == .item || $0 == .data }
    panel.allowedFileTypes = (acceptsAny ? [] : types.map(\.identifier)) as NSArray
    panel.allowsMultipleSelection = _cocoaBool(multiple)
    panel.canChooseDirectories = _cocoaBool(types.contains { UTType.folder.conforms(to: $0) })
    panel.canChooseFiles = _cocoaBool(types.isEmpty || types.contains { !$0.conforms(to: .directory) })
    return panel
}

private func savePanel(types: [UTType], filename: String?) -> NSSavePanel? {
    guard let panel = NSSavePanel() else { return nil }
    let acceptsAny = types.contains { $0 == .item || $0 == .data }
    panel.allowedFileTypes = (acceptsAny ? [] : types.map(\.identifier)) as NSArray
    if let filename { panel.nameFieldStringValue = filename }
    return panel
}

extension View {
    nonisolated public func fileDialogDefaultDirectory(_ defaultDirectory: URL?) -> some View {
        environment(\.fileDialogDirectory, defaultDirectory)
    }

    nonisolated public func fileDialogConfirmationLabel(_ label: Text?) -> some View {
        environment(\.fileDialogPrompt, label)
    }

    nonisolated public func fileDialogConfirmationLabel(_ labelKey: LocalizedStringKey) -> some View {
        fileDialogConfirmationLabel(Text(labelKey))
    }

    @_disfavoredOverload nonisolated public func fileDialogConfirmationLabel<S: StringProtocol>(_ label: S) -> some View {
        fileDialogConfirmationLabel(Text(verbatim: String(label)))
    }

    @_disfavoredOverload @_alwaysEmitIntoClient nonisolated public func fileDialogConfirmationLabel(_ label: LocalizedStringResource) -> some View {
        fileDialogConfirmationLabel(Text(label))
    }

    nonisolated public func fileDialogMessage(_ message: Text?) -> some View {
        environment(\.fileDialogMessage, message)
    }

    nonisolated public func fileDialogMessage(_ messageKey: LocalizedStringKey) -> some View {
        fileDialogMessage(Text(messageKey))
    }

    @_disfavoredOverload nonisolated public func fileDialogMessage<S: StringProtocol>(_ message: S) -> some View {
        fileDialogMessage(Text(verbatim: String(message)))
    }

    @_disfavoredOverload @_alwaysEmitIntoClient nonisolated public func fileDialogMessage(_ message: LocalizedStringResource) -> some View {
        fileDialogMessage(Text(message))
    }

    nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType],
        onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: allowedContentTypes, allowsMultipleSelection: false) {
            onCompletion($0.flatMap { urls in
                urls.first.map { .success($0) } ?? .failure(CocoaError(.fileReadUnknown))
            })
        }
    }

    nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], Error>) -> Void) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: allowedContentTypes,
                     allowsMultipleSelection: allowsMultipleSelection, onCompletion: onCompletion, onCancellation: {})
    }

    nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], Error>) -> Void,
        onCancellation: @escaping () -> Void) -> some View {
        FileDialogView(base: self, binding: isPresented, makePanel: {
            openPanel(types: allowedContentTypes, multiple: allowsMultipleSelection)
        }, complete: { panel in
            let urls = (panel as? NSOpenPanel)?.urls?.compactMap { ($0 as? NSURL).map { $0 as URL } } ?? []
            onCompletion(urls.isEmpty ? .failure(CocoaError(.fileReadUnknown)) : .success(urls))
        }, cancel: onCancellation)
    }

    nonisolated public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?,
        contentType: UTType, defaultFilename: String? = nil,
        onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
        fileExporter(isPresented: isPresented, document: document, contentTypes: [contentType],
                     defaultFilename: defaultFilename, onCompletion: onCompletion)
    }

    nonisolated public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?,
        contentTypes: [UTType] = [], defaultFilename: String? = nil,
        onCompletion: @escaping (Result<URL, Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View {
        documentExporter(isPresented, types: contentTypes.isEmpty ? D.writableContentTypes : contentTypes,
            defaultFilename: defaultFilename, makeWrapper: document.map { document in
                { try document.fileWrapper(configuration: $0) }
            }, onCompletion: onCompletion, onCancellation: onCancellation)
    }

    nonisolated public func fileExporter<D: ReferenceFileDocument>(isPresented: Binding<Bool>, document: D?,
        contentType: UTType, defaultFilename: String? = nil,
        onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
        fileExporter(isPresented: isPresented, document: document, contentTypes: [contentType],
                     defaultFilename: defaultFilename, onCompletion: onCompletion)
    }

    nonisolated public func fileExporter<D: ReferenceFileDocument>(isPresented: Binding<Bool>, document: D?,
        contentTypes: [UTType] = [], defaultFilename: String? = nil,
        onCompletion: @escaping (Result<URL, Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View {
        documentExporter(isPresented, types: contentTypes.isEmpty ? D.writableContentTypes : contentTypes,
            defaultFilename: defaultFilename, makeWrapper: document.map { document in
                { configuration in
                    let snapshot = try document.snapshot(contentType: configuration.contentType)
                    return try document.fileWrapper(snapshot: snapshot, configuration: configuration)
                }
            }, onCompletion: onCompletion, onCancellation: onCancellation)
    }

    private nonisolated func documentExporter(_ isPresented: Binding<Bool>, types: [UTType], defaultFilename: String?,
        makeWrapper: ((FileDocumentWriteConfiguration) throws -> NSFileWrapper)?,
        onCompletion: @escaping (Result<URL, Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
        FileDialogView(base: self, binding: isPresented, makePanel: {
            guard makeWrapper != nil, !types.isEmpty else { return nil }
            return savePanel(types: types, filename: defaultFilename)
        }, complete: { panel in
            onCompletion(Result {
                guard let makeWrapper, let url = panel.url, let type = exportType(for: url as URL, types: types) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let exists = NSFileManager.default().map { _cocoaBoolValue($0.fileExists(atPath: (url as URL).path)) } ?? false
                let existing = exists ? try NSFileWrapper(url: url, options: 0) : nil
                let file = try makeWrapper(.init(contentType: type, existingFile: existing))
                try writeExport(file, to: url, existing: exists)
                return url as URL
            })
        }, cancel: onCancellation)
    }

#if MINE_HAS_SWIFT_TRANSFERABLE
    nonisolated public func fileExporter<T: Transferable>(isPresented: Binding<Bool>, item: T?,
        contentTypes: [UTType] = [], defaultFilename: String? = nil,
        onCompletion: @escaping (Result<URL, Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View {
        let types = contentTypes.isEmpty ? item?.exportedContentTypes() ?? [] : contentTypes
        return FileDialogView(base: self, binding: isPresented, makePanel: {
            guard let item, !types.isEmpty else { return nil }
            return savePanel(types: types, filename: defaultFilename ?? item.suggestedFilename)
        }, complete: { panel in
            guard let item, let url = panel.url, let type = exportType(for: url as URL, types: types) else {
                onCompletion(.failure(CocoaError(.fileWriteUnknown)))
                return
            }
            let destination = url as URL
            Task { @MainActor in
                do {
                    try await item.withExportedFile(contentType: type) { source in
                        let file = try NSFileWrapper(url: source as NSURL, options: Int(NSFileWrapperReadingImmediate))
                        let exists = NSFileManager.default().map { _cocoaBoolValue($0.fileExists(atPath: destination.path)) } ?? false
                        try writeExport(file, to: destination as NSURL, existing: exists)
                    }
                    onCompletion(.success(destination))
                } catch { onCompletion(.failure(error)) }
            }
        }, cancel: onCancellation)
    }
#endif
}

private func exportType(for url: URL, types: [UTType]) -> UTType? {
    if let inferred = UTType(filenameExtension: url.pathExtension) {
        if types.contains(inferred) { return inferred }
        if let matching = types.first(where: { inferred.conforms(to: $0) }) { return matching }
    }
    return types.first
}

private func writeExport(_ file: NSFileWrapper?, to url: NSURL, existing: Bool) throws {
    guard let file else { throw CocoaError(.fileWriteUnknown) }
    try file.write(to: url, options: Int(NSFileWrapperWritingAtomic), originalContentsURL: existing ? url : nil)
}
#endif
