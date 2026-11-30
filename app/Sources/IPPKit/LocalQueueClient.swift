import Foundation
import KyoCore

public struct LocalQueueClient: LocalQueueService, QueueSource {
    public static let defaultQueueName = "Kyocera_FS_1120D"
    static let notFound: UInt16 = 0x0406

    private let transport: any HTTPTransport
    private let queue: String
    private let userName: String
    private let counter = LockedValue<Int32>(0)

    public init(transport: any HTTPTransport = UnixSocketTransport(), queue: String = LocalQueueClient.defaultQueueName,
                userName: String = NSUserName()) {
        self.transport = transport
        self.queue = queue
        self.userName = userName
    }

    public func attributes() async throws -> PrinterAttributes {
        let reply = try await exchange(IPPRequests.getPrinterAttributes(
            requestID: nextID(), printerURI: try printerURI(queue), user: userName), path: try path(queue))
        guard let group = reply.group(IPPGroup.printer) else { throw PrinterFailure.unreachable }
        return LocalQueueClient.attributes(from: group)
    }

    public func jobs(which: JobFilter) async throws -> [PrintJob] {
        switch which {
        case .active: return try await fetchJobs(.active)
        case .completed: return try await fetchJobs(.completed)
        case .all: return try await fetchJobs(.active) + fetchJobs(.completed)
        }
    }

    public func cancel(jobID: Int, user: String) async throws {
        let active = try await fetchJobs(.active, user: user)
        guard let job = active.first(where: { $0.id == jobID }) else {
            throw PrinterFailure.refused(status: Int(LocalQueueClient.notFound))
        }
        guard job.isOwned(by: user) else { throw PrinterFailure.notOwner }
        let request = try translate { try IPPRequests.cancelJob(
            requestID: nextID(), printerURI: try printerURI(queue), user: user, jobID: jobID) }
        _ = try await exchange(request, path: try path(queue))
    }

    public func print(_ pdf: Data, jobName: String, user: String, ticket: PrintTicket) async throws -> Int {
        try ticket.validate()
        let request = IPPRequests.printJob(
            requestID: nextID(), printerURI: try printerURI(queue), user: user, jobName: jobName, document: pdf,
            options: ticket.options)
        let reply = try await exchange(request, path: try path(queue))
        guard let id = reply.group(IPPGroup.job)?.attribute("job-id")?.ints.first, id > 0 else {
            throw PrinterFailure.unreachable
        }
        return id
    }

    public func rawQueues() async throws -> [RawQueue] {
        let reply: IPPMessage
        do {
            reply = try await exchange(IPPRequests.cupsGetPrinters(requestID: nextID()), path: "/")
        } catch PrinterFailure.refused(let status) where status == Int(LocalQueueClient.notFound) {
            return []
        }
        var queues: [RawQueue] = []
        for group in reply.groups(IPPGroup.printer) {
            guard let name = group.attribute("printer-name")?.strings.first, QueueName.isValid(name),
                  let uri = group.attribute("device-uri")?.strings.first else { continue }
            let temporary = group.attribute("printer-is-temporary")?.first?.boolValue ?? false
            let shared = group.attribute("printer-is-shared")?.first?.boolValue ?? false
            let ppd = temporary ? "" : await ppdText(queue: name)
            queues.append(RawQueue(name: name, deviceURI: uri, isShared: shared, isTemporary: temporary, ppdText: ppd))
        }
        return queues
    }

    func ppdText(queue: String) async -> String {
        guard let uri = try? printerURI(queue), let path = try? path(queue),
              let reply = try? await exchange(IPPRequests.cupsGetPPD(requestID: nextID(), printerURI: uri), path: path),
              !reply.payload.isEmpty else { return "" }
        let text = String(decoding: reply.payload, as: UTF8.self)
        return text.hasPrefix("*PPD-Adobe") ? text : ""
    }

    private func fetchJobs(_ selection: JobSelection, user: String? = nil) async throws -> [PrintJob] {
        let request = IPPRequests.getJobs(requestID: nextID(), printerURI: try printerURI(queue), user: user ?? userName, which: selection)
        let reply: IPPMessage
        do {
            reply = try await exchange(request, path: try path(queue))
        } catch PrinterFailure.refused(let status) where status == Int(LocalQueueClient.notFound) {
            return []
        }
        var jobs = reply.groups(IPPGroup.job).compactMap(LocalQueueClient.job(from:))
        if selection == .completed {
            jobs.sort { $0.id > $1.id }
            jobs = Array(jobs.prefix(IPPRequests.completedJobsLimit))
        }
        return jobs
    }

    private func exchange(_ request: IPPMessage, path: String) async throws -> IPPMessage {
        guard let url = URL(string: "http://localhost\(path)") else { throw PrinterFailure.unreachable }
        let response: HTTPResponse
        let reply: IPPMessage
        do {
            let body = try IPPEncoder.encode(request)
            response = try await transport.post(url, body: body, contentType: "application/ipp")
            guard response.status == 200 else { throw PrinterFailure.refused(status: response.status) }
            reply = try IPPDecoder.decode(response.body)
        } catch let failure as PrinterFailure {
            throw failure
        } catch {
            throw PrinterFailure.unreachable
        }
        guard reply.isSuccess else { throw PrinterFailure.refused(status: Int(reply.code)) }
        return reply
    }

    private func translate<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch { throw PrinterFailure.unreachable }
    }

    private func nextID() -> Int32 {
        counter.withLock { value in
            value = value == Int32.max ? 1 : value + 1
            return value
        }
    }

    private func printerURI(_ name: String) throws -> String {
        guard QueueName.isValid(name) else { throw PrinterFailure.invalidValue(setting: "queue", value: name) }
        return "ipp://localhost/printers/\(name)"
    }

    private func path(_ name: String) throws -> String {
        guard QueueName.isValid(name) else { throw PrinterFailure.invalidValue(setting: "queue", value: name) }
        return "/printers/\(name)"
    }

    static func attributes(from group: IPPGroup) -> PrinterAttributes {
        let state: PrinterState
        switch group.attribute("printer-state")?.ints.first {
        case 3: state = .idle
        case 4: state = .processing
        case 5: state = .stopped
        default: state = .unknown
        }
        return PrinterAttributes(
            name: group.attribute("printer-name")?.strings.first ?? "",
            deviceURI: group.attribute("device-uri")?.strings.first ?? "",
            state: state,
            stateReasons: (group.attribute("printer-state-reasons")?.strings ?? []).filter { $0 != "none" },
            isAccepting: group.attribute("printer-is-accepting-jobs")?.first?.boolValue ?? true,
            queuedJobCount: group.attribute("queued-job-count")?.ints.first ?? 0)
    }

    static func job(from group: IPPGroup) -> PrintJob? {
        guard let id = group.attribute("job-id")?.ints.first, id > 0 else { return nil }
        let state: JobState
        switch group.attribute("job-state")?.ints.first {
        case 3: state = .pending
        case 4: state = .held
        case 5: state = .processing
        case 6: state = .stopped
        case 7: state = .canceled
        case 8: state = .aborted
        case 9: state = .completed
        default: state = .unknown
        }
        func date(_ name: String) -> Date? {
            guard let seconds = group.attribute(name)?.ints.first, seconds > 0 else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(seconds))
        }
        return PrintJob(
            id: id, name: group.attribute("job-name")?.strings.first ?? "",
            user: group.attribute("job-originating-user-name")?.strings.first ?? "", state: state,
            sheets: group.attribute("job-media-sheets-completed")?.ints.first,
            impressions: group.attribute("job-impressions-completed")?.ints.first,
            createdAt: date("time-at-creation"), completedAt: date("time-at-completed"))
    }
}
