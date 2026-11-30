import Foundation
import KyoCore
import Testing
@testable import IPPKit

@Suite struct IPPCodecTests {
    static let uri = "ipp://localhost/printers/Kyocera_FS_1120D"

    @Test func getPrinterAttributesRequestMatchesGolden() throws {
        let message = IPPRequests.getPrinterAttributes(requestID: 1, printerURI: Self.uri, user: "user")
        #expect(try IPPEncoder.encode(message) == Fixtures.data("get-printer-attributes.request.bin"))
    }

    @Test func getJobsCompletedRequestMatchesGolden() throws {
        let message = IPPRequests.getJobs(requestID: 1, printerURI: Self.uri, user: "user", which: .completed)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("get-jobs-completed.request.bin"))
    }

    @Test func getJobsActiveRequestMatchesGolden() throws {
        let message = IPPRequests.getJobs(requestID: 1, printerURI: Self.uri, user: "user", which: .active)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("get-jobs-active.request.bin"))
    }

    @Test func printJobRequestMatchesGolden() throws {
        let ticket = PrintTicket(copies: 2, sides: .twoSidedLongEdge, pageRanges: "1-3,5", tray: "Cassette", holdUntilReleased: true)
        let message = IPPRequests.printJob(requestID: 1, printerURI: Self.uri, user: "user", jobName: "Report",
                                           document: Data("%PDF-1.4\n%%EOF\n".utf8), options: ticket.options)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("print-job.request.bin"))
    }

    @Test func cancelJobRequestMatchesGolden() throws {
        let message = try IPPRequests.cancelJob(requestID: 2, printerURI: Self.uri, user: "user", jobID: 41)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("cancel-job.request.bin"))
    }

    @Test func cancelJobRejectsInvalidID() {
        #expect(throws: IPPError.self) { try IPPRequests.cancelJob(requestID: 1, printerURI: Self.uri, user: "user", jobID: 0) }
    }

    @Test func cupsGetPrintersRequestMatchesGolden() throws {
        #expect(try IPPEncoder.encode(IPPRequests.cupsGetPrinters(requestID: 1)) == Fixtures.data("cups-get-printers.request.bin"))
    }

    @Test func cupsGetPPDRequestMatchesGolden() throws {
        let message = IPPRequests.cupsGetPPD(requestID: 2, printerURI: Self.uri)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("cups-get-ppd.request.bin"))
    }

    @Test func recordedRequestsRoundTrip() throws {
        for name in ["get-printer-attributes.request.bin", "get-jobs-completed.request.bin", "get-jobs-active.request.bin", "print-job.request.bin", "cancel-job.request.bin", "cups-get-printers.request.bin", "cups-get-ppd.request.bin"] {
            let data = try Fixtures.data(name)
            let decoded = try IPPDecoder.decode(data)
            #expect(try IPPEncoder.encode(decoded) == data)
        }
    }

    @Test func recordedResponsesRoundTrip() throws {
        for name in ["get-printer-attributes.response.bin", "get-printer-attributes-stopped.response.bin", "get-jobs-completed.response.bin", "get-jobs-active.response.bin", "cups-get-printers.response.bin", "print-job.response.bin"] {
            let data = try Fixtures.data(name)
            let decoded = try IPPDecoder.decode(data)
            let again = try IPPDecoder.decode(IPPEncoder.encode(decoded))
            #expect(again == decoded)
        }
    }

    @Test func everyValueKindRoundTrips() throws {
        let date = IPPDateTime(year: 2026, month: 11, day: 27, hour: 10, minute: 20, second: 30, decisecond: 4)
        let attributes: [IPPAttribute] = [
            IPPAttribute("a-int", .integer(-7)),
            IPPAttribute("a-bool", .boolean(true)),
            IPPAttribute("a-enum", .enumeration(5)),
            IPPAttribute("a-keyword", [.keyword("one"), .keyword("two")]),
            IPPAttribute("a-text", .text("hello")),
            IPPAttribute("a-name", .name("name")),
            IPPAttribute("a-textlang", .textWithLanguage(language: "en", text: "hi")),
            IPPAttribute("a-namelang", .nameWithLanguage(language: "ru", name: "имя")),
            IPPAttribute("a-uri", .uri("ipp://h/p")),
            IPPAttribute("a-scheme", .uriScheme("ipp")),
            IPPAttribute("a-charset", .charset("utf-8")),
            IPPAttribute("a-lang", .naturalLanguage("en")),
            IPPAttribute("a-mime", .mimeMediaType("application/pdf")),
            IPPAttribute("a-res", .resolution(cross: 600, feed: 1200, units: 3)),
            IPPAttribute("a-range", .rangeOfInteger(lower: 1, upper: 9)),
            IPPAttribute("a-date", .dateTime(date)),
            IPPAttribute("a-octets", .octetString(Data([0, 1, 2, 255]))),
            IPPAttribute("a-novalue", .noValue),
            IPPAttribute("a-unknown", .unknown),
            IPPAttribute("a-unsupported", .unsupported),
            IPPAttribute("a-collection", [
                .collection([
                    IPPAttribute("x", .integer(1)),
                    IPPAttribute("y", [.keyword("k"), .keyword("l")]),
                    IPPAttribute("nested", .collection([IPPAttribute("z", .boolean(false))])),
                ]),
                .collection([IPPAttribute("x", .integer(2))]),
            ]),
        ]
        let message = IPPMessage(code: 0x000B, requestID: 99, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: attributes),
            IPPGroup(tag: IPPGroup.printer, attributes: [IPPAttribute("p", .integer(1))]),
        ], payload: Data([0x25, 0x50, 0x44, 0x46]))
        let decoded = try IPPDecoder.decode(IPPEncoder.encode(message))
        #expect(decoded == message)
    }

    @Test func everyStrictPrefixOfAResponseThrows() throws {
        for name in ["get-printer-attributes.response.bin", "get-jobs-active.response.bin"] {
            let data = try Fixtures.data(name)
            for length in 0..<data.count {
                #expect(throws: IPPError.self) { try IPPDecoder.decode(data.prefix(length)) }
            }
        }
    }

    @Test func truncatedLargeResponseThrowsAtSampledOffsets() throws {
        let data = try Fixtures.data("get-jobs-completed.response.bin")
        for length in stride(from: 0, to: data.count, by: 97) {
            #expect(throws: IPPError.self) { try IPPDecoder.decode(data.prefix(length)) }
        }
    }

    @Test func lengthBeyondInputThrows() {
        var bytes: [UInt8] = [2, 0, 0, 0, 0, 0, 0, 1, 0x01, 0x47, 0, 0xFF, 0x00]
        bytes.append(contentsOf: [0xFF, 0xFF])
        bytes.append(contentsOf: Array("utf-8".utf8))
        #expect(throws: IPPError.truncated) { try IPPDecoder.decode(Data(bytes)) }
    }

    @Test func oversizedInputThrows() throws {
        let data = try Fixtures.data("get-printer-attributes.response.bin")
        #expect(throws: IPPError.oversized) { try IPPDecoder.decode(data, maxBytes: 100) }
    }

    @Test func deeplyNestedCollectionThrows() {
        var bytes: [UInt8] = [2, 0, 0, 0, 0, 0, 0, 1, 0x01]
        bytes.append(contentsOf: [0x34, 0, 1, 0x61, 0, 0])
        for _ in 0..<64 {
            bytes.append(contentsOf: [0x4A, 0, 0, 0, 1, 0x62, 0x34, 0, 0, 0, 0])
        }
        #expect(throws: IPPError.self) { try IPPDecoder.decode(Data(bytes)) }
    }

    @Test func garbageThrowsWithoutCrashing() {
        #expect(throws: IPPError.self) { try IPPDecoder.decode(Data()) }
        #expect(throws: IPPError.self) { try IPPDecoder.decode(Data([9, 9, 0, 0, 0, 0, 0, 0, 3])) }
        #expect(throws: IPPError.self) { try IPPDecoder.decode(Data([2, 0, 0, 0, 0, 0, 0, 1, 0x21, 0, 0, 0, 0, 3])) }
        #expect(throws: IPPError.self) { try IPPDecoder.decode(Data([2, 0, 0, 0, 0, 0, 0, 1, 0x01, 0x21, 0, 0, 0, 1, 7, 3])) }
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let length = Int.random(in: 0..<200, using: &generator)
            let noise = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            _ = try? IPPDecoder.decode(noise)
        }
    }

    @Test func encoderRejectsEmptyAndOversized() {
        let empty = IPPMessage(code: 0x0B, requestID: 1, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [IPPAttribute("x", [])]),
        ])
        #expect(throws: IPPError.self) { try IPPEncoder.encode(empty) }
        let huge = IPPMessage(code: 0x0B, requestID: 1, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [IPPAttribute("x", .text(String(repeating: "a", count: 70_000)))]),
        ])
        #expect(throws: IPPError.oversized) { try IPPEncoder.encode(huge) }
    }
}
