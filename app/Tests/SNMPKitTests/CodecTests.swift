import Foundation
import Testing
@testable import SNMPKit

@Suite struct CodecTests {
    @Test func requestMatchesGoldenBytes() throws {
        let request = SNMPRequest(operation: .get, requestID: 1, oids: [PrinterMIB.printerStatus, PrinterMIB.detectedErrorState])
        #expect(SNMPCodec.encode(request) == (try Fixtures.data("get-status.request.bin")))
    }

    @Test func getNextRequestMatchesGoldenBytes() throws {
        let request = SNMPRequest(operation: .getNext, requestID: 7, oids: [PrinterMIB.suppliesLevel])
        #expect(SNMPCodec.encode(request) == (try Fixtures.data("getnext-toner.request.bin")))
    }

    @Test func goldenRequestDecodes() throws {
        let request = try SNMPCodec.decodeRequest(try Fixtures.data("get-status.request.bin"))
        #expect(request.operation == .get)
        #expect(request.requestID == 1)
        #expect(request.community == "public")
        #expect(request.oids.map(\.description) == ["1.3.6.1.2.1.25.3.5.1.1.1", "1.3.6.1.2.1.25.3.5.1.2.1"])
    }

    @Test func everyCaptureFixtureDecodes() throws {
        let files = try Fixtures.awakeFiles()
        #expect(files.count == 91)
        for name in files {
            let response = try SNMPCodec.decodeResponse(try Fixtures.data("awake/\(name)"))
            #expect(response.requestID == 1)
            #expect(response.errorStatus == 0)
            #expect("\(response.varBinds[0].oid).reply.bin" == name)
        }
    }

    @Test func captureValuesDecodeExactly() throws {
        let mib = try Fixtures.awakeMIB()
        #expect(mib[PrinterMIB.printerStatus] == .integer(3))
        #expect(mib[PrinterMIB.detectedErrorState] == .octets([0]))
        #expect(mib[PrinterMIB.lifeCount] == .unsigned(21980))
        #expect(mib[PrinterMIB.suppliesLevel.appending(1, 2)] == .integer(-3))
        #expect(mib[PrinterMIB.inputLevel.appending(1, 1)] == .integer(0))
        #expect(mib[PrinterMIB.suppliesDescription.appending(1, 1)]?.text == "TK-160")
        #expect(mib[PrinterMIB.displayText.appending(1, 1)]?.text == "Ready")
        #expect(mib[OID("1.3.6.1.2.1.25.3.2.1.2.1")!] == .objectID(OID("1.3.6.1.2.1.25.3.1.5")!))
    }

    @Test func reencodingReproducesIntegerAndStringFixtures() throws {
        for name in try Fixtures.awakeFiles() {
            let bytes = try Fixtures.data("awake/\(name)")
            let response = try SNMPCodec.decodeResponse(bytes)
            if case .unsigned = response.varBinds[0].value { continue }
            #expect(SNMPCodec.encode(response) == bytes)
        }
    }

    @Test func remoteErrorFixtureDecodes() throws {
        let response = try SNMPCodec.decodeResponse(try Fixtures.data("no-such-name.reply.bin"))
        #expect(response.errorStatus == 2)
    }

    @Test func integerEdgeCasesRoundTrip() throws {
        for value in [0, 1, 127, 128, 255, 256, -1, -128, -129, 32767, 32768, -3, 2_147_483_647, -2_147_483_648] {
            let response = SNMPResponse(requestID: 5, varBinds: [VarBind(oid: PrinterMIB.printerStatus, value: .integer(value))])
            #expect(try SNMPCodec.decodeResponse(SNMPCodec.encode(response)).varBinds[0].value == .integer(value))
        }
    }

    @Test func largeSubidentifiersAndLongStringsRoundTrip() throws {
        let oid = OID([1, 3, 6, 1, 4, 1, 1347, 300_000, 16_384, 127, 128])
        let text = [UInt8](repeating: 0x41, count: 300)
        let response = SNMPResponse(requestID: 70_000, varBinds: [VarBind(oid: oid, value: .octets(text))])
        let decoded = try SNMPCodec.decodeResponse(SNMPCodec.encode(response))
        #expect(decoded == response)
    }

    @Test func oidParsing() {
        #expect(OID("1.3.6.1.2.1.43")?.components == [1, 3, 6, 1, 2, 1, 43])
        #expect(OID("1") == nil)
        #expect(OID("1..3") == nil)
        #expect(OID("3.1") == nil)
        #expect(OID("1.40") == nil)
        #expect(OID("a.b") == nil)
        #expect(OID("1.3.6")! < OID("1.3.6.1")!)
        #expect(OID("1.3.6.1.2")!.hasPrefix(OID("1.3.6")!))
        #expect(!OID("1.3.7")!.hasPrefix(OID("1.3.6")!))
    }
}
