import Foundation
import KyoCore
import Observation

public enum StatusPhase: Equatable, Sendable {
    case notChecked
    case checking
    case reachable(DeviceReport)
    case unreachable
}

public enum QueuePhase: Equatable, Sendable {
    case unknown
    case notSetUp
    case ready(PrinterAttributes)
}

public enum SettingsPhase: Equatable, Sendable {
    case notLoaded
    case loading
    case loaded
    case busy
}

public struct PrinterTimings: Sendable, Equatable {
    public var watchInterval: Double
    public var watchGrace: Double
    public var minimumCheckInterval: Double
    public var discoveryTimeout: Double

    public init(watchInterval: Double = 5, watchGrace: Double = 60, minimumCheckInterval: Double = 60,
                discoveryTimeout: Double = 4) {
        self.watchInterval = watchInterval
        self.watchGrace = watchGrace
        self.minimumCheckInterval = minimumCheckInterval
        self.discoveryTimeout = discoveryTimeout
    }
}

@MainActor
@Observable
public final class PrinterModel {
    public let dependencies: PrinterDependencies
    let clock: any PrinterClock
    let timings: PrinterTimings

    public internal(set) var statusPhase: StatusPhase = .notChecked
    public internal(set) var queuePhase: QueuePhase = .unknown
    public internal(set) var jobs: [PrintJob] = []
    public internal(set) var lastCheckedAt: Date?
    public internal(set) var isRefreshing = false
    public internal(set) var isWatching = false
    public internal(set) var repairSuggested = false
    public internal(set) var settingsPhase: SettingsPhase = .notLoaded
    public internal(set) var deviceValues: [String: String] = [:]
    public internal(set) var cancelTarget: PrintJob?
    public var isSetupPresented = false
    public var isConfirmationPresented = false
    public var printDraft: PrintDraft?
    public internal(set) var initialDraft: PrintDraft = .empty
    public var sleepText = ""
    var notice: Notice?
    var watchTask: Task<Void, Never>?

    public init(dependencies: PrinterDependencies, clock: any PrinterClock = SystemPrinterClock(),
                timings: PrinterTimings = PrinterTimings()) {
        self.dependencies = dependencies
        self.clock = clock
        self.timings = timings
    }

    public var noticeText: String? { notice?.text }

    public var endpoint: PrinterEndpoint? {
        guard case .ready(let attributes) = queuePhase else { return nil }
        return PrinterEndpoint(deviceURI: attributes.deviceURI)
    }

    public var isSetUp: Bool {
        if case .ready = queuePhase { return true }
        return false
    }

    public var report: DeviceReport? {
        if case .reachable(let report) = statusPhase { return report }
        return nil
    }

    public var checkedAt: Date? { report?.checkedAt ?? lastCheckedAt }

    public var hasActiveJob: Bool {
        jobs.contains { $0.state.isActive && $0.isOwned(by: dependencies.userName) }
    }

    public var isOtherComputerPrinting: Bool {
        report?.condition == .printing && !hasActiveJob
    }

    public var isDeviceReachable: Bool { report != nil }

    public var canTouchDevice: Bool {
        guard let report else { return false }
        return !hasActiveJob && report.condition.isIdle
    }

    public func canCancel(_ job: PrintJob) -> Bool {
        job.state.isActive && job.isOwned(by: dependencies.userName)
    }

    public func windowDidOpen() async {
        if let last = lastCheckedAt, clock.now().timeIntervalSince(last) < timings.minimumCheckInterval {
            startWatchIfNeeded()
            return
        }
        await refresh()
        await checkConnection()
    }

    public func windowDidClose() {
        watchTask?.cancel()
        watchTask = nil
        isWatching = false
    }

    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        statusPhase = report.map(StatusPhase.reachable) ?? .checking
        await loadQueue()
        await loadJobs()
        await loadStatus()
        lastCheckedAt = clock.now()
        startWatchIfNeeded()
    }

    func loadQueue() async {
        do {
            let attributes = try await dependencies.queue.attributes()
            queuePhase = PrinterEndpoint(deviceURI: attributes.deviceURI) == nil ? .notSetUp : .ready(attributes)
        } catch {
            queuePhase = .notSetUp
        }
    }

    func loadJobs() async {
        guard let all = try? await dependencies.queue.jobs(which: .all) else { return }
        let active = all.filter { $0.state.isActive }.sorted { $0.id > $1.id }
        let finished = all.filter { !$0.state.isActive }.sorted { $0.id > $1.id }.prefix(10)
        jobs = active + finished
    }

    func loadStatus() async {
        guard let endpoint else {
            statusPhase = .notChecked
            return
        }
        do {
            var report = try await dependencies.status.report(for: endpoint)
            if report.checkedAt == nil { report.checkedAt = clock.now() }
            statusPhase = .reachable(report)
        } catch {
            statusPhase = .unreachable
            settingsPhase = .notLoaded
        }
    }

    public func checkConnection() async {
        guard let endpoint else {
            repairSuggested = false
            return
        }
        guard let found = await Self.firstBatch(from: dependencies.discovery, timeout: timings.discoveryTimeout, clock: clock) else {
            return
        }
        repairSuggested = !found.contains(endpoint)
    }

    static func firstBatch(from discovery: any PrinterDiscovery, timeout: Double,
                           clock: any PrinterClock) async -> [PrinterEndpoint]? {
        await withTaskGroup(of: [PrinterEndpoint]?.self) { group in
            group.addTask {
                for await batch in discovery.endpoints() where !batch.isEmpty { return batch }
                return nil
            }
            group.addTask {
                try? await clock.sleep(seconds: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    func startWatchIfNeeded() {
        guard watchTask == nil, hasActiveJob else { return }
        isWatching = true
        watchTask = Task { [weak self] in
            await self?.runWatch()
        }
    }

    func runWatch() async {
        var watch = JobWatch()
        while !Task.isCancelled {
            await loadJobs()
            guard watch.shouldContinue(hasActiveJob: hasActiveJob, now: clock.now(), grace: timings.watchGrace) else { break }
            await loadStatus()
            lastCheckedAt = clock.now()
            do {
                try await clock.sleep(seconds: timings.watchInterval)
            } catch {
                break
            }
        }
        isWatching = false
        watchTask = nil
    }

    public func requestCancel(_ job: PrintJob) {
        guard canCancel(job) else {
            notice = .key(.errorNotOwner)
            return
        }
        cancelTarget = job
        isConfirmationPresented = true
    }

    public func dismissConfirmation() {
        isConfirmationPresented = false
        cancelTarget = nil
    }

    public func confirmCancel() async {
        guard let job = cancelTarget else { return }
        isConfirmationPresented = false
        cancelTarget = nil
        do {
            try await dependencies.queue.cancel(jobID: job.id, user: dependencies.userName)
            notice = .key(.noticeJobCancelled)
        } catch let failure as PrinterFailure {
            notice = .failure(failure)
        } catch {
            notice = .key(.errorGeneric)
        }
        await loadJobs()
    }

    public func handleDrop(_ urls: [URL]) {
        Task { await prepareDrop(urls) }
    }

    public func prepareDrop(_ urls: [URL]) async {
        guard isSetUp else {
            notice = .key(.dropSetup)
            isSetupPresented = true
            return
        }
        var documents: [PreparedDocument] = []
        for url in urls {
            do {
                documents.append(try await dependencies.preparer.prepare(url))
            } catch let failure as PrepareFailure {
                notice = .preparation(failure)
            } catch {
                notice = .key(.errorGeneric)
            }
        }
        guard !documents.isEmpty else { return }
        let draft = PrintDraft(documents: documents)
        initialDraft = draft
        printDraft = draft
    }

    public func cancelDraft() {
        printDraft = nil
    }

    public func confirmPrint() async {
        guard let draft = printDraft, draft.isValid else { return }
        let ticket = draft.ticket
        printDraft = nil
        var sent: [String] = []
        for document in draft.documents {
            do {
                let id = try await dependencies.queue.print(document.pdf, jobName: document.name,
                                                            user: dependencies.userName, ticket: ticket)
                sent.append("\(id)")
            } catch let failure as PrinterFailure {
                notice = .failure(failure)
            } catch {
                notice = .key(.errorGeneric)
            }
        }
        if !sent.isEmpty { notice = .key(.noticePrintSent, [sent.joined(separator: ", ")]) }
        await loadJobs()
        startWatchIfNeeded()
    }

    public func loadSettings() async {
        guard let endpoint, isDeviceReachable else { return }
        guard canTouchDevice else {
            settingsPhase = .busy
            return
        }
        settingsPhase = .loading
        do {
            deviceValues = try await dependencies.settings.read(on: endpoint)
            sleepText = deviceValues["POWERSAVETIME"] ?? sleepText
            settingsPhase = .loaded
        } catch PrinterFailure.busy {
            settingsPhase = .busy
        } catch let failure as PrinterFailure {
            settingsPhase = .notLoaded
            notice = .failure(failure)
        } catch {
            settingsPhase = .notLoaded
            notice = .key(.errorGeneric)
        }
    }

    public func setSetting(id: String, value: String) async {
        guard let endpoint, let setting = DeviceSetting.setting(id: id) else { return }
        guard canTouchDevice else {
            settingsPhase = .busy
            return
        }
        do {
            let confirmed = try await dependencies.settings.set(setting, value: value, on: endpoint)
            deviceValues[setting.code] = confirmed
            if id == "sleep" { sleepText = confirmed }
            settingsPhase = .loaded
            notice = .key(.noticeDeviceSet)
        } catch PrinterFailure.busy {
            settingsPhase = .busy
        } catch let failure as PrinterFailure {
            notice = .failure(failure)
        } catch {
            notice = .key(.errorGeneric)
        }
    }

    public func applySleep() async {
        await setSetting(id: "sleep", value: sleepText.trimmingCharacters(in: .whitespaces))
    }

    public func setupFinished() async {
        isSetupPresented = false
        repairSuggested = false
        await refresh()
    }
}
