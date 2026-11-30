import DiscoveryKit
import Foundation
import KyoCore
import SetupKit

enum CLI {
    static func run(_ arguments: [String], environment: CLIEnvironment, output: any Output) async -> Int32 {
        let parsed: ParsedArguments
        do {
            parsed = try ArgumentParser.parse(arguments)
        } catch UsageError.message(let message) {
            output.err("kyodesk-cli: \(message)")
            return 2
        } catch {
            output.err("kyodesk-cli: \(error)")
            return 2
        }
        if parsed.command == .help {
            output.out(ArgumentParser.usage)
            return 0
        }
        do {
            return try await execute(parsed, environment: environment, output: output)
        } catch UsageError.message(let message) {
            output.err("kyodesk-cli: \(message)")
            return 2
        } catch {
            output.err("kyodesk-cli: \(Formatting.failure(error))")
            return 1
        }
    }

    private static func execute(_ parsed: ParsedArguments, environment: CLIEnvironment, output: any Output) async throws -> Int32 {
        switch parsed.command {
        case .help:
            return 0
        case .discover:
            return try await discover(parsed, environment, output)
        case .status:
            let endpoint = try await endpoint(parsed, environment)
            Formatting.report(try await environment.snmp.report(for: endpoint)).forEach(output.out)
            return 0
        case .pjlStatus:
            let endpoint = try await endpoint(parsed, environment)
            Formatting.report(try await environment.pjl.report(for: endpoint)).forEach(output.out)
            return 0
        case .settings:
            let endpoint = try await endpoint(parsed, environment)
            let values = try await environment.settings.read(on: endpoint)
            for setting in DeviceSetting.catalog {
                output.out("\(setting.id): \(values[setting.code] ?? "unknown")")
            }
            return 0
        case .set(let id, let value):
            guard let setting = DeviceSetting.setting(id: id) else { throw UsageError.message("unknown setting: \(id)") }
            let normalized = try setting.validated(normalize(value, for: setting))
            let endpoint = try await endpoint(parsed, environment)
            let confirmed = try await environment.settings.set(setting, value: normalized, on: endpoint)
            output.out("\(id): \(confirmed)")
            return 0
        case .queues:
            let raw = try await environment.queues.rawQueues()
            for queue in raw.sorted(by: { $0.name < $1.name }) {
                let kind = QueueClassifier.classify(queue).map(\.rawValue) ?? "other"
                output.out("\(queue.name)\t\(kind)\t\(queue.deviceURI)")
            }
            return 0
        case .jobs(let filter):
            let jobs = try await environment.queue.jobs(which: JobFilter(rawValue: filter) ?? .active)
            for job in jobs { output.out("\(job.id)\t\(job.state.rawValue)\t\(job.user)\t\(job.name)") }
            if jobs.isEmpty { output.out("no jobs") }
            return 0
        case .cancel(let id):
            try await environment.queue.cancel(jobID: id, user: environment.userName)
            output.out("cancelled \(id)")
            return 0
        case .print(let file, let hold):
            let document = try await environment.preparer.prepare(URL(fileURLWithPath: file))
            let ticket = PrintTicket(holdUntilReleased: hold)
            let id = try await environment.queue.print(document.pdf, jobName: document.name, user: environment.userName, ticket: ticket)
            output.out("job \(id)\(hold ? " held" : "")")
            return 0
        case .setupDryRun:
            return try await setupDryRun(parsed, environment, output)
        }
    }

    static func normalize(_ value: String, for setting: DeviceSetting) -> String {
        if case .choice = setting.kind { return value.uppercased() }
        return value
    }

    private static func endpoint(_ parsed: ParsedArguments, _ environment: CLIEnvironment) async throws -> PrinterEndpoint {
        if let host = parsed.host {
            do {
                return try ManualHost.endpoint(host: host)
            } catch {
                throw UsageError.message("invalid --host: use a name ending in .local or an IPv4 address")
            }
        }
        guard let found = await firstEndpoint(environment) else {
            throw UsageError.message("no printer found by discovery; pass --host")
        }
        return found
    }

    private static func firstEndpoint(_ environment: CLIEnvironment) async -> PrinterEndpoint? {
        let discovery = environment.discovery
        let timeout = environment.discoveryTimeout
        return await withTaskGroup(of: PrinterEndpoint?.self) { group in
            group.addTask {
                for await batch in discovery.endpoints() {
                    if let first = batch.first { return first }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    private static func discover(_ parsed: ParsedArguments, _ environment: CLIEnvironment, _ output: any Output) async throws -> Int32 {
        let found: PrinterEndpoint
        if parsed.host != nil {
            found = try await endpoint(parsed, environment)
        } else if let first = await firstEndpoint(environment) {
            found = first
        } else {
            output.err("kyodesk-cli: no printer found")
            return 1
        }
        output.out("\(found.host):\(found.port)")
        output.out(found.deviceURI)
        return 0
    }

    private static func setupDryRun(_ parsed: ParsedArguments, _ environment: CLIEnvironment, _ output: any Output) async throws -> Int32 {
        let endpoint = try await endpoint(parsed, environment)
        guard let version = environment.bundleVersion(parsed.app) else {
            throw UsageError.message("no setup payload in \(parsed.app); pass --app <path-to-Kyo Desk.app>")
        }
        let inspector = SetupInspector(source: environment.queues, receipts: environment.receipts, bundledVersion: version)
        let state = try await inspector.inspect(endpoint: endpoint)
        guard let action = state.offers().first(where: { $0 != .uninstall }) else {
            output.out("nothing to do: the queue is already set up for \(endpoint.host)")
            return 0
        }
        let plan = try state.plan(action, deviceURI: endpoint.deviceURI)
        let script = parsed.app + "/Contents/Resources/setup/setup.sh"
        let words = [script] + AppleScriptSource.arguments(for: plan)
        output.out("action: \(action.rawValue)")
        output.out("sudo " + words.map(Formatting.quoted).joined(separator: " "))
        return 0
    }
}
