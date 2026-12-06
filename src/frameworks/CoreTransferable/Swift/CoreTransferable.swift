// SPDX-License-Identifier: MIT
import Combine
import Foundation
import UniformTypeIdentifiers
import _Concurrency

public protocol TransferRepresentation<Item>: Sendable {
    associatedtype Item: Transferable
    associatedtype Body: TransferRepresentation
    @TransferRepresentationBuilder<Item> var body: Body { get }
}

@preconcurrency public protocol Transferable: Sendable {
    associatedtype Representation: TransferRepresentation
    @TransferRepresentationBuilder<Self> static var transferRepresentation: Representation { get }
}

extension TransferRepresentation where Body == Never {
    public var body: Never { preconditionFailure("A primitive transfer representation has no body") }
}

extension Never: TransferRepresentation, Transferable {
    public typealias Item = Never
    public typealias Body = Never
    public static var transferRepresentation: Never { preconditionFailure("Never is uninhabited") }
}

@resultBuilder public struct TransferRepresentationBuilder<Item: Transferable> {
    public static func buildExpression<Encoder, Decoder>(
        _ content: CodableRepresentation<Item, Encoder, Decoder>
    ) -> CodableRepresentation<Item, Encoder, Decoder>
    where Item: Codable, Encoder: TopLevelEncoder, Decoder: TopLevelDecoder,
          Encoder.Output == Data, Decoder.Input == Data { content }

    @_alwaysEmitIntoClient public static func buildExpression<R: TransferRepresentation>(_ content: R) -> R
    where R.Item == Item { content }

    @_alwaysEmitIntoClient public static func buildBlock<R: TransferRepresentation>(_ content: R) -> R
    where R.Item == Item { content }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation>(
        _ content1: C1, _ content2: C2
    ) -> TupleTransferRepresentation<Item, (C1, C2)>
    where C1.Item == Item, C2.Item == Item {
        TupleTransferRepresentation((content1, content2))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item {
        TupleTransferRepresentation((content1, content2, content3))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5, _ content6: C6
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5, content6))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5, _ content6: C6, _ content7: C7
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5, content6, content7))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5, _ content6: C6, _ content7: C7, _ content8: C8
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5, content6, content7, content8))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation, C9: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5, _ content6: C6, _ content7: C7, _ content8: C8, _ content9: C9
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8, C9)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item, C9.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5, content6, content7, content8, content9))
    }

    @_alwaysEmitIntoClient public static func buildBlock<C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation, C9: TransferRepresentation, C10: TransferRepresentation>(
        _ content1: C1, _ content2: C2, _ content3: C3, _ content4: C4, _ content5: C5, _ content6: C6, _ content7: C7, _ content8: C8, _ content9: C9, _ content10: C10
    ) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8, C9, C10)>
    where C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item, C9.Item == Item, C10.Item == Item {
        TupleTransferRepresentation((content1, content2, content3, content4, content5, content6, content7, content8, content9, content10))
    }
}

public struct TransferRepresentationVisibility: Sendable, Equatable {
    fileprivate let rawValue: Int
    public static let all = Self(rawValue: 0)
    @available(macOS, unavailable)
    public static let team = Self(rawValue: 1)
    public static let group = Self(rawValue: 2)
    public static let ownProcess = Self(rawValue: 3)
}

public struct SentTransferredFile: Sendable {
    public let file: URL
    public let allowAccessingOriginalFile: Bool

    public init(_ file: URL, allowAccessingOriginalFile: Bool = false) {
        self.file = file
        self.allowAccessingOriginalFile = allowAccessingOriginalFile
    }
}

public struct ReceivedTransferredFile: Sendable {
    public let file: URL
    public let isOriginalFile: Bool
}

private enum Payload: Sendable {
    case data(Data)
    case file(SentTransferredFile, isTemporaryCopy: Bool = false)

    func readData() throws -> Data {
        switch self {
        case .data(let data): return data
        case .file(let file, _): return try Data(contentsOf: file.file)
        }
    }
}

private enum TransferError: Error {
    case unavailableRepresentation
    case mismatchedItem
    case invalidText
    case invalidFilename
}

private struct Entry: Sendable {
    let type: UTType
    var fileOptions: Int?
    var visibility = TransferRepresentationVisibility.all
    var condition: @Sendable (any Transferable) -> Bool = { _ in true }
    var filename: (@Sendable (any Transferable) -> String?)?
    var send: (@Sendable (any Transferable) async throws -> Payload)?
    var receive: (@Sendable (Payload) async throws -> any Transferable)?
}

private func checkedItem<T: Transferable>(_ value: any Transferable, as: T.Type) throws -> T {
    guard let value = value as? T else { throw TransferError.mismatchedItem }
    return value
}

private protocol Primitive {
    var entries: [Entry] { get }
}

private func entries<R: TransferRepresentation>(for representation: R) -> [Entry] {
    if let primitive = representation as? any Primitive { return primitive.entries }
    if R.Body.self == Never.self { return [] }
    return entries(for: representation.body)
}

public struct DataRepresentation<Item: Transferable>: TransferRepresentation, Primitive {
    private let entry: Entry
    fileprivate var entries: [Entry] { [entry] }

    public init(contentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data,
                importing: @escaping @Sendable (Data) async throws -> Item) {
        entry = Entry(type: contentType, send: { .data(try await exporting(checkedItem($0, as: Item.self))) },
                      receive: { try await importing($0.readData()) })
    }

    public init(exportedContentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data) {
        entry = Entry(type: exportedContentType, send: { .data(try await exporting(checkedItem($0, as: Item.self))) })
    }

    public init(importedContentType: UTType, importing: @escaping @Sendable (Data) async throws -> Item) {
        entry = Entry(type: importedContentType, receive: { try await importing($0.readData()) })
    }

    public typealias Body = Never
}

public struct FileRepresentation<Item: Transferable>: TransferRepresentation, Primitive {
    private let entry: Entry
    fileprivate var entries: [Entry] { [entry] }

    public init(contentType: UTType, shouldAttemptToOpenInPlace: Bool = false,
                exporting: @escaping @Sendable (Item) async throws -> SentTransferredFile,
                importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) {
        entry = Entry(type: contentType, fileOptions: 0,
                      send: { .file(try await exporting(checkedItem($0, as: Item.self))) },
                      receive: Self.importer(shouldAttemptToOpenInPlace, importing))
    }

    public init(exportedContentType: UTType, shouldAllowToOpenInPlace: Bool = false,
                exporting: @escaping @Sendable (Item) async throws -> SentTransferredFile) {
        entry = Entry(type: exportedContentType, fileOptions: 0, send: { value in
            let sent = try await exporting(checkedItem(value, as: Item.self))
            return .file(SentTransferredFile(sent.file,
                         allowAccessingOriginalFile: shouldAllowToOpenInPlace && sent.allowAccessingOriginalFile))
        })
    }

    public init(importedContentType: UTType, shouldAttemptToOpenInPlace: Bool = false,
                importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) {
        entry = Entry(type: importedContentType, fileOptions: 0,
                      receive: Self.importer(shouldAttemptToOpenInPlace, importing))
    }

    private static func importer(_ inPlace: Bool, _ load: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item)
        -> @Sendable (Payload) async throws -> any Transferable {
        { payload in
            guard case .file(let sent, let isTemporaryCopy) = payload else {
                throw TransferError.unavailableRepresentation
            }
            if isTemporaryCopy {
                return try await load(ReceivedTransferredFile(file: sent.file, isOriginalFile: false))
            }
            if inPlace && sent.allowAccessingOriginalFile {
                return try await load(ReceivedTransferredFile(file: sent.file, isOriginalFile: true))
            }
            let directory = try temporaryDirectory()
            defer { try? NSFileManager.default()?.removeItem(at: directory as NSURL) }
            let copy = try copyForTransfer(sent.file, into: directory)
            return try await load(ReceivedTransferredFile(file: copy, isOriginalFile: false))
        }
    }

    public typealias Body = Never
}

@preconcurrency public struct CodableRepresentation<Item, Encoder, Decoder>: TransferRepresentation, Sendable, Primitive
where Item: Transferable & Codable, Encoder: TopLevelEncoder & Sendable, Decoder: TopLevelDecoder & Sendable,
      Encoder.Output == Data, Decoder.Input == Data {
    private let representation: DataRepresentation<Item>
    fileprivate var entries: [Entry] { representation.entries }

    public init(for itemType: Item.Type = Item.self, contentType: UTType)
    where Encoder == JSONEncoder, Decoder == JSONDecoder {
        representation = DataRepresentation(contentType: contentType, exporting: { try JSONEncoder().encode($0) },
                                            importing: { try JSONDecoder().decode(itemType, from: $0) })
    }

    public init(for itemType: Item.Type = Item.self, contentType: UTType, encoder: Encoder, decoder: Decoder) {
        representation = DataRepresentation(contentType: contentType, exporting: { try encoder.encode($0) },
                                            importing: { try decoder.decode(itemType, from: $0) })
    }

    public typealias Body = Never
}

public struct ProxyRepresentation<Item: Transferable, ProxyRepresentation: Transferable>: TransferRepresentation, Primitive {
    private let send: (@Sendable (Item) async throws -> ProxyRepresentation)?
    private let receive: (@Sendable (ProxyRepresentation) async throws -> Item)?

    private init(sender: (@Sendable (Item) async throws -> ProxyRepresentation)?,
                 receiver: (@Sendable (ProxyRepresentation) async throws -> Item)?) {
        send = sender
        receive = receiver
    }

    public init(importing: @escaping @Sendable (ProxyRepresentation) throws -> Item) {
        self.init(sender: nil, receiver: importing)
    }

    public init(importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) {
        self.init(sender: nil, receiver: importing)
    }

    public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation) {
        self.init(sender: exporting, receiver: nil)
    }

    public init(exporting: @escaping @Sendable (Item) async throws -> ProxyRepresentation) {
        self.init(sender: exporting, receiver: nil)
    }

    public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation,
                importing: @escaping @Sendable (ProxyRepresentation) throws -> Item) {
        self.init(sender: exporting, receiver: importing)
    }

    public init(exporting: @escaping @Sendable (Item) async throws -> ProxyRepresentation,
                importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) {
        self.init(sender: exporting, receiver: importing)
    }

    public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation,
                importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) {
        self.init(sender: exporting, receiver: importing)
    }

    fileprivate var entries: [Entry] {
        CoreTransferable.entries(for: ProxyRepresentation.transferRepresentation).compactMap { entry in
            var result = Entry(type: entry.type, fileOptions: entry.fileOptions, visibility: entry.visibility)
            if let send, let export = entry.send {
                result.send = { item in
                    let proxy = try await send(checkedItem(item, as: Item.self))
                    guard entry.condition(proxy) else { throw TransferError.unavailableRepresentation }
                    return try await export(proxy)
                }
            }
            if let receive, let restore = entry.receive {
                result.receive = { try await receive(checkedItem(try await restore($0), as: ProxyRepresentation.self)) }
            }
            return result.send != nil || result.receive != nil ? result : nil
        }
    }

    public typealias Body = Never
}

private struct TupleBody<Item: Transferable, Value: Sendable>: TransferRepresentation, Primitive {
    let value: Value
    var entries: [Entry] {
        Mirror(reflecting: value).children.flatMap { child in
            guard let representation = child.value as? any TransferRepresentation<Item> else { return [Entry]() }
            return CoreTransferable.entries(for: representation)
        }
    }

    typealias Body = Never
}

public struct TupleTransferRepresentation<Item: Transferable, Value: Sendable>: TransferRepresentation, Primitive {
    @usableFromInline internal var value: Value
    @usableFromInline internal init(_ value: Value) { self.value = value }
    public var body: some TransferRepresentation { TupleBody<Item, Value>(value: value) }
    fileprivate var entries: [Entry] { TupleBody<Item, Value>(value: value).entries }
}

private struct ModifiedRepresentation<Base: TransferRepresentation>: TransferRepresentation, Primitive {
    typealias Item = Base.Item
    typealias Body = Never
    let base: Base
    let transform: @Sendable (inout Entry) -> Void

    var entries: [Entry] {
        CoreTransferable.entries(for: base).map { entry in
            var copy = entry
            transform(&copy)
            return copy
        }
    }
}

public struct _ConditionalTransferRepresentation<Base: TransferRepresentation>: TransferRepresentation, Primitive {
    public typealias Item = Base.Item
    public typealias Body = Never
    fileprivate let base: Base
    fileprivate let condition: @Sendable (Item) -> Bool

    fileprivate var entries: [Entry] {
        CoreTransferable.entries(for: base).map { entry in
            var copy = entry
            copy.condition = { value in
                guard let item = value as? Item else { return false }
                return entry.condition(item) && condition(item)
            }
            return copy
        }
    }
}

extension TransferRepresentation {
    public func visibility(_ visibility: TransferRepresentationVisibility) -> some TransferRepresentation<Item> {
        ModifiedRepresentation(base: self) { $0.visibility = visibility }
    }

    public func exportingCondition(_ condition: @escaping @Sendable (Item) -> Bool)
        -> _ConditionalTransferRepresentation<Self> {
        _ConditionalTransferRepresentation(base: self, condition: condition)
    }

    public func suggestedFileName(_ fileName: String) -> some TransferRepresentation<Item> {
        ModifiedRepresentation(base: self) { $0.filename = { _ in fileName } }
    }

    public func suggestedFileName(_ fileName: @escaping @Sendable (Item) -> String?) -> some TransferRepresentation<Item> {
        ModifiedRepresentation(base: self) { $0.filename = { ($0 as? Item).flatMap(fileName) } }
    }
}

private func temporaryDirectory() throws -> URL {
    guard let manager = NSFileManager.default(), let temporary = NSTemporaryDirectory() else {
        throw TransferError.unavailableRepresentation
    }
    let directory = URL(fileURLWithPath: temporary, isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let permissions = [NSFilePosixPermissions: NSNumber(value: 0o700)] as NSDictionary
    try manager.createDirectory(at: directory as NSURL, withIntermediateDirectories: false, attributes: permissions)
    return directory
}

private func copyForTransfer(_ source: URL, into directory: URL) throws -> URL {
    guard source.isFileURL, let manager = NSFileManager.default() else {
        throw TransferError.unavailableRepresentation
    }
    let name = source.lastPathComponent
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
        throw TransferError.invalidFilename
    }
    let copy = directory.appendingPathComponent(name)
    try manager.copyItem(at: source as NSURL, to: copy as NSURL)
    return copy
}

private func uniqueTypes(_ entries: [Entry]) -> [UTType] {
    var types = Set<UTType>()
    return entries.compactMap { types.insert($0.type).inserted ? $0.type : nil }
}

extension Transferable {
    private static var availableEntries: [Entry] { entries(for: transferRepresentation) }
    private var exports: [Entry] { Self.availableEntries.filter { $0.send != nil && $0.condition(self) } }

    public static func exportedContentTypes(visibility: TransferRepresentationVisibility = .all) -> [UTType] {
        uniqueTypes(availableEntries.filter { $0.send != nil && $0.visibility == visibility })
    }

    public static func importedContentTypes() -> [UTType] { uniqueTypes(availableEntries.filter { $0.receive != nil }) }

    public func exportedContentTypes(_ visibility: TransferRepresentationVisibility = .all) -> [UTType] {
        uniqueTypes(exports.filter { $0.visibility == visibility })
    }

    public func importedContentTypes() -> [UTType] { Self.importedContentTypes() }
    public var suggestedFilename: String? { exports.lazy.compactMap { $0.filename?(self) }.first }

    private func exportPayload(_ contentType: UTType?) async throws -> (Entry, Payload) {
        let candidates = exports
        let first = contentType.flatMap { type in candidates.first { $0.type == type } }
        guard let entry = first ?? candidates.first(where: { candidate in
            contentType.map { candidate.type.conforms(to: $0) } ?? true
        }), let send = entry.send else { throw TransferError.unavailableRepresentation }
        return (entry, try await send(self))
    }

    private static func importPayload(_ payload: Payload, _ contentType: UTType?) async throws -> Self {
        let candidates = availableEntries.filter { $0.receive != nil }
        let first = contentType.flatMap { type in candidates.first { $0.type == type } }
        guard let entry = first ?? candidates.first(where: { candidate in
            contentType.map { $0.conforms(to: candidate.type) } ?? true
        }), let receive = entry.receive else { throw TransferError.unavailableRepresentation }
        return try checkedItem(try await receive(payload), as: Self.self)
    }

    public init(importing data: Data, contentType: UTType?) async throws {
        self = try await Self.importPayload(.data(data), contentType)
    }

    public init(importing file: URL, contentType: UTType?) async throws {
        let type = contentType ?? UTType(filenameExtension: file.pathExtension)
        self = try await Self.importPayload(.file(SentTransferredFile(file, allowAccessingOriginalFile: true)), type)
    }

    public func exported(as contentType: UTType?) async throws -> Data {
        let (_, payload) = try await exportPayload(contentType)
        return try payload.readData()
    }

    public func export(to destinationDirectory: URL, contentType: UTType?) async throws -> URL {
        let (entry, payload) = try await exportPayload(contentType)
        let name: String
        if let suggested = entry.filename?(self) {
            name = suggested
        } else if case .file(let sent, _) = payload {
            name = sent.file.lastPathComponent
        } else {
            name = "Untitled"
        }
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw TransferError.invalidFilename
        }
        var destination = destinationDirectory.appendingPathComponent(name)
        if destination.pathExtension.isEmpty, let ext = entry.type.preferredFilenameExtension {
            destination = destination.appendingPathExtension(ext)
        }
        switch payload {
        case .file(let sent, _):
            guard let manager = NSFileManager.default() else { throw TransferError.unavailableRepresentation }
            try manager.copyItem(at: sent.file as NSURL, to: destination as NSURL)
        case .data(let data): try data.write(to: destination, options: .withoutOverwriting)
        }
        return destination
    }

    public func withExportedFile<Result>(contentType: UTType?, fileHandler: (URL) async throws -> Result) async throws -> Result {
        let directory = try temporaryDirectory()
        defer { try? NSFileManager.default()?.removeItem(at: directory as NSURL) }
        return try await fileHandler(export(to: directory, contentType: contentType))
    }
}

extension Data: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation<Data>(contentType: .data, exporting: { $0 }, importing: { $0 })
    }
}

extension String: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation<String>(contentType: .plainText, exporting: { Data($0.utf8) }, importing: { data in
            guard let value = String(data: data, encoding: .utf8) else { throw TransferError.invalidText }
            return value
        })
    }
}

extension URL: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation<URL>(contentType: .url, exporting: { Data($0.absoluteString.utf8) }, importing: { data in
            guard let text = String(data: data, encoding: .utf8), let url = URL(string: text) else {
                throw TransferError.invalidText
            }
            return url
        })
    }
}

extension NSItemProvider {
    public func register<T: Transferable>(_ transferable: @autoclosure @escaping @Sendable () -> T) {
        let available = entries(for: T.transferRepresentation).filter { $0.send != nil }
        for type in uniqueTypes(available) {
            let matching = available.filter { $0.type == type }
            guard let preferred = matching.first else { continue }
            let handler: NSItemProviderLoadHandler = { completion, _, _ in
                let progress = NSProgress(totalUnitCount: 1)
                let task = Task {
                    defer { progress?.completedUnitCount = 1 }
                    do {
                        try Task.checkCancellation()
                        let item = transferable()
                        guard let send = matching.first(where: { $0.condition(item) })?.send else {
                            throw TransferError.unavailableRepresentation
                        }
                        let payload = try await send(item)
                        try Task.checkCancellation()
                        switch payload {
                        case .file(let file, _): completion?(file.file as NSURL, nil)
                        case .data(let data): completion?(data as NSData, nil)
                        }
                    } catch {
                        completion?(nil, error as NSError)
                    }
                }
                progress?.cancellationHandler = { task.cancel() }
                return progress
            }
            if let options = preferred.fileOptions {
                registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: options,
                                           visibility: preferred.visibility.rawValue, loadHandler: handler)
            } else {
                registerDataRepresentation(forTypeIdentifier: type.identifier,
                                           visibility: preferred.visibility.rawValue, loadHandler: handler)
            }
        }
    }

    public func loadTransferable<T: Transferable>(type transferableType: T.Type,
        completionHandler: @escaping @Sendable (Result<T, any Error>) -> Void) -> NSProgress {
        let progress = NSProgress(totalUnitCount: 1)!
        let available = entries(for: T.transferRepresentation)
        guard let entry = available.first(where: {
            $0.receive != nil && hasItemConforming(toTypeIdentifier: $0.type.identifier)
        }), let receive = entry.receive else {
            progress.completedUnitCount = 1
            completionHandler(.failure(TransferError.unavailableRepresentation))
            return progress
        }
        let work = loadItem(forTypeIdentifier: entry.type.identifier, options: nil) { item, error in
            do {
                if let error { throw error }
                let payload: Payload
                var directory: URL?
                if let file = item as? NSURL, file.isFileURL {
                    let copyDirectory = try temporaryDirectory()
                    do {
                        let copy = try copyForTransfer(file as URL, into: copyDirectory)
                        payload = .file(SentTransferredFile(copy), isTemporaryCopy: true)
                    } catch {
                        try? NSFileManager.default()?.removeItem(at: copyDirectory as NSURL)
                        throw error
                    }
                    directory = copyDirectory
                } else if let data = item as? NSData {
                    payload = .data(data as Data)
                } else {
                    throw TransferError.unavailableRepresentation
                }
                let cleanupDirectory = directory
                Task {
                    defer {
                        if let cleanupDirectory {
                            try? NSFileManager.default()?.removeItem(at: cleanupDirectory as NSURL)
                        }
                        progress.completedUnitCount = 1
                    }
                    do {
                        guard !progress.isCancelled else { throw CancellationError() }
                        let value = try checkedItem(try await receive(payload), as: transferableType)
                        guard !progress.isCancelled else { throw CancellationError() }
                        completionHandler(.success(value))
                    } catch {
                        completionHandler(.failure(error))
                    }
                }
            } catch {
                progress.completedUnitCount = 1
                completionHandler(.failure(error))
            }
        }
        if let work { progress.cancellationHandler = { work.cancel() } }
        return progress
    }
}
