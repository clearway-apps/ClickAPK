import SwiftUI
import AppKit
import ClickAPKCore

struct HistoryView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @Environment(\.dismiss) private var dismiss

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(L("安装历史（最近 \(viewModel.history.count) 条）", "Install History (\(viewModel.history.count))"), systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                Spacer()
                if !viewModel.history.isEmpty {
                    Button(L("清空", "Clear")) {
                        viewModel.clearHistory()
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Button(L("完成", "Done")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if viewModel.history.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text(L("暂无安装记录", "No installation history"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.history) { entry in
                            historyRow(entry)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(width: 560, height: 420)
    }

    private func historyRow(_ entry: InstallHistoryEntry) -> some View {
        let fileExists = FileManager.default.fileExists(atPath: entry.filePath)

        return HStack(spacing: 10) {
            Image(systemName: outcomeIcon(entry.outcome))
                .font(.system(size: 16))
                .foregroundStyle(outcomeColor(entry.outcome))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.displayTitle)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let ver = entry.versionName, !ver.isEmpty {
                        Text("v\(ver)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if entry.packageKind != .apk {
                        Text(entry.packageKind.badgeLabel)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Text(entry.deviceName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(entry.outcome.localizedLabel)
                        .fixedSize()
                        .font(.caption)
                        .foregroundStyle(outcomeColor(entry.outcome))
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(Self.dateFormatter.string(from: entry.timestamp))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if entry.outcome == .failed {
                    Text(entry.detail)
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.85))
                        .lineLimit(2)
                }
            }

            Spacer()

            HStack(spacing: 6) {
                if fileExists {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.filePath)])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(L("在访达中显示", "Show in Finder"))

                    Button(L("再装", "Reinstall")) {
                        viewModel.reinstallFromHistory(entry)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Text(L("文件已移除", "File missing"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        )
    }

    private func outcomeIcon(_ outcome: HistoryOutcome) -> String {
        switch outcome {
        case .installed, .reinstalled: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "minus.circle.fill"
        }
    }

    private func outcomeColor(_ outcome: HistoryOutcome) -> Color {
        switch outcome {
        case .installed, .reinstalled: return .green
        case .failed: return .red
        case .cancelled: return .orange
        }
    }
}
