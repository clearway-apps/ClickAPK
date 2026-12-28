import SwiftUI

struct WirelessADBView: View {
    @ObservedObject var viewModel: InstallerViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var connectAddress: String = ""
    @State private var showPairingSection: Bool = false
    @State private var pairAddress: String = ""
    @State private var pairCode: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("无线 ADB 连接", systemImage: "wifi")
                    .font(.headline)
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }

            GroupBox("快速连接设备（adb connect）") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("例如 192.168.1.25:5555（不填端口默认 5555）", text: $connectAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit {
                                viewModel.connectWireless(address: connectAddress)
                            }
                        Button("连接") {
                            viewModel.connectWireless(address: connectAddress)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(connectAddress.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.isWirelessBusy)
                    }

                    if let status = viewModel.wirelessStatusMessage {
                        HStack(spacing: 6) {
                            if viewModel.isWirelessBusy {
                                ProgressView().controlSize(.mini)
                            }
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(6)
            }

            if !viewModel.recentWirelessEndpoints.isEmpty {
                GroupBox("最近连接") {
                    VStack(spacing: 6) {
                        ForEach(viewModel.recentWirelessEndpoints, id: \.self) { endpoint in
                            let isConnected = viewModel.readyDevices.contains { $0.serial == endpoint }
                            HStack {
                                Circle()
                                    .fill(isConnected ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(endpoint)
                                    .font(.system(.caption, design: .monospaced))
                                Spacer()
                                if isConnected {
                                    Button("断开") {
                                        viewModel.disconnectWireless(address: endpoint)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                } else {
                                    Button("连接") {
                                        connectAddress = endpoint
                                        viewModel.connectWireless(address: endpoint)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                Button {
                                    viewModel.removeRecentWirelessEndpoint(endpoint)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(6)
                }
            }

            DisclosureGroup("Android 11+ 无线调试首次配对（adb pair）", isExpanded: $showPairingSection) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("在手机「开发者选项 → 无线调试 → 使用配对码配对设备」中查看配对地址和 6 位配对码，配对后再使用上方端口连接。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("IP:配对端口", text: $pairAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        TextField("6 位配对码", text: $pairCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 110)
                        Button("配对") {
                            viewModel.pairWireless(address: pairAddress, code: pairCode)
                        }
                        .buttonStyle(.bordered)
                        .disabled(pairAddress.isEmpty || pairCode.isEmpty || viewModel.isWirelessBusy)
                    }
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
        }
        .padding(18)
        .frame(width: 460)
    }
}
