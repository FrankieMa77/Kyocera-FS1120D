import Foundation
import KyoCore
@testable import IPPKit

enum Fixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ipp")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func ppdText() throws -> String {
        String(decoding: try data("Kyocera_FS_1120D.ppd"), as: UTF8.self)
    }
}

final class StubTransport: HTTPTransport, Sendable {
    struct Call: Sendable, Equatable {
        var url: URL
        var body: Data?
        var contentType: String?
    }

    private let calls = LockedValue<[Call]>([])
    private let responder: @Sendable (Call) -> HTTPResponse

    init(_ responder: @escaping @Sendable (Call) -> HTTPResponse) {
        self.responder = responder
    }

    var recorded: [Call] { calls.withLock { $0 } }

    func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse {
        let call = Call(url: url, body: body, contentType: contentType)
        calls.withLock { $0.append(call) }
        return responder(call)
    }

    func get(_ url: URL) async throws -> HTTPResponse {
        let call = Call(url: url, body: nil, contentType: nil)
        calls.withLock { $0.append(call) }
        return responder(call)
    }
}
