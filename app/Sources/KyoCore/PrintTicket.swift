import Foundation

public enum Sides: String, Codable, Sendable, Equatable, CaseIterable {
    case oneSided = "one-sided"
    case twoSidedLongEdge = "two-sided-long-edge"
    case twoSidedShortEdge = "two-sided-short-edge"
}

public struct PrintTicket: Codable, Sendable, Equatable {
    public static let resolutions = [300, 600]

    public var copies: Int
    public var sides: Sides
    public var pageRanges: String?
    public var resolution: Int
    public var tray: String?
    public var media: String
    public var holdUntilReleased: Bool

    public init(copies: Int = 1, sides: Sides = .oneSided, pageRanges: String? = nil, resolution: Int = 600,
                tray: String? = nil, media: String = "A4", holdUntilReleased: Bool = false) {
        self.copies = copies
        self.sides = sides
        self.pageRanges = pageRanges
        self.resolution = resolution
        self.tray = tray
        self.media = media
        self.holdUntilReleased = holdUntilReleased
    }

    public static func isValidPageRanges(_ text: String) -> Bool {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
            let numbers = bounds.compactMap { Int($0) }
            guard numbers.count == bounds.count, (1...2).contains(numbers.count), numbers.allSatisfy({ $0 >= 1 }) else {
                return false
            }
            return numbers.count == 1 || numbers[0] <= numbers[1]
        }
    }

    public func validate() throws {
        guard (1...99).contains(copies) else { throw PrinterFailure.invalidValue(setting: "copies", value: "\(copies)") }
        guard PrintTicket.resolutions.contains(resolution) else {
            throw PrinterFailure.invalidValue(setting: "resolution", value: "\(resolution)")
        }
        if let pageRanges, !PrintTicket.isValidPageRanges(pageRanges) {
            throw PrinterFailure.invalidValue(setting: "page-ranges", value: pageRanges)
        }
    }

    public var options: [String: String] {
        var result: [String: String] = [
            "copies": "\(copies)",
            "sides": sides.rawValue,
            "Resolution": "\(resolution)dpi",
            "PageSize": media,
        ]
        if let pageRanges { result["page-ranges"] = pageRanges }
        if let tray { result["InputSlot"] = tray }
        if holdUntilReleased { result["job-hold-until"] = "indefinite" }
        return result
    }
}
