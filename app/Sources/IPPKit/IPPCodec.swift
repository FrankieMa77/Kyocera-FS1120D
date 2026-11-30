import Foundation

enum IPPTag {
    static let endOfAttributes: UInt8 = 0x03
    static let unsupported: UInt8 = 0x10
    static let unknown: UInt8 = 0x12
    static let noValue: UInt8 = 0x13
    static let integer: UInt8 = 0x21
    static let boolean: UInt8 = 0x22
    static let enumeration: UInt8 = 0x23
    static let octetString: UInt8 = 0x30
    static let dateTime: UInt8 = 0x31
    static let resolution: UInt8 = 0x32
    static let rangeOfInteger: UInt8 = 0x33
    static let begCollection: UInt8 = 0x34
    static let textWithLanguage: UInt8 = 0x35
    static let nameWithLanguage: UInt8 = 0x36
    static let endCollection: UInt8 = 0x37
    static let text: UInt8 = 0x41
    static let name: UInt8 = 0x42
    static let keyword: UInt8 = 0x44
    static let uri: UInt8 = 0x45
    static let uriScheme: UInt8 = 0x46
    static let charset: UInt8 = 0x47
    static let naturalLanguage: UInt8 = 0x48
    static let mimeMediaType: UInt8 = 0x49
    static let memberAttrName: UInt8 = 0x4A
}

public enum IPPEncoder {
    public static func encode(_ message: IPPMessage) throws -> Data {
        var out = Data()
        out.append(message.versionMajor)
        out.append(message.versionMinor)
        append16(&out, message.code)
        append32(&out, UInt32(bitPattern: message.requestID))
        for group in message.groups {
            guard group.tag >= 0x01, group.tag <= 0x0F, group.tag != IPPTag.endOfAttributes else {
                throw IPPError.invalidRequest("group tag")
            }
            out.append(group.tag)
            for attribute in group.attributes {
                try encode(attribute, into: &out, depth: 0)
            }
        }
        out.append(IPPTag.endOfAttributes)
        out.append(message.payload)
        return out
    }

    private static func encode(_ attribute: IPPAttribute, into out: inout Data, depth: Int) throws {
        guard !attribute.values.isEmpty, !attribute.name.isEmpty else { throw IPPError.invalidRequest(attribute.name) }
        for (index, value) in attribute.values.enumerated() {
            try encode(value, name: index == 0 ? attribute.name : "", into: &out, depth: depth)
        }
    }

    private static func encode(_ value: IPPValue, name: String, into out: inout Data, depth: Int) throws {
        let nameBytes = Data(name.utf8)
        guard nameBytes.count <= Int(UInt16.max) else { throw IPPError.oversized }

        func emit(_ tag: UInt8, _ payload: Data) throws {
            guard payload.count <= Int(UInt16.max) else { throw IPPError.oversized }
            out.append(tag)
            append16(&out, UInt16(nameBytes.count))
            out.append(nameBytes)
            append16(&out, UInt16(payload.count))
            out.append(payload)
        }

        func string(_ tag: UInt8, _ text: String) throws { try emit(tag, Data(text.utf8)) }

        switch value {
        case .integer(let number): try emit(IPPTag.integer, int32Data(number))
        case .enumeration(let number): try emit(IPPTag.enumeration, int32Data(number))
        case .boolean(let flag): try emit(IPPTag.boolean, Data([flag ? 1 : 0]))
        case .keyword(let text): try string(IPPTag.keyword, text)
        case .text(let text): try string(IPPTag.text, text)
        case .name(let text): try string(IPPTag.name, text)
        case .uri(let text): try string(IPPTag.uri, text)
        case .uriScheme(let text): try string(IPPTag.uriScheme, text)
        case .charset(let text): try string(IPPTag.charset, text)
        case .naturalLanguage(let text): try string(IPPTag.naturalLanguage, text)
        case .mimeMediaType(let text): try string(IPPTag.mimeMediaType, text)
        case .textWithLanguage(let language, let text):
            try emit(IPPTag.textWithLanguage, try languagePair(language, text))
        case .nameWithLanguage(let language, let text):
            try emit(IPPTag.nameWithLanguage, try languagePair(language, text))
        case .resolution(let cross, let feed, let units):
            var data = int32Data(cross)
            data.append(int32Data(feed))
            data.append(UInt8(bitPattern: units))
            try emit(IPPTag.resolution, data)
        case .rangeOfInteger(let lower, let upper):
            var data = int32Data(lower)
            data.append(int32Data(upper))
            try emit(IPPTag.rangeOfInteger, data)
        case .dateTime(let date):
            var data = Data()
            append16(&data, date.year)
            data.append(contentsOf: [date.month, date.day, date.hour, date.minute, date.second, date.decisecond,
                                     date.directionFromUTC, date.hoursFromUTC, date.minutesFromUTC])
            try emit(IPPTag.dateTime, data)
        case .octetString(let data): try emit(IPPTag.octetString, data)
        case .noValue: try emit(IPPTag.noValue, Data())
        case .unknown: try emit(IPPTag.unknown, Data())
        case .unsupported: try emit(IPPTag.unsupported, Data())
        case .other(let tag, let data): try emit(tag, data)
        case .collection(let members):
            guard depth < IPPDecoder.maxDepth else { throw IPPError.oversized }
            try emit(IPPTag.begCollection, Data())
            for member in members {
                guard !member.values.isEmpty else { throw IPPError.invalidRequest(member.name) }
                let memberName = Data(member.name.utf8)
                guard memberName.count <= Int(UInt16.max) else { throw IPPError.oversized }
                out.append(IPPTag.memberAttrName)
                append16(&out, 0)
                append16(&out, UInt16(memberName.count))
                out.append(memberName)
                for memberValue in member.values {
                    try encode(memberValue, name: "", into: &out, depth: depth + 1)
                }
            }
            out.append(IPPTag.endCollection)
            append16(&out, 0)
            append16(&out, 0)
        }
    }

    private static func languagePair(_ language: String, _ text: String) throws -> Data {
        let languageBytes = Data(language.utf8)
        let textBytes = Data(text.utf8)
        guard languageBytes.count <= Int(UInt16.max), textBytes.count <= Int(UInt16.max) - languageBytes.count - 4 else {
            throw IPPError.oversized
        }
        var data = Data()
        append16(&data, UInt16(languageBytes.count))
        data.append(languageBytes)
        append16(&data, UInt16(textBytes.count))
        data.append(textBytes)
        return data
    }

    private static func int32Data(_ value: Int32) -> Data {
        var data = Data()
        append32(&data, UInt32(bitPattern: value))
        return data
    }

    private static func append16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xFF))
    }

    private static func append32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value >> 24))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }
}

public enum IPPDecoder {
    public static let maxDepth = 8
    public static let defaultMaxBytes = 32 * 1024 * 1024
    public static let maxAttributes = 200_000

    public static func decode(_ data: Data, maxBytes: Int = defaultMaxBytes) throws -> IPPMessage {
        guard data.count <= maxBytes else { throw IPPError.oversized }
        var reader = Reader(bytes: [UInt8](data))
        let major = try reader.u8()
        let minor = try reader.u8()
        guard major == 1 || major == 2 else { throw IPPError.malformed("version") }
        let code = try reader.u16()
        let requestID = Int32(bitPattern: try reader.u32())

        var groups: [IPPGroup] = []
        var current: IPPGroup?
        var total = 0
        var ended = false

        while !reader.atEnd {
            let tag = try reader.u8()
            if tag == IPPTag.endOfAttributes {
                ended = true
                break
            }
            if tag < 0x10 {
                guard tag != 0x00 else { throw IPPError.malformed("group tag") }
                if let group = current { groups.append(group) }
                current = IPPGroup(tag: tag, attributes: [])
                continue
            }
            guard var group = current else { throw IPPError.malformed("value outside group") }
            let name = try reader.string(length: Int(try reader.u16()))
            let value = try readValue(tag: tag, reader: &reader, depth: 0)
            total += 1
            guard total <= maxAttributes else { throw IPPError.oversized }
            if name.isEmpty {
                guard !group.attributes.isEmpty else { throw IPPError.malformed("orphan value") }
                group.attributes[group.attributes.count - 1].values.append(value)
            } else {
                group.attributes.append(IPPAttribute(name, [value]))
            }
            current = group
        }
        guard ended else { throw IPPError.truncated }
        if let group = current { groups.append(group) }
        let payload = Data(reader.remaining())
        return IPPMessage(versionMajor: major, versionMinor: minor, code: code, requestID: requestID, groups: groups,
                          payload: payload)
    }

    private static func readValue(tag: UInt8, reader: inout Reader, depth: Int) throws -> IPPValue {
        let length = Int(try reader.u16())
        if tag == IPPTag.begCollection {
            guard length == 0 else { throw IPPError.malformed("collection start") }
            return .collection(try readCollection(reader: &reader, depth: depth + 1))
        }
        var body = Reader(bytes: try reader.bytes(length))
        switch tag {
        case IPPTag.integer:
            return .integer(try body.exactInt32(length))
        case IPPTag.enumeration:
            return .enumeration(try body.exactInt32(length))
        case IPPTag.boolean:
            guard length == 1 else { throw IPPError.malformed("boolean") }
            return .boolean(try body.u8() != 0)
        case IPPTag.keyword: return .keyword(try body.string(length: length))
        case IPPTag.text: return .text(try body.string(length: length))
        case IPPTag.name: return .name(try body.string(length: length))
        case IPPTag.uri: return .uri(try body.string(length: length))
        case IPPTag.uriScheme: return .uriScheme(try body.string(length: length))
        case IPPTag.charset: return .charset(try body.string(length: length))
        case IPPTag.naturalLanguage: return .naturalLanguage(try body.string(length: length))
        case IPPTag.mimeMediaType: return .mimeMediaType(try body.string(length: length))
        case IPPTag.textWithLanguage:
            let language = try body.string(length: Int(try body.u16()))
            let text = try body.string(length: Int(try body.u16()))
            return .textWithLanguage(language: language, text: text)
        case IPPTag.nameWithLanguage:
            let language = try body.string(length: Int(try body.u16()))
            let name = try body.string(length: Int(try body.u16()))
            return .nameWithLanguage(language: language, name: name)
        case IPPTag.resolution:
            guard length == 9 else { throw IPPError.malformed("resolution") }
            let cross = Int32(bitPattern: try body.u32())
            let feed = Int32(bitPattern: try body.u32())
            return .resolution(cross: cross, feed: feed, units: Int8(bitPattern: try body.u8()))
        case IPPTag.rangeOfInteger:
            guard length == 8 else { throw IPPError.malformed("range") }
            let lower = Int32(bitPattern: try body.u32())
            return .rangeOfInteger(lower: lower, upper: Int32(bitPattern: try body.u32()))
        case IPPTag.dateTime:
            guard length == 11 else { throw IPPError.malformed("dateTime") }
            return .dateTime(IPPDateTime(
                year: try body.u16(), month: try body.u8(), day: try body.u8(), hour: try body.u8(),
                minute: try body.u8(), second: try body.u8(), decisecond: try body.u8(),
                directionFromUTC: try body.u8(), hoursFromUTC: try body.u8(), minutesFromUTC: try body.u8()))
        case IPPTag.octetString: return .octetString(Data(body.remaining()))
        case IPPTag.noValue: return .noValue
        case IPPTag.unknown: return .unknown
        case IPPTag.unsupported: return .unsupported
        default: return .other(tag: tag, data: Data(body.remaining()))
        }
    }

    private static func readCollection(reader: inout Reader, depth: Int) throws -> [IPPAttribute] {
        guard depth <= maxDepth else { throw IPPError.oversized }
        var members: [IPPAttribute] = []
        while true {
            let tag = try reader.u8()
            guard try reader.u16() == 0 else { throw IPPError.malformed("collection member name") }
            if tag == IPPTag.endCollection {
                guard try reader.u16() == 0 else { throw IPPError.malformed("collection end") }
                return members
            }
            guard tag == IPPTag.memberAttrName else { throw IPPError.malformed("collection member") }
            let memberName = try reader.string(length: Int(try reader.u16()))
            var values: [IPPValue] = []
            while true {
                let next = try reader.peek()
                if next == IPPTag.memberAttrName || next == IPPTag.endCollection { break }
                _ = try reader.u8()
                guard try reader.u16() == 0 else { throw IPPError.malformed("collection value name") }
                values.append(try readValue(tag: next, reader: &reader, depth: depth))
            }
            guard !values.isEmpty, !memberName.isEmpty else { throw IPPError.malformed("collection member value") }
            members.append(IPPAttribute(memberName, values))
            guard members.count <= maxAttributes else { throw IPPError.oversized }
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        var atEnd: Bool { offset >= bytes.count }

        func peek() throws -> UInt8 {
            guard offset < bytes.count else { throw IPPError.truncated }
            return bytes[offset]
        }

        mutating func u8() throws -> UInt8 {
            guard offset < bytes.count else { throw IPPError.truncated }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func u16() throws -> UInt16 {
            let high = UInt16(try u8())
            return (high << 8) | UInt16(try u8())
        }

        mutating func u32() throws -> UInt32 {
            var value: UInt32 = 0
            for _ in 0..<4 { value = (value << 8) | UInt32(try u8()) }
            return value
        }

        mutating func exactInt32(_ length: Int) throws -> Int32 {
            guard length == 4 else { throw IPPError.malformed("integer length") }
            return Int32(bitPattern: try u32())
        }

        mutating func bytes(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - offset else { throw IPPError.truncated }
            defer { offset += count }
            return Array(bytes[offset..<offset + count])
        }

        mutating func string(length: Int) throws -> String {
            String(decoding: try bytes(length), as: UTF8.self)
        }

        func remaining() -> [UInt8] { Array(bytes[offset...]) }
    }
}
