import Foundation
import Testing
@testable import SNMPKit

@Suite struct MalformedTests {
    private func sample() throws -> [UInt8] {
        [UInt8](try Fixtures.data("awake/1.3.6.1.2.1.43.11.1.1.6.1.1.reply.bin"))
    }

    @Test func everyTruncationIsRejected() throws {
        let bytes = try sample()
        for length in 0..<bytes.count {
            #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data(bytes.prefix(length))) }
        }
    }

    @Test func everyTruncationOfRequestIsRejected() throws {
        let bytes = [UInt8](try Fixtures.data("get-status.request.bin"))
        for length in 0..<bytes.count {
            #expect(throws: SNMPError.self) { try SNMPCodec.decodeRequest(Data(bytes.prefix(length))) }
        }
    }

    @Test func trailingBytesAreRejected() throws {
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data(try sample() + [0])) }
    }

    @Test func lengthBeyondBufferIsRejected() throws {
        var bytes = try sample()
        bytes[1] = 0x7F
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data(bytes)) }
    }

    @Test func indefiniteLengthIsRejected() throws {
        var bytes = try sample()
        bytes[1] = 0x80
        #expect(throws: SNMPError.malformed("indefinite length")) { try SNMPCodec.decodeResponse(Data(bytes)) }
    }

    @Test func versionTwoIsRejected() throws {
        var bytes = try sample()
        bytes[4] = 1
        #expect(throws: SNMPError.unsupportedVersion(1)) { try SNMPCodec.decodeResponse(Data(bytes)) }
    }

    @Test func requestIsNotAResponse() throws {
        #expect(throws: SNMPError.notAResponse) { try SNMPCodec.decodeResponse(try Fixtures.data("get-status.request.bin")) }
    }

    @Test func emptyAndGarbageAreRejected() {
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data()) }
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data([0xFF, 0xFF, 0xFF])) }
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data("hello".utf8)) }
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data([0x30, 0x00])) }
    }

    @Test func oversizedIntegerIsRejected() {
        let binds = BERWriter.tlv(Tag.sequence, BERWriter.tlv(Tag.sequence,
            BERWriter.objectID(PrinterMIB.printerStatus) + BERWriter.tlv(Tag.integer, [UInt8](repeating: 1, count: 12))))
        let pdu = BERWriter.tlv(Tag.getResponse, BERWriter.integer(1) + BERWriter.integer(0) + BERWriter.integer(0) + binds)
        let message = BERWriter.tlv(Tag.sequence, BERWriter.integer(0) + BERWriter.octets(Array("public".utf8)) + pdu)
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data(message)) }
    }

    @Test func danglingOIDContinuationIsRejected() {
        let binds = BERWriter.tlv(Tag.sequence, BERWriter.tlv(Tag.sequence, BERWriter.tlv(Tag.objectID, [0x2B, 0x81]) + BERWriter.null()))
        let pdu = BERWriter.tlv(Tag.getResponse, BERWriter.integer(1) + BERWriter.integer(0) + BERWriter.integer(0) + binds)
        let message = BERWriter.tlv(Tag.sequence, BERWriter.integer(0) + BERWriter.octets(Array("public".utf8)) + pdu)
        #expect(throws: SNMPError.self) { try SNMPCodec.decodeResponse(Data(message)) }
    }
}
