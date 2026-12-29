import SwiftUI
import ClickAPKCore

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
                Label(L("无线 ADB 连接", "Wireless ADB"), systemImage: "wifi")
                    .font(.headline)
                Spacer()
                Button(L("完成", "Done")) {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }

            GroupBox(L("快速连接设备（adb connect）", "Connect to a Device (adb connect)")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(L("例如 192.168.1.25:5555（不填端口默认 5555）", "192.168.1.25:5555 (default port 5555)"), text: $connectAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit {
                                viewModel.connectWireless(address: connectAddress)
                            }
                        Button(L("连接", "Connect")) {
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
                GroupBox(L("最近连接", "Recent Connections")) {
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
                                    Button(L("断开", "Disconnect")) {
                                        viewModel.disconnectWireless(address: endpoint)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                } else {
                                    Button(L("连接", "Connect")) {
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
                                .help(L("从最近连接中移除", "Remove from Recent Connections"))
                            }
                        }
                    }
                    .padding(6)
                }
            }

            DisclosureGroup(L("Android 11+ 无线调试首次配对（adb pair）", "Pair a Device on Android 11 or Later (adb pair)"), isExpanded: $showPairingSection) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("在手机「开发者选项 → 无线调试 → 使用配对码配对设备」中查看配对地址和 6 位配对码，配对后再使用上方端口连接。", "On your device, go to Developer options → Wireless debugging → Pair device with pairing code. Enter the pairing address and six-digit code below. Then use the connection port shown on the Wireless debugging screen to connect above."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        TextField(L("IP:配对端口", "IP:pairing port"), text: $pairAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        TextField(L("6 位配对码", "6-digit code"), text: $pairCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 110)
                        Button(L("配对", "Pair")) {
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
        .frame(width: 490)
    }
}
