import Foundation
import Testing
@testable import KyoCore

@Suite struct DeviceReportTests {
    @Test func tonerPercentFromLevelAndMax() {
        #expect(DeviceReport.tonerPercent(level: 2025, max: 2500) == 81)
        #expect(DeviceReport.tonerPercent(level: 2500, max: 2500) == 100)
        #expect(DeviceReport.tonerPercent(level: 0, max: 2500) == 0)
        #expect(DeviceReport.tonerPercent(level: 3000, max: 2500) == 100)
    }

    @Test func tonerPercentUnknown() {
        #expect(DeviceReport.tonerPercent(level: 100, max: -2) == nil)
        #expect(DeviceReport.tonerPercent(level: 100, max: 0) == nil)
        #expect(DeviceReport.tonerPercent(level: -3, max: 2500) == nil)
        #expect(DeviceReport.tonerPercent(level: -2, max: 2500) == nil)
    }

    @Test func trayLevels() {
        #expect(TrayStatus(name: "MP", capacity: 50, level: 0).fill == .empty)
        #expect(TrayStatus(name: "MP", capacity: 50, level: 0).hasPaper == false)
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: -3).fill == .some)
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: -3).hasPaper == true)
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: 125).fill == .percent(50))
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: 999).fill == .percent(100))
        #expect(TrayStatus(name: "Cassette", capacity: -2, level: 10).fill == .some)
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: -2).fill == .unknown)
        #expect(TrayStatus(name: "Cassette", capacity: 250, level: -2).hasPaper == nil)
    }

    @Test func wasteBox() {
        #expect(WasteBoxState.state(level: -3, max: -2) == .ok)
        #expect(WasteBoxState.state(level: -2, max: 100) == .unknown)
        #expect(WasteBoxState.state(level: 10, max: 0) == .unknown)
        #expect(WasteBoxState.state(level: 10, max: 100) == .ok)
        #expect(WasteBoxState.state(level: 95, max: 100) == .nearFull)
        #expect(WasteBoxState.state(level: 100, max: 100) == .full)
    }

    @Test func conditions() {
        for error in [DeviceCondition.paperOut, .jam, .coverOpen, .tonerEmpty, .offline] { #expect(error.isError) }
        for fine in [DeviceCondition.ready, .sleeping, .printing, .tonerLow, .unknown(raw: "7")] { #expect(!fine.isError) }
        #expect(DeviceCondition.ready.isIdle && DeviceCondition.sleeping.isIdle && !DeviceCondition.printing.isIdle)
    }

    @Test func reportDerivations() {
        let trays = [TrayStatus(name: "MP", capacity: 50, level: 0), TrayStatus(name: "Cassette", capacity: 250, level: -3)]
        let report = DeviceReport(condition: .ready, pages: 1234, tonerPercent: 81, wasteBox: .ok, trays: trays,
                                  displayText: "Ready", alerts: [DeviceAlert(code: 503)])
        #expect(report.emptyTrays.map(\.name) == ["MP"])
        #expect(!report.needsAttention)
        #expect(report.source == .snmp)
        #expect(DeviceReport(condition: .jam).needsAttention)
        #expect(DeviceReport(condition: .ready, wasteBox: .full).needsAttention)
    }

    @Test func codableRoundTrip() throws {
        let report = DeviceReport(condition: .unknown(raw: "99"), source: .pjl, pages: 7, tonerPercent: 10, wasteBox: .nearFull,
                                  trays: [TrayStatus(name: "MP", capacity: 50, level: -3)], displayText: "Sleep",
                                  alerts: [DeviceAlert(code: 503, text: "x")], checkedAt: Date(timeIntervalSince1970: 100))
        let decoded = try JSONDecoder().decode(DeviceReport.self, from: JSONEncoder().encode(report))
        #expect(decoded == report)
    }
}
