import Foundation

public enum SettingKind: Codable, Sendable, Equatable {
    case choice([String])
    case range(ClosedRange<Int>)
}

public struct DeviceSetting: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var code: String
    public var kind: SettingKind

    public init(id: String, code: String, kind: SettingKind) {
        self.id = id
        self.code = code
        self.kind = kind
    }

    public func accepts(_ value: String) -> Bool {
        switch kind {
        case .choice(let values): values.contains(value)
        case .range(let range): Int(value).map(range.contains) ?? false
        }
    }

    public static let catalog: [DeviceSetting] = [
        DeviceSetting(id: "eco", code: "ECOPRINT", kind: .choice(["OFF", "ON"])),
        DeviceSetting(id: "psave", code: "POWERSAVE", kind: .choice(["ON", "OFF"])),
        DeviceSetting(id: "sleep", code: "POWERSAVETIME", kind: .range(5...240)),
    ]

    public static func setting(id: String) -> DeviceSetting? { catalog.first { $0.id == id } }

    public func validated(_ value: String) throws -> String {
        guard accepts(value) else { throw PrinterFailure.invalidValue(setting: id, value: value) }
        return value
    }
}
