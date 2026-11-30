import Foundation
import Testing
@testable import PrinterFeature

struct Catalog {
    let values: [String: [String: String]]

    init(path: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: path))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(object["strings"] as? [String: [String: Any]])
        var result: [String: [String: String]] = [:]
        for (key, entry) in strings {
            let localizations = try #require(entry["localizations"] as? [String: [String: Any]])
            var perLanguage: [String: String] = [:]
            for (language, body) in localizations {
                let unit = try #require(body["stringUnit"] as? [String: String])
                perLanguage[language] = unit["value"]
            }
            result[key] = perLanguage
        }
        values = result
    }

    static func specifiers(_ text: String) -> [String] {
        text.replacingOccurrences(of: "%%", with: "").split(separator: "%", omittingEmptySubsequences: false).dropFirst().compactMap { $0.first.map(String.init) }
    }
}

@Suite struct PrinterStringsTests {
    @Test func englishAndRussianKeySetsAreEqual() throws {
        let catalog = try Catalog(path: "AppResources/Printer.xcstrings")
        for (key, languages) in catalog.values {
            #expect(Set(languages.keys) == ["en", "ru"], "\(key)")
            for value in languages.values { #expect(!value.isEmpty) }
        }
    }

    @Test func everyUsedKeyExistsAndNoneIsOrphaned() throws {
        let catalog = try Catalog(path: "AppResources/Printer.xcstrings")
        #expect(Set(PKey.allCases.map(\.rawValue)) == Set(catalog.values.keys))
    }

    @Test func formatSpecifiersMatchBetweenLanguages() throws {
        let catalog = try Catalog(path: "AppResources/Printer.xcstrings")
        for (key, languages) in catalog.values {
            #expect(Catalog.specifiers(languages["en"] ?? "") == Catalog.specifiers(languages["ru"] ?? ""), "\(key)")
        }
    }

    @Test func sourceUsesNoRawKeyLiterals() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/PrinterFeature")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "swift" && file.lastPathComponent != "PrinterKeys.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("localizedString(forKey: \""), "\(file.lastPathComponent)")
        }
    }
}
