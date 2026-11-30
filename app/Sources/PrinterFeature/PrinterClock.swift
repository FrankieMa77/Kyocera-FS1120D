import Foundation

public protocol PrinterClock: Sendable {
    func now() -> Date
    func sleep(seconds: Double) async throws
}

public struct SystemPrinterClock: PrinterClock {
    public init() {}

    public func now() -> Date { Date() }

    public func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

struct JobWatch: Equatable {
    var deadline: Date?

    mutating func shouldContinue(hasActiveJob: Bool, now: Date, grace: TimeInterval) -> Bool {
        if hasActiveJob {
            deadline = now.addingTimeInterval(grace)
            return true
        }
        guard let deadline else { return false }
        return now < deadline
    }
}
