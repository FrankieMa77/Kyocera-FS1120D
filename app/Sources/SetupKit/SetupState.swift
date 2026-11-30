import Foundation
import KyoCore

public struct SetupState: Sendable, Equatable {
    public var queues: [ClassifiedQueue]
    public var receipt: SetupReceipt?
    public var bundledVersion: String
    public var endpoint: PrinterEndpoint?

    public init(queues: [ClassifiedQueue], receipt: SetupReceipt?, bundledVersion: String, endpoint: PrinterEndpoint?) {
        self.queues = queues
        self.receipt = receipt
        self.bundledVersion = bundledVersion
        self.endpoint = endpoint
    }

    public var duplicates: [ClassifiedQueue] { queues.filter { $0.kind == .duplicate } }

    public var primary: ClassifiedQueue? {
        let own = queues.filter { $0.kind != .duplicate }
        return own.first { $0.queue.name == PrinterEndpoint.defaultQueueName } ?? own.first
    }

    public var storedEndpoint: PrinterEndpoint? {
        primary.flatMap { PrinterEndpoint(deviceURI: $0.queue.deviceURI) }
    }

    public var updateAvailable: Bool {
        guard let receipt else { return false }
        return SetupValidation.compareVersions(receipt.version, bundledVersion) == .orderedAscending
    }

    public var connectionDiffers: Bool {
        guard let endpoint, let stored = storedEndpoint else { return false }
        return stored.host.lowercased() != endpoint.host.lowercased()
    }

    public func offers() -> [SetupAction] {
        guard let primary else { return [.create] }
        var actions: [SetupAction] = []
        switch primary.kind {
        case .legacyShare, .legacyUSB:
            actions.append(.switch)
        case .ours:
            if connectionDiffers { actions.append(.repair) }
            if updateAvailable { actions.append(.update) }
        case .duplicate:
            break
        }
        if receipt != nil { actions.append(.uninstall) }
        return actions
    }

    public func plan(_ action: SetupAction, queueName: String? = nil, deviceURI: String? = nil,
                     makeDefault: Bool = true) throws -> SetupPlan {
        let name: String
        switch action {
        case .create: name = PrinterEndpoint.defaultQueueName
        case .removeDuplicate: name = queueName ?? ""
        default: name = queueName ?? primary?.queue.name ?? receipt?.queueName ?? PrinterEndpoint.defaultQueueName
        }
        let uri = action.requiresURI ? (deviceURI ?? endpoint?.deviceURI) : nil
        let plan = SetupPlan(action: action, queueName: name, deviceURI: uri, makeDefault: makeDefault)
        try SetupValidation.validate(plan)
        if action == .removeDuplicate {
            guard duplicates.contains(where: { $0.queue.name == name }) else { throw SetupError.invalidQueueName(name) }
        }
        return plan
    }
}

public extension SetupAction {
    var requiresURI: Bool { self != .uninstall && self != .removeDuplicate }
}

public struct SetupInspector: Sendable {
    public var source: any QueueSource
    public var receipts: any ReceiptStore
    public var bundledVersion: String

    public init(source: any QueueSource, receipts: any ReceiptStore, bundledVersion: String) {
        self.source = source
        self.receipts = receipts
        self.bundledVersion = bundledVersion
    }

    public func inspect(endpoint: PrinterEndpoint?) async throws -> SetupState {
        let raw = try await source.rawQueues()
        let named = raw.filter { SetupValidation.isValidQueueName($0.name) }
        return SetupState(queues: QueueClassifier.classifyAll(named, cardHost: endpoint?.host),
                          receipt: await receipts.load(), bundledVersion: bundledVersion, endpoint: endpoint)
    }
}
