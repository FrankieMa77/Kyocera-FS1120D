import Foundation
import KyoPJLKit

public struct WrapperConfiguration: Sendable {
    public static let defaultChildPath = "/usr/libexec/cups/filter/rastertohp"

    public var childPath: String
    public var input: Int32
    public var output: Int32
    public var error: Int32
    public var back: Int32
    public var silentBudget: TimeInterval
    public var jobEndLimit: TimeInterval

    public init(childPath: String = WrapperConfiguration.defaultChildPath, input: Int32 = 0, output: Int32 = 1,
                error: Int32 = 2, back: Int32 = 3, silentBudget: TimeInterval = 10,
                jobEndLimit: TimeInterval = 900) {
        self.childPath = childPath
        self.input = input
        self.output = output
        self.error = error
        self.back = back
        self.silentBudget = silentBudget
        self.jobEndLimit = jobEndLimit
    }
}

public enum WrapperFraming {
    public static let uel = PJL.uel
    public static let ecoOption = "kyoecoprint=on"

    public static func jobName(jobID: String) -> String { "kyo-\(jobID)" }

    public static func ecoPrintRequested(options: String) -> Bool {
        options.split(whereSeparator: { $0 == " " || $0 == "\t" }).contains { $0.lowercased() == ecoOption }
    }

    public static func header(jobID: String, ecoPrint: Bool) -> Data {
        var lines = [
            "@PJL JOB NAME=\"\(jobName(jobID: jobID))\"",
            "@PJL USTATUS JOB=ON",
            "@PJL USTATUS DEVICE=ON",
        ]
        if ecoPrint { lines.append("@PJL SET ECOPRINT=ON") }
        lines.append("@PJL ENTER LANGUAGE=PCL")
        return Data((uel + lines.map { $0 + "\r\n" }.joined()).utf8)
    }

    public static func trailer(jobID: String) -> Data {
        let lines = [
            "@PJL EOJ NAME=\"\(jobName(jobID: jobID))\"",
            "@PJL USTATUS DEVICE=OFF",
            "@PJL USTATUS JOB=OFF",
        ]
        return Data((uel + lines.map { $0 + "\r\n" }.joined() + uel).utf8)
    }
}

public final class StatusRelay {
    private var lastCondition: PJLCondition?
    private var lastDisplay: String?

    public init() {}

    public func lines(for event: USTATUSEvent) -> [String] {
        guard event.category == .device else { return [] }
        var lines: [String] = []
        let condition = event.condition
        if condition != .other, condition != lastCondition {
            lines.append(contentsOf: StatusCode.stateLines(for: condition))
            lastCondition = condition
        }
        if let display = event.display, !display.isEmpty, display != lastDisplay {
            lines.append("INFO: \(display)")
            lastDisplay = display
        }
        return lines
    }
}

public final class Wrapper: @unchecked Sendable {
    private let configuration: WrapperConfiguration
    private let lock = NSLock()
    private var terminationRequested = false
    private var child: Process?

    public init(configuration: WrapperConfiguration = WrapperConfiguration()) {
        self.configuration = configuration
    }

    public func requestTermination() {
        lock.lock()
        terminationRequested = true
        let running = child
        lock.unlock()
        if let running, running.isRunning { running.terminate() }
    }

    private var isTerminationRequested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminationRequested
    }

    private func write(_ data: Data, to fd: Int32) {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { Foundation.write(fd, $0.baseAddress, $0.count) }
            if count > 0 { offset += count } else if count < 0 && errno == EINTR { continue } else { return }
        }
    }

    private func report(_ line: String) {
        write(Data((line + "\n").utf8), to: configuration.error)
    }

    private enum Poll {
        case data(Data)
        case idle
        case invalid
    }

    private func poll(milliseconds: Int32) -> Poll {
        var descriptor = pollfd(fd: configuration.back, events: Int16(POLLIN), revents: 0)
        let ready = Foundation.poll(&descriptor, 1, milliseconds)
        if ready < 0 { return errno == EINTR ? .idle : .invalid }
        if ready == 0 { return .idle }
        if descriptor.revents & Int16(POLLNVAL) != 0 { return .invalid }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(configuration.back, &buffer, buffer.count)
        if count > 0 { return .data(Data(buffer[0..<count])) }
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return .idle }
        usleep(20_000)
        return .idle
    }

    public func run(arguments: [String]) -> Int32 {
        guard arguments.count >= 6 else {
            report("ERROR: rastertokyo: expected job-id user title copies options [file]")
            return 1
        }
        guard FileManager.default.isExecutableFile(atPath: configuration.childPath) else {
            report("ERROR: rastertokyo: \(configuration.childPath) is missing")
            return 1
        }
        let jobID = arguments[1]
        let name = WrapperFraming.jobName(jobID: jobID)
        let ecoPrint = WrapperFraming.ecoPrintRequested(options: arguments[5])

        var inputHandle = FileHandle(fileDescriptor: configuration.input, closeOnDealloc: false)
        if arguments.count >= 7 {
            guard let file = FileHandle(forReadingAtPath: arguments[6]) else {
                report("ERROR: rastertokyo: cannot open \(arguments[6])")
                return 1
            }
            inputHandle = file
        }

        write(WrapperFraming.header(jobID: jobID, ecoPrint: ecoPrint), to: configuration.output)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: configuration.childPath)
        process.arguments = Array(arguments.dropFirst())
        process.standardInput = inputHandle
        process.standardOutput = FileHandle(fileDescriptor: configuration.output, closeOnDealloc: false)
        process.standardError = FileHandle(fileDescriptor: configuration.error, closeOnDealloc: false)

        lock.lock()
        child = process
        lock.unlock()
        do {
            try process.run()
        } catch {
            report("ERROR: rastertokyo: cannot start \(configuration.childPath)")
            write(Data(WrapperFraming.uel.utf8), to: configuration.output)
            return 1
        }
        if isTerminationRequested { process.terminate() }

        var parser = USTATUSParser()
        let relay = StatusRelay()
        var sawData = false
        var jobEnded = false
        var backValid = true

        func consume(_ data: Data) {
            for event in parser.feed(data) {
                sawData = true
                for line in relay.lines(for: event) { report(line) }
                if event.jobName == name, event.isJobEnd || event.isJobCancel { jobEnded = true }
            }
        }

        while process.isRunning {
            if !backValid { usleep(20_000); continue }
            switch poll(milliseconds: 50) {
            case .data(let data): consume(data)
            case .idle: break
            case .invalid: backValid = false
            }
        }
        process.waitUntilExit()
        let code: Int32 = process.terminationReason == .uncaughtSignal
            ? 128 + process.terminationStatus : process.terminationStatus

        if isTerminationRequested {
            write(Data(WrapperFraming.uel.utf8), to: configuration.output)
            return code
        }

        write(WrapperFraming.trailer(jobID: jobID), to: configuration.output)

        let trailerAt = Date()
        while !jobEnded, backValid, !isTerminationRequested {
            let elapsed = Date().timeIntervalSince(trailerAt)
            if elapsed >= configuration.jobEndLimit {
                report("WARNING: rastertokyo: no end report for \(name) after \(Int(configuration.jobEndLimit)) s")
                break
            }
            if !sawData && elapsed >= configuration.silentBudget { break }
            switch poll(milliseconds: 50) {
            case .data(let data): consume(data)
            case .idle: break
            case .invalid: backValid = false
            }
        }
        if isTerminationRequested { write(Data(WrapperFraming.uel.utf8), to: configuration.output) }
        return code
    }
}
