import Foundation
import KyoCore
import Testing
@testable import KyoPJLKit

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("Fixtures/pjl/\(name)"))
    }

    static func status(code: Int, display: String) throws -> Data {
        var text = String(decoding: try data("hv-k1.status.reply"), as: UTF8.self)
        text = text.replacingOccurrences(of: "CODE=10023", with: "CODE=\(code)")
        text = text.replacingOccurrences(of: "DISPLAY=\"Processing                      \"", with: "DISPLAY=\"\(display)\"")
        return Data(text.utf8)
    }
}

@Suite struct ReplyTests {
    @Test func parsesCapture() throws {
        let reply = PJLReply.parse(try Fixture.data("hv-k1.full.reply"))
        #expect(reply.id == "FS-1120D")
        #expect(reply.code == 10023)
        #expect(reply.display == "Processing")
        #expect(reply.online == true)
        #expect(reply.pageCount == 21973)
        #expect(reply.isComplete)
        #expect(reply.variable("ECOPRINT")?.value == "OFF")
        #expect(reply.variable("POWERSAVETIME")?.constraint == .range(5, 240))
        #expect(reply.variable("POWERSAVE")?.constraint == .values(["OFF", "ON"]))
        #expect(reply.variable("INTRAY1SIZE")?.readOnly == true)
        #expect(reply.variable("LPARM:PCL PITCH")?.value == "10.00")
    }

    @Test func catalogMatchesCapture() throws {
        let reply = PJLReply.parse(try Fixture.data("hv-k1.full.reply"))
        for setting in DeviceSetting.catalog {
            let variable = try #require(reply.variable(setting.code))
            switch (setting.kind, variable.constraint) {
            case (.choice(let values), .values(let seen)): #expect(Set(values) == Set(seen))
            case (.range(let range), .range(let low, let high)): #expect(range == low...high)
            default: Issue.record("constraint mismatch for \(setting.code)")
            }
        }
    }

    @Test func partialReplyIsIncomplete() throws {
        let data = try Fixture.data("hv-k1.status.reply")
        #expect(!PJLReply.parse(data.prefix(60)).isComplete)
        #expect(PJLReply.parse(Data()).hasData == false)
    }
}

@Suite struct StatusTests {
    @Test(arguments: [
        (10001, PJLCondition.ready), (40000, .sleeping), (35078, .sleeping), (10006, .tonerLow), (40038, .tonerLow),
        (40309, .tonerEmpty), (40021, .coverOpen), (41001, .outOfPaper), (42005, .paperJam), (99999, .other),
    ])
    func conditions(code: Int, condition: PJLCondition) {
        #expect(StatusCode.condition(code: code) == condition)
    }

    @Test func stateLines() {
        #expect(StatusCode.stateLines(for: .outOfPaper) ==
            ["STATE: +media-empty-error", "STATE: -media-jam-error,cover-open"])
        #expect(StatusCode.stateLines(for: .tonerLow) ==
            ["STATE: +toner-low-warning", "STATE: -media-empty-error,media-jam-error,cover-open,toner-empty-error"])
        #expect(StatusCode.stateLines(for: .other).isEmpty)
    }
}

@Suite struct USTATUSTests {
    static let stream = "@PJL USTATUS DEVICE\r\nCODE=40000\r\nDISPLAY=\"Sleep\"\r\nONLINE=TRUE\r\n\u{0C}"
        + "@PJL USTATUS JOB START\r\nNAME=\"kyo-12\"\r\n\u{0C}"
        + "@PJL USTATUS PAGE\r\n1\r\n\u{0C}"
        + "@PJL USTATUS JOB END\r\nNAME=\"kyo-12\"\r\n\u{0C}"

    @Test func parsesStream() {
        let events = USTATUSParser.parse(Data(Self.stream.utf8))
        #expect(events.count == 4)
        #expect(events[0].category == .device)
        #expect(events[0].code == 40000)
        #expect(events[0].display == "Sleep")
        #expect(events[0].online == true)
        #expect(events[0].condition == .sleeping)
        #expect(events[1].isJobStart)
        #expect(events[1].jobName == "kyo-12")
        #expect(events[2].category == .page)
        #expect(events[3].isJobEnd)
        #expect(events[3].jobName == "kyo-12")
    }

    @Test func parsesInlineJobName() {
        let events = USTATUSParser.parse(Data("@PJL USTATUS JOB END NAME=\"kyo-7\"\r\n\u{0C}".utf8))
        #expect(events.count == 1)
        #expect(events[0].isJobEnd)
        #expect(events[0].jobName == "kyo-7")
    }

    @Test func incrementalFeeding() {
        var parser = USTATUSParser()
        let bytes = Array(Self.stream.utf8)
        var events: [USTATUSEvent] = []
        for byte in bytes { events += parser.feed(Data([byte])) }
        events += parser.finish()
        #expect(events == USTATUSParser.parse(Data(bytes)))
    }

    @Test func unterminatedBlockFlushedOnFinish() {
        var parser = USTATUSParser()
        #expect(parser.feed(Data("@PJL USTATUS DEVICE\r\nCODE=10001\r\n".utf8)).isEmpty)
        #expect(parser.finish().first?.code == 10001)
    }

    @Test func ignoresInfoBlocks() throws {
        #expect(USTATUSParser.parse(try Fixture.data("hv-k1.full.reply")).isEmpty)
    }
}
