import Foundation

public enum PJLCondition: String, Sendable, Equatable {
    case ready, sleeping, tonerLow, tonerEmpty, coverOpen, outOfPaper, paperJam, other
}

public enum StatusCode {
    public static let table: [(codes: ClosedRange<Int>, condition: PJLCondition)] = [
        (10001...10001, .ready),
        (10023...10027, .ready),
        (40000...40000, .sleeping),
        (35078...35078, .sleeping),
        (10006...10006, .tonerLow),
        (40038...40038, .tonerLow),
        (40309...40310, .tonerEmpty),
        (40021...40021, .coverOpen),
        (40022...40022, .paperJam),
        (41000...41999, .outOfPaper),
        (42000...42999, .paperJam),
    ]

    public static let pagedReasons = ["media-empty-error", "media-jam-error", "cover-open"]
    public static let tonerReasons = ["toner-low-warning", "toner-empty-error"]

    public static func condition(code: Int?) -> PJLCondition {
        guard let code, let row = table.first(where: { $0.codes.contains(code) }) else { return .other }
        return row.condition
    }

    public static func reason(for condition: PJLCondition) -> String? {
        switch condition {
        case .outOfPaper: "media-empty-error"
        case .paperJam: "media-jam-error"
        case .coverOpen: "cover-open"
        default: nil
        }
    }

    public static func stateLines(for condition: PJLCondition) -> [String] {
        guard condition != .other else { return [] }
        var lines: [String] = []
        let active = reason(for: condition)
        var raised: [String] = active.map { [$0] } ?? []
        var cleared = pagedReasons.filter { $0 != active }
        switch condition {
        case .tonerLow:
            raised.append("toner-low-warning")
            cleared.append("toner-empty-error")
        case .tonerEmpty:
            raised.append("toner-empty-error")
            cleared.append("toner-low-warning")
        case .ready, .sleeping:
            cleared.append(contentsOf: tonerReasons)
        default:
            break
        }
        if !raised.isEmpty { lines.append("STATE: +" + raised.joined(separator: ",")) }
        if !cleared.isEmpty { lines.append("STATE: -" + cleared.joined(separator: ",")) }
        return lines
    }
}

extension PJLReply {
    public var condition: PJLCondition { StatusCode.condition(code: code) }
}
