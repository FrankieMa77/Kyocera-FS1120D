import Foundation
import KyoCore

enum Formatting {
    static func condition(_ condition: DeviceCondition) -> String {
        switch condition {
        case .ready: "ready"
        case .sleeping: "sleeping"
        case .printing: "printing"
        case .paperOut: "paper-out"
        case .jam: "jam"
        case .coverOpen: "cover-open"
        case .tonerLow: "toner-low"
        case .tonerEmpty: "toner-empty"
        case .offline: "offline"
        case .unknown(let raw): "unknown(\(raw))"
        }
    }

    static func report(_ report: DeviceReport) -> [String] {
        var lines = ["source: \(report.source.rawValue)", "condition: \(condition(report.condition))"]
        if let pages = report.pages { lines.append("pages: \(pages)") }
        if let toner = report.tonerPercent { lines.append("toner: \(toner)%") }
        lines.append("waste-box: \(report.wasteBox.rawValue)")
        for tray in report.trays {
            let fill: String
            switch tray.fill {
            case .empty: fill = "empty"
            case .some: fill = "has paper"
            case .percent(let value): fill = "\(value)%"
            case .unknown: fill = "unknown"
            }
            lines.append("tray: \(tray.name) \(fill)")
        }
        if let text = report.displayText, !text.isEmpty { lines.append("display: \(text)") }
        for alert in report.alerts { lines.append("alert: \(alert.code)\(alert.text.map { " \($0)" } ?? "")") }
        return lines
    }

    static func failure(_ error: Error) -> String {
        switch error {
        case let failure as PrinterFailure:
            switch failure {
            case .unreachable: "the printer or the local queue is not reachable"
            case .busy: "the printer is busy (someone is printing)"
            case .refused(let status): "the request was refused (status \(status))"
            case .settingNotAllowed(let id): "setting not allowed: \(id)"
            case .invalidValue(let setting, let value): "invalid value for \(setting): \(value)"
            case .notOwner: "the job belongs to another user"
            }
        case let failure as PrepareFailure:
            switch failure {
            case .unsupportedType(let type): "unsupported file type: \(type)"
            case .unreadable: "the file cannot be read"
            case .empty: "the file has nothing to print"
            }
        default:
            "\(error)"
        }
    }

    static func quoted(_ text: String) -> String {
        let safe = text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-:@%+=".contains($0)) }
        guard !safe, !text.isEmpty else { return text.isEmpty ? "''" : text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
