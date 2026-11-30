import Foundation
import Testing
@testable import KyoCore

private func attributes() -> PrinterAttributes {
    PrinterAttributes(name: "q", deviceURI: "socket://card-example.local:9100", state: .idle)
}

@Suite struct SettingTests {
    @Test func catalogCodes() {
        #expect(DeviceSetting.catalog.map(\.code) == ["ECOPRINT", "POWERSAVE", "POWERSAVETIME"])
    }

    @Test func validation() throws {
        let eco = try #require(DeviceSetting.setting(id: "eco"))
        #expect(eco.accepts("ON") && eco.accepts("OFF") && !eco.accepts("0"))
        let sleep = try #require(DeviceSetting.setting(id: "sleep"))
        #expect(sleep.accepts("5") && sleep.accepts("240") && !sleep.accepts("4") && !sleep.accepts("241") && !sleep.accepts("x"))
        #expect(throws: PrinterFailure.invalidValue(setting: "sleep", value: "4")) { try sleep.validated("4") }
    }

    @Test func settingCodable() throws {
        for setting in DeviceSetting.catalog {
            let data = try JSONEncoder().encode(setting)
            #expect(try JSONDecoder().decode(DeviceSetting.self, from: data) == setting)
        }
    }
}

@Suite struct TicketTests {
    @Test func defaultOptions() {
        #expect(PrintTicket().options == ["copies": "1", "sides": "one-sided", "Resolution": "600dpi", "PageSize": "A4"])
    }

    @Test func fullOptions() {
        let ticket = PrintTicket(copies: 2, sides: .twoSidedLongEdge, pageRanges: "1-3,5", resolution: 300, tray: "Tray1",
                                 holdUntilReleased: true)
        #expect(ticket.options["page-ranges"] == "1-3,5")
        #expect(ticket.options["InputSlot"] == "Tray1")
        #expect(ticket.options["job-hold-until"] == "indefinite")
        #expect(ticket.options["sides"] == "two-sided-long-edge")
    }

    @Test func pageRanges() {
        for good in ["1", "1-3", "2,4-6,9"] { #expect(PrintTicket.isValidPageRanges(good)) }
        for bad in ["", "0", "3-1", "a", "1-", "1,,2", "-2"] { #expect(!PrintTicket.isValidPageRanges(bad)) }
    }

    @Test func validateRejects() {
        #expect(throws: PrinterFailure.self) { try PrintTicket(copies: 0).validate() }
        #expect(throws: PrinterFailure.self) { try PrintTicket(resolution: 1200).validate() }
        #expect(throws: PrinterFailure.self) { try PrintTicket(pageRanges: "x").validate() }
        #expect(throws: Never.self) { try PrintTicket().validate() }
    }
}

@Suite struct ModelTests {
    @Test func jobOwnershipAndState() {
        let job = PrintJob(id: 1, name: "n", user: "user", state: .processing)
        #expect(job.isOwned(by: "user") && !job.isOwned(by: "sam"))
        #expect(JobState.held.isActive && !JobState.completed.isActive)
    }

    @Test func endpointValidation() throws {
        let endpoint = PrinterEndpoint(host: "card-example.local")
        #expect(endpoint.port == 9100 && endpoint.isValid)
        #expect(endpoint.deviceURI == "socket://card-example.local:9100")
        #expect(PrinterEndpoint(host: "192.0.2.10").isValid)
        for bad in ["", "example.com", "192.0.2.256", "192.0.2", "a b.local", "-a.local", ".local", "a;b.local"] {
            #expect(!PrinterEndpoint(host: bad).isValid, "\(bad)")
        }
        #expect(!PrinterEndpoint(host: "192.0.2.10", port: 0).isValid)
        #expect(!PrinterEndpoint(host: "192.0.2.10", port: 70000).isValid)
        #expect(try #require(PrinterEndpoint(deviceURI: "socket://card-example.local:9100")) == endpoint)
        #expect(PrinterEndpoint(deviceURI: "ipp://card-example.local:9100") == nil)
        #expect(PrinterEndpoint(deviceURI: "socket://card-example.local") == nil)
        #expect(PrinterEndpoint(deviceURI: "socket://evil.example.com:9100") == nil)
    }

    @Test func setupPlans() {
        let uri = "socket://card-example.local:9100"
        #expect(SetupPlan(action: .create, deviceURI: uri).isValid)
        #expect(SetupPlan(action: .create, deviceURI: uri).makeDefault)
        #expect(!SetupPlan(action: .create, deviceURI: uri, makeDefault: false).makeDefault)
        #expect(!SetupPlan(action: .switch).isValid)
        #expect(!SetupPlan(action: .repair, deviceURI: "usb://x").isValid)
        #expect(SetupPlan(action: .uninstall).isValid)
        #expect(SetupPlan(action: .removeDuplicate, queueName: "Dup").isValid)
        #expect(!SetupPlan(action: .uninstall, queueName: "").isValid)
    }

    @Test func setupCodable() throws {
        let plan = SetupPlan(action: .switch, deviceURI: "socket://192.0.2.10:9100")
        #expect(try JSONDecoder().decode(SetupPlan.self, from: JSONEncoder().encode(plan)) == plan)
        let receipt = SetupReceipt(queueName: "Kyocera_FS_1120D", created: false, previousURI: "usb://Kyocera/FS-1120D?serial=EXAMPLE123",
                                   previousShared: true, previousErrorPolicy: "retry-job", backupPath: "/backup", version: "0.2.0")
        #expect(try JSONDecoder().decode(SetupReceipt.self, from: JSONEncoder().encode(receipt)) == receipt)
    }
}

@Suite struct FakeTests {
    @Test func printAndCancelOwnJob() async throws {
        let service = FakeLocalQueueService(attributes: attributes())
        let id = try await service.print(Data([1]), jobName: "doc", user: "user", ticket: PrintTicket(holdUntilReleased: true))
        #expect(try await service.jobs(which: .active).map(\.state) == [.held])
        try await service.cancel(jobID: id, user: "user")
        #expect(await service.cancelled == [id])
        #expect(try await service.jobs(which: .completed).map(\.id) == [id])
    }

    @Test func cancelOthersRefused() async {
        let service = FakeLocalQueueService(
            attributes: attributes(), jobs: [PrintJob(id: 5, name: "x", user: "sam", state: .pending)]
        )
        await #expect(throws: PrinterFailure.notOwner) { try await service.cancel(jobID: 5, user: "user") }
    }

    @Test func invalidTicketRefused() async {
        let service = FakeLocalQueueService(attributes: attributes())
        await #expect(throws: PrinterFailure.self) {
            _ = try await service.print(Data(), jobName: "x", user: "user", ticket: PrintTicket(copies: 0))
        }
    }

    @Test func attributesFailure() async {
        let service = FakeLocalQueueService(attributes: attributes())
        await service.setAttributes(.failure(.unreachable))
        await #expect(throws: PrinterFailure.unreachable) { _ = try await service.attributes() }
    }

    @Test func statusSource() async throws {
        let endpoint = PrinterEndpoint(host: "card-example.local")
        let source = FakeDeviceStatusSource(result: .success(DeviceReport(condition: .ready)))
        #expect(try await source.report(for: endpoint).condition == .ready)
        await source.setResult(.failure(.unreachable))
        await #expect(throws: PrinterFailure.unreachable) { _ = try await source.report(for: endpoint) }
        #expect(await source.requested == [endpoint, endpoint])
    }

    @Test func settingsWhitelist() async throws {
        let endpoint = PrinterEndpoint(host: "192.0.2.10")
        let service = FakeDeviceSettingsService(values: ["ECOPRINT": "OFF"])
        let sleep = try #require(DeviceSetting.setting(id: "sleep"))
        #expect(try await service.set(sleep, value: "30", on: endpoint) == "30")
        #expect(try await service.read(on: endpoint)["POWERSAVETIME"] == "30")
        await #expect(throws: PrinterFailure.invalidValue(setting: "sleep", value: "4")) {
            _ = try await service.set(sleep, value: "4", on: endpoint)
        }
        await #expect(throws: PrinterFailure.invalidValue(setting: "sleep", value: "241")) {
            _ = try await service.set(sleep, value: "241", on: endpoint)
        }
        let foreign = DeviceSetting(id: "x", code: "JOBOFFSET", kind: .choice(["ON"]))
        await #expect(throws: PrinterFailure.settingNotAllowed("x")) { _ = try await service.set(foreign, value: "ON", on: endpoint) }
        let lookalike = DeviceSetting(id: "eco", code: "ECOPRINTX", kind: .choice(["ON"]))
        await #expect(throws: PrinterFailure.settingNotAllowed("eco")) { _ = try await service.set(lookalike, value: "ON", on: endpoint) }
        #expect(await service.written == ["POWERSAVETIME=30"])
        await service.setFailure(.busy)
        let eco = try #require(DeviceSetting.setting(id: "eco"))
        await #expect(throws: PrinterFailure.busy) { _ = try await service.set(eco, value: "ON", on: endpoint) }
        await #expect(throws: PrinterFailure.busy) { _ = try await service.read(on: endpoint) }
        #expect(await service.written.count == 1)
    }

    @Test func queueSourceAndDiscoveryAndPreparer() async throws {
        let queue = RawQueue(name: "Kyocera_FS_1120D", deviceURI: "socket://card-example.local:9100")
        let source = FakeQueueSource(queues: [queue])
        #expect(try await source.rawQueues() == [queue])
        await source.setQueues([])
        #expect(try await source.rawQueues().isEmpty)

        var seen: [[PrinterEndpoint]] = []
        let batches = [[], [PrinterEndpoint(host: "card-example.local")]]
        for await batch in FakePrinterDiscovery(batches: batches).endpoints() { seen.append(batch) }
        #expect(seen.count == 2 && seen[1].first?.host == "card-example.local")

        let preparer = FakePrintPreparer()
        let prepared = try await preparer.prepare(URL(fileURLWithPath: "/tmp/report.PDF"))
        #expect(prepared.name == "report" && prepared.pageCount == 1)
        await #expect(throws: PrepareFailure.unsupportedType("zip")) { _ = try await preparer.prepare(URL(fileURLWithPath: "/tmp/a.zip")) }
    }

    @Test func dependenciesCompose() {
        let dependencies = PrinterDependencies(
            status: FakeDeviceStatusSource(result: .success(DeviceReport(condition: .ready))),
            settings: FakeDeviceSettingsService(), discovery: FakePrinterDiscovery(batches: []),
            queue: FakeLocalQueueService(attributes: attributes()), queues: FakeQueueSource(),
            preparer: FakePrintPreparer(), userName: "user"
        )
        #expect(dependencies.userName == "user")
    }
}
