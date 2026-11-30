import Foundation
import KyoCore

enum EndpointProbe {
    static func first(from discovery: any PrinterDiscovery, timeout: Duration) async -> PrinterEndpoint? {
        await withTaskGroup(of: PrinterEndpoint?.self) { group in
            group.addTask {
                for await batch in discovery.endpoints() {
                    if let endpoint = batch.first { return endpoint }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }
}
