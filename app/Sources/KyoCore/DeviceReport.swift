import Foundation

public enum DeviceCondition: Codable, Sendable, Equatable, Hashable {
    case ready
    case sleeping
    case printing
    case paperOut
    case jam
    case coverOpen
    case tonerLow
    case tonerEmpty
    case offline
    case unknown(raw: String)

    public var isError: Bool {
        switch self {
        case .paperOut, .jam, .coverOpen, .tonerEmpty, .offline: true
        case .ready, .sleeping, .printing, .tonerLow, .unknown: false
        }
    }

    public var isIdle: Bool {
        switch self {
        case .ready, .sleeping: true
        default: false
        }
    }
}

public enum DeviceSource: String, Codable, Sendable, Equatable {
    case snmp, pjl
}

public enum WasteBoxState: String, Codable, Sendable, Equatable {
    case ok, nearFull, full, unknown

    public static func state(level: Int, max: Int) -> WasteBoxState {
        if level == -3 { return .ok }
        guard level >= 0, max > 0 else { return .unknown }
        if level >= max { return .full }
        return level * 10 >= max * 9 ? .nearFull : .ok
    }
}

public enum TrayFill: Sendable, Equatable {
    case empty
    case some
    case percent(Int)
    case unknown
}

public struct TrayStatus: Codable, Sendable, Equatable {
    public var name: String
    public var capacity: Int
    public var level: Int

    public init(name: String, capacity: Int, level: Int) {
        self.name = name
        self.capacity = capacity
        self.level = level
    }

    public var fill: TrayFill {
        switch level {
        case 0: .empty
        case -3: .some
        case let value where value > 0:
            capacity > 0 ? .percent(min(100, (value * 100 + capacity / 2) / capacity)) : .some
        default: .unknown
        }
    }

    public var hasPaper: Bool? {
        switch fill {
        case .empty: false
        case .some, .percent: true
        case .unknown: nil
        }
    }
}

public struct DeviceAlert: Codable, Sendable, Equatable {
    public var code: Int
    public var text: String?

    public init(code: Int, text: String? = nil) {
        self.code = code
        self.text = text
    }
}

public struct DeviceReport: Codable, Sendable, Equatable {
    public var condition: DeviceCondition
    public var source: DeviceSource
    public var pages: Int?
    public var tonerPercent: Int?
    public var wasteBox: WasteBoxState
    public var trays: [TrayStatus]
    public var displayText: String?
    public var alerts: [DeviceAlert]
    public var checkedAt: Date?

    public init(condition: DeviceCondition, source: DeviceSource = .snmp, pages: Int? = nil, tonerPercent: Int? = nil,
                wasteBox: WasteBoxState = .unknown, trays: [TrayStatus] = [], displayText: String? = nil,
                alerts: [DeviceAlert] = [], checkedAt: Date? = nil) {
        self.condition = condition
        self.source = source
        self.pages = pages
        self.tonerPercent = tonerPercent
        self.wasteBox = wasteBox
        self.trays = trays
        self.displayText = displayText
        self.alerts = alerts
        self.checkedAt = checkedAt
    }

    public static func tonerPercent(level: Int, max: Int) -> Int? {
        guard max > 0, level >= 0 else { return nil }
        return Swift.min(100, (level * 100 + max / 2) / max)
    }

    public var emptyTrays: [TrayStatus] { trays.filter { $0.hasPaper == false } }
    public var needsAttention: Bool { condition.isError || wasteBox == .full }
}
