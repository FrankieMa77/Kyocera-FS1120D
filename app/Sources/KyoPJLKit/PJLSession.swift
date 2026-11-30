import Foundation
import KyoCore

public struct PJLBudget: Sendable, Equatable {
    public var connect: Duration
    public var reply: Duration
    public var total: Duration

    public init(connect: Duration = .seconds(3), reply: Duration = .seconds(3), total: Duration = .seconds(5)) {
        self.connect = connect
        self.reply = reply
        self.total = total
    }

    public static let standard = PJLBudget()
}

public struct PJLStatus: Sendable, Equatable {
    public var code: Int?
    public var display: String?
    public var online: Bool?
    public var pages: Int?
    public var condition: PJLCondition
}

public struct PJLSession: Sendable {
    public let factory: any StreamTransportFactory
    public let budget: PJLBudget

    public init(factory: any StreamTransportFactory = TCPStreamTransportFactory(), budget: PJLBudget = .standard) {
        self.factory = factory
        self.budget = budget
    }

    static func command(_ lines: [String]) -> Data {
        Data((lines.map { $0 + "\r\n" }.joined()).utf8)
    }

    static let idQuery = command(["@PJL INFO ID"])
    static let statusQuery = command(["@PJL INFO STATUS", "@PJL INFO PAGECOUNT"])
    static let variablesQuery = command(["@PJL INFO VARIABLES"])
    static let uelData = Data(PJL.uel.utf8)

    public func readStatus(on endpoint: PrinterEndpoint) async throws -> PJLStatus {
        try await exchange(on: endpoint) { transport in
            try await transport.send(Self.uelData + Self.statusQuery + Self.uelData)
            let reply = try await collect(transport, into: Data()) {
                $0.block("STATUS")?.complete == true && $0.block("PAGECOUNT")?.complete == true
            }
            return PJLStatus(code: reply.code, display: reply.display, online: reply.online,
                             pages: reply.pageCount, condition: reply.condition)
        }
    }

    public func readSettings(on endpoint: PrinterEndpoint) async throws -> [String: String] {
        try await exchange(on: endpoint) { transport in
            var received = Data()
            try await gate(transport, received: &received)
            try await transport.send(Self.variablesQuery + Self.uelData)
            let reply = try await collect(transport, into: received) { $0.block("VARIABLES")?.complete == true }
            return Self.catalogValues(in: reply)
        }
    }

    public func set(_ setting: DeviceSetting, value: String, on endpoint: PrinterEndpoint) async throws -> String {
        guard DeviceSetting.catalog.contains(setting) else { throw PrinterFailure.settingNotAllowed(setting.id) }
        let valid = try setting.validated(value)
        guard let write = SettingWrite(name: setting.code, value: valid) else {
            throw PrinterFailure.invalidValue(setting: setting.id, value: value)
        }
        return try await exchange(on: endpoint) { transport in
            var received = Data()
            try await gate(transport, received: &received)
            let change = Self.command(["@PJL DEFAULT \(write.name)=\(write.value)"])
            try await transport.send(change + Self.variablesQuery + Self.uelData)
            let reply = try await collect(transport, into: received) { $0.block("VARIABLES")?.complete == true }
            guard let current = reply.variable(setting.code)?.value else { throw PrinterFailure.refused(status: 0) }
            return current
        }
    }

    static func catalogValues(in reply: PJLReply) -> [String: String] {
        var values: [String: String] = [:]
        for setting in DeviceSetting.catalog {
            if let variable = reply.variable(setting.code) { values[setting.code] = variable.value }
        }
        return values
    }

    private func gate(_ transport: any StreamTransport, received: inout Data) async throws {
        try await transport.send(Self.uelData + Self.idQuery)
        let seed = received
        let data = try await Self.deadline(budget.reply) {
            var buffer = seed
            while true {
                guard let chunk = try await transport.receive() else { throw PrinterFailure.busy }
                buffer.append(chunk)
                if PJLReply.parse(buffer).block("ID")?.complete == true { return buffer }
            }
        }
        received = data
    }

    private func collect(_ transport: any StreamTransport, into seed: Data,
                         until done: @escaping @Sendable (PJLReply) -> Bool) async throws -> PJLReply {
        var buffer = seed
        while true {
            let reply = PJLReply.parse(buffer)
            if done(reply) { return reply }
            guard let chunk = try await transport.receive() else { throw PrinterFailure.busy }
            buffer.append(chunk)
        }
    }

    private func exchange<T: Sendable>(on endpoint: PrinterEndpoint,
                                       _ body: @escaping @Sendable (any StreamTransport) async throws -> T) async throws -> T {
        guard endpoint.isValid else { throw PrinterFailure.unreachable }
        let factory = self.factory
        let connectBudget = budget.connect
        return try await Self.deadline(budget.total) {
            let transport: any StreamTransport
            do {
                transport = try await Self.deadline(connectBudget) { try await factory.open(endpoint) }
            } catch let failure as PrinterFailure {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw PrinterFailure.busy
            }
            do {
                let result = try await body(transport)
                await transport.close()
                return result
            } catch let failure as PrinterFailure {
                await transport.close()
                throw failure
            } catch is CancellationError {
                await transport.close()
                throw CancellationError()
            } catch {
                await transport.close()
                throw PrinterFailure.busy
            }
        }
    }

    static func deadline<T: Sendable>(_ limit: Duration,
                                      _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: limit)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else { throw PrinterFailure.busy }
            return value
        }
    }
}

public struct PJLSettingsService: DeviceSettingsService {
    public let session: PJLSession

    public init(session: PJLSession = PJLSession()) {
        self.session = session
    }

    public func read(on endpoint: PrinterEndpoint) async throws -> [String: String] {
        try await session.readSettings(on: endpoint)
    }

    public func set(_ setting: DeviceSetting, value: String, on endpoint: PrinterEndpoint) async throws -> String {
        try await session.set(setting, value: value, on: endpoint)
    }
}

public struct PJLStatusSource: DeviceStatusSource {
    public let session: PJLSession

    public init(session: PJLSession = PJLSession()) {
        self.session = session
    }

    public func report(for endpoint: PrinterEndpoint) async throws -> DeviceReport {
        let status = try await session.readStatus(on: endpoint)
        return DeviceReport(condition: Self.condition(status), source: .pjl, pages: status.pages,
                            displayText: status.display, checkedAt: Date())
    }

    static func condition(_ status: PJLStatus) -> DeviceCondition {
        if status.online == false { return .offline }
        switch status.condition {
        case .ready: return .ready
        case .sleeping: return .sleeping
        case .tonerLow: return .tonerLow
        case .tonerEmpty: return .tonerEmpty
        case .coverOpen: return .coverOpen
        case .outOfPaper: return .paperOut
        case .paperJam: return .jam
        case .other: return .unknown(raw: status.code.map(String.init) ?? "")
        }
    }
}
