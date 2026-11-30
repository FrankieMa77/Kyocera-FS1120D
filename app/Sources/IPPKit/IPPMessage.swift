import Foundation

public enum IPPError: Error, Sendable, Equatable {
    case truncated
    case oversized
    case malformed(String)
    case invalidRequest(String)
    case httpStatus(Int)
    case operationFailed(UInt16)
    case missingAttribute(String)
    case unreachable
    case timeout
}

public struct IPPDateTime: Sendable, Equatable {
    public var year: UInt16
    public var month: UInt8
    public var day: UInt8
    public var hour: UInt8
    public var minute: UInt8
    public var second: UInt8
    public var decisecond: UInt8
    public var directionFromUTC: UInt8
    public var hoursFromUTC: UInt8
    public var minutesFromUTC: UInt8

    public init(year: UInt16, month: UInt8, day: UInt8, hour: UInt8, minute: UInt8, second: UInt8, decisecond: UInt8 = 0,
                directionFromUTC: UInt8 = 0x2B, hoursFromUTC: UInt8 = 0, minutesFromUTC: UInt8 = 0) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.decisecond = decisecond
        self.directionFromUTC = directionFromUTC
        self.hoursFromUTC = hoursFromUTC
        self.minutesFromUTC = minutesFromUTC
    }
}

public enum IPPValue: Sendable, Equatable {
    case integer(Int32)
    case boolean(Bool)
    case enumeration(Int32)
    case keyword(String)
    case text(String)
    case name(String)
    case textWithLanguage(language: String, text: String)
    case nameWithLanguage(language: String, name: String)
    case uri(String)
    case uriScheme(String)
    case charset(String)
    case naturalLanguage(String)
    case mimeMediaType(String)
    case resolution(cross: Int32, feed: Int32, units: Int8)
    case rangeOfInteger(lower: Int32, upper: Int32)
    case dateTime(IPPDateTime)
    case octetString(Data)
    case collection([IPPAttribute])
    case noValue
    case unknown
    case unsupported
    case other(tag: UInt8, data: Data)

    public var intValue: Int? {
        switch self {
        case .integer(let value), .enumeration(let value): return Int(value)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .boolean(let value) = self { return value }
        return nil
    }

    public var stringValue: String? {
        switch self {
        case .keyword(let value), .text(let value), .name(let value), .uri(let value), .uriScheme(let value),
             .charset(let value), .naturalLanguage(let value), .mimeMediaType(let value):
            return value
        case .textWithLanguage(_, let text): return text
        case .nameWithLanguage(_, let name): return name
        default: return nil
        }
    }
}

public struct IPPAttribute: Sendable, Equatable {
    public var name: String
    public var values: [IPPValue]

    public init(_ name: String, _ values: [IPPValue]) {
        self.name = name
        self.values = values
    }

    public init(_ name: String, _ value: IPPValue) {
        self.name = name
        self.values = [value]
    }

    public var first: IPPValue? { values.first }
    public var strings: [String] { values.compactMap(\.stringValue) }
    public var ints: [Int] { values.compactMap(\.intValue) }
}

public struct IPPGroup: Sendable, Equatable {
    public static let operation: UInt8 = 0x01
    public static let job: UInt8 = 0x02
    public static let printer: UInt8 = 0x04
    public static let unsupported: UInt8 = 0x05

    public var tag: UInt8
    public var attributes: [IPPAttribute]

    public init(tag: UInt8, attributes: [IPPAttribute]) {
        self.tag = tag
        self.attributes = attributes
    }

    public func attribute(_ name: String) -> IPPAttribute? {
        attributes.first { $0.name == name }
    }
}

public enum IPPOperation {
    public static let printJob: UInt16 = 0x0002
    public static let cancelJob: UInt16 = 0x0008
    public static let getJobs: UInt16 = 0x000A
    public static let getPrinterAttributes: UInt16 = 0x000B
}

public struct IPPMessage: Sendable, Equatable {
    public var versionMajor: UInt8
    public var versionMinor: UInt8
    public var code: UInt16
    public var requestID: Int32
    public var groups: [IPPGroup]
    public var payload: Data

    public init(versionMajor: UInt8 = 2, versionMinor: UInt8 = 0, code: UInt16, requestID: Int32, groups: [IPPGroup],
                payload: Data = Data()) {
        self.versionMajor = versionMajor
        self.versionMinor = versionMinor
        self.code = code
        self.requestID = requestID
        self.groups = groups
        self.payload = payload
    }

    public var isSuccess: Bool { code < 0x0100 }

    public func group(_ tag: UInt8) -> IPPGroup? { groups.first { $0.tag == tag } }

    public func groups(_ tag: UInt8) -> [IPPGroup] { groups.filter { $0.tag == tag } }
}
