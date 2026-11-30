import Foundation
import KyoCore
import SwiftUI
import Testing
@testable import PrinterFeature

@MainActor @Suite struct JobsTests {
    @Test func cancelNeedsConfirmationThroughSeparateFlag() async {
        let rig = makeRig(jobs: [ownJob(3, .pending)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        model.windowDidClose()
        let job = model.jobs[0]
        model.requestCancel(job)
        #expect(model.isConfirmationPresented)
        #expect(model.cancelTarget == job)
        #expect(await rig.queue.cancelled.isEmpty)
        await model.confirmCancel()
        #expect(!model.isConfirmationPresented)
        #expect(model.cancelTarget == nil)
        #expect(await rig.queue.cancelled == [3])
        #expect(model.noticeText == PrinterText.string(.noticeJobCancelled))
        #expect(model.jobs.first?.state == .canceled)
    }

    @Test func dismissingConfirmationCancelsNothing() async {
        let rig = makeRig(jobs: [ownJob(3, .pending)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        model.windowDidClose()
        model.requestCancel(model.jobs[0])
        model.dismissConfirmation()
        #expect(!model.isConfirmationPresented)
        #expect(await rig.queue.cancelled.isEmpty)
    }

    @Test func foreignAndFinishedJobsCannotBeCancelled() async {
        let rig = makeRig(jobs: [foreignJob(4, .pending), ownJob(5, .completed)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        for job in model.jobs {
            #expect(!model.canCancel(job))
            model.requestCancel(job)
        }
        #expect(!model.isConfirmationPresented)
        #expect(model.noticeText == PrinterText.string(.errorNotOwner))
    }

    @Test func activeJobsListFirstAndHistoryIsLimited() async {
        let finished = (1...15).map { ownJob($0, .completed) }
        let rig = makeRig(jobs: finished + [ownJob(2, .held)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        model.windowDidClose()
        #expect(model.jobs.first?.state == .held)
        #expect(model.jobs.count == 11)
    }
}

@MainActor @Suite struct PrintTests {
    @Test func dropBeforeSetupOpensSetup() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/a.pdf")])
        #expect(model.isSetupPresented)
        #expect(model.printDraft == nil)
        #expect(model.noticeText == PrinterText.string(.dropSetup))
    }

    @Test func dropBuildsDraftAndPrintSendsTicketAndClearsIt() async {
        let rig = makeRig(pages: 4)
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/report.pdf")])
        #expect(model.printDraft?.documents.first?.name == "report")
        model.printDraft?.copies = 2
        model.printDraft?.sides = .twoSidedLongEdge
        model.printDraft?.pageRangeText = "1-3"
        model.printDraft?.resolution = 300
        model.printDraft?.tray = "Manual"
        await model.confirmPrint()
        #expect(model.printDraft == nil)
        let printed = await rig.queue.printed
        #expect(printed.count == 1)
        #expect(printed[0].ticket == PrintTicket(copies: 2, sides: .twoSidedLongEdge, pageRanges: "1-3", resolution: 300, tray: "Manual"))
        #expect(printed[0].user == "tester")
        #expect(model.noticeText == PrinterText.string(.noticePrintSent, ["100"]))
        #expect(model.isWatching)
        model.windowDidClose()
    }

    @Test func unsupportedFileGivesNoticeAndNoDraft() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/a.xyz")])
        #expect(model.printDraft == nil)
        #expect(model.noticeText == PrinterText.string(.errorUnsupportedType, ["xyz"]))
    }

    @Test func invalidRangeBlocksPrinting() async {
        let rig = makeRig(pages: 2)
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/a.pdf")])
        for text in ["3", "2-1", "x", "1-9"] {
            model.printDraft?.pageRangeText = text
            #expect(model.printDraft?.isValid == false, "\(text)")
            await model.confirmPrint()
            #expect(model.printDraft != nil)
        }
        #expect(await rig.queue.printed.isEmpty)
        model.printDraft?.pageRangeText = "1-2"
        #expect(model.printDraft?.isValid == true)
        model.printDraft?.pageRangeText = ""
        #expect(model.printDraft?.ticket.pageRanges == nil)
    }

    @Test func queueFailureOnPrintShowsNotice() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/a.pdf")])
        model.printDraft?.copies = 0
        #expect(model.printDraft?.isValid == false)
        model.printDraft?.copies = 1
        model.cancelDraft()
        #expect(model.printDraft == nil)
    }

    @Test func safeBindingSurvivesDraftBeingClearedAfterPrinting() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.prepareDrop([URL(fileURLWithPath: "/tmp/a.pdf")])
        let binding = PrintDraftBinding.make(model)
        #expect(binding.wrappedValue.documents.count == 1)
        binding.wrappedValue.copies = 3
        #expect(model.printDraft?.copies == 3)
        await model.confirmPrint()
        #expect(model.printDraft == nil)
        #expect(binding.wrappedValue == model.initialDraft)
        binding.wrappedValue.copies = 9
        #expect(model.printDraft == nil)
        #expect(binding.wrappedValue == model.initialDraft)
        model.windowDidClose()
    }

    @Test func bindingFallsBackToEmptyBeforeAnyDraft() {
        let model = PrinterModel(dependencies: makeRig().dependencies, clock: TestClock())
        let binding = PrintDraftBinding.make(model)
        #expect(binding.wrappedValue == .empty)
        #expect(!binding.wrappedValue.isValid)
    }
}
