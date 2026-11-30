import Foundation
import KyoCore
import SetupFeature
import SetupKit

enum SetupLocation {
    static let applicationsPath = "/Applications"

    static func isInstalled(bundleURL: URL) -> Bool {
        let parent = bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        return parent == applicationsPath && bundleURL.pathExtension == "app"
    }

    static func scriptPath(bundleURL: URL) -> String {
        bundleURL.appendingPathComponent("Contents/Resources/setup/setup.sh").path
    }

    static func bundledVersion(bundleURL: URL) -> String {
        let url = bundleURL.appendingPathComponent("Contents/Resources/setup/version")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "0" : trimmed
    }
}

struct SetupInspectorAdapter: SetupFeature.SetupInspecting {
    let inspector: SetupKit.SetupInspector
    let discovery: any PrinterDiscovery
    let timeout: Duration

    func inspect() async throws -> SetupFeature.SetupInspection {
        let endpoint = await EndpointProbe.first(from: discovery, timeout: timeout)
        let state = try await inspector.inspect(endpoint: endpoint)
        return SetupFeature.SetupInspection(
            queues: state.queues.map { SetupFeature.ClassifiedQueue(queue: $0.queue, kind: Self.kind($0.kind)) },
            receipt: state.receipt)
    }

    static func kind(_ kind: SetupKit.QueueKind) -> SetupFeature.QueueKind {
        switch kind {
        case .ours: .ours
        case .legacyShare: .legacyShare
        case .legacyUSB: .legacyUSB
        case .duplicate: .duplicate
        }
    }
}

protocol UserDefaultPrinting: Sendable {
    func makeDefault(queue: String)
}

struct LiveUserDefaultPrinter: UserDefaultPrinting {
    func makeDefault(queue: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lpoptions")
        process.arguments = ["-d", queue]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
        let domain = "org.cups.PrintingPrefs" as CFString
        CFPreferencesSetAppValue("UseLastPrinter" as CFString, kCFBooleanFalse, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

struct SetupRunnerAdapter: SetupFeature.SetupRunning {
    let executor: SetupKit.SetupExecutor
    let bundleURL: URL
    let userDefault: any UserDefaultPrinting

    static let defaultingActions: Set<SetupAction> = [.create, .switch, .update, .repair]

    func run(_ plan: SetupPlan) async throws -> SetupFeature.SetupResult {
        guard SetupLocation.isInstalled(bundleURL: bundleURL) else { return .failed(.notInstalledLocation) }
        do {
            switch try await executor.run(plan) {
            case .completed:
                if plan.makeDefault && Self.defaultingActions.contains(plan.action) {
                    userDefault.makeDefault(queue: plan.queueName)
                }
                return .completed
            case .cancelled: return .cancelled
            case .failed(let reason): return .failed(Self.reason(reason))
            }
        } catch is SetupKit.SetupError {
            return .failed(.invalidInput)
        }
    }

    static func reason(_ reason: SetupKit.SetupFailureReason) -> SetupFeature.SetupFailureReason {
        switch reason {
        case .usage, .invalidQueueName, .invalidDeviceURI, .unsafePath: .invalidInput
        case .queueMissing: .queueMissing
        case .activeJobs: .activeJobs
        case .signatureInvalid: .signatureInvalid
        case .notDuplicate: .notDuplicate
        case .installFailed, .payloadMissing, .notInstalled, .otherQueueInstalled, .backupMissing, .unknown: .unknown
        }
    }
}
