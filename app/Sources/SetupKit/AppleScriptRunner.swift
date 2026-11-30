import Foundation

public struct AppleScriptRunner: PrivilegedRunner {
    public init() {}

    public func run(source: String) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let script = NSAppleScript(source: source) else {
                throw PrivilegedFailure(number: -1, message: "script")
            }
            var info: NSDictionary?
            let result = script.executeAndReturnError(&info)
            if let info {
                let number = (info[NSAppleScript.errorNumber] as? Int) ?? -1
                let message = (info[NSAppleScript.errorMessage] as? String) ?? ""
                throw PrivilegedFailure(number: number, message: message)
            }
            return result.stringValue ?? ""
        }.value
    }
}
