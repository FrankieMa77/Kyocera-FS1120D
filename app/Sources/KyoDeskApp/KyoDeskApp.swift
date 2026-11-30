import AppKit
import KyoCore
import PrinterFeature
import SetupFeature
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let router = DropRouter()

    func application(_ application: NSApplication, open urls: [URL]) {
        router.route(urls.filter(\.isFileURL))
    }
}

@main
struct KyoDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: PrinterModel
    private let setupDependencies: SetupDependencies

    init() {
        PrinterText.bundle = .main
        SetupText.bundle = .main
        let printer = Composition.makeDependencies()
        _model = State(initialValue: PrinterModel(dependencies: printer))
        setupDependencies = Composition.makeSetupDependencies(printer: printer)
    }

    var body: some Scene {
        Window("Kyo Desk", id: "main") {
            PrinterRootView(model: model, setupSheet: setupSheet)
                .frame(minWidth: 520, minHeight: 480)
                .dropDestination(for: URL.self) { urls, _ in
                    let files = urls.filter(\.isFileURL)
                    guard !files.isEmpty else { return false }
                    delegate.router.route(files)
                    return true
                }
                .onAppear { delegate.router.attach { model.handleDrop($0) } }
        }
        .defaultSize(width: 620, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button {
                    chooseFiles()
                } label: {
                    Text("command.printFiles", tableName: "Common")
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }

    private var setupSheet: SetupSheetBuilder {
        let dependencies = setupDependencies
        return { finish in
            AnyView(SetupSheetView(model: SetupModel(dependencies: dependencies) { _ in finish() }))
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .image, .plainText]
        guard panel.runModal() == .OK else { return }
        delegate.router.route(panel.urls)
    }
}
