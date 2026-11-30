import Foundation
import Testing
@testable import SetupFeature

private struct Catalog {
    let values: [String: [String: String]]

    init() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "AppResources/Setup.xcstrings"))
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

@Suite struct SetupStringsTests {
    @Test func englishAndRussianKeySetsAreEqualAndNonEmpty() throws {
        let catalog = try Catalog()
        for (key, languages) in catalog.values {
            #expect(Set(languages.keys) == ["en", "ru"], "\(key)")
            for value in languages.values { #expect(!value.isEmpty) }
            #expect(Catalog.specifiers(languages["en"] ?? "") == Catalog.specifiers(languages["ru"] ?? ""), "\(key)")
        }
    }

    @Test func everyUsedKeyExistsAndNoneIsOrphaned() throws {
        let catalog = try Catalog()
        #expect(Set(SKey.allCases.map(\.rawValue)) == Set(catalog.values.keys))
    }
}
