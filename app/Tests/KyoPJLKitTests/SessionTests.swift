import Foundation
import KyoCore
import Testing
@testable import KyoPJLKit

actor FakeTransport: StreamTransport {
    enum Event: Equatable {
        case sent(String)
        case received
    }

    private(set) var events: [Event] = []
    private(set) var closed = false
    private var queue: [Data] = []
    private let responder: @Sendable (String) -> [Data]

    init(responder: @escaping @Sendable (String) -> [Data]) {
        self.responder = responder
    }

    func send(_ data: Data) async throws {
        let text = String(decoding: data, as: UTF8.self)
        events.append(.sent(text))
        queue.append(contentsOf: responder(text))
    }

    func receive() async throws -> Data? {
        while queue.isEmpty { try await Task.sleep(for: .seconds(60)) }
        events.append(.received)
        return queue.removeFirst()
    }

    func close() async { closed = true }

    var writes: [String] {
        events.compactMap { if case .sent(let text) = $0 { text } else { nil } }
    }
}

final class FakeFactory: StreamTransportFactory, @unchecked Sendable {
    enum Mode {
        case ready
        case refuse
        case silent
    }

    let mode: Mode
    let transport: FakeTransport
    private let lock = NSLock()
    private var opened = 0

    init(mode: Mode = .ready, transport: FakeTransport) {
        self.mode = mode
        self.transport = transport
    }

    private func bump() {
        lock.lock()
        opened += 1
        lock.unlock()
    }

    var openCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return opened
    }

    func open(_ endpoint: PrinterEndpoint) async throws -> any StreamTransport {
        bump()
        switch mode {
        case .ready: return transport
        case .refuse: throw StreamTransportError.refused
        case .silent:
            try await Task.sleep(for: .seconds(60))
            return transport
        }
    }
}

enum Scripts {
    static let idReply = Data("@PJL INFO ID\r\n\"FS-1120D\"\r\n\u{0C}".utf8)

    static func capture() throws -> String {
        String(decoding: try Fixture.data("hv-k1.status.reply"), as: UTF8.self)
    }

    static func variablesReply(_ replacing: [(String, String)] = []) throws -> Data {
        var text = try capture()
        let start = try #require(text.range(of: "@PJL INFO VARIABLES"))
        text = String(text[start.lowerBound...])
        for (old, new) in replacing { text = text.replacingOccurrences(of: old, with: new) }
        return Data(text.utf8)
    }

    static func printer(variables: Data, statusReply: Data? = nil, chunk: Int = 0) -> @Sendable (String) -> [Data] {
        { text in
            var out: [Data] = []
            if text.contains("INFO ID") { out.append(idReply) }
            if text.contains("INFO STATUS"), let statusReply { out.append(statusReply) }
            if text.contains("INFO VARIABLES") { out.append(variables) }
            guard chunk > 0 else { return out }
            return out.flatMap { data in
                stride(from: 0, to: data.count, by: chunk).map { data.subdata(in: $0..<min($0 + chunk, data.count)) }
            }
        }
    }
}

let endpoint = PrinterEndpoint(host: "printer.local")
let fast = PJLBudget(connect: .milliseconds(150), reply: .milliseconds(150), total: .milliseconds(600))
let roomy = PJLBudget(connect: .seconds(20), reply: .seconds(20), total: .seconds(30))

@Suite struct SessionTests {
    @Test func settingsReadParsesCapture() async throws {
        let transport = FakeTransport(responder: Scripts.printer(variables: try Scripts.variablesReply(), chunk: 97))
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: roomy)
        let values = try await session.readSettings(on: endpoint)
        #expect(values == ["ECOPRINT": "OFF", "POWERSAVE": "ON", "POWERSAVETIME": "15"])
        #expect(await transport.closed)
    }

    @Test func statusReadParsesCapture() async throws {
        let status = String(decoding: try Fixture.data("hv-k1.status.reply"), as: UTF8.self)
        let end = try #require(status.range(of: "\u{0C}@PJL INFO VARIABLES"))
        let reply = Data(status[..<end.lowerBound].utf8) + Data("\u{0C}".utf8)
        let transport = FakeTransport(responder: Scripts.printer(variables: Data(), statusReply: reply, chunk: 13))
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: roomy)
        let result = try await session.readStatus(on: endpoint)
        #expect(result.code == 10023)
        #expect(result.pages == 21973)
        #expect(result.online == true)
        #expect(result.condition == .ready)
        let writes = await transport.writes
        #expect(writes == [PJL.uel + "@PJL INFO STATUS\r\n@PJL INFO PAGECOUNT\r\n" + PJL.uel])
        let report = try await PJLStatusSource(session: session).report(for: endpoint)
        #expect(report.source == .pjl)
        #expect(report.condition == .ready)
        #expect(report.pages == 21973)
    }

    @Test func setWritesInOrderAndReadsBack() async throws {
        let on = try Scripts.variablesReply([("ECOPRINT=OFF", "ECOPRINT=ON")])
        let transport = FakeTransport(responder: Scripts.printer(variables: on))
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: roomy)
        let eco = try #require(DeviceSetting.setting(id: "eco"))
        let result = try await session.set(eco, value: "ON", on: endpoint)
        #expect(result == "ON")
        let writes = await transport.writes
        #expect(writes == [
            PJL.uel + "@PJL INFO ID\r\n",
            "@PJL DEFAULT ECOPRINT=ON\r\n@PJL INFO VARIABLES\r\n" + PJL.uel,
        ])
        let all = writes.joined()
        #expect(all.hasPrefix(PJL.uel + "@PJL INFO ID"))
        #expect(all.hasSuffix(PJL.uel))
        #expect(all.components(separatedBy: PJL.uel).count == 3)
    }

    @Test func defaultOnlyAfterReply() async throws {
        let on = try Scripts.variablesReply([("POWERSAVETIME=15", "POWERSAVETIME=30")])
        let transport = FakeTransport(responder: Scripts.printer(variables: on, chunk: 5))
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: roomy)
        let sleep = try #require(DeviceSetting.setting(id: "sleep"))
        #expect(try await session.set(sleep, value: "30", on: endpoint) == "30")
        let events = await transport.events
        let defaultIndex = try #require(events.firstIndex { if case .sent(let text) = $0 { text.contains("DEFAULT") } else { false } })
        let firstReceive = try #require(events.firstIndex(of: .received))
        #expect(firstReceive < defaultIndex)
        #expect(events.prefix(defaultIndex).allSatisfy { if case .sent(let text) = $0 { !text.contains("DEFAULT") } else { true } })
    }

    @Test func silenceWritesNoDefaultAndIsBusy() async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let factory = FakeFactory(transport: transport)
        let session = PJLSession(factory: factory, budget: fast)
        let eco = try #require(DeviceSetting.setting(id: "eco"))
        await #expect(throws: PrinterFailure.busy) { _ = try await session.set(eco, value: "ON", on: endpoint) }
        let writes = await transport.writes
        #expect(writes == [PJL.uel + "@PJL INFO ID\r\n"])
        #expect(!writes.joined().contains("DEFAULT"))
        #expect(await transport.closed)
        #expect(factory.openCount == 1)
    }

    @Test func silenceOnReadsIsBusy() async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: fast)
        await #expect(throws: PrinterFailure.busy) { _ = try await session.readSettings(on: endpoint) }
        await #expect(throws: PrinterFailure.busy) { _ = try await session.readStatus(on: endpoint) }
    }

    @Test func refusalAndConnectSilenceAreBusyWithoutRetry() async throws {
        for mode in [FakeFactory.Mode.refuse, .silent] {
            let transport = FakeTransport(responder: { _ in [] })
            let factory = FakeFactory(mode: mode, transport: transport)
            let session = PJLSession(factory: factory, budget: fast)
            await #expect(throws: PrinterFailure.busy) { _ = try await session.readSettings(on: endpoint) }
            #expect(factory.openCount == 1)
            #expect(await transport.writes.isEmpty)
        }
    }

    @Test func closedWithoutReplyIsBusy() async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: fast)
        let eco = try #require(DeviceSetting.setting(id: "eco"))
        await #expect(throws: PrinterFailure.busy) { _ = try await session.set(eco, value: "OFF", on: endpoint) }
    }

    @Test func slowReplyAfterIdStillCappedByTotal() async throws {
        let transport = FakeTransport(responder: { text in text.contains("INFO ID") ? [Scripts.idReply] : [] })
        let budget = PJLBudget(connect: .milliseconds(100), reply: .milliseconds(100), total: .milliseconds(300))
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: budget)
        let start = ContinuousClock.now
        await #expect(throws: PrinterFailure.busy) { _ = try await session.readSettings(on: endpoint) }
        #expect(ContinuousClock.now - start < .seconds(20))
    }

    @Test func standardBudgets() {
        #expect(PJLBudget.standard == PJLBudget(connect: .seconds(3), reply: .seconds(3), total: .seconds(5)))
    }
}

@Suite struct WhitelistTests {
    @Test(arguments: [("eco", "MAYBE"), ("eco", "on"), ("eco", "ON\r\n@PJL SET X=1"), ("psave", ""),
                      ("sleep", "4"), ("sleep", "241"), ("sleep", "+30"), ("sleep", "3x"), ("sleep", "1e2")])
    func rejectedValuesWriteNothing(id: String, value: String) async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let factory = FakeFactory(transport: transport)
        let session = PJLSession(factory: factory, budget: fast)
        let setting = try #require(DeviceSetting.setting(id: id))
        await #expect(throws: PrinterFailure.invalidValue(setting: id, value: value)) {
            _ = try await session.set(setting, value: value, on: endpoint)
        }
        #expect(factory.openCount == 0)
        #expect(await transport.writes.isEmpty)
    }

    @Test func settingOutsideCatalogWritesNothing() async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let factory = FakeFactory(transport: transport)
        let session = PJLSession(factory: factory, budget: fast)
        let other = DeviceSetting(id: "copies", code: "COPIES", kind: .range(1...999))
        await #expect(throws: PrinterFailure.settingNotAllowed("copies")) {
            _ = try await session.set(other, value: "5", on: endpoint)
        }
        #expect(factory.openCount == 0)
        #expect(await transport.writes.isEmpty)
    }

    @Test func settingWriteNormalizesAndRejects() {
        #expect(SettingWrite(name: "POWERSAVETIME", value: "030")?.value == "30")
        #expect(SettingWrite(name: "COPIES", value: "1") == nil)
        #expect(SettingWrite(name: "POWERSAVETIME", value: "+30") == nil)
    }

    @Test func invalidEndpointIsUnreachable() async throws {
        let transport = FakeTransport(responder: { _ in [] })
        let session = PJLSession(factory: FakeFactory(transport: transport), budget: fast)
        await #expect(throws: PrinterFailure.unreachable) {
            _ = try await session.readSettings(on: PrinterEndpoint(host: "bad host"))
        }
    }
}
