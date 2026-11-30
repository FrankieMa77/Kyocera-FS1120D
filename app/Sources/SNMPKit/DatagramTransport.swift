import Foundation
import Network
import os

public protocol DatagramTransport: Sendable {
    func roundTrip(_ datagram: Data, timeout: TimeInterval) async throws -> Data
}

public struct UDPDatagramTransport: DatagramTransport {
    private let host: String
    private let port: UInt16

    public init(host: String, port: UInt16 = 161) {
        self.host = host
        self.port = port
    }

    public func roundTrip(_ datagram: Data, timeout: TimeInterval) async throws -> Data {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw SNMPError.transport("port") }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .udp)
        let queue = DispatchQueue(label: "kyodesk.snmp.udp")
        return try await withCheckedThrowingContinuation { continuation in
            let finished = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Result<Data, SNMPError>) -> Void = { result in
                let first = finished.withLock { state -> Bool in
                    let was = state
                    state = true
                    return !was
                }
                guard first else { return }
                connection.cancel()
                continuation.resume(with: result.mapError { $0 as any Error })
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: datagram, completion: .contentProcessed { error in
                        if let error {
                            finish(.failure(.transport(error.localizedDescription)))
                            return
                        }
                        connection.receiveMessage { data, _, _, error in
                            if let data, !data.isEmpty {
                                finish(.success(data))
                            } else {
                                finish(.failure(error.map { .transport($0.localizedDescription) } ?? .timeout))
                            }
                        }
                    })
                case .failed(let error):
                    finish(.failure(.transport(error.localizedDescription)))
                case .waiting(let error):
                    finish(.failure(.transport(error.localizedDescription)))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(.timeout)) }
        }
    }
}
