import Foundation
import Darwin

public struct UnixSocketTransport: HTTPTransport {
    public static let defaultPath = "/private/var/run/cupsd"
    public static let defaultMaxResponseBytes = 8 * 1024 * 1024

    private let path: String
    private let timeout: TimeInterval
    private let maxResponseBytes: Int

    public init(path: String = UnixSocketTransport.defaultPath, timeout: TimeInterval = 8,
                maxResponseBytes: Int = UnixSocketTransport.defaultMaxResponseBytes) {
        self.path = path
        self.timeout = timeout
        self.maxResponseBytes = maxResponseBytes
    }

    public func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse {
        try await exchange(method: "POST", url: url, body: body, contentType: contentType)
    }

    public func get(_ url: URL) async throws -> HTTPResponse {
        try await exchange(method: "GET", url: url, body: nil, contentType: nil)
    }

    private func exchange(method: String, url: URL, body: Data?, contentType: String?) async throws -> HTTPResponse {
        let path = self.path
        let timeout = self.timeout
        let limit = self.maxResponseBytes
        var target = url.path.isEmpty ? "/" : url.path
        if let query = url.query { target += "?\(query)" }
        let requestHead = UnixSocketExchange.head(method: method, target: target, bodyLength: body?.count, contentType: contentType)
        let payload = [UInt8](body ?? Data())
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try UnixSocketExchange.perform(
                        path: path, head: requestHead, body: payload, timeout: timeout, limit: limit))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

enum UnixSocketExchange {
    static func head(method: String, target: String, bodyLength: Int?, contentType: String?) -> [UInt8] {
        var text = "\(method) \(target) HTTP/1.1\r\nHost: localhost\r\n"
        if let contentType { text += "Content-Type: \(contentType)\r\n" }
        if let bodyLength { text += "Content-Length: \(bodyLength)\r\n" }
        text += "Connection: close\r\n\r\n"
        return Array(text.utf8)
    }

    static func perform(path: String, head: [UInt8], body: [UInt8], timeout: TimeInterval, limit: Int) throws -> HTTPResponse {
        let deadline = Date(timeIntervalSinceNow: timeout)
        let descriptor = try connect(path: path)
        defer { close(descriptor) }
        try writeAll(descriptor, head + body, deadline: deadline)
        var reader = Reader(descriptor: descriptor, deadline: deadline)
        return try readResponse(&reader, limit: limit)
    }

    private static func connect(path: String) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count < capacity else { throw IPPError.unreachable }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in bytes.enumerated() { buffer[index] = byte }
            buffer[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw IPPError.unreachable }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            throw IPPError.unreachable
        }
        return descriptor
    }

    private static func writeAll(_ descriptor: Int32, _ bytes: [UInt8], deadline: Date) throws {
        var offset = 0
        while offset < bytes.count {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw IPPError.timeout }
            var entry = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&entry, 1, milliseconds(remaining))
            if ready == 0 { throw IPPError.timeout }
            if ready < 0 {
                if errno == EINTR { continue }
                throw IPPError.unreachable
            }
            let written = bytes.withUnsafeBytes { buffer in
                Darwin.write(descriptor, buffer.baseAddress! + offset, bytes.count - offset)
            }
            if written < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw IPPError.unreachable
            }
            offset += written
        }
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int32 {
        Int32(min(max(seconds * 1000, 1), Double(Int32.max)))
    }

    private static func readResponse(_ reader: inout Reader, limit: Int) throws -> HTTPResponse {
        let terminator: [UInt8] = [13, 10, 13, 10]
        var headEnd: Int?
        while headEnd == nil {
            if let found = reader.find(terminator) {
                headEnd = found
                break
            }
            guard reader.available < 65_536 else { throw IPPError.malformed("headers") }
            try reader.fill()
            if reader.endOfStream, reader.find(terminator) == nil { throw IPPError.truncated }
        }
        guard let end = headEnd else { throw IPPError.truncated }
        let headBytes = reader.take(end - reader.position)
        reader.skip(terminator.count)
        let lines = String(decoding: headBytes, as: UTF8.self).components(separatedBy: "\r\n")
        let statusParts = (lines.first ?? "").split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, statusParts[0].hasPrefix("HTTP/"), let status = Int(statusParts[1]) else {
            throw IPPError.malformed("status line")
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[line.startIndex..<colon].lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let body: [UInt8]
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            body = try readChunked(&reader, limit: limit)
        } else if let lengthText = headers["content-length"] {
            guard let length = Int(lengthText), length >= 0 else { throw IPPError.malformed("content-length") }
            guard length <= limit else { throw IPPError.oversized }
            while reader.available < length {
                if reader.endOfStream { throw IPPError.truncated }
                try reader.fill()
            }
            body = reader.take(length)
        } else {
            while !reader.endOfStream {
                guard reader.available <= limit else { throw IPPError.oversized }
                try reader.fill()
            }
            guard reader.available <= limit else { throw IPPError.oversized }
            body = reader.take(reader.available)
        }
        return HTTPResponse(status: status, body: Data(body))
    }

    private static func readChunked(_ reader: inout Reader, limit: Int) throws -> [UInt8] {
        var body: [UInt8] = []
        while true {
            let line = String(decoding: try reader.readLine(), as: UTF8.self)
            let sizeText = line.split(separator: ";", maxSplits: 1).first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard let size = Int(sizeText, radix: 16), size >= 0 else { throw IPPError.malformed("chunk size") }
            if size == 0 { return body }
            guard size <= limit, body.count + size <= limit else { throw IPPError.oversized }
            while reader.available < size + 2 {
                if reader.endOfStream { throw IPPError.truncated }
                try reader.fill()
            }
            body.append(contentsOf: reader.take(size))
            reader.skip(2)
        }
    }

    struct Reader {
        let descriptor: Int32
        let deadline: Date
        var buffer: [UInt8] = []
        var position = 0
        var endOfStream = false

        init(descriptor: Int32, deadline: Date) {
            self.descriptor = descriptor
            self.deadline = deadline
        }

        var available: Int { buffer.count - position }

        mutating func fill() throws {
            if endOfStream { return }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw IPPError.timeout }
            var entry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&entry, 1, UnixSocketExchange.milliseconds(remaining))
            if ready == 0 { throw IPPError.timeout }
            if ready < 0 {
                if errno == EINTR { return }
                throw IPPError.unreachable
            }
            if position > 65_536 {
                buffer.removeFirst(position)
                position = 0
            }
            var chunk = [UInt8](repeating: 0, count: 16_384)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { return }
                throw IPPError.unreachable
            }
            if count == 0 {
                endOfStream = true
            } else {
                buffer.append(contentsOf: chunk[0..<count])
            }
        }

        func find(_ pattern: [UInt8]) -> Int? {
            guard available >= pattern.count else { return nil }
            var index = position
            let last = buffer.count - pattern.count
            while index <= last {
                if buffer[index] == pattern[0], Array(buffer[index..<index + pattern.count]) == pattern { return index }
                index += 1
            }
            return nil
        }

        mutating func take(_ count: Int) -> [UInt8] {
            let slice = Array(buffer[position..<position + count])
            position += count
            return slice
        }

        mutating func skip(_ count: Int) {
            position += min(count, available)
        }

        mutating func readLine() throws -> [UInt8] {
            while true {
                if let found = find([13, 10]) {
                    let line = take(found - position)
                    skip(2)
                    return line
                }
                guard available < 8192 else { throw IPPError.malformed("line") }
                if endOfStream { throw IPPError.truncated }
                try fill()
            }
        }
    }
}
