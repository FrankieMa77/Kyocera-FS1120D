import Foundation
import KyoCore
import Network

public enum DiscoveryResolution {
    public static func endpoints(from services: [DiscoveredService], resolver: any ServiceResolver) async -> [PrinterEndpoint] {
        var found: [PrinterEndpoint] = []
        for service in services where PdlDatastreamMapping.matches(txt: service.txt) {
            let target = await resolver.target(for: service)
            guard let endpoint = PdlDatastreamMapping.endpoint(txt: service.txt, target: target), !found.contains(endpoint) else { continue }
            found.append(endpoint)
        }
        return found
    }
}

public struct BonjourPrinterDiscovery: PrinterDiscovery {
    private let resolver: any ServiceResolver

    public init(resolver: any ServiceResolver = NetServiceResolver()) {
        self.resolver = resolver
    }

    public func endpoints() -> AsyncStream<[PrinterEndpoint]> {
        let resolver = resolver
        return AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: PdlDatastreamMapping.serviceType, domain: nil), using: .tcp)
            let queue = DispatchQueue(label: "kyodesk.bonjour")
            let updates = AsyncStream<Set<NWBrowser.Result>> { inner in
                browser.browseResultsChangedHandler = { results, _ in inner.yield(results) }
                browser.stateUpdateHandler = { state in
                    if case .failed = state { inner.finish() }
                }
                inner.onTermination = { _ in browser.cancel() }
            }
            let worker = Task {
                for await results in updates {
                    let services = results.compactMap(Self.service(from:))
                    continuation.yield(await DiscoveryResolution.endpoints(from: services, resolver: resolver))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                browser.cancel()
                worker.cancel()
            }
            browser.start(queue: queue)
        }
    }

    static func service(from result: NWBrowser.Result) -> DiscoveredService? {
        guard case .service(let name, let type, let domain, _) = result.endpoint,
              case .bonjour(let record) = result.metadata else { return nil }
        return DiscoveredService(name: name, type: type, domain: domain, txt: record.dictionary)
    }
}
