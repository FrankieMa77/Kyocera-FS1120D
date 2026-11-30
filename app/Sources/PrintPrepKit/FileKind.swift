import Foundation

public enum FileKind: Sendable, Equatable {
    case pdf
    case image
    case text

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tif", "tiff", "gif", "heic", "heif"]
    static let textExtensions: Set<String> = ["txt", "text"]

    public static let supportedExtensions: Set<String> =
        imageExtensions.union(textExtensions).union(["pdf"])

    public static func kind(forExtension ext: String) -> FileKind? {
        let lowered = ext.lowercased()
        if lowered == "pdf" { return .pdf }
        if imageExtensions.contains(lowered) { return .image }
        if textExtensions.contains(lowered) { return .text }
        return nil
    }
}
