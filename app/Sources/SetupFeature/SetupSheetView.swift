import KyoCore
import SwiftUI

public struct SetupSheetView: View {
    @State private var model: SetupModel
    @Environment(\.openURL) private var openURL

    public init(model: SetupModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: SetupText.string(.title)).font(.title2.bold())
            content
            Spacer(minLength: 0)
            footer
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 360)
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView { Text(verbatim: SetupText.string(.loading)) }
        case .working:
            ProgressView { Text(verbatim: SetupText.string(.working)) }
        case .failed(let reason):
            Text(verbatim: SetupSheetView.failureText(reason)).foregroundStyle(.red)
        case .finished(let action):
            Text(verbatim: SetupText.string(SetupSheetView.doneKey(action)))
        case .confirming(let plan):
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: SetupSheetView.confirmationText(plan))
                Text(verbatim: SetupText.string(.adminNote)).font(.caption).foregroundStyle(.secondary)
            }
        case .ready:
            ScrollView { ready }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: SetupText.string(model.endpoint == nil ? .summaryNoEndpoint : model.summaryKey))
            discoveryRow
            if model.showsLocalNetworkHint { localNetworkHint }
            manualField
            Toggle(isOn: $model.makeDefault) { Text(verbatim: SetupText.string(.defaultToggle)) }
            if !model.duplicates.isEmpty { duplicatesSection }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var discoveryRow: some View {
        switch model.discovery {
        case .searching:
            ProgressView { Text(verbatim: SetupText.string(.searching)) }
        case .found(let endpoint):
            Text(verbatim: SetupText.string(.found, [endpoint.host])).font(.callout).foregroundStyle(.secondary)
        case .notFound:
            Text(verbatim: SetupText.string(.notFound)).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var localNetworkHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: SetupText.string(.localNetworkHint)).font(.callout)
            HStack {
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                        openURL(url)
                    }
                } label: { Text(verbatim: SetupText.string(.localNetworkOpen)) }
                Button { Task { await model.searchAgain() } } label: { Text(verbatim: SetupText.string(.searchAgain)) }
            }
        }
    }

    private var manualField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: SetupText.string(.hostLabel)).font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(SetupText.string(.hostPrompt), text: $model.manualHost).textFieldStyle(.roundedBorder)
                Button { model.useManualHost() } label: { Text(verbatim: SetupText.string(.hostUse)) }
                    .disabled(model.manualHost.isEmpty || model.manualHostIsInvalid)
            }
            if model.manualHostIsInvalid {
                Text(verbatim: SetupText.string(.hostInvalid)).font(.caption).foregroundStyle(.red)
            }
            if let manual = model.manualEndpoint {
                Text(verbatim: SetupText.string(.manualFound, [manual.host])).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var duplicatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: SetupText.string(.duplicatesTitle)).font(.headline)
            Text(verbatim: SetupText.string(.duplicatesNote)).font(.caption).foregroundStyle(.secondary)
            ForEach(model.duplicates) { duplicate in
                HStack {
                    Text(verbatim: duplicate.queue.name)
                    Spacer()
                    Button { Task { await model.request(.removeDuplicate, queue: duplicate.queue.name) } } label: {
                        Text(verbatim: SetupText.string(.actionRemove))
                    }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch model.phase {
            case .ready:
                Button { model.dismiss() } label: { Text(verbatim: SetupText.string(.actionClose)) }
                    .keyboardShortcut(.cancelAction)
                if model.canUndo {
                    Button { Task { await model.request(.uninstall) } } label: { Text(verbatim: SetupText.string(.actionUndo)) }
                }
                Spacer()
                if let action = model.primaryAction {
                    Button { Task { await model.request(action) } } label: {
                        Text(verbatim: SetupText.string(SetupSheetView.actionKey(action)))
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.endpoint == nil)
                }
            case .confirming:
                Button { model.cancelConfirmation() } label: { Text(verbatim: SetupText.string(.actionCancel)) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button { Task { await model.confirm() } } label: { Text(verbatim: SetupText.string(.actionContinue)) }
                    .keyboardShortcut(.defaultAction)
            case .failed:
                Button { model.dismiss() } label: { Text(verbatim: SetupText.string(.actionClose)) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button { Task { await model.load() } } label: { Text(verbatim: SetupText.string(.actionRetry)) }
            case .finished:
                Spacer()
                Button { model.close() } label: { Text(verbatim: SetupText.string(.actionDone)) }
                    .keyboardShortcut(.defaultAction)
            case .loading, .working:
                Spacer()
            }
        }
    }

    static func actionKey(_ action: SetupAction) -> SKey {
        switch action {
        case .create: .actionCreate
        case .switch: .actionSwitch
        case .repair: .actionRepair
        case .update: .actionRepair
        case .removeDuplicate: .actionRemove
        case .uninstall: .actionUndo
        }
    }

    static func doneKey(_ action: SetupAction) -> SKey {
        switch action {
        case .create: .doneCreate
        case .switch: .doneSwitch
        case .repair: .doneRepair
        case .update: .doneUpdate
        case .removeDuplicate: .doneRemoveDuplicate
        case .uninstall: .doneUndo
        }
    }

    static func confirmationText(_ plan: SetupPlan) -> String {
        switch plan.action {
        case .switch: SetupText.string(.confirmSwitch, [plan.queueName])
        case .removeDuplicate: SetupText.string(.confirmRemove, [plan.queueName])
        case .uninstall: SetupText.string(.confirmUndo)
        case .create, .repair, .update: ""
        }
    }

    static func failureText(_ reason: SetupFailureReason) -> String {
        switch reason {
        case .activeJobs: SetupText.string(.errorActiveJobs)
        case .notInstalledLocation: SetupText.string(.errorNotInstalled)
        case .invalidInput: SetupText.string(.errorInvalidInput)
        case .queueMissing: SetupText.string(.errorQueueMissing)
        case .signatureInvalid: SetupText.string(.errorSignatureInvalid)
        case .notDuplicate: SetupText.string(.errorNotDuplicate)
        case .unknown: SetupText.string(.errorUnknown)
        }
    }
}
