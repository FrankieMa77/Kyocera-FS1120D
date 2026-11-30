import Foundation
import os
@testable import SNMPKit

enum Fixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/snmp")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func awakeFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("awake").path)
            .filter { $0.hasSuffix(".reply.bin") }.sorted()
    }

    static func awakeMIB() throws -> [OID: SNMPValue] {
        var mib: [OID: SNMPValue] = [:]
        for name in try awakeFiles() {
            let response = try SNMPCodec.decodeResponse(try data("awake/\(name)"))
            for bind in response.varBinds { mib[bind.oid] = bind.value }
        }
        return mib
    }
}

final class FakeAgent: DatagramTransport, Sendable {
    enum Script: Sendable {
        case mib([OID: SNMPValue])
        case timeouts(Int, then: [OID: SNMPValue])
        case wrongID([OID: SNMPValue])
        case raw(Data)
    }

    private let script: Script
    private let counts = OSAllocatedUnfairLock(initialState: (requests: 0, getNexts: 0))

    init(_ script: Script) {
        self.script = script
    }

    var requests: Int { counts.withLock { $0.requests } }
    var getNexts: Int { counts.withLock { $0.getNexts } }

    func roundTrip(_ datagram: Data, timeout: TimeInterval) async throws -> Data {
        let attempt = counts.withLock { state -> Int in
            state.requests += 1
            return state.requests
        }
        let request = try SNMPCodec.decodeRequest(datagram)
        if request.operation == .getNext { counts.withLock { $0.getNexts += 1 } }
        switch script {
        case .mib(let mib):
            return answer(request, mib, idOffset: 0)
        case .wrongID(let mib):
            return answer(request, mib, idOffset: 1)
        case .timeouts(let count, let mib):
            if attempt <= count { throw SNMPError.timeout }
            return answer(request, mib, idOffset: 0)
        case .raw(let data):
            return data
        }
    }

    private func answer(_ request: SNMPRequest, _ mib: [OID: SNMPValue], idOffset: Int) -> Data {
        let sorted = mib.keys.sorted()
        var binds: [VarBind] = []
        for oid in request.oids {
            switch request.operation {
            case .get:
                binds.append(VarBind(oid: oid, value: mib[oid] ?? .noSuchObject))
            case .getNext:
                guard let next = sorted.first(where: { $0 > oid }) else {
                    return SNMPCodec.encode(SNMPResponse(requestID: request.requestID, errorStatus: 2, errorIndex: 1, varBinds: request.oids.map { VarBind(oid: $0, value: .null) }))
                }
                binds.append(VarBind(oid: next, value: mib[next]!))
            }
        }
        return SNMPCodec.encode(SNMPResponse(requestID: request.requestID + idOffset, varBinds: binds))
    }
}
