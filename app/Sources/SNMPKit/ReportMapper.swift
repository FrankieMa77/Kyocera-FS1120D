import Foundation
import KyoCore

public struct SNMPSnapshot: Sendable, Equatable {
    public var status: Int?
    public var errorBits: [UInt8]
    public var pages: Int?
    public var supplies: [SNMPRow]
    public var inputs: [SNMPRow]
    public var display: [SNMPRow]
    public var alerts: [SNMPRow]

    public init(status: Int? = nil, errorBits: [UInt8] = [], pages: Int? = nil, supplies: [SNMPRow] = [],
                inputs: [SNMPRow] = [], display: [SNMPRow] = [], alerts: [SNMPRow] = []) {
        self.status = status
        self.errorBits = errorBits
        self.pages = pages
        self.supplies = supplies
        self.inputs = inputs
        self.display = display
        self.alerts = alerts
    }
}

public enum PrinterErrorBit: Int, Sendable, CaseIterable {
    case lowPaper = 0, noPaper, lowToner, noToner, doorOpen, jammed, offline, serviceRequested
    case inputTrayMissing, outputTrayMissing, markerSupplyMissing, outputNearFull, outputFull
    case inputTrayEmpty, overduePreventMaintenance

    public func isSet(in bytes: [UInt8]) -> Bool {
        let byte = rawValue / 8
        guard byte < bytes.count else { return false }
        return bytes[byte] & (0x80 >> UInt8(rawValue % 8)) != 0
    }
}

public enum ReportMapper {
    public static func report(_ snapshot: SNMPSnapshot, checkedAt: Date?) -> DeviceReport {
        let toner = supply(snapshot, type: PrinterMIB.supplyToner)
        let waste = supply(snapshot, type: PrinterMIB.supplyWasteToner)
        let displayText = snapshot.display.sorted { $0.index.lexicographicallyPrecedes($1.index) }
            .compactMap { $0[PrinterMIB.displayText]?.text }.first
        return DeviceReport(
            condition: condition(status: snapshot.status, bits: snapshot.errorBits, displayText: displayText),
            source: .snmp,
            pages: snapshot.pages,
            tonerPercent: toner.flatMap { DeviceReport.tonerPercent(level: $0.level, max: $0.max) },
            wasteBox: waste.map { WasteBoxState.state(level: $0.level, max: $0.max) } ?? .unknown,
            trays: trays(snapshot.inputs),
            displayText: displayText,
            alerts: alerts(snapshot.alerts),
            checkedAt: checkedAt
        )
    }

    public static func condition(status: Int?, bits: [UInt8], displayText: String?) -> DeviceCondition {
        let set = { (bit: PrinterErrorBit) in bit.isSet(in: bits) }
        if set(.jammed) { return .jam }
        if set(.doorOpen) { return .coverOpen }
        if set(.noPaper) || set(.inputTrayEmpty) { return .paperOut }
        if set(.noToner) { return .tonerEmpty }
        if set(.offline) { return .offline }
        switch status {
        case 4, 5: return .printing
        case 3:
            if displayText?.lowercased().contains("sleep") == true { return .sleeping }
            if set(.lowToner) { return .tonerLow }
            if set(.serviceRequested) { return .unknown(raw: "serviceRequested") }
            return .ready
        case .some(let value): return .unknown(raw: "hrPrinterStatus=\(value)")
        case .none: return .unknown(raw: "hrPrinterStatus=missing")
        }
    }

    private static func supply(_ snapshot: SNMPSnapshot, type: Int) -> (level: Int, max: Int)? {
        for row in snapshot.supplies where row[PrinterMIB.suppliesType]?.intValue == type {
            guard let level = row[PrinterMIB.suppliesLevel]?.intValue, let max = row[PrinterMIB.suppliesMax]?.intValue else { continue }
            return (level, max)
        }
        return nil
    }

    private static func trays(_ rows: [SNMPRow]) -> [TrayStatus] {
        rows.sorted { $0.index.lexicographicallyPrecedes($1.index) }.compactMap { row in
            guard let level = row[PrinterMIB.inputLevel]?.intValue else { return nil }
            let name = row[PrinterMIB.inputName]?.text ?? row[PrinterMIB.inputDescription]?.text ?? "Tray \(row.index.last ?? 0)"
            return TrayStatus(name: name, capacity: row[PrinterMIB.inputCapacity]?.intValue ?? -2, level: level)
        }
    }

    private static func alerts(_ rows: [SNMPRow]) -> [DeviceAlert] {
        rows.sorted { $0.index.lexicographicallyPrecedes($1.index) }.compactMap { row in
            guard let code = row[PrinterMIB.alertCode]?.intValue else { return nil }
            return DeviceAlert(code: code, text: row[PrinterMIB.alertDescription]?.text)
        }
    }
}
