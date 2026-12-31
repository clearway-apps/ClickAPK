import AppKit
import ClickAPKCore

/// One operation per process. A verified image stays available after “Later” until quit.
@MainActor
final class AppUpdateController: ObservableObject {
    static let shared = AppUpdateController()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    enum Phase {
        case idle, checking, current, downloading(Int), ready, preparing, failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var release: AppUpdate?
    @Published private(set) var deferred = false
    private var image: VerifiedImage?
    private var checkTask: Task<Void, Never>?
    private var prompt: NSAlert?
    private var updaterInput: FileHandle?

    var needsPrompt: Bool {
        if case .ready = phase { return !deferred }
        return false
    }

    var status: String {
        let tag = release?.tag ?? ""
        switch phase {
        case .idle: return ""
        case .checking: return L("正在检查更新…", "Checking for updates…")
        case .current: return L("已是最新版本", "Up to date")
        case .downloading(let percent): return L("正在下载 \(tag) · \(percent)%", "Downloading \(tag) · \(percent)%")
        case .ready: return L("\(tag) 已下载并通过校验", "\(tag) downloaded and verified")
        case .preparing: return L("正在准备更新…", "Preparing the update…")
        case .failed(let reason): return reason
        }
    }

    func check() {
        guard checkTask == nil, image == nil else { return }
        guard let version = Self.version else {
            phase = .failed(L("请从安装好的 ClickAPK.app 检查更新。", "Check for updates from an installed ClickAPK.app."))
            return
        }
        deferred = false
        release = nil
        phase = .checking
        checkTask = Task {
            defer { checkTask = nil }
            do {
                guard let update = try await AppUpdate.check(currentVersion: version) else {
                    phase = .current
                    return
                }
                release = update
                phase = .downloading(0)
                let verified = try await update.download { percent in
                    Task { @MainActor in
                        if case .downloading = self.phase { self.phase = .downloading(percent) }
                    }
                }
                guard !Task.isCancelled else { verified.remove(); throw CancellationError() }
                image = verified
                phase = .ready
            } catch {
                if Task.isCancelled {
                    release = nil
                    phase = .idle
                } else {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    func cancel() { checkTask?.cancel() }

    func shutdown() {
        cancel()
        try? updaterInput?.close()
        image?.remove()
    }

    func showWhenActive() { deferred = false }

    func hidePrompt() {
        if let prompt, let parent = prompt.window.sheetParent {
            parent.endSheet(prompt.window, returnCode: .abort)
        }
    }

    func promptIfReady() {
        guard needsPrompt, let release, let image, prompt == nil,
              let window = AppDelegate.mainWindow, NSApp.isActive, window.isKeyWindow,
              window.isVisible, !window.isMiniaturized, window.attachedSheet == nil,
              NSApp.modalWindow == nil, InstallerViewModel.shared.canRunUpdate else { return }

        let alert = NSAlert()
        alert.messageText = L("ClickAPK \(release.tag) 已准备好更新", "ClickAPK \(release.tag) is ready")
        var details = ["v\(Self.version ?? "") → \(release.tag)"]
        if let size = release.imageSize {
            details.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if let date = release.publishedAt {
            details.append(date.formatted(.dateTime.year().month().day().locale(AppLanguage.locale)))
        }
        let message = L("下载和校验已完成。更新后 ClickAPK 将重新启动。",
                        "Download verified. ClickAPK will restart after the update.")
        alert.informativeText = details.joined(separator: "  ·  ") + "\n\n" + message
        alert.addButton(withTitle: L("运行更新", "Run Update")).keyEquivalent = ""
        alert.addButton(withTitle: L("稍后", "Later")).keyEquivalent = "\u{1b}"
        prompt = alert
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self else { return }
            self.prompt = nil
            if answer == .abort { return } // New package or device work. Ask again when clear.
            self.deferred = true
            guard answer == .alertFirstButtonReturn, InstallerViewModel.shared.canRunUpdate else { return }
            self.phase = .preparing
            Task { await self.install(release, image: image) }
        }
    }

    /// Closing stdin without RUN cancels staging. Keep serving Finder events while the DMG is prepared.
    private func install(_ release: AppUpdate, image: VerifiedImage) async {
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ClickAPKUpdater")
        process.arguments = [image.file.path, image.sha256, release.version, AppLanguage.isChinese ? "zh-Hans" : "en"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let control = input.fileHandleForWriting
        _ = fcntl(control.fileDescriptor, F_SETNOSIGPIPE, 1)
        updaterInput = control
        defer {
            try? control.close()
            updaterInput = nil
        }
        do {
            try process.run()
            // If a disk utility stalls, close the handoff. A late READY cannot
            // authorize an exchange after the user has been shown a failure.
            let deadline = Task {
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                try? control.close()
                try? output.fileHandleForReading.close()
            }
            defer { deadline.cancel() }
            var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
            let reply = try await lines.next() ?? ""
            guard reply == "READY", process.isRunning else {
                let reason = reply.hasPrefix("ERROR ") ? String(reply.dropFirst(6))
                    : L("更新器无法准备新版本。", "The updater could not prepare the new version.")
                throw NSError(domain: "ClickAPK.Update", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            guard InstallerViewModel.shared.canRunUpdate, NSApp.modalWindow == nil,
                  AppDelegate.mainWindow?.attachedSheet == nil else {
                phase = .ready
                deferred = false
                return
            }
            try control.write(contentsOf: Data("RUN\n".utf8))
            NSApp.terminate(nil)
        } catch {
            image.remove()
            self.image = nil
            phase = .failed(error.localizedDescription)
        }
    }
}
