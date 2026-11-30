import Foundation
import KyoCore
import Testing
@testable import SNMPKit

@Suite struct ClientTests {
    @Test func getReturnsValue() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        #expect(try await client.get(PrinterMIB.printerStatus) == .integer(3))
    }

    @Test func missingObjectIsNil() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        #expect(try await client.get(OID("1.3.6.1.2.1.99.1")!) == nil)
    }

    @Test func retriesOnceAfterTimeout() async throws {
        let agent = FakeAgent(.timeouts(1, then: try Fixtures.awakeMIB()))
        let client = SNMPClient(transport: agent)
        #expect(try await client.get(PrinterMIB.printerStatus) == .integer(3))
        #expect(agent.requests == 2)
    }

    @Test func givesUpAfterTwoTimeouts() async throws {
        let agent = FakeAgent(.timeouts(5, then: [:]))
        let client = SNMPClient(transport: agent)
        await #expect(throws: SNMPError.timeout) { try await client.get(PrinterMIB.printerStatus) }
        #expect(agent.requests == 2)
    }

    @Test func mismatchedRequestIDIsRejected() async throws {
        let client = SNMPClient(transport: FakeAgent(.wrongID(try Fixtures.awakeMIB())))
        await #expect(throws: SNMPError.requestIDMismatch) { try await client.get(PrinterMIB.printerStatus) }
    }

    @Test func malformedReplyIsRejectedWithoutRetry() async throws {
        let bytes = try Fixtures.data("awake/1.3.6.1.2.1.25.3.5.1.1.1.reply.bin")
        let agent = FakeAgent(.raw(Data(bytes.prefix(bytes.count - 2))))
        let client = SNMPClient(transport: agent)
        await #expect(throws: SNMPError.self) { try await client.get(PrinterMIB.printerStatus) }
        #expect(agent.requests == 1)
    }

    @Test func remoteErrorSurfaces() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        await #expect(throws: SNMPError.remote(status: 2, index: 1)) { try await client.next([OID("1.3.6.1.4.1.9")!]) }
    }

    @Test func tableWalkStopsAtColumnEnd() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        let rows = try await client.walkTable(columns: [PrinterMIB.suppliesDescription, PrinterMIB.suppliesLevel])
        #expect(rows.count == 2)
        #expect(rows[0].index == [1, 1])
        #expect(rows[0][PrinterMIB.suppliesDescription]?.text == "TK-160")
        #expect(rows[1][PrinterMIB.suppliesLevel] == .integer(-3))
    }

    @Test func walkSkipsAbsentColumn() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        let rows = try await client.walkTable(columns: [PrinterMIB.inputName, PrinterMIB.inputLevel])
        #expect(rows.count == 2)
        #expect(rows[0][PrinterMIB.inputName] == nil)
        #expect(rows[0][PrinterMIB.inputLevel] == .integer(0))
    }

    @Test func walkOfEmptyTableIsEmpty() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        #expect(try await client.walkTable(columns: [OID("1.3.6.1.2.1.43.99.1")!]).isEmpty)
    }

    @Test func walkAtEndOfMibIsEmpty() async throws {
        let client = SNMPClient(transport: FakeAgent(.mib(try Fixtures.awakeMIB())))
        #expect(try await client.walkTable(columns: [OID("1.3.6.1.4.1")!]).isEmpty)
    }
}
