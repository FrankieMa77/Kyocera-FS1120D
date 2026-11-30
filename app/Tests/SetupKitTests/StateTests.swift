import Foundation
import Testing
import KyoCore
@testable import SetupKit

struct FixedReceipts: ReceiptStore {
    var receipt: SetupReceipt?
    func load() async -> SetupReceipt? { receipt }
}

@Suite struct StateTests {
    let endpoint = PrinterEndpoint(host: "card-example.local")
    let ours = "*cupsFilter: \"application/vnd.cups-raster 50 \(QueueClassifier.filterPath)\""

    func receipt(version: String = "0.2.0") -> SetupReceipt {
        SetupReceipt(queueName: "Kyocera_FS_1120D", created: true, backupPath: "/b", version: version)
    }

    func state(_ queues: [RawQueue], receipt: SetupReceipt? = nil, version: String = "0.2.0",
               endpoint: PrinterEndpoint? = nil) async throws -> SetupState {
        let inspector = SetupInspector(source: FakeQueueSource(queues: queues), receipts: FixedReceipts(receipt: receipt), bundledVersion: version)
        return try await inspector.inspect(endpoint: endpoint ?? self.endpoint)
    }

    @Test func nothingInstalledOffersCreate() async throws {
        let s = try await state([])
        #expect(s.offers() == [.create])
        let plan = try s.plan(.create)
        #expect(plan.deviceURI == "socket://card-example.local:9100")
        #expect(plan.queueName == "Kyocera_FS_1120D" && plan.makeDefault)
    }

    @Test func legacyOffersSwitch() async throws {
        let share = RawQueue(name: "Kyocera_FS_1120D", deviceURI: "ipp://host-example.local/printers/Kyocera_FS_1120D")
        let usb = RawQueue(name: "Kyocera_FS_1120D", deviceURI: "usb://Kyocera/FS-1120D?serial=EXAMPLE123")
        for queue in [share, usb] {
            let s = try await state([queue])
            #expect(s.offers() == [.switch])
            #expect(try s.plan(.switch).action == .switch)
        }
    }

    @Test func oursIsCurrentOrNeedsRepairOrUpdate() async throws {
        let current = RawQueue(name: "Kyocera_FS_1120D", deviceURI: endpoint.deviceURI, ppdText: ours)
        #expect(try await state([current], receipt: receipt()).offers() == [.uninstall])
        #expect(try await state([current]).offers().isEmpty)
        #expect(try await state([current], receipt: receipt(version: "0.1.9")).offers() == [.update, .uninstall])
        let moved = RawQueue(name: "Kyocera_FS_1120D", deviceURI: "socket://other-example.local:9100", ppdText: ours)
        let s = try await state([moved], receipt: receipt())
        #expect(s.connectionDiffers)
        #expect(s.offers() == [.repair, .uninstall])
        #expect(try s.plan(.repair).deviceURI == endpoint.deviceURI)
    }

    @Test func duplicatesAreListedAndRemovable() async throws {
        let copy = RawQueue(name: "Kyocera_Copy", deviceURI: "dnssd://FS-1120D%20%40%20card-example._printer._tcp.local/")
        let temp = RawQueue(name: "Temp", deviceURI: "dnssd://FS-1120D._printer._tcp.local/", isTemporary: true)
        let s = try await state([copy, temp])
        #expect(s.duplicates.map(\.queue.name) == ["Kyocera_Copy"])
        #expect(s.offers() == [.create])
        let plan = try s.plan(.removeDuplicate, queueName: "Kyocera_Copy")
        #expect(plan.action == .removeDuplicate && plan.deviceURI == nil)
        #expect(throws: SetupError.self) { _ = try s.plan(.removeDuplicate, queueName: "Other") }
    }

    @Test func invalidQueueNamesAreDropped() async throws {
        let bad = RawQueue(name: "bad name", deviceURI: "usb://Kyocera/FS-1120D")
        #expect(try await state([bad]).queues.isEmpty)
    }

    @Test func planNeedsAnEndpoint() async throws {
        let inspector = SetupInspector(source: FakeQueueSource(), receipts: FixedReceipts(receipt: nil), bundledVersion: "0.2.0")
        let s = try await inspector.inspect(endpoint: nil)
        #expect(throws: SetupError.self) { _ = try s.plan(.create) }
        #expect(try s.plan(.create, deviceURI: "socket://192.0.2.10:9100").deviceURI == "socket://192.0.2.10:9100")
        #expect(try s.plan(.uninstall).deviceURI == nil)
    }

    @Test func receiptDecodesFromScriptFormat() async throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        <key>version</key><string>0.2.0</string>
        <key>queueName</key><string>Kyocera_FS_1120D</string>
        <key>created</key><false/>
        <key>backupPath</key><string>/Library/Application Support/KyoDesk/backup</string>
        <key>previousURI</key><string>ipp://host-example.local/printers/Kyocera_FS_1120D</string>
        <key>previousShared</key><false/>
        <key>previousErrorPolicy</key><string>stop-printer</string>
        </dict>
        </plist>
        """
        let path = NSTemporaryDirectory() + "kyo-receipt-\(UUID().uuidString).plist"
        try xml.write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let loaded = await FileReceiptStore(path: path).load()
        #expect(loaded == SetupReceipt(queueName: "Kyocera_FS_1120D", created: false,
                                       previousURI: "ipp://host-example.local/printers/Kyocera_FS_1120D",
                                       previousShared: false, previousErrorPolicy: "stop-printer",
                                       backupPath: "/Library/Application Support/KyoDesk/backup", version: "0.2.0"))
        #expect(await FileReceiptStore(path: path + ".missing").load() == nil)
    }
}
