import Foundation
import KyoCore
import SwiftUI

public struct PrintDraft: Equatable, Identifiable, Sendable {
    public static let trayChoices: [String?] = [nil, "Cassette", "Manual"]

    public var id: UUID
    public var documents: [PreparedDocument]
    public var copies: Int
    public var sides: Sides
    public var pageRangeText: String
    public var resolution: Int
    public var tray: String?

    public init(id: UUID = UUID(), documents: [PreparedDocument] = [], copies: Int = 1, sides: Sides = .oneSided,
                pageRangeText: String = "", resolution: Int = 600, tray: String? = nil) {
        self.id = id
        self.documents = documents
        self.copies = copies
        self.sides = sides
        self.pageRangeText = pageRangeText
        self.resolution = resolution
        self.tray = tray
    }

    public static let empty = PrintDraft(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000") ?? UUID())

    public var title: String {
        guard documents.count == 1, let first = documents.first else { return "\(documents.count)" }
        return first.name
    }

    public var totalPages: Int { documents.reduce(0) { $0 + $1.pageCount } }

    public var trimmedRange: String? {
        let text = pageRangeText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    public var isRangeValid: Bool {
        guard let range = trimmedRange else { return true }
        guard documents.count == 1 else { return false }
        guard PrintTicket.isValidPageRanges(range) else { return false }
        let highest = range.split(whereSeparator: { $0 == "," || $0 == "-" }).compactMap { Int($0) }.max() ?? 0
        return highest <= (documents.first?.pageCount ?? 0)
    }

    public var isValid: Bool {
        !documents.isEmpty && (1...99).contains(copies) && PrintTicket.resolutions.contains(resolution) && isRangeValid
    }

    public var ticket: PrintTicket {
        PrintTicket(copies: copies, sides: sides, pageRanges: trimmedRange, resolution: resolution, tray: tray)
    }
}

@MainActor
public enum PrintDraftBinding {
    public static func make(_ model: PrinterModel) -> Binding<PrintDraft> {
        Binding(
            get: { model.printDraft ?? model.initialDraft },
            set: { newValue in
                guard model.printDraft != nil else { return }
                model.printDraft = newValue
            }
        )
    }
}
