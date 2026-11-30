import Foundation
import KyoCore
import SetupKit
import Testing
@testable import kyodesk_cli

private let card = PrinterEndpoint(host: "card-example.local")

private struct NoReceipt: ReceiptStore {
    func load() async -> SetupReceipt? { nil }
}

private struct OneReceipt: ReceiptStore {
    let version: String
    func load() async -> SetupReceipt? {
        SetupReceipt(queueName: "Kyocera_FS_1120D", created: true, backupPath: "/b", version: version)
    }
}

private func make(
    status: Result<DeviceReport, PrinterFailure> = .success(DeviceReport(condition: .ready, source: .snmp, pages: 42, tonerPercent: 80)),
    settings: FakeDeviceSettingsService = FakeDeviceSettingsService(values: ["ECOPRINT": "OFF", "POWERSAVE": "ON", "POWERSAVETIME": "30"]),
    discovery: [[PrinterEndpoint]] = [[card]], queue: FakeLocalQueueService? = nil, queues: [RawQueue] = [],
    receipts: any ReceiptStore = NoReceipt(), version: String? = "0.2.0"
) -> CLIEnvironment {
    CLIEnvironment(
        snmp: FakeDeviceStatusSource(result: status),
        pjl: FakeDeviceStatusSource(result: .success(DeviceReport(condition: .sleeping, source: .pjl))),
        settings: settings, discovery: FakePrinterDiscovery(batches: discovery),
        queue: queue ?? FakeLocalQueueService(attributes: PrinterAttributes(name: "Kyocera_FS_1120D", deviceURI: "", state: .idle)),
        queues: FakeQueueSource(queues: queues), preparer: FakePrintPreparer(), receipts: receipts, userName: "user",
        discoveryTimeout: .milliseconds(100), bundleVersion: { _ in version })
}

private func run(_ arguments: [String], _ environment: CLIEnvironment) async -> (Int32, [String], [String]) {
    let output = CapturedOutput()
    let code = await CLI.run(arguments, environment: environment, output: output)
    return (code, output.stdout, output.stderr)
}

@Suite struct ArgumentTests {
    @Test func parsesCommands() throws {
        #expect(try ArgumentParser.parse(["status"]).command == .status)
        #expect(try ArgumentParser.parse(["--host", "card-example.local", "settings"]).host == "card-example.local")
        #expect(try ArgumentParser.parse(["set", "eco", "on"]).command == .set(id: "eco", value: "on"))
        #expect(try ArgumentParser.parse(["jobs"]).command == .jobs(filter: "active"))
        #expect(try ArgumentParser.parse(["cancel", "7"]).command == .cancel(id: 7))
        #expect(try ArgumentParser.parse(["print", "--hold", "a.pdf"]).command == .print(file: "a.pdf", hold: true))
        #expect(try ArgumentParser.parse(["setup", "--dry-run"]).command == .setupDryRun)
        #expect(try ArgumentParser.parse([]).command == .help)
    }

    @Test func rejectsBadInput() {
        for bad in [["bogus"], ["setup"], ["cancel", "x"], ["cancel", "0"], ["set", "eco"], ["jobs", "weird"],
                    ["print"], ["print", "a", "b"], ["--host"], ["status", "extra"]] {
            #expect(throws: UsageError.self) { try ArgumentParser.parse(bad) }
        }
    }
}

@Suite struct CommandTests {
    @Test func discoverPrintsEndpoint() async {
        let (code, out, _) = await run(["discover"], make())
        #expect(code == 0)
        #expect(out == ["card-example.local:9100", "socket://card-example.local:9100"])
    }

    @Test func discoverFailsWhenNothingFound() async {
        let (code, _, err) = await run(["discover"], make(discovery: []))
        #expect(code == 1)
        #expect(err == ["kyodesk-cli: no printer found"])
    }

    @Test func hostOverridesDiscovery() async {
        let (code, out, _) = await run(["--host", "192.0.2.10", "discover"], make(discovery: []))
        #expect(code == 0)
        #expect(out.first == "192.0.2.10:9100")
    }

    @Test func invalidHostIsUsageError() async {
        let (code, _, err) = await run(["--host", "bad host", "status"], make())
        #expect(code == 2)
        #expect(err.count == 1)
    }

    @Test func statusAndPJLStatus() async {
        let (code, out, _) = await run(["status"], make())
        #expect(code == 0)
        #expect(out.contains("condition: ready"))
        #expect(out.contains("pages: 42"))
        #expect(out.contains("toner: 80%"))
        let (_, pjl, _) = await run(["pjl-status"], make())
        #expect(pjl.first == "source: pjl")
        #expect(pjl.contains("condition: sleeping"))
    }

    @Test func statusFailureIsReadable() async {
        let (code, _, err) = await run(["status"], make(status: .failure(.unreachable)))
        #expect(code == 1)
        #expect(err.first?.contains("not reachable") == true)
    }

    @Test func settingsListsCatalog() async {
        let (code, out, _) = await run(["settings"], make())
        #expect(code == 0)
        #expect(out == ["eco: OFF", "psave: ON", "sleep: 30"])
    }

    @Test func setWritesNormalizedValue() async {
        let settings = FakeDeviceSettingsService(values: [:])
        let (code, out, _) = await run(["set", "eco", "on"], make(settings: settings))
        #expect(code == 0)
        #expect(out == ["eco: ON"])
        #expect(await settings.written.count == 1)
    }

    @Test func setRejectsUnknownAndOutOfRange() async {
        let settings = FakeDeviceSettingsService(values: [:])
        let unknown = await run(["set", "duplex", "on"], make(settings: settings))
        let range = await run(["set", "sleep", "4"], make(settings: settings))
        let word = await run(["set", "eco", "maybe"], make(settings: settings))
        #expect(unknown.0 == 2)
        #expect(range.0 == 1)
        #expect(word.0 == 1)
        #expect(await settings.written.isEmpty)
    }

    @Test func setBusyPrinter() async {
        let settings = FakeDeviceSettingsService(values: [:], failure: .busy)
        let (code, _, err) = await run(["set", "psave", "off"], make(settings: settings))
        #expect(code == 1)
        #expect(err.first?.contains("busy") == true)
    }

    @Test func queuesClassifies() async {
        let queues = [
            RawQueue(name: "Zed", deviceURI: "ipp://other-example.local/printers/Zed"),
            RawQueue(name: "Kyocera_FS_1120D", deviceURI: "ipp://mac-example.local:631/printers/Kyocera_FS_1120D"),
        ]
        let (code, out, _) = await run(["queues"], make(queues: queues))
        #expect(code == 0)
        #expect(out == ["Kyocera_FS_1120D\tlegacyShare\tipp://mac-example.local:631/printers/Kyocera_FS_1120D",
                        "Zed\tother\tipp://other-example.local/printers/Zed"])
    }

    @Test func jobsAndCancel() async {
        let queue = FakeLocalQueueService(
            attributes: PrinterAttributes(name: "q", deviceURI: "", state: .idle),
            jobs: [PrintJob(id: 5, name: "doc", user: "user", state: .held)])
        let (code, out, _) = await run(["jobs"], make(queue: queue))
        #expect(code == 0)
        #expect(out == ["5\theld\tuser\tdoc"])
        let (cancelCode, cancelOut, _) = await run(["cancel", "5"], make(queue: queue))
        #expect(cancelCode == 0)
        #expect(cancelOut == ["cancelled 5"])
        #expect(await queue.cancelled == [5])
    }

    @Test func noJobs() async {
        let (_, out, _) = await run(["jobs", "all"], make())
        #expect(out == ["no jobs"])
    }

    @Test func printHoldsWhenAsked() async {
        let queue = FakeLocalQueueService(attributes: PrinterAttributes(name: "q", deviceURI: "", state: .idle))
        let (code, out, _) = await run(["print", "--hold", "/tmp/doc.pdf"], make(queue: queue))
        #expect(code == 0)
        #expect(out.first?.hasSuffix("held") == true)
        let printed = await queue.printed
        #expect(printed.count == 1)
        #expect(printed[0].ticket.holdUntilReleased)
        #expect(printed[0].user == "user")
        let (_, plain, _) = await run(["print", "/tmp/doc.pdf"], make(queue: queue))
        #expect(plain.first?.hasSuffix("held") == false)
        #expect(await queue.printed.last?.ticket.holdUntilReleased == false)
    }

    @Test func printRejectsUnsupportedFile() async {
        let (code, _, err) = await run(["print", "/tmp/doc.xyz"], make())
        #expect(code == 1)
        #expect(err.count == 1)
    }

    @Test func helpExitsZero() async {
        let (code, out, _) = await run(["--help"], make())
        #expect(code == 0)
        #expect(out.first?.hasPrefix("usage:") == true)
    }
}

@Suite struct SetupDryRunTests {
    @Test func printsExactSudoLineForCreate() async {
        let (code, out, _) = await run(["setup", "--dry-run"], make())
        #expect(code == 0)
        #expect(out == [
            "action: create",
            "sudo '/Applications/Kyo Desk.app/Contents/Resources/setup/setup.sh' install Kyocera_FS_1120D socket://card-example.local:9100 default",
        ])
    }

    @Test func switchesLegacyQueue() async {
        let queues = [RawQueue(name: "Kyocera_FS_1120D", deviceURI: "ipp://mac-example.local:631/printers/Kyocera_FS_1120D")]
        let (_, out, _) = await run(["--host", "192.0.2.10", "setup", "--dry-run", "--app", "/tmp/App"], make(queues: queues))
        #expect(out == ["action: switch", "sudo /tmp/App/Contents/Resources/setup/setup.sh install Kyocera_FS_1120D socket://192.0.2.10:9100 default"])
    }

    @Test func upToDateDoesNothing() async {
        let ours = RawQueue(name: "Kyocera_FS_1120D", deviceURI: "socket://card-example.local:9100",
                            ppdText: "*cupsFilter: \"application/vnd.cups-raster 0 /Library/Printers/KyoDesk/Filter/rastertokyo\"")
        let (code, out, _) = await run(["setup", "--dry-run"], make(queues: [ours], receipts: OneReceipt(version: "0.2.0")))
        #expect(code == 0)
        #expect(out.count == 1)
        #expect(out[0].hasPrefix("nothing to do"))
    }

    @Test func missingPayloadIsUsageError() async {
        let (code, _, err) = await run(["setup", "--dry-run"], make(version: nil))
        #expect(code == 2)
        #expect(err.first?.contains("setup payload") == true)
    }

    @Test func realSetupIsRefused() async {
        let (code, _, err) = await run(["setup"], make())
        #expect(code == 2)
        #expect(err.first?.contains("--dry-run") == true)
    }

    @Test func quoting() {
        #expect(Formatting.quoted("a b") == "'a b'")
        #expect(Formatting.quoted("it's") == "'it'\\''s'")
        #expect(Formatting.quoted("plain/path") == "plain/path")
        #expect(Formatting.quoted("") == "''")
    }
}
