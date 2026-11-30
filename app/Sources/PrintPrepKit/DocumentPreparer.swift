import Foundation
import KyoCore
import PDFKit

public struct DocumentPreparer: PrintPreparer {
    public init() {}

    public var supportedExtensions: Set<String> { FileKind.supportedExtensions }

    public func prepare(_ file: URL) async throws -> PreparedDocument {
        try await Task.detached(priority: .userInitiated) { try Self.prepareSync(file) }.value
    }

    static func prepareSync(_ file: URL) throws -> PreparedDocument {
        let ext = file.pathExtension.lowercased()
        guard let kind = FileKind.kind(forExtension: ext) else { throw PrepareFailure.unsupportedType(ext) }
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw PrepareFailure.unreadable }
        let name = file.deletingPathExtension().lastPathComponent
        switch kind {
        case .pdf:
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw PrepareFailure.unreadable }
            if data.isEmpty { throw PrepareFailure.empty }
            guard let document = PDFDocument(data: data) else { throw PrepareFailure.unreadable }
            guard document.pageCount > 0 else { throw PrepareFailure.empty }
            return PreparedDocument(pdf: data, pageCount: document.pageCount, name: name)
        case .image:
            return try finish(ImagePagesRenderer.render(file, kind: ext), name: name)
        case .text:
            return try finish(TextPagesRenderer.render(file), name: name)
        }
    }

    private static func finish(_ rendered: (data: Data, pages: Int), name: String) throws -> PreparedDocument {
        guard let document = PDFDocument(data: rendered.data), document.pageCount == rendered.pages else {
            throw PrepareFailure.unreadable
        }
        return PreparedDocument(pdf: rendered.data, pageCount: rendered.pages, name: name)
    }
}
