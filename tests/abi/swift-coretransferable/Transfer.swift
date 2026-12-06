// SPDX-License-Identifier: MIT
import Combine
import CoreTransferable
import Foundation
import UniformTypeIdentifiers
import _Concurrency

struct Document: Codable, Equatable, Transferable {
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: Self.self, contentType: .json)
        ProxyRepresentation(exporting: { $0.title }, importing: { Document(title: $0) })
            .suggestedFileName { $0.title }
    }
}

struct LocalFile: Transferable {
    let url: URL
    let contents: Data
    let original: Bool

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .plainText,
                           exporting: { SentTransferredFile($0.url) },
                           importing: {
                               LocalFile(url: $0.file, contents: try Data(contentsOf: $0.file),
                                         original: $0.isOriginalFile)
                           })
    }
}

@main struct TransferProbe {
    static func main() async throws {
        let value = Document(title: "文档")
        precondition(value.exportedContentTypes() == [.json, .plainText])
        precondition(Document.importedContentTypes() == [.json, .plainText])
        let json = try await value.exported(as: .json)
        let decoded = try await Document(importing: json, contentType: .json)
        precondition(decoded == value)
        let text = try await value.exported(as: .plainText)
        let fromText = try await Document(importing: text, contentType: .plainText)
        precondition(fromText == value)
        let consumedURL = try await value.withExportedFile(contentType: .plainText) { url in
            precondition(url.lastPathComponent == "文档.txt")
            let imported = try await LocalFile(importing: url, contentType: .plainText)
            precondition(imported.contents == text && !imported.original && imported.url != url)
            let file = LocalFile(url: url, contents: text, original: false)
            let contents = try await file.exported(as: .plainText)
            precondition(contents == text)
            let provider = NSItemProvider()!
            provider.register(file)
            let provided: LocalFile = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadTransferable(type: LocalFile.self) { continuation.resume(with: $0) }
            }
            precondition(provided.contents == text && !provided.original && provided.url != url)
            return url
        }
        precondition(NSFileManager.default()?.fileExists(atPath: consumedURL.path) == false)
        let provider = NSItemProvider()!
        provider.register(value)
        let provided: Document = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadTransferable(type: Document.self) { continuation.resume(with: $0) }
        }
        precondition(provided == value)
        print("CoreTransferable data, Codable, proxy, tuple, file and item-provider transfers passed")
    }
}
