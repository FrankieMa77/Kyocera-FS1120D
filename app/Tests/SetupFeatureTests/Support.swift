import Foundation
import KyoCore
@testable import SetupFeature

actor FakeInspector: SetupInspecting {
    var inspection: SetupInspection
    var failure = false
    private(set) var calls = 0

    init(_ inspection: SetupInspection = SetupInspection()) { self.inspection = inspection }

    func set(_ inspection: SetupInspection) { self.inspection = inspection }
    func setFailure(_ value: Bool) { failure = value }

    func inspect() async throws -> SetupInspection {
        calls += 1
        if failure { throw PrinterFailure.unreachable }
        return inspection
    }
}

actor FakeRunner: SetupRunning {
    var result: SetupResult = .completed
    var throwing = false
    private(set) var plans: [SetupPlan] = []

    func set(_ result: SetupResult) { self.result = result }
    func setThrowing(_ value: Bool) { throwing = value }

    func run(_ plan: SetupPlan) async throws -> SetupResult {
        plans.append(plan)
        if throwing { throw PrinterFailure.unreachable }
        return result
    }
}

struct HangingSleeper: SetupSleeper {
    func sleep(seconds: Double) async throws { try await Task.sleep(for: .seconds(100)) }
}

struct InstantSleeper: SetupSleeper {
    func sleep(seconds: Double) async throws {}
}

let card = PrinterEndpoint(host: "card-example.local")
let literal = PrinterEndpoint(host: "192.0.2.10")

func queue(_ name: String, _ uri: String, _ kind: QueueKind) -> ClassifiedQueue {
    ClassifiedQueue(queue: RawQueue(name: name, deviceURI: uri), kind: kind)
}

let receipt = SetupReceipt(queueName: "Kyocera_FS_1120D", created: true, backupPath: "/backup", version: "0.2.0")

@MainActor
func makeModel(_ inspection: SetupInspection = SetupInspection(), batches: [[PrinterEndpoint]] = [[card]],
               sleeper: any SetupSleeper = HangingSleeper(),
               onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) -> (SetupModel, FakeInspector, FakeRunner) {
    _ = TestStrings.installed
    let inspector = FakeInspector(inspection)
    let runner = FakeRunner()
    let dependencies = SetupDependencies(inspector: inspector, runner: runner, discovery: FakePrinterDiscovery(batches: batches),
                                         sleeper: sleeper)
    return (SetupModel(dependencies: dependencies, onFinish: onFinish), inspector, runner)
}

enum TestStrings {
    static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundleURL = FileManager.default.temporaryDirectory.appending(path: "kyodesk-Setup-\(UUID().uuidString).bundle")
        let lproj = bundleURL.appending(path: "en.lproj")
        try? FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: root.appending(path: "AppResources/Setup.xcstrings")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = object["strings"] as? [String: [String: Any]] else { return }
        var text = ""
        for (key, entry) in strings {
            guard let localizations = entry["localizations"] as? [String: [String: Any]],
                  let unit = localizations["en"]?["stringUnit"] as? [String: String], let value = unit["value"] else { continue }
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            text += "\"\(key)\" = \"\(escaped)\";\n"
        }
        try? text.write(to: lproj.appending(path: "Setup.strings"), atomically: true, encoding: .utf8)
        if let bundle = Bundle(path: bundleURL.path) { SetupText.bundle = bundle }
    }()
}
