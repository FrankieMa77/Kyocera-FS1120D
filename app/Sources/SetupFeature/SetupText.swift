import Foundation

public enum SetupText {
    nonisolated(unsafe) public static var bundle: Bundle = .main

    public static let table = "Setup"

    static func string(_ key: SKey, _ arguments: [String] = [], in bundle: Bundle = SetupText.bundle) -> String {
        let template = bundle.localizedString(forKey: key.rawValue, value: key.rawValue, table: table)
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }
}
