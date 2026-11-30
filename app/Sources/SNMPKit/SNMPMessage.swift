import Foundation

public enum SNMPValue: Sendable, Equatable {
    case integer(Int)
    case unsigned(Int)
    case octets([UInt8])
    case objectID(OID)
    case null
    case noSuchObject
    case noSuchInstance
    case endOfMibView

    public var intValue: Int? {
        switch self {
        case .integer(let value), .unsigned(let value): value
        default: nil
        }
    }

    public var text: String? {
        guard case .octets(let bytes) = self else { return nil }
        let trimmed = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var isException: Bool {
        switch self {
        case .noSuchObject, .noSuchInstance, .endOfMibView: true
        default: false
        }
    }
}

public struct VarBind: Sendable, Equatable {
    public var oid: OID
    public var value: SNMPValue

    public init(oid: OID, value: SNMPValue) {
        self.oid = oid
        self.value = value
    }
}

public enum SNMPOperation: Sendable, Equatable {
    case get
    case getNext
}

public struct SNMPResponse: Sendable, Equatable {
    public var requestID: Int
    public var community: String
    public var errorStatus: Int
    public var errorIndex: Int
    public var varBinds: [VarBind]

    public init(requestID: Int, community: String = "public", errorStatus: Int = 0, errorIndex: Int = 0, varBinds: [VarBind]) {
        self.requestID = requestID
        self.community = community
        self.errorStatus = errorStatus
        self.errorIndex = errorIndex
        self.varBinds = varBinds
    }
}

public struct SNMPRequest: Sendable, Equatable {
    public var operation: SNMPOperation
    public var requestID: Int
    public var community: String
    public var oids: [OID]

    public init(operation: SNMPOperation, requestID: Int, community: String = "public", oids: [OID]) {
        self.operation = operation
        self.requestID = requestID
        self.community = community
        self.oids = oids
    }
}

public enum SNMPCodec {
    public static func encode(_ request: SNMPRequest) -> Data {
        let binds = request.oids.flatMap { BERWriter.tlv(Tag.sequence, BERWriter.objectID($0) + BERWriter.null()) }
        let tag = request.operation == .get ? Tag.getRequest : Tag.getNextRequest
        let pdu = BERWriter.tlv(tag, BERWriter.integer(request.requestID) + BERWriter.integer(0) + BERWriter.integer(0)
            + BERWriter.tlv(Tag.sequence, binds))
        return Data(wrap(request.community, pdu))
    }

    public static func encode(_ response: SNMPResponse) -> Data {
        let binds = response.varBinds.flatMap { bind in
            BERWriter.tlv(Tag.sequence, BERWriter.objectID(bind.oid) + encodeValue(bind.value))
        }
        let pdu = BERWriter.tlv(Tag.getResponse, BERWriter.integer(response.requestID) + BERWriter.integer(response.errorStatus)
            + BERWriter.integer(response.errorIndex) + BERWriter.tlv(Tag.sequence, binds))
        return Data(wrap(response.community, pdu))
    }

    public static func decodeRequest(_ data: Data) throws -> SNMPRequest {
        let message = try decodeMessage(data, expecting: [Tag.getRequest, Tag.getNextRequest])
        var reader = message.pdu
        let requestID = try reader.expectInteger()
        _ = try reader.expectInteger()
        _ = try reader.expectInteger()
        var list = reader.child(try reader.expect(Tag.sequence))
        guard reader.isAtEnd else { throw SNMPError.malformed("trailing bytes in pdu") }
        var oids: [OID] = []
        while !list.isAtEnd {
            var entry = list.child(try list.expect(Tag.sequence))
            oids.append(try BERReader.objectID(try entry.expect(Tag.objectID)))
            _ = try entry.next()
        }
        return SNMPRequest(operation: message.tag == Tag.getRequest ? .get : .getNext, requestID: requestID,
                           community: message.community, oids: oids)
    }

    public static func decodeResponse(_ data: Data) throws -> SNMPResponse {
        let message = try decodeMessage(data, expecting: [Tag.getResponse])
        var reader = message.pdu
        let requestID = try reader.expectInteger()
        let status = try reader.expectInteger()
        let index = try reader.expectInteger()
        var list = reader.child(try reader.expect(Tag.sequence))
        guard reader.isAtEnd else { throw SNMPError.malformed("trailing bytes in pdu") }
        var binds: [VarBind] = []
        while !list.isAtEnd {
            var entry = list.child(try list.expect(Tag.sequence))
            let oid = try BERReader.objectID(try entry.expect(Tag.objectID))
            let element = try entry.next()
            guard entry.isAtEnd else { throw SNMPError.malformed("trailing bytes in varbind") }
            binds.append(VarBind(oid: oid, value: try decodeValue(tag: element.tag, body: element.body)))
        }
        return SNMPResponse(requestID: requestID, community: message.community, errorStatus: status, errorIndex: index, varBinds: binds)
    }

    private static func wrap(_ community: String, _ pdu: [UInt8]) -> [UInt8] {
        BERWriter.tlv(Tag.sequence, BERWriter.integer(0) + BERWriter.octets(Array(community.utf8)) + pdu)
    }

    private static func decodeMessage(_ data: Data, expecting tags: [UInt8]) throws -> (community: String, tag: UInt8, pdu: BERReader) {
        var outer = BERReader([UInt8](data))
        let envelope = try outer.expect(Tag.sequence)
        guard outer.isAtEnd else { throw SNMPError.malformed("trailing bytes after message") }
        var reader = outer.child(envelope)
        let version = try reader.expectInteger()
        guard version == 0 else { throw SNMPError.unsupportedVersion(version) }
        let community = String(decoding: try reader.expect(Tag.octetString), as: UTF8.self)
        let element = try reader.next()
        guard reader.isAtEnd else { throw SNMPError.malformed("trailing bytes in message") }
        guard tags.contains(element.tag) else { throw SNMPError.notAResponse }
        return (community, element.tag, reader.child(element.body))
    }

    static func encodeValue(_ value: SNMPValue) -> [UInt8] {
        switch value {
        case .integer(let number): BERWriter.integer(number)
        case .unsigned(let number): unsignedTLV(number)
        case .octets(let bytes): BERWriter.octets(bytes)
        case .objectID(let oid): BERWriter.objectID(oid)
        case .null: BERWriter.null()
        case .noSuchObject: [Tag.noSuchObject, 0]
        case .noSuchInstance: [Tag.noSuchInstance, 0]
        case .endOfMibView: [Tag.endOfMibView, 0]
        }
    }

    private static func unsignedTLV(_ number: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = number
        repeat {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        } while rest > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return BERWriter.tlv(Tag.gauge32, bytes)
    }

    static func decodeValue(tag: UInt8, body: ArraySlice<UInt8>) throws -> SNMPValue {
        switch tag {
        case Tag.integer: return .integer(try BERReader.integer(body))
        case Tag.counter32, Tag.gauge32, Tag.timeTicks, Tag.counter64: return .unsigned(try BERReader.unsigned(body))
        case Tag.octetString, Tag.opaque, Tag.ipAddress: return .octets([UInt8](body))
        case Tag.objectID: return .objectID(try BERReader.objectID(body))
        case Tag.null:
            guard body.isEmpty else { throw SNMPError.malformed("null body") }
            return .null
        case Tag.noSuchObject: return .noSuchObject
        case Tag.noSuchInstance: return .noSuchInstance
        case Tag.endOfMibView: return .endOfMibView
        default: throw SNMPError.malformed("value tag \(tag)")
        }
    }
}
