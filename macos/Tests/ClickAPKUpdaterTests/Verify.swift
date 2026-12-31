import CryptoKit
import Foundation

// A miniature DMG carrying copies of the test runner, never an installed application.
@main
struct Verify {
    static let fm = FileManager.default
    static let binary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    static let root = binary.deletingLastPathComponent()
    static let helper = root.appendingPathComponent("ClickAPKUpdater")
    static let image = root.appendingPathComponent("test.dmg")
    static let installed = root.appendingPathComponent("Test App.app")

    static func fixture(_ app: URL, version: String) throws {
        func copy(_ src: URL, _ dest: URL) throws {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dest)
        }
        func bundle(_ url: URL, _ id: String, _ name: String) throws {
            try copy(binary, url.appendingPathComponent("Contents/MacOS/\(name)"))
            let info = ["CFBundleIdentifier": id, "CFBundleExecutable": name, "CFBundleShortVersionString": version]
            try PropertyListEncoder().encode(info).write(to: url.appendingPathComponent("Contents/Info.plist"))
        }
        try bundle(app, "com.clickapk.installer", "ClickAPK")
        try copy(helper, app.appendingPathComponent("Contents/Helpers/ClickAPKUpdater"))
        try copy(binary, app.appendingPathComponent("Contents/Resources/adb"))
        for type in ["Preview", "Thumbnail"] {
            let name = "APK\(type)Extension"
            try bundle(app.appendingPathComponent("Contents/PlugIns/\(name).appex"),
                       "com.clickapk.installer." + type.lowercased(), name)
        }
        try Data(version.utf8).write(to: app.appendingPathComponent("version"))
    }

    static func verifyVersion(_ url: URL, _ expected: String) throws {
        let version = try String(contentsOf: url.appendingPathComponent("version"), encoding: .utf8)
        precondition(version == expected, "Unexpected version: \(version)")
    }

    // Exercise the real helper protocol with a parent in the expected bundle location.
    static func cancelUpdate() throws {
        let task = Process()
        let output = Pipe(), input = Pipe()
        task.executableURL = binary.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Helpers/ClickAPKUpdater")
        task.arguments = Array(CommandLine.arguments.dropFirst())
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        let message = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        precondition(message == "READY\n", message)
        try input.fileHandleForWriting.close()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
    }

    @MainActor
    static func main() async throws {
        if CommandLine.arguments.count == 5 { return try cancelUpdate() }
        let source = root.appendingPathComponent("Image")
        try fixture(installed, version: "1.9.0")
        try fixture(source.appendingPathComponent("ClickAPK.app"), version: "1.10.0")
        try runTool("/usr/bin/hdiutil", ["create", "-quiet", "-fs", "HFS+", "-format", "UDZO",
                                         "-nospotlight", "-srcfolder", source.path, image.path])
        let digest = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
        func prepare(_ hash: String, _ version: String = "1.10.0") throws -> UpdateTransaction {
            try UpdateTransaction(target: installed, image: image, digest: hash, version: version)
        }
        for (hash, version) in [("invalid", "1.10.0"), (digest, "1.9.0"), (digest, "1.8.0"),
                                (digest, "1.10.0-rc"), (digest, "1.10.1")] {
            guard (try? prepare(hash, version)) == nil else { fatalError("Invalid update accepted") }
            try verifyVersion(installed, "1.9.0")
        }
        try runTool(installed.appendingPathComponent("Contents/MacOS/ClickAPK").path,
                    [image.path, digest, "1.10.0", "en"])
        try verifyVersion(installed, "1.9.0")

        do {
            try await prepare(digest).install { url in
                try verifyVersion(url, "1.10.0")
                throw CancellationError()
            }
            fatalError("Launch failure was ignored")
        } catch is CancellationError {
            try verifyVersion(installed, "1.9.0")
        }
        do {
            let transaction = try prepare(digest)
            let moved = root.appendingPathComponent("Moved.app")
            try fm.moveItem(at: installed, to: moved)
            try fm.createDirectory(at: installed, withIntermediateDirectories: false)
            do {
                try await transaction.install { _ in fatalError("Replaced a different app") }
                fatalError("Target mismatch ignored")
            } catch is UpdateError { }
            try fm.removeItem(at: installed)
            try fm.moveItem(at: moved, to: installed)
        }
        try await prepare(digest).install { try verifyVersion($0, "1.10.0") }
        try verifyVersion(installed, "1.10.0")
        let remaining = try fm.contentsOfDirectory(atPath: root.path)
        precondition(!remaining.contains { $0.hasPrefix(".clickapk-update-") }, "Leaked staging directory")
        try fm.removeItem(at: installed)
        try fixture(installed, version: "1.9.0")
        do {
            try await prepare(digest).install { _ in throw UpdateTransaction.UnconfirmedLaunch() }
            fatalError("Missing acknowledgement ignored")
        } catch is UpdateError {
            try verifyVersion(installed, "1.10.0")
            let work = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.hasPrefix(".clickapk-update-") }!
            try verifyVersion(work.appendingPathComponent("ClickAPK.app"), "1.9.0")
        }
        print("PASS macOS DMG validation, cancellation, target changes, swap and rollback")
    }
}
