import Foundation

public struct DiscoveredService: Sendable, Equatable, Hashable {
    public var name: String
    public var type: String
    public var domain: String
    public var txt: [String: String]

    public init(name: String, type: String, domain: String, txt: [String: String]) {
        self.name = name
        self.type = type
        self.domain = domain
        self.txt = txt
    }
}

public protocol ServiceResolver: Sendable {
    func target(for service: DiscoveredService) async -> String?
}

@MainActor
private final class ResolveSession: NSObject, NetServiceDelegate {
    private var continuation: CheckedContinuation<String?, Never>?
    private let service: NetService

    init(_ service: NetService) {
        self.service = service
        super.init()
    }

    func run(timeout: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            service.delegate = self
            service.schedule(in: .main, forMode: .common)
            service.resolve(withTimeout: timeout)
        }
    }

    private func finish(_ value: String?) {
        guard let continuation else { return }
        self.continuation = nil
        service.stop()
        service.delegate = nil
        continuation.resume(returning: value)
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let host = sender.hostName
        MainActor.assumeIsolated { finish(host) }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        MainActor.assumeIsolated { finish(nil) }
    }
}

public struct NetServiceResolver: ServiceResolver {
    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 3) {
        self.timeout = timeout
    }

    public func target(for service: DiscoveredService) async -> String? {
        let timeout = timeout
        return await MainActor.run {
            ResolveSession(NetService(domain: service.domain, type: service.type, name: service.name))
        }.run(timeout: timeout)
    }
}
