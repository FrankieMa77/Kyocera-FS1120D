import Foundation
import Darwin
@testable import IPPKit

final class UnixSocketServer: @unchecked Sendable {
    enum Reply {
        case raw([UInt8])
        case silent
    }

    let path: String
    private let listener: Int32
    private let received = LockedValue<[[UInt8]]>([])

    var requests: [[UInt8]] { received.withLock { $0 } }

    init(handler: @escaping @Sendable ([UInt8]) -> Reply) throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("ik\(UInt32.random(in: 0...UInt32.max)).sock").path
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in bytes.enumerated() { buffer[index] = byte }
            buffer[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(listener, 8) == 0 else { throw IPPError.unreachable }
        let descriptor = listener
        let store = received
        DispatchQueue.global().async {
            while true {
                let client = accept(descriptor, nil, nil)
                if client < 0 { return }
                let request = Self.readRequest(client)
                store.withLock { $0.append(request) }
                switch handler(request) {
                case .raw(let bytes):
                    bytes.withUnsafeBytes { _ = Darwin.write(client, $0.baseAddress, $0.count) }
                    close(client)
                case .silent:
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { close(client) }
                }
            }
        }
    }

    func stop() {
        close(listener)
        unlink(path)
    }

    private static func readRequest(_ client: Int32) -> [UInt8] {
        var data: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        let marker: [UInt8] = [13, 10, 13, 10]
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
            if count <= 0 { return data }
            data.append(contentsOf: chunk[0..<count])
            guard let end = data.firstRange(of: marker)?.upperBound else { continue }
            let head = String(decoding: data[0..<end], as: UTF8.self).lowercased()
            var length = 0
            if let range = head.range(of: "content-length:") {
                length = Int(head[range.upperBound...].prefix { $0 != "\r" }.trimmingCharacters(in: .whitespaces)) ?? 0
            }
            if data.count >= end + length { return data }
        }
    }

    static func response(status: String = "200 OK", headers: [String], body: [UInt8]) -> [UInt8] {
        Array(("HTTP/1.1 \(status)\r\n" + headers.map { $0 + "\r\n" }.joined() + "\r\n").utf8) + body
    }

    static func chunked(_ body: [UInt8], sizes: [Int]) -> [UInt8] {
        var out: [UInt8] = []
        var offset = 0
        for size in sizes {
            let end = min(offset + size, body.count)
            out += Array("\(String(end - offset, radix: 16))\r\n".utf8) + body[offset..<end] + [13, 10]
            offset = end
        }
        if offset < body.count {
            out += Array("\(String(body.count - offset, radix: 16))\r\n".utf8) + body[offset...] + [13, 10]
        }
        return out + Array("0\r\n\r\n".utf8)
    }
}
