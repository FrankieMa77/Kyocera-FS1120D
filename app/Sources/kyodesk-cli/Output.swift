import Foundation

protocol Output: Sendable {
    func out(_ line: String)
    func err(_ line: String)
}

struct StandardStreams: Output {
    func out(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    func err(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
}

final class CapturedOutput: Output, @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []

    func out(_ line: String) { lock.withLock { outLines.append(line) } }
    func err(_ line: String) { lock.withLock { errLines.append(line) } }

    var stdout: [String] { lock.withLock { outLines } }
    var stderr: [String] { lock.withLock { errLines } }
}
