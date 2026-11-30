import Foundation

public struct USTATUSEvent: Equatable, Sendable {
    public enum Category: Equatable, Sendable {
        case device, job, page, timed
        case other(String)
    }

    public var category: Category
    public var qualifiers: [String]
    public var fields: [String: String]

    public var code: Int? { fields["CODE"].flatMap { Int($0) } }

    public var display: String? {
        fields["DISPLAY"].map { PJLReply.unquote($0).trimmingCharacters(in: .whitespaces) }
    }

    public var online: Bool? {
        switch fields["ONLINE"]?.uppercased() {
        case "TRUE": true
        case "FALSE": false
        default: nil
        }
    }

    public var jobName: String? {
        (fields["NAME"] ?? qualifiers.first { $0.hasPrefix("NAME=") }.map { String($0.dropFirst(5)) })
            .map(PJLReply.unquote)
    }

    public var isJobStart: Bool { category == .job && qualifiers.contains("START") }
    public var isJobEnd: Bool { category == .job && qualifiers.contains("END") }
    public var isJobCancel: Bool { category == .job && qualifiers.contains("CANCELED") }
    public var condition: PJLCondition { StatusCode.condition(code: code) }
}

public struct USTATUSParser: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func feed(_ data: Data) -> [USTATUSEvent] {
        pending.append(data)
        var events: [USTATUSEvent] = []
        while let formFeed = pending.firstIndex(of: 12) {
            let chunk = pending[pending.startIndex..<formFeed]
            pending.removeSubrange(pending.startIndex...formFeed)
            events.append(contentsOf: USTATUSParser.events(in: Data(chunk)))
        }
        return events
    }

    public mutating func finish() -> [USTATUSEvent] {
        let chunk = pending
        pending = Data()
        return USTATUSParser.events(in: chunk)
    }

    public static func parse(_ data: Data) -> [USTATUSEvent] {
        var parser = USTATUSParser()
        return parser.feed(data) + parser.finish()
    }

    static func events(in chunk: Data) -> [USTATUSEvent] {
        PJLReply.parse(chunk).blocks.compactMap { block in
            guard block.kind.hasPrefix("USTATUS:") else { return nil }
            let name = String(block.kind.dropFirst("USTATUS:".count))
            let category: USTATUSEvent.Category
            switch name {
            case "DEVICE": category = .device
            case "JOB": category = .job
            case "PAGE": category = .page
            case "TIMED": category = .timed
            default: category = .other(name)
            }
            var fields: [String: String] = [:]
            for line in block.lines {
                guard let equals = line.firstIndex(of: "=") else { continue }
                let key = String(line[..<equals])
                if fields[key] == nil { fields[key] = String(line[line.index(after: equals)...]) }
            }
            return USTATUSEvent(category: category, qualifiers: block.header, fields: fields)
        }
    }
}
