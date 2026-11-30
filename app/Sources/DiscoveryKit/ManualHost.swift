import Foundation
import KyoCore

public enum ManualHostFailure: Error, Sendable, Equatable {
    case emptyHost
    case invalidHost
}

public enum ManualHost {
    public static func endpoint(host: String) throws -> PrinterEndpoint {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ManualHostFailure.emptyHost }
        var normalized = trimmed
        while normalized.hasSuffix(".") { normalized.removeLast() }
        normalized = normalized.lowercased()
        guard PrinterEndpoint.isValidHost(normalized) else { throw ManualHostFailure.invalidHost }
        return PrinterEndpoint(host: normalized, port: PrinterEndpoint.defaultPort)
    }

    public static func isValid(_ host: String) -> Bool {
        (try? endpoint(host: host)) != nil
    }
}
