import Foundation

public enum SNMPError: Error, Sendable, Equatable {
    case malformed(String)
    case truncated
    case unsupportedVersion(Int)
    case requestIDMismatch
    case notAResponse
    case remote(status: Int, index: Int)
    case timeout
    case transport(String)
}

enum Tag {
    static let integer: UInt8 = 0x02
    static let octetString: UInt8 = 0x04
    static let null: UInt8 = 0x05
    static let objectID: UInt8 = 0x06
    static let sequence: UInt8 = 0x30
    static let ipAddress: UInt8 = 0x40
    static let counter32: UInt8 = 0x41
    static let gauge32: UInt8 = 0x42
    static let timeTicks: UInt8 = 0x43
    static let opaque: UInt8 = 0x44
    static let counter64: UInt8 = 0x46
    static let noSuchObject: UInt8 = 0x80
    static let noSuchInstance: UInt8 = 0x81
    static let endOfMibView: UInt8 = 0x82
    static let getRequest: UInt8 = 0xA0
    static let getNextRequest: UInt8 = 0xA1
    static let getResponse: UInt8 = 0xA2
}

enum BERWriter {
    static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    static func tlv(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        [tag] + length(body.count) + body
    }

    static func integer(_ value: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat {
            bytes.insert(UInt8(truncatingIfNeeded: rest), at: 0)
            rest >>= 8
        } while !((rest == 0 && bytes[0] & 0x80 == 0) || (rest == -1 && bytes[0] & 0x80 != 0))
        return tlv(Tag.integer, bytes)
    }

    static func octets(_ bytes: [UInt8]) -> [UInt8] { tlv(Tag.octetString, bytes) }

    static func null() -> [UInt8] { [Tag.null, 0] }

    static func objectID(_ oid: OID) -> [UInt8] {
        let parts = oid.components
        var body: [UInt8] = [UInt8(parts[0] * 40 + parts[1])]
        for part in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(part & 0x7F)]
            var rest = part >> 7
            while rest > 0 {
                chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            body += chunk
        }
        return tlv(Tag.objectID, body)
    }
}

struct BERReader {
    private let bytes: [UInt8]
    private(set) var position: Int
    private let end: Int

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        position = 0
        end = bytes.count
    }

    private init(bytes: [UInt8], position: Int, end: Int) {
        self.bytes = bytes
        self.position = position
        self.end = end
    }

    var isAtEnd: Bool { position >= end }

    mutating func next() throws -> (tag: UInt8, body: ArraySlice<UInt8>) {
        guard position < end else { throw SNMPError.truncated }
        let tag = bytes[position]
        guard tag & 0x1F != 0x1F else { throw SNMPError.malformed("multi-byte tag") }
        var cursor = position + 1
        guard cursor < end else { throw SNMPError.truncated }
        var count = Int(bytes[cursor])
        cursor += 1
        if count & 0x80 != 0 {
            let width = count & 0x7F
            guard width != 0 else { throw SNMPError.malformed("indefinite length") }
            guard width <= 4 else { throw SNMPError.malformed("length too wide") }
            guard cursor + width <= end else { throw SNMPError.truncated }
            count = 0
            for index in 0..<width { count = count << 8 | Int(bytes[cursor + index]) }
            cursor += width
        }
        guard count <= end - cursor else { throw SNMPError.truncated }
        position = cursor + count
        return (tag, bytes[cursor..<cursor + count])
    }

    mutating func expect(_ tag: UInt8) throws -> ArraySlice<UInt8> {
        let element = try next()
        guard element.tag == tag else { throw SNMPError.malformed("unexpected tag \(element.tag)") }
        return element.body
    }

    mutating func expectInteger() throws -> Int {
        try BERReader.integer(try expect(Tag.integer))
    }

    func child(_ body: ArraySlice<UInt8>) -> BERReader {
        BERReader(bytes: bytes, position: body.startIndex, end: body.endIndex)
    }

    static func integer(_ body: ArraySlice<UInt8>) throws -> Int {
        guard !body.isEmpty, body.count <= 8 else { throw SNMPError.malformed("integer size") }
        var value = body.first! & 0x80 != 0 ? -1 : 0
        for byte in body { value = value << 8 | Int(byte) }
        return value
    }

    static func unsigned(_ body: ArraySlice<UInt8>) throws -> Int {
        guard !body.isEmpty, body.count <= 9 else { throw SNMPError.malformed("unsigned size") }
        var value = 0
        for byte in body {
            guard value <= Int.max >> 8 else { throw SNMPError.malformed("unsigned overflow") }
            value = value << 8 | Int(byte)
        }
        return value
    }

    static func objectID(_ body: ArraySlice<UInt8>) throws -> OID {
        guard let first = body.first else { throw SNMPError.malformed("empty oid") }
        var parts = [Int(first) / 40, Int(first) % 40]
        if first >= 80 { parts = [2, Int(first) - 80] }
        var value = 0
        var open = false
        for byte in body.dropFirst() {
            guard value <= Int.max >> 7 else { throw SNMPError.malformed("oid overflow") }
            value = value << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                parts.append(value)
                value = 0
                open = false
            } else {
                open = true
            }
        }
        guard !open else { throw SNMPError.truncated }
        return OID(parts)
    }
}
