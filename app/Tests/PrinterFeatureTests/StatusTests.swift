import Foundation
import KyoCore
import Testing
@testable import PrinterFeature

@MainActor @Suite struct StatusTests {
    @Test func reachableReportFillsHeader() async {
        let rig = makeRig()
        let clock = TestClock()
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.refresh()
        let report = model.report
        #expect(report?.tonerPercent == 81)
        #expect(report?.trays.count == 2)
        #expect(report?.displayText == "Ready")
        #expect(report?.pages == 1200)
        #expect(model.checkedAt == clock.now())
        #expect(model.endpoint == cardEndpoint)
        #expect(!model.isOtherComputerPrinting)
        #expect(await rig.status.requested == [cardEndpoint])
    }

    @Test func unreachablePrinterIsCalm() async {
        let rig = makeRig(report: .failure(.unreachable))
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(model.statusPhase == .unreachable)
        #expect(!model.isDeviceReachable)
        #expect(model.noticeText == nil)
    }

    @Test func printingWithoutLocalJobMeansAnotherComputer() async {
        let rig = makeRig(report: .success(makeReport(.printing)), jobs: [foreignJob(5)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(model.isOtherComputerPrinting)
        model.windowDidClose()
    }

    @Test func printingWithOwnJobIsNotAnotherComputer() async {
        let rig = makeRig(report: .success(makeReport(.printing)), jobs: [ownJob(5)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(!model.isOtherComputerPrinting)
        model.windowDidClose()
    }

    @Test func missingQueueMeansNotSetUp() async {
        let rig = makeRig()
        await rig.queue.setAttributes(.failure(.unreachable))
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(model.queuePhase == .notSetUp)
        #expect(model.statusPhase == .notChecked)
        #expect(await rig.status.requested.isEmpty)
    }

    @Test func legacyUriMeansNotSetUp() async {
        let rig = makeRig(attributes: makeAttributes(uri: "ipp://host-example.local/printers/Kyocera_FS_1120D"))
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(!model.isSetUp)
    }

    @Test func windowOpenChecksAtMostOncePerMinute() async {
        let rig = makeRig()
        let clock = TestClock()
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.windowDidOpen()
        await model.windowDidOpen()
        #expect(await rig.status.requested.count == 1)
        clock.advance(61)
        await model.windowDidOpen()
        #expect(await rig.status.requested.count == 2)
    }

    @Test func noPollingWithoutJobs() async {
        let rig = makeRig()
        let clock = TestClock()
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.refresh()
        #expect(model.watchTask == nil)
        #expect(!model.isWatching)
        #expect(clock.sleeps.isEmpty)
    }

    @Test func repairSuggestedWhenHostDiffers() async {
        let rig = makeRig(discovery: [[otherEndpoint]])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.checkConnection()
        #expect(model.repairSuggested)
    }

    @Test func noRepairWhenHostMatchesOrNothingFound() async {
        let match = makeRig()
        let first = PrinterModel(dependencies: match.dependencies, clock: TestClock())
        await first.refresh()
        await first.checkConnection()
        #expect(!first.repairSuggested)
        let none = makeRig(discovery: [])
        let second = PrinterModel(dependencies: none.dependencies, clock: TestClock(), timings: PrinterTimings(discoveryTimeout: 4))
        await second.refresh()
        let task = Task { await second.checkConnection() }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await task.value
        #expect(!second.repairSuggested)
    }

    @Test func setupFinishedRefreshesAndClosesSheet() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        model.isSetupPresented = true
        await model.setupFinished()
        #expect(!model.isSetupPresented)
        #expect(model.report != nil)
    }
}

@MainActor @Suite struct WatchTests {
    @Test func watchRunsWhileJobActiveAndSixtySecondsAfter() async {
        let rig = makeRig(jobs: [ownJob(7)])
        let queue = rig.queue
        let clock = TestClock { count in
            if count == 2 { await queue.setJobs([ownJob(7, .completed)]) }
        }
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.refresh()
        #expect(model.isWatching)
        await model.watchTask?.value
        #expect(!model.isWatching)
        #expect(clock.sleeps.allSatisfy { $0 == 5 })
        #expect(clock.sleeps.count == 13)
        #expect(await rig.status.requested.count >= 14)
        #expect(model.watchTask == nil)
    }

    @Test func foreignJobsDoNotStartTheWatch() async {
        let rig = makeRig(jobs: [foreignJob(9)])
        let clock = TestClock()
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.refresh()
        #expect(!model.isWatching)
        #expect(clock.sleeps.isEmpty)
    }

    @Test func windowCloseStopsTheWatch() async {
        let rig = makeRig(jobs: [ownJob(7)])
        let clock = TestClock()
        let model = PrinterModel(dependencies: rig.dependencies, clock: clock)
        await model.refresh()
        let task = model.watchTask
        model.windowDidClose()
        await task?.value
        #expect(!model.isWatching)
        #expect(clock.sleeps.count < 14)
    }

    @Test func watchStateMachine() {
        var watch = JobWatch()
        let start = Date(timeIntervalSince1970: 0)
        let idleAtStart = watch.shouldContinue(hasActiveJob: false, now: start, grace: 60)
        let active = watch.shouldContinue(hasActiveJob: true, now: start, grace: 60)
        let graceOpen = watch.shouldContinue(hasActiveJob: false, now: start.addingTimeInterval(59), grace: 60)
        let graceOver = watch.shouldContinue(hasActiveJob: false, now: start.addingTimeInterval(60), grace: 60)
        let reactivated = watch.shouldContinue(hasActiveJob: true, now: start.addingTimeInterval(100), grace: 60)
        #expect(!idleAtStart)
        #expect(active)
        #expect(graceOpen)
        #expect(!graceOver)
        #expect(reactivated)
    }
}
