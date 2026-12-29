import AppKit
import QuickLookUI
import SwiftUI
#if canImport(ClickAPKCore)
import ClickAPKCore
#endif

@objc(APKPreviewViewController)
public final class APKPreviewViewController: NSViewController, QLPreviewingController {
    public override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 360))
    }

    public func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        AppLanguage.refreshForPreview()
        // Quick Look calls on the main thread. Read and close the archive before showing the view.
        DispatchQueue.global(qos: .userInitiated).async {
            let package = APKParser.parseForPreview(url: url, iconPixelSize: 256)
            let size = FileStamp.capture(for: url)?.size
            DispatchQueue.main.async {
                let content = PackagePreview(package: package, fileName: url.lastPathComponent, fileSize: size)
                let host = NSHostingView(rootView: content.environment(\.locale, AppLanguage.locale))
                let bounds = self.view.bounds
                host.sizingOptions = []
                host.frame = bounds
                host.autoresizingMask = [.width, .height]
                self.view.subviews = [host]
                self.preferredContentSize = NSSize(width: 540, height: content.preferredHeight)
                handler(nil)
            }
        }
    }
}

private struct PackagePreview: View {
    @Environment(\.colorScheme) private var colorScheme
    let package: APKParser.ThumbnailPayload
    let fileName: String
    let fileSize: Int64?

    private var hasMetadata: Bool {
        package.packageName != nil || package.appLabel != nil ||
        package.versionName != nil || package.versionCode != nil
    }

    private var fields: [(label: String, value: String?)] {
        var rows: [(String, String?)] = [
            (L("包名", "Package name"), package.packageName),
            (L("版本号", "Version"), package.versionName),
            (L("版本代码", "Version code"), package.versionCode)
        ]
        if let min = package.minSdkVersion { rows.append((L("最低 SDK", "Minimum SDK"), "API \(min)")) }
        if let target = package.targetSdkVersion { rows.append((L("目标 SDK", "Target SDK"), "API \(target)")) }
        return rows
    }

    var preferredHeight: CGFloat {
        hasMetadata ? 166 + CGFloat(fields.count) * 40 : 228
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if geometry.size.width < 380 || geometry.size.height < 210 {
                        compactPreview
                    } else {
                        fullPreview
                    }
                }
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var fullPreview: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 18) {
                icon.frame(width: 86, height: 86)
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: package.appLabel ?? fileName)
                        .font(.system(size: 25, weight: .semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    fileDetails
                }
            }

            if hasMetadata {
                metadata
            } else {
                Label(L("无法读取应用信息，安装包可能不完整或格式不受支持。",
                        "Unable to read app details. The package may be incomplete or unsupported."),
                      systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(26)
        .frame(maxWidth: 620, alignment: .leading)
    }

    // Finder's column view embeds the same extension in a small, almost square pane.
    private var compactPreview: some View {
        VStack(spacing: 5) {
            icon.frame(width: 76, height: 76).padding(.bottom, 4)
            Text(verbatim: package.appLabel ?? fileName)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let id = package.packageName {
                Text(verbatim: id)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            if let version = package.versionName ?? package.versionCode {
                let code = package.versionName == nil ? nil : package.versionCode
                Text(verbatim: version + (code.map { " (\($0))" } ?? ""))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            } else if !hasMetadata {
                Text(L("无法读取应用信息", "App details unavailable")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.85)
        .padding(12)
    }

    @ViewBuilder private var icon: some View {
        if let image = package.iconImage {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
        } else if let url = Bundle(for: APKPreviewViewController.self)
            .url(forResource: package.kind.badgeLabel, withExtension: "png"),
                  let fallback = NSImage(contentsOf: url) {
            Image(nsImage: fallback).resizable().scaledToFit()
        } else {
            Image(systemName: "shippingbox").font(.system(size: 48)).foregroundStyle(.secondary)
        }
    }

    private var fileDetails: some View {
        HStack(spacing: 10) {
            Text(verbatim: package.kind.badgeLabel)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(colorScheme == .dark ? Color.green : Color(red: 0.03, green: 0.46, blue: 0.25))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            if let fileSize {
                Text(verbatim: fileSize.formatted(.byteCount(style: .file).locale(AppLanguage.locale)))
            }
            if package.splitCount > 1 {
                Text(L("·  \(package.splitCount) 个分包", "·  \(package.splitCount) splits"))
            }
        }
        .foregroundStyle(.secondary)
        .font(.system(size: 14))
    }

    private var metadata: some View {
        let rows = fields
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                if index > 0 { Divider() }
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(verbatim: row.label)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Text(verbatim: row.value ?? "—")
                        .font(.system(size: 14, weight: .medium, design: index == 0 ? .monospaced : .default))
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 9)
                .frame(minHeight: 39)
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.08)))
    }
}
