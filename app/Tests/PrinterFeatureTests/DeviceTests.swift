import Foundation
import KyoCore
import Testing
@testable import PrinterFeature

@MainActor @Suite struct DeviceTests {
    @Test func settingsLoadWhenIdle() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(model.isDeviceReachable)
        await model.loadSettings()
        #expect(model.settingsPhase == .loaded)
        #expect(model.deviceValues["ECOPRINT"] == "OFF")
        #expect(model.sleepText == "30")
    }

    @Test func deviceGroupHiddenWhenUnreachable() async {
        let rig = makeRig(report: .failure(.unreachable))
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        #expect(!model.isDeviceReachable)
        await model.loadSettings()
        #expect(model.settingsPhase == .notLoaded)
    }

    @Test func busyWhenPrinterIsPrintingAndNothingIsSent() async {
        let rig = makeRig(report: .success(makeReport(.printing)), jobs: [foreignJob(1)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.loadSettings()
        #expect(model.settingsPhase == .busy)
        await model.setSetting(id: "eco", value: "ON")
        #expect(model.settingsPhase == .busy)
        #expect(await rig.settings.written.isEmpty)
    }

    @Test func busyWhenThisMacHasAJob() async {
        let rig = makeRig(jobs: [ownJob(2)])
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        model.windowDidClose()
        await model.loadSettings()
        #expect(model.settingsPhase == .busy)
    }

    @Test func busyResultFromDeviceShowsCalmMessage() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.loadSettings()
        await rig.settings.setFailure(.busy)
        await model.setSetting(id: "eco", value: "ON")
        #expect(model.settingsPhase == .busy)
        #expect(model.deviceValues["ECOPRINT"] == "OFF")
        #expect(PrinterText.string(.deviceBusy) != PKey.deviceBusy.rawValue)
    }

    @Test func busyOnReadShowsBusy() async {
        let rig = makeRig()
        await rig.settings.setFailure(.busy)
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.loadSettings()
        #expect(model.settingsPhase == .busy)
    }

    @Test func ecoPowerSaveAndSleepAreWrittenWithReadBack() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.loadSettings()
        await model.setSetting(id: "eco", value: "ON")
        await model.setSetting(id: "psave", value: "OFF")
        model.sleepText = " 45 "
        await model.applySleep()
        #expect(await rig.settings.written == ["ECOPRINT=ON", "POWERSAVE=OFF", "POWERSAVETIME=45"])
        #expect(model.deviceValues["ECOPRINT"] == "ON")
        #expect(model.sleepText == "45")
        #expect(model.noticeText == PrinterText.string(.noticeDeviceSet))
    }

    @Test func sleepOutsideRangeIsRejected() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.loadSettings()
        for text in ["4", "241", "abc", ""] {
            model.sleepText = text
            await model.applySleep()
            #expect(model.noticeText == PrinterText.string(.errorInvalidValue, ["sleep", text]))
        }
        #expect(await rig.settings.written.isEmpty)
    }

    @Test func unknownSettingIsIgnored() async {
        let rig = makeRig()
        let model = PrinterModel(dependencies: rig.dependencies, clock: TestClock())
        await model.refresh()
        await model.setSetting(id: "bogus", value: "1")
        #expect(await rig.settings.written.isEmpty)
    }

    @Test func noticesMapEveryFailure() {
        let failures: [PrinterFailure] = [.unreachable, .busy, .refused(status: 5), .settingNotAllowed("x"),
                                           .invalidValue(setting: "a", value: "b"), .notOwner]
        for failure in failures { #expect(!Notice.failure(failure).text.isEmpty) }
        for failure in [PrepareFailure.empty, .unreadable, .unsupportedType("z")] { #expect(!Notice.preparation(failure).text.isEmpty) }
    }

    @Test func everyConditionAndStateHasText() {
        let conditions: [DeviceCondition] = [.ready, .sleeping, .printing, .paperOut, .jam, .coverOpen, .tonerLow,
                                             .tonerEmpty, .offline, .unknown(raw: "7")]
        for condition in conditions {
            let (key, arguments) = PKey.condition(condition)
            #expect(PrinterText.string(key, arguments) != key.rawValue)
        }
        for state in [JobState.pending, .held, .processing, .stopped, .canceled, .aborted, .completed, .unknown] {
            #expect(PrinterText.string(PKey.jobState(state)) != PKey.jobState(state).rawValue)
        }
        for fill in [TrayFill.empty, .some, .percent(40), .unknown] { #expect(!StatusHeaderView.fillText(fill).isEmpty) }
    }
}
