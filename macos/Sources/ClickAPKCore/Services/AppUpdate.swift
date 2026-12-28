import Foundation

/// The Mac app's release channel is independent of the Android packages it installs.
public struct AppUpdate: Equatable, Sendable {
    public let tag: String
    public let notes: String
    public let releaseURL: URL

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

    private struct Release: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
    }

    /// Only plain X.Y.Z versions participate. A suffix or a path is never part of a release URL.
    private static func version(_ string: Substring) -> [Int]? {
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

    public static func check(currentVersion: String) async -> AppUpdate? {
        await check(currentVersion: currentVersion) { request in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCredentialStorage = nil
            configuration.httpCookieStorage = nil
            configuration.timeoutIntervalForResource = 10
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: request)
        }
    }

    /// Inject the transport so tests never contact GitHub.
    public static func check(
        currentVersion: String,
        fetch: (URLRequest) async throws -> (Data, URLResponse)
    ) async -> AppUpdate? {
        guard let local = version(currentVersion[...]) else { return nil }
        var request = URLRequest(url: latest, timeoutInterval: 8)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ClickAPK", forHTTPHeaderField: "User-Agent")

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let (data, response) = try? await fetch(request),
              !Task.isCancelled,
              let http = response as? HTTPURLResponse,
              http.statusCode == 200, http.url == latest,
              let release = try? decoder.decode(Release.self, from: data),
              !release.draft, !release.prerelease,
              release.tagName.hasPrefix("v"),
              let remote = version(release.tagName.dropFirst()),
              local.lexicographicallyPrecedes(remote),
              let page = URL(string: "https://github.com/\(repository)/releases/tag/\(release.tagName)")
        else { return nil }

        // Never use a server-provided link or execute content from the release body.
        let notes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AppUpdate(tag: release.tagName, notes: notes, releaseURL: page)
    }
}
