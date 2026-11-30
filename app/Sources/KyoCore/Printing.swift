import Foundation

public enum PrinterState: String, Codable, Sendable, Equatable {
    case idle, processing, stopped, unknown
}

public struct PrinterAttributes: Codable, Sendable, Equatable {
    public var name: String
    public var deviceURI: String
    public var state: PrinterState
    public var stateReasons: [String]
    public var isAccepting: Bool
    public var queuedJobCount: Int

    public init(name: String, deviceURI: String, state: PrinterState, stateReasons: [String] = [],
                isAccepting: Bool = true, queuedJobCount: Int = 0) {
        self.name = name
        self.deviceURI = deviceURI
        self.state = state
        self.stateReasons = stateReasons
        self.isAccepting = isAccepting
        self.queuedJobCount = queuedJobCount
    }
}

public enum JobFilter: String, Codable, Sendable, Equatable, CaseIterable {
    case active, completed, all
}

public enum JobState: String, Codable, Sendable, Equatable {
    case pending, held, processing, stopped, canceled, aborted, completed, unknown

    public var isActive: Bool {
        switch self {
        case .pending, .held, .processing, .stopped: true
        case .canceled, .aborted, .completed, .unknown: false
        }
    }
}

public struct PrintJob: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var name: String
    public var user: String
    public var state: JobState
    public var sheets: Int?
    public var impressions: Int?
    public var createdAt: Date?
    public var completedAt: Date?

    public init(id: Int, name: String, user: String, state: JobState, sheets: Int? = nil, impressions: Int? = nil,
                createdAt: Date? = nil, completedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.user = user
        self.state = state
        self.sheets = sheets
        self.impressions = impressions
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    public func isOwned(by userName: String) -> Bool { user == userName }
}

public struct RawQueue: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var deviceURI: String
    public var isShared: Bool
    public var isTemporary: Bool
    public var ppdText: String
    public var id: String { name }

    public init(name: String, deviceURI: String, isShared: Bool = false, isTemporary: Bool = false, ppdText: String = "") {
        self.name = name
        self.deviceURI = deviceURI
        self.isShared = isShared
        self.isTemporary = isTemporary
        self.ppdText = ppdText
    }
}

public enum PrinterFailure: Error, Sendable, Equatable {
    case unreachable
    case busy
    case refused(status: Int)
    case settingNotAllowed(String)
    case invalidValue(setting: String, value: String)
    case notOwner
}
