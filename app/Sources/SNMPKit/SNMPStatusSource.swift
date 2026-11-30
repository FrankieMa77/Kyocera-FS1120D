import Foundation
import KyoCore

public struct SNMPStatusSource: DeviceStatusSource {
    public typealias TransportFactory = @Sendable (PrinterEndpoint) -> any DatagramTransport

    private let makeTransport: TransportFactory
    private let community: String
    private let now: @Sendable () -> Date

    public init(community: String = "public", now: @escaping @Sendable () -> Date = { Date() },
                transport: @escaping TransportFactory = { UDPDatagramTransport(host: $0.host) }) {
        self.community = community
        self.now = now
        makeTransport = transport
    }

    public func report(for endpoint: PrinterEndpoint) async throws -> DeviceReport {
        let client = SNMPClient(transport: makeTransport(endpoint), community: community)
        let snapshot = try await SNMPPoller(client: client).snapshot()
        return ReportMapper.report(snapshot, checkedAt: now())
    }
}

public struct SNMPPoller: Sendable {
    let client: SNMPClient

    public init(client: SNMPClient) {
        self.client = client
    }

    public func snapshot() async throws -> SNMPSnapshot {
        let scalars = try await client.get([PrinterMIB.printerStatus, PrinterMIB.detectedErrorState, PrinterMIB.lifeCount])
        let byOID = Dictionary(scalars.map { ($0.oid, $0.value) }, uniquingKeysWith: { first, _ in first })
        guard let status = byOID[PrinterMIB.printerStatus], !status.isException else { throw SNMPError.malformed("no printer status") }
        var bits: [UInt8] = []
        if case .octets(let bytes)? = byOID[PrinterMIB.detectedErrorState] { bits = bytes }
        return SNMPSnapshot(
            status: status.intValue,
            errorBits: bits,
            pages: byOID[PrinterMIB.lifeCount].flatMap { $0.isException ? nil : $0.intValue },
            supplies: try await client.walkTable(columns: [PrinterMIB.suppliesType, PrinterMIB.suppliesDescription,
                                                            PrinterMIB.suppliesMax, PrinterMIB.suppliesLevel]),
            inputs: try await client.walkTable(columns: [PrinterMIB.inputCapacity, PrinterMIB.inputLevel,
                                                         PrinterMIB.inputName, PrinterMIB.inputDescription]),
            display: try await client.walkTable(columns: [PrinterMIB.displayText]),
            alerts: try await client.walkTable(columns: [PrinterMIB.alertCode, PrinterMIB.alertDescription])
        )
    }
}
