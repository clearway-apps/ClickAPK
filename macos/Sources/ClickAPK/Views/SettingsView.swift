import SwiftUI
import ClickAPKCore

struct SettingsView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("\(ClickAPKApp.displayName) 设置", "\(ClickAPKApp.displayName) Settings"))
                .font(.title3.weight(.semibold))

            Picker(L("语言", "Language"), selection: $viewModel.language) {
                Text(L("跟随系统", "Follow System")).tag(AppLanguage.system)
                Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese)
                Text(verbatim: "English").tag(AppLanguage.english)
            }
            .pickerStyle(.segmented)

            GroupBox(L("安装参数与交互体验", "Installation")) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L("覆盖安装已有应用 (-r)", "Replace installed apps (-r)"), isOn: $viewModel.replaceExisting)
                    Toggle(L("允许保留数据降级安装 (-d)", "Allow downgrades without clearing app data (-d)"), isOn: $viewModel.allowDowngrade)
                    Toggle(L("允许安装测试包 (-t)", "Allow test-only packages (-t)"), isOn: $viewModel.allowTestPackages)
                    Toggle(L("安装时自动授予运行时权限 (-g)", "Grant runtime permissions on install (-g)"), isOn: $viewModel.grantRuntimePermissions)
                    Divider()
                    Toggle(L("安装成功后自动在手机上启动该应用", "Launch the app on the device after installation"), isOn: $viewModel.autoLaunchAfterInstall)
                    Toggle(L("安装完成后发送 macOS 系统通知", "Show a macOS notification when installation finishes"), isOn: $viewModel.enableNotifications)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox(L("ADB 工具配置", "ADB")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField(L("留空以自动检测系统 ADB（无 SDK 时自动用内置 ADB）", "Leave blank to detect ADB automatically"), text: $viewModel.customADBPath)
                            .textFieldStyle(.roundedBorder)
                        Button(L("浏览...", "Browse…")) {
                            viewModel.pickCustomADBFromDialog()
                        }
                        if !viewModel.customADBPath.isEmpty {
                            Button(L("重置", "Reset")) {
                                viewModel.customADBPath = ""
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    if viewModel.hasBundledADB {
                        Toggle(L("优先使用应用内置的 ADB（而非系统 Android SDK）", "Prefer bundled ADB over the Android SDK"), isOn: $viewModel.preferBundledADB)
                            .font(.caption)
                            .disabled(!viewModel.customADBPath.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.resolvedADBSource != nil ? Color.green : Color.red)
                            .frame(width: 7, height: 7)
                        if let source = viewModel.resolvedADBSource {
                            Text(source.badgeText)
                                .fixedSize()
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.14))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                            Text(source.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text(L("未检测到可用 ADB", "No ADB executable found"))
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(6)
            }

            GroupBox(L("应用更新", "Application Updates")) {
                UpdateView(viewModel: viewModel, inSettings: true)
            }

            GroupBox(L("系统文件关联", "File Associations")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("将 \(ClickAPKApp.displayName) 设为 .apk / .apks / .xapk 默认打开方式后，在访达中直接双击即可触发安装。", "Set \(ClickAPKApp.displayName) as the default app to start installation by double-clicking an APK, APKS or XAPK file in Finder."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(L("一键设为 .apk / .apks / .xapk 默认打开程序", "Set as Default for APK, APKS and XAPK")) {
                        viewModel.setAsDefaultAPKHandler()
                    }
                    .buttonStyle(.bordered)

                    if let status = viewModel.defaultHandlerStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Spacer()
                Button(L("完成", "Done")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 510)
    }
}
