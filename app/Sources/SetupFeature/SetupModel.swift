import Foundation
import KyoCore
import Observation

public enum DiscoveryState: Equatable, Sendable {
    case searching
    case found(PrinterEndpoint)
    case notFound
}

@MainActor
@Observable
public final class SetupModel {
    public enum Phase: Equatable, Sendable {
        case loading
        case ready
        case confirming(SetupPlan)
        case working
        case finished(SetupAction)
        case failed(SetupFailureReason)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var inspection = SetupInspection()
    public private(set) var discovery: DiscoveryState = .searching
    public var makeDefault = true
    public var manualHost = ""
    public private(set) var manualEndpoint: PrinterEndpoint?

    private let dependencies: SetupDependencies
    private let onFinish: @MainActor (SetupOutcome) -> Void
    private var reported = false

    public init(dependencies: SetupDependencies, onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) {
        self.dependencies = dependencies
        self.onFinish = onFinish
    }

    public var endpoint: PrinterEndpoint? {
        if let manualEndpoint { return manualEndpoint }
        if case .found(let endpoint) = discovery { return endpoint }
        return nil
    }

    public var manualHostIsInvalid: Bool {
        let text = manualHost.trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && PrinterEndpoint(host: text).isValid == false
    }

    public var showsLocalNetworkHint: Bool { discovery == .notFound && manualEndpoint == nil }

    public var primaryQueue: ClassifiedQueue? {
        inspection.queues.first { $0.kind == .ours }
            ?? inspection.queues.first { $0.kind == .legacyShare || $0.kind == .legacyUSB }
    }

    public var duplicates: [ClassifiedQueue] { inspection.queues.filter { $0.kind == .duplicate } }

    public var canUndo: Bool { inspection.receipt != nil }

    public var primaryAction: SetupAction? {
        guard let primary = primaryQueue else { return .create }
        switch primary.kind {
        case .ours:
            guard let endpoint else { return nil }
            return PrinterEndpoint(deviceURI: primary.queue.deviceURI) == endpoint ? nil : .repair
        case .legacyShare, .legacyUSB:
            return .switch
        case .duplicate:
            return nil
        }
    }

    var summaryKey: SKey {
        guard let primary = primaryQueue else { return .summaryNone }
        switch primary.kind {
        case .ours: return primaryAction == .repair ? .summaryRepair : .summaryOurs
        case .legacyShare: return .summaryLegacyShare
        case .legacyUSB: return .summaryLegacyUSB
        case .duplicate: return .summaryNone
        }
    }

    public var queueName: String { primaryQueue?.queue.name ?? PrinterEndpoint.defaultQueueName }

    public func plan(for action: SetupAction, queue: String? = nil) -> SetupPlan? {
        let plan: SetupPlan
        switch action {
        case .uninstall:
            plan = SetupPlan(action: .uninstall, queueName: inspection.receipt?.queueName ?? queueName, makeDefault: false)
        case .removeDuplicate:
            guard let queue else { return nil }
            plan = SetupPlan(action: .removeDuplicate, queueName: queue, makeDefault: false)
        case .create, .switch, .update, .repair:
            guard let endpoint else { return nil }
            plan = SetupPlan(action: action, queueName: queue ?? queueName, deviceURI: endpoint.deviceURI, makeDefault: makeDefault)
        }
        return plan.isValid ? plan : nil
    }

    public func load() async {
        phase = .loading
        discovery = .searching
        async let found = findPrinter()
        do {
            inspection = try await dependencies.inspector.inspect()
            phase = .ready
        } catch {
            phase = .failed(.unknown)
        }
        discovery = await found
    }

    public func searchAgain() async {
        discovery = .searching
        discovery = await findPrinter()
    }

    private func findPrinter() async -> DiscoveryState {
        let source = dependencies.discovery
        let sleeper = dependencies.sleeper
        let timeout = dependencies.discoveryTimeout
        let batch: [PrinterEndpoint]? = await withTaskGroup(of: [PrinterEndpoint]?.self) { group in
            group.addTask {
                for await batch in source.endpoints() where !batch.isEmpty { return batch }
                return nil
            }
            group.addTask {
                try? await sleeper.sleep(seconds: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let endpoint = batch?.first else { return .notFound }
        return .found(endpoint)
    }

    public func useManualHost() {
        let text = manualHost.trimmingCharacters(in: .whitespaces)
        let candidate = PrinterEndpoint(host: text)
        manualEndpoint = candidate.isValid ? candidate : nil
    }

    public func request(_ action: SetupAction, queue: String? = nil) async {
        guard phase == .ready, let plan = plan(for: action, queue: queue) else { return }
        switch action {
        case .switch, .removeDuplicate, .uninstall:
            phase = .confirming(plan)
        case .create, .repair, .update:
            await perform(plan)
        }
    }

    public func confirm() async {
        guard case .confirming(let plan) = phase else { return }
        await perform(plan)
    }

    public func cancelConfirmation() {
        guard case .confirming = phase else { return }
        phase = .ready
    }

    private func perform(_ plan: SetupPlan) async {
        phase = .working
        do {
            switch try await dependencies.runner.run(plan) {
            case .completed:
                if let refreshed = try? await dependencies.inspector.inspect() { inspection = refreshed }
                phase = .finished(plan.action)
            case .cancelled:
                phase = .ready
            case .failed(let reason):
                phase = .failed(reason)
            }
        } catch {
            phase = .failed(.unknown)
        }
    }

    public func dismiss() {
        guard !reported else { return }
        reported = true
        onFinish(.cancelled)
    }

    public func close() {
        guard !reported else { return }
        reported = true
        onFinish(.completed)
    }
}
