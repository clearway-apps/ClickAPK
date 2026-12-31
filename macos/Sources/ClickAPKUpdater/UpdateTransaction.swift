import Foundation
import CryptoKit

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ chinese: String, _ english: String) {
        errorDescription = CommandLine.arguments.last == "zh-Hans" ? chinese : english
    }

    static let invalid = UpdateError("更新包无效或与当前应用不匹配。", "The update does not match this installation.")
    static let changed = UpdateError("应用已被移动或更改，请重新检查更新。", "The app changed. Check for updates again.")
}

func runTool(_ path: String, _ arguments: [String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    // Never let hdiutil consume the install decision or hold the parent's pipe open.
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        throw UpdateError("无法处理磁盘映像，请重试。", "Could not process the disk image. Please try again.")
    }
}

private struct DirectoryID: Equatable {
    let device: dev_t
    let inode: ino_t

    init(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw UpdateError.changed }
        device = info.st_dev
        inode = info.st_ino
    }
}

/// The current app stays runnable throughout preparation. After the one atomic
/// exchange the same staging path holds the rollback copy until launch succeeds.
final class UpdateTransaction {
    struct UnconfirmedLaunch: Error {}
    private let target: URL
    private let original: DirectoryID
    private let work: URL
    private let staged: URL
    private let candidate: DirectoryID
    private var keepBackup = false
    var restored: Bool { (try? DirectoryID(target)) == original }

    init(target: URL, image: URL, digest: String, version: String) throws {
        self.target = target
        original = try DirectoryID(target)
        let previous = try Self.bundleVersion(target, id: "com.clickapk.installer", executable: "ClickAPK")
        guard try Self.number(previous).lexicographicallyPrecedes(Self.number(version)) else { throw UpdateError.invalid }
        let fm = FileManager.default
        work = target.deletingLastPathComponent().appendingPathComponent(".clickapk-update-" + UUID().uuidString)
        staged = work.appendingPathComponent("ClickAPK.app")
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            throw UpdateError("请先将 ClickAPK 移到可写的应用程序目录。", "Move ClickAPK to a writable Applications folder first.")
        }
        do {
            try Self.extract(image, digest: digest, version: version, into: staged)
            candidate = try DirectoryID(staged)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    deinit {
        if !keepBackup { try? FileManager.default.removeItem(at: work) }
    }

    private static func number(_ version: String) throws -> [Int] {
        let result = try version.split(separator: ".", omittingEmptySubsequences: false).map { part in
            guard let n = Int(part), n >= 0, String(n) == part else { throw UpdateError.invalid }
            return n
        }
        guard result.count == 3 else { throw UpdateError.invalid }
        return result
    }

    private static func bundleVersion(_ url: URL, id: String, executable: String) throws -> String {
        let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == id,
              info["CFBundleExecutable"] as? String == executable,
              let version = info["CFBundleShortVersionString"] as? String else { throw UpdateError.invalid }
        return version
    }

    private static func checkExecutable(_ url: URL) throws {
        #if arch(arm64)
        let arch = NSBundleExecutableArchitectureARM64
        #else
        let arch = NSBundleExecutableArchitectureX86_64
        #endif
        guard FileManager.default.isExecutableFile(atPath: url.path),
              let architectures = CFBundleCopyExecutableArchitecturesForURL(url as CFURL) as? [Int],
              architectures.contains(arch) else { throw UpdateError.invalid }
    }

    private static func validate(_ app: URL, version: String) throws {
        _ = try DirectoryID(app)
        // These DMGs ship self-contained bundles. Reject links (including the
        // image's sibling Applications shortcut), devices and oversized content.
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var failed = false
        guard let entries = FileManager.default.enumerator(at: app, includingPropertiesForKeys: Array(keys),
                  errorHandler: { _, _ in failed = true; return false }) else { throw UpdateError.invalid }
        var remaining = 512 * 1024 * 1024
        for (index, entry) in entries.enumerated() {
            guard index < 8192, let item = entry as? URL else { throw UpdateError.invalid }
            let values = try item.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true,
                  (values.fileSize ?? 0) <= remaining else { throw UpdateError.invalid }
            remaining -= values.fileSize ?? 0
        }
        guard !failed,
              try bundleVersion(app, id: "com.clickapk.installer", executable: "ClickAPK") == version else {
            throw UpdateError.invalid
        }
        try checkExecutable(app.appendingPathComponent("Contents/MacOS/ClickAPK"))
        try checkExecutable(app.appendingPathComponent("Contents/Helpers/ClickAPKUpdater"))
        try checkExecutable(app.appendingPathComponent("Contents/Resources/adb"))
        for suffix in ["Preview", "Thumbnail"] {
            let name = "APK\(suffix)Extension"
            let ext = app.appendingPathComponent("Contents/PlugIns/\(name).appex")
            let id = "com.clickapk.installer." + suffix.lowercased()
            guard try bundleVersion(ext, id: id, executable: name) == version else { throw UpdateError.invalid }
            try checkExecutable(ext.appendingPathComponent("Contents/MacOS/\(name)"))
        }
    }

    private static func extract(_ image: URL, digest: String, version: String, into staged: URL) throws {
        let fm = FileManager.default
        var file = stat()
        guard lstat(image.path, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
              file.st_size > 0, file.st_size <= 256 * 1024 * 1024 else { throw UpdateError.invalid }
        // Hash and mount the same private copy. Keep quarantine attributes intact.
        let copy = staged.deletingLastPathComponent().appendingPathComponent("update.dmg")
        try fm.copyItem(at: image, to: copy)
        guard lstat(copy.path, &file) == 0, file.st_mode & S_IFMT == S_IFREG else { throw UpdateError.invalid }
        let hash = SHA256.hash(data: try Data(contentsOf: copy, options: .mappedIfSafe))
        guard hash.map({ String(format: "%02x", $0) }).joined() == digest else { throw UpdateError.invalid }
        let mount = fm.temporaryDirectory.appendingPathComponent("clickapk-mount-" + UUID().uuidString)
        try fm.createDirectory(at: mount, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        // Never recursively remove a mount point, even if detach fails.
        defer { rmdir(mount.path) }
        try runTool("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen",
                                        "-mountpoint", mount.path, copy.path])
        let source = mount.appendingPathComponent("ClickAPK.app")
        let detach = ["detach", "-quiet", mount.path]
        do {
            try validate(source, version: version)
            try fm.copyItem(at: source, to: staged)
        } catch {
            try? runTool("/usr/bin/hdiutil", detach)
            throw error
        }
        try runTool("/usr/bin/hdiutil", detach)
        try validate(staged, version: version)
        try fm.removeItem(at: copy)
    }

    private func exchange() throws {
        if renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    @MainActor
    func install(launch: (URL) async throws -> Void) async throws {
        guard try DirectoryID(target) == original, try DirectoryID(staged) == candidate else {
            throw UpdateError.changed
        }
        try exchange()
        keepBackup = true
        do {
            guard try DirectoryID(staged) == original, try DirectoryID(target) == candidate else { throw UpdateError.changed }
            try await launch(target)
        } catch is UnconfirmedLaunch {
            // A lost acknowledgement is not proof of a failed launch. This app
            // may already be installing an APK. Keep both bundles in place.
            throw UpdateError("新版仍在运行，但没有确认启动。请先退出新版，再按需从以下位置恢复旧版：\n\(staged.path)",
                              "The new app is running but did not confirm startup. Quit it before restoring the previous version from\n\(staged.path)")
        } catch {
            guard (try? DirectoryID(staged)) == original, (try? DirectoryID(target)) == candidate,
                  (try? exchange()) != nil else {
                throw UpdateError("无法自动回退，请保留备份目录 \(work.path)", "Could not roll back. Keep the backup at \(work.path)")
            }
            keepBackup = false
            throw error
        }
        keepBackup = false
    }
}
