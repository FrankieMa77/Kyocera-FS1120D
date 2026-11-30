import Foundation
import KyoCore

struct FallbackStatusSource: DeviceStatusSource {
    let primary: any DeviceStatusSource
    let fallback: any DeviceStatusSource

    func report(for endpoint: PrinterEndpoint) async throws -> DeviceReport {
        do {
            return try await primary.report(for: endpoint)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return try await fallback.report(for: endpoint)
        }
    }
}
