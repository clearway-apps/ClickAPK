import SwiftUI
import AppKit
import ClickAPKCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var mainWindow: NSWindow? {
        didSet { acknowledgeUpdate() }
    }
    private static var launchToken = ProcessInfo.processInfo.environment["CLICKAPK_UPDATE_TOKEN"]

    private static func acknowledgeUpdate() {
        guard let token = launchToken, UUID(uuidString: token) != nil,
              let window = mainWindow, window.isVisible else { return }
        launchToken = nil
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.clickapk.installer.updateLaunched"), object: token,
            userInfo: nil, deliverImmediately: true)
    }

    @objc private func windowBecameVisible(_ notification: Notification) {
        Self.acknowledgeUpdate()
    }

    private var pendingURLs: [URL] = []
    private var isFinishedLaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        isFinishedLaunching = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let cliArgs = CommandLine.arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .map { URL(fileURLWithPath: $0) }
            .filter { APKParser.isSupportedFile($0) }
        pendingURLs.append(contentsOf: cliArgs)

        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs.removeAll()
            Task { @MainActor in
                InstallerViewModel.shared.openPackages(urls: urls)
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(windowBecameVisible),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        Self.acknowledgeUpdate()
        // Once per process. Don't offer a failed update again on the recovery launch.
        if AppUpdateController.version != nil, ProcessInfo.processInfo.environment["CLICKAPK_UPDATE_ROLLBACK"] != "1" {
            AppUpdateController.shared.check()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let supported = urls.filter { APKParser.isSupportedFile($0) }
        guard !supported.isEmpty else { return }

        if isFinishedLaunching {
            bringMainWindowToFront()
            Task { @MainActor in
                InstallerViewModel.shared.openPackages(urls: supported)
            }
        } else {
            pendingURLs.append(contentsOf: supported)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            bringMainWindowToFront()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppUpdateController.shared.shutdown()
        ADBService.cancelAllInstalls()
    }

    private func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = Self.mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }
}

private struct MainWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.isReleasedWhenClosed = false
                AppDelegate.mainWindow = window
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                window.isReleasedWhenClosed = false
                AppDelegate.mainWindow = window
            }
        }
    }
}

@main
struct ClickAPKApp: App {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        ?? ProcessInfo.processInfo.processName

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var viewModel = InstallerViewModel.shared

    var body: some Scene {
        Window(Self.displayName, id: "main") {
            ContentView(viewModel: viewModel)
                .environment(\.locale, AppLanguage.locale)
                .background(MainWindowAccessor())
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L("设置…", "Settings…")) {
                    viewModel.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(viewModel.showSettings || viewModel.showHistory ||
                          viewModel.showWirelessSheet || viewModel.activeConflict != nil)
            }
            CommandGroup(replacing: .newItem) {
                Button(L("打开安装包…", "Open Packages…")) {
                    viewModel.pickAPKFromDialog()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
