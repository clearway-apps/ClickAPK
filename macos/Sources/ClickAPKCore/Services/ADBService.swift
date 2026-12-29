import Foundation

public struct ADBCommandResult: Sendable {
    public let exitCode: Int32
    public let output: String
    public let timedOut: Bool
    public let cancelled: Bool

    public init(exitCode: Int32, output: String, timedOut: Bool = false, cancelled: Bool = false) {
        self.exitCode = exitCode
        self.output = output
        self.timedOut = timedOut
        self.cancelled = cancelled
    }
}

public enum ADBInstallOutcome: Equatable, Sendable {
    case success(output: String)
    case failure(kind: InstallFailureKind, summary: String, rawOutput: String)
}

public struct UninstallSafetyError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

private final class ActiveProcessRegistry: @unchecked Sendable {
    static let shared = ActiveProcessRegistry()
    private let lock = NSLock()
    private var processes: [String: (process: Process, cancelFlag: AtomicFlag)] = [:]

    func register(key: String, process: Process, cancelFlag: AtomicFlag) {
        lock.lock()
        processes[key] = (process, cancelFlag)
        lock.unlock()
    }

    func unregister(key: String, process: Process) {
        lock.lock()
        if processes[key]?.process === process {
            processes.removeValue(forKey: key)
        }
        lock.unlock()
    }

    func cancel(key: String) {
        lock.lock()
        let entry = processes[key]
        lock.unlock()
        if let entry = entry {
            entry.cancelFlag.set()
            if entry.process.isRunning {
                entry.process.terminate()
            }
        }
    }

    func cancelAll() {
        lock.lock()
        let all = Array(processes.values)
        processes.removeAll()
        lock.unlock()
        for entry in all {
            entry.cancelFlag.set()
            if entry.process.isRunning {
                entry.process.terminate()
            }
        }
    }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        let v = value
        lock.unlock()
        return v
    }

    func testAndSet() -> Bool {
        lock.lock()
        let prev = value
        value = true
        lock.unlock()
        return prev
    }
}

public enum ADBService {
    // MARK: - ADB Discovery (Custom -> System -> Bundled Fallback)

    public static func bundledADBPath() -> String? {
        guard let path = Bundle.main.resourceURL?.appendingPathComponent("adb").path else {
            return nil
        }
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    public static func findADBPath(customPath: String? = nil, preferBundled: Bool = false) -> String? {
        resolveADBSource(customPath: customPath, preferBundled: preferBundled)?.path
    }

    public static func resolveADBSource(customPath: String? = nil, preferBundled: Bool = false) -> ADBSourceKind? {
        resolveADBSource(customPath: customPath, preferBundled: preferBundled,
                         system: findSystemADBPath, bundled: bundledADBPath)
    }

    // Leave lookup lazy: an explicit selection must not invoke the shell or depend on the SDK.
    package static func resolveADBSource(customPath: String?, preferBundled: Bool,
                                         system: () -> String?, bundled: () -> String?) -> ADBSourceKind? {
        let fm = FileManager.default

        if let customPath = customPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customPath.isEmpty,
           fm.isExecutableFile(atPath: customPath) {
            return .custom(customPath)
        }

        if preferBundled, let path = bundled() {
            return .bundled(path)
        }

        if let systemPath = system() {
            return .system(systemPath)
        }

        if !preferBundled, let path = bundled() {
            return .bundled(path)
        }

        return nil
    }

    private static func findSystemADBPath() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []

        if let androidHome = env["ANDROID_HOME"], !androidHome.isEmpty {
            candidates.append((androidHome as NSString).appendingPathComponent("platform-tools/adb"))
        }
        if let sdkRoot = env["ANDROID_SDK_ROOT"], !sdkRoot.isEmpty {
            candidates.append((sdkRoot as NSString).appendingPathComponent("platform-tools/adb"))
        }

        let home = NSHomeDirectory()
        candidates.append(contentsOf: [
            "\(home)/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/opt/homebrew/share/android-commandlinetools/platform-tools/adb",
            "/usr/local/share/android-commandlinetools/platform-tools/adb",
            "/usr/bin/adb"
        ])

        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/adb")
            }
        }

        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        if let shellResult = try? runProcessSync(executable: "/bin/zsh", arguments: ["-lc", "which adb"], timeoutSeconds: 3),
           shellResult.exitCode == 0 {
            let trimmed = shellResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, fm.isExecutableFile(atPath: trimmed) {
                return trimmed
            }
        }

        return nil
    }

    // MARK: - Cancellation

    public static func cancelInstall(forDeviceSerial serial: String) {
        ActiveProcessRegistry.shared.cancel(key: "install:\(serial)")
    }

    public static func cancelAllInstalls() {
        ActiveProcessRegistry.shared.cancelAll()
    }

    // MARK: - Device Discovery & Installed Version Query

    public static func listDevices(adbPath: String, enrichDetails: Bool = true) async throws -> [AndroidDevice] {
        let result = try await runProcess(
            executable: adbPath,
            arguments: ["devices", "-l"],
            timeoutSeconds: 10
        )
        if result.timedOut {
            throw NSError(domain: "ClickAPK.ADB", code: -1, userInfo: [NSLocalizedDescriptionKey: L("读取设备列表超时", "Timed out while looking for devices.")])
        }

        var devices = parseDevicesOutput(result.output)

        if enrichDetails {
            await withTaskGroup(of: (Int, String?, String?).self) { group in
                for (index, device) in devices.enumerated() where device.state.isReady {
                    group.addTask {
                        async let version = fetchProp(adbPath: adbPath, serial: device.serial, prop: "ro.build.version.release")
                        async let marketName = fetchMarketName(adbPath: adbPath, serial: device.serial)
                        return (index, await version, await marketName)
                    }
                }

                for await (index, version, marketName) in group {
                    devices[index].androidVersion = version
                    devices[index].marketName = marketName
                }
            }
        }

        return devices
    }

    public static func fetchInstalledVersion(
        adbPath: String,
        serial: String,
        packageName: String
    ) async -> InstalledAppVersion? {
        guard !packageName.isEmpty else { return nil }
        guard let result = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "dumpsys", "package", packageName],
            timeoutSeconds: 6
        ), result.exitCode == 0, !result.timedOut else {
            return nil
        }
        return parseDumpsysInstalledVersion(result.output)
    }

    public static func parseDumpsysInstalledVersion(_ output: String) -> InstalledAppVersion? {
        var versionCode: Int64?
        var versionName: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if versionCode == nil, let range = line.range(of: "versionCode=") {
                let tail = line[range.upperBound...]
                let digits = tail.prefix(while: { $0.isNumber || $0 == "-" })
                if let parsed = Int64(digits) {
                    versionCode = parsed
                }
            }
            if versionName == nil, let range = line.range(of: "versionName=") {
                let tail = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty {
                    versionName = tail
                }
            }
            if versionCode != nil && versionName != nil {
                break
            }
        }

        guard versionCode != nil || versionName != nil else { return nil }
        return InstalledAppVersion(versionName: versionName, versionCode: versionCode)
    }

    private static func fetchProp(adbPath: String, serial: String, prop: String) async -> String? {
        guard let result = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "getprop", prop],
            timeoutSeconds: 5
        ), result.exitCode == 0, !result.timedOut else {
            return nil
        }
        let val = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    private static func fetchMarketName(adbPath: String, serial: String) async -> String? {
        for prop in ["ro.product.marketname", "ro.config.marketing_name", "ro.vendor.oplus.market.name"] {
            if let value = await fetchProp(adbPath: adbPath, serial: serial, prop: prop) {
                return value
            }
        }
        return nil
    }

    public static func parseDevicesOutput(_ output: String) -> [AndroidDevice] {
        var devices: [AndroidDevice] = []
        let lines = output.split(whereSeparator: \.isNewline)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty
                || line.hasPrefix("List of devices")
                || line.hasPrefix("*")
                || line.hasPrefix("adb server") {
                continue
            }

            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            let state = DeviceConnectionState(rawState: tokens[1])

            var model: String?
            var product: String?
            var deviceCode: String?
            var transportId: String?

            for token in tokens.dropFirst(2) {
                let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "model": model = parts[1]
                case "product": product = parts[1]
                case "device": deviceCode = parts[1]
                case "transport_id": transportId = parts[1]
                default: break
                }
            }

            devices.append(
                AndroidDevice(
                    serial: serial,
                    state: state,
                    model: model,
                    product: product,
                    deviceCode: deviceCode,
                    transportId: transportId
                )
            )
        }

        return devices
    }

    // MARK: - Install (Single APK, Split APKs, APKS/XAPK)

    public static func installPackage(
        adbPath: String,
        deviceSerial: String,
        apk: APKInfo,
        options: InstallOptions,
        androidUser: String? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async -> ADBInstallOutcome {
        var stagingDirToClean: URL?
        defer {
            if let dir = stagingDirToClean {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        let commandName: String
        let filePaths: [String]

        switch apk.kind {
        case .apk:
            commandName = "install"
            filePaths = [apk.fileURL.path]
        case .splitAPKs:
            commandName = "install-multiple"
            filePaths = [apk.fileURL.path] + apk.additionalSplitURLs.map(\.path)
        case .apks, .xapk:
            onOutput?(L("正在解压 \(apk.kind.badgeLabel) 分包...\n", "Extracting \(apk.kind.badgeLabel) splits…\n"))
            do {
                let (stagingDir, splitURLs) = try APKParser.extractSplitAPKs(from: apk.fileURL)
                stagingDirToClean = stagingDir
                commandName = splitURLs.count > 1 ? "install-multiple" : "install"
                filePaths = splitURLs.map(\.path)
                onOutput?(L("已提取 \(splitURLs.count) 个 APK 分包，开始推送安装...\n", "Starting installation with \(splitURLs.count) extracted APK file(s)…\n"))
            } catch {
                return .failure(
                    kind: .generic(error.localizedDescription),
                    summary: L("解压分包失败：\(error.localizedDescription)", "Could not extract APKs. \(error.localizedDescription)"),
                    rawOutput: error.localizedDescription
                )
            }
        }

        var args = ["-s", deviceSerial, commandName]
        if let user = androidUser, !user.isEmpty {
            args.append(contentsOf: ["--user", user])
        }
        args.append(contentsOf: options.adbFlags)
        args.append(contentsOf: filePaths)

        do {
            let result = try await runProcess(
                executable: adbPath,
                arguments: args,
                timeoutSeconds: 300,
                registryKey: "install:\(deviceSerial)",
                onChunk: onOutput
            )
            if result.cancelled {
                return .failure(kind: .cancelledByMac, summary: L("已手动取消安装", "Installation canceled on this Mac"), rawOutput: result.output)
            }
            if result.timedOut {
                return .failure(
                    kind: .timedOut,
                    summary: L("安装超时（请检查手机屏幕是否有安装确认弹窗或 USB 连接）", "Installation timed out. Check the USB connection and look for a prompt on the device."),
                    rawOutput: result.output
                )
            }
            return evaluateInstallResult(exitCode: result.exitCode, output: result.output)
        } catch {
            return .failure(
                kind: .generic(error.localizedDescription),
                summary: L("执行 adb 失败：\(error.localizedDescription)", "Could not run ADB. \(error.localizedDescription)"),
                rawOutput: error.localizedDescription
            )
        }
    }

    public static func installAPK(
        adbPath: String,
        deviceSerial: String,
        apkURL: URL,
        options: InstallOptions,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async -> ADBInstallOutcome {
        let info = APKInfo(
            fileURL: apkURL,
            kind: .apk,
            fileName: apkURL.lastPathComponent,
            fileSizeBytes: FileStamp.capture(for: apkURL)?.size ?? 0
        )
        return await installPackage(
            adbPath: adbPath,
            deviceSerial: deviceSerial,
            apk: info,
            options: options,
            onOutput: onOutput
        )
    }

    // MARK: - 4-Point Pre-Uninstall Safety Verification & User-Scoped Uninstall

    /// Verifies that it is safe to uninstall `packageName` on `device`:
    /// 1. Device is still online with the same `transportId`.
    /// 2. Source APK file has not been modified/replaced since parsing.
    /// 3. Foreground Android user is resolved (`am get-current-user`).
    /// 4. Exact third-party package exists for that Android user (`pm list packages -3 --user <user>`).
    public static func verifyUninstallSafety(
        adbPath: String,
        device: AndroidDevice,
        packageName: String,
        sourceFileURL: URL,
        expectedStamp: FileStamp?
    ) async -> Result<String, UninstallSafetyError> {
        let trimmedPkg = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPkg.isEmpty else {
            return .failure(UninstallSafetyError(L("无法解析 APK 包名，为防止误删已中止卸载", "Uninstall stopped because the package name could not be verified.")))
        }

        // 1. Check APK file integrity
        if let expected = expectedStamp {
            guard let current = FileStamp.capture(for: sourceFileURL), current == expected else {
                return .failure(UninstallSafetyError(L("安装包文件已被修改或移动，未执行卸载", "Uninstall stopped because the package file was changed or moved.")))
            }
        } else if !FileManager.default.fileExists(atPath: sourceFileURL.path) {
            return .failure(UninstallSafetyError(L("安装包文件已不存在，未执行卸载", "Uninstall stopped because the package file no longer exists.")))
        }

        // 2. Check device is still online with same transport_id
        guard let currentDevices = try? await listDevices(adbPath: adbPath, enrichDetails: false),
              let liveDevice = currentDevices.first(where: { $0.serial == device.serial && $0.state.isReady }) else {
            return .failure(UninstallSafetyError(L("设备已断开或未授权，未执行卸载", "Uninstall stopped because the device is disconnected or unauthorized.")))
        }
        if let oldTransport = device.transportId, let newTransport = liveDevice.transportId, oldTransport != newTransport {
            return .failure(UninstallSafetyError(L("检测到设备连接会话已变更，为防止误删已中止卸载", "Uninstall stopped because the device connection changed.")))
        }

        // 3. Get foreground Android user
        guard let userRes = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", device.serial, "shell", "am", "get-current-user"],
            timeoutSeconds: 10
        ), userRes.exitCode == 0, !userRes.timedOut else {
            return .failure(UninstallSafetyError(L("无法核实当前 Android 用户，未执行卸载", "Uninstall stopped because the current Android user could not be verified.")))
        }

        let userStr = userRes.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UInt32(userStr) != nil else {
            return .failure(UninstallSafetyError(L("无法解析 Android 用户编号（\(userStr)），未执行卸载", "Uninstall stopped because the Android user ID (\(userStr)) is invalid.")))
        }

        // 4. Confirm exact third-party package exists for this user (never touch system apps!)
        guard let listRes = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", device.serial, "shell", "pm", "list", "packages", "-3", "--user", userStr, trimmedPkg],
            timeoutSeconds: 15
        ), listRes.exitCode == 0, !listRes.timedOut else {
            return .failure(UninstallSafetyError(L("无法查询设备已安装的第三方应用，未执行卸载", "Uninstall stopped because the list of third-party apps is unavailable.")))
        }

        let expectedLine = "package:\(trimmedPkg)"
        let existsForUser = listRes.output
            .split(whereSeparator: \.isNewline)
            .contains { $0.trimmingCharacters(in: .whitespaces) == expectedLine }

        guard existsForUser else {
            return .failure(UninstallSafetyError(L("当前用户（User \(userStr)）下未找到同包名的第三方应用（可能是系统预装应用或属于工作资料），已阻止卸载", "Uninstall blocked. No third-party app with that package name was found for Android user \(userStr). It may be a system app or belong to a work profile.")))
        }

        return .success(userStr)
    }

    public static func uninstallPackageForUser(
        adbPath: String,
        deviceSerial: String,
        packageName: String,
        androidUser: String
    ) async -> (success: Bool, output: String) {
        do {
            let result = try await runProcess(
                executable: adbPath,
                arguments: ["-s", deviceSerial, "shell", "pm", "uninstall", "--user", androidUser, packageName],
                timeoutSeconds: 90,
                registryKey: "install:\(deviceSerial)"
            )
            if result.timedOut {
                return (false, L("卸载超时", "Uninstall timed out"))
            }
            if result.cancelled {
                return (false, L("已取消", "Canceled"))
            }
            let ok = result.exitCode == 0
                && result.output.localizedCaseInsensitiveContains("Success")
                && !result.output.contains("Failure [")
            return (ok, result.output)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Post-Install Actions (Launch App & App Info)

    public static func launchApp(
        adbPath: String,
        serial: String,
        packageName: String
    ) async -> (success: Bool, message: String) {
        // 1. Try modern `cmd package resolve-activity --brief` + `am start -n`
        if let resolve = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "cmd", "package", "resolve-activity", "--brief", packageName],
            timeoutSeconds: 8
        ), resolve.exitCode == 0, !resolve.timedOut {
            let component = resolve.output
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last(where: { $0.contains("/") && !$0.hasPrefix("priority=") && !$0.contains("No activity found") })

            if let component = component {
                if let start = try? await runProcess(
                    executable: adbPath,
                    arguments: ["-s", serial, "shell", "am", "start", "-n", component],
                    timeoutSeconds: 8
                ), start.exitCode == 0, !start.output.contains("Error:") {
                    return (true, L("已启动 \(component)", "Launched \(component)"))
                }
            }
        }

        // 2. Fallback to monkey launcher intent
        if let monkey = try? await runProcess(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "monkey", "-p", packageName, "-c", "android.intent.category.LAUNCHER", "1"],
            timeoutSeconds: 10
        ), monkey.exitCode == 0, !monkey.output.contains("No activities found") {
            return (true, L("已启动应用", "App launched"))
        }

        return (false, L("该应用没有可启动的桌面入口 Activity", "This app has no launcher activity."))
    }

    public static func openAppSettings(
        adbPath: String,
        serial: String,
        packageName: String
    ) async -> Bool {
        guard let result = try? await runProcess(
            executable: adbPath,
            arguments: [
                "-s", serial, "shell", "am", "start",
                "-a", "android.settings.APPLICATION_DETAILS_SETTINGS",
                "-d", "package:\(packageName)"
            ],
            timeoutSeconds: 8
        ) else {
            return false
        }
        return result.exitCode == 0 && !result.timedOut
    }

    // MARK: - Wireless ADB (Connect / Disconnect / Pair)

    public static func normalizeWirelessAddress(_ raw: String, defaultPort: String = "5555") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains(":") {
            return trimmed
        }
        return "\(trimmed):\(defaultPort)"
    }

    public static func connectWireless(adbPath: String, address: String) async -> (success: Bool, message: String) {
        let normalized = normalizeWirelessAddress(address)
        guard !normalized.isEmpty else { return (false, L("请输入有效的 IP:端口", "Enter a valid IP address and port.")) }
        do {
            let res = try await runProcess(executable: adbPath, arguments: ["connect", normalized], timeoutSeconds: 12)
            if res.timedOut { return (false, L("连接超时，请确认设备与电脑在同一局域网且已开启无线调试", "Connection timed out. Check that both devices are on the same network and wireless debugging is on.")) }
            let text = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = text.localizedCaseInsensitiveContains("connected to") && !text.localizedCaseInsensitiveContains("cannot connect")
            return (ok, text.isEmpty ? (ok ? L("已连接 \(normalized)", "Connected to \(normalized)") : L("连接失败", "Connection failed")) : text)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public static func disconnectWireless(adbPath: String, address: String) async -> (success: Bool, message: String) {
        let normalized = normalizeWirelessAddress(address)
        guard !normalized.isEmpty else { return (false, L("地址为空", "Enter a device address.")) }
        do {
            let res = try await runProcess(executable: adbPath, arguments: ["disconnect", normalized], timeoutSeconds: 8)
            let text = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return (res.exitCode == 0, text.isEmpty ? L("已断开", "Disconnected") : text)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public static func pairWireless(adbPath: String, address: String, pairingCode: String) async -> (success: Bool, message: String) {
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard addr.contains(":"), !code.isEmpty else {
            return (false, L("请输入配对地址（IP:配对端口）和 6 位配对码", "Enter the IP address, pairing port and six-digit pairing code."))
        }
        do {
            let res = try await runProcess(executable: adbPath, arguments: ["pair", addr, code], timeoutSeconds: 15)
            if res.timedOut { return (false, L("配对超时，请检查手机屏幕上的配对端口与配对码", "Pairing timed out. Check the pairing port and code on your device.")) }
            let text = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = text.localizedCaseInsensitiveContains("Successfully paired")
            return (ok, text.isEmpty ? (ok ? L("配对成功", "Paired") : L("配对失败", "Pairing failed")) : text)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - Strict Install Result & Failure Classification

    public static func evaluateInstallResult(exitCode: Int32, output: String) -> ADBInstallOutcome {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let failureCode = extractFailureCode(from: trimmed)

        if exitCode == 0 && failureCode == nil && (trimmed.contains("Success") || trimmed.isEmpty) {
            return .success(output: trimmed.isEmpty ? "Success" : trimmed)
        }

        let failure = classifyFailure(output: trimmed)
        return .failure(kind: failure.kind, summary: failure.summary, rawOutput: trimmed)
    }

    /// Strictly extracts the Android PackageManager error token inside the last `Failure [CODE...]` block
    /// so filenames containing `INSTALL_FAILED_...` never cause false positives.
    public static func extractFailureCode(from output: String) -> String? {
        guard let startRange = output.range(of: "Failure [", options: .backwards) else {
            return nil
        }
        let afterOpen = output[startRange.upperBound...]
        guard let closeIdx = afterOpen.firstIndex(of: "]") else {
            return nil
        }
        let inside = afterOpen[..<closeIdx]
        let code = inside.split(whereSeparator: { $0 == ":" || $0.isWhitespace }).first.map(String.init)
        return code?.isEmpty == false ? code : nil
    }

    public static func classifyFailure(output: String) -> (kind: InstallFailureKind, summary: String) {
        if let code = extractFailureCode(from: output) {
            if let recoverable = RecoverableConflictCode(rawValue: code) {
                let pkg = extractPackageName(fromErrorOutput: output)
                return (.recoverableConflict(code: recoverable, packageName: pkg), recoverable.localizedReason)
            }

            switch code {
            case "INSTALL_FAILED_TEST_ONLY":
                return (.testOnly, L("该 APK 标记为 testOnly，需开启允许测试包 (-t) 选项", "This APK is marked testOnly. Enable test packages (-t) to install it."))
            case "INSTALL_FAILED_INSUFFICIENT_STORAGE":
                return (.insufficientStorage, L("设备存储空间不足", "Not enough storage on the device."))
            case "INSTALL_FAILED_NO_MATCHING_ABIS":
                return (.incompatibleABI, L("APK 架构 (ABI) 与当前设备不兼容", "This APK does not support the device’s CPU architecture (ABI)."))
            case "INSTALL_FAILED_USER_RESTRICTED", "INSTALL_CANCELED_BY_USER":
                return (.userCancelled, L("安装被设备拦截或用户取消（请检查手机上的安装确认弹窗/USB安装权限）", "Installation was blocked or canceled. Check the device prompt and USB installation permissions."))
            default:
                break
            }
        }

        let cleanLine = extractPrimaryErrorLine(from: output)
        return (.generic(cleanLine), cleanLine)
    }

    public static func extractPackageName(fromErrorOutput output: String) -> String? {
        let patterns = [
            #"Existing package\s+([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)"#,
            #"Package\s+([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)\s+signatures"#,
            #"package\s+([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)\s+signatures"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
               let range = Range(match.range(at: 1), in: output) {
                return String(output[range])
            }
        }
        return nil
    }

    private static func extractPrimaryErrorLine(from output: String) -> String {
        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        if let failureLine = lines.last(where: { $0.contains("Failure [") }) {
            return failureLine
        }
        if let errLine = lines.last(where: { $0.localizedCaseInsensitiveContains("error:") || $0.localizedCaseInsensitiveContains("failed") }) {
            return errLine
        }
        return lines.last ?? L("安装失败（未知错误）", "Installation failed for an unknown reason.")
    }

    // MARK: - Process Runner with Timeout & Cancellation

    private final class LockedDataBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data) {
            lock.lock()
            data.append(chunk)
            lock.unlock()
        }

        func appendAndSnapshot(_ chunk: Data) -> Data {
            lock.lock()
            if !chunk.isEmpty {
                data.append(chunk)
            }
            let copy = data
            lock.unlock()
            return copy
        }
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        registryKey: String? = nil,
        onChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> ADBCommandResult {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let buffer = LockedDataBuffer()
            let timedOutFlag = AtomicFlag()
            let cancelledFlag = AtomicFlag()
            let completedFlag = AtomicFlag()

            let timeoutWork = DispatchWorkItem {
                if !completedFlag.get() {
                    timedOutFlag.set()
                    if process.isRunning {
                        process.terminate()
                    }
                }
            }

            if let key = registryKey {
                ActiveProcessRegistry.shared.register(key: key, process: process, cancelFlag: cancelledFlag)
            }

            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                buffer.append(chunk)

                if let text = String(data: chunk, encoding: .utf8), !text.isEmpty {
                    onChunk?(text)
                }
            }

            process.terminationHandler = { proc in
                timeoutWork.cancel()
                if let key = registryKey {
                    ActiveProcessRegistry.shared.unregister(key: key, process: proc)
                }
                pipe.fileHandleForReading.readabilityHandler = nil
                let remaining = pipe.fileHandleForReading.readDataToEndOfFile()
                let finalData = buffer.appendAndSnapshot(remaining)

                guard !completedFlag.testAndSet() else { return }
                let output = String(data: finalData, encoding: .utf8) ?? ""
                continuation.resume(
                    returning: ADBCommandResult(
                        exitCode: proc.terminationStatus,
                        output: output,
                        timedOut: timedOutFlag.get(),
                        cancelled: cancelledFlag.get()
                    )
                )
            }

            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWork)
            } catch {
                timeoutWork.cancel()
                if let key = registryKey {
                    ActiveProcessRegistry.shared.unregister(key: key, process: process)
                }
                pipe.fileHandleForReading.readabilityHandler = nil
                guard !completedFlag.testAndSet() else { return }
                continuation.resume(throwing: error)
            }
        }
    }

    private static func runProcessSync(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) throws -> ADBCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        try process.run()

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        var timedOut = false
        if process.isRunning {
            timedOut = true
            process.terminate()
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return ADBCommandResult(exitCode: process.terminationStatus, output: output, timedOut: timedOut)
    }
}
