import Foundation
import KyoCore

public struct PrivilegedFailure: Error, Sendable, Equatable {
    public var number: Int
    public var message: String

    public init(number: Int, message: String) {
        self.number = number
        self.message = message
    }
}

public protocol PrivilegedRunner: Sendable {
    func run(source: String) async throws -> String
}

public enum SetupFailureReason: Sendable, Equatable {
    case usage
    case invalidQueueName
    case invalidDeviceURI
    case queueMissing
    case unsafePath
    case installFailed
    case payloadMissing
    case notInstalled
    case otherQueueInstalled
    case backupMissing
    case activeJobs
    case signatureInvalid
    case notDuplicate
    case unknown(String)

    public init(exitCode: Int, message: String) {
        switch exitCode {
        case 2: self = .usage
        case 3: self = .invalidQueueName
        case 4: self = .invalidDeviceURI
        case 5: self = .queueMissing
        case 6: self = .unsafePath
        case 7: self = .installFailed
        case 8: self = .payloadMissing
        case 9: self = .notInstalled
        case 10: self = .otherQueueInstalled
        case 11: self = .backupMissing
        case 12: self = .activeJobs
        case 13: self = .signatureInvalid
        case 14: self = .notDuplicate
        default: self = .unknown(message)
        }
    }

    public var key: String {
        switch self {
        case .invalidQueueName: "error.invalidQueueName"
        case .invalidDeviceURI: "error.invalidDeviceURI"
        case .queueMissing: "error.queueMissing"
        case .unsafePath: "error.unsafePath"
        case .installFailed: "error.installFailed"
        case .payloadMissing: "error.payloadMissing"
        case .notInstalled: "error.notInstalled"
        case .otherQueueInstalled: "error.otherQueueInstalled"
        case .backupMissing: "error.backupMissing"
        case .activeJobs: "error.activeJobs"
        case .signatureInvalid: "error.signatureInvalid"
        case .notDuplicate: "error.notDuplicate"
        case .usage, .unknown: "error.unknown"
        }
    }
}

public enum SetupRunResult: Sendable, Equatable {
    case completed
    case cancelled
    case failed(SetupFailureReason)

    public static let userCancelledNumber = -128
}

public enum AppleScriptSource {
    public static func literal(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    public static func arguments(for plan: SetupPlan) -> [String] {
        switch plan.action {
        case .uninstall: ["uninstall"]
        case .removeDuplicate: ["remove", plan.queueName]
        case .create, .switch, .update, .repair:
            ["install", plan.queueName, plan.deviceURI ?? ""] + (plan.makeDefault ? ["default"] : [])
        }
    }

    public static func make(scriptPath: String, plan: SetupPlan, prompt: String) -> String {
        var parts = ["\"/bin/sh \"", "quoted form of \(literal(scriptPath))"]
        for argument in arguments(for: plan) {
            parts.append("\" \"")
            parts.append("quoted form of \(literal(argument))")
        }
        return "do shell script \(parts.joined(separator: " & ")) with prompt \(literal(prompt)) with administrator privileges"
    }
}

public struct SetupExecutor: Sendable {
    public var runner: any PrivilegedRunner
    public var scriptPath: String
    public var prompt: String

    public init(runner: any PrivilegedRunner, scriptPath: String, prompt: String) {
        self.runner = runner
        self.scriptPath = scriptPath
        self.prompt = prompt
    }

    public func run(_ plan: SetupPlan) async throws -> SetupRunResult {
        try SetupValidation.validate(plan)
        let source = AppleScriptSource.make(scriptPath: scriptPath, plan: plan, prompt: prompt)
        do {
            _ = try await runner.run(source: source)
            return .completed
        } catch let failure as PrivilegedFailure {
            if failure.number == SetupRunResult.userCancelledNumber { return .cancelled }
            return .failed(SetupFailureReason(exitCode: failure.number, message: failure.message))
        }
    }
}
