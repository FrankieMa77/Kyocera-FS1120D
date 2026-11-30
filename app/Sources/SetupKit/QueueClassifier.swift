import Foundation
import KyoCore

public enum QueueKind: String, Sendable, Equatable, CaseIterable {
    case ours, legacyShare, legacyUSB, duplicate
}

public struct ClassifiedQueue: Sendable, Equatable, Identifiable {
    public var queue: RawQueue
    public var kind: QueueKind
    public var id: String { queue.name }

    public init(queue: RawQueue, kind: QueueKind) {
        self.queue = queue
        self.kind = kind
    }
}

public enum QueueClassifier {
    public static let filterPath = "/Library/Printers/KyoDesk/Filter/rastertokyo"
    public static let sharedQueueSuffix = "/printers/\(PrinterEndpoint.defaultQueueName)"

    public static func classify(_ queue: RawQueue, cardHost: String? = nil) -> QueueKind? {
        guard !queue.isTemporary else { return nil }
        let uri = queue.deviceURI
        let lowered = uri.lowercased()
        if lowered.hasPrefix("ipp://") || lowered.hasPrefix("ipps://") || lowered.hasPrefix("http://") {
            if hasSharedQueuePath(uri) { return .legacyShare }
        }
        if lowered.hasPrefix("usb://"), namesModel(lowered) { return .legacyUSB }
        if let endpoint = PrinterEndpoint(deviceURI: uri), queue.ppdText.contains(filterPath),
           endpoint.port == PrinterEndpoint.defaultPort {
            return .ours
        }
        if namesModel(lowered) || namesHost(lowered, cardHost) { return .duplicate }
        return nil
    }

    public static func classifyAll(_ queues: [RawQueue], cardHost: String? = nil) -> [ClassifiedQueue] {
        queues
            .compactMap { queue in classify(queue, cardHost: cardHost).map { ClassifiedQueue(queue: queue, kind: $0) } }
            .sorted { $0.queue.name < $1.queue.name }
    }

    static func hasSharedQueuePath(_ uri: String) -> Bool {
        guard let components = URLComponents(string: uri) else { return false }
        return components.path.hasSuffix(sharedQueueSuffix)
    }

    static func namesModel(_ lowered: String) -> Bool {
        let decoded = lowered.removingPercentEncoding ?? lowered
        let marker = PrinterEndpoint.modelMarker.lowercased()
        return decoded.contains(marker) || decoded.contains(marker.replacingOccurrences(of: "-", with: "_"))
    }

    static func namesHost(_ lowered: String, _ cardHost: String?) -> Bool {
        guard let cardHost, !cardHost.isEmpty else { return false }
        let host = cardHost.lowercased()
        let label = host.hasSuffix(".local") ? String(host.dropLast(".local".count)) : host
        let decoded = lowered.removingPercentEncoding ?? lowered
        return decoded.contains(host) || (label.count >= 3 && decoded.contains(label))
    }
}
