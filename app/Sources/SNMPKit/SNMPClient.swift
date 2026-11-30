import Foundation

public struct SNMPRow: Sendable, Equatable {
    public var index: [Int]
    public var values: [OID: SNMPValue]

    public init(index: [Int], values: [OID: SNMPValue]) {
        self.index = index
        self.values = values
    }

    public subscript(column: OID) -> SNMPValue? { values[column] }
}

public final class SNMPClient: Sendable {
    public static let defaultTimeout: TimeInterval = 2
    public static let maxRows = 64

    private let transport: any DatagramTransport
    private let community: String
    private let timeout: TimeInterval
    private let counter = LockedCounter()

    public init(transport: any DatagramTransport, community: String = "public", timeout: TimeInterval = SNMPClient.defaultTimeout) {
        self.transport = transport
        self.community = community
        self.timeout = timeout
    }

    public func get(_ oids: [OID]) async throws -> [VarBind] {
        try await exchange(.get, oids).varBinds
    }

    public func get(_ oid: OID) async throws -> SNMPValue? {
        let value = try await get([oid]).first?.value
        guard let value, !value.isException else { return nil }
        return value
    }

    public func next(_ oids: [OID]) async throws -> [VarBind] {
        try await exchange(.getNext, oids).varBinds
    }

    public func walkTable(columns: [OID]) async throws -> [SNMPRow] {
        var active = columns
        var cursor = columns
        var rows: [SNMPRow] = []
        while !active.isEmpty, rows.count < SNMPClient.maxRows {
            let response: SNMPResponse
            do {
                response = try await exchange(.getNext, cursor)
            } catch SNMPError.remote(let status, _) where status == 2 {
                break
            }
            guard response.varBinds.count == active.count else { throw SNMPError.malformed("varbind count") }
            let pairs = zip(response.varBinds, active).map { (bind: $0.0, column: $0.1) }
            let inside = pairs.filter { $0.bind.oid.hasPrefix($0.column) && !$0.bind.value.isException }
            guard !inside.isEmpty, rows.isEmpty || inside.count == active.count else { break }
            let suffixes = Set(inside.map { Array($0.bind.oid.components.dropFirst($0.column.components.count)) })
            guard suffixes.count == 1, let index = suffixes.first else { break }
            rows.append(SNMPRow(index: index, values: Dictionary(uniqueKeysWithValues: inside.map { ($0.column, $0.bind.value) })))
            active = inside.map(\.column)
            cursor = inside.map(\.bind.oid)
        }
        return rows
    }

    private func exchange(_ operation: SNMPOperation, _ oids: [OID]) async throws -> SNMPResponse {
        let id = counter.next()
        let datagram = SNMPCodec.encode(SNMPRequest(operation: operation, requestID: id, community: community, oids: oids))
        var lastError: SNMPError = .timeout
        for _ in 0..<2 {
            let data: Data
            do {
                data = try await transport.roundTrip(datagram, timeout: timeout)
            } catch SNMPError.timeout {
                lastError = .timeout
                continue
            }
            let response = try SNMPCodec.decodeResponse(data)
            guard response.requestID == id else { throw SNMPError.requestIDMismatch }
            guard response.errorStatus == 0 else { throw SNMPError.remote(status: response.errorStatus, index: response.errorIndex) }
            return response
        }
        throw lastError
    }
}
