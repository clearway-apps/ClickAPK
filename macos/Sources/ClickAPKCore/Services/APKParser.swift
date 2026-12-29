import Foundation
import Compression
import CoreGraphics

public struct ManifestMetadata: Equatable, Sendable {
    public var packageName: String?
    public var versionName: String?
    public var versionCode: String?
    public var appLabel: String?
    var localizedLabels: [AppLanguage: String] = [:]
    public var minSdkVersion: String?
    public var targetSdkVersion: String?
    public var iconPath: String?
    public var iconResId: UInt32?
    public var labelResId: UInt32?
    public var versionNameResId: UInt32?

    public init(
        packageName: String? = nil,
        versionName: String? = nil,
        versionCode: String? = nil,
        appLabel: String? = nil,
        minSdkVersion: String? = nil,
        targetSdkVersion: String? = nil,
        iconPath: String? = nil,
        iconResId: UInt32? = nil,
        labelResId: UInt32? = nil,
        versionNameResId: UInt32? = nil
    ) {
        self.packageName = packageName
        self.versionName = versionName
        self.versionCode = versionCode
        self.appLabel = appLabel
        self.minSdkVersion = minSdkVersion
        self.targetSdkVersion = targetSdkVersion
        self.iconPath = iconPath
        self.iconResId = iconResId
        self.labelResId = labelResId
        self.versionNameResId = versionNameResId
    }
}

public struct ZipEntrySummary: Equatable, Sendable {
    public let name: String
    public let compressionMethod: UInt16
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let localHeaderOffset: UInt64
}

public enum APKParser {
    public static let supportedExtensions: Set<String> = ["apk", "apks", "xapk"]

    public static func isSupportedFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Parses one or more dropped/opened files.
    /// Multiple `.apk` files sharing the same `packageName` are merged into a single `.splitAPKs` package;
    /// distinct apps remain separate items for sequential installation.
    public static func parseInputURLs(_ urls: [URL]) -> [APKInfo] {
        let valid = urls
            .map(\.standardizedFileURL)
            .filter { isSupportedFile($0) && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return [] }

        if valid.count == 1 {
            return [parse(url: valid[0])]
        }

        // Separate bundle archives (.apks/.xapk) from raw .apk files
        var results: [APKInfo] = []
        var rawAPKs: [APKInfo] = []
        for url in valid {
            let ext = url.pathExtension.lowercased()
            if ext == "apk" {
                rawAPKs.append(parse(url: url))
            } else {
                results.append(parse(url: url))
            }
        }

        // Group raw .apk files by packageName when multiple files share one package (Split APKs)
        var order: [String] = []
        var grouped: [String: [APKInfo]] = [:]
        var unknownPkgAPKs: [APKInfo] = []

        for apk in rawAPKs {
            if let pkg = apk.packageName, !pkg.isEmpty {
                if grouped[pkg] == nil {
                    order.append(pkg)
                    grouped[pkg] = []
                }
                grouped[pkg]?.append(apk)
            } else {
                unknownPkgAPKs.append(apk)
            }
        }

        for pkg in order {
            guard let group = grouped[pkg], !group.isEmpty else { continue }
            if group.count == 1 {
                results.append(group[0])
            } else {
                // Choose base APK (prefer one with appLabel/icon or containing "base" or largest)
                let sorted = group.sorted { lhs, rhs in
                    let lScore = baseAPKPriority(lhs)
                    let rScore = baseAPKPriority(rhs)
                    if lScore != rScore { return lScore > rScore }
                    return lhs.fileSizeBytes > rhs.fileSizeBytes
                }
                let base = sorted[0]
                let namedAPK = sorted.first { $0.appLabel != nil }
                let extras = sorted.dropFirst().map(\.fileURL)
                let totalSize = group.reduce(Int64(0)) { $0 + $1.fileSizeBytes }
                results.append(
                    APKInfo(
                        fileURL: base.fileURL,
                        additionalSplitURLs: Array(extras),
                        kind: .splitAPKs,
                        fileName: base.fileName,
                        fileSizeBytes: totalSize,
                        fileStamp: base.fileStamp,
                        packageName: base.packageName,
                        versionName: base.versionName ?? group.compactMap(\.versionName).first,
                        versionCode: base.versionCode ?? group.compactMap(\.versionCode).first,
                        appLabel: namedAPK?.appLabel,
                        localizedLabels: namedAPK?.localizedLabels ?? [:],
                        minSdkVersion: base.minSdkVersion ?? group.compactMap(\.minSdkVersion).first,
                        targetSdkVersion: base.targetSdkVersion ?? group.compactMap(\.targetSdkVersion).first,
                        iconData: base.iconData ?? group.compactMap(\.iconData).first,
                        splitCount: group.count
                    )
                )
            }
        }

        results.append(contentsOf: unknownPkgAPKs)
        return results
    }

    private static func baseAPKPriority(_ apk: APKInfo) -> Int {
        var score = 0
        let lower = apk.fileName.lowercased()
        if lower.contains("base") { score += 10 }
        if apk.appLabel != nil { score += 5 }
        if apk.iconData != nil { score += 5 }
        if lower.contains("config.") || lower.contains("split_") { score -= 5 }
        return score
    }

    public static func parse(apkURL: URL) -> APKInfo {
        parse(url: apkURL)
    }

    public static func parse(url: URL) -> APKInfo {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "apks":
            return parseBundleArchive(url: url, kind: .apks)
        case "xapk":
            return parseBundleArchive(url: url, kind: .xapk)
        default:
            return parseSingleAPK(url: url)
        }
    }

    // MARK: - Quick Look (sandbox-safe, no subprocesses)

    public struct ThumbnailPayload: Sendable {
        public let appLabel: String?
        public let packageName: String?
        public let versionName: String?
        public let versionCode: String?
        public let minSdkVersion: String?
        public let targetSdkVersion: String?
        public let kind: PackageKind
        public let splitCount: Int
        public let iconImage: CGImage?
    }

    public static func parseForThumbnail(url: URL, iconPixelSize: Int = 512) -> ThumbnailPayload {
        parseForQuickLook(url: url, iconPixelSize: iconPixelSize, fullPreview: false)
    }

    public static func parseForPreview(url: URL, iconPixelSize: Int = 512) -> ThumbnailPayload {
        parseForQuickLook(url: url, iconPixelSize: iconPixelSize, fullPreview: true)
    }

    private static func parseForQuickLook(url: URL, iconPixelSize: Int, fullPreview: Bool) -> ThumbnailPayload {
        let kind = PackageKind(rawValue: url.pathExtension.lowercased()) ?? .apk
        var meta = ManifestMetadata()
        var iconImage: CGImage?
        var splitCount = 1

        func readAPK(_ apk: URL) {
            var base = parseFromAPKZip(url: apk) ?? ManifestMetadata()
            base.appLabel = meta.appLabel ?? base.appLabel
            base.packageName = meta.packageName ?? base.packageName
            base.versionName = meta.versionName ?? base.versionName
            base.versionCode = meta.versionCode ?? base.versionCode
            base.minSdkVersion = meta.minSdkVersion ?? base.minSdkVersion
            base.targetSdkVersion = meta.targetSdkVersion ?? base.targetSdkVersion
            let resources = resolveManifestStrings(&base, url: apk, forThumbnail: !fullPreview)
            meta = base
            if iconImage == nil {
                iconImage = APKIconRenderer.renderIconImage(
                    from: apk, manifest: base, size: iconPixelSize, resourceTable: resources
                )
            }
        }

        if kind == .apk {
            readAPK(url)
        } else {
            let entries = listZipEntries(from: url)
            let apks = entries.filter {
                let name = $0.name.lowercased()
                return name.hasSuffix(".apk") && !name.hasPrefix("__macosx/")
            }
            splitCount = apks.count
            if kind == .xapk {
                if let manifest = entries.first(where: { $0.name == "manifest.json" }),
                   let data = extractZipEntry(from: url, entry: manifest) {
                    meta = parseXAPKManifest(data)
                }
                for name in ["icon.png", "icon.webp"] where iconImage == nil {
                    if let entry = entries.first(where: { $0.name == name }),
                       let data = extractZipEntry(from: url, entry: entry) {
                        iconImage = APKIconRenderer.decodeCGImage(from: data, maxPixelSize: iconPixelSize)
                    }
                }
            }

            // Avoid unpacking a potentially large base APK just for unused thumbnail fields.
            let needsDetails = fullPreview && [meta.packageName, meta.versionName, meta.versionCode,
                                               meta.minSdkVersion, meta.targetSdkVersion].contains(nil)
            if iconImage == nil || meta.appLabel == nil || needsDetails,
               let base = chooseBaseAPKEntry(from: apks, expectedPackage: meta.packageName),
               let data = extractZipEntry(from: url, entry: base) {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-ql-\(UUID()).apk")
                if (try? data.write(to: tmp, options: .withoutOverwriting)) != nil {
                    defer { try? FileManager.default.removeItem(at: tmp) }
                    readAPK(tmp)
                }
            }
        }

        return ThumbnailPayload(
            appLabel: meta.appLabel, packageName: meta.packageName,
            versionName: meta.versionName, versionCode: meta.versionCode,
            minSdkVersion: meta.minSdkVersion, targetSdkVersion: meta.targetSdkVersion,
            kind: kind, splitCount: splitCount, iconImage: iconImage
        )
    }

    // Quick Look can reuse this table for the icon instead of reading resources.arsc twice.
    @discardableResult
    private static func resolveManifestStrings(
        _ meta: inout ManifestMetadata, url: URL, forThumbnail: Bool = false
    ) -> AndroidResourceTable? {
        let needLabel = meta.appLabel == nil && meta.labelResId != nil
        let needVersion = !forThumbnail && meta.versionName == nil && meta.versionNameResId != nil
        guard needLabel || needVersion,
              let arsc = extractZipEntry(from: url, entryName: "resources.arsc"),
              let table = AndroidResourceTable(data: arsc) else { return nil }
        if needLabel, let id = meta.labelResId {
            if forThumbnail {
                // Thumbnails show the icon only and need no access to the language preference.
                meta.appLabel = table.resolveBestString(for: id)
            } else {
                // Retain both names so changing languages never requires reopening a queued APK.
                meta.localizedLabels[.english] = table.resolveBestString(for: id, language: .english)
                meta.localizedLabels[.simplifiedChinese] = table.resolveBestString(for: id, language: .simplifiedChinese)
                meta.appLabel = meta.localizedLabels[AppLanguage.isChinese ? .simplifiedChinese : .english]
            }
        }
        if needVersion, let id = meta.versionNameResId { meta.versionName = table.resolveBestString(for: id) }
        return table
    }

    private static func parseXAPKManifest(_ data: Data) -> ManifestMetadata {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ManifestMetadata()
        }
        func field(_ key: String, allowNumber: Bool = false) -> String? {
            let value = (json[key] as? String) ?? (allowNumber ? (json[key] as? NSNumber)?.stringValue : nil)
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        return ManifestMetadata(
            packageName: field("package_name"), versionName: field("version_name", allowNumber: true),
            versionCode: field("version_code", allowNumber: true), appLabel: field("name"),
            minSdkVersion: field("min_sdk_version", allowNumber: true),
            targetSdkVersion: field("target_sdk_version", allowNumber: true)
        )
    }

    // MARK: - Single APK Parsing

    private static func parseSingleAPK(url: URL) -> APKInfo {
        let fileName = url.lastPathComponent
        let stamp = FileStamp.capture(for: url)
        let fileSize = stamp?.size ?? 0

        var metadata = parseFromAPKZip(url: url) ?? ManifestMetadata()

        if let aapt2Path = findAapt2Path(),
           let aaptMeta = parseWithAapt2(aapt2Path: aapt2Path, apkURL: url) {
            if metadata.packageName == nil { metadata.packageName = aaptMeta.packageName }
            if metadata.versionName == nil { metadata.versionName = aaptMeta.versionName }
            if metadata.versionCode == nil { metadata.versionCode = aaptMeta.versionCode }
            if metadata.minSdkVersion == nil { metadata.minSdkVersion = aaptMeta.minSdkVersion }
            if metadata.targetSdkVersion == nil { metadata.targetSdkVersion = aaptMeta.targetSdkVersion }
            if let label = aaptMeta.appLabel, !label.isEmpty {
                metadata.appLabel = label
                metadata.localizedLabels = aaptMeta.localizedLabels
            }
            if let iconPath = aaptMeta.iconPath, !iconPath.isEmpty {
                metadata.iconPath = iconPath
            }
        }

        resolveManifestStrings(&metadata, url: url)

        let iconData = APKIconRenderer.renderIconPNG(from: url, manifest: metadata, size: 256)
            ?? extractBestIconData(from: url, preferredPath: metadata.iconPath)

        return APKInfo(
            fileURL: url,
            additionalSplitURLs: [],
            kind: .apk,
            fileName: fileName,
            fileSizeBytes: fileSize,
            fileStamp: stamp,
            packageName: metadata.packageName,
            versionName: metadata.versionName,
            versionCode: metadata.versionCode,
            appLabel: metadata.appLabel,
            localizedLabels: metadata.localizedLabels,
            minSdkVersion: metadata.minSdkVersion,
            targetSdkVersion: metadata.targetSdkVersion,
            iconData: iconData,
            splitCount: 1
        )
    }

    // MARK: - APKS / XAPK Bundle Archive Parsing & Extraction

    private static func parseBundleArchive(url: URL, kind: PackageKind) -> APKInfo {
        let fileName = url.lastPathComponent
        let stamp = FileStamp.capture(for: url)
        let fileSize = stamp?.size ?? 0

        let entries = listZipEntries(from: url)
        let apkEntries = entries.filter { entry in
            let lower = entry.name.lowercased()
            return lower.hasSuffix(".apk") && !lower.hasPrefix("__macosx/")
        }

        var meta = ManifestMetadata()
        var iconData: Data?

        // XAPK often ships manifest.json + icon.png right at the root.
        if kind == .xapk {
            if let manifestData = extractZipEntry(from: url, entryName: "manifest.json") {
                meta = parseXAPKManifest(manifestData)
            }
            if let xapkIcon = extractZipEntry(from: url, entryName: "icon.png")
                ?? extractZipEntry(from: url, entryName: "icon.webp") {
                iconData = xapkIcon
            }
        }

        // Inspect base APK inside archive to get accurate manifest / icon / SDK versions
        if let baseEntry = chooseBaseAPKEntry(from: apkEntries, expectedPackage: meta.packageName),
           let baseData = extractZipEntry(from: url, entry: baseEntry) {
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-inspect-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let tmpAPK = tmpDir.appendingPathComponent("base.apk")
            if (try? baseData.write(to: tmpAPK)) != nil {
                let parsed = parseSingleAPK(url: tmpAPK)
                meta.packageName = meta.packageName ?? parsed.packageName
                meta.versionName = meta.versionName ?? parsed.versionName
                meta.versionCode = meta.versionCode ?? parsed.versionCode
                if meta.appLabel == nil {
                    meta.appLabel = parsed.appLabel
                    meta.localizedLabels = parsed.localizedLabels
                }
                meta.minSdkVersion = meta.minSdkVersion ?? parsed.minSdkVersion
                meta.targetSdkVersion = meta.targetSdkVersion ?? parsed.targetSdkVersion
                if iconData == nil { iconData = parsed.iconData }
            }
        }

        return APKInfo(
            fileURL: url,
            additionalSplitURLs: [],
            kind: kind,
            fileName: fileName,
            fileSizeBytes: fileSize,
            fileStamp: stamp,
            packageName: meta.packageName,
            versionName: meta.versionName,
            versionCode: meta.versionCode,
            appLabel: meta.appLabel,
            localizedLabels: meta.localizedLabels,
            minSdkVersion: meta.minSdkVersion,
            targetSdkVersion: meta.targetSdkVersion,
            iconData: iconData,
            splitCount: max(apkEntries.count, 1)
        )
    }

    private static func chooseBaseAPKEntry(from entries: [ZipEntrySummary], expectedPackage: String?) -> ZipEntrySummary? {
        guard !entries.isEmpty else { return nil }
        return entries.max { lhs, rhs in
            let lScore = entryPriority(lhs, expectedPackage: expectedPackage)
            let rScore = entryPriority(rhs, expectedPackage: expectedPackage)
            if lScore != rScore { return lScore < rScore }
            return lhs.uncompressedSize < rhs.uncompressedSize
        }
    }

    private static func entryPriority(_ entry: ZipEntrySummary, expectedPackage: String?) -> Int {
        let name = (entry.name as NSString).lastPathComponent.lowercased()
        var score = 0
        if name == "base-master.apk" || name == "base.apk" { score += 100 }
        if let pkg = expectedPackage?.lowercased(), name == "\(pkg).apk" { score += 90 }
        if name.contains("base") { score += 40 }
        if name.contains("config.") || name.contains("split_config") { score -= 30 }
        return score
    }

    /// Extracts split APK files from `.apks` or `.xapk` into a temporary staging folder for `adb install-multiple`.
    public static func extractSplitAPKs(from archiveURL: URL) throws -> (stagingDir: URL, apkURLs: [URL]) {
        let entries = listZipEntries(from: archiveURL).filter { entry in
            let lower = entry.name.lowercased()
            return lower.hasSuffix(".apk") && !lower.hasPrefix("__macosx/")
        }

        guard !entries.isEmpty else {
            throw NSError(
                domain: "ClickAPK.APKParser",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("压缩包中未找到可安装的 .apk 文件", "No installable APK files were found in the archive.")]
            )
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("clickapk-splits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        var extracted: [URL] = []
        // Put base APK first so PackageManager sees it cleanly
        let sorted = entries.sorted { lhs, rhs in
            entryPriority(lhs, expectedPackage: nil) > entryPriority(rhs, expectedPackage: nil)
        }

        for (index, entry) in sorted.enumerated() {
            guard let data = extractZipEntry(from: archiveURL, entry: entry) else { continue }
            let safeBase = (entry.name as NSString).lastPathComponent
                .replacingOccurrences(of: "/", with: "_")
            let targetURL = stagingDir.appendingPathComponent("\(index)_\(safeBase)")
            try data.write(to: targetURL)
            extracted.append(targetURL)
        }

        guard !extracted.isEmpty else {
            try? FileManager.default.removeItem(at: stagingDir)
            throw NSError(
                domain: "ClickAPK.APKParser",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("无法解压分包中的 APK 文件", "Could not extract the split APK files.")]
            )
        }

        return (stagingDir, extracted)
    }

    // MARK: - Icon Extraction

    private static func extractBestIconData(from apkURL: URL, preferredPath: String?) -> Data? {
        if let preferred = preferredPath, isRasterImagePath(preferred),
           let data = extractZipEntry(from: apkURL, entryName: preferred) {
            return data
        }

        // Fallback: scan APK entries for highest-density launcher raster icon
        let entries = listZipEntries(from: apkURL)
        let candidates = entries.filter { entry in
            let lower = entry.name.lowercased()
            guard isRasterImagePath(lower) else { return false }
            return lower.contains("ic_launcher") && !lower.contains("foreground") && !lower.contains("background") && !lower.contains("monochrome")
        }

        let best = candidates.max { lhs, rhs in
            iconDensityScore(lhs.name) < iconDensityScore(rhs.name)
        }

        if let best = best {
            return extractZipEntry(from: apkURL, entry: best)
        }
        return nil
    }

    private static func isRasterImagePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")
    }

    private static func iconDensityScore(_ path: String) -> Int {
        let lower = path.lowercased()
        var score = 0
        if lower.contains("xxxhdpi") || lower.contains("640") { score += 60 }
        else if lower.contains("xxhdpi") || lower.contains("480") { score += 50 }
        else if lower.contains("xhdpi") || lower.contains("320") { score += 40 }
        else if lower.contains("hdpi") || lower.contains("240") { score += 30 }
        else if lower.contains("mdpi") || lower.contains("160") { score += 20 }
        if lower.contains("mipmap") { score += 10 }
        if lower.contains("round") { score -= 2 }
        if lower.hasSuffix(".png") { score += 5 }
        return score
    }

    // MARK: - Pure Swift ZIP Reader

    static func parseFromAPKZip(url: URL) -> ManifestMetadata? {
        guard let manifestData = extractZipEntry(from: url, entryName: "AndroidManifest.xml") else {
            return nil
        }
        return parseBinaryManifest(data: manifestData)
    }

    public static func listZipEntries(from url: URL) -> [ZipEntrySummary] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return []
        }
        guard fileSize >= 22 else { return [] }

        let tailLength = min(fileSize, 65557)
        let tailOffset = fileSize - tailLength
        do {
            try handle.seek(toOffset: tailOffset)
        } catch {
            return []
        }
        guard let tailData = try? handle.read(upToCount: Int(tailLength)), tailData.count >= 22 else {
            return []
        }

        var eocdPos: Int?
        for i in stride(from: tailData.count - 22, through: 0, by: -1) {
            if tailData[i] == 0x50 && tailData[i + 1] == 0x4b && tailData[i + 2] == 0x05 && tailData[i + 3] == 0x06 {
                eocdPos = i
                break
            }
        }
        guard let eocdIndex = eocdPos else { return [] }

        let cdSize = UInt64(readUInt32(tailData, offset: eocdIndex + 12))
        let cdOffset = UInt64(readUInt32(tailData, offset: eocdIndex + 16))
        guard cdOffset + cdSize <= fileSize, cdSize > 0, cdSize < 80_000_000 else {
            return []
        }

        do {
            try handle.seek(toOffset: cdOffset)
        } catch {
            return []
        }
        guard let cdData = try? handle.read(upToCount: Int(cdSize)) else { return [] }

        var entries: [ZipEntrySummary] = []
        var cursor = 0
        while cursor + 46 <= cdData.count {
            let sig = readUInt32(cdData, offset: cursor)
            guard sig == 0x02014b50 else { break }

            let compressionMethod = readUInt16(cdData, offset: cursor + 10)
            let compressedSize = Int(readUInt32(cdData, offset: cursor + 20))
            let uncompressedSize = Int(readUInt32(cdData, offset: cursor + 24))
            let nameLength = Int(readUInt16(cdData, offset: cursor + 28))
            let extraLength = Int(readUInt16(cdData, offset: cursor + 30))
            let commentLength = Int(readUInt16(cdData, offset: cursor + 32))
            let localHeaderOffset = UInt64(readUInt32(cdData, offset: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= cdData.count else { break }

            if let name = String(data: cdData.subdata(in: nameStart..<nameEnd), encoding: .utf8) {
                entries.append(
                    ZipEntrySummary(
                        name: name,
                        compressionMethod: compressionMethod,
                        compressedSize: compressedSize,
                        uncompressedSize: uncompressedSize,
                        localHeaderOffset: localHeaderOffset
                    )
                )
            }

            cursor = nameEnd + extraLength + commentLength
        }

        return entries
    }

    public static func extractZipEntry(from url: URL, entryName: String) -> Data? {
        guard let entry = listZipEntries(from: url).first(where: { $0.name == entryName }) else {
            return nil
        }
        return extractZipEntry(from: url, entry: entry)
    }

    public static func extractZipEntry(from url: URL, entry: ZipEntrySummary) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return readLocalEntryData(
            handle: handle,
            localHeaderOffset: entry.localHeaderOffset,
            compressionMethod: entry.compressionMethod,
            compressedSize: entry.compressedSize,
            uncompressedSize: entry.uncompressedSize
        )
    }

    private static func readLocalEntryData(
        handle: FileHandle,
        localHeaderOffset: UInt64,
        compressionMethod: UInt16,
        compressedSize: Int,
        uncompressedSize: Int
    ) -> Data? {
        guard compressedSize >= 0, compressedSize < 500_000_000 else { return nil }
        do {
            try handle.seek(toOffset: localHeaderOffset)
        } catch {
            return nil
        }
        guard let header = try? handle.read(upToCount: 30), header.count == 30 else { return nil }
        guard readUInt32(header, offset: 0) == 0x04034b50 else { return nil }

        let localNameLen = Int(readUInt16(header, offset: 26))
        let localExtraLen = Int(readUInt16(header, offset: 28))
        let dataOffset = localHeaderOffset + 30 + UInt64(localNameLen + localExtraLen)

        do {
            try handle.seek(toOffset: dataOffset)
        } catch {
            return nil
        }
        guard let rawData = try? handle.read(upToCount: compressedSize), rawData.count == compressedSize else {
            return nil
        }

        if compressionMethod == 0 {
            return rawData
        } else if compressionMethod == 8 {
            return inflateRawDeflate(rawData, expectedSize: max(uncompressedSize, compressedSize * 2))
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        guard !compressed.isEmpty else { return Data() }
        let dstCapacity = max(expectedSize + 64, 4096)
        var destination = Data(count: dstCapacity)

        let decodedSize = compressed.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destination.withUnsafeMutableBytes { dstPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    dstCapacity,
                    srcBase,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }

        if decodedSize > 0 {
            destination.count = decodedSize
            return destination
        }

        let largeCapacity = max(dstCapacity * 4, 2_000_000)
        var largeDest = Data(count: largeCapacity)
        let retrySize = compressed.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return largeDest.withUnsafeMutableBytes { dstPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    largeCapacity,
                    srcBase,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard retrySize > 0 else { return nil }
        largeDest.count = retrySize
        return largeDest
    }

    // MARK: - Pure Swift Android Binary XML (AXML) Parser

    public static func parseBinaryManifest(data: Data) -> ManifestMetadata? {
        guard data.count >= 8 else { return nil }
        let xmlType = readUInt16(data, offset: 0)
        guard xmlType == 0x0003 else { return nil }
        let headerSize = Int(readUInt16(data, offset: 2))

        var strings: [String] = []
        var offset = headerSize
        var meta = ManifestMetadata()
        var parsedManifest = false
        var parsedUsesSdk = false
        var parsedApplication = false

        while offset + 8 <= data.count {
            let chunkType = readUInt16(data, offset: offset)
            let chunkHeaderSize = Int(readUInt16(data, offset: offset + 2))
            let chunkSize = Int(readUInt32(data, offset: offset + 4))
            guard chunkSize >= 8, offset + chunkSize <= data.count else { break }

            if chunkType == 0x0001 {
                strings = parseStringPool(data: data, chunkOffset: offset, chunkSize: chunkSize)
            } else if chunkType == 0x0102 {
                let bodyOffset = offset + chunkHeaderSize
                guard bodyOffset + 20 <= offset + chunkSize else {
                    offset += chunkSize
                    continue
                }
                let nameIdx = Int(Int32(bitPattern: readUInt32(data, offset: bodyOffset + 4)))
                let elemName = (nameIdx >= 0 && nameIdx < strings.count) ? strings[nameIdx] : ""

                if elemName == "manifest" || elemName == "uses-sdk" || elemName == "application" {
                    let attrStart = Int(readUInt16(data, offset: bodyOffset + 8))
                    let attrSize = Int(readUInt16(data, offset: bodyOffset + 10))
                    let attrCount = Int(readUInt16(data, offset: bodyOffset + 12))
                    let attrsBase = bodyOffset + attrStart

                    for i in 0..<attrCount {
                        let attrOffset = attrsBase + i * attrSize
                        guard attrOffset + 20 <= offset + chunkSize else { break }

                        let attrNameIdx = Int(Int32(bitPattern: readUInt32(data, offset: attrOffset + 4)))
                        let rawValueIdx = Int(Int32(bitPattern: readUInt32(data, offset: attrOffset + 8)))
                        let dataType = data[attrOffset + 15]
                        let typedData = readUInt32(data, offset: attrOffset + 16)

                        guard attrNameIdx >= 0 && attrNameIdx < strings.count else { continue }
                        let attrName = strings[attrNameIdx]

                        if elemName == "manifest" {
                            switch attrName {
                            case "package":
                                meta.packageName = extractStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
                            case "versionName":
                                if dataType == 0x01 && typedData != 0 {
                                    meta.versionNameResId = typedData
                                } else {
                                    meta.versionName = extractStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
                                }
                            case "versionCode":
                                meta.versionCode = extractIntOrStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
                            default:
                                break
                            }
                            parsedManifest = true
                        } else if elemName == "uses-sdk" {
                            switch attrName {
                            case "minSdkVersion":
                                meta.minSdkVersion = extractIntOrStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
                            case "targetSdkVersion":
                                meta.targetSdkVersion = extractIntOrStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
                            default:
                                break
                            }
                            parsedUsesSdk = true
                        } else if elemName == "application" {
                            switch attrName {
                            case "icon":
                                if dataType == 0x01 && typedData != 0 {
                                    meta.iconResId = typedData
                                } else if let p = extractStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData) {
                                    meta.iconPath = p
                                }
                            case "roundIcon":
                                if meta.iconResId == nil && dataType == 0x01 && typedData != 0 {
                                    meta.iconResId = typedData
                                }
                            case "label":
                                if dataType == 0x01 && typedData != 0 {
                                    meta.labelResId = typedData
                                } else if let label = extractStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData) {
                                    meta.appLabel = label
                                }
                            default:
                                break
                            }
                            parsedApplication = true
                        }
                    }

                    if parsedManifest && parsedUsesSdk && parsedApplication {
                        return meta
                    }
                }
            }

            offset += chunkSize
        }

        return parsedManifest ? meta : nil
    }

    private static func extractStringValue(strings: [String], rawValueIdx: Int, dataType: UInt8, typedData: UInt32) -> String? {
        if rawValueIdx >= 0 && rawValueIdx < strings.count {
            return strings[rawValueIdx]
        }
        if dataType == 0x03 {
            let idx = Int(typedData)
            if idx >= 0 && idx < strings.count {
                return strings[idx]
            }
        }
        return nil
    }

    private static func extractIntOrStringValue(strings: [String], rawValueIdx: Int, dataType: UInt8, typedData: UInt32) -> String? {
        if dataType == 0x10 || dataType == 0x11 {
            return String(Int32(bitPattern: typedData))
        }
        return extractStringValue(strings: strings, rawValueIdx: rawValueIdx, dataType: dataType, typedData: typedData)
    }

    static func parseStringPool(data: Data, chunkOffset: Int, chunkSize: Int) -> [String] {
        guard chunkOffset + 28 <= data.count else { return [] }
        let stringCount = Int(readUInt32(data, offset: chunkOffset + 8))
        let flags = readUInt32(data, offset: chunkOffset + 16)
        let stringsStart = Int(readUInt32(data, offset: chunkOffset + 20))
        let isUTF8 = (flags & (1 << 8)) != 0

        let offsetsBase = chunkOffset + 28
        let stringsDataBase = chunkOffset + stringsStart
        let chunkEnd = chunkOffset + chunkSize

        var result: [String] = []
        result.reserveCapacity(min(stringCount, 4096))

        for i in 0..<stringCount {
            let entryOffsetPos = offsetsBase + i * 4
            guard entryOffsetPos + 4 <= chunkEnd else { break }
            let relOffset = Int(readUInt32(data, offset: entryOffsetPos))
            let strPos = stringsDataBase + relOffset
            guard strPos < chunkEnd else {
                result.append("")
                continue
            }

            if isUTF8 {
                var pos = strPos
                if pos >= chunkEnd { result.append(""); continue }
                let firstCharLen = data[pos]
                pos += (firstCharLen & 0x80) != 0 ? 2 : 1

                if pos >= chunkEnd { result.append(""); continue }
                var byteLen = Int(data[pos])
                if (byteLen & 0x80) != 0 {
                    guard pos + 1 < chunkEnd else { result.append(""); continue }
                    byteLen = ((byteLen & 0x7F) << 8) | Int(data[pos + 1])
                    pos += 2
                } else {
                    pos += 1
                }

                guard pos + byteLen <= chunkEnd else {
                    result.append("")
                    continue
                }
                let slice = data.subdata(in: pos..<(pos + byteLen))
                result.append(String(data: slice, encoding: .utf8) ?? "")
            } else {
                var pos = strPos
                guard pos + 2 <= chunkEnd else { result.append(""); continue }
                var charLen = Int(readUInt16(data, offset: pos))
                if (charLen & 0x8000) != 0 {
                    guard pos + 4 <= chunkEnd else { result.append(""); continue }
                    let low = Int(readUInt16(data, offset: pos + 2))
                    charLen = ((charLen & 0x7FFF) << 16) | low
                    pos += 4
                } else {
                    pos += 2
                }

                let byteLen = charLen * 2
                guard pos + byteLen <= chunkEnd else {
                    result.append("")
                    continue
                }
                let slice = data.subdata(in: pos..<(pos + byteLen))
                result.append(String(data: slice, encoding: .utf16LittleEndian) ?? "")
            }
        }

        return result
    }

    // MARK: - Optional aapt2 Enrichment

    private static func findAapt2Path() -> String? {
        var sdkRoots: [String] = []
        let env = ProcessInfo.processInfo.environment
        if let home = env["ANDROID_HOME"], !home.isEmpty { sdkRoots.append(home) }
        if let root = env["ANDROID_SDK_ROOT"], !root.isEmpty { sdkRoots.append(root) }
        sdkRoots.append(NSHomeDirectory() + "/Library/Android/sdk")

        let fm = FileManager.default
        for root in sdkRoots {
            let buildTools = (root as NSString).appendingPathComponent("build-tools")
            guard let versions = try? fm.contentsOfDirectory(atPath: buildTools) else { continue }
            for ver in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
                let candidate = ((buildTools as NSString).appendingPathComponent(ver) as NSString).appendingPathComponent("aapt2")
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func parseWithAapt2(aapt2Path: String, apkURL: URL) -> ManifestMetadata? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: aapt2Path)
        process.arguments = ["dump", "badging", apkURL.path]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let outputData = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: outputData, encoding: .utf8) else {
            return nil
        }

        return parseAapt2BadgingOutput(output)
    }

    public static func parseAapt2BadgingOutput(_ output: String) -> ManifestMetadata {
        var meta = ManifestMetadata()
        var zhLabel: String?
        var enLabel: String?
        var defaultLabel: String?
        var bestIconDensity = -1
        var bestIconPath: String?
        var fallbackIconPath: String?

        for line in output.split(whereSeparator: \.isNewline) {
            let s = String(line)
            if s.hasPrefix("package:") {
                if let pkg = extractQuotedValue(in: s, key: "name") { meta.packageName = pkg }
                if let vc = extractQuotedValue(in: s, key: "versionCode") { meta.versionCode = vc }
                if let vn = extractQuotedValue(in: s, key: "versionName") { meta.versionName = vn }
            } else if s.hasPrefix("sdkVersion:") {
                if let val = extractSingleQuoted(s) { meta.minSdkVersion = val }
            } else if s.hasPrefix("targetSdkVersion:") {
                if let val = extractSingleQuoted(s) { meta.targetSdkVersion = val }
            } else if s.hasPrefix("application-label-zh-CN:") || (zhLabel == nil && s.hasPrefix("application-label-zh:")) {
                if let val = extractSingleQuoted(s) { zhLabel = val }
            } else if s.hasPrefix("application-label-en:") || (enLabel == nil && s.hasPrefix("application-label-en-US:")) {
                if let val = extractSingleQuoted(s) { enLabel = val }
            } else if s.hasPrefix("application-label:") {
                if let val = extractSingleQuoted(s) { defaultLabel = val }
            } else if s.hasPrefix("application-icon-") {
                if let colonIdx = s.firstIndex(of: ":") {
                    let prefix = s[..<colonIdx]
                    let densityStr = prefix.replacingOccurrences(of: "application-icon-", with: "")
                    let density = Int(densityStr) ?? 0
                    if let path = extractSingleQuoted(s), isRasterImagePath(path), density > bestIconDensity {
                        bestIconDensity = density
                        bestIconPath = path
                    }
                }
            } else if s.hasPrefix("application:") {
                if let icon = extractQuotedValue(in: s, key: "icon"), isRasterImagePath(icon) {
                    fallbackIconPath = icon
                }
            }
        }

        meta.localizedLabels[.simplifiedChinese] = zhLabel ?? defaultLabel ?? enLabel
        meta.localizedLabels[.english] = enLabel ?? defaultLabel ?? zhLabel
        meta.appLabel = meta.localizedLabels[AppLanguage.isChinese ? .simplifiedChinese : .english]
        meta.iconPath = bestIconPath ?? fallbackIconPath
        return meta
    }

    private static func extractQuotedValue(in text: String, key: String) -> String? {
        let pattern = "\(key)='([^']*)'"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private static func extractSingleQuoted(_ text: String) -> String? {
        guard let first = text.firstIndex(of: "'"),
              let last = text.lastIndex(of: "'"),
              first < last else {
            return nil
        }
        return String(text[text.index(after: first)..<last])
    }

    // MARK: - Binary Helpers

    private static func readUInt16(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
