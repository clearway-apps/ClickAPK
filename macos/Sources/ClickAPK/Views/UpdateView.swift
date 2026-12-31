import SwiftUI
import ClickAPKCore

/// Observed in both Settings and the main window. Only the main window may present an update.
struct UpdateView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @ObservedObject private var updates = AppUpdateController.shared
    @Environment(\.controlActiveState) private var activeState
    @State private var showNotes = false
    var inSettings = false

    var body: some View {
        VStack(spacing: 0) {
            if inSettings {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("ClickAPK \(AppUpdateController.version ?? "—")")
                        Spacer()
                        actions
                    }
                    if !updates.status.isEmpty {
                        status
                        if case .ready = updates.phase {
                            Text(L("回到主窗口后可运行更新。", "Return to the main window to run the update."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(6)
            } else if let release = updates.release, viewModel.canRunUpdate {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    status
                    Spacer(minLength: 0)
                    if !release.notes.isEmpty {
                        Button(L("更新说明", "Release Notes")) { showNotes = true }
                            .popover(isPresented: $showNotes) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("ClickAPK \(release.tag)").font(.headline)
                                    ScrollView {
                                        Text(verbatim: release.notes)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }.padding(16).frame(width: 355, height: 215)
                            }
                    }
                    actions
                }
                .controlSize(.small)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }
        }
        .onChange(of: viewModel.canRunUpdate) { allowed in
            if !inSettings && !allowed { updates.hidePrompt(); showNotes = false }
        }
        .task(id: shouldPrompt) {
            guard shouldPrompt else { return }
            // Let a closing sheet, incoming files and Finder open events settle.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            updates.promptIfReady()
        }
    }

    private var shouldPrompt: Bool {
        !inSettings && !showNotes && activeState == .key && updates.needsPrompt && viewModel.canRunUpdate
    }

    private var status: some View {
        Text(verbatim: updates.status)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(inSettings ? nil : 2)
            .help(updates.status)
    }

    @ViewBuilder private var actions: some View {
        switch updates.phase {
        case .checking, .downloading:
            ProgressView().controlSize(.small)
            Button(L("取消", "Cancel")) { updates.cancel() }
        case .preparing:
            ProgressView().controlSize(.small)
        case .ready:
            if updates.deferred {
                Button(L("查看更新", "Review Update")) {
                    updates.showWhenActive()
                    if inSettings { viewModel.showSettings = false }
                }
            }
        case .idle, .current:
            Button(L("检查更新", "Check for Updates")) { updates.check() }
        case .failed:
            if let page = updates.release?.releaseURL {
                Link(L("前往 GitHub", "View on GitHub"), destination: page)
            }
            Button(L("重试", "Retry")) { updates.check() }
        }
    }
}
