import Foundation
import KyoCore

public protocol StreamTransport: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data?
    func close() async
}

public protocol StreamTransportFactory: Sendable {
    func open(_ endpoint: PrinterEndpoint) async throws -> any StreamTransport
}

public enum StreamTransportError: Error, Sendable, Equatable {
    case refused
    case closed
    case failed(String)
}
