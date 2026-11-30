import Foundation
import KyoCore
import Testing
@testable import SetupFeature

@MainActor @Suite struct SetupModelTests {
    @Test func createWhenNoQueueWithDefaultOn() async {
        let (model, _, runner) = makeModel()
        await model.load()
        #expect(model.phase == .ready)
        #expect(model.makeDefault)
        #expect(model.endpoint == card)
        #expect(model.primaryAction == .create)
        await model.request(.create)
        #expect(await runner.plans == [SetupPlan(action: .create, deviceURI: "socket://card-example.local:9100", makeDefault: true)])
        #expect(model.phase == .finished(.create))
    }

    @Test func defaultToggleOffIsPassedOn() async {
        let (model, _, runner) = makeModel()
        await model.load()
        model.makeDefault = false
        await model.request(.create)
        #expect(await runner.plans.first?.makeDefault == false)
    }

    @Test func switchLegacyNeedsConfirmation() async {
        let inspection = SetupInspection(queues: [queue("Kyocera_FS_1120D", "ipp://host-example.local/printers/Kyocera_FS_1120D", .legacyShare)])
        let (model, _, runner) = makeModel(inspection)
        await model.load()
        #expect(model.primaryAction == .switch)
        #expect(model.summaryKey == .summaryLegacyShare)
        await model.request(.switch)
        guard case .confirming(let plan) = model.phase else { Issue.record("not confirming"); return }
        #expect(plan.action == .switch)
        #expect(await runner.plans.isEmpty)
        await model.confirm()
        #expect(await runner.plans.count == 1)
        #expect(model.phase == .finished(.switch))
    }

    @Test func legacyUSBSwitchKeepsQueueName() async {
        let inspection = SetupInspection(queues: [queue("My_Kyocera", "usb://Kyocera/FS-1120D", .legacyUSB)])
        let (model, _, _) = makeModel(inspection)
        await model.load()
        #expect(model.primaryAction == .switch)
        #expect(model.plan(for: .switch)?.queueName == "My_Kyocera")
        #expect(model.summaryKey == .summaryLegacyUSB)
    }

    @Test func repairWhenQueueHostDiffersAndNoActionWhenSame() async {
        let stale = SetupInspection(queues: [queue("Kyocera_FS_1120D", "socket://192.0.2.10:9100", .ours)])
        let (model, _, runner) = makeModel(stale)
        await model.load()
        #expect(model.primaryAction == .repair)
        #expect(model.summaryKey == .summaryRepair)
        await model.request(.repair)
        #expect(await runner.plans.first?.action == .repair)
        let current = SetupInspection(queues: [queue("Kyocera_FS_1120D", "socket://card-example.local:9100", .ours)])
        let (second, _, _) = makeModel(current)
        await second.load()
        #expect(second.primaryAction == nil)
        #expect(second.summaryKey == .summaryOurs)
    }

    @Test func duplicatesAreRemovedOnlyAfterConfirmation() async {
        let inspection = SetupInspection(queues: [
            queue("Kyocera_FS_1120D", "socket://card-example.local:9100", .ours),
            queue("Kyocera_FS_1120D_2", "dnssd://FS-1120D._printer._tcp.local./", .duplicate),
        ])
        let (model, _, runner) = makeModel(inspection)
        await model.load()
        #expect(model.duplicates.map(\.id) == ["Kyocera_FS_1120D_2"])
        await model.request(.removeDuplicate, queue: "Kyocera_FS_1120D_2")
        #expect(await runner.plans.isEmpty)
        model.cancelConfirmation()
        #expect(model.phase == .ready)
        await model.request(.removeDuplicate, queue: "Kyocera_FS_1120D_2")
        await model.confirm()
        let plans = await runner.plans
        #expect(plans == [SetupPlan(action: .removeDuplicate, queueName: "Kyocera_FS_1120D_2", makeDefault: false)])
    }

    @Test func undoOnlyWithReceiptAndConfirms() async {
        let (none, _, _) = makeModel()
        await none.load()
        #expect(!none.canUndo)
        let (model, _, runner) = makeModel(SetupInspection(queues: [queue("Kyocera_FS_1120D", "socket://card-example.local:9100", .ours)], receipt: receipt))
        await model.load()
        #expect(model.canUndo)
        await model.request(.uninstall)
        guard case .confirming = model.phase else { Issue.record("not confirming"); return }
        await model.confirm()
        #expect(await runner.plans.first?.action == .uninstall)
        #expect(model.phase == .finished(.uninstall))
    }

    @Test func runnerResultsMapToPhases() async {
        let (model, _, runner) = makeModel()
        await model.load()
        await runner.set(.cancelled)
        await model.request(.create)
        #expect(model.phase == .ready)
        await runner.set(.failed(.activeJobs))
        await model.request(.create)
        #expect(model.phase == .failed(.activeJobs))
        await model.load()
        await runner.setThrowing(true)
        await model.request(.create)
        #expect(model.phase == .failed(.unknown))
    }

    @Test func inspectionFailureShowsFailedAndRetryRecovers() async {
        let (model, inspector, _) = makeModel()
        await inspector.setFailure(true)
        await model.load()
        #expect(model.phase == .failed(.unknown))
        await inspector.setFailure(false)
        await model.load()
        #expect(model.phase == .ready)
    }

    @Test func noDiscoveryShowsHintAndManualHostWorks() async {
        let (model, _, runner) = makeModel(batches: [])
        await model.load()
        #expect(model.discovery == .notFound)
        #expect(model.showsLocalNetworkHint)
        #expect(model.endpoint == nil)
        #expect(model.plan(for: .create) == nil)
        await model.request(.create)
        #expect(await runner.plans.isEmpty)
        model.manualHost = "192.0.2.10"
        #expect(!model.manualHostIsInvalid)
        model.useManualHost()
        #expect(model.endpoint == literal)
        #expect(!model.showsLocalNetworkHint)
        await model.request(.create)
        #expect(await runner.plans.first?.deviceURI == "socket://192.0.2.10:9100")
    }

    @Test func invalidManualHostIsRefused() async {
        let (model, _, _) = makeModel(batches: [])
        await model.load()
        for text in ["printer", "bad host.local", "999.1.1.1", "a;b.local", "-x.local"] {
            model.manualHost = text
            #expect(model.manualHostIsInvalid, "\(text)")
            model.useManualHost()
            #expect(model.endpoint == nil)
        }
    }

    @Test func searchAgainFindsPrinterAfterPermission() async {
        let (model, _, _) = makeModel(batches: [])
        await model.load()
        #expect(model.discovery == .notFound)
        let dependencies = SetupDependencies(inspector: FakeInspector(), runner: FakeRunner(),
                                             discovery: FakePrinterDiscovery(batches: [[card]]), sleeper: HangingSleeper())
        let again = SetupModel(dependencies: dependencies)
        await again.searchAgain()
        #expect(again.discovery == .found(card))
    }

    @Test func slowDiscoveryTimesOutToNotFound() async {
        struct Never: PrinterDiscovery {
            func endpoints() -> AsyncStream<[PrinterEndpoint]> { AsyncStream { _ in } }
        }
        let dependencies = SetupDependencies(inspector: FakeInspector(), runner: FakeRunner(), discovery: Never(),
                                             sleeper: InstantSleeper())
        let model = SetupModel(dependencies: dependencies)
        await model.load()
        #expect(model.discovery == .notFound)
    }

    @Test func finishReportsOnce() async {
        var outcomes: [SetupOutcome] = []
        let (model, _, _) = makeModel(onFinish: { outcomes.append($0) })
        await model.load()
        model.close()
        model.dismiss()
        #expect(outcomes == [.completed])
    }

    @Test func dismissReportsCancelled() async {
        var outcomes: [SetupOutcome] = []
        let (model, _, _) = makeModel(onFinish: { outcomes.append($0) })
        model.dismiss()
        #expect(outcomes == [.cancelled])
    }

    @Test func everyActionAndFailureHasText() {
        _ = TestStrings.installed
        for action in SetupAction.allCases {
            #expect(SetupText.string(SetupSheetView.actionKey(action)) != SetupSheetView.actionKey(action).rawValue)
            #expect(SetupText.string(SetupSheetView.doneKey(action)) != SetupSheetView.doneKey(action).rawValue)
        }
        for reason in [SetupFailureReason.activeJobs, .notInstalledLocation, .invalidInput, .queueMissing, .signatureInvalid, .notDuplicate, .unknown] {
            #expect(!SetupSheetView.failureText(reason).hasPrefix("error."))
        }
        let plans = [SetupPlan(action: .switch, deviceURI: "socket://card-example.local:9100"),
                     SetupPlan(action: .removeDuplicate), SetupPlan(action: .uninstall)]
        for plan in plans { #expect(!SetupSheetView.confirmationText(plan).isEmpty) }
    }
}
