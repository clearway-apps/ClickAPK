import Foundation

public enum DeviceConnectionState: String, Equatable, Hashable, Sendable {
    case device
    case unauthorized
    case offline
    case recovery
    case sideload
    case unknown

    public init(rawState: String) {
        self = DeviceConnectionState(rawValue: rawState.lowercased()) ?? .unknown
    }

    public var isReady: Bool {
        self == .device
    }

    public var localizedLabel: String {
        switch self {
        case .device: return L("已连接", "Connected")
        case .unauthorized: return L("未授权（请在手机上确认 USB 调试）", "Unauthorized (approve USB debugging on the device)")
        case .offline: return L("离线", "Offline")
        case .recovery: return L("Recovery 模式", "Recovery mode")
        case .sideload: return L("Sideload 模式", "Sideload mode")
        case .unknown: return L("未知状态", "Unknown")
        }
    }
}

public struct InstalledAppVersion: Equatable, Hashable, Sendable {
    public let versionName: String?
    public let versionCode: Int64?

    public init(versionName: String?, versionCode: Int64?) {
        self.versionName = versionName
        self.versionCode = versionCode
    }
}

public enum VersionComparisonBadge: Equatable, Sendable {
    case freshInstall
    case upgrade(from: String, to: String)
    case downgrade(from: String, to: String)
    case sameVersion(version: String)
    case installedUnknownVersion

    public var label: String {
        switch self {
        case .freshInstall:
            return L("全新安装", "New install")
        case .upgrade(let from, let to):
            return L("升级 \(from) → \(to)", "Upgrade \(from) → \(to)")
        case .downgrade(let from, let to):
            return L("降级 \(from) → \(to)", "Downgrade \(from) → \(to)")
        case .sameVersion(let version):
            return L("同版本覆盖 \(version)", "Reinstall \(version)")
        case .installedUnknownVersion:
            return L("覆盖已安装版本", "Replace installed version")
        }
    }
}

public struct AndroidDevice: Identifiable, Equatable, Hashable, Sendable {
    public let serial: String
    public let state: DeviceConnectionState
    public let model: String?
    public let product: String?
    public let deviceCode: String?
    public let transportId: String?
    public var androidVersion: String?
    public var marketName: String?

    public init(
        serial: String,
        state: DeviceConnectionState,
        model: String? = nil,
        product: String? = nil,
        deviceCode: String? = nil,
        transportId: String? = nil,
        androidVersion: String? = nil,
        marketName: String? = nil
    ) {
        self.serial = serial
        self.state = state
        self.model = model
        self.product = product
        self.deviceCode = deviceCode
        self.transportId = transportId
        self.androidVersion = androidVersion
        self.marketName = marketName
    }

    public var id: String { serial }

    public var isEmulator: Bool {
        serial.hasPrefix("emulator-")
    }

    public var isNetworkDevice: Bool {
        serial.contains(":")
    }

    public var displayName: String {
        if let marketName = marketName, !marketName.isEmpty {
            return marketName
        }
        if let model = model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        if let product = product, !product.isEmpty {
            return product
        }
        return serial
    }

    public var subtitle: String {
        var parts: [String] = [serial]
        if let androidVersion = androidVersion, !androidVersion.isEmpty {
            parts.append("Android \(androidVersion)")
        }
        if isEmulator {
            parts.append(L("模拟器", "Emulator"))
        } else if isNetworkDevice {
            parts.append(L("无线调试", "Wireless debugging"))
        } else {
            parts.append("USB")
        }
        return parts.joined(separator: " · ")
    }
}

public enum PackageKind: String, Equatable, Codable, Sendable {
    case apk
    case apks
    case xapk
    case splitAPKs

    public var badgeLabel: String {
        switch self {
        case .apk: return "APK"
        case .apks: return "APKS"
        case .xapk: return "XAPK"
        case .splitAPKs: return "Split APK"
        }
    }
}

public struct FileStamp: Equatable, Sendable {
    public let size: Int64
    public let modificationDate: Date?

    public init(size: Int64, modificationDate: Date?) {
        self.size = size
        self.modificationDate = modificationDate
    }

    public static func capture(for url: URL) -> FileStamp? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return nil
        }
        return FileStamp(size: size, modificationDate: attrs[.modificationDate] as? Date)
    }
}

public struct APKInfo: Equatable, Sendable {
    public let fileURL: URL
    public let additionalSplitURLs: [URL]
    public let kind: PackageKind
    public let fileName: String
    public let fileSizeBytes: Int64
    public let fileStamp: FileStamp?
    public let packageName: String?
    public let versionName: String?
    public let versionCode: String?
    private let fallbackLabel: String?
    let localizedLabels: [AppLanguage: String]
    public var appLabel: String? {
        guard !localizedLabels.isEmpty else { return fallbackLabel }
        return localizedLabels[AppLanguage.isChinese ? .simplifiedChinese : .english] ?? fallbackLabel
    }
    public let minSdkVersion: String?
    public let targetSdkVersion: String?
    public let iconData: Data?
    public let splitCount: Int

    public init(
        fileURL: URL,
        additionalSplitURLs: [URL] = [],
        kind: PackageKind = .apk,
        fileName: String,
        fileSizeBytes: Int64,
        fileStamp: FileStamp? = nil,
        packageName: String? = nil,
        versionName: String? = nil,
        versionCode: String? = nil,
        appLabel: String? = nil,
        localizedLabels: [AppLanguage: String] = [:],
        minSdkVersion: String? = nil,
        targetSdkVersion: String? = nil,
        iconData: Data? = nil,
        splitCount: Int = 1
    ) {
        self.fileURL = fileURL
        self.additionalSplitURLs = additionalSplitURLs
        self.kind = kind
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.fileStamp = fileStamp
        self.packageName = packageName
        self.versionName = versionName
        self.versionCode = versionCode
        self.fallbackLabel = appLabel
        self.localizedLabels = localizedLabels
        self.minSdkVersion = minSdkVersion
        self.targetSdkVersion = targetSdkVersion
        self.iconData = iconData
        self.splitCount = splitCount
    }

    public var formattedSize: String {
        fileSizeBytes.formatted(.byteCount(style: .file, allowedUnits: [.kb, .mb, .gb]).locale(AppLanguage.locale))
    }

    public var displayTitle: String {
        if let appLabel = appLabel, !appLabel.isEmpty {
            return appLabel
        }
        if kind == .splitAPKs {
            return L("\(fileName) 等 \(splitCount) 个分包", "\(fileName) · \(splitCount) split APKs")
        }
        return fileName
    }

    public var numericVersionCode: Int64? {
        versionCode.flatMap { Int64($0) }
    }

    public func compare(with installed: InstalledAppVersion?) -> VersionComparisonBadge {
        guard let installed = installed else {
            return .freshInstall
        }
        let targetDisplay = versionName ?? versionCode.map { "(\($0))" } ?? "?"
        let currentDisplay = installed.versionName ?? installed.versionCode.map { "(\($0))" } ?? "?"

        if let newCode = numericVersionCode, let oldCode = installed.versionCode {
            if newCode > oldCode {
                return .upgrade(from: currentDisplay, to: targetDisplay)
            } else if newCode < oldCode {
                return .downgrade(from: currentDisplay, to: targetDisplay)
            } else {
                return .sameVersion(version: targetDisplay)
            }
        }
        if let newName = versionName, let oldName = installed.versionName {
            if newName == oldName {
                return .sameVersion(version: newName)
            }
            let cmp = newName.compare(oldName, options: .numeric)
            if cmp == .orderedDescending {
                return .upgrade(from: oldName, to: newName)
            } else if cmp == .orderedAscending {
                return .downgrade(from: oldName, to: newName)
            }
        }
        return .installedUnknownVersion
    }
}

public struct InstallOptions: Equatable, Sendable {
    public var replaceExisting: Bool
    public var allowDowngrade: Bool
    public var allowTestPackages: Bool
    public var grantRuntimePermissions: Bool

    public init(
        replaceExisting: Bool = true,
        allowDowngrade: Bool = true,
        allowTestPackages: Bool = true,
        grantRuntimePermissions: Bool = false
    ) {
        self.replaceExisting = replaceExisting
        self.allowDowngrade = allowDowngrade
        self.allowTestPackages = allowTestPackages
        self.grantRuntimePermissions = grantRuntimePermissions
    }

    public static let defaultOptions = InstallOptions()

    public var adbFlags: [String] {
        var flags: [String] = []
        if replaceExisting { flags.append("-r") }
        if allowDowngrade { flags.append("-d") }
        if allowTestPackages { flags.append("-t") }
        if grantRuntimePermissions { flags.append("-g") }
        return flags
    }
}

public enum RecoverableConflictCode: String, Equatable, Sendable {
    case updateIncompatible = "INSTALL_FAILED_UPDATE_INCOMPATIBLE"
    case sharedUserIncompatible = "INSTALL_FAILED_SHARED_USER_INCOMPATIBLE"
    case versionDowngrade = "INSTALL_FAILED_VERSION_DOWNGRADE"
    case replaceCouldntDelete = "INSTALL_FAILED_REPLACE_COULDNT_DELETE"
    case alreadyExists = "INSTALL_FAILED_ALREADY_EXISTS"
    case duplicatePackage = "INSTALL_FAILED_DUPLICATE_PACKAGE"
    case permissionModelDowngrade = "INSTALL_FAILED_PERMISSION_MODEL_DOWNGRADE"
    case sandboxVersionDowngrade = "INSTALL_FAILED_SANDBOX_VERSION_DOWNGRADE"
    case uidChanged = "INSTALL_FAILED_UID_CHANGED"

    public var localizedReason: String {
        switch self {
        case .updateIncompatible:
            return L("应用签名或更新信息不兼容，无法直接覆盖", "The signatures or update metadata are incompatible.")
        case .sharedUserIncompatible:
            return L("共享用户签名不兼容，无法直接覆盖", "The shared user signatures are incompatible.")
        case .versionDowngrade:
            return L("新安装包版本低于设备上已安装版本，系统阻止直接降级", "Android blocked the downgrade because a newer version is installed.")
        case .replaceCouldntDelete:
            return L("系统无法直接替换旧应用", "Android could not replace the existing app.")
        case .alreadyExists, .duplicatePackage:
            return L("设备上已存在同名应用，无法直接覆盖", "An app with this package name is already installed and cannot be replaced.")
        case .permissionModelDowngrade:
            return L("新旧版本的权限模型不兼容", "The two versions use incompatible permission models.")
        case .sandboxVersionDowngrade:
            return L("新版本使用了更低的沙箱版本", "The new app targets an older sandbox version.")
        case .uidChanged:
            return L("应用的用户标识 (UID) 已变更", "The app’s user ID (UID) changed.")
        }
    }

    public var dialogTitle: String {
        switch self {
        case .updateIncompatible, .sharedUserIncompatible:
            return L("检测到应用签名冲突", "App signature conflict")
        case .versionDowngrade:
            return L("系统阻止直接降级安装", "Downgrade blocked")
        default:
            return L("无法直接覆盖已有应用", "Cannot replace the installed app")
        }
    }
}

public enum InstallFailureKind: Equatable, Sendable {
    case recoverableConflict(code: RecoverableConflictCode, packageName: String?)
    case testOnly
    case insufficientStorage
    case incompatibleABI
    case userCancelled
    case timedOut
    case cancelledByMac
    case adbNotFound
    case generic(String)
}

public enum DeviceTaskStatus: Equatable, Sendable {
    case queued
    case installing(detail: String)
    case verifyingUninstall
    case awaitingConflictConfirmation(code: RecoverableConflictCode, packageName: String, androidUser: String)
    case uninstalling(packageName: String, androidUser: String)
    case succeeded(detail: String, wasReinstall: Bool)
    case failed(kind: InstallFailureKind, message: String)

    public var isFinished: Bool {
        switch self {
        case .succeeded, .failed:
            return true
        default:
            return false
        }
    }

    public var isRunning: Bool {
        switch self {
        case .queued, .installing, .verifyingUninstall, .uninstalling:
            return true
        default:
            return false
        }
    }
}

public struct DeviceInstallTask: Identifiable, Equatable, Sendable {
    public let device: AndroidDevice
    public var androidUser: String?
    public var status: DeviceTaskStatus
    public var rawLog: String
    public var startedAt: Date
    public var finishedAt: Date?

    public init(
        device: AndroidDevice,
        status: DeviceTaskStatus,
        rawLog: String = "",
        startedAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.device = device
        self.status = status
        self.rawLog = rawLog
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public var id: String { device.serial }
}

public enum HistoryOutcome: String, Codable, Equatable, Sendable {
    case installed
    case reinstalled
    case failed
    case cancelled

    public var localizedLabel: String {
        switch self {
        case .installed: return L("安装成功", "Installed")
        case .reinstalled: return L("卸载重装成功", "Reinstalled")
        case .failed: return L("安装失败", "Installation failed")
        case .cancelled: return L("已取消", "Canceled")
        }
    }
}

public struct InstallHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let filePath: String
    public let fileName: String
    public let appLabel: String?
    public let packageName: String?
    public let versionName: String?
    public let packageKind: PackageKind
    public let deviceName: String
    public let deviceSerial: String
    public let outcome: HistoryOutcome
    public let detail: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        filePath: String,
        fileName: String,
        appLabel: String?,
        packageName: String?,
        versionName: String?,
        packageKind: PackageKind = .apk,
        deviceName: String,
        deviceSerial: String,
        outcome: HistoryOutcome,
        detail: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.filePath = filePath
        self.fileName = fileName
        self.appLabel = appLabel
        self.packageName = packageName
        self.versionName = versionName
        self.packageKind = packageKind
        self.deviceName = deviceName
        self.deviceSerial = deviceSerial
        self.outcome = outcome
        self.detail = detail
    }

    public var displayTitle: String {
        if let appLabel = appLabel, !appLabel.isEmpty {
            return appLabel
        }
        return fileName
    }
}

public enum ADBSourceKind: Equatable, Sendable {
    case custom(String)
    case system(String)
    case bundled(String)

    public var path: String {
        switch self {
        case .custom(let p), .system(let p), .bundled(let p):
            return p
        }
    }

    public var badgeText: String {
        switch self {
        case .custom: return L("自定义 ADB", "Custom ADB")
        case .system: return L("系统 ADB", "System ADB")
        case .bundled: return L("内置 ADB", "Bundled ADB")
        }
    }
}
