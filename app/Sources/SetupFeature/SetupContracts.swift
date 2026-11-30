import Foundation
import KyoCore

public enum QueueKind: String, Codable, Sendable, Equatable {
    case ours, legacyShare, legacyUSB, duplicate
}

public struct ClassifiedQueue: Sendable, Equatable, Identifiable {
    public var queue: RawQueue
    public var kind: QueueKind
    public var id: String { queue.name }

    public init(queue: RawQueue, kind: QueueKind) {
        self.queue = queue
        self.kind = kind
    }
}

public struct SetupInspection: Sendable, Equatable {
    public var queues: [ClassifiedQueue]
    public var receipt: SetupReceipt?

    public init(queues: [ClassifiedQueue] = [], receipt: SetupReceipt? = nil) {
        self.queues = queues
        self.receipt = receipt
    }
}

public enum SetupFailureReason: Sendable, Equatable {
    case activeJobs
    case notInstalledLocation
    case invalidInput
    case queueMissing
    case signatureInvalid
    case notDuplicate
    case unknown
}

public enum SetupResult: Sendable, Equatable {
    case completed
    case cancelled
    case failed(SetupFailureReason)
}

public enum SetupOutcome: Sendable, Equatable {
    case completed
    case cancelled
}

public protocol SetupInspecting: Sendable {
    func inspect() async throws -> SetupInspection
}

public protocol SetupRunning: Sendable {
    func run(_ plan: SetupPlan) async throws -> SetupResult
}

public protocol SetupSleeper: Sendable {
    func sleep(seconds: Double) async throws
}

public struct SystemSetupSleeper: SetupSleeper {
    public init() {}

    public func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

public struct SetupDependencies: Sendable {
    public var inspector: any SetupInspecting
    public var runner: any SetupRunning
    public var discovery: any PrinterDiscovery
    public var sleeper: any SetupSleeper
    public var discoveryTimeout: Double

    public init(inspector: any SetupInspecting, runner: any SetupRunning, discovery: any PrinterDiscovery,
                sleeper: any SetupSleeper = SystemSetupSleeper(), discoveryTimeout: Double = 4) {
        self.inspector = inspector
        self.runner = runner
        self.discovery = discovery
        self.sleeper = sleeper
        self.discoveryTimeout = discoveryTimeout
    }
}
