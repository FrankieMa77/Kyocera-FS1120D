import Foundation

public actor FakeDeviceStatusSource: DeviceStatusSource {
    public var result: Result<DeviceReport, PrinterFailure>
    public private(set) var requested: [PrinterEndpoint] = []

    public init(result: Result<DeviceReport, PrinterFailure>) {
        self.result = result
    }

    public func setResult(_ result: Result<DeviceReport, PrinterFailure>) { self.result = result }

    public func report(for endpoint: PrinterEndpoint) async throws -> DeviceReport {
        requested.append(endpoint)
        return try result.get()
    }
}

public actor FakeDeviceSettingsService: DeviceSettingsService {
    public var values: [String: String]
    public var failure: PrinterFailure?
    public private(set) var written: [String] = []

    public init(values: [String: String] = [:], failure: PrinterFailure? = nil) {
        self.values = values
        self.failure = failure
    }

    public func setFailure(_ failure: PrinterFailure?) { self.failure = failure }

    public func read(on endpoint: PrinterEndpoint) async throws -> [String: String] {
        if let failure { throw failure }
        return values
    }

    public func set(_ setting: DeviceSetting, value: String, on endpoint: PrinterEndpoint) async throws -> String {
        guard DeviceSetting.catalog.contains(setting) else { throw PrinterFailure.settingNotAllowed(setting.id) }
        let valid = try setting.validated(value)
        if let failure { throw failure }
        values[setting.code] = valid
        written.append("\(setting.code)=\(valid)")
        return valid
    }
}

public struct FakePrinterDiscovery: PrinterDiscovery {
    public var batches: [[PrinterEndpoint]]

    public init(batches: [[PrinterEndpoint]]) {
        self.batches = batches
    }

    public func endpoints() -> AsyncStream<[PrinterEndpoint]> {
        let batches = batches
        return AsyncStream { continuation in
            for batch in batches { continuation.yield(batch) }
            continuation.finish()
        }
    }
}

public actor FakeLocalQueueService: LocalQueueService {
    public struct PrintedJob: Sendable, Equatable {
        public var pdf: Data
        public var jobName: String
        public var user: String
        public var ticket: PrintTicket
    }

    public var attributesResult: Result<PrinterAttributes, PrinterFailure>
    public var jobList: [PrintJob]
    public private(set) var printed: [PrintedJob] = []
    public private(set) var cancelled: [Int] = []
    private var nextJobID: Int

    public init(attributes: PrinterAttributes, jobs: [PrintJob] = [], nextJobID: Int = 100) {
        self.attributesResult = .success(attributes)
        self.jobList = jobs
        self.nextJobID = nextJobID
    }

    public func setAttributes(_ result: Result<PrinterAttributes, PrinterFailure>) { attributesResult = result }
    public func setJobs(_ jobs: [PrintJob]) { jobList = jobs }

    public func attributes() async throws -> PrinterAttributes { try attributesResult.get() }

    public func jobs(which: JobFilter) async throws -> [PrintJob] {
        switch which {
        case .active: jobList.filter { $0.state.isActive }
        case .completed: jobList.filter { !$0.state.isActive }
        case .all: jobList
        }
    }

    public func cancel(jobID: Int, user: String) async throws {
        guard let index = jobList.firstIndex(where: { $0.id == jobID }) else { throw PrinterFailure.refused(status: 1030) }
        guard jobList[index].isOwned(by: user) else { throw PrinterFailure.notOwner }
        jobList[index].state = .canceled
        cancelled.append(jobID)
    }

    public func print(_ pdf: Data, jobName: String, user: String, ticket: PrintTicket) async throws -> Int {
        try ticket.validate()
        let id = nextJobID
        nextJobID += 1
        printed.append(PrintedJob(pdf: pdf, jobName: jobName, user: user, ticket: ticket))
        jobList.append(PrintJob(id: id, name: jobName, user: user, state: ticket.holdUntilReleased ? .held : .pending))
        return id
    }
}

public actor FakeQueueSource: QueueSource {
    public var queues: [RawQueue]
    public var failure: PrinterFailure?

    public init(queues: [RawQueue] = [], failure: PrinterFailure? = nil) {
        self.queues = queues
        self.failure = failure
    }

    public func setQueues(_ queues: [RawQueue]) { self.queues = queues }

    public func rawQueues() async throws -> [RawQueue] {
        if let failure { throw failure }
        return queues
    }
}

public struct FakePrintPreparer: PrintPreparer {
    public var supportedExtensions: Set<String>
    public var pageCount: Int

    public init(supportedExtensions: Set<String> = ["pdf", "png", "jpg", "jpeg", "tiff", "gif", "heic", "txt"], pageCount: Int = 1) {
        self.supportedExtensions = supportedExtensions
        self.pageCount = pageCount
    }

    public func prepare(_ file: URL) async throws -> PreparedDocument {
        let ext = file.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw PrepareFailure.unsupportedType(ext) }
        return PreparedDocument(pdf: Data("%PDF-1.4".utf8), pageCount: pageCount, name: file.deletingPathExtension().lastPathComponent)
    }
}
