import Foundation
import KyoCore

public enum PdlDatastreamMapping {
    public static let serviceType = "_pdl-datastream._tcp"

    public static func matches(txt: [String: String]) -> Bool {
        txt["ty"]?.uppercased().contains(PrinterEndpoint.modelMarker) ?? false
    }

    public static func hostLabel(fromTarget target: String?) -> String? {
        guard var host = target?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        host = host.lowercased()
        return PrinterEndpoint.isValidHost(host) ? host : nil
    }

    public static func endpoint(txt: [String: String], target: String?) -> PrinterEndpoint? {
        guard matches(txt: txt), let host = hostLabel(fromTarget: target) else { return nil }
        return PrinterEndpoint(host: host, port: PrinterEndpoint.defaultPort)
    }

    public static func addressString(ipv4 bytes: [UInt8]) -> String? {
        guard bytes.count == 4 else { return nil }
        return bytes.map(String.init).joined(separator: ".")
    }

    public static func isLinkLocalIPv6(_ text: String) -> Bool {
        let lowered = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard let first = lowered.split(separator: ":", omittingEmptySubsequences: false).first,
              let group = UInt16(first, radix: 16) else { return false }
        return group & 0xFFC0 == 0xFE80
    }
}
