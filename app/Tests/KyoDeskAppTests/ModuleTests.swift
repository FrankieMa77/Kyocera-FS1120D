import Foundation
import KyoCore
import SetupFeature
import SetupKit
import Testing
@testable import KyoDeskApp

private let card = PrinterEndpoint(host: "card-example.local")

private struct RecordingRunner: PrivilegedRunner {
    var failure: PrivilegedFailure?
    var sources: LockedBox<[String]>

    func run(source: String) async throws -> String {
        sources.append(source)
        if let failure { throw failure }
        return ""
    }
}

private final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    var current: Value { lock.withLock { value } }
}

extension LockedBox where Value == [String] {
    func append(_ item: String) { lock.withLock { value.append(item) } }
}

private struct NoReceipt: ReceiptStore {
    func load() async -> SetupReceipt? { nil }
}

private func executor(_ runner: RecordingRunner) -> SetupKit.SetupExecutor {
    SetupKit.SetupExecutor(runner: runner, scriptPath: "/Applications/Kyo Desk.app/Contents/Resources/setup/setup.sh", prompt: "p")
}

@Suite struct CompositionTests {
    @Test func composesLiveDependencies() {
        #expect(Composition.makeDependencies(userName: "user").userName == "user")
    }

    @Test func commonTextFallsBackToKey() {
        #expect(CommonText.string("missing.key") == "missing.key")
    }
}

@Suite struct SetupLocationTests {
    @Test func applicationsOnly() {
        #expect(SetupLocation.isInstalled(bundleURL: URL(fileURLWithPath: "/Applications/Kyo Desk.app")))
        #expect(!SetupLocation.isInstalled(bundleURL: URL(fileURLWithPath: "/Volumes/Kyo Desk/Kyo Desk.app")))
        #expect(!SetupLocation.isInstalled(bundleURL: URL(fileURLWithPath: "/tmp/build/Kyo Desk.app")))
        #expect(!SetupLocation.isInstalled(bundleURL: URL(fileURLWithPath: "/Applications/Utilities/Kyo Desk.app")))
    }

    @Test func scriptPath() {
        let url = URL(fileURLWithPath: "/Applications/Kyo Desk.app")
        #expect(SetupLocation.scriptPath(bundleURL: url) == "/Applications/Kyo Desk.app/Contents/Resources/setup/setup.sh")
    }

    @Test func versionFileIsRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("Contents/Resources/setup")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "1.2.3\n".write(to: dir.appendingPathComponent("version"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SetupLocation.bundledVersion(bundleURL: root) == "1.2.3")
        #expect(SetupLocation.bundledVersion(bundleURL: root.appendingPathComponent("none")) == "0")
    }
}

@Suite struct SetupRunnerAdapterTests {
    private let plan = SetupPlan(action: .create, deviceURI: card.deviceURI)

    @Test func refusesOutsideApplicationsWithoutRunning() async throws {
        let sources = LockedBox<[String]>([])
        let adapter = SetupRunnerAdapter(executor: executor(RecordingRunner(sources: sources)),
                                         bundleURL: URL(fileURLWithPath: "/Volumes/Kyo Desk/Kyo Desk.app"), userDefault: RecordingDefaultPrinter())
        #expect(try await adapter.run(plan) == .failed(.notInstalledLocation))
        #expect(sources.current.isEmpty)
    }

    @Test func runsInsideApplications() async throws {
        let sources = LockedBox<[String]>([])
        let defaults = RecordingDefaultPrinter()
        let adapter = SetupRunnerAdapter(executor: executor(RecordingRunner(sources: sources)),
                                         bundleURL: URL(fileURLWithPath: "/Applications/Kyo Desk.app"), userDefault: defaults)
        #expect(try await adapter.run(plan) == .completed)
        #expect(defaults.queues.current == [plan.queueName])
        #expect(sources.current.count == 1)
        #expect(sources.current[0].contains("administrator privileges"))
    }

    @Test func mapsCancelAndFailures() async throws {
        let url = URL(fileURLWithPath: "/Applications/Kyo Desk.app")
        let cancel = SetupRunnerAdapter(
            executor: executor(RecordingRunner(failure: PrivilegedFailure(number: -128, message: ""), sources: LockedBox([]))), bundleURL: url, userDefault: RecordingDefaultPrinter())
        #expect(try await cancel.run(plan) == .cancelled)
        let jobs = SetupRunnerAdapter(
            executor: executor(RecordingRunner(failure: PrivilegedFailure(number: 12, message: ""), sources: LockedBox([]))), bundleURL: url, userDefault: RecordingDefaultPrinter())
        #expect(try await jobs.run(plan) == .failed(.activeJobs))
        let invalid = SetupRunnerAdapter(executor: executor(RecordingRunner(sources: LockedBox([]))), bundleURL: url, userDefault: RecordingDefaultPrinter())
        #expect(try await invalid.run(SetupPlan(action: .create, queueName: "bad name", deviceURI: card.deviceURI)) == .failed(.invalidInput))
    }

    @Test func userDefaultOnlyAfterSuccessWhenAsked() async throws {
        let url = URL(fileURLWithPath: "/Applications/Kyo Desk.app")
        let defaults = RecordingDefaultPrinter()
        let quiet = SetupRunnerAdapter(executor: executor(RecordingRunner(sources: LockedBox([]))), bundleURL: url, userDefault: defaults)
        #expect(try await quiet.run(SetupPlan(action: .create, deviceURI: card.deviceURI, makeDefault: false)) == .completed)
        #expect(try await quiet.run(SetupPlan(action: .uninstall)) == .completed)
        let failing = SetupRunnerAdapter(
            executor: executor(RecordingRunner(failure: PrivilegedFailure(number: 12, message: ""), sources: LockedBox([]))),
            bundleURL: url, userDefault: defaults)
        #expect(try await failing.run(plan) == .failed(.activeJobs))
        #expect(defaults.queues.current.isEmpty)
    }

    @Test func reasonMappingIsTotal() {
        let cases: [(SetupKit.SetupFailureReason, SetupFeature.SetupFailureReason)] = [
            (.usage, .invalidInput), (.invalidQueueName, .invalidInput), (.invalidDeviceURI, .invalidInput),
            (.unsafePath, .invalidInput), (.queueMissing, .queueMissing), (.installFailed, .unknown),
            (.payloadMissing, .unknown), (.notInstalled, .unknown), (.otherQueueInstalled, .unknown),
            (.backupMissing, .unknown), (.activeJobs, .activeJobs), (.signatureInvalid, .signatureInvalid),
            (.notDuplicate, .notDuplicate), (.unknown("x"), .unknown),
        ]
        for (input, expected) in cases { #expect(SetupRunnerAdapter.reason(input) == expected) }
    }
}

@Suite struct SetupInspectorAdapterTests {
    @Test func classifiesAndUsesDiscoveredHost() async throws {
        let queues = FakeQueueSource(queues: [
            RawQueue(name: "Kyocera_FS_1120D", deviceURI: "ipp://other-example.local:631/printers/Kyocera_FS_1120D"),
            RawQueue(name: "Added", deviceURI: "dnssd://FS-1120D@card-example._pdl-datastream._tcp.local/"),
        ])
        let inspector = SetupInspector(source: queues, receipts: NoReceipt(), bundledVersion: "0.2.0")
        let adapter = SetupInspectorAdapter(inspector: inspector, discovery: FakePrinterDiscovery(batches: [[card]]),
                                            timeout: .seconds(2))
        let result = try await adapter.inspect()
        #expect(result.queues.map(\.kind) == [.duplicate, .legacyShare])
        #expect(result.receipt == nil)
    }

    @Test func kindMappingIsTotal() {
        for kind in SetupKit.QueueKind.allCases {
            #expect(SetupInspectorAdapter.kind(kind).rawValue == kind.rawValue)
        }
    }
}

@Suite struct EndpointProbeTests {
    @Test func returnsFirstEndpoint() async {
        let found = await EndpointProbe.first(from: FakePrinterDiscovery(batches: [[], [card]]), timeout: .seconds(2))
        #expect(found == card)
    }

    @Test func nilWhenNothingFound() async {
        let found = await EndpointProbe.first(from: FakePrinterDiscovery(batches: []), timeout: .milliseconds(50))
        #expect(found == nil)
    }
}

@Suite struct FallbackStatusSourceTests {
    @Test func usesPrimaryWhenItWorks() async throws {
        let source = FallbackStatusSource(
            primary: FakeDeviceStatusSource(result: .success(DeviceReport(condition: .ready, source: .snmp))),
            fallback: FakeDeviceStatusSource(result: .success(DeviceReport(condition: .sleeping, source: .pjl))))
        #expect(try await source.report(for: card).source == .snmp)
    }

    @Test func fallsBackOnFailure() async throws {
        let source = FallbackStatusSource(
            primary: FakeDeviceStatusSource(result: .failure(.unreachable)),
            fallback: FakeDeviceStatusSource(result: .success(DeviceReport(condition: .sleeping, source: .pjl))))
        #expect(try await source.report(for: card).source == .pjl)
    }

    @Test func reportsFallbackFailure() async {
        let source = FallbackStatusSource(primary: FakeDeviceStatusSource(result: .failure(.unreachable)),
                                          fallback: FakeDeviceStatusSource(result: .failure(.busy)))
        await #expect(throws: PrinterFailure.busy) { try await source.report(for: card) }
    }
}

@MainActor
@Suite struct DropRouterTests {
    @Test func buffersUntilAttached() {
        let router = DropRouter()
        let url = URL(fileURLWithPath: "/tmp/a.pdf")
        router.route([url])
        #expect(router.pendingCount == 1)
        var received: [URL] = []
        router.attach { received = $0 }
        #expect(received == [url])
        #expect(router.pendingCount == 0)
        router.route([url])
        #expect(received.count == 1)
        router.route([])
        #expect(router.pendingCount == 0)
    }
}

private final class RecordingDefaultPrinter: UserDefaultPrinting, @unchecked Sendable {
    let queues = LockedBox<[String]>([])
    func makeDefault(queue: String) { queues.append(queue) }
}
