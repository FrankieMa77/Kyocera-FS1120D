import Foundation

public struct PPDChoice: Codable, Sendable, Equatable {
    public var keyword: String
    public var label: String
    public var translations: [String: String]
    public init(keyword: String, label: String, translations: [String: String] = [:]) {
        self.keyword = keyword
        self.label = label
        self.translations = translations
    }
}

public struct PPDOption: Codable, Sendable, Equatable, Identifiable {
    public var keyword: String
    public var label: String
    public var type: String
    public var choices: [PPDChoice]
    public var defaultChoice: String?
    public var translations: [String: String]
    public var id: String { keyword }

    public init(keyword: String, label: String, type: String, choices: [PPDChoice] = [], defaultChoice: String? = nil,
                translations: [String: String] = [:]) {
        self.keyword = keyword
        self.label = label
        self.type = type
        self.choices = choices
        self.defaultChoice = defaultChoice
        self.translations = translations
    }

    public func choice(_ keyword: String) -> PPDChoice? { choices.first { $0.keyword == keyword } }
}

public enum PPDError: Error, Sendable, Equatable {
    case notAPPD
}

public struct PPDDocument: Codable, Sendable, Equatable {
    public static let hiddenKeywords: Set<String> = ["PageRegion"]

    public var allOptions: [PPDOption]

    public init(allOptions: [PPDOption]) {
        self.allOptions = allOptions
    }

    public var options: [PPDOption] { allOptions.filter { !PPDDocument.hiddenKeywords.contains($0.keyword) } }

    public var defaults: [String: String] {
        Dictionary(uniqueKeysWithValues: options.compactMap { option in option.defaultChoice.map { (option.keyword, $0) } })
    }

    public func option(_ keyword: String) -> PPDOption? { allOptions.first { $0.keyword == keyword } }

    public func validates(option: String, choice: String) -> Bool {
        self.option(option)?.choice(choice) != nil
    }

    public static func parse(_ text: String) throws -> PPDDocument {
        guard text.hasPrefix("*PPD-Adobe") else { throw PPDError.notAPPD }
        var options: [PPDOption] = []
        var current: PPDOption?
        var defaults: [String: String] = [:]
        var optionTranslations: [String: [String: String]] = [:]
        var choiceTranslations: [String: [String: [String: String]]] = [:]

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard line.hasPrefix("*"), let colon = line.firstIndex(of: ":") else { continue }
            let head = String(line[line.index(after: line.startIndex)..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)

            if head.hasPrefix("OpenUI ") {
                let spec = head.dropFirst("OpenUI ".count).drop { $0 == "*" }
                let (keyword, label) = splitLabel(String(spec))
                current = PPDOption(keyword: keyword, label: label, type: value)
            } else if head == "CloseUI" {
                if let option = current { options.append(option) }
                current = nil
            } else if head.hasPrefix("Default") {
                defaults[String(head.dropFirst("Default".count))] = value
            } else if let dot = head.firstIndex(of: "."), head[..<dot].allSatisfy({ $0.isLetter || $0 == "_" || $0 == "-" }) {
                let language = String(head[..<dot])
                let rest = head[head.index(after: dot)...]
                guard let space = rest.firstIndex(of: " ") else { continue }
                let keyword = String(rest[..<space])
                let (name, label) = splitLabel(String(rest[rest.index(after: space)...]))
                if keyword == "Translation" {
                    optionTranslations[name, default: [:]][language] = label
                } else {
                    choiceTranslations[keyword, default: [:]][name, default: [:]][language] = label
                }
            } else if var option = current, let space = head.firstIndex(of: " "), String(head[..<space]) == option.keyword {
                let (choice, label) = splitLabel(String(head[head.index(after: space)...]))
                option.choices.append(PPDChoice(keyword: choice, label: label))
                current = option
            }
        }

        let resolved = options.map { option -> PPDOption in
            var option = option
            option.defaultChoice = defaults[option.keyword]
            option.translations = optionTranslations[option.keyword] ?? [:]
            option.choices = option.choices.map { choice in
                var choice = choice
                choice.translations = choiceTranslations[option.keyword]?[choice.keyword] ?? [:]
                return choice
            }
            return option
        }
        return PPDDocument(allOptions: resolved)
    }

    private static func splitLabel(_ text: String) -> (String, String) {
        guard let slash = text.firstIndex(of: "/") else { return (text, text) }
        return (String(text[..<slash]), String(text[text.index(after: slash)...]))
    }
}

public enum PPDRewrite {
    public static func nickName(_ ppd: String) -> String {
        for line in ppd.split(whereSeparator: \.isNewline) where line.hasPrefix("*NickName:") {
            return quotedValue(String(line)) ?? ""
        }
        return ""
    }

    static func quotedValue(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\"") else { return nil }
        let rest = line[line.index(after: first)...]
        guard let last = rest.lastIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<last])
    }
}
