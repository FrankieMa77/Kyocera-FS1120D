import Foundation
import KyoCore

public enum PJL {
    public static let uel = "\u{1B}%-12345X"
    public static let queries = ["@PJL INFO STATUS", "@PJL INFO PAGECOUNT", "@PJL INFO VARIABLES"]

    public static func request(writes: [SettingWrite] = []) -> Data {
        var text = uel
        for write in writes { text += "@PJL DEFAULT \(write.name)=\(write.value)\r\n" }
        for query in queries { text += query + "\r\n" }
        text += uel
        return Data(text.utf8)
    }
}

public struct SettingWrite: Equatable, Sendable {
    public let name: String
    public let value: String

    public init?(name: String, value: String) {
        guard let setting = DeviceSetting.catalog.first(where: { $0.code == name }) else { return nil }
        let candidate: String
        switch setting.kind {
        case .choice: candidate = value.uppercased()
        case .range:
            guard !value.isEmpty, value.count <= 4, value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let number = Int(value) else { return nil }
            candidate = String(number)
        }
        guard setting.accepts(candidate) else { return nil }
        self.name = name
        self.value = candidate
    }
}

public enum FilterCommand: Equatable, Sendable {
    case report
    case setDefault(SettingWrite)
    case rejected(String)

    public static func parse(_ text: String) -> [FilterCommand] {
        var commands: [FilterCommand] = []
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first else { continue }
            switch first {
            case "ReportLevels", "ReportStatus":
                commands.append(.report)
            case "SetDefault":
                if tokens.count == 3, let write = SettingWrite(name: tokens[1], value: tokens[2]) {
                    commands.append(.setDefault(write))
                } else {
                    commands.append(.rejected(tokens.dropFirst().joined(separator: " ")))
                }
            default:
                continue
            }
        }
        return commands
    }
}
