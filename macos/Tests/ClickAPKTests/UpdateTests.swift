import Foundation
import ClickAPKCore
import CryptoKit

/// Each fixture gets its own session. No request can escape to the network.
private final class DownloadFixture: URLProtocol {
    static var handle: (URLRequest) -> (HTTPURLResponse, Data) = { _ in fatalError("Missing fixture") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (response, data) = Self.handle(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func runUpdateTests() {
    runAsyncTest("macUpdateChannelAndManualFeedback") {
        let release = #"{"tag_name":"v1.2.0","draft":false,"prerelease":false}"#
        let latest = try await AppUpdate.check(currentVersion: "1.2.0") { request in
            (Data(release.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        assertEqual(latest, nil, "A valid current release isn't an error")
        do {
            _ = try await AppUpdate.check(currentVersion: "1.0.0") { _ in throw URLError(.timedOut) }
            assertTrue(false, "A timeout must never be reported as up to date")
        } catch { assertEqual((error as? URLError)?.code, .timedOut) }
    }

    runAsyncTest("macVerifiedDownloadAndResume") {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let file = "ClickAPK-1.10.0-macos-\(arch).dmg"
        let prefix = "https://github.com/clearway-apps/ClickAPK/releases/download/v1.10.0/"
        let original = Data(repeating: 65, count: 131073)
        let digest = SHA256.hash(data: original).map({ String(format: "%02x", $0) }).joined()
        let line = "\(digest)  \(file)\n"
        let bad = String(repeating: "0", count: 64)
        let otherArch = arch == "arm64" ? "x86_64" : "arm64"
        let otherMac = "\(bad)  ClickAPK-1.10.0-macos-\(otherArch).dmg\n"
        let setup = "\(bad)  ClickAPK-1.10.0-windows-x64-setup.exe\n"
        let portable = "\(bad)  ClickAPK-1.10.0-windows-x64-portable.zip\n"
        let shared = otherMac + portable + line + setup
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DownloadFixture.self]

        func fixture(manifest: String, imageSize: Int = original.count, apiDigest: String? = nil,
                     duplicate: Bool = false, missing: Bool = false, partial: String? = nil) async throws -> VerifiedImage {
            var dmg: [String: Any] = ["name": file, "state": "uploaded", "size": imageSize,
                                      "browser_download_url": "https://invalid.example/asset"]
            if let apiDigest { dmg["digest"] = "sha256:\(apiDigest)" }
            var assets: [[String: Any]] = [["name": "SHA256SUMS", "state": "uploaded", "size": manifest.utf8.count]]
            if !missing { assets.append(dmg) }
            if duplicate { assets.append(dmg) }
            let update = try await AppUpdate.check(currentVersion: "1.0.0") { request in
                let json = try JSONSerialization.data(withJSONObject: [
                    "tag_name": "v1.10.0", "draft": false, "prerelease": false,
                    "published_at": "2026-12-05T00:00:00Z", "assets": assets
                ])
                return (json, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            guard let update else { throw URLError(.unknown) }
            assertEqual(update.imageName, file)
            var attempts = 0
            DownloadFixture.handle = { request in
                let url = request.url!
                var code = 200
                var headers: [String: String] = [:]
                let bytes: Data
                if url.absoluteString == prefix + "SHA256SUMS" {
                    bytes = Data(manifest.utf8)
                } else {
                    assertEqual(url.absoluteString, prefix + file)
                    attempts += 1
                    if partial != nil && attempts == 1 {
                        bytes = original.prefix(65536)
                    } else if let partial {
                        assertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=65536-")
                        if partial == "restart" {
                            bytes = original
                        } else {
                            code = 206
                            headers["Content-Range"] = partial
                            bytes = original.dropFirst(65536)
                        }
                    } else {
                        bytes = original
                    }
                }
                return (HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!, bytes)
            }
            return try await update.download(configuration: config) { _ in }
        }

        for mode in [nil, "bytes 65536-131072/131073", "restart"] as [String?] {
            let image = try await fixture(manifest: line, apiDigest: digest, partial: mode)
            let matches = try Data(contentsOf: image.file) == original
            assertTrue(matches, "Staged image must be byte-for-byte identical")
            assertEqual(image.sha256, digest)
            image.remove()
            assertTrue(!FileManager.default.fileExists(atPath: image.file.path), "Clean verified image on dismissal")
        }
        for manifest in [otherMac + line, shared] {
            let image = try await fixture(manifest: manifest)
            defer { image.remove() }
            assertEqual(image.file.lastPathComponent, file)
            assertEqual(image.sha256, digest, "Select the current Mac architecture from SHA256SUMS")
        }
        func rejects(_ name: String, _ test: () async throws -> VerifiedImage) async {
            do {
                let image = try await test()
                image.remove()
                assertTrue(false, "Accepted \(name)")
            } catch { assertTrue(true, "Refused \(name)") }
        }
        await rejects("duplicate entry") { try await fixture(manifest: line + line) }
        await rejects("duplicate Windows entry") { try await fixture(manifest: shared + setup) }
        await rejects("wrong Windows version") {
            try await fixture(manifest: shared.replacingOccurrences(of: "1.10.0-windows", with: "1.9.0-windows"))
        }
        await rejects("unknown Windows asset") {
            try await fixture(manifest: shared.replacingOccurrences(of: "x64-setup.exe", with: "x64-other.exe"))
        }
        await rejects("shared manifest missing this DMG") { try await fixture(manifest: otherMac + portable + setup) }
        await rejects("missing checksum") { try await fixture(manifest: "\(digest)  other.dmg\n") }
        await rejects("invalid checksum") { try await fixture(manifest: "xxx  \(file)\n") }
        await rejects("altered DMG") { try await fixture(manifest: "\(bad)  \(file)\n") }
        await rejects("inconsistent GitHub digest") { try await fixture(manifest: line, apiDigest: bad) }
        await rejects("truncated response") { try await fixture(manifest: line, imageSize: original.count + 1) }
        await rejects("extra bytes") { try await fixture(manifest: line, imageSize: original.count - 1) }
        await rejects("oversized DMG") { try await fixture(manifest: line, imageSize: 268435457) }
        await rejects("duplicate DMG") { try await fixture(manifest: line, duplicate: true) }
        await rejects("missing architecture") { try await fixture(manifest: line, missing: true) }
        await rejects("wrong range") { try await fixture(manifest: line, partial: "bytes 0-65536/131073") }
        await rejects("cancelled request") {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await fixture(manifest: line)
            }
            return try await task.value
        }
    }
}
