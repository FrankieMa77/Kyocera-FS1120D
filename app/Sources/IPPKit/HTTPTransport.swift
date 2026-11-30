import Foundation

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

public protocol HTTPTransport: Sendable {
    func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse
    func get(_ url: URL) async throws -> HTTPResponse
}
