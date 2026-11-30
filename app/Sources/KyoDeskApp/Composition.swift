import DiscoveryKit
import Foundation
import IPPKit
import KyoCore
import KyoPJLKit
import PrintPrepKit
import SetupFeature
import SetupKit
import SNMPKit

enum Composition {
    static func makeDependencies(userName: String = NSUserName()) -> PrinterDependencies {
        let queueClient = LocalQueueClient(userName: userName)
        return PrinterDependencies(
            status: FallbackStatusSource(primary: SNMPStatusSource(), fallback: PJLStatusSource()),
            settings: PJLSettingsService(),
            discovery: BonjourPrinterDiscovery(),
            queue: queueClient,
            queues: queueClient,
            preparer: DocumentPreparer(),
            userName: userName)
    }

    static func makeSetupDependencies(
        printer: PrinterDependencies, bundleURL: URL = Bundle.main.bundleURL,
        runner: any PrivilegedRunner = AppleScriptRunner(), receipts: any ReceiptStore = FileReceiptStore(),
        prompt: String = CommonText.string("setup.prompt")
    ) -> SetupDependencies {
        let inspector = SetupInspector(source: printer.queues, receipts: receipts,
                                       bundledVersion: SetupLocation.bundledVersion(bundleURL: bundleURL))
        let executor = SetupExecutor(runner: runner, scriptPath: SetupLocation.scriptPath(bundleURL: bundleURL), prompt: prompt)
        return SetupDependencies(
            inspector: SetupInspectorAdapter(inspector: inspector, discovery: printer.discovery, timeout: .seconds(2)),
            runner: SetupRunnerAdapter(executor: executor, bundleURL: bundleURL, userDefault: LiveUserDefaultPrinter()),
            discovery: printer.discovery)
    }
}

enum CommonText {
    static let table = "Common"

    static func string(_ key: String, in bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: key, value: key, table: table)
    }
}
