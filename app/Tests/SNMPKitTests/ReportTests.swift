import Foundation
import KyoCore
import Testing
@testable import SNMPKit

@Suite struct ReportTests {
    private let endpoint = PrinterEndpoint(host: "card-example.local")
    private let stamp = Date(timeIntervalSince1970: 1_800_000_000)

    private func source(_ mib: [OID: SNMPValue]) -> SNMPStatusSource {
        SNMPStatusSource(now: { stamp }, transport: { _ in FakeAgent(.mib(mib)) })
    }

    @Test func awakeCaptureMapsToReport() async throws {
        let report = try await source(try Fixtures.awakeMIB()).report(for: endpoint)
        #expect(report.condition == .ready)
        #expect(report.source == .snmp)
        #expect(report.pages == 21980)
        #expect(report.tonerPercent == 81)
        #expect(report.wasteBox == .ok)
        #expect(report.displayText == "Ready")
        #expect(report.alerts == [DeviceAlert(code: 503, text: nil)])
        #expect(report.checkedAt == stamp)
        #expect(report.trays == [TrayStatus(name: "MP Tray", capacity: 50, level: 0), TrayStatus(name: "Cassette 1", capacity: 250, level: -3)])
        #expect(report.emptyTrays.map(\.name) == ["MP Tray"])
        #expect(report.trays[1].hasPaper == true)
    }

    @Test func sleepingDisplayMapsToSleeping() async throws {
        var mib = try Fixtures.awakeMIB()
        mib[PrinterMIB.displayText.appending(1, 1)] = .octets(Array("Sleeping".utf8))
        #expect(try await source(mib).report(for: endpoint).condition == .sleeping)
    }

    @Test func printingStatus() async throws {
        var mib = try Fixtures.awakeMIB()
        mib[PrinterMIB.printerStatus] = .integer(4)
        #expect(try await source(mib).report(for: endpoint).condition == .printing)
    }

    @Test func jamBitWins() async throws {
        var mib = try Fixtures.awakeMIB()
        mib[PrinterMIB.printerStatus] = .integer(4)
        mib[PrinterMIB.detectedErrorState] = .octets([0b0000_0100])
        let report = try await source(mib).report(for: endpoint)
        #expect(report.condition == .jam)
        #expect(report.needsAttention)
    }

    @Test func missingOptionalDataStillReports() async throws {
        var mib = try Fixtures.awakeMIB()
        for key in mib.keys where key.hasPrefix(OID("1.3.6.1.2.1.43")!) { mib[key] = nil }
        let report = try await source(mib).report(for: endpoint)
        #expect(report.condition == .ready)
        #expect(report.pages == nil)
        #expect(report.tonerPercent == nil)
        #expect(report.wasteBox == .unknown)
        #expect(report.trays.isEmpty)
    }

    @Test func emptyPrinterMIBFailsLoudly() async throws {
        await #expect(throws: SNMPError.self) { try await source([:]).report(for: endpoint) }
    }

    @Test func unreachablePrinterTimesOut() async throws {
        let unreachable = SNMPStatusSource(transport: { _ in FakeAgent(.timeouts(10, then: [:])) })
        await #expect(throws: SNMPError.timeout) { try await unreachable.report(for: endpoint) }
    }

    @Test(arguments: [
        ([UInt8]([0x20]), DeviceCondition.tonerLow, 3),
        ([0x80], .ready, 3),
        ([0x40], .paperOut, 3),
        ([0x10], .tonerEmpty, 3),
        ([0x08], .coverOpen, 3),
        ([0x04], .jam, 3),
        ([0x02], .offline, 3),
        ([0x01], .unknown(raw: "serviceRequested"), 3),
        ([0x00, 0x04], .paperOut, 3),
        ([0x20], .printing, 4),
        ([], .ready, 3),
        ([], .unknown(raw: "hrPrinterStatus=2"), 2),
    ])
    func bitsMapToConditions(bits: [UInt8], expected: DeviceCondition, status: Int) {
        #expect(ReportMapper.condition(status: status, bits: bits, displayText: nil) == expected)
    }

    @Test func bitPositionsFollowTheStandard() {
        let expected: [PrinterErrorBit: [UInt8]] = [
            .lowPaper: [0x80], .noPaper: [0x40], .lowToner: [0x20], .noToner: [0x10],
            .doorOpen: [0x08], .jammed: [0x04], .offline: [0x02], .serviceRequested: [0x01],
            .inputTrayMissing: [0, 0x80], .inputTrayEmpty: [0, 0x04], .overduePreventMaintenance: [0, 0x02],
        ]
        for (bit, bytes) in expected {
            #expect(bit.isSet(in: bytes))
            #expect(PrinterErrorBit.allCases.filter { $0.isSet(in: bytes) } == [bit])
        }
    }

    @Test func wasteBoxLevels() {
        var snapshot = SNMPSnapshot(status: 3)
        func row(level: Int, max: Int) -> SNMPRow {
            SNMPRow(index: [1, 2], values: [PrinterMIB.suppliesType: .integer(4), PrinterMIB.suppliesLevel: .integer(level), PrinterMIB.suppliesMax: .integer(max)])
        }
        snapshot.supplies = [row(level: 100, max: 100)]
        #expect(ReportMapper.report(snapshot, checkedAt: nil).wasteBox == .full)
        snapshot.supplies = [row(level: 95, max: 100)]
        #expect(ReportMapper.report(snapshot, checkedAt: nil).wasteBox == .nearFull)
        snapshot.supplies = [row(level: 10, max: 100)]
        #expect(ReportMapper.report(snapshot, checkedAt: nil).wasteBox == .ok)
    }
}
