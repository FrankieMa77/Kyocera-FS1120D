import Foundation
import KyoCore

public protocol ReceiptStore: Sendable {
    func load() async -> SetupReceipt?
}

public struct FileReceiptStore: ReceiptStore {
    public static let defaultPath = "/Library/Application Support/KyoDesk/receipt.plist"

    public var path: String

    public init(path: String = FileReceiptStore.defaultPath) {
        self.path = path
    }

    public func load() async -> SetupReceipt? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? PropertyListDecoder().decode(SetupReceipt.self, from: data)
    }
}
