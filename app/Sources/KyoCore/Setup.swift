import Foundation

public enum SetupAction: String, Codable, Sendable, Equatable, CaseIterable {
    case create, `switch`, update, repair, removeDuplicate, uninstall
}

public struct SetupPlan: Codable, Sendable, Equatable {
    public var action: SetupAction
    public var queueName: String
    public var deviceURI: String?
    public var makeDefault: Bool

    public init(action: SetupAction, queueName: String = PrinterEndpoint.defaultQueueName, deviceURI: String? = nil,
                makeDefault: Bool = true) {
        self.action = action
        self.queueName = queueName
        self.deviceURI = deviceURI
        self.makeDefault = makeDefault
    }

    public var requiresURI: Bool { action != .uninstall && action != .removeDuplicate }

    public var isValid: Bool {
        guard !queueName.isEmpty else { return false }
        guard requiresURI else { return true }
        guard let deviceURI else { return false }
        return PrinterEndpoint(deviceURI: deviceURI) != nil
    }
}

public struct SetupReceipt: Codable, Sendable, Equatable {
    public var queueName: String
    public var created: Bool
    public var previousURI: String?
    public var previousShared: Bool?
    public var previousErrorPolicy: String?
    public var backupPath: String
    public var version: String

    public init(queueName: String, created: Bool, previousURI: String? = nil, previousShared: Bool? = nil,
                previousErrorPolicy: String? = nil, backupPath: String, version: String) {
        self.queueName = queueName
        self.created = created
        self.previousURI = previousURI
        self.previousShared = previousShared
        self.previousErrorPolicy = previousErrorPolicy
        self.backupPath = backupPath
        self.version = version
    }
}
