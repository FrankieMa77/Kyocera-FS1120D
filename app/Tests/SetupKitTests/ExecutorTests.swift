import Foundation
import Testing
import KyoCore
@testable import SetupKit

actor RecordingRunner: PrivilegedRunner {
    var sources: [String] = []
    var failure: PrivilegedFailure?

    init(failure: PrivilegedFailure? = nil) { self.failure = failure }

    func run(source: String) async throws -> String {
        sources.append(source)
        if let failure { throw failure }
        return ""
    }
}

@Suite struct ExecutorTests {
    let uri = "socket://card-example.local:9100"

    @Test func literalEscapes() {
        #expect(AppleScriptSource.literal("a\"b\\c\nd\re\tf") == "\"a\\\"b\\\\c\\nd\\re\\tf\"")
    }

    @Test func argumentsPerAction() {
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .create, deviceURI: uri)) == ["install", "Kyocera_FS_1120D", uri, "default"])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .switch, deviceURI: uri, makeDefault: false)) == ["install", "Kyocera_FS_1120D", uri])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .repair, deviceURI: uri)).first == "install")
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .update, deviceURI: uri)).first == "install")
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .uninstall)) == ["uninstall"])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .removeDuplicate, queueName: "Copy_2")) == ["remove", "Copy_2"])
    }

    @Test func scriptSourceQuotesEverything() {
        let source = AppleScriptSource.make(scriptPath: "/Applications/Kyo Desk.app/setup.sh",
                                            plan: SetupPlan(action: .create, deviceURI: uri), prompt: "Set up \"Kyo\"")
        #expect(source.hasPrefix("do shell script \"/bin/sh \" & quoted form of \"/Applications/Kyo Desk.app/setup.sh\""))
        #expect(source.contains("quoted form of \"\(uri)\""))
        #expect(source.hasSuffix("with administrator privileges"))
        #expect(source.contains("with prompt \"Set up \\\"Kyo\\\"\""))
    }

    @Test func runCompletes() async throws {
        let runner = RecordingRunner()
        let executor = SetupExecutor(runner: runner, scriptPath: "/x/setup.sh", prompt: "p")
        let result = try await executor.run(SetupPlan(action: .create, deviceURI: uri))
        #expect(result == .completed)
        #expect(await runner.sources.count == 1)
    }

    @Test func hostilePlansNeverReachTheRunner() async {
        let runner = RecordingRunner()
        let executor = SetupExecutor(runner: runner, scriptPath: "/x/setup.sh", prompt: "p")
        for plan in [SetupPlan(action: .create, queueName: "a;b", deviceURI: uri),
                     SetupPlan(action: .create, queueName: "", deviceURI: uri),
                     SetupPlan(action: .create, deviceURI: "socket://example.com:9100"),
                     SetupPlan(action: .create, deviceURI: "socket://card-example.local:9101"),
                     SetupPlan(action: .create, deviceURI: "socket://card-example.local:09100"),
                     SetupPlan(action: .create, deviceURI: nil),
                     SetupPlan(action: .removeDuplicate, queueName: "$(id)")] {
            await #expect(throws: SetupError.self) { _ = try await executor.run(plan) }
        }
        #expect(await runner.sources.isEmpty)
    }

    @Test func cancelAndFailures() async throws {
        let plan = SetupPlan(action: .create, deviceURI: uri)
        let cancelled = SetupExecutor(runner: RecordingRunner(failure: PrivilegedFailure(number: -128, message: "")), scriptPath: "/x", prompt: "p")
        #expect(try await cancelled.run(plan) == .cancelled)
        for (code, reason) in [(12, SetupFailureReason.activeJobs), (13, .signatureInvalid), (14, .notDuplicate), (7, .installFailed), (6, .unsafePath)] {
            let failing = SetupExecutor(runner: RecordingRunner(failure: PrivilegedFailure(number: code, message: "m")), scriptPath: "/x", prompt: "p")
            #expect(try await failing.run(plan) == .failed(reason))
        }
        let unknown = SetupExecutor(runner: RecordingRunner(failure: PrivilegedFailure(number: 99, message: "boom")), scriptPath: "/x", prompt: "p")
        #expect(try await unknown.run(plan) == .failed(.unknown("boom")))
    }

    @Test func failureKeys() {
        #expect(SetupFailureReason.activeJobs.key == "error.activeJobs")
        #expect(SetupFailureReason.unknown("x").key == "error.unknown")
    }

    @Test func validation() {
        #expect(SetupValidation.isValidDeviceURI("socket://192.0.2.10:9100"))
        #expect(!SetupValidation.isValidDeviceURI("socket://192.0.2.10:9101"))
        #expect(!SetupValidation.isValidDeviceURI("socket://192.0.2.10:9100 "))
        #expect(SetupValidation.isValidQueueName("Kyocera_FS_1120D"))
        #expect(!SetupValidation.isValidQueueName("-x"))
        #expect(!SetupValidation.isValidQueueName(String(repeating: "a", count: 128)))
        #expect(SetupValidation.compareVersions("0.1.3", "0.2.0") == .orderedAscending)
        #expect(SetupValidation.compareVersions("0.2.0", "0.2") == .orderedSame)
        #expect(SetupValidation.compareVersions("1.0", "0.9.9") == .orderedDescending)
    }
}
