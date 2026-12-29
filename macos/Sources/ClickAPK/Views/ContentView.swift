import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ClickAPKCore

struct ContentView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @State private var isDropTargeted = false
    @State private var showUpdate = false
    @State private var showUpdateNotes = false

    private var canShowUpdate: Bool {
        guard viewModel.availableUpdate != nil, !isDropTargeted,
              !viewModel.showSettings, !viewModel.showHistory, !viewModel.showWirelessSheet,
              viewModel.activeConflict == nil, viewModel.pendingIncomingURLs.isEmpty,
              viewModel.queuedAPKs.isEmpty else { return false }
        return viewModel.stage == .idle || (viewModel.stage == .installing && viewModel.allTasksFinished)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Divider()

            if canShowUpdate, showUpdate, let update = viewModel.availableUpdate {
                updateBanner(update)
                Divider()
            }

            Group {
                if let apk = viewModel.currentAPK {
                    apkHeaderCard(apk)
                    if !viewModel.pendingIncomingURLs.isEmpty {
                        pendingIncomingBanner
                    } else if !viewModel.queuedAPKs.isEmpty {
                        queuedBatchBanner
                    }
                    Divider()
                }

                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 530, idealWidth: 560, minHeight: 410, idealHeight: 470)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: canShowUpdate) {
            showUpdate = false
            showUpdateNotes = false
            guard canShowUpdate else { return }
            // Let Finder open events and the gap between queued installs settle.
            do {
                try await Task.sleep(for: .seconds(1))
                showUpdate = true
            } catch { /* A new install or sheet interrupted the idle period. */ }
        }
        .overlay(dropOverlay)
        .overlay(alignment: .bottom) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.78))
                    .clipShape(Capsule())
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showHistory) {
            HistoryView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showWirelessSheet) {
            WirelessADBView(viewModel: viewModel)
        }
        .sheet(item: Binding(
            get: { viewModel.activeConflict },
            set: { newValue in
                if newValue == nil, let current = viewModel.activeConflict {
                    viewModel.cancelConflict(current)
                }
            }
        )) { prompt in
            ConflictConfirmationSheet(
                prompt: prompt,
                remainingCount: viewModel.conflictQueue.count,
                onConfirm: {
                    viewModel.confirmConflictUninstall(prompt)
                },
                onCancel: {
                    viewModel.cancelConflict(prompt)
                }
            )
        }
    }

    // MARK: - Top Bar

    private func updateBanner(_ update: AppUpdate) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("ClickAPK \(update.tag) 已发布", "ClickAPK \(update.tag) is available"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: update.notes.isEmpty ? L("前往 GitHub 下载并手动安装新版本。", "Download and install the update from GitHub.") : update.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if !update.notes.isEmpty {
                Button(L("更新说明", "Release Notes")) { showUpdateNotes = true }
                    .popover(isPresented: $showUpdateNotes) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("ClickAPK \(update.tag)").font(.headline)
                            ScrollView {
                                Text(verbatim: update.notes)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(16)
                        .frame(width: 355, height: 215)
                    }
            }
            Button(L("稍后", "Later")) {
                viewModel.availableUpdate = nil
            }
            .help(L("下次启动时再检查更新", "Check again the next time you open ClickAPK"))
            Button(L("前往 GitHub", "View on GitHub")) {
                if NSWorkspace.shared.open(update.releaseURL) {
                    viewModel.availableUpdate = nil
                }
            }
            .buttonStyle(.borderedProminent)
            .help(L("在浏览器中查看完整发行说明和下载选项", "Open the release notes and downloads in your browser"))
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08))
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if let icon = NSImage(named: "AppIcon") {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                } else {
                    // SwiftPM runs without the app bundle's icon resources.
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color(red: 0.12, green: 0.68, blue: 0.44))
                }
                Text(ClickAPKApp.displayName)
                    .font(.headline)
            }

            Spacer()

            Button {
                viewModel.pickAPKFromDialog()
            } label: {
                Label(L("打开", "Open"), systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("选择 APK / APKS / XAPK 文件 (⌘O)", "Choose APK, APKS or XAPK files (⌘O)"))

            Button {
                viewModel.showWirelessSheet = true
            } label: {
                Label(L("无线", "Wireless"), systemImage: "wifi")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("无线 ADB 连接与配对", "Connect or pair a device over Wi-Fi"))

            Button {
                viewModel.showHistory = true
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("安装历史记录", "Install History"))

            Button {
                viewModel.showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("设置与默认打开方式", "Settings and File Associations"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - APK Header Card (Real Icon + Version + SDK Info)

    private func apkHeaderCard(_ apk: APKInfo) -> some View {
        HStack(spacing: 12) {
            APKIconView(iconData: apk.iconData, kind: apk.kind, size: 48)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(apk.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    if let versionName = apk.versionName, !versionName.isEmpty {
                        let verText = apk.versionCode.map { "v\(versionName) (\($0))" } ?? "v\(versionName)"
                        Text(verText)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    if apk.kind != .apk {
                        Text(apk.splitCount > 1 ? L("\(apk.kind.badgeLabel) · \(apk.splitCount) 包", "\(apk.kind.badgeLabel) · \(apk.splitCount) APKs") : apk.kind.badgeLabel)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 7) {
                    if let pkg = apk.packageName, !pkg.isEmpty {
                        Text(pkg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .textSelection(.enabled)
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    Text(apk.formattedSize)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let sdkText = sdkBadgeText(for: apk) {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(sdkText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            if viewModel.stage == .installing && viewModel.allTasksFinished {
                Button(L("切换设备", "Change Devices")) {
                    viewModel.resetToDeviceSelection()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    private func sdkBadgeText(for apk: APKInfo) -> String? {
        switch (apk.minSdkVersion, apk.targetSdkVersion) {
        case let (min?, target?): return "API \(min)–\(target)"
        case let (min?, nil): return "minSDK \(min)"
        case let (nil, target?): return "targetSDK \(target)"
        default: return nil
        }
    }

    private var pendingIncomingBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.badge.checkmark")
                .foregroundStyle(Color.accentColor)
            let names = viewModel.pendingIncomingURLs.map(\.lastPathComponent).joined(separator: ", ")
            Text(L("当前安装结束后将自动切换至：\(names)", "Next up: \(names)"))
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(L("立即切换", "Switch Now")) {
                viewModel.switchToPendingIncomingNow()
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
    }

    private var queuedBatchBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.secondary)
            Text(L("批量队列中还有 \(viewModel.queuedAPKs.count) 个安装包将依次安装", "Packages left in this batch: \(viewModel.queuedAPKs.count)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Color.secondary.opacity(0.07))
    }

    // MARK: - Main Content By Stage

    @ViewBuilder
    private var mainContent: some View {
        switch viewModel.stage {
        case .idle:
            idleView
        case .loadingDevices:
            VStack(spacing: 12) {
                ProgressView()
                    .scaleEffect(0.9)
                Text(L("正在解析安装包并检测 Android 设备...", "Reading packages and checking for Android devices…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .adbMissing:
            adbMissingView
        case .noDevices:
            noDevicesView
        case .selectingDevices:
            devicePickerView
        case .installing:
            installingProgressView
        }
    }

    private var idleView: some View {
        VStack(spacing: 14) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color(red: 0.12, green: 0.68, blue: 0.44).opacity(0.12))
                    .frame(width: 70, height: 70)
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color(red: 0.12, green: 0.68, blue: 0.44))
            }

            VStack(spacing: 6) {
                Text(L("双击或拖入 APK / APKS / XAPK 直接安装", "Double-click or drop an APK, APKS or XAPK file to install"))
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(L("单设备零点击直接开装 · 多设备勾选并发安装 · 自动比对版本与防误删冲突处理", "With one ready device, installation starts automatically. With several, choose which devices to install on."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.pickAPKFromDialog()
                } label: {
                    Label(L("选择安装包", "Choose Packages"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    viewModel.setAsDefaultAPKHandler()
                } label: {
                    Label(L("设为默认打开方式", "Set as Default"), systemImage: "checkmark.seal")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            if let msg = viewModel.defaultHandlerStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            let recentExisting = viewModel.history
                .filter { FileManager.default.fileExists(atPath: $0.filePath) }
                .reduce(into: [InstallHistoryEntry]()) { acc, item in
                    if !acc.contains(where: { $0.filePath == item.filePath }) && acc.count < 3 {
                        acc.append(item)
                    }
                }

            if !recentExisting.isEmpty {
                VStack(spacing: 6) {
                    Text(L("最近安装", "Recent Installs"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    HStack(spacing: 8) {
                        ForEach(recentExisting) { item in
                            Button {
                                viewModel.reinstallFromHistory(item)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption2)
                                    Text(item.displayTitle)
                                        .font(.caption)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.1))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 4)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.resolvedADBSource != nil ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                if let source = viewModel.resolvedADBSource {
                    Text(L("\(source.badgeText)：\(source.path)", "\(source.badgeText): \(source.path)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(L("未检测到 ADB，请在设置中指定路径", "ADB not found. Choose its location in Settings."))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 20)
    }

    private var adbMissingView: some View {
        VStack(spacing: 14) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 36))
                .foregroundStyle(.orange)

            Text(L("未找到 adb 工具", "ADB Not Found"))
                .font(.headline)

            Text(L("\(ClickAPKApp.displayName) 需要使用 Android Platform Tools 中的 adb。\n你可以手动选择已安装的 adb，或通过 Homebrew 安装：\nbrew install android-platform-tools", "\(ClickAPKApp.displayName) uses ADB from Android SDK Platform-Tools.\nChoose an existing adb executable or install it with Homebrew:\nbrew install android-platform-tools"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)

            HStack(spacing: 10) {
                Button(L("选择 adb 路径", "Choose ADB")) {
                    viewModel.pickCustomADBFromDialog()
                }
                .buttonStyle(.borderedProminent)

                Button(L("重新检测", "Check Again")) {
                    Task { await viewModel.refreshDevices(autoInstallIfSingle: true) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
    }

    private var noDevicesView: some View {
        VStack(spacing: 14) {
            Image(systemName: "iphone.slash")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)

            Text(L("未检测到可用的 Android 设备", "No Android Devices Ready"))
                .font(.headline)

            if !viewModel.unavailableDevices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.unavailableDevices) { device in
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(device.serial)
                                .font(.system(.caption, design: .monospaced))
                            Spacer()
                            Text(device.state.localizedLabel)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.horizontal, 24)
            } else {
                Text(L("请通过 USB 连接手机并开启「USB 调试」，或点击下方使用无线 ADB 连接。\n设备连接就绪后将自动继续安装。", "Connect via USB and enable USB debugging, or use wireless ADB.\nInstallation can start automatically when a device is ready."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(L("正在自动监听设备连接...", "Waiting for a device…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.refreshDevices(autoInstallIfSingle: true) }
                } label: {
                    Label(L("立即刷新", "Refresh"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    viewModel.showWirelessSheet = true
                } label: {
                    Label(L("无线连接", "Connect over Wi-Fi"), systemImage: "wifi")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
    }

    // MARK: - Multi-Device Picker (With Live Version Comparison Badges)

    private var devicePickerView: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("检测到 \(viewModel.readyDevices.count) 台设备，请选择目标设备", "Choose devices (\(viewModel.readyDevices.count) ready)"))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button(viewModel.selectedSerials.count == viewModel.readyDevices.count ? L("取消全选", "Deselect All") : L("全选", "Select All")) {
                    viewModel.toggleSelectAllReady()
                }
                .buttonStyle(.link)
                .font(.caption)

                Button {
                    Task { await viewModel.refreshDevices(autoInstallIfSingle: false) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(L("刷新设备列表", "Refresh Devices"))
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.readyDevices) { device in
                        DeviceSelectionRow(
                            device: device,
                            isSelected: viewModel.selectedSerials.contains(device.serial),
                            versionBadge: viewModel.deviceVersionBadges[device.serial]
                        ) {
                            viewModel.toggleDeviceSelection(device.serial)
                        }
                    }

                    if !viewModel.unavailableDevices.isEmpty {
                        ForEach(viewModel.unavailableDevices) { device in
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.displayName)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Text("\(device.serial) · \(device.state.localizedLabel)")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(Color.secondary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }

            Divider()

            HStack {
                HStack(spacing: 12) {
                    Toggle(L("覆盖 (-r)", "Replace (-r)"), isOn: $viewModel.replaceExisting)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Toggle(L("降级 (-d)", "Downgrade (-d)"), isOn: $viewModel.allowDowngrade)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Toggle(L("装完启动", "Launch after install"), isOn: $viewModel.autoLaunchAfterInstall)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                Spacer()

                Button {
                    viewModel.installToSelectedDevices()
                } label: {
                    Text(L("安装到选中的 \(viewModel.selectedSerials.count) 台设备", "Install (\(viewModel.selectedSerials.count))"))
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.selectedSerials.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Installing Progress

    private var installingProgressView: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.tasks) { task in
                        DeviceTaskRow(
                            task: task,
                            versionBadge: viewModel.deviceVersionBadges[task.device.serial],
                            canLaunchApp: viewModel.currentAPK?.packageName != nil,
                            onCancel: {
                                viewModel.cancelDeviceInstall(task.device)
                            },
                            onRetry: {
                                viewModel.retryDevice(task.device)
                            },
                            onLaunchApp: {
                                viewModel.launchApp(on: task.device)
                            },
                            onOpenAppSettings: {
                                viewModel.openAppSettings(on: task.device)
                            }
                        )
                    }
                }
                .padding(16)
            }

            Divider()

            HStack {
                if viewModel.allTasksFinished {
                    if viewModel.failureCount == 0 {
                        Label(L("全部安装完成（\(viewModel.successCount) 台成功）", "Installed on all selected devices (\(viewModel.successCount))"), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                    } else {
                        Label(L("完成：\(viewModel.successCount) 成功，\(viewModel.failureCount) 失败", "\(viewModel.successCount) succeeded, \(viewModel.failureCount) failed"), systemImage: "info.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(L("正在安装中...", "Installing…"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if viewModel.allTasksFinished {
                    Button(L("关闭窗口", "Close Window")) {
                        NSApp.keyWindow?.close()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Drop Support (Multi-file APK / APKS / XAPK)

    private var dropOverlay: some View {
        Group {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08).clipShape(RoundedRectangle(cornerRadius: 12)))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Color.accentColor)
                            Text(L("松开以安装 APK / APKS / XAPK", "Drop to install APK, APKS or XAPK files"))
                                .font(.headline)
                        }
                    )
                    .padding(10)
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            viewModel.openPackages(urls: urls)
        }
        return true
    }
}

// MARK: - Reusable Subviews

struct APKIconView: View {
    let iconData: Data?
    let kind: PackageKind
    let size: CGFloat

    var body: some View {
        let format = kind == .splitAPKs ? "APK" : kind.badgeLabel
        Group {
            if let data = iconData, let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
                    .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
            } else if let document = NSImage(named: "\(format)DocumentIcon") {
                Image(nsImage: document).resizable().scaledToFit()
            } else {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: size * 0.65))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct VersionBadgePill: View {
    @Environment(\.locale) private var locale
    let badge: VersionComparisonBadge

    var body: some View {
        Text(badge.label)
            .id(locale)
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(backgroundColor)
            .foregroundStyle(foregroundColor)
            .clipShape(Capsule())
    }

    private var foregroundColor: Color {
        switch badge {
        case .freshInstall: return .blue
        case .upgrade: return .green
        case .downgrade: return .orange
        case .sameVersion, .installedUnknownVersion: return .secondary
        }
    }

    private var backgroundColor: Color {
        switch badge {
        case .freshInstall: return .blue.opacity(0.12)
        case .upgrade: return .green.opacity(0.13)
        case .downgrade: return .orange.opacity(0.15)
        case .sameVersion, .installedUnknownVersion: return .secondary.opacity(0.12)
        }
    }
}

struct DeviceSelectionRow: View {
    let device: AndroidDevice
    let isSelected: Bool
    let versionBadge: VersionComparisonBadge?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                Image(systemName: device.isEmulator ? "laptopcomputer" : (device.isNetworkDevice ? "wifi" : "smartphone"))
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(device.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let badge = versionBadge {
                    VersionBadgePill(badge: badge)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct DeviceTaskRow: View {
    let task: DeviceInstallTask
    let versionBadge: VersionComparisonBadge?
    let canLaunchApp: Bool
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onLaunchApp: () -> Void
    let onOpenAppSettings: () -> Void

    @State private var showRawLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                statusIcon

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(task.device.displayName)
                            .font(.subheadline.weight(.semibold))
                        if let badge = versionBadge {
                            VersionBadgePill(badge: badge)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                            .lineLimit(2)

                        if let elapsed = formattedDuration {
                            Text("· \(elapsed)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    if task.status.isRunning {
                        Button(L("取消", "Cancel"), action: onCancel)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else if case .succeeded = task.status, canLaunchApp {
                        Button {
                            onOpenAppSettings()
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(L("在手机上打开应用详情页", "Open app info on the device"))

                        Button {
                            onLaunchApp()
                        } label: {
                            Label(L("启动应用", "Launch App"), systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else if case .failed = task.status {
                        Button(L("重试", "Retry"), action: onRetry)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }

                    if !task.rawLog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showRawLog.toggle()
                            }
                        } label: {
                            Text(showRawLog ? L("收起", "Hide Log") : L("日志", "Log"))
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            if showRawLog {
                ScrollView {
                    Text(task.rawLog.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 110)
                .padding(8)
                .background(Color.black.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
        )
    }

    private var formattedDuration: String? {
        guard let end = task.finishedAt else { return nil }
        let seconds = end.timeIntervalSince(task.startedAt)
        return String(format: "%.1fs", max(seconds, 0.1))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch task.status {
        case .queued, .installing, .verifyingUninstall, .uninstalling:
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)
        case .awaitingConflictConfirmation:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.orange)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.red)
        }
    }

    private var statusSubtitle: String {
        switch task.status {
        case .queued:
            return L("等待安装...", "Waiting to install…")
        case .installing(let detail):
            return detail
        case .verifyingUninstall:
            return L("检测到安装冲突，正在进行防误删安全核验...", "Checking whether the conflicting app can be safely uninstalled…")
        case .awaitingConflictConfirmation:
            return L("等待用户确认是否卸载旧版本...", "Waiting for confirmation to uninstall the existing app…")
        case .uninstalling(let pkg, let user):
            return L("正在为 User \(user) 卸载旧版本 (\(pkg))...", "Uninstalling \(pkg) for Android user \(user)…")
        case .succeeded(_, let reinstalled):
            return (reinstalled ? HistoryOutcome.reinstalled : .installed).localizedLabel
        case .failed(_, let message):
            return message
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .succeeded: return .green
        case .failed: return .red
        case .awaitingConflictConfirmation: return .orange
        default: return .secondary
        }
    }
}

struct ConflictConfirmationSheet: View {
    @Environment(\.locale) private var locale
    let prompt: UninstallConflictPrompt
    let remainingCount: Int
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(prompt.code.dialogTitle)
                        .font(.headline)
                    Text(prompt.code.localizedReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                infoRow(label: L("目标设备", "Device"), value: "\(prompt.device.displayName) (\(prompt.device.serial))")
                infoRow(label: L("已核验包名", "Verified package"), value: prompt.packageName, monospaced: true)
                infoRow(label: L("Android 用户", "Android user"), value: L("User \(prompt.androidUser)（已核实为第三方应用）", "User \(prompt.androidUser) (verified third-party app)"))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(L("卸载将会永久清除该应用在 User \(prompt.androidUser) 下的本地数据，无法撤销，且重装后仍可能因系统策略失败。是否确认卸载旧版并继续安装？", "Uninstalling will permanently delete this app’s local data for Android user \(prompt.androidUser). This cannot be undone. Device policies may still prevent reinstallation. Uninstall the existing app and continue?"))
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup(L("查看 adb 原始错误输出", "Show ADB Error Log")) {
                ScrollView {
                    Text(prompt.rawError)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 80)
            }
            .font(.caption)

            HStack {
                if remainingCount > 1 {
                    Text(L("还有 \(remainingCount - 1) 台设备等待确认", "Other devices waiting: \(remainingCount - 1)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(L("取消（保留原应用）", "Keep Existing App"), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(L("卸载旧版并继续安装", "Uninstall and Continue"), action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 530)
    }

    private func infoRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: locale.language.languageCode == .chinese ? 82 : 108, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption.weight(.medium))
                .textSelection(.enabled)
        }
    }
}
