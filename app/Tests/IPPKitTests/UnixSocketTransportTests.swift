import Foundation
import KyoCore
import Testing
@testable import IPPKit

@Suite struct UnixSocketTransportTests {
    static let url = URL(string: "http://localhost/")!

    @Test func contentLengthResponse() async throws {
        let payload = [UInt8](try Fixtures.data("cups-get-printers.response.bin"))
        let server = try UnixSocketServer { _ in
            .raw(UnixSocketServer.response(headers: ["Content-Type: application/ipp", "Content-Length: \(payload.count)"], body: payload))
        }
        defer { server.stop() }
        let body = try Fixtures.data("cups-get-printers.request.bin")
        let response = try await UnixSocketTransport(path: server.path).post(Self.url, body: body, contentType: "application/ipp")
        #expect(response.status == 200)
        #expect(response.body == Data(payload))
        let request = String(decoding: try #require(server.requests.first), as: UTF8.self)
        #expect(request.hasPrefix("POST / HTTP/1.1\r\n"))
        #expect(request.contains("Host: localhost\r\n"))
        #expect(request.contains("Content-Type: application/ipp\r\n"))
        #expect(request.contains("Content-Length: \(body.count)\r\n"))
        #expect(request.contains("Connection: close\r\n"))
        #expect(server.requests.first?.suffix(body.count) == [UInt8](body)[...])
    }

    @Test func chunkedResponse() async throws {
        let payload = [UInt8](try Fixtures.data("get-printer-attributes.response.bin"))
        let server = try UnixSocketServer { _ in
            .raw(UnixSocketServer.response(
                headers: ["Transfer-Encoding: chunked"], body: UnixSocketServer.chunked(payload, sizes: [1, 100, 4000])))
        }
        defer { server.stop() }
        let response = try await UnixSocketTransport(path: server.path).post(Self.url, body: Data([1]), contentType: "application/ipp")
        #expect(response.body == Data(payload))
    }

    @Test func nonOKStatusAndNoLengthBody() async throws {
        let server = try UnixSocketServer { _ in .raw(UnixSocketServer.response(status: "403 Forbidden", headers: [], body: [1, 2, 3])) }
        defer { server.stop() }
        let response = try await UnixSocketTransport(path: server.path).get(Self.url)
        #expect(response.status == 403)
        #expect(response.body == Data([1, 2, 3]))
        #expect(String(decoding: try #require(server.requests.first), as: UTF8.self).hasPrefix("GET / HTTP/1.1\r\n"))
    }

    @Test func silentServerTimesOut() async throws {
        let server = try UnixSocketServer { _ in .silent }
        defer { server.stop() }
        let transport = UnixSocketTransport(path: server.path, timeout: 0.4)
        await #expect(throws: IPPError.timeout) {
            _ = try await transport.post(Self.url, body: Data([1]), contentType: "application/ipp")
        }
    }

    @Test func missingSocketIsACleanError() async {
        let transport = UnixSocketTransport(path: "/nonexistent/ippkit.sock")
        await #expect(throws: IPPError.unreachable) { _ = try await transport.get(Self.url) }
        let tooLong = UnixSocketTransport(path: "/" + String(repeating: "a", count: 200))
        await #expect(throws: IPPError.unreachable) { _ = try await tooLong.get(Self.url) }
    }

    @Test func malformedAndOversizedResponsesThrow() async throws {
        let garbage = try UnixSocketServer { _ in .raw(Array("not http\r\n\r\n".utf8)) }
        defer { garbage.stop() }
        await #expect(throws: IPPError.self) { _ = try await UnixSocketTransport(path: garbage.path).get(Self.url) }
        let big = try UnixSocketServer { _ in .raw(UnixSocketServer.response(headers: ["Content-Length: 5000"], body: [UInt8](repeating: 0, count: 5000))) }
        defer { big.stop() }
        await #expect(throws: IPPError.oversized) { _ = try await UnixSocketTransport(path: big.path, maxResponseBytes: 100).get(Self.url) }
        let short = try UnixSocketServer { _ in .raw(UnixSocketServer.response(headers: ["Content-Length: 50"], body: [1, 2])) }
        defer { short.stop() }
        await #expect(throws: IPPError.truncated) { _ = try await UnixSocketTransport(path: short.path).get(Self.url) }
    }
}
