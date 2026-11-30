import Foundation

public struct PrinterEndpoint: Codable, Sendable, Equatable, Hashable {
    public static let defaultPort = 9100
    public static let defaultQueueName = "Kyocera_FS_1120D"
    public static let modelMarker = "FS-1120D"

    public var host: String
    public var port: Int

    public init(host: String, port: Int = PrinterEndpoint.defaultPort) {
        self.host = host
        self.port = port
    }

    public var isValid: Bool {
        guard !host.isEmpty, (1...65535).contains(port) else { return false }
        return PrinterEndpoint.isValidHost(host)
    }

    public var deviceURI: String { "socket://\(host):\(port)" }

    public static func isValidHost(_ host: String) -> Bool {
        if isIPv4(host) { return true }
        guard host.hasSuffix(".local") else { return false }
        let label = host.dropLast(".local".count)
        guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
        return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    public static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            return Int(part).map { (0...255).contains($0) } ?? false
        }
    }

    public init?(deviceURI: String) {
        guard deviceURI.hasPrefix("socket://") else { return nil }
        let rest = deviceURI.dropFirst("socket://".count)
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let port = Int(parts[1]) else { return nil }
        let endpoint = PrinterEndpoint(host: String(parts[0]), port: port)
        guard endpoint.isValid else { return nil }
        self = endpoint
    }
}
