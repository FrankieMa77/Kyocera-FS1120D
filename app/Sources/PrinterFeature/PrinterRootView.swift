import KyoCore
import SwiftUI
import UniformTypeIdentifiers

public typealias SetupSheetBuilder = @MainActor (_ finish: @escaping @MainActor () -> Void) -> AnyView

public struct PrinterRootView: View {
    let model: PrinterModel
    let setupSheet: SetupSheetBuilder?

    public init(model: PrinterModel, setupSheet: SetupSheetBuilder? = nil) {
        self.model = model
        self.setupSheet = setupSheet
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StatusHeaderView(model: model)
                if let text = model.noticeText {
                    Text(verbatim: text).font(.callout).foregroundStyle(.secondary)
                }
                DropZoneView(model: model)
                JobsListView(model: model)
                DeviceGroupView(model: model)
            }
            .padding(20)
        }
        .navigationTitle(PrinterText.string(.printerTitle))
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label(PrinterText.string(.actionRefresh), systemImage: "arrow.clockwise")
                }
                .help(PrinterText.string(.actionRefreshHelp))
                .disabled(model.isRefreshing)
            }
        }
        .task { await model.windowDidOpen() }
        .onDisappear { model.windowDidClose() }
        .sheet(isPresented: Binding(get: { model.printDraft != nil }, set: { if !$0 { model.cancelDraft() } })) {
            PrintSheetView(model: model)
        }
        .sheet(isPresented: Binding(get: { model.isSetupPresented }, set: { model.isSetupPresented = $0 })) {
            if let setupSheet {
                setupSheet { Task { await model.setupFinished() } }
            }
        }
        .confirmationDialog(
            PrinterText.string(.confirmCancelTitle, [model.cancelTarget?.name ?? ""]),
            isPresented: Binding(get: { model.isConfirmationPresented }, set: { if !$0 { model.dismissConfirmation() } })
        ) {
            Button(PrinterText.string(.actionCancelJob), role: .destructive) {
                Task { await model.confirmCancel() }
            }
            Button(PrinterText.string(.actionKeepJob), role: .cancel) { model.dismissConfirmation() }
        } message: {
            Text(printer: .confirmCancelMessage)
        }
    }
}

struct StatusHeaderView: View {
    let model: PrinterModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                content
                if let checked = model.checkedAt {
                    Text(verbatim: PrinterText.string(.statusChecked, [checked.formatted(date: .omitted, time: .standard)]))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(printer: .statusNotChecked).font(.caption).foregroundStyle(.secondary)
                }
                if model.repairSuggested { repairRow }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(printer: .sectionStatus)
        }
    }

    @ViewBuilder private var content: some View {
        if !model.isSetUp, model.queuePhase == .notSetUp {
            Text(printer: .statusNotSetUp)
            Button { model.isSetupPresented = true } label: { Text(printer: .actionSetUp) }
        } else {
            switch model.statusPhase {
            case .notChecked:
                EmptyView()
            case .checking:
                ProgressView { Text(printer: .statusChecking) }
            case .unreachable:
                Text(printer: .statusUnreachableTitle).font(.headline)
                Text(printer: .statusUnreachableDetail).font(.callout).foregroundStyle(.secondary)
            case .reachable(let report):
                reportRows(report)
            }
        }
    }

    @ViewBuilder private func reportRows(_ report: DeviceReport) -> some View {
        let (key, arguments) = PKey.condition(report.condition)
        Text(verbatim: PrinterText.string(key, arguments)).font(.headline)
            .foregroundStyle(report.condition.isError ? Color.red : Color.primary)
        if model.isOtherComputerPrinting { Text(printer: .statusOtherPrinting) }
        if model.isWatching { Text(printer: .statusWatching).font(.caption).foregroundStyle(.secondary) }
        if let toner = report.tonerPercent {
            LabeledContent(PrinterText.string(.statusToner)) {
                Text(verbatim: "\(toner)%")
            }
        }
        ForEach(Array(report.trays.enumerated()), id: \.offset) { _, tray in
            LabeledContent(tray.name) { Text(verbatim: Self.fillText(tray.fill)) }
        }
        if let display = report.displayText, !display.isEmpty {
            LabeledContent(PrinterText.string(.statusDisplay)) { Text(verbatim: display) }
        }
        if let pages = report.pages {
            LabeledContent(PrinterText.string(.statusPages)) { Text(verbatim: pages.formatted()) }
        }
        switch report.wasteBox {
        case .nearFull: Text(printer: .statusWasteNearFull).foregroundStyle(.orange)
        case .full: Text(printer: .statusWasteFull).foregroundStyle(.red)
        case .ok, .unknown: EmptyView()
        }
    }

    var repairRow: some View {
        HStack {
            Text(printer: .statusRepair).font(.callout)
            Spacer()
            Button { model.isSetupPresented = true } label: { Text(printer: .actionRepair) }
        }
    }

    static func fillText(_ fill: TrayFill) -> String {
        switch fill {
        case .empty: PrinterText.string(.trayEmpty)
        case .some: PrinterText.string(.trayHasPaper)
        case .percent(let value): PrinterText.string(.trayPercent, ["\(value)"])
        case .unknown: PrinterText.string(.trayUnknown)
        }
    }
}

struct DropZoneView: View {
    let model: PrinterModel
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down").font(.largeTitle)
            if model.isSetUp {
                Text(printer: .dropTitle).font(.headline)
                Text(printer: .dropFormats).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(printer: .dropSetup).font(.headline)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [6]))
        )
        .dropDestination(for: URL.self) { urls, _ in
            model.handleDrop(urls.filter(\.isFileURL))
            return true
        } isTargeted: { isTargeted = $0 }
    }
}

struct JobsListView: View {
    let model: PrinterModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if model.jobs.isEmpty {
                    Text(printer: .jobsEmpty).foregroundStyle(.secondary)
                }
                ForEach(model.jobs) { job in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(verbatim: job.name)
                            HStack(spacing: 6) {
                                Text(printer: PKey.jobState(job.state))
                                if !job.isOwned(by: model.dependencies.userName) {
                                    Text(verbatim: PrinterText.string(.jobsOtherUser, [job.user]))
                                }
                                if let sheets = job.sheets {
                                    Text(verbatim: PrinterText.string(.jobsSheets, ["\(sheets)"]))
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.canCancel(job) {
                            Button { model.requestCancel(job) } label: { Text(printer: .actionCancelJob) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(printer: .sectionJobs)
        }
    }
}

struct DeviceGroupView: View {
    let model: PrinterModel

    var body: some View {
        if model.isDeviceReachable {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    switch model.settingsPhase {
                    case .notLoaded:
                        Button { Task { await model.loadSettings() } } label: { Text(printer: .deviceLoad) }
                    case .loading:
                        ProgressView { Text(printer: .deviceLoading) }
                    case .busy:
                        Text(printer: .deviceBusy).foregroundStyle(.secondary)
                        Button { Task { await model.loadSettings() } } label: { Text(printer: .deviceLoad) }
                    case .loaded:
                        controls
                    }
                    Text(printer: .deviceNote).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(printer: .sectionDevice)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Toggle(isOn: Binding(
            get: { model.deviceValues["ECOPRINT"] == "ON" },
            set: { value in Task { await model.setSetting(id: "eco", value: value ? "ON" : "OFF") } }
        )) { Text(printer: .deviceEco) }
        Toggle(isOn: Binding(
            get: { model.deviceValues["POWERSAVE"] != "OFF" },
            set: { value in Task { await model.setSetting(id: "psave", value: value ? "ON" : "OFF") } }
        )) { Text(printer: .devicePowerSave) }
        HStack {
            Text(verbatim: PrinterText.string(.deviceSleep, ["5-240"]))
            TextField("", text: Binding(get: { model.sleepText }, set: { model.sleepText = $0 }))
                .frame(width: 70).textFieldStyle(.roundedBorder)
            Button { Task { await model.applySleep() } } label: { Text(printer: .deviceSleepApply) }
        }
    }
}

struct PrintSheetView: View {
    let model: PrinterModel

    var body: some View {
        let draft = PrintDraftBinding.make(model)
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: PrinterText.string(.printTitle, [draft.wrappedValue.title])).font(.title3.bold())
            Text(verbatim: PrinterText.string(.printPages, ["\(draft.wrappedValue.totalPages)"]))
                .font(.caption).foregroundStyle(.secondary)
            Stepper(value: draft.copies, in: 1...99) {
                Text(verbatim: PrinterText.string(.printCopies, ["\(draft.wrappedValue.copies)"]))
            }
            Picker(selection: draft.sides) {
                ForEach(Sides.allCases, id: \.self) { sides in
                    Text(printer: PKey.sides(sides)).tag(sides)
                }
            } label: { Text(printer: .printSides) }
            TextField(PrinterText.string(.printPageRangePrompt), text: draft.pageRangeText)
            if !draft.wrappedValue.isRangeValid {
                Text(printer: .printPageRangeInvalid).font(.caption).foregroundStyle(.red)
            }
            Picker(selection: draft.resolution) {
                ForEach(PrintTicket.resolutions, id: \.self) { value in
                    Text(verbatim: PrinterText.string(.printDpi, ["\(value)"])).tag(value)
                }
            } label: { Text(printer: .printResolution) }
            Picker(selection: draft.tray) {
                ForEach(PrintDraft.trayChoices, id: \.self) { tray in
                    Text(printer: PKey.tray(tray)).tag(tray)
                }
            } label: { Text(printer: .printTray) }
            HStack {
                Spacer()
                Button { model.cancelDraft() } label: { Text(printer: .actionCancel) }
                    .keyboardShortcut(.cancelAction)
                Button { Task { await model.confirmPrint() } } label: { Text(printer: .actionPrint) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.wrappedValue.isValid)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
