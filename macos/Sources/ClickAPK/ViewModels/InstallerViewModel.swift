import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ClickAPKCore

struct UninstallConflictPrompt: Identifiable, Equatable {
    let id = UUID()
    let device: AndroidDevice
    let packageName: String
    let androidUser: String
    let code: RecoverableConflictCode
    let rawError: String
}

enum AppStage: Equatable {
    case idle
    case loadingDevices
    case adbMissing
    case noDevices
    case selectingDevices
    case installing
}

@MainActor
final class InstallerViewModel: ObservableObject {
    static let shared = InstallerViewModel()

    @Published var currentAPK: APKInfo?
    @Published var queuedAPKs: [APKInfo] = []
    @Published var pendingIncomingURLs: [URL] = []

    @Published var stage: AppStage = .idle
    @Published var devices: [AndroidDevice] = []
    @Published private var selection = DeviceSelection()
    var selectedSerials: Set<String> { selection.selected }
    @Published var deviceVersionBadges: [String: VersionComparisonBadge] = [:]
    @Published var tasks: [DeviceInstallTask] = []

    @Published var conflictQueue: [UninstallConflictPrompt] = []
    @Published var history: [InstallHistoryEntry] = []

    // Sheets / Popovers
    @Published var showSettings: Bool = false
    @Published var showHistory: Bool = false
    @Published var showWirelessSheet: Bool = false
    @Published var defaultHandlerStatusMessage: String?
    @Published var toastMessage: String?
    @Published var isDropTargeted = false
    @Published var pendingDrops = 0
    @Published private var deviceActions = 0

    var canRunUpdate: Bool {
        guard !showSettings, !showHistory, !showWirelessSheet, !isWirelessBusy,
              !isDropTargeted, pendingDrops == 0, deviceActions == 0,
              activeConflict == nil, pendingIncomingURLs.isEmpty, queuedAPKs.isEmpty else { return false }
        return stage == .idle || (stage == .installing && allTasksFinished)
    }

    // Wireless ADB state
    @Published var recentWirelessEndpoints: [String] = []
    @Published var wirelessStatusMessage: String?
    @Published var isWirelessBusy: Bool = false

    // Persisted settings
    @Published var language: AppLanguage = AppLanguage.preference {
        didSet {
            guard oldValue != language else { return }
            AppLanguage.preference = language
            // Discard only short-lived feedback generated in the previous language.
            defaultHandlerStatusMessage = nil
            if !isWirelessBusy { wirelessStatusMessage = nil }
            toastMessage = nil
        }
    }
    @Published var customADBPath: String {
        didSet {
            UserDefaults.standard.set(customADBPath, forKey: Keys.customADBPath)
            refreshADBSource()
        }
    }
    @Published var preferBundledADB: Bool {
        didSet {
            UserDefaults.standard.set(preferBundledADB, forKey: Keys.preferBundledADB)
            refreshADBSource()
        }
    }
    @Published var replaceExisting: Bool {
        didSet { UserDefaults.standard.set(replaceExisting, forKey: Keys.replaceExisting) }
    }
    @Published var allowDowngrade: Bool {
        didSet { UserDefaults.standard.set(allowDowngrade, forKey: Keys.allowDowngrade) }
    }
    @Published var allowTestPackages: Bool {
        didSet { UserDefaults.standard.set(allowTestPackages, forKey: Keys.allowTestPackages) }
    }
    @Published var grantRuntimePermissions: Bool {
        didSet { UserDefaults.standard.set(grantRuntimePermissions, forKey: Keys.grantRuntimePermissions) }
    }
    @Published var autoLaunchAfterInstall: Bool {
        didSet { UserDefaults.standard.set(autoLaunchAfterInstall, forKey: Keys.autoLaunchAfterInstall) }
    }
    @Published var enableNotifications: Bool {
        didSet {
            UserDefaults.standard.set(enableNotifications, forKey: Keys.enableNotifications)
            if enableNotifications {
                NotificationService.requestPermissionIfNeeded()
            }
        }
    }

    @Published private(set) var resolvedADBSource: ADBSourceKind?
    var resolvedADBPath: String? { resolvedADBSource?.path }
    var hasBundledADB: Bool { ADBService.bundledADBPath() != nil }

    private var devicePollingTask: Task<Void, Never>?
    private var activeInstallGeneration: Int = 0
    private var toastDismissTask: Task<Void, Never>?

    private typealias Keys = InstallerPreferences

    var installOptions: InstallOptions {
        InstallOptions(
            replaceExisting: replaceExisting,
            allowDowngrade: allowDowngrade,
            allowTestPackages: allowTestPackages,
            grantRuntimePermissions: grantRuntimePermissions
        )
    }

    var readyDevices: [AndroidDevice] {
        devices.filter { $0.state.isReady }
    }

    var unavailableDevices: [AndroidDevice] {
        devices.filter { !$0.state.isReady }
    }

    var activeConflict: UninstallConflictPrompt? {
        conflictQueue.first
    }

    var hasActiveRunningTasks: Bool {
        stage == .installing && tasks.contains { !$0.status.isFinished }
    }

    var allTasksFinished: Bool {
        !tasks.isEmpty && tasks.allSatisfy { $0.status.isFinished }
    }

    var successCount: Int {
        tasks.filter {
            if case .succeeded = $0.status { return true }
            return false
        }.count
    }

    var failureCount: Int {
        tasks.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    private init() {
        let defaults = UserDefaults.standard
        Keys.migrateLegacySettings(in: defaults)
        self.customADBPath = defaults.string(forKey: Keys.customADBPath) ?? ""
        self.preferBundledADB = defaults.bool(forKey: Keys.preferBundledADB)
        self.replaceExisting = defaults.object(forKey: Keys.replaceExisting) as? Bool ?? true
        self.allowDowngrade = defaults.object(forKey: Keys.allowDowngrade) as? Bool ?? true
        self.allowTestPackages = defaults.object(forKey: Keys.allowTestPackages) as? Bool ?? true
        self.grantRuntimePermissions = defaults.object(forKey: Keys.grantRuntimePermissions) as? Bool ?? false
        self.autoLaunchAfterInstall = defaults.object(forKey: Keys.autoLaunchAfterInstall) as? Bool ?? false
        self.enableNotifications = defaults.object(forKey: Keys.enableNotifications) as? Bool ?? true
        self.recentWirelessEndpoints = defaults.stringArray(forKey: Keys.recentWireless) ?? []
        self.history = HistoryStore.load()
        refreshADBSource()
        if enableNotifications {
            NotificationService.requestPermissionIfNeeded()
        }
    }

    func refreshADBSource() {
        resolvedADBSource = ADBService.resolveADBSource(
            customPath: customADBPath,
            preferBundled: preferBundledADB
        )
    }

    // MARK: - Open APK / APKS / XAPK / Multiple Files

    func openAPK(url: URL) {
        openPackages(urls: [url])
    }

    func openPackages(urls: [URL]) {
        let valid = urls
            .map(\.standardizedFileURL)
            .filter { APKParser.isSupportedFile($0) && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }

        // If an installation is actively running, defer cleanly instead of interrupting it
        if hasActiveRunningTasks {
            pendingIncomingURLs = valid
            let names = valid.map(\.lastPathComponent).joined(separator: ", ")
            showToast(L("当前安装完成后将自动打开：\(names)", "Will open after installation: \(names)"))
            return
        }

        loadPackagesImmediately(urls: valid)
    }

    func switchToPendingIncomingNow() {
        guard !pendingIncomingURLs.isEmpty else { return }
        let urls = pendingIncomingURLs
        pendingIncomingURLs = []
        ADBService.cancelAllInstalls()
        loadPackagesImmediately(urls: urls)
    }

    private func loadPackagesImmediately(urls: [URL]) {
        stopPolling()
        activeInstallGeneration += 1
        let generation = activeInstallGeneration

        pendingIncomingURLs = []
        queuedAPKs = []
        selection = DeviceSelection()
        tasks = []
        conflictQueue = []
        deviceVersionBadges = [:]
        stage = .loadingDevices

        let firstURL = urls[0]
        let size = FileStamp.capture(for: firstURL)?.size ?? 0
        currentAPK = APKInfo(
            fileURL: firstURL,
            kind: PackageKind(rawValue: firstURL.pathExtension.lowercased()) ?? .apk,
            fileName: firstURL.lastPathComponent,
            fileSizeBytes: size
        )

        Task {
            let parsedList = await Task.detached(priority: .userInitiated) {
                APKParser.parseInputURLs(urls)
            }.value

            guard generation == self.activeInstallGeneration else { return }
            guard let primary = parsedList.first else {
                self.stage = .idle
                self.currentAPK = nil
                return
            }

            self.currentAPK = primary
            self.queuedAPKs = Array(parsedList.dropFirst())

            await self.refreshDevicesAndProceed(autoInstallIfSingle: true, generation: generation)
        }
    }

    private func loadQueuedAPK(_ apk: APKInfo) {
        stopPolling()
        activeInstallGeneration += 1
        let generation = activeInstallGeneration

        currentAPK = apk
        tasks = []
        conflictQueue = []
        deviceVersionBadges = [:]
        stage = .loadingDevices

        Task {
            await self.refreshDevicesAndProceed(autoInstallIfSingle: true, generation: generation)
        }
    }

    func pickAPKFromDialog() {
        let panel = NSOpenPanel()
        panel.title = L("选择要安装的 APK / APKS / XAPK 文件（可多选分包或批量安装）", "Choose APK, APKS or XAPK files, including any matching splits")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        var types: [UTType] = []
        for ext in ["apk", "apks", "xapk"] {
            if let t = UTType(filenameExtension: ext) {
                types.append(t)
            }
        }
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            openPackages(urls: panel.urls)
        }
    }

    func pickCustomADBFromDialog() {
        let panel = NSOpenPanel()
        panel.title = L("选择 adb 可执行文件", "Choose the adb executable")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Android/sdk/platform-tools")

        if panel.runModal() == .OK, let url = panel.url {
            customADBPath = url.path
            if currentAPK != nil && stage == .adbMissing {
                Task { await refreshDevices(autoInstallIfSingle: true) }
            }
        }
    }

    // MARK: - Device Discovery & Version Comparison

    func refreshDevices(autoInstallIfSingle: Bool = false) async {
        guard stage != .installing, stage != .loadingDevices else { return }
        await refreshDevicesAndProceed(autoInstallIfSingle: autoInstallIfSingle, generation: activeInstallGeneration)
    }

    private func refreshDevicesAndProceed(
        autoInstallIfSingle: Bool,
        generation: Int
    ) async {
        guard generation == activeInstallGeneration, stage != .installing, !Task.isCancelled else { return }
        let scan = selection.invalidatePendingWork()
        refreshADBSource()
        guard let adbPath = resolvedADBPath else {
            stopPolling()
            stage = .adbMissing
            return
        }

        // A failed scan behaves like an empty one. Neither may discard a batch binding.
        let discovered = (try? await ADBService.listDevices(adbPath: adbPath)) ?? []
        guard !Task.isCancelled, generation == activeInstallGeneration,
              scan == selection.revision, stage != .installing else { return }
        devices = discovered
        guard let apk = currentAPK else {
            stage = .idle
            return
        }

        let ready = readyDevices
        switch selection.decide(ready: Set(ready.map(\.serial)), autoInstall: autoInstallIfSingle) {
        case .wait:
            stage = .noDevices
            startPollingForDevices(generation: generation, autoInstallOnSingle: true)
        case .choose:
            stage = .selectingDevices
            startPollingForDevices(generation: generation, autoInstallOnSingle: false)
        case .install:
            startInstallation(for: ready.filter { selectedSerials.contains($0.serial) })
        }

        let revision = selection.revision
        Task {
            await self.refreshVersionBadges(for: ready, apk: apk, adbPath: adbPath,
                                            generation: generation, revision: revision)
        }
    }

    private func refreshVersionBadges(
        for readyDevices: [AndroidDevice],
        apk: APKInfo,
        adbPath: String,
        generation: Int,
        revision: Int
    ) async {
        guard let packageName = apk.packageName, !packageName.isEmpty, !readyDevices.isEmpty else {
            return
        }

        var badges: [String: VersionComparisonBadge] = [:]
        await withTaskGroup(of: (String, VersionComparisonBadge).self) { group in
            for device in readyDevices {
                group.addTask {
                    let installed = await ADBService.fetchInstalledVersion(
                        adbPath: adbPath,
                        serial: device.serial,
                        packageName: packageName
                    )
                    return (device.serial, apk.compare(with: installed))
                }
            }
            for await (serial, badge) in group {
                badges[serial] = badge
            }
        }

        guard generation == activeInstallGeneration, revision == selection.revision else { return }
        deviceVersionBadges = badges
    }

    private func startPollingForDevices(generation: Int, autoInstallOnSingle: Bool) {
        stopPolling()
        devicePollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self = self else { return }
                guard self.activeInstallGeneration == generation,
                      self.stage == .noDevices || self.stage == .selectingDevices else {
                    return
                }
                await self.refreshDevicesAndProceed(
                    autoInstallIfSingle: autoInstallOnSingle && self.stage == .noDevices,
                    generation: generation
                )
            }
        }
    }

    private func stopPolling() {
        devicePollingTask?.cancel()
        devicePollingTask = nil
    }

    // MARK: - Selection Helpers

    func toggleDeviceSelection(_ serial: String) {
        guard stage == .selectingDevices else { return }
        if selectedSerials.contains(serial) {
            selection.selected.remove(serial)
        } else {
            selection.selected.insert(serial)
        }
    }

    func toggleSelectAllReady() {
        guard stage == .selectingDevices else { return }
        let readyIds = Set(readyDevices.map(\.serial))
        if selectedSerials == readyIds {
            selection.selected.removeAll()
        } else {
            selection.selected = readyIds
        }
    }

    func installToSelectedDevices() {
        guard stage == .selectingDevices else { return }
        let targets = readyDevices.filter { selectedSerials.contains($0.serial) }
        guard !targets.isEmpty else { return }
        startInstallation(for: targets)
    }

    // MARK: - Installation Execution

    private func startInstallation(for targets: [AndroidDevice]) {
        guard let apk = currentAPK, let adbPath = resolvedADBPath else {
            stage = resolvedADBPath == nil ? .adbMissing : .idle
            return
        }

        stopPolling()
        let generation = activeInstallGeneration
        let options = installOptions
        selection.confirmTargets()

        conflictQueue = []
        tasks = targets.map { DeviceInstallTask(device: $0, status: .queued, rawLog: "") }
        stage = .installing

        for device in targets {
            Task {
                await self.runInstallForDevice(
                    device: device,
                    apk: apk,
                    adbPath: adbPath,
                    options: options,
                    generation: generation,
                    androidUser: nil,
                    isRetryAfterUninstall: false
                )
            }
        }
    }

    func cancelDeviceInstall(_ device: AndroidDevice) {
        ADBService.cancelInstall(forDeviceSerial: device.serial)
    }

    func retryDevice(_ device: AndroidDevice) {
        guard stage == .installing, let apk = currentAPK, let adbPath = resolvedADBPath,
              tasks.contains(where: { $0.device.serial == device.serial && $0.status.isFinished }) else { return }
        selection.invalidatePendingWork()
        let generation = activeInstallGeneration
        let options = installOptions
        updateTask(for: device.serial) { task in
            task.status = .queued
            task.androidUser = nil
            task.rawLog = ""
            task.startedAt = Date()
            task.finishedAt = nil
        }

        Task {
            await self.runInstallForDevice(
                device: device,
                apk: apk,
                adbPath: adbPath,
                options: options,
                generation: generation,
                androidUser: nil,
                isRetryAfterUninstall: false
            )
        }
    }

    private func runInstallForDevice(
        device: AndroidDevice,
        apk: APKInfo,
        adbPath: String,
        options: InstallOptions,
        generation: Int,
        androidUser: String?,
        isRetryAfterUninstall: Bool
    ) async {
        guard generation == activeInstallGeneration else { return }

        updateTask(for: device.serial) { task in
            task.status = .installing(detail: isRetryAfterUninstall ? L("正在重新安装...", "Reinstalling…") : L("正在推送并安装...", "Transferring and installing…"))
        }

        // Match installPackage's -s selector, including retries after a reconnect.
        // Keep the original transport on the task for the separate launch checks.
        let installTarget = AndroidDevice(serial: device.serial, state: device.state)
        async let installationUser = androidUser == nil
            ? ADBService.currentAndroidUser(adbPath: adbPath, device: installTarget)
            : androidUser
        let outcome = await ADBService.installPackage(
            adbPath: adbPath,
            deviceSerial: device.serial,
            apk: apk,
            options: options,
            androidUser: androidUser,
            onOutput: { [weak self] chunk in
                Task { @MainActor [weak self] in
                    guard let self = self, self.activeInstallGeneration == generation else { return }
                    self.updateTask(for: device.serial) { task in
                        task.rawLog += chunk
                        let latestLine = chunk
                            .split(whereSeparator: \.isNewline)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .last(where: { !$0.isEmpty })
                        if let latestLine = latestLine,
                           case .installing = task.status {
                            task.status = .installing(detail: latestLine)
                        }
                    }
                }
            }
        )

        guard generation == activeInstallGeneration else { return }

        switch outcome {
        case .success(let output):
            let user = await installationUser
            guard generation == activeInstallGeneration else { return }
            let detail = isRetryAfterUninstall ? L("已卸载旧版并安装成功", "Reinstalled successfully") : L("安装成功", "Installed successfully")
            updateTask(for: device.serial) { task in
                if task.rawLog.isEmpty { task.rawLog = output }
                task.androidUser = user
                task.status = .succeeded(detail: detail, wasReinstall: isRetryAfterUninstall)
                task.finishedAt = Date()
            }
            recordHistory(
                apk: apk,
                device: device,
                outcome: isRetryAfterUninstall ? .reinstalled : .installed,
                detail: detail
            )

            if autoLaunchAfterInstall, apk.packageName?.isEmpty == false,
               let task = tasks.first(where: { $0.device.serial == device.serial }) {
                performPostInstallAction(.autoLaunch, for: task, adbPath: adbPath)
            }

            checkIfBatchCompleted(generation: generation)

        case .failure(let kind, let summary, let rawOutput):
            updateTask(for: device.serial) { task in
                if task.rawLog.isEmpty { task.rawLog = rawOutput }
            }

            if case .recoverableConflict(let code, let errorPkg) = kind, !isRetryAfterUninstall {
                let candidatePkg = errorPkg ?? apk.packageName ?? ""
                updateTask(for: device.serial) { task in
                    task.status = .verifyingUninstall
                }

                // 4-point safety verification before ever asking to uninstall!
                let safety = await ADBService.verifyUninstallSafety(
                    adbPath: adbPath,
                    device: device,
                    packageName: candidatePkg,
                    sourceFileURL: apk.fileURL,
                    expectedStamp: apk.fileStamp
                )

                guard generation == activeInstallGeneration else { return }

                switch safety {
                case .success(let androidUser):
                    updateTask(for: device.serial) { task in
                        task.status = .awaitingConflictConfirmation(
                            code: code,
                            packageName: candidatePkg,
                            androidUser: androidUser
                        )
                    }
                    enqueueConflict(
                        UninstallConflictPrompt(
                            device: device,
                            packageName: candidatePkg,
                            androidUser: androidUser,
                            code: code,
                            rawError: rawOutput
                        )
                    )

                case .failure(let safetyErr):
                    let fullMsg = L("\(summary)（\(safetyErr.message)）", "\(summary) (\(safetyErr.message))")
                    updateTask(for: device.serial) { task in
                        task.status = .failed(kind: kind, message: fullMsg)
                        task.finishedAt = Date()
                    }
                    recordHistory(apk: apk, device: device, outcome: .failed, detail: fullMsg)
                    checkIfBatchCompleted(generation: generation)
                }
            } else {
                let isCancelled = (kind == .cancelledByMac || kind == .userCancelled)
                updateTask(for: device.serial) { task in
                    task.status = .failed(kind: kind, message: summary)
                    task.finishedAt = Date()
                }
                recordHistory(
                    apk: apk,
                    device: device,
                    outcome: isCancelled ? .cancelled : .failed,
                    detail: summary
                )
                checkIfBatchCompleted(generation: generation)
            }
        }
    }

    // MARK: - Safe Conflict Confirmation Handling

    private func enqueueConflict(_ prompt: UninstallConflictPrompt) {
        if !conflictQueue.contains(where: { $0.device.serial == prompt.device.serial }) {
            conflictQueue.append(prompt)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func confirmConflictUninstall(_ prompt: UninstallConflictPrompt) {
        conflictQueue.removeAll { $0.id == prompt.id }
        guard let apk = currentAPK, let adbPath = resolvedADBPath else { return }
        let generation = activeInstallGeneration
        let options = installOptions

        Task {
            await self.uninstallAndReinstall(
                prompt: prompt,
                apk: apk,
                adbPath: adbPath,
                options: options,
                generation: generation
            )
        }
    }

    func cancelConflict(_ prompt: UninstallConflictPrompt) {
        conflictQueue.removeAll { $0.id == prompt.id }
        let msg = L("已取消：保留设备原有应用及本地数据", "Canceled. The existing app and its data were kept.")
        updateTask(for: prompt.device.serial) { task in
            task.status = .failed(
                kind: .recoverableConflict(code: prompt.code, packageName: prompt.packageName),
                message: msg
            )
            task.finishedAt = Date()
        }
        if let apk = currentAPK {
            recordHistory(apk: apk, device: prompt.device, outcome: .cancelled, detail: msg)
        }
        checkIfBatchCompleted(generation: activeInstallGeneration)
    }

    private func uninstallAndReinstall(
        prompt: UninstallConflictPrompt,
        apk: APKInfo,
        adbPath: String,
        options: InstallOptions,
        generation: Int
    ) async {
        guard generation == activeInstallGeneration else { return }

        // Re-verify right before destructive uninstall (protects against device swap or file change during dialog)
        let recheck = await ADBService.verifyUninstallSafety(
            adbPath: adbPath,
            device: prompt.device,
            packageName: prompt.packageName,
            sourceFileURL: apk.fileURL,
            expectedStamp: apk.fileStamp
        )

        guard generation == activeInstallGeneration else { return }

        switch recheck {
        case .failure(let safetyErr):
            updateTask(for: prompt.device.serial) { task in
                task.status = .failed(kind: .generic(safetyErr.message), message: safetyErr.message)
                task.finishedAt = Date()
            }
            recordHistory(apk: apk, device: prompt.device, outcome: .failed, detail: safetyErr.message)
            checkIfBatchCompleted(generation: generation)
            return

        case .success(let liveUser):
            guard liveUser == prompt.androidUser else {
                let msg = L("当前 Android 用户已从 \(prompt.androidUser) 变更为 \(liveUser)，已中止卸载", "Uninstall stopped. The active Android user changed from \(prompt.androidUser) to \(liveUser).")
                updateTask(for: prompt.device.serial) { task in
                    task.status = .failed(kind: .generic(msg), message: msg)
                    task.finishedAt = Date()
                }
                recordHistory(apk: apk, device: prompt.device, outcome: .failed, detail: msg)
                checkIfBatchCompleted(generation: generation)
                return
            }
        }

        updateTask(for: prompt.device.serial) { task in
            task.status = .uninstalling(packageName: prompt.packageName, androidUser: prompt.androidUser)
            task.rawLog += L("\n--- 正在为 User \(prompt.androidUser) 卸载旧版 (\(prompt.packageName)) ---\n", "\n--- Uninstalling \(prompt.packageName) for Android user \(prompt.androidUser) ---\n")
        }

        let uninstallResult = await ADBService.uninstallPackageForUser(
            adbPath: adbPath,
            deviceSerial: prompt.device.serial,
            packageName: prompt.packageName,
            androidUser: prompt.androidUser
        )

        guard generation == activeInstallGeneration else { return }

        updateTask(for: prompt.device.serial) { task in
            task.rawLog += uninstallResult.output + "\n"
        }

        guard uninstallResult.success else {
            let output = uninstallResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = L("卸载旧版本失败，已停止重装：\(output)", "Reinstallation stopped because the old app could not be uninstalled. \(output)")
            updateTask(for: prompt.device.serial) { task in
                task.status = .failed(kind: .generic(uninstallResult.output), message: msg)
                task.finishedAt = Date()
            }
            recordHistory(apk: apk, device: prompt.device, outcome: .failed, detail: msg)
            checkIfBatchCompleted(generation: generation)
            return
        }

        updateTask(for: prompt.device.serial) { task in
            task.rawLog += L("--- 卸载成功，开始重新安装（User \(prompt.androidUser)）---\n", "--- Uninstalled. Reinstalling for Android user \(prompt.androidUser) ---\n")
        }

        // Single retry scoped to the same Android user; never recurses into uninstall again.
        await runInstallForDevice(
            device: prompt.device,
            apk: apk,
            adbPath: adbPath,
            options: options,
            generation: generation,
            androidUser: prompt.androidUser,
            isRetryAfterUninstall: true
        )
    }

    // MARK: - Batch Completion, Notifications & Queued Files

    private func checkIfBatchCompleted(generation: Int) {
        guard generation == activeInstallGeneration, allTasksFinished else { return }

        if enableNotifications, let apk = currentAPK {
            let title: String
            let body: String
            if failureCount == 0 {
                title = L("安装完成 · \(apk.displayTitle)", "Installed · \(apk.displayTitle)")
                if tasks.count == 1 {
                    body = L("已成功安装到 \(tasks[0].device.displayName)", "Installed on \(tasks[0].device.displayName)")
                } else {
                    body = L("已成功安装到 \(successCount) 台设备", "Installed on \(successCount) devices")
                }
            } else {
                title = L("安装结束 · \(apk.displayTitle)", "Installation finished · \(apk.displayTitle)")
                body = L("\(successCount) 台成功，\(failureCount) 台失败", "\(successCount) succeeded, \(failureCount) failed")
            }
            NotificationService.sendInstallSummary(title: title, body: body)
        }

        // Leave work visible and queued during the delay. A retry or an explicit change
        // of device invalidates this transition, even if the retry finishes immediately.
        guard !queuedAPKs.isEmpty || !pendingIncomingURLs.isEmpty else { return }
        let revision = selection.revision
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, activeInstallGeneration == generation,
                  selection.revision == revision, stage == .installing, allTasksFinished else { return }
            if !queuedAPKs.isEmpty {
                let next = queuedAPKs.removeFirst()
                loadQueuedAPK(next)
            } else if !pendingIncomingURLs.isEmpty {
                loadPackagesImmediately(urls: pendingIncomingURLs)
            }
        }
    }

    // MARK: - Post-Install Device Actions

    func performPostInstallAction(_ action: ADBService.PostInstallAction, for task: DeviceInstallTask,
                                  adbPath: String? = nil) {
        guard case .succeeded = task.status, tasks.contains(where: {
            $0.device.serial == task.device.serial && $0.finishedAt == task.finishedAt
        }) else { return }
        guard let adbPath = adbPath ?? resolvedADBPath else {
            showToast(L("未检测到可用 ADB", "No ADB executable found"))
            return
        }
        guard let pkg = currentAPK?.packageName, !pkg.isEmpty else {
            showToast(L("无法核实应用包名。", "Could not verify the app’s package name."))
            return
        }
        let generation = activeInstallGeneration
        deviceActions += 1
        Task {
            defer { self.deviceActions -= 1 }
            let result = await ADBService.performPostInstallAction(
                action, adbPath: adbPath, device: task.device, packageName: pkg, expectedUser: task.androidUser
            )
            guard generation == self.activeInstallGeneration else { return }
            if action == .autoLaunch {
                self.updateTask(for: task.device.serial) { current in
                    guard current.finishedAt == task.finishedAt else { return }
                    current.rawLog += L("\n--- 自动启动应用：\(result.message) ---\n", "\n--- Auto-launch: \(result.message) ---\n")
                }
            } else {
                self.showToast(result.message)
            }
        }
    }

    // MARK: - Wireless ADB Actions

    func connectWireless(address: String) {
        guard let adbPath = resolvedADBPath else {
            wirelessStatusMessage = L("未检测到可用 ADB", "No ADB executable found")
            return
        }
        let normalized = ADBService.normalizeWirelessAddress(address)
        guard !normalized.isEmpty else {
            wirelessStatusMessage = L("请输入 IP 或 IP:端口（例如 192.168.1.25:5555）", "Enter an IP address with an optional port, such as 192.168.1.25:5555.")
            return
        }

        isWirelessBusy = true
        wirelessStatusMessage = L("正在连接 \(normalized)...", "Connecting to \(normalized)…")

        Task {
            let res = await ADBService.connectWireless(adbPath: adbPath, address: normalized)
            self.isWirelessBusy = false
            self.wirelessStatusMessage = res.message
            if res.success {
                self.rememberWirelessEndpoint(normalized)
                await self.refreshDevices(autoInstallIfSingle: false)
            }
        }
    }

    func disconnectWireless(address: String) {
        guard let adbPath = resolvedADBPath else { return }
        isWirelessBusy = true
        Task {
            let res = await ADBService.disconnectWireless(adbPath: adbPath, address: address)
            self.isWirelessBusy = false
            self.wirelessStatusMessage = res.message
            await self.refreshDevices(autoInstallIfSingle: false)
        }
    }

    func pairWireless(address: String, code: String) {
        guard let adbPath = resolvedADBPath else {
            wirelessStatusMessage = L("未检测到可用 ADB", "No ADB executable found")
            return
        }
        isWirelessBusy = true
        wirelessStatusMessage = L("正在配对 \(address)...", "Pairing with \(address)…")
        Task {
            let res = await ADBService.pairWireless(adbPath: adbPath, address: address, pairingCode: code)
            self.isWirelessBusy = false
            self.wirelessStatusMessage = res.message
        }
    }

    private func rememberWirelessEndpoint(_ endpoint: String) {
        var list = recentWirelessEndpoints.filter { $0 != endpoint }
        list.insert(endpoint, at: 0)
        recentWirelessEndpoints = Array(list.prefix(8))
        UserDefaults.standard.set(recentWirelessEndpoints, forKey: Keys.recentWireless)
    }

    func removeRecentWirelessEndpoint(_ endpoint: String) {
        recentWirelessEndpoints.removeAll { $0 == endpoint }
        UserDefaults.standard.set(recentWirelessEndpoints, forKey: Keys.recentWireless)
    }

    // MARK: - History

    private func recordHistory(
        apk: APKInfo,
        device: AndroidDevice,
        outcome: HistoryOutcome,
        detail: String
    ) {
        let entry = InstallHistoryEntry(
            filePath: apk.fileURL.path,
            fileName: apk.fileName,
            appLabel: apk.appLabel,
            packageName: apk.packageName,
            versionName: apk.versionName,
            packageKind: apk.kind,
            deviceName: device.displayName,
            deviceSerial: device.serial,
            outcome: outcome,
            detail: detail
        )
        history.insert(entry, at: 0)
        if history.count > 100 {
            history = Array(history.prefix(100))
        }
        HistoryStore.save(history)
    }

    func reinstallFromHistory(_ entry: InstallHistoryEntry) {
        let url = URL(fileURLWithPath: entry.filePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showToast(L("原文件已不存在：\(entry.fileName)", "Original file missing: \(entry.fileName)"))
            return
        }
        showHistory = false
        openAPK(url: url)
    }

    func clearHistory() {
        history = []
        HistoryStore.save([])
    }

    // MARK: - Default File Handler Registration

    func setAsDefaultAPKHandler() {
        let appName = ClickAPKApp.displayName
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            defaultHandlerStatusMessage = L("请先运行打包后的 \(appName).app 再设置默认打开方式。", "Run the packaged \(appName).app before setting it as the default.")
            return
        }

        let types: [UTType] = [
            UTType("com.android.package-archive"),
            UTType(filenameExtension: "apk"),
            UTType(filenameExtension: "apks"),
            UTType(filenameExtension: "xapk")
        ].compactMap { $0 }

        guard let primaryType = types.first else {
            defaultHandlerStatusMessage = L("无法解析 .apk 文件类型，请在访达中右键 APK → 显示简介 → 打开方式选择 \(appName) 并点击「全部更改」。", "Could not recognize the APK file type. In Finder, select an APK and choose Get Info → Open with → \(appName) → Change All.")
            return
        }

        NSWorkspace.shared.setDefaultApplication(at: bundleURL, toOpen: primaryType) { [weak self] error in
            // Best-effort also associate .apks and .xapk
            for extra in types.dropFirst() where extra != primaryType {
                NSWorkspace.shared.setDefaultApplication(at: bundleURL, toOpen: extra) { _ in }
            }
            Task { @MainActor [weak self] in
                if let error = error {
                    self?.defaultHandlerStatusMessage = L("自动设置失败（\(error.localizedDescription)）。可在访达中右键任意 .apk → 显示简介 → 打开方式选择 \(appName) → 全部更改。", "Could not set the default app (\(error.localizedDescription)). In Finder, select an APK and choose Get Info → Open with → \(appName) → Change All.")
                } else {
                    self?.defaultHandlerStatusMessage = L("已成功将 \(appName) 设为 .apk / .apks / .xapk 的默认打开程序！", "\(appName) is now the default app for APK, APKS and XAPK files.")
                }
            }
        }
    }

    // MARK: - Helpers

    func showToast(_ message: String) {
        toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private func updateTask(for serial: String, mutate: (inout DeviceInstallTask) -> Void) {
        if let idx = tasks.firstIndex(where: { $0.device.serial == serial }) {
            mutate(&tasks[idx])
        }
    }

    func resetToDeviceSelection() {
        guard currentAPK != nil else {
            stage = .idle
            return
        }
        guard stage == .installing, allTasksFinished else { return }
        selection.requireConfirmation()
        let generation = activeInstallGeneration
        stage = .loadingDevices
        Task {
            await refreshDevicesAndProceed(autoInstallIfSingle: false, generation: generation)
        }
    }
}
