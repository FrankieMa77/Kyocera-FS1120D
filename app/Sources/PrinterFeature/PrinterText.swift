import Foundation
import KyoCore
import SwiftUI

public enum PrinterText {
    nonisolated(unsafe) public static var bundle: Bundle = .main

    public static let table = "Printer"

    static func string(_ key: PKey, _ arguments: [String] = [], in bundle: Bundle = PrinterText.bundle) -> String {
        let template = bundle.localizedString(forKey: key.rawValue, value: key.rawValue, table: table)
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }
}

extension Text {
    init(printer key: PKey) {
        self.init(verbatim: PrinterText.string(key))
    }
}

enum Notice: Equatable, Sendable {
    case key(PKey, [String] = [])
    case verbatim(String)

    var text: String {
        switch self {
        case .key(let key, let arguments): PrinterText.string(key, arguments)
        case .verbatim(let text): text
        }
    }

    static func failure(_ failure: PrinterFailure) -> Notice {
        switch failure {
        case .unreachable: .key(.errorUnreachable)
        case .busy: .key(.errorBusy)
        case .refused(let status): .key(.errorRefused, ["\(status)"])
        case .settingNotAllowed(let id): .key(.errorSettingNotAllowed, [id])
        case .invalidValue(let setting, let value): .key(.errorInvalidValue, [setting, value])
        case .notOwner: .key(.errorNotOwner)
        }
    }

    static func preparation(_ failure: PrepareFailure) -> Notice {
        switch failure {
        case .unsupportedType(let type): .key(.errorUnsupportedType, [type])
        case .unreadable: .key(.errorUnreadable)
        case .empty: .key(.errorEmpty)
        }
    }
}

extension PKey {
    static func condition(_ condition: DeviceCondition) -> (PKey, [String]) {
        switch condition {
        case .ready: (.conditionReady, [])
        case .sleeping: (.conditionSleeping, [])
        case .printing: (.conditionPrinting, [])
        case .paperOut: (.conditionPaperOut, [])
        case .jam: (.conditionJam, [])
        case .coverOpen: (.conditionCoverOpen, [])
        case .tonerLow: (.conditionTonerLow, [])
        case .tonerEmpty: (.conditionTonerEmpty, [])
        case .offline: (.conditionOffline, [])
        case .unknown(let raw): (.conditionUnknown, [raw])
        }
    }

    static func jobState(_ state: JobState) -> PKey {
        switch state {
        case .pending: .jobStatePending
        case .held: .jobStateHeld
        case .processing: .jobStateProcessing
        case .stopped: .jobStateStopped
        case .canceled: .jobStateCanceled
        case .aborted: .jobStateAborted
        case .completed: .jobStateCompleted
        case .unknown: .jobStateUnknown
        }
    }

    static func sides(_ sides: Sides) -> PKey {
        switch sides {
        case .oneSided: .sidesOneSided
        case .twoSidedLongEdge: .sidesTwoSidedLongEdge
        case .twoSidedShortEdge: .sidesTwoSidedShortEdge
        }
    }

    static func tray(_ tray: String?) -> PKey {
        switch tray {
        case "Cassette": .printTrayCassette
        case "Manual": .printTrayManual
        default: .printTrayAuto
        }
    }
}
