import AppKit
import os

@main
struct Updater {
    private static func executable(_ pid: pid_t) throws -> URL {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { throw UpdateError.changed }
        return URL(fileURLWithPath: String(cString: buffer))
    }

    // No installation path is accepted on the command line. Only update the app
    // that contains this helper, and only as a child of its actual executable.
    static func targetApplication(parent: pid_t) throws -> URL {
        let helper = try executable(getpid())
        let app = helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard parent > 1, app.pathExtension == "app",
              helper.path == app.appendingPathComponent("Contents/Helpers/ClickAPKUpdater").path,
              try executable(parent).path == app.appendingPathComponent("Contents/MacOS/ClickAPK").path else {
            throw UpdateError.changed
        }
        return app
    }

    @MainActor
    private static func launch(_ app: URL) async throws {
        let token = UUID().uuidString
        let center = DistributedNotificationCenter.default()
        let name = Notification.Name("com.clickapk.installer.updateLaunched")
        let ready = OSAllocatedUnfairLock(initialState: false)
        let observer = center.addObserver(forName: name, object: token, queue: .main) { _ in
            ready.withLock { $0 = true }
        }
        defer { center.removeObserver(observer) }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.environment = ["CLICKAPK_UPDATE_TOKEN": token]
        configuration.allowsRunningApplicationSubstitution = false
        let instance: NSRunningApplication
        do {
            instance = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        } catch {
            if running(at: app) { throw UpdateTransaction.UnconfirmedLaunch() }
            throw error
        }
        // A crash immediately after the first window appeared must still roll back.
        let pid = instance.processIdentifier
        let expected = app.appendingPathComponent("Contents/MacOS/ClickAPK").path
        func alive() -> Bool {
            // Signal zero only tests for existence, without interrupting the process.
            pid > 0 && !instance.isTerminated && (kill(pid, 0) == 0 || errno != ESRCH)
        }
        for _ in 0..<450 {
            if !alive() { break }
            if ready.withLock({ $0 }) {
                try await Task.sleep(for: .seconds(1))
                if alive(), (try? executable(pid).path) == expected { return }
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        if alive() || running(at: app) { throw UpdateTransaction.UnconfirmedLaunch() }
        throw UpdateError("新版未能正常启动。", "The updated application did not finish launching.")
    }

    static func running(at app: URL) -> Bool {
        let path = app.appendingPathComponent("Contents/MacOS/ClickAPK").path
        return NSRunningApplication.runningApplications(withBundleIdentifier: "com.clickapk.installer")
            .contains { (try? executable($0.processIdentifier).path) == path }
    }

    static func refreshRegistration(_ app: URL) {
        // Respect disabled extensions. Never kill Finder or other Quick Look processes.
        let register = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        try? runTool(register, ["-f", app.path])
        for name in ["APKPreviewExtension", "APKThumbnailExtension"] {
            try? runTool("/usr/bin/pluginkit", ["-a", app.appendingPathComponent("Contents/PlugIns/\(name).appex").path])
        }
    }

    @MainActor
    static func main() async {
        let args = CommandLine.arguments
        let parent = getppid()
        var confirmed = false
        // If the app quits during staging its pipes close. Clean up normally.
        signal(SIGPIPE, SIG_IGN)
        do {
            guard args.count == 5, args[1].hasPrefix("/") else { throw UpdateError.invalid }
            let app = try targetApplication(parent: parent)
            let transaction = try UpdateTransaction(target: app, image: URL(fileURLWithPath: args[1]),
                                                    digest: args[2], version: args[3])
            try FileHandle.standardOutput.write(contentsOf: Data("READY\n".utf8))
            guard readLine() == "RUN" else { return }
            confirmed = true
            for _ in 0..<200 {
                if getppid() != parent { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard getppid() != parent, !running(at: app) else {
                throw UpdateError("ClickAPK 尚未退出，已取消更新。", "ClickAPK is still running. Update cancelled.")
            }
            do {
                try await transaction.install(launch: launch)
            } catch {
                if transaction.restored, !running(at: app) {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.environment = ["CLICKAPK_UPDATE_ROLLBACK": "1"]
                    configuration.allowsRunningApplicationSubstitution = false
                    _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                    refreshRegistration(app)
                }
                throw error
            }
            refreshRegistration(app)
        } catch {
            if confirmed {
                _ = NSApplication.shared
                NSApp.setActivationPolicy(.accessory)
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = args.last == "zh-Hans" ? "ClickAPK 更新失败" : "ClickAPK update failed"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            } else {
                let message = error.localizedDescription.components(separatedBy: .newlines).joined(separator: " ")
                try? FileHandle.standardOutput.write(contentsOf: Data("ERROR \(message)\n".utf8))
            }
            exit(1)
        }
    }
}
