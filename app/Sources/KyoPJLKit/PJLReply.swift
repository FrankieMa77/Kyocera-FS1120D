import Foundation

public struct PJLVariable: Equatable, Sendable {
    public enum Constraint: Equatable, Sendable {
        case none
        case values([String])
        case range(Int, Int)
    }

    public var name: String
    public var value: String
    public var constraint: Constraint
    public var readOnly: Bool
}

public struct PJLBlock: Equatable, Sendable {
    public var kind: String
    public var header: [String]
    public var lines: [String]
    public var complete: Bool
}

public struct PJLReply: Equatable, Sendable {
    public var blocks: [PJLBlock]

    public init(blocks: [PJLBlock] = []) {
        self.blocks = blocks
    }

    public static func parse(_ data: Data) -> PJLReply {
        var blocks: [PJLBlock] = []
        var current: PJLBlock?
        var line: [UInt8] = []

        func flush() {
            if let block = current { blocks.append(block) }
            current = nil
        }
        func endLine() {
            if line.last == 13 { line.removeLast() }
            let text = String(String.UnicodeScalarView(line.map { Unicode.Scalar($0) }))
            line.removeAll(keepingCapacity: true)
            if text.hasPrefix("@PJL") {
                flush()
                let tokens = headerTokens(text)
                guard tokens.count >= 2 else { return }
                if tokens[1] == "INFO" || tokens[1] == "USTATUS" {
                    let kind = tokens[1] == "INFO" ? (tokens.count > 2 ? tokens[2] : "") : "USTATUS:" + (tokens.count > 2 ? tokens[2] : "")
                    current = PJLBlock(kind: kind, header: Array(tokens.dropFirst(3)), lines: [], complete: false)
                } else {
                    current = PJLBlock(kind: tokens[1], header: Array(tokens.dropFirst(2)), lines: [], complete: false)
                }
            } else if current != nil {
                current?.lines.append(text)
            }
        }

        for byte in data {
            switch byte {
            case 10: endLine()
            case 12:
                if !line.isEmpty { endLine() }
                if var block = current {
                    block.complete = true
                    blocks.append(block)
                    current = nil
                }
            default: line.append(byte)
            }
        }
        if !line.isEmpty { endLine() }
        flush()
        return PJLReply(blocks: blocks)
    }

    static func headerTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var token = ""
        var quoted = false
        for character in text {
            if character == "\"" {
                quoted.toggle()
                token.append(character)
            } else if character == " " && !quoted {
                if !token.isEmpty { tokens.append(token) }
                token = ""
            } else {
                token.append(character)
            }
        }
        if !token.isEmpty { tokens.append(token) }
        return tokens
    }

    public func block(_ kind: String) -> PJLBlock? {
        blocks.first { $0.kind == kind }
    }

    public var id: String? {
        block("ID")?.lines.first(where: { !$0.isEmpty }).map(PJLReply.unquote)
    }

    public var statusFields: [String: String] {
        var fields: [String: String] = [:]
        for line in block("STATUS")?.lines ?? [] {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals])
            if fields[key] == nil { fields[key] = String(line[line.index(after: equals)...]) }
        }
        return fields
    }

    public var code: Int? { statusFields["CODE"].flatMap { Int($0) } }

    public var display: String? {
        statusFields["DISPLAY"].map { PJLReply.unquote($0).trimmingCharacters(in: .whitespaces) }
    }

    public var online: Bool? {
        switch statusFields["ONLINE"]?.uppercased() {
        case "TRUE": true
        case "FALSE": false
        default: nil
        }
    }

    public var pageCount: Int? {
        for line in block("PAGECOUNT")?.lines ?? [] {
            let digits = line.split(separator: "=").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if let value = Int(digits) { return value }
        }
        return nil
    }

    public var variables: [PJLVariable] {
        var result: [PJLVariable] = []
        var kind = ""
        var items: [String] = []
        func close() {
            guard let last = result.last, case .none = last.constraint, !kind.isEmpty else { return }
            if kind == "RANGE", items.count == 2, let low = Int(items[0]), let high = Int(items[1]) {
                result[result.count - 1].constraint = .range(low, high)
            } else if kind == "ENUMERATED" {
                result[result.count - 1].constraint = .values(items)
            }
        }
        for line in block("VARIABLES")?.lines ?? [] {
            if line.hasPrefix("\t") || line.hasPrefix(" ") {
                items.append(line.trimmingCharacters(in: .whitespaces))
                continue
            }
            close()
            kind = ""
            items = []
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = String(line[..<equals])
            var rest = String(line[line.index(after: equals)...])
            var readOnly = false
            if let open = rest.range(of: " [", options: .backwards), rest.hasSuffix("]") {
                let spec = rest[open.upperBound..<rest.index(before: rest.endIndex)].split(separator: " ").map(String.init)
                rest = String(rest[..<open.lowerBound])
                if spec.count >= 2 { kind = spec[1] }
                readOnly = spec.contains("READONLY")
            }
            result.append(PJLVariable(name: name, value: rest, constraint: .none, readOnly: readOnly))
        }
        close()
        return result
    }

    public func variable(_ name: String) -> PJLVariable? {
        variables.first { $0.name == name }
    }

    public var isComplete: Bool {
        ["STATUS", "PAGECOUNT", "VARIABLES"].allSatisfy { block($0)?.complete == true }
    }

    public var hasData: Bool {
        code != nil || pageCount != nil || block("VARIABLES") != nil
    }

    static func unquote(_ text: String) -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
        return String(text.dropFirst().dropLast())
    }
}
