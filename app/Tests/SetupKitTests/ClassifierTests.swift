import Testing
import KyoCore
@testable import SetupKit

@Suite struct ClassifierTests {
    let filter = "*cupsFilter: \"application/vnd.cups-raster 50 \(QueueClassifier.filterPath)\""

    func queue(_ name: String, _ uri: String, ppd: String = "", temporary: Bool = false) -> RawQueue {
        RawQueue(name: name, deviceURI: uri, isShared: false, isTemporary: temporary, ppdText: ppd)
    }

    @Test func ours() {
        #expect(QueueClassifier.classify(queue("Kyocera_FS_1120D", "socket://card-example.local:9100", ppd: filter)) == .ours)
        #expect(QueueClassifier.classify(queue("Kyocera_FS_1120D", "socket://192.0.2.10:9100", ppd: filter)) == .ours)
    }

    @Test func legacyShare() {
        let uri = "ipp://host-example.local/printers/Kyocera_FS_1120D"
        #expect(QueueClassifier.classify(queue("Kyocera_FS_1120D", uri)) == .legacyShare)
        #expect(QueueClassifier.classify(queue("Kyocera_FS_1120D", "ipp://host-example.local:631/printers/Kyocera_FS_1120D")) == .legacyShare)
        #expect(QueueClassifier.classify(queue("Other", "ipp://host-example.local/printers/Other")) == nil)
    }

    @Test func legacyUSB() {
        #expect(QueueClassifier.classify(queue("Kyocera_FS_1120D", "usb://Kyocera/FS-1120D?serial=EXAMPLE123")) == .legacyUSB)
        #expect(QueueClassifier.classify(queue("Other", "usb://Example/Other?serial=EXAMPLE456")) == nil)
    }

    @Test func duplicates() {
        #expect(QueueClassifier.classify(queue("Copy", "dnssd://FS-1120D%20%40%20card-example._printer._tcp.local/")) == .duplicate)
        #expect(QueueClassifier.classify(queue("Copy", "ipp://card-example.local:631/ipp/print"), cardHost: "card-example.local") == .duplicate)
        #expect(QueueClassifier.classify(queue("Copy", "lpd://192.0.2.10/queue"), cardHost: "192.0.2.10") == .duplicate)
        #expect(QueueClassifier.classify(queue("Copy", "socket://card-example.local:9100", ppd: "*NickName: \"x\""), cardHost: "card-example.local") == .duplicate)
        #expect(QueueClassifier.classify(queue("Copy", "ipp://card-example.local:631/ipp/print")) == nil)
    }

    @Test func temporaryQueuesAreIgnored() {
        #expect(QueueClassifier.classify(queue("Temp", "dnssd://FS-1120D._printer._tcp.local/", temporary: true)) == nil)
        #expect(QueueClassifier.classify(queue("Temp", "socket://card-example.local:9100", ppd: filter, temporary: true)) == nil)
    }

    @Test func classifyAllSortsAndFilters() {
        let result = QueueClassifier.classifyAll([
            queue("Z", "dnssd://FS-1120D._printer._tcp.local/"),
            queue("A", "usb://Kyocera/FS-1120D"),
            queue("M", "usb://Other/Printer"),
        ])
        #expect(result.map(\.queue.name) == ["A", "Z"])
        #expect(result.map(\.kind) == [.legacyUSB, .duplicate])
    }
}
