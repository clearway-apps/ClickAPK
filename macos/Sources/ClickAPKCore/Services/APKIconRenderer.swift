import Foundation
import CoreGraphics
import ImageIO

// MARK: - Android resources.arsc Reader (Pure Swift, Sandbox-Safe)

public struct ResolvedResourceValue: Sendable {
    public let dataType: UInt8
    public let data: UInt32
    public let stringValue: String?
    public let density: UInt16
    public let sdkVersion: UInt16
    public let isDefaultConfig: Bool
    // ResTable_config stores language and region in four consecutive bytes.
    fileprivate let locale: UInt32

    fileprivate func localeRank(for language: AppLanguage?) -> Int {
        guard let language else { return isDefaultConfig ? 1 : 0 }
        if locale == 0 { return 1 }
        let code = locale & 0xffff, region = locale >> 16
        switch language {
        case .simplifiedChinese where code == 0x687a: // zh
            return region == 0x4e43 ? 4 : (region == 0 ? 3 : 2) // CN
        case .english where code == 0x6e65: // en
            return region == 0 ? 4 : (region == 0x5355 ? 3 : 2) // US
        default:
            return 0
        }
    }
}

public final class AndroidResourceTable: @unchecked Sendable {
    private let globalStrings: [String]
    // resourceID (e.g. 0x7f020004) -> all config entries
    private let entries: [UInt32: [ResolvedResourceValue]]

    public init?(data: Data) {
        guard data.count >= 12 else { return nil }
        let tableType = Self.u16(data, 0)
        guard tableType == 0x0002 else { return nil } // RES_TABLE_TYPE
        let headerSize = Int(Self.u16(data, 2))

        var strings: [String] = []
        var map: [UInt32: [ResolvedResourceValue]] = [:]
        var offset = headerSize

        while offset + 8 <= data.count {
            let chunkType = Self.u16(data, offset)
            let chunkHeaderSize = Int(Self.u16(data, offset + 2))
            let chunkSize = Int(Self.u32(data, offset + 4))
            guard chunkSize >= 8, offset + chunkSize <= data.count else { break }

            if chunkType == 0x0001 { // RES_STRING_POOL_TYPE
                strings = APKParser.parseStringPool(data: data, chunkOffset: offset, chunkSize: chunkSize)
            } else if chunkType == 0x0200 { // RES_TABLE_PACKAGE_TYPE
                Self.parsePackageChunk(
                    data: data,
                    chunkOffset: offset,
                    chunkHeaderSize: chunkHeaderSize,
                    chunkSize: chunkSize,
                    globalStrings: strings,
                    outMap: &map
                )
            }
            offset += chunkSize
        }

        self.globalStrings = strings
        self.entries = map
    }

    public func resolveBestString(for resId: UInt32, language: AppLanguage? = nil, depth: Int = 0) -> String? {
        guard depth < 6, let candidates = entries[resId], !candidates.isEmpty else { return nil }
        // Only display labels opt in. Version names retain the neutral resource.
        let preferred = language == .system ? AppLanguage.system.resolved(preferredLanguages: Locale.preferredLanguages) : language
        let ordered = candidates.sorted { lhs, rhs in
            let left = lhs.localeRank(for: preferred), right = rhs.localeRank(for: preferred)
            if left != right { return left > right }
            if lhs.isDefaultConfig != rhs.isDefaultConfig { return lhs.isDefaultConfig }
            return Self.densityScore(lhs.density) > Self.densityScore(rhs.density)
        }
        for c in ordered {
            if c.dataType == 0x03, let s = c.stringValue, !s.isEmpty {
                return s
            }
            if c.dataType == 0x01, c.data != 0, c.data != resId {
                if let nested = resolveBestString(for: c.data, language: preferred, depth: depth + 1) {
                    return nested
                }
            }
        }
        return nil
    }

    public func resolveColor(for resId: UInt32, depth: Int = 0) -> UInt32? {
        guard depth < 6, let candidates = entries[resId], !candidates.isEmpty else { return nil }
        let ordered = candidates.sorted { lhs, rhs in
            lhs.isDefaultConfig && !rhs.isDefaultConfig
        }
        for c in ordered {
            if c.dataType >= 0x1c && c.dataType <= 0x1f {
                return c.data
            }
            if c.dataType == 0x01, c.data != 0, c.data != resId {
                if let nested = resolveColor(for: c.data, depth: depth + 1) {
                    return nested
                }
            }
        }
        return nil
    }

    /// Resolves a drawable/mipmap resource ID into either a raster path, an XML path, or an ARGB color.
    public enum ResolvedDrawable: Sendable {
        case rasterPath(String)
        case xmlPath(String)
        case color(UInt32)
    }

    public func resolveDrawable(for resId: UInt32, preferRaster: Bool = true, depth: Int = 0) -> ResolvedDrawable? {
        guard depth < 6, let candidates = entries[resId], !candidates.isEmpty else { return nil }

        var rasterCandidates: [(path: String, score: Int)] = []
        var xmlCandidates: [(path: String, score: (Int, UInt16))] = []
        var colorCandidate: UInt32?
        var refCandidates: [UInt32] = []

        for c in candidates {
            if c.dataType == 0x03, let path = c.stringValue, !path.isEmpty {
                let lower = path.lowercased()
                // Reserve the low bits for tie-breakers, even for custom DPI values.
                let score = Self.densityScore(c.density) * 4 + (c.isDefaultConfig ? 2 : 0)
                if lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") {
                    rasterCandidates.append((path, score + (lower.hasSuffix(".png") ? 1 : 0)))
                } else if lower.hasSuffix(".xml") {
                    // aapt2 can strip path and color attributes in older compatibility variants.
                    xmlCandidates.append((path, (score, c.sdkVersion)))
                }
            } else if c.dataType >= 0x1c && c.dataType <= 0x1f {
                if colorCandidate == nil || c.isDefaultConfig {
                    colorCandidate = c.data
                }
            } else if c.dataType == 0x01, c.data != 0, c.data != resId {
                refCandidates.append(c.data)
            }
        }

        if preferRaster, let bestRaster = rasterCandidates.max(by: { $0.score < $1.score }) {
            return .rasterPath(bestRaster.path)
        }
        if let bestXML = xmlCandidates.max(by: { $0.score < $1.score }) {
            return .xmlPath(bestXML.path)
        }
        if let bestRaster = rasterCandidates.max(by: { $0.score < $1.score }) {
            return .rasterPath(bestRaster.path)
        }
        if let color = colorCandidate {
            return .color(color)
        }
        for ref in refCandidates {
            if let resolved = resolveDrawable(for: ref, preferRaster: preferRaster, depth: depth + 1) {
                return resolved
            }
        }
        return nil
    }

    private static func densityScore(_ density: UInt16) -> Int {
        switch density {
        case 0xfffe: return Int(UInt16.max) // anydpi wins within its drawable type
        case 0xffff: return 0 // nodpi is unscaled, not a high-resolution variant
        case 0: return 160 // default density is mdpi
        default: return Int(density)
        }
    }

    private static func parsePackageChunk(
        data: Data,
        chunkOffset: Int,
        chunkHeaderSize: Int,
        chunkSize: Int,
        globalStrings: [String],
        outMap: inout [UInt32: [ResolvedResourceValue]]
    ) {
        guard chunkOffset + 12 <= data.count else { return }
        let packageId = u32(data, chunkOffset + 8)
        guard packageId <= 0xFF else { return }

        let packageEnd = chunkOffset + chunkSize
        var offset = chunkOffset + chunkHeaderSize

        while offset + 8 <= packageEnd {
            let subType = u16(data, offset)
            let subHeaderSize = Int(u16(data, offset + 2))
            let subSize = Int(u32(data, offset + 4))
            guard subSize >= 8, offset + subSize <= packageEnd else { break }

            if subType == 0x0201 { // RES_TABLE_TYPE_TYPE
                parseTypeChunk(
                    data: data,
                    chunkOffset: offset,
                    chunkHeaderSize: subHeaderSize,
                    chunkSize: subSize,
                    packageId: packageId,
                    globalStrings: globalStrings,
                    outMap: &outMap
                )
            }

            offset += subSize
        }
    }

    private static func parseTypeChunk(
        data: Data,
        chunkOffset: Int,
        chunkHeaderSize: Int,
        chunkSize: Int,
        packageId: UInt32,
        globalStrings: [String],
        outMap: inout [UInt32: [ResolvedResourceValue]]
    ) {
        // ResTable_type header:
        // 0..8: chunk header
        // 8: id (uint8), 9: flags (uint8), 10..12: reserved
        // 12..16: entryCount (uint32)
        // 16..20: entriesStart (uint32)
        // 20..: ResTable_config (first 4 bytes = configSize)
        guard chunkOffset + 24 <= data.count else { return }
        let typeId = UInt32(data[chunkOffset + 8])
        let flags = data[chunkOffset + 9]
        let isSparse = (flags & 0x01) != 0
        let isOffset16 = (flags & 0x02) != 0

        let entryCount = Int(u32(data, chunkOffset + 12))
        let entriesStart = Int(u32(data, chunkOffset + 16))
        let chunkEnd = chunkOffset + chunkSize

        // Parse ResTable_config density & default check
        let configOffset = chunkOffset + 20
        let configSize = min(Int(u32(data, configOffset)), chunkHeaderSize - 20, chunkEnd - configOffset)
        let sdkVersion = configSize >= 26 ? u16(data, configOffset + 24) : 0
        var density: UInt16 = 0
        // screenType starts at byte 12: orientation (1), touchscreen (1), density (2).
        if configSize >= 16 {
            density = u16(data, configOffset + 14)
        }
        let locale = configSize >= 12 ? u32(data, configOffset + 8) : 0

        let offsetsArrayBase = chunkOffset + chunkHeaderSize
        let entriesBase = chunkOffset + entriesStart

        for i in 0..<entryCount {
            let entryId: UInt32
            let entryRelOffset: Int

            if isSparse {
                let pos = offsetsArrayBase + i * 4
                guard pos + 4 <= chunkEnd else { break }
                entryId = UInt32(u16(data, pos))
                let off16 = u16(data, pos + 2)
                if off16 == 0xFFFF { continue }
                entryRelOffset = Int(off16) * 4
            } else if isOffset16 {
                let pos = offsetsArrayBase + i * 2
                guard pos + 2 <= chunkEnd else { break }
                let off16 = u16(data, pos)
                if off16 == 0xFFFF { continue }
                entryId = UInt32(i)
                entryRelOffset = Int(off16) * 4
            } else {
                let pos = offsetsArrayBase + i * 4
                guard pos + 4 <= chunkEnd else { break }
                let off32 = u32(data, pos)
                if off32 == 0xFFFF_FFFF { continue }
                entryId = UInt32(i)
                entryRelOffset = Int(off32)
            }

            let entryPos = entriesBase + entryRelOffset
            guard entryPos + 8 <= chunkEnd else { continue }

            let entryFlags = u16(data, entryPos + 2)
            let isComplex = (entryFlags & 0x0001) != 0
            let isCompact = (entryFlags & 0x0008) != 0

            if isComplex && !isCompact { continue }

            let dataType: UInt8
            let valueData: UInt32

            if isCompact {
                // Compact ResTable_entry (Android 13+ / aapt2):
                // 0..2: keyIndex (uint16)
                // 2..4: flags (uint16) -> upper byte is value.dataType!
                // 4..8: value.data (uint32)
                dataType = UInt8((entryFlags >> 8) & 0xFF)
                valueData = u32(data, entryPos + 4)
            } else {
                let entrySize = Int(u16(data, entryPos))
                let valPos = entryPos + entrySize
                guard valPos + 8 <= chunkEnd else { continue }
                dataType = data[valPos + 3]
                valueData = u32(data, valPos + 4)
            }

            let resId = (packageId << 24) | (typeId << 16) | entryId
            var strVal: String? = nil
            if dataType == 0x03 {
                let idx = Int(valueData)
                if idx >= 0 && idx < globalStrings.count {
                    strVal = globalStrings[idx]
                }
            }

            let val = ResolvedResourceValue(
                dataType: dataType,
                data: valueData,
                stringValue: strVal,
                density: density,
                sdkVersion: sdkVersion,
                isDefaultConfig: locale == 0 && density == 0,
                locale: locale
            )
            outMap[resId, default: []].append(val)
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

// MARK: - Pure Swift Adaptive Icon & VectorDrawable Renderer

public enum APKIconRenderer {
    public static func renderIconPNG(
        from apkURL: URL,
        manifest: ManifestMetadata,
        size: Int = 256
    ) -> Data? {
        guard let cgImage = renderIconImage(from: apkURL, manifest: manifest, size: size) else {
            return nil
        }
        return encodePNG(cgImage)
    }

    public static func renderIconImage(
        from apkURL: URL,
        manifest: ManifestMetadata,
        size: Int = 256,
        resourceTable: AndroidResourceTable? = nil
    ) -> CGImage? {
        // 1. If we already have a raster path (e.g. from aapt2), try loading it directly
        if let path = manifest.iconPath, isRasterPath(path),
           let data = APKParser.extractZipEntry(from: apkURL, entryName: path),
           let img = decodeCGImage(from: data, maxPixelSize: size) {
            return img
        }

        // 2. Load resources.arsc for pure-Swift resource resolution (works in App Sandbox!)
        let resTable: AndroidResourceTable? = resourceTable ?? {
            guard manifest.iconResId != nil || manifest.iconPath?.lowercased().hasSuffix(".xml") == true else {
                return nil
            }
            guard let arscData = APKParser.extractZipEntry(from: apkURL, entryName: "resources.arsc") else {
                return nil
            }
            return AndroidResourceTable(data: arscData)
        }()

        // 3. Resolve icon via manifest iconResId or iconPath
        if let iconResId = manifest.iconResId, let table = resTable {
            // Try adaptive/vector XML first if high-res raster isn't available, or prefer raster if present
            if let resolved = table.resolveDrawable(for: iconResId, preferRaster: true) {
                if let img = renderResolvedDrawable(resolved, apkURL: apkURL, resTable: table, size: size) {
                    return img
                }
            }
        }

        if let xmlPath = manifest.iconPath, xmlPath.lowercased().hasSuffix(".xml"),
           let xmlData = APKParser.extractZipEntry(from: apkURL, entryName: xmlPath) {
            if let img = renderBinaryDrawableXML(xmlData, apkURL: apkURL, resTable: resTable, size: size) {
                return img
            }
        }

        // 4. Fallback: scan ZIP for highest-density ic_launcher raster icon
        let entries = APKParser.listZipEntries(from: apkURL)
        let candidates = entries.filter { entry in
            let lower = entry.name.lowercased()
            guard isRasterPath(lower) else { return false }
            return lower.contains("ic_launcher") && !lower.contains("foreground") && !lower.contains("background") && !lower.contains("monochrome")
        }
        // A broken highest-density entry should not hide the other sizes.
        let ranked = candidates.map { ($0, rasterDensityScore($0.name)) }.sorted { $0.1 > $1.1 }
        for (entry, _) in ranked.prefix(4) {
            if let data = APKParser.extractZipEntry(from: apkURL, entry: entry),
               let img = decodeCGImage(from: data, maxPixelSize: size) {
                return img
            }
        }

        return nil
    }

    private static func renderResolvedDrawable(
        _ resolved: AndroidResourceTable.ResolvedDrawable,
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int,
        depth: Int = 0
    ) -> CGImage? {
        switch resolved {
        case .rasterPath(let path):
            guard let data = APKParser.extractZipEntry(from: apkURL, entryName: path) else { return nil }
            return decodeCGImage(from: data, maxPixelSize: size)
        case .xmlPath(let path):
            guard let xmlData = APKParser.extractZipEntry(from: apkURL, entryName: path) else { return nil }
            return renderBinaryDrawableXML(xmlData, apkURL: apkURL, resTable: resTable, size: size, depth: depth)
        case .color(let argb):
            return renderSolidColor(argb: argb, size: size)
        }
    }

    // MARK: - Binary XML Drawable (<adaptive-icon>, <vector>, <shape>)

    private struct BinaryXMLNode {
        let name: String
        let attributes: [String: (rawString: String?, dataType: UInt8, data: UInt32)]
        var children: [BinaryXMLNode] = []
    }

    private static func renderBinaryDrawableXML(
        _ xmlData: Data,
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int,
        depth: Int = 0
    ) -> CGImage? {
        guard let root = parseBinaryXMLTree(data: xmlData) else { return nil }
        return renderNode(root, apkURL: apkURL, resTable: resTable, size: size, depth: depth)
    }

    private static func renderNode(
        _ node: BinaryXMLNode,
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int,
        depth: Int
    ) -> CGImage? {
        // Resource references can cycle across files, including through nested insets.
        guard depth < 12, (1...4096).contains(size) else { return nil }
        switch node.name {
        case "adaptive-icon":
            return renderAdaptiveIcon(root: node, apkURL: apkURL, resTable: resTable, size: size, depth: depth)
        case "vector":
            return renderVectorDrawable(root: node, apkURL: apkURL, resTable: resTable, size: size)
        case "shape":
            return renderShapeDrawable(root: node, resTable: resTable, size: size)
        case "foreground", "background", "inset":
            // A layer may contain either a resource reference or an inline drawable.
            let child: CGImage?
            if let attr = node.attributes["drawable"] {
                child = renderDrawableAttribute(attr, apkURL: apkURL, resTable: resTable, size: size, depth: depth + 1)
            } else if let nested = node.children.first {
                child = renderNode(nested, apkURL: apkURL, resTable: resTable, size: size, depth: depth + 1)
            } else {
                return nil
            }
            guard let child, node.name == "inset", let inset = node.attributes["inset"],
                  inset.dataType == 0x06, let fraction = readFloatAttribute(inset), fraction != 0 else { return child }
            guard fraction >= 0, fraction < 0.5, let ctx = makeBitmapContext(size: size) else { return nil }
            let padding = CGFloat(size) * CGFloat(fraction)
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            ctx.interpolationQuality = .high
            ctx.draw(child, in: bounds.insetBy(dx: padding, dy: padding))
            return ctx.makeImage()
        default:
            return nil
        }
    }

    private static func renderAdaptiveIcon(
        root: BinaryXMLNode,
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int,
        depth: Int
    ) -> CGImage? {
        // Keep the launcher crop outside the insets applied to each drawable layer.
        let layerSize = Int(Double(size) * 1.42)
        func layer(_ name: String) -> CGImage? {
            guard let node = root.children.first(where: { $0.name == name }) else { return nil }
            return renderNode(node, apkURL: apkURL, resTable: resTable, size: layerSize, depth: depth + 1)
        }

        // A background on its own would produce a blank swatch instead of an app icon.
        guard let fgImage = layer("foreground") else { return nil }

        guard let ctx = makeBitmapContext(size: size) else { return nil }
        let s = CGFloat(size)
        let ls = CGFloat(layerSize)
        let offset = (s - ls) / 2.0
        let drawRect = CGRect(x: offset, y: offset, width: ls, height: ls)

        if let bg = layer("background") {
            ctx.draw(bg, in: drawRect)
        } else {
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }

        ctx.draw(fgImage, in: drawRect)

        return ctx.makeImage()
    }

    private static func renderDrawableAttribute(
        _ attr: (rawString: String?, dataType: UInt8, data: UInt32),
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int,
        depth: Int
    ) -> CGImage? {
        if attr.dataType >= 0x1c && attr.dataType <= 0x1f {
            return renderSolidColor(argb: attr.data, size: size)
        }
        if attr.dataType == 0x01, let table = resTable,
           let resolved = table.resolveDrawable(for: attr.data, preferRaster: false) {
            return renderResolvedDrawable(resolved, apkURL: apkURL, resTable: resTable, size: size, depth: depth)
        }
        if let str = attr.rawString, !str.isEmpty {
            if str.hasPrefix("#"), let argb = parseHexColor(str) {
                return renderSolidColor(argb: argb, size: size)
            }
            if let data = APKParser.extractZipEntry(from: apkURL, entryName: str) {
                if str.lowercased().hasSuffix(".xml") {
                    return renderBinaryDrawableXML(data, apkURL: apkURL, resTable: resTable, size: size, depth: depth)
                }
                return decodeCGImage(from: data, maxPixelSize: size)
            }
        }
        return nil
    }

    private static func renderShapeDrawable(
        root: BinaryXMLNode,
        resTable: AndroidResourceTable?,
        size: Int
    ) -> CGImage? {
        for child in root.children where child.name == "solid" {
            if let colorAttr = child.attributes["color"],
               let argb = resolveColorAttribute(colorAttr, resTable: resTable) {
                return renderSolidColor(argb: argb, size: size)
            }
        }
        for child in root.children where child.name == "gradient" {
            let startC = child.attributes["startColor"].flatMap { resolveColorAttribute($0, resTable: resTable) }
            let endC = child.attributes["endColor"].flatMap { resolveColorAttribute($0, resTable: resTable) }
            if let sc = startC, let ec = endC, let ctx = makeBitmapContext(size: size) {
                let colors = [cgColor(fromARGB: sc), cgColor(fromARGB: ec)] as CFArray
                if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    let s = CGFloat(size)
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
                    return ctx.makeImage()
                }
            }
        }
        return nil
    }

    private struct LinearFill {
        let gradient: CGGradient
        let start: CGPoint
        let end: CGPoint
    }

    // aapt2 stores inline vector gradients in separate binary XML resources.
    private static func linearFill(from data: Data, table: AndroidResourceTable) -> LinearFill? {
        guard let root = parseBinaryXMLTree(data: data), root.name == "gradient",
              (root.attributes["type"]?.data ?? 0) == 0 else { return nil }
        func point(_ prefix: String) -> CGPoint {
            CGPoint(x: CGFloat(readFloatAttribute(root.attributes[prefix + "X"]) ?? 0),
                    y: CGFloat(readFloatAttribute(root.attributes[prefix + "Y"]) ?? 0))
        }
        let start = point("start"), end = point("end")
        guard start != end, start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return nil }

        var colors: [CGColor] = []
        var offsets: [CGFloat] = []
        for item in root.children where item.name == "item" {
            guard let attr = item.attributes["color"], let color = resolveColorAttribute(attr, resTable: table),
                  let offset = readFloatAttribute(item.attributes["offset"]), (0...1).contains(offset),
                  CGFloat(offset) >= (offsets.last ?? 0) else { return nil }
            colors.append(cgColor(fromARGB: color))
            offsets.append(CGFloat(offset))
        }
        if colors.isEmpty {
            for (name, offset) in [("startColor", 0.0), ("centerColor", 0.5), ("endColor", 1.0)] {
                if name == "centerColor" && root.attributes[name] == nil { continue }
                guard let attr = root.attributes[name],
                      let color = resolveColorAttribute(attr, resTable: table) else { return nil }
                colors.append(cgColor(fromARGB: color))
                offsets.append(CGFloat(offset))
            }
        }
        guard colors.count >= 2, colors.contains(where: { $0.alpha > 0 }),
              let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray, locations: offsets) else { return nil }
        return LinearFill(gradient: gradient, start: start, end: end)
    }

    private static func renderVectorDrawable(
        root: BinaryXMLNode,
        apkURL: URL,
        resTable: AndroidResourceTable?,
        size: Int
    ) -> CGImage? {
        let vw = readFloatAttribute(root.attributes["viewportWidth"]) ?? 24.0
        let vh = readFloatAttribute(root.attributes["viewportHeight"]) ?? 24.0
        guard vw > 0, vh > 0, let ctx = makeBitmapContext(size: size) else { return nil }

        let s = CGFloat(size)
        // Flip CoreGraphics Y axis to match Android/SVG top-left origin
        ctx.translateBy(x: 0, y: s)
        ctx.scaleBy(x: s / CGFloat(vw), y: -s / CGFloat(vh))

        // Share lookups across groups, limiting the work a single icon can request.
        var fills: [UInt32: LinearFill?] = [:]
        lazy var entries = APKParser.listZipEntries(from: apkURL)
        func gradient(_ id: UInt32) -> LinearFill? {
            if let cached = fills[id] { return cached }
            guard fills.count < 32, let table = resTable else { return nil }
            var fill: LinearFill?
            if case let .xmlPath(path)? = table.resolveDrawable(for: id, preferRaster: false),
               let entry = entries.first(where: { $0.name == path }),
               entry.uncompressedSize <= 262144, entry.compressedSize <= 262144,
               let data = APKParser.extractZipEntry(from: apkURL, entry: entry) {
                fill = linearFill(from: data, table: table)
            }
            fills.updateValue(fill, forKey: id)
            return fill
        }
        guard drawVectorChildren(root.children, in: ctx, resTable: resTable, gradient: gradient) else { return nil }
        return ctx.makeImage()
    }

    private static func drawVectorChildren(
        _ children: [BinaryXMLNode],
        in ctx: CGContext,
        resTable: AndroidResourceTable?,
        gradient: (UInt32) -> LinearFill?
    ) -> Bool {
        var painted = false
        for node in children {
            if node.name == "group" {
                ctx.saveGState()
                let tx = CGFloat(readFloatAttribute(node.attributes["translateX"]) ?? 0)
                let ty = CGFloat(readFloatAttribute(node.attributes["translateY"]) ?? 0)
                let px = CGFloat(readFloatAttribute(node.attributes["pivotX"]) ?? 0)
                let py = CGFloat(readFloatAttribute(node.attributes["pivotY"]) ?? 0)
                let sx = CGFloat(readFloatAttribute(node.attributes["scaleX"]) ?? 1)
                let sy = CGFloat(readFloatAttribute(node.attributes["scaleY"]) ?? 1)
                let rot = CGFloat(readFloatAttribute(node.attributes["rotation"]) ?? 0)

                ctx.translateBy(x: tx + px, y: ty + py)
                if rot != 0 { ctx.rotate(by: rot * .pi / 180.0) }
                if sx != 1 || sy != 1 { ctx.scaleBy(x: sx, y: sy) }
                ctx.translateBy(x: -px, y: -py)

                if drawVectorChildren(node.children, in: ctx, resTable: resTable, gradient: gradient) { painted = true }
                ctx.restoreGState()
            } else if node.name == "clip-path" {
                if let pathData = node.attributes["pathData"]?.rawString,
                   let cgPath = parseSVGPath(pathData) {
                    ctx.addPath(cgPath)
                    ctx.clip()
                }
            } else if node.name == "path" {
                guard let pathData = node.attributes["pathData"]?.rawString,
                      let cgPath = parseSVGPath(pathData) else { continue }

                if let fillAttr = node.attributes["fillColor"] {
                    let alpha = CGFloat(readFloatAttribute(node.attributes["fillAlpha"]) ?? 1.0)
                    ctx.saveGState()
                    let isEvenOdd = (node.attributes["fillType"]?.data == 1) || (node.attributes["fillType"]?.rawString == "evenOdd")
                    let rule: CGPathFillRule = isEvenOdd ? .evenOdd : .winding
                    if let argb = resolveColorAttribute(fillAttr, resTable: resTable) {
                        if argb >> 24 != 0 && alpha > 0 { painted = true }
                        ctx.setFillColor(cgColor(fromARGB: argb, alphaMultiplier: alpha))
                        ctx.addPath(cgPath)
                        ctx.fillPath(using: rule)
                    } else if fillAttr.dataType == 0x01, alpha > 0, let fill = gradient(fillAttr.data) {
                        ctx.setAlpha(min(alpha, 1))
                        ctx.addPath(cgPath)
                        ctx.clip(using: rule)
                        ctx.drawLinearGradient(fill.gradient, start: fill.start, end: fill.end,
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                        painted = true
                    }
                    ctx.restoreGState()
                }

                if let strokeAttr = node.attributes["strokeColor"],
                   let argb = resolveColorAttribute(strokeAttr, resTable: resTable) {
                    let strokeWidth = CGFloat(readFloatAttribute(node.attributes["strokeWidth"]) ?? 1.0)
                    if strokeWidth > 0 {
                        let alpha = CGFloat(readFloatAttribute(node.attributes["strokeAlpha"]) ?? 1.0)
                        if argb >> 24 != 0 && alpha > 0 { painted = true }
                        ctx.saveGState()
                        ctx.setStrokeColor(cgColor(fromARGB: argb, alphaMultiplier: alpha))
                        ctx.setLineWidth(strokeWidth)
                        if let cap = node.attributes["strokeLineCap"]?.data {
                            ctx.setLineCap(cap == 1 ? .round : (cap == 2 ? .square : .butt))
                        }
                        if let join = node.attributes["strokeLineJoin"]?.data {
                            ctx.setLineJoin(join == 1 ? .round : (join == 2 ? .bevel : .miter))
                        }
                        ctx.addPath(cgPath)
                        ctx.strokePath()
                        ctx.restoreGState()
                    }
                }
            }
        }
        return painted
    }

    // MARK: - Complete SVG Path Data Parser

    public static func parseSVGPath(_ pathData: String) -> CGPath? {
        let path = CGMutablePath()
        let chars = Array(pathData.unicodeScalars)
        var i = 0
        var cmd: Character = " "
        var cx: CGFloat = 0
        var cy: CGFloat = 0
        var startX: CGFloat = 0
        var startY: CGFloat = 0
        var lastControlX: CGFloat = 0
        var lastControlY: CGFloat = 0
        var lastCmd: Character = " "

        func skipSeparators() {
            while i < chars.count {
                let c = chars[i]
                if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," {
                    i += 1
                } else {
                    break
                }
            }
        }

        func hasNumber() -> Bool {
            skipSeparators()
            guard i < chars.count else { return false }
            let c = chars[i]
            return (c >= "0" && c <= "9") || c == "+" || c == "-" || c == "."
        }

        func readNumber() -> CGFloat? {
            skipSeparators()
            guard i < chars.count else { return nil }
            let start = i
            if chars[i] == "+" || chars[i] == "-" { i += 1 }
            var seenDot = false
            var seenDigits = false
            while i < chars.count {
                let c = chars[i]
                if c >= "0" && c <= "9" {
                    seenDigits = true
                    i += 1
                } else if c == "." && !seenDot {
                    seenDot = true
                    i += 1
                } else {
                    break
                }
            }
            guard seenDigits else { i = start; return nil }
            if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
                let expPos = i
                i += 1
                if i < chars.count && (chars[i] == "+" || chars[i] == "-") { i += 1 }
                var expDigits = false
                while i < chars.count && chars[i] >= "0" && chars[i] <= "9" {
                    expDigits = true
                    i += 1
                }
                if !expDigits { i = expPos }
            }
            let str = String(String.UnicodeScalarView(chars[start..<i]))
            return Double(str).map { CGFloat($0) }
        }

        func readFlag() -> Bool? {
            skipSeparators()
            guard i < chars.count else { return nil }
            if chars[i] == "0" { i += 1; return false }
            if chars[i] == "1" { i += 1; return true }
            return nil
        }

        while i < chars.count {
            skipSeparators()
            guard i < chars.count else { break }

            let scalar = chars[i]
            if (scalar >= "A" && scalar <= "Z") || (scalar >= "a" && scalar <= "z") {
                cmd = Character(scalar)
                i += 1
            } else if cmd == " " {
                break
            }

            switch cmd {
            case "M", "m":
                guard let x = readNumber(), let y = readNumber() else { break }
                if cmd == "m" { cx += x; cy += y } else { cx = x; cy = y }
                path.move(to: CGPoint(x: cx, y: cy))
                startX = cx; startY = cy
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd
                // Subsequent coordinate pairs are implicit L / l
                cmd = (cmd == "m") ? "l" : "L"

            case "L", "l":
                guard let x = readNumber(), let y = readNumber() else { break }
                if cmd == "l" { cx += x; cy += y } else { cx = x; cy = y }
                path.addLine(to: CGPoint(x: cx, y: cy))
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd

            case "H", "h":
                guard let x = readNumber() else { break }
                cx = (cmd == "h") ? cx + x : x
                path.addLine(to: CGPoint(x: cx, y: cy))
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd

            case "V", "v":
                guard let y = readNumber() else { break }
                cy = (cmd == "v") ? cy + y : y
                path.addLine(to: CGPoint(x: cx, y: cy))
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd

            case "C", "c":
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == "c")
                let c1 = CGPoint(x: rel ? cx + x1 : x1, y: rel ? cy + y1 : y1)
                let c2 = CGPoint(x: rel ? cx + x2 : x2, y: rel ? cy + y2 : y2)
                let end = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControlX = c2.x; lastControlY = c2.y
                cx = end.x; cy = end.y
                lastCmd = cmd

            case "S", "s":
                guard let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == "s")
                let isPrevCubic = (lastCmd == "C" || lastCmd == "c" || lastCmd == "S" || lastCmd == "s")
                let c1 = isPrevCubic
                    ? CGPoint(x: 2 * cx - lastControlX, y: 2 * cy - lastControlY)
                    : CGPoint(x: cx, y: cy)
                let c2 = CGPoint(x: rel ? cx + x2 : x2, y: rel ? cy + y2 : y2)
                let end = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControlX = c2.x; lastControlY = c2.y
                cx = end.x; cy = end.y
                lastCmd = cmd

            case "Q", "q":
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == "q")
                let c1 = CGPoint(x: rel ? cx + x1 : x1, y: rel ? cy + y1 : y1)
                let end = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
                path.addQuadCurve(to: end, control: c1)
                lastControlX = c1.x; lastControlY = c1.y
                cx = end.x; cy = end.y
                lastCmd = cmd

            case "T", "t":
                guard let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == "t")
                let isPrevQuad = (lastCmd == "Q" || lastCmd == "q" || lastCmd == "T" || lastCmd == "t")
                let c1 = isPrevQuad
                    ? CGPoint(x: 2 * cx - lastControlX, y: 2 * cy - lastControlY)
                    : CGPoint(x: cx, y: cy)
                let end = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
                path.addQuadCurve(to: end, control: c1)
                lastControlX = c1.x; lastControlY = c1.y
                cx = end.x; cy = end.y
                lastCmd = cmd

            case "A", "a":
                guard let rx = readNumber(), let ry = readNumber(),
                      let xAxisRot = readNumber(),
                      let largeArc = readFlag(), let sweep = readFlag(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == "a")
                let ex = rel ? cx + x : x
                let ey = rel ? cy + y : y
                addEllipticalArc(
                    to: path,
                    from: CGPoint(x: cx, y: cy),
                    to: CGPoint(x: ex, y: ey),
                    rx: rx,
                    ry: ry,
                    angleDeg: xAxisRot,
                    largeArc: largeArc,
                    sweep: sweep
                )
                cx = ex; cy = ey
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd

            case "Z", "z":
                path.closeSubpath()
                cx = startX; cy = startY
                lastControlX = cx; lastControlY = cy
                lastCmd = cmd
                if !hasNumber() { cmd = " " }

            default:
                cmd = " "
            }
        }

        return path.isEmpty ? nil : path
    }

    private static func addEllipticalArc(
        to path: CGMutablePath,
        from p0: CGPoint,
        to p1: CGPoint,
        rx rawRx: CGFloat,
        ry rawRy: CGFloat,
        angleDeg: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p0 == p1 { return }
        var rx = abs(rawRx)
        var ry = abs(rawRy)
        if rx < 1e-6 || ry < 1e-6 {
            path.addLine(to: p1)
            return
        }

        let phi = angleDeg * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (p0.x - p1.x) / 2.0
        let dy2 = (p0.y - p1.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let scale = sqrt(lambda)
            rx *= scale
            ry *= scale
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let coef = (largeArc == sweep ? -1.0 : 1.0) * sqrt(den > 0 ? num / den : 0)
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2.0

        func vecAngle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            let clamped = max(-1.0, min(1.0, len > 0 ? dot / len : 0))
            let sign: CGFloat = (ux * vy - uy * vx < 0) ? -1.0 : 1.0
            return sign * acos(clamped)
        }

        let theta1 = vecAngle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var dTheta = vecAngle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        else if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / CGFloat(segments)
        let t = (4.0 / 3.0) * tan(delta / 4.0)

        var angle = theta1
        for _ in 0..<segments {
            let nextAngle = angle + delta
            let cosA = cos(angle), sinA = sin(angle)
            let cosB = cos(nextAngle), sinB = sin(nextAngle)

            let e1x = rx * (cosA - t * sinA)
            let e1y = ry * (sinA + t * cosA)
            let e2x = rx * (cosB + t * sinB)
            let e2y = ry * (sinB - t * cosB)
            let ex = rx * cosB
            let ey = ry * sinB

            let c1 = CGPoint(x: cx + cosPhi * e1x - sinPhi * e1y, y: cy + sinPhi * e1x + cosPhi * e1y)
            let c2 = CGPoint(x: cx + cosPhi * e2x - sinPhi * e2y, y: cy + sinPhi * e2x + cosPhi * e2y)
            let end = CGPoint(x: cx + cosPhi * ex - sinPhi * ey, y: cy + sinPhi * ex + cosPhi * ey)
            path.addCurve(to: end, control1: c1, control2: c2)
            angle = nextAngle
        }
    }

    // MARK: - Binary XML Tree Parser

    private static func parseBinaryXMLTree(data: Data) -> BinaryXMLNode? {
        guard data.count >= 8 else { return nil }
        guard u16(data, 0) == 0x0003 else { return nil }
        let headerSize = Int(u16(data, 2))

        var strings: [String] = []
        var stack: [BinaryXMLNode] = []
        var root: BinaryXMLNode?
        var offset = headerSize

        while offset + 8 <= data.count {
            let chunkType = u16(data, offset)
            let chunkHeaderSize = Int(u16(data, offset + 2))
            let chunkSize = Int(u32(data, offset + 4))
            guard chunkSize >= 8, offset + chunkSize <= data.count else { break }

            if chunkType == 0x0001 {
                strings = APKParser.parseStringPool(data: data, chunkOffset: offset, chunkSize: chunkSize)
            } else if chunkType == 0x0102 { // START_ELEMENT
                let bodyOffset = offset + chunkHeaderSize
                guard bodyOffset + 20 <= offset + chunkSize else {
                    offset += chunkSize
                    continue
                }
                let nameIdx = Int(Int32(bitPattern: u32(data, bodyOffset + 4)))
                let elemName = (nameIdx >= 0 && nameIdx < strings.count) ? strings[nameIdx] : ""
                let attrStart = Int(u16(data, bodyOffset + 8))
                let attrSize = Int(u16(data, bodyOffset + 10))
                let attrCount = Int(u16(data, bodyOffset + 12))
                let attrsBase = bodyOffset + attrStart

                var attrs: [String: (rawString: String?, dataType: UInt8, data: UInt32)] = [:]
                for i in 0..<attrCount {
                    let attrOffset = attrsBase + i * attrSize
                    guard attrOffset + 20 <= offset + chunkSize else { break }
                    let attrNameIdx = Int(Int32(bitPattern: u32(data, attrOffset + 4)))
                    let rawValueIdx = Int(Int32(bitPattern: u32(data, attrOffset + 8)))
                    let dataType = data[attrOffset + 15]
                    let typedData = u32(data, attrOffset + 16)
                    guard attrNameIdx >= 0 && attrNameIdx < strings.count else { continue }
                    let attrName = strings[attrNameIdx]

                    var rawStr: String? = nil
                    if rawValueIdx >= 0 && rawValueIdx < strings.count {
                        rawStr = strings[rawValueIdx]
                    } else if dataType == 0x03 {
                        let idx = Int(typedData)
                        if idx >= 0 && idx < strings.count { rawStr = strings[idx] }
                    }
                    attrs[attrName] = (rawStr, dataType, typedData)
                }

                stack.append(BinaryXMLNode(name: elemName, attributes: attrs))
            } else if chunkType == 0x0103 { // END_ELEMENT
                if let finished = stack.popLast() {
                    if stack.isEmpty {
                        root = finished
                    } else {
                        stack[stack.count - 1].children.append(finished)
                    }
                }
            }

            offset += chunkSize
        }

        return root ?? stack.first
    }

    // MARK: - Helpers

    private static func readFloatAttribute(_ attr: (rawString: String?, dataType: UInt8, data: UInt32)?) -> Float? {
        guard let attr = attr else { return nil }
        if attr.dataType == 0x04 {
            return Float(bitPattern: attr.data)
        }
        if attr.dataType == 0x10 || attr.dataType == 0x11 {
            return Float(Int32(bitPattern: attr.data))
        }
        if attr.dataType == 0x05 || attr.dataType == 0x06 { // TYPE_DIMENSION or TYPE_FRACTION
            let mantissa = Int32(bitPattern: attr.data) >> 8
            let radix = (attr.data >> 4) & 0x03
            let shifts: [Float] = [1.0, 1.0 / 128.0, 1.0 / 32768.0, 1.0 / 8388608.0]
            return Float(mantissa) * shifts[Int(radix)]
        }
        if let s = attr.rawString {
            return Float(s)
        }
        return nil
    }

    private static func resolveColorAttribute(
        _ attr: (rawString: String?, dataType: UInt8, data: UInt32),
        resTable: AndroidResourceTable?
    ) -> UInt32? {
        if attr.dataType >= 0x1c && attr.dataType <= 0x1f {
            return attr.data
        }
        if attr.dataType == 0x01, let table = resTable {
            return table.resolveColor(for: attr.data)
        }
        if let s = attr.rawString, s.hasPrefix("#") {
            return parseHexColor(s)
        }
        return nil
    }

    private static func parseHexColor(_ hex: String) -> UInt32? {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let val = UInt32(clean, radix: 16) else { return nil }
        switch clean.count {
        case 6: return 0xFF00_0000 | val
        case 8: return val
        default: return nil
        }
    }

    private static func cgColor(fromARGB argb: UInt32, alphaMultiplier: CGFloat = 1.0) -> CGColor {
        let a = CGFloat((argb >> 24) & 0xFF) / 255.0 * alphaMultiplier
        let r = CGFloat((argb >> 16) & 0xFF) / 255.0
        let g = CGFloat((argb >> 8) & 0xFF) / 255.0
        let b = CGFloat(argb & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: a)
    }

    private static func renderSolidColor(argb: UInt32, size: Int) -> CGImage? {
        guard let ctx = makeBitmapContext(size: size) else { return nil }
        ctx.setFillColor(cgColor(fromARGB: argb))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()
    }

    private static func makeBitmapContext(size: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    static func decodeCGImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func isRasterPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")
    }

    private static func rasterDensityScore(_ path: String) -> Int {
        let lower = path.lowercased()
        var score = 0
        if lower.contains("xxxhdpi") || lower.contains("640") { score += 60 }
        else if lower.contains("xxhdpi") || lower.contains("480") { score += 50 }
        else if lower.contains("xhdpi") || lower.contains("320") { score += 40 }
        else if lower.contains("hdpi") || lower.contains("240") { score += 30 }
        else if lower.contains("mdpi") || lower.contains("160") { score += 20 }
        if lower.contains("mipmap") { score += 10 }
        if lower.hasSuffix(".png") { score += 5 }
        return score
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
