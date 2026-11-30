import Foundation
import KyoCore
import Testing
@testable import IPPKit

@Suite struct LocalQueueClientTests {
    static let printersURL = "http://localhost/printers/Kyocera_FS_1120D"

    static func client(_ replies: [String]) throws -> (LocalQueueClient, StubTransport) {
        let bodies = try replies.map { try Fixtures.data($0) }
        let index = LockedValue(0)
        let transport = StubTransport { _ in
            let position = index.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return HTTPResponse(status: 200, body: bodies[min(position, bodies.count - 1)])
        }
        return (LocalQueueClient(transport: transport, userName: "user"), transport)
    }

    @Test func attributesSendGoldenRequestAndParse() async throws {
        let (client, transport) = try Self.client(["get-printer-attributes.response.bin"])
        let attributes = try await client.attributes()
        #expect(attributes == PrinterAttributes(name: "Kyocera_FS_1120D", deviceURI: "socket://card-example.local:9100",
                                                state: .idle, stateReasons: [], isAccepting: true, queuedJobCount: 0))
        let call = try #require(transport.recorded.first)
        #expect(call.url.absoluteString == Self.printersURL)
        #expect(call.contentType == "application/ipp")
        #expect(call.body == (try Fixtures.data("get-printer-attributes.request.bin")))
    }

    @Test func stoppedPrinterReportsReasons() async throws {
        let (client, _) = try Self.client(["get-printer-attributes-stopped.response.bin"])
        let attributes = try await client.attributes()
        #expect(attributes.state == .stopped)
        #expect(attributes.stateReasons == ["media-empty-error", "offline-report"])
        #expect(!attributes.isAccepting)
        #expect(attributes.queuedJobCount == 2)
    }

    @Test func activeJobsParse() async throws {
        let (client, transport) = try Self.client(["get-jobs-active.response.bin"])
        let jobs = try await client.jobs(which: .active)
        #expect(jobs.map(\.id) == [41, 42])
        #expect(jobs.map(\.state) == [.processing, .held])
        #expect(jobs.map(\.user) == ["user", "guest"])
        #expect(jobs[0].sheets == 0)
        #expect(jobs[1].sheets == nil)
        #expect(jobs[0].completedAt == nil)
        #expect(jobs[0].createdAt == Date(timeIntervalSince1970: 1_764_500_000))
        #expect(transport.recorded.first?.body == (try Fixtures.data("get-jobs-active.request.bin")))
    }

    @Test func completedJobsAreCappedAtTwenty() async throws {
        let (client, transport) = try Self.client(["get-jobs-completed.response.bin"])
        let jobs = try await client.jobs(which: .completed)
        #expect(jobs.count == 20)
        #expect(jobs.first?.id == 60)
        #expect(jobs.last?.id == 41)
        #expect(jobs.contains { $0.state == .canceled })
        #expect(jobs.allSatisfy { $0.completedAt != nil })
        #expect(transport.recorded.first?.body == (try Fixtures.data("get-jobs-completed.request.bin")))
    }

    @Test func allJobsCombineActiveAndCompleted() async throws {
        let (client, transport) = try Self.client(["get-jobs-active.response.bin", "get-jobs-completed.response.bin"])
        let jobs = try await client.jobs(which: .all)
        #expect(jobs.count == 22)
        #expect(transport.recorded.count == 2)
    }

    @Test func cancelOwnJobSendsGoldenCancel() async throws {
        let (client, transport) = try Self.client(["get-jobs-active.response.bin", "cancel-job.response.bin"])
        try await client.cancel(jobID: 41, user: "user")
        #expect(transport.recorded.count == 2)
        #expect(transport.recorded[1].body == (try Fixtures.data("cancel-job.request.bin")))
    }

    @Test func cancelAnotherUsersJobIsRefusedWithoutSending() async throws {
        let (client, transport) = try Self.client(["get-jobs-active.response.bin", "cancel-job.response.bin"])
        await #expect(throws: PrinterFailure.notOwner) { try await client.cancel(jobID: 42, user: "user") }
        #expect(transport.recorded.count == 1)
    }

    @Test func cancelUnknownJobIsRefused() async throws {
        let (client, transport) = try Self.client(["get-jobs-active.response.bin"])
        await #expect(throws: PrinterFailure.refused(status: 0x0406)) { try await client.cancel(jobID: 999, user: "user") }
        #expect(transport.recorded.count == 1)
    }

    @Test func printSendsGoldenRequestAndReturnsJobID() async throws {
        let (client, transport) = try Self.client(["print-job.response.bin"])
        let ticket = PrintTicket(copies: 2, sides: .twoSidedLongEdge, pageRanges: "1-3,5", tray: "Cassette", holdUntilReleased: true)
        let id = try await client.print(Data("%PDF-1.4\n%%EOF\n".utf8), jobName: "Report", user: "user", ticket: ticket)
        #expect(id == 77)
        #expect(transport.recorded.first?.body == (try Fixtures.data("print-job.request.bin")))
        #expect(transport.recorded.first?.url.absoluteString == Self.printersURL)
    }

    @Test func printRejectsInvalidTicketWithoutSending() async throws {
        let (client, transport) = try Self.client(["print-job.response.bin"])
        let ticket = PrintTicket(copies: 0)
        await #expect(throws: PrinterFailure.invalidValue(setting: "copies", value: "0")) {
            try await client.print(Data(), jobName: "x", user: "user", ticket: ticket)
        }
        #expect(transport.recorded.isEmpty)
    }

    @Test func refusedOperationMapsToStatus() async throws {
        let (client, _) = try Self.client(["operation-not-permitted.response.bin"])
        await #expect(throws: PrinterFailure.refused(status: 0x0403)) {
            try await client.print(Data("%PDF".utf8), jobName: "x", user: "user", ticket: PrintTicket())
        }
    }

    @Test func httpFailureMapsToRefused() async throws {
        let transport = StubTransport { _ in HTTPResponse(status: 500, body: Data()) }
        let client = LocalQueueClient(transport: transport, userName: "user")
        await #expect(throws: PrinterFailure.refused(status: 500)) { try await client.attributes() }
    }

    @Test func garbageReplyMapsToUnreachable() async throws {
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: Data([1, 2, 3])) }
        let client = LocalQueueClient(transport: transport, userName: "user")
        await #expect(throws: PrinterFailure.unreachable) { try await client.attributes() }
    }

    @Test func invalidQueueNameIsRejectedBeforeSending() async throws {
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: Data()) }
        let client = LocalQueueClient(transport: transport, queue: "../etc", userName: "user")
        await #expect(throws: PrinterFailure.invalidValue(setting: "queue", value: "../etc")) { try await client.attributes() }
        #expect(transport.recorded.isEmpty)
    }

    @Test func rawQueuesListNamesUrisFlagsAndPPD() async throws {
        let list = try Fixtures.data("cups-get-printers.response.bin")
        let ppd = try Fixtures.data("cups-get-ppd.response.bin")
        let transport = StubTransport { call in
            call.url.path == "/" ? HTTPResponse(status: 200, body: list) : HTTPResponse(status: 200, body: ppd)
        }
        let queues = try await LocalQueueClient(transport: transport, userName: "user").rawQueues()
        #expect(queues.map(\.name) == ["Kyocera_FS_1120D", "Kyocera_Legacy", "Kyocera_Card"])
        #expect(queues.map(\.deviceURI) == [
            "socket://card-example.local:9100", "ipp://host-example.local:631/printers/Kyocera_FS_1120D",
            "dnssd://FS-1120D._ipp._tcp.local./",
        ])
        #expect(queues.map(\.isShared) == [false, true, false])
        #expect(queues.map(\.isTemporary) == [false, false, true])
        #expect(queues[0].ppdText == (try Fixtures.ppdText()))
        #expect(queues[1].ppdText.hasPrefix("*PPD-Adobe"))
        #expect(queues[2].ppdText.isEmpty)
        #expect(transport.recorded.first?.body == (try Fixtures.data("cups-get-printers.request.bin")))
        #expect(transport.recorded.count == 3)
        #expect(transport.recorded[1].url.path == "/printers/Kyocera_FS_1120D")
    }

    @Test func missingPPDGivesEmptyText() async throws {
        let list = try Fixtures.data("cups-get-printers.response.bin")
        let denied = try Fixtures.data("operation-not-permitted.response.bin")
        let transport = StubTransport { call in
            HTTPResponse(status: 200, body: call.url.path == "/" ? list : denied)
        }
        let queues = try await LocalQueueClient(transport: transport, userName: "user").rawQueues()
        #expect(queues.count == 3)
        #expect(queues.allSatisfy { $0.ppdText.isEmpty })
    }

    @Test func noQueuesGivesEmptyList() async throws {
        let (client, _) = try Self.client(["cups-get-printers-empty.response.bin"])
        #expect(try await client.rawQueues().isEmpty)
    }

    @Test func queueNameValidation() {
        #expect(QueueName.isValid("Kyocera_FS_1120D"))
        #expect(!QueueName.isValid(""))
        #expect(!QueueName.isValid("a b"))
        #expect(!QueueName.isValid("-a"))
        #expect(!QueueName.isValid("a/b"))
    }
}
