import Foundation

public protocol DeviceStatusSource: Sendable {
    func report(for endpoint: PrinterEndpoint) async throws -> DeviceReport
}

public protocol DeviceSettingsService: Sendable {
    func read(on endpoint: PrinterEndpoint) async throws -> [String: String]
    func set(_ setting: DeviceSetting, value: String, on endpoint: PrinterEndpoint) async throws -> String
}

public protocol PrinterDiscovery: Sendable {
    func endpoints() -> AsyncStream<[PrinterEndpoint]>
}

public protocol LocalQueueService: Sendable {
    func attributes() async throws -> PrinterAttributes
    func jobs(which: JobFilter) async throws -> [PrintJob]
    func cancel(jobID: Int, user: String) async throws
    func print(_ pdf: Data, jobName: String, user: String, ticket: PrintTicket) async throws -> Int
}

public protocol QueueSource: Sendable {
    func rawQueues() async throws -> [RawQueue]
}

public struct PreparedDocument: Sendable, Equatable {
    public var pdf: Data
    public var pageCount: Int
    public var name: String

    public init(pdf: Data, pageCount: Int, name: String) {
        self.pdf = pdf
        self.pageCount = pageCount
        self.name = name
    }
}

public enum PrepareFailure: Error, Sendable, Equatable {
    case unsupportedType(String)
    case unreadable
    case empty
}

public protocol PrintPreparer: Sendable {
    func prepare(_ file: URL) async throws -> PreparedDocument
}

public struct PrinterDependencies: Sendable {
    public var status: any DeviceStatusSource
    public var settings: any DeviceSettingsService
    public var discovery: any PrinterDiscovery
    public var queue: any LocalQueueService
    public var queues: any QueueSource
    public var preparer: any PrintPreparer
    public var userName: String

    public init(status: any DeviceStatusSource, settings: any DeviceSettingsService, discovery: any PrinterDiscovery,
                queue: any LocalQueueService, queues: any QueueSource, preparer: any PrintPreparer,
                userName: String = NSUserName()) {
        self.status = status
        self.settings = settings
        self.discovery = discovery
        self.queue = queue
        self.queues = queues
        self.preparer = preparer
        self.userName = userName
    }
}
