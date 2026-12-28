import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(ClickAPKApp.displayName) 设置")
                .font(.title3.weight(.semibold))

            GroupBox("安装参数与交互体验") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("覆盖安装已有应用 (-r)", isOn: $viewModel.replaceExisting)
                    Toggle("允许保留数据降级安装 (-d)", isOn: $viewModel.allowDowngrade)
                    Toggle("允许安装测试包 (-t)", isOn: $viewModel.allowTestPackages)
                    Toggle("安装时自动授予运行时权限 (-g)", isOn: $viewModel.grantRuntimePermissions)
                    Divider()
                    Toggle("安装成功后自动在手机上启动该应用", isOn: $viewModel.autoLaunchAfterInstall)
                    Toggle("安装完成后发送 macOS 系统通知", isOn: $viewModel.enableNotifications)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("ADB 工具配置") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("留空以自动检测系统 ADB（无 SDK 时自动用内置 ADB）", text: $viewModel.customADBPath)
                            .textFieldStyle(.roundedBorder)
                        Button("浏览...") {
                            viewModel.pickCustomADBFromDialog()
                        }
                        if !viewModel.customADBPath.isEmpty {
                            Button("重置") {
                                viewModel.customADBPath = ""
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    if viewModel.hasBundledADB {
                        Toggle("优先使用应用内置的 ADB（而非系统 Android SDK）", isOn: $viewModel.preferBundledADB)
                            .font(.caption)
                            .disabled(!viewModel.customADBPath.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.resolvedADBSource != nil ? Color.green : Color.red)
                            .frame(width: 7, height: 7)
                        if let source = viewModel.resolvedADBSource {
                            Text(source.badgeText)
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
                            Text("未检测到可用 ADB")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("系统文件关联") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("将 \(ClickAPKApp.displayName) 设为 .apk / .apks / .xapk 默认打开方式后，在访达中直接双击即可触发安装。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("一键设为 .apk / .apks / .xapk 默认打开程序") {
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
                Button("完成") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
