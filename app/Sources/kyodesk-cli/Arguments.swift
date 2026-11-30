import Foundation

enum Command: Equatable {
    case discover
    case status
    case pjlStatus
    case settings
    case set(id: String, value: String)
    case queues
    case jobs(filter: String)
    case cancel(id: Int)
    case print(file: String, hold: Bool)
    case setupDryRun
    case help
}

struct ParsedArguments: Equatable {
    var command: Command
    var host: String?
    var app: String
}

enum UsageError: Error, Equatable {
    case message(String)
}

enum ArgumentParser {
    static let defaultApp = "/Applications/Kyo Desk.app"

    static let usage = """
    usage: kyodesk-cli [--host <name.local|ipv4>] <command>
      discover
      status
      pjl-status
      settings
      set <eco|psave|sleep> <value>
      queues
      jobs [active|completed|all]
      cancel <job-id>
      print [--hold] <file>
      setup --dry-run [--app <path-to-Kyo Desk.app>]
    """

    static func parse(_ arguments: [String]) throws -> ParsedArguments {
        var host: String?
        var app = defaultApp
        var rest: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--host", "--app":
                guard index + 1 < arguments.count else { throw UsageError.message("\(argument) needs a value") }
                if argument == "--host" { host = arguments[index + 1] } else { app = arguments[index + 1] }
                index += 2
            case "-h", "--help":
                return ParsedArguments(command: .help, host: host, app: app)
            default:
                rest.append(argument)
                index += 1
            }
        }
        guard let verb = rest.first else { return ParsedArguments(command: .help, host: host, app: app) }
        let tail = Array(rest.dropFirst())
        return ParsedArguments(command: try command(verb, tail), host: host, app: app)
    }

    private static func command(_ verb: String, _ tail: [String]) throws -> Command {
        switch verb {
        case "discover": return try none(verb, tail, .discover)
        case "status": return try none(verb, tail, .status)
        case "pjl-status": return try none(verb, tail, .pjlStatus)
        case "settings": return try none(verb, tail, .settings)
        case "queues": return try none(verb, tail, .queues)
        case "set":
            guard tail.count == 2 else { throw UsageError.message("usage: set <eco|psave|sleep> <value>") }
            return .set(id: tail[0], value: tail[1])
        case "jobs":
            guard tail.count <= 1 else { throw UsageError.message("usage: jobs [active|completed|all]") }
            let filter = tail.first ?? "active"
            guard ["active", "completed", "all"].contains(filter) else {
                throw UsageError.message("usage: jobs [active|completed|all]")
            }
            return .jobs(filter: filter)
        case "cancel":
            guard tail.count == 1, let id = Int(tail[0]), id > 0 else { throw UsageError.message("usage: cancel <job-id>") }
            return .cancel(id: id)
        case "print":
            let hold = tail.contains("--hold")
            let files = tail.filter { $0 != "--hold" }
            guard files.count == 1, !files[0].hasPrefix("-") else { throw UsageError.message("usage: print [--hold] <file>") }
            return .print(file: files[0], hold: hold)
        case "setup":
            guard tail == ["--dry-run"] else {
                throw UsageError.message("setup runs only with --dry-run; run the printed sudo line yourself")
            }
            return .setupDryRun
        default:
            throw UsageError.message("unknown command: \(verb)")
        }
    }

    private static func none(_ verb: String, _ tail: [String], _ command: Command) throws -> Command {
        guard tail.isEmpty else { throw UsageError.message("\(verb) takes no arguments") }
        return command
    }
}
