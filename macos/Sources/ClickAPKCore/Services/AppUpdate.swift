import Foundation
import CryptoKit

/// The stable release is shared with Windows. This client downloads only its own DMG.
public struct AppUpdate: Equatable, Sendable {
    public let tag: String
    public let notes: String
    public let publishedAt: Date?
    public let releaseURL: URL
    private let assets: [Asset]

    public var version: String { String(tag.dropFirst()) }

    #if arch(arm64)
    static let architecture = "arm64"
    #elseif arch(x86_64)
    static let architecture = "x86_64"
    #endif
    public var imageName: String { "ClickAPK-\(version)-macos-\(Self.architecture).dmg" }
    public var imageSize: Int? { assets.first { $0.name == imageName }?.size }

    /// A Markdown heading and a blank line otherwise consume the entire two-line banner.
    public var summary: String {
        for line in notes.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return String(trimmed.dropFirst(2))
            }
            return trimmed
        }
        return notes
    }

    private static let repository = "clearway-apps/ClickAPK"
    private static let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private static let sums = "SHA256SUMS"

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
        let publishedAt: Date?
        let assets: [Asset]?
    }

    private struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let state: String
        let size: Int
        let digest: String?

        func verify(_ sha256: String) throws {
            if let digest, digest != "sha256:" + sha256 { throw UpdateError.badChecksum }
        }
    }

    /// Only plain X.Y.Z versions participate. A suffix or path is never part of a release URL.
    private static func components(_ string: Substring) -> [Int]? {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard part.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(part), String(number) == part else { return nil }
            numbers.append(number)
        }
        return numbers
    }

    /// A successful check with no newer version returns nil. Network and format errors throw.
    public static func check(currentVersion: String) async throws -> AppUpdate? {
        try await check(currentVersion: currentVersion) { request in
            try await ReleaseHTTP().read(request, limit: 2 * 1024 * 1024)
        }
    }

    public static func check(
        currentVersion: String,
        fetch: (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> AppUpdate? {
        guard let local = components(currentVersion[...]) else { throw UpdateError.invalidRelease }
        var request = URLRequest(url: latest, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ClickAPK", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        try Task.checkCancellation()

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == latest,
              let release = try? decoder.decode(Release.self, from: data), !release.draft, !release.prerelease,
              release.tagName.hasPrefix("v"), let remote = components(release.tagName.dropFirst()),
              let page = URL(string: "https://github.com/\(repository)/releases/tag/\(release.tagName)")
        else { throw UpdateError.invalidRelease }
        guard local.lexicographicallyPrecedes(remote) else { return nil }

        let notes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AppUpdate(tag: release.tagName, notes: notes, publishedAt: release.publishedAt,
                         releaseURL: page, assets: release.assets ?? [])
    }

    /// Build URLs locally. Never follow html_url, browser_download_url or links in the release notes.
    private func asset(_ name: String, limit: Int) throws -> (URLRequest, Asset) {
        let matches = assets.filter { $0.name == name }
        guard matches.count == 1, let item = matches.first, item.state == "uploaded",
              (1...limit).contains(item.size),
              let url = URL(string: "https://github.com/\(Self.repository)/releases/download/\(tag)/\(name)")
        else { throw UpdateError.unavailable }
        var request = URLRequest(url: url)
        request.setValue("ClickAPK", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return (request, item)
    }

    /// The release pipeline writes one lowercase SHA-256, two spaces and the exact filename per line.
    private func checksum(_ data: Data) throws -> String {
        guard let manifest = String(data: data, encoding: .ascii) else { throw UpdateError.badChecksum }
        // Older releases listed only the available DMGs. Validate every entry in
        // the shared manifest, but require only the image for this architecture.
        let allowed: Set<String> = [
            "ClickAPK-\(version)-macos-arm64.dmg",
            "ClickAPK-\(version)-macos-x86_64.dmg",
            "ClickAPK-\(version)-windows-x64-setup.exe",
            "ClickAPK-\(version)-windows-x64-portable.zip"
        ]
        var sums: [String: String] = [:]
        for line in manifest.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: "  ")
            guard parts.count == 2, parts[0].utf8.count == 64,
                  parts[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  allowed.contains(parts[1]),
                  sums.updateValue(parts[0], forKey: parts[1]) == nil else { throw UpdateError.badChecksum }
        }
        guard let digest = sums[imageName] else { throw UpdateError.badChecksum }
        return digest
    }

    public func download(configuration: URLSessionConfiguration = .ephemeral,
                         progress: @Sendable (Int) -> Void) async throws -> VerifiedImage {
        let (request, package) = try asset(imageName, limit: 256 * 1024 * 1024)
        let (manifest, sums) = try asset(Self.sums, limit: 64 * 1024)
        let http = ReleaseHTTP(configuration: configuration)
        let (data, _) = try await http.read(manifest, limit: sums.size)
        guard data.count == sums.size else { throw UpdateError.badChecksum }
        try sums.verify(SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined())
        let expected = try checksum(data)
        try package.verify(expected)

        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("ClickAPK-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let image = directory.appendingPathComponent(imageName)
        let result = VerifiedImage(file: image, sha256: expected)
        do {
            try await withTaskCancellationHandler {
                try await writeImage(request, size: package.size, http: http, image: image,
                                     expected: expected, progress: progress)
            } onCancel: {
                // A normal app quit may not leave time for the network task to unwind.
                result.remove()
            }
            return result
        } catch {
            result.remove()
            throw error
        }
    }

    private func writeImage(_ request: URLRequest, size: Int, http: ReleaseHTTP, image: URL,
                            expected: String, progress: @Sendable (Int) -> Void) async throws {
        try Task.checkCancellation()
        try Data().write(to: image, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: image)
        defer { try? output.close() }
        var hash = SHA256()
        var written = 0
        var percent = -1

        // One retry after a dropped connection. A server ignoring Range sends a fresh full image.
        for attempt in 0...1 {
            do {
                try await http.transfer(request, limit: size, offset: written) { chunk, start in
                    if start == 0 && written > 0 {
                        try output.truncate(atOffset: 0)
                        hash = SHA256()
                        written = 0
                    }
                    guard start == written else { throw UpdateError.invalidResponse }
                    try output.write(contentsOf: chunk)
                    hash.update(data: chunk)
                    written += chunk.count
                    let next = written * 100 / size
                    if percent != next {
                        percent = next
                        progress(next)
                    }
                }
                if written < size { throw URLError(.networkConnectionLost) }
                break
            } catch let error as URLError where attempt == 0 &&
                [.timedOut, .networkConnectionLost].contains(error.code) && written < size {
                try Task.checkCancellation()
            }
        }
        try Task.checkCancellation()
        guard written == size, hash.finalize().map({ String(format: "%02x", $0) }).joined() == expected
        else { throw UpdateError.badChecksum }
        try output.synchronize()
    }
}

public struct VerifiedImage: Sendable {
    public let file: URL
    public let sha256: String

    public func remove() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}

enum UpdateError: LocalizedError {
    case invalidRelease, unavailable, invalidResponse, badChecksum
    var errorDescription: String? {
        switch self {
        case .invalidRelease: return L("无法读取 GitHub 版本信息。请稍后重试。", "Could not read the GitHub release. Try again later.")
        case .unavailable: return L("此版本没有适用于这台 Mac 的更新包或校验文件。", "This release has no matching update or checksum file for this Mac.")
        case .invalidResponse: return L("更新下载响应异常，请重试。", "Unexpected download response. Please retry.")
        case .badChecksum: return L("更新包校验失败，已停止更新。", "Update verification failed. The update was stopped.")
        }
    }
}
