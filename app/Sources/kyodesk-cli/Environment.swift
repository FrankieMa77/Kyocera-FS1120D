import DiscoveryKit
import Foundation
import IPPKit
import KyoCore
import KyoPJLKit
import PrintPrepKit
import SetupKit
import SNMPKit

struct CLIEnvironment: Sendable {
    var snmp: any DeviceStatusSource
    var pjl: any DeviceStatusSource
    var settings: any DeviceSettingsService
    var discovery: any PrinterDiscovery
    var queue: any LocalQueueService
    var queues: any QueueSource
    var preparer: any PrintPreparer
    var receipts: any ReceiptStore
    var userName: String
    var discoveryTimeout: Duration
    var bundleVersion: @Sendable (String) -> String?

    static func live() -> CLIEnvironment {
        let client = LocalQueueClient()
        return CLIEnvironment(
            snmp: SNMPStatusSource(), pjl: PJLStatusSource(), settings: PJLSettingsService(),
            discovery: BonjourPrinterDiscovery(), queue: client, queues: client, preparer: DocumentPreparer(),
            receipts: FileReceiptStore(), userName: NSUserName(), discoveryTimeout: .seconds(4),
            bundleVersion: { app in
                let url = URL(fileURLWithPath: app).appendingPathComponent("Contents/Resources/setup/version")
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            })
    }
}
