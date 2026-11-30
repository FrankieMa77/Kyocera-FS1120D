import Foundation
import KyoCore
@testable import PrinterFeature

final class TestClock: PrinterClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var sleepLog: [Double] = []
    private var hook: (@Sendable (Int) async -> Void)?

    init(start: Date = Date(timeIntervalSince1970: 1_000_000), onSleep: (@Sendable (Int) async -> Void)? = nil) {
        current = start
        hook = onSleep
    }

    var sleeps: [Double] { lock.withLock { sleepLog } }

    func now() -> Date { lock.withLock { current } }

    func advance(_ seconds: Double) { lock.withLock { current = current.addingTimeInterval(seconds) } }

    func sleep(seconds: Double) async throws {
        if seconds == PrinterTimings().discoveryTimeout {
            try await Task.sleep(for: .seconds(100))
            return
        }
        let count = lock.withLock { () -> Int in
            sleepLog.append(seconds)
            current = current.addingTimeInterval(seconds)
            return sleepLog.count
        }
        await hook?(count)
    }
}

let cardEndpoint = PrinterEndpoint(host: "card-example.local")
let otherEndpoint = PrinterEndpoint(host: "192.0.2.10")

func makeAttributes(uri: String = "socket://card-example.local:9100") -> PrinterAttributes {
    PrinterAttributes(name: PrinterEndpoint.defaultQueueName, deviceURI: uri, state: .idle)
}

func makeReport(_ condition: DeviceCondition = .ready) -> DeviceReport {
    DeviceReport(condition: condition, pages: 1200, tonerPercent: 81, wasteBox: .ok,
                 trays: [TrayStatus(name: "Cassette", capacity: 250, level: -3), TrayStatus(name: "MP", capacity: 50, level: 0)],
                 displayText: "Ready")
}

struct Rig {
    let status: FakeDeviceStatusSource
    let settings: FakeDeviceSettingsService
    let queue: FakeLocalQueueService
    let dependencies: PrinterDependencies
}

func makeRig(report: Result<DeviceReport, PrinterFailure> = .success(makeReport()), jobs: [PrintJob] = [],
             attributes: PrinterAttributes = makeAttributes(), discovery: [[PrinterEndpoint]] = [[cardEndpoint]],
             settings: [String: String] = ["ECOPRINT": "OFF", "POWERSAVE": "ON", "POWERSAVETIME": "30"],
             pages: Int = 3) -> Rig {
    _ = TestStrings.installed
    let status = FakeDeviceStatusSource(result: report)
    let settingsService = FakeDeviceSettingsService(values: settings)
    let queue = FakeLocalQueueService(attributes: attributes, jobs: jobs)
    let dependencies = PrinterDependencies(
        status: status, settings: settingsService, discovery: FakePrinterDiscovery(batches: discovery), queue: queue,
        queues: FakeQueueSource(), preparer: FakePrintPreparer(pageCount: pages), userName: "tester"
    )
    return Rig(status: status, settings: settingsService, queue: queue, dependencies: dependencies)
}

func ownJob(_ id: Int, _ state: JobState = .processing) -> PrintJob {
    PrintJob(id: id, name: "doc\(id)", user: "tester", state: state)
}

func foreignJob(_ id: Int, _ state: JobState = .processing) -> PrintJob {
    PrintJob(id: id, name: "other\(id)", user: "someone", state: state)
}

enum TestStrings {
    static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundleURL = FileManager.default.temporaryDirectory.appending(path: "kyodesk-Printer-\(UUID().uuidString).bundle")
        let lproj = bundleURL.appending(path: "en.lproj")
        try? FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: root.appending(path: "AppResources/Printer.xcstrings")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = object["strings"] as? [String: [String: Any]] else { return }
        var text = ""
        for (key, entry) in strings {
            guard let localizations = entry["localizations"] as? [String: [String: Any]],
                  let unit = localizations["en"]?["stringUnit"] as? [String: String], let value = unit["value"] else { continue }
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            text += "\"\(key)\" = \"\(escaped)\";\n"
        }
        try? text.write(to: lproj.appending(path: "Printer.strings"), atomically: true, encoding: .utf8)
        if let bundle = Bundle(path: bundleURL.path) { PrinterText.bundle = bundle }
    }()
}
