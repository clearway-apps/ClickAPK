import Foundation
import CoreGraphics
import ImageIO
import ClickAPKCore

var passed = 0
var failed = 0

func assertTrue(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    if lhs == rhs {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(file):\(line)]: \(message) (expected \(rhs), got \(lhs))\n", stderr)
    }
}

func runTest(_ name: String, _ block: () throws -> Void) {
    do {
        try block()
        print("  ✓ \(name)")
    } catch {
        failed += 1
        fputs("  ✗ \(name): threw \(error)\n", stderr)
    }
}

func runAsyncTest(_ name: String, _ block: @escaping () async throws -> Void) {
    let sem = DispatchSemaphore(value: 0)
    Task {
        do {
            try await block()
            print("  ✓ \(name)")
        } catch {
            failed += 1
            fputs("  ✗ \(name): threw \(error)\n", stderr)
        }
        sem.signal()
    }
    sem.wait()
}

func appendUInt16(_ data: inout Data, _ v: UInt16) {
    data.append(UInt8(v & 0xFF))
    data.append(UInt8((v >> 8) & 0xFF))
}

func appendUInt32(_ data: inout Data, _ v: UInt32) {
    data.append(UInt8(v & 0xFF))
    data.append(UInt8((v >> 8) & 0xFF))
    data.append(UInt8((v >> 16) & 0xFF))
    data.append(UInt8((v >> 24) & 0xFF))
}

func makeStringPool(_ strings: [String]) -> Data {
    var stringBytes = Data()
    var offsets: [UInt32] = []
    for s in strings {
        offsets.append(UInt32(stringBytes.count))
        let utf8 = Array(s.utf8)
        stringBytes.append(UInt8(s.utf16.count))
        stringBytes.append(UInt8(utf8.count))
        stringBytes.append(contentsOf: utf8)
        stringBytes.append(0)
    }
    while stringBytes.count % 4 != 0 { stringBytes.append(0) }

    let spHeaderSize: UInt16 = 28
    let offsetsSize = strings.count * 4
    let stringsStart = UInt32(Int(spHeaderSize) + offsetsSize)
    let spChunkSize = UInt32(Int(stringsStart) + stringBytes.count)

    var spChunk = Data()
    appendUInt16(&spChunk, 0x0001)
    appendUInt16(&spChunk, spHeaderSize)
    appendUInt32(&spChunk, spChunkSize)
    appendUInt32(&spChunk, UInt32(strings.count))
    appendUInt32(&spChunk, 0)
    appendUInt32(&spChunk, 1 << 8)
    appendUInt32(&spChunk, stringsStart)
    appendUInt32(&spChunk, 0)
    for off in offsets { appendUInt32(&spChunk, off) }
    spChunk.append(stringBytes)
    return spChunk
}

func makeMinimalAXML(
    strings: [String],
    containerDepth: Int = 1,
    elements: [(nameIdx: Int32, attributes: [(nameIdx: Int32, rawValueIdx: Int32, dataType: UInt8, data: UInt32)])]
) -> Data {
    let spChunk = makeStringPool(strings)
    var elemChunks = Data()
    // The first elements are nested containers. The remaining leaves are siblings.
    func endElement(_ nameIdx: Int32) {
        appendUInt16(&elemChunks, 0x0103)
        appendUInt16(&elemChunks, 16)
        for word: UInt32 in [24, 1, .max, .max, UInt32(bitPattern: nameIdx)] { appendUInt32(&elemChunks, word) }
    }
    for (index, elem) in elements.enumerated() {
        let elemHeaderSize: UInt16 = 16
        let attrStart: UInt16 = 20
        let attrSize: UInt16 = 20
        let elemBodySize = Int(attrStart) + elem.attributes.count * Int(attrSize)
        let elemChunkSize = UInt32(Int(elemHeaderSize) + elemBodySize)

        appendUInt16(&elemChunks, 0x0102)
        appendUInt16(&elemChunks, elemHeaderSize)
        appendUInt32(&elemChunks, elemChunkSize)
        appendUInt32(&elemChunks, 1)
        appendUInt32(&elemChunks, 0xFFFF_FFFF)
        appendUInt32(&elemChunks, 0xFFFF_FFFF)
        appendUInt32(&elemChunks, UInt32(bitPattern: elem.nameIdx))
        appendUInt16(&elemChunks, attrStart)
        appendUInt16(&elemChunks, attrSize)
        appendUInt16(&elemChunks, UInt16(elem.attributes.count))
        appendUInt16(&elemChunks, 0)
        appendUInt16(&elemChunks, 0)
        appendUInt16(&elemChunks, 0)

        for attr in elem.attributes {
            appendUInt32(&elemChunks, 0xFFFF_FFFF)
            appendUInt32(&elemChunks, UInt32(bitPattern: attr.nameIdx))
            appendUInt32(&elemChunks, UInt32(bitPattern: attr.rawValueIdx))
            appendUInt16(&elemChunks, 8)
            elemChunks.append(0)
            elemChunks.append(attr.dataType)
            appendUInt32(&elemChunks, attr.data)
        }
        if index >= containerDepth { endElement(elem.nameIdx) }
    }
    for elem in elements.prefix(containerDepth).reversed() { endElement(elem.nameIdx) }

    let totalSize = UInt32(8 + spChunk.count + elemChunks.count)
    var out = Data()
    appendUInt16(&out, 0x0003)
    appendUInt16(&out, 8)
    appendUInt32(&out, totalSize)
    out.append(spChunk)
    out.append(elemChunks)
    return out
}

// One TYPE_STRING resource (0x7f010000) with a compact ResTable_entry per configuration.
func makeStringResourceTable(_ variants: [(density: UInt16, value: String, sdk: UInt16)], locales: [String] = []) -> Data {
    let strings = makeStringPool(variants.map(\.value))
    var types = Data()
    for (index, variant) in variants.enumerated() {
        appendUInt16(&types, 0x0201)
        appendUInt16(&types, 48) // ResTable_type header including config
        appendUInt32(&types, 60)
        appendUInt32(&types, 1) // type ID, flags, reserved
        appendUInt32(&types, 1) // entry count
        appendUInt32(&types, 52) // entriesStart
        appendUInt32(&types, 28) // ResTable_config size
        appendUInt32(&types, 0) // MCC and MNC
        let locale = locales.isEmpty ? [] : Array(locales[index].utf8)
        types.append(contentsOf: locale)
        types.append(Data(count: 4 - locale.count))
        appendUInt16(&types, 0) // orientation and touchscreen
        appendUInt16(&types, variant.density)
        appendUInt32(&types, 0) // keyboard, navigation and input flags
        appendUInt32(&types, 0) // screen width and height
        appendUInt16(&types, variant.sdk)
        appendUInt16(&types, 0) // minor version
        appendUInt32(&types, 0) // entry offset
        appendUInt16(&types, 0) // key index
        appendUInt16(&types, 0x0308) // TYPE_STRING, FLAG_COMPACT
        appendUInt32(&types, UInt32(index))
    }
    var table = Data()
    appendUInt16(&table, 0x0002)
    appendUInt16(&table, 12)
    appendUInt32(&table, UInt32(12 + strings.count + 288 + types.count))
    appendUInt32(&table, 1)
    table.append(strings)
    appendUInt16(&table, 0x0200)
    appendUInt16(&table, 288)
    appendUInt32(&table, UInt32(288 + types.count))
    appendUInt32(&table, 0x7f)
    table.append(Data(count: 288 - 12))
    table.append(types)
    return table
}

func makeTestIcon(at icon: URL) throws {
    guard let context = CGContext(data: nil, width: 256, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let output = CGImageDestinationCreateWithURL(icon as CFURL, "public.png" as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    context.fillEllipse(in: CGRect(x: 16, y: 16, width: 224, height: 96))
    CGImageDestinationAddImage(output, context.makeImage()!, nil)
    assertTrue(CGImageDestinationFinalize(output), "Write valid rectangular PNG")
}

func makeZip(at zipURL: URL, workingDir: URL, entries: [String]) throws {
    let zipProc = Process()
    zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zipProc.currentDirectoryURL = workingDir
    zipProc.arguments = ["-q", zipURL.path] + entries
    try zipProc.run()
    zipProc.waitUntilExit()
    assertEqual(zipProc.terminationStatus, 0, "zip exited 0")
}

print("Running ClickAPK Core Test Suite...")

runTest("parseADBDevicesOutput") {
    let output = """
    * daemon not running; starting now at tcp:5037
    * daemon started successfully
    List of devices attached
    R5CW123456A            device usb:1-1 product:dm1qxxx model:SM_S9110 device:dm1q transport_id:1
    emulator-5554          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a transport_id:2
    192.168.1.88:5555      unauthorized transport_id:3
    ABCD9999               offline transport_id:4
    """

    let devices = ADBService.parseDevicesOutput(output)
    assertEqual(devices.count, 4)
    assertEqual(devices[0].serial, "R5CW123456A")
    assertEqual(devices[0].state, .device)
    assertEqual(devices[0].displayName, "SM S9110")
    assertEqual(devices[0].transportId, "1")
    assertTrue(devices[1].isEmulator, "is emulator")
    assertTrue(devices[2].isNetworkDevice, "is network")
    assertEqual(devices[3].state, .offline)
}

runTest("strictFailureCodeParsingAndAllRecoverableConflicts") {
    // Must NOT false-positive on filename containing error code string!
    let filenameNoise = "adb: failed to install /tmp/INSTALL_FAILED_VERSION_DOWNGRADE.apk: error: device offline"
    assertEqual(ADBService.extractFailureCode(from: filenameNoise), nil)
    if case .failure(let kind, _, _) = ADBService.evaluateInstallResult(exitCode: 1, output: filenameNoise) {
        if case .recoverableConflict = kind {
            assertTrue(false, "Filename must never trigger recoverableConflict")
        } else {
            assertTrue(true, "Non-recoverable generic error as expected")
        }
    }

    // All 8 recoverable conflict codes inside Failure [...]
    let allCodes: [RecoverableConflictCode] = [
        .updateIncompatible,
        .sharedUserIncompatible,
        .versionDowngrade,
        .replaceCouldntDelete,
        .alreadyExists,
        .duplicatePackage,
        .permissionModelDowngrade,
        .sandboxVersionDowngrade,
        .uidChanged
    ]
    for expectedCode in allCodes {
        let output = "adb: failed to install demo.apk: Failure [\(expectedCode.rawValue): Existing package com.example.demo signatures do not match]"
        if case .failure(let kind, _, _) = ADBService.evaluateInstallResult(exitCode: 1, output: output) {
            assertEqual(kind, .recoverableConflict(code: expectedCode, packageName: "com.example.demo"))
        } else {
            assertTrue(false, "Expected recoverableConflict for \(expectedCode.rawValue)")
        }
    }

    // Non-recoverable errors must NOT trigger uninstall flow
    let testOnly = ADBService.evaluateInstallResult(exitCode: 1, output: "Failure [INSTALL_FAILED_TEST_ONLY: installPackageLI]")
    if case .failure(let kind, _, _) = testOnly {
        assertEqual(kind, .testOnly)
    } else {
        assertTrue(false, "Expected testOnly")
    }
}

runTest("dumpsysInstalledVersionAndComparisonBadges") {
    let dumpsys = """
      Package [com.example.app] (1234567):
        userId=10250
        versionCode=200 minSdk=24 targetSdk=35
        versionName=2.0.0
    """
    let installed = ADBService.parseDumpsysInstalledVersion(dumpsys)
    assertEqual(installed?.versionCode, 200)
    assertEqual(installed?.versionName, "2.0.0")

    let newer = APKInfo(fileURL: URL(fileURLWithPath: "/tmp/a.apk"), fileName: "a.apk", fileSizeBytes: 1, versionName: "2.1.0", versionCode: "210")
    let older = APKInfo(fileURL: URL(fileURLWithPath: "/tmp/a.apk"), fileName: "a.apk", fileSizeBytes: 1, versionName: "1.9.0", versionCode: "190")
    let same = APKInfo(fileURL: URL(fileURLWithPath: "/tmp/a.apk"), fileName: "a.apk", fileSizeBytes: 1, versionName: "2.0.0", versionCode: "200")

    assertEqual(newer.compare(with: nil), .freshInstall)
    assertEqual(newer.compare(with: installed), .upgrade(from: "2.0.0", to: "2.1.0"))
    assertEqual(older.compare(with: installed), .downgrade(from: "2.0.0", to: "1.9.0"))
    assertEqual(same.compare(with: installed), .sameVersion(version: "2.0.0"))
}

runTest("wirelessAddressNormalization") {
    assertEqual(ADBService.normalizeWirelessAddress("192.168.1.42"), "192.168.1.42:5555")
    assertEqual(ADBService.normalizeWirelessAddress("192.168.1.42:37891"), "192.168.1.42:37891")
    assertEqual(ADBService.normalizeWirelessAddress("   "), "")
}

runTest("languageFollowsFirstPreferredLanguageOrExplicitChoice") {
    for preferred in ["zh", "zh-Hans-CN", "zh-Hant-TW", "zh_CN", "ZH-hk"] {
        assertEqual(AppLanguage.system.resolved(preferredLanguages: [preferred, "en"]), .simplifiedChinese)
        assertEqual(AppLanguage.english.resolved(preferredLanguages: [preferred]), .english)
    }
    for preferred in ["en-US", "fr", "de-DE", "ja-JP", ""] {
        assertEqual(AppLanguage.system.resolved(preferredLanguages: [preferred, "zh"]), .english)
        assertEqual(AppLanguage.simplifiedChinese.resolved(preferredLanguages: [preferred]), .simplifiedChinese)
    }
    assertEqual(AppLanguage.system.resolved(preferredLanguages: []), .english)
    assertEqual(ADBSourceKind.bundled("/test").badgeText, AppLanguage.isChinese ? "内置 ADB" : "Bundled ADB")
    let failure = ADBService.classifyFailure(output: "Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]")
    assertEqual(failure.kind, .insufficientStorage)
    assertEqual(failure.summary, AppLanguage.isChinese ? "设备存储空间不足" : "Not enough storage on the device.")
}

runTest("parseAapt2BadgingWithSdkAndBestIcon") {
    let sample = """
    package: name='com.example.sample' versionCode='105' versionName='1.5.0' compileSdkVersion='35'
    sdkVersion:'24'
    targetSdkVersion:'35'
    application-label:'Sample App'
    application-label-zh-CN:'示例应用'
    application-icon-160:'res/mipmap-mdpi-v4/ic_launcher.png'
    application-icon-480:'res/mipmap-xxhdpi-v4/ic_launcher.png'
    application-icon-640:'res/mipmap-xxxhdpi-v4/ic_launcher.webp'
    """

    let meta = APKParser.parseAapt2BadgingOutput(sample)
    assertEqual(meta.packageName, "com.example.sample")
    assertEqual(meta.minSdkVersion, "24")
    assertEqual(meta.targetSdkVersion, "35")
    assertEqual(meta.appLabel, AppLanguage.isChinese ? "示例应用" : "Sample App")
    let translated = APKParser.parseAapt2BadgingOutput(sample + "\napplication-label-en:'English title'")
    assertEqual(translated.appLabel, AppLanguage.isChinese ? "示例应用" : "English title")
    assertEqual(meta.iconPath, "res/mipmap-xxxhdpi-v4/ic_launcher.webp")
}

runTest("localizedAPKLabelsPreserveNeutralVersionStrings") {
    let id: UInt32 = 0x7f010000
    let resources = makeStringResourceTable([
        (0, "Default", 0), (0, "地区", 0), (0, "中文", 0),
        (0, "English", 0), (0, "简体", 0)
    ], locales: ["", "zhTW", "zh", "en", "zhCN"])
    let table = AndroidResourceTable(data: resources)
    assertEqual(table?.resolveBestString(for: id), "Default")
    assertEqual(table?.resolveBestString(for: id, language: .simplifiedChinese), "简体")
    assertEqual(table?.resolveBestString(for: id, language: .english), "English")
    let fallback = AndroidResourceTable(data: makeStringResourceTable(
        [(0, "LanView", 0), (0, "映窗", 0)], locales: ["", "zh"]))
    assertEqual(fallback?.resolveBestString(for: id, language: .english), "LanView")
    assertEqual(fallback?.resolveBestString(for: id, language: .simplifiedChinese), "映窗")
    let apk = APKInfo(fileURL: URL(fileURLWithPath: "/tmp/fixture.apk"), fileName: "fixture.apk",
                      fileSizeBytes: 1, localizedLabels: [.english: "LanView", .simplifiedChinese: "映窗"])
    assertEqual(apk.displayTitle, AppLanguage.isChinese ? "映窗" : "LanView")
}

runTest("drawableDensityFromResourceTable") {
    let data = makeStringResourceTable([
        (160, "res/small.png", 4), (640, "res/large.webp", 4), (0xffff, "res/unscaled.png", 0),
        (640, "res/legacy.xml", 26), (0xfffe, "res/adaptive.xml", 26)
    ])
    let table = AndroidResourceTable(data: data)
    if case .rasterPath(let path) = table?.resolveDrawable(for: 0x7f010000) {
        assertEqual(path, "res/large.webp", "Prefer the highest-density raster regardless of format")
    } else {
        assertTrue(false, "Expected a raster drawable")
    }
    if case .xmlPath(let path) = table?.resolveDrawable(for: 0x7f010000, preferRaster: false) {
        assertEqual(path, "res/adaptive.xml", "Prefer anydpi within XML drawables")
    } else {
        assertTrue(false, "Expected an XML drawable")
    }
    let vector = makeStringResourceTable([(0, "res/stub.xml", 0), (0, "res/plane.xml", 21)])
    if case .xmlPath(let path) = AndroidResourceTable(data: vector)?.resolveDrawable(for: 0x7f010000) {
        assertEqual(path, "res/plane.xml", "Prefer the complete vector over older compatibility XML")
    } else {
        assertTrue(false, "Expected a vector drawable")
    }
    let custom = makeStringResourceTable([(480, "res/xxhdpi.png", 4), (481, "res/custom.webp", 4)])
    if case .rasterPath(let path) = AndroidResourceTable(data: custom)?.resolveDrawable(for: 0x7f010000) {
        assertEqual(path, "res/custom.webp", "Custom densities must outrank lower standard densities")
    } else {
        assertTrue(false, "Expected a custom-density raster")
    }
}

runTest("adaptiveIconWithInsetAndGradientResource") {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-gradient-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // A square filling the vector viewport, inset by 25% on all sides.
    let icon = makeMinimalAXML(
        strings: ["adaptive-icon", "foreground", "inset", "vector", "path",
                  "pathData", "M0,0 H24 V24 H0 Z", "fillColor", "viewportWidth", "viewportHeight"],
        containerDepth: 4, elements: [
            (0, []), (1, []), (2, [(2, -1, 0x06, 0x20000030)]),
            (3, [(8, -1, 0x04, Float(24).bitPattern), (9, -1, 0x04, Float(24).bitPattern)]),
            (4, [(5, 6, 0x03, 6), (7, -1, 0x01, 0x7f010000)])
        ])
    try icon.write(to: dir.appendingPathComponent("icon.xml"))
    let table = AndroidResourceTable(data: makeStringResourceTable([(0, "gradient.xml", 0)]))
    let stops = makeMinimalAXML(strings: ["gradient", "endX", "item", "offset", "color"], elements: [
        (0, [(1, -1, 0x04, Float(24).bitPattern)]),
        (2, [(3, -1, 0x04, 0), (4, -1, 0x1c, 0xffff0000)]),
        (2, [(3, -1, 0x04, Float(0.5).bitPattern), (4, -1, 0x1c, 0xff00ff00)]),
        (2, [(3, -1, 0x04, Float(1).bitPattern), (4, -1, 0x1c, 0xff0000ff)])
    ])
    let endpoints = makeMinimalAXML(strings: ["gradient", "endX", "startColor", "endColor"], elements: [
        (0, [(1, -1, 0x04, Float(24).bitPattern), (2, -1, 0x1c, 0xffff0000), (3, -1, 0x1c, 0xff0000ff)])
    ])
    for (name, gradient) in [("stops", stops), ("endpoints", endpoints)] {
        try gradient.write(to: dir.appendingPathComponent("gradient.xml"))
        let file = dir.appendingPathComponent(name + ".apk")
        try makeZip(at: file, workingDir: dir, entries: ["icon.xml", "gradient.xml"])
        guard let image = APKIconRenderer.renderIconImage(from: file, manifest: ManifestMetadata(iconPath: "icon.xml"),
                                                         size: 96, resourceTable: table),
              image.width == 96, image.height == 96, image.bitsPerPixel == 32,
              let rgba = image.dataProvider?.data as Data? else {
            assertTrue(false, "Expected rendered adaptive icon with gradient \(name)")
            continue
        }
        // Compare channels rather than exact RGB bytes, which vary with the display profile.
        func pixel(_ x: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
            let i = 48 * image.bytesPerRow + x * 4
            return (rgba[i], rgba[i + 1], rgba[i + 2])
        }
        let edge = pixel(1), left = pixel(22), center = pixel(48), right = pixel(73)
        assertTrue(min(edge.r, edge.g, edge.b) > 230, "Inset leaves a white border")
        assertTrue(left.r > left.b && right.b > right.r, "Red to blue gradient")
        assertTrue(name == "stops" ? center.g > max(center.r, center.b) : center.g < min(center.r, center.b),
                   "Correct center color for \(name)")
    }
}

runTest("thumbnailPreservesAspectRatioAndFallsBackFromDamagedIcons") {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-icons-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let icon = dir.appendingPathComponent("icon.png")
    try makeTestIcon(at: icon)

    let broken = "ic_launcher_xxxhdpi.png"
    let usable = "ic_launcher_hdpi.png"
    try Data("broken".utf8).write(to: dir.appendingPathComponent(broken))
    try FileManager.default.copyItem(at: icon, to: dir.appendingPathComponent(usable))
    let apk = dir.appendingPathComponent("base.apk")
    try makeZip(at: apk, workingDir: dir, entries: [broken, usable])
    let apks = dir.appendingPathComponent("multi.apks")
    try makeZip(at: apks, workingDir: dir, entries: ["base.apk"])
    let xapk = dir.appendingPathComponent("multi.xapk")
    try makeZip(at: xapk, workingDir: dir, entries: ["icon.png"])
    for (url, kind) in [(apk, PackageKind.apk), (apks, .apks), (xapk, .xapk)] {
        let payload = APKParser.parseForThumbnail(url: url, iconPixelSize: 64)
        assertEqual(payload.kind, kind)
        assertEqual(payload.iconImage?.width, 64)
        assertEqual(payload.iconImage?.height, 32)
    }

    let missing = dir.appendingPathComponent("missing.apk")
    try makeZip(at: missing, workingDir: dir, entries: [broken])
    assertTrue(APKParser.parseForThumbnail(url: missing).iconImage == nil, "Show the document icon if no image decodes")
}

runTest("quickLookMetadataWithResourceVersionsAndPartialXAPKManifest") {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-preview-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let manifest = makeMinimalAXML(
        strings: ["manifest", "package", "com.demo.preview", "versionName", "versionCode",
                  "uses-sdk", "minSdkVersion", "targetSdkVersion", "application", "label", "示例应用"],
        elements: [
            (0, [(1, 2, 0x03, 2), (3, -1, 0x01, 0x7f010000), (4, -1, 0x10, 42)]),
            (5, [(6, -1, 0x10, 26), (7, -1, 0x10, 35)]),
            (8, [(9, 10, 0x03, 10)])
        ]
    )
    try manifest.write(to: dir.appendingPathComponent("AndroidManifest.xml"))
    try makeStringResourceTable([(0, "2.3.4", 0)]).write(to: dir.appendingPathComponent("resources.arsc"))
    try makeTestIcon(at: dir.appendingPathComponent("ic_launcher.png"))
    let apk = dir.appendingPathComponent("base.apk")
    try makeZip(at: apk, workingDir: dir, entries: ["AndroidManifest.xml", "resources.arsc", "ic_launcher.png"])
    try Data().write(to: dir.appendingPathComponent("config.arm64_v8a.apk"))
    let apks = dir.appendingPathComponent("bundle.apks")
    try makeZip(at: apks, workingDir: dir, entries: ["config.arm64_v8a.apk", "base.apk"])

    for (url, kind, count) in [(apk, PackageKind.apk, 1), (apks, .apks, 2)] {
        let payload = APKParser.parseForPreview(url: url, iconPixelSize: 96)
        assertEqual(payload.kind, kind)
        assertEqual(payload.splitCount, count)
        assertEqual(payload.appLabel, "示例应用")
        assertEqual(payload.packageName, "com.demo.preview")
        assertEqual(payload.versionName, "2.3.4")
        assertEqual(payload.versionCode, "42")
        assertEqual(payload.minSdkVersion, "26")
        assertEqual(payload.targetSdkVersion, "35")
        assertEqual(payload.iconImage?.width, 96)
    }

    let json = #"{"name":"归档应用","version_name":"  ","version_code":51,"min_sdk_version":"28"}"#
    try Data(json.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    try makeTestIcon(at: dir.appendingPathComponent("icon.png"))
    let xapk = dir.appendingPathComponent("bundle.XAPK")
    try makeZip(at: xapk, workingDir: dir, entries: ["icon.png", "manifest.json", "base.apk", "config.arm64_v8a.apk"])
    let thumbnail = APKParser.parseForThumbnail(url: xapk)
    assertEqual(thumbnail.packageName, nil, "A thumbnail with a root icon and label need not unpack the base APK")
    let preview = APKParser.parseForPreview(url: xapk, iconPixelSize: 96)
    assertEqual(preview.kind, .xapk)
    assertEqual(preview.splitCount, 2)
    assertEqual(preview.appLabel, "归档应用")
    assertEqual(preview.packageName, "com.demo.preview")
    assertEqual(preview.versionName, "2.3.4")
    assertEqual(preview.versionCode, "51")
    assertEqual(preview.minSdkVersion, "28")
    assertEqual(preview.targetSdkVersion, "35")
    assertEqual(preview.iconImage?.width, 96)
}

runTest("quickLookSharedPackageFixtures") {
    // Use the same aapt2, bundletool and OBB fixtures as the Windows parser tests.
    let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../windows/tests/Packages/Fixtures").standardizedFileURL
    for (kind, count, package, label, version) in [
        (PackageKind.apk, 1, "dev.clickapk.fixture", AppLanguage.isChinese ? "安装示例" : "Click 测试", "4.2.0"),
        (.apks, 22, "dev.clickapk.fixture", "Click 测试", "4.2.0"),
        (.xapk, 1, "dev.clickapk.obbfixture", "ClickAPK OBB Test", "4.2")
    ] {
        let name = "fixture.\(kind.rawValue)"
        let file = fixtures.appendingPathComponent(name)
        let preview = APKParser.parseForPreview(url: file, iconPixelSize: 96)
        assertEqual(preview.kind, kind, name)
        assertEqual(preview.splitCount, count, name)
        assertEqual(preview.packageName, package, name)
        assertEqual(preview.appLabel, label, name)
        assertEqual(preview.versionName, version, name)
        assertEqual(preview.versionCode, "42", name)
        assertEqual(preview.minSdkVersion, "26", name)
        assertEqual(preview.targetSdkVersion, "35", name)
        // The OBB test app has no launcher icon. Finder should use its document icon.
        let thumbnail = APKParser.parseForThumbnail(url: file, iconPixelSize: 96)
        assertEqual(thumbnail.iconImage?.width, kind == .xapk ? nil : 96, name)
    }
}

runTest("parseBinaryManifestSdkIconApksAndSplitGrouping") {
    let strings = ["manifest", "package", "com.demo.clickapk", "versionName", "2.3.4", "versionCode", "uses-sdk", "minSdkVersion", "targetSdkVersion"]
    let axml = makeMinimalAXML(
        strings: strings,
        elements: [
            (nameIdx: 0, attributes: [
                (nameIdx: 1, rawValueIdx: 2, dataType: 0x03, data: 2),
                (nameIdx: 3, rawValueIdx: 4, dataType: 0x03, data: 4),
                (nameIdx: 5, rawValueIdx: -1, dataType: 0x10, data: 42)
            ]),
            (nameIdx: 6, attributes: [
                (nameIdx: 7, rawValueIdx: -1, dataType: 0x10, data: 26),
                (nameIdx: 8, rawValueIdx: -1, dataType: 0x10, data: 35)
            ])
        ]
    )

    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    // Create a single APK with AndroidManifest.xml + fake PNG icon
    let apkBuildDir = tmpDir.appendingPathComponent("apksrc")
    let mipmapDir = apkBuildDir.appendingPathComponent("res/mipmap-xxxhdpi")
    try FileManager.default.createDirectory(at: mipmapDir, withIntermediateDirectories: true)
    try axml.write(to: apkBuildDir.appendingPathComponent("AndroidManifest.xml"))
    let fakePng = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    try fakePng.write(to: mipmapDir.appendingPathComponent("ic_launcher.png"))

    let baseAPK = tmpDir.appendingPathComponent("base.apk")
    let splitAPK = tmpDir.appendingPathComponent("config.arm64_v8a.apk")
    try makeZip(at: baseAPK, workingDir: apkBuildDir, entries: ["AndroidManifest.xml", "res/mipmap-xxxhdpi/ic_launcher.png"])
    try FileManager.default.copyItem(at: baseAPK, to: splitAPK)

    let parsed = APKParser.parse(url: baseAPK)
    assertEqual(parsed.packageName, "com.demo.clickapk")
    assertEqual(parsed.versionName, "2.3.4")
    assertEqual(parsed.versionCode, "42")
    assertEqual(parsed.minSdkVersion, "26")
    assertEqual(parsed.targetSdkVersion, "35")
    assertEqual(parsed.iconData, fakePng)

    // Grouping 2 APKs with same packageName merges into .splitAPKs
    let grouped = APKParser.parseInputURLs([baseAPK, splitAPK])
    assertEqual(grouped.count, 1)
    assertEqual(grouped[0].kind, .splitAPKs)
    assertEqual(grouped[0].splitCount, 2)
    assertEqual(grouped[0].additionalSplitURLs.count, 1)

    // Packaging both into an .apks archive and extracting splits
    let apksArchive = tmpDir.appendingPathComponent("bundle.apks")
    try makeZip(at: apksArchive, workingDir: tmpDir, entries: ["base.apk", "config.arm64_v8a.apk"])
    let parsedAPKS = APKParser.parse(url: apksArchive)
    assertEqual(parsedAPKS.kind, .apks)
    assertEqual(parsedAPKS.packageName, "com.demo.clickapk")
    assertEqual(parsedAPKS.splitCount, 2)

    let (staging, extracted) = try APKParser.extractSplitAPKs(from: apksArchive)
    defer { try? FileManager.default.removeItem(at: staging) }
    assertEqual(extracted.count, 2)
}

runAsyncTest("fourPointPreUninstallSafetyVerificationWithFakeADB") {
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-safety-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let apkFile = tmpDir.appendingPathComponent("demo.apk")
    try Data("dummy-apk".utf8).write(to: apkFile)
    let stamp = FileStamp.capture(for: apkFile)!

    let fakeADB = tmpDir.appendingPathComponent("adb")
    let script = """
    #!/bin/sh
    cd "$(dirname "$0")" || exit 1
    mode=$(cat mode)
    transport=$(cat transport)
    case "$*" in
      'devices -l')
        echo 'List of devices attached'
        echo "DEV1 device model:Pixel_8 transport_id:${transport}"
        ;;
      '-s DEV1 shell am get-current-user')
        echo "10"
        ;;
      '-s DEV1 shell pm list packages -3 --user 10 com.example.demo')
        echo "package:com.example.demo.other"
        if [ "$mode" != "missing" ]; then
          echo "package:com.example.demo"
        fi
        ;;
      *)
        exit 2
        ;;
    esac
    """
    try script.write(to: fakeADB, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeADB.path)
    // The suite must work even when neither the Android SDK nor a bundled adb is installed.
    assertEqual(ADBService.findADBPath(customPath: fakeADB.path), fakeADB.path)
    assertEqual(ADBService.resolveADBSource(customPath: fakeADB.path, preferBundled: true), .custom(fakeADB.path))

    let device = AndroidDevice(serial: "DEV1", state: .device, model: "Pixel_8", transportId: "1")

    // 1. All checks pass -> returns user "10"
    try "ok".write(to: tmpDir.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
    try "1".write(to: tmpDir.appendingPathComponent("transport"), atomically: true, encoding: .utf8)
    let okRes = await ADBService.verifyUninstallSafety(
        adbPath: fakeADB.path,
        device: device,
        packageName: "com.example.demo",
        sourceFileURL: apkFile,
        expectedStamp: stamp
    )
    assertEqual(okRes, .success("10"))

    // 2. Transport changed (reconnected / swapped device) -> blocked!
    try "2".write(to: tmpDir.appendingPathComponent("transport"), atomically: true, encoding: .utf8)
    let transportFail = await ADBService.verifyUninstallSafety(
        adbPath: fakeADB.path,
        device: device,
        packageName: "com.example.demo",
        sourceFileURL: apkFile,
        expectedStamp: stamp
    )
    if case .failure = transportFail {
        assertTrue(true, "Blocked on transport_id change")
    } else {
        assertTrue(false, "Should block on transport_id change")
    }

    // 3. Not a third-party app for user 10 (e.g. system app or different profile) -> blocked!
    try "1".write(to: tmpDir.appendingPathComponent("transport"), atomically: true, encoding: .utf8)
    try "missing".write(to: tmpDir.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
    let missingFail = await ADBService.verifyUninstallSafety(
        adbPath: fakeADB.path,
        device: device,
        packageName: "com.example.demo",
        sourceFileURL: apkFile,
        expectedStamp: stamp
    )
    if case .failure = missingFail {
        assertTrue(true, "Blocked when third-party package missing for user")
    } else {
        assertTrue(false, "Should block when package missing for user")
    }

    // 4. File tampered / replaced after parsing -> blocked!
    try "ok".write(to: tmpDir.appendingPathComponent("mode"), atomically: true, encoding: .utf8)
    try Data("tampered-larger-apk".utf8).write(to: apkFile)
    let tamperFail = await ADBService.verifyUninstallSafety(
        adbPath: fakeADB.path,
        device: device,
        packageName: "com.example.demo",
        sourceFileURL: apkFile,
        expectedStamp: stamp
    )
    if case .failure = tamperFail {
        assertTrue(true, "Blocked when APK file changed")
    } else {
        assertTrue(false, "Should block when APK file changed")
    }
}

runPostInstallTests()

runTest("devicePollingPreservesManualSelection") {
    var picker = DeviceSelection()
    assertEqual(picker.decide(ready: [], autoInstall: true), .wait)
    assertEqual(picker.decide(ready: ["A", "B"], autoInstall: true), .choose)
    assertEqual(picker.selected, ["A", "B"])
    picker.selected.removeAll()
    assertEqual(picker.decide(ready: ["A", "B"], autoInstall: false), .choose)
    assertTrue(picker.selected.isEmpty, "Polling must preserve deselect all")
    picker.selected = ["A"]
    assertEqual(picker.decide(ready: ["A", "B", "C"], autoInstall: false), .choose)
    assertEqual(picker.selected, ["A"])
    assertEqual(picker.decide(ready: [], autoInstall: false), .wait)
    assertEqual(picker.decide(ready: ["B"], autoInstall: true), .choose)
    assertTrue(picker.selected.isEmpty, "Losing A must not select B")
}

runTest("batchNeverFollowsAnUnselectedDevice") {
    var batch = DeviceSelection()
    assertEqual(batch.decide(ready: [], autoInstall: true), .wait)
    assertEqual(batch.decide(ready: ["A"], autoInstall: true), .install)
    batch.confirmTargets()
    assertEqual(batch.decide(ready: [], autoInstall: true), .wait)
    assertEqual(batch.decide(ready: ["A", "B"], autoInstall: true), .install)
    assertEqual(batch.selected, ["A"])
    batch.confirmTargets()
    assertEqual(batch.decide(ready: [], autoInstall: true), .wait)
    assertEqual(batch.decide(ready: ["B"], autoInstall: true), .choose)
    assertTrue(batch.selected.isEmpty, "A replacement device needs explicit selection")
    batch.selected = ["A", "B"]
    batch.confirmTargets()
    assertEqual(batch.decide(ready: ["B", "C"], autoInstall: true), .choose)
    assertEqual(batch.selected, ["B"])
}

runTest("refreshAndQueuedTransitionsExpireAfterNewActions") {
    var picker = DeviceSelection()
    let oldScan = picker.invalidatePendingWork()
    let currentScan = picker.invalidatePendingWork()
    assertTrue(picker.revision != oldScan, "A new scan supersedes the previous one")
    picker.selected = ["A"]
    picker.confirmTargets()
    assertTrue(picker.revision != currentScan, "Confirming targets invalidates in-flight scans")
    let beforeRetry = picker.revision
    picker.invalidatePendingWork()
    assertTrue(picker.revision != beforeRetry, "A retry supersedes a scheduled advance")
    let beforeSwitch = picker.revision
    picker.requireConfirmation()
    assertTrue(picker.revision != beforeSwitch, "Switching devices stops a scheduled advance")
    assertEqual(picker.decide(ready: ["A"], autoInstall: true), .choose)
}

runTest("adbDiscoveryOrderWithoutAnSDK") {
    func choose(_ system: String?, _ bundled: String?, prefer: Bool = false) -> ADBSourceKind? {
        ADBService.resolveADBSource(customPath: "", preferBundled: prefer,
                                    system: { system }, bundled: { bundled })
    }
    assertEqual(choose(nil, "built-in"), .bundled("built-in"))
    assertEqual(choose("local", "built-in"), .system("local"))
    assertEqual(choose("local", "built-in", prefer: true), .bundled("built-in"))
    assertEqual(choose("local", nil, prefer: true), .system("local"))
    assertEqual(choose(nil, nil), nil)
    let explicit = ADBService.resolveADBSource(customPath: "/usr/bin/true", preferBundled: true,
        system: { fatalError("Unexpected system lookup") },
        bundled: { fatalError("Unexpected bundle lookup") })
    assertEqual(explicit, .custom("/usr/bin/true"))
}

runTest("restoreClickAPKSettingsOnce") {
    typealias Keys = InstallerPreferences
    let current: [String: Any] = [Keys.customADBPath: "/old/adb", Keys.enableNotifications: true,
                                  Keys.replaceExisting: true, Keys.recentWireless: ["old"]]
    let previous: [String: Any] = [Keys.customADBPath: "/new/adb", Keys.replaceExisting: false,
                                   Keys.recentWireless: [String](), "NSWindow Frame main": "unused"]
    let changes = Keys.migration(current: current, previous: previous) ?? [:]
    let merged = current.merging(changes) { _, new in new }
    assertEqual(merged[Keys.customADBPath] as? String, "/new/adb")
    assertEqual(merged[Keys.replaceExisting] as? Bool, false)
    assertEqual(merged[Keys.recentWireless] as? [String], [])
    assertEqual(merged[Keys.enableNotifications] as? Bool, true)
    assertEqual(changes.count, 3)
    assertTrue(Keys.migration(current: [:], previous: [:])?.isEmpty == true, "Clean install")
    let migrated = ["clickapk.migratedClickAndroidSettings": true, Keys.replaceExisting: true]
    assertTrue(Keys.migration(current: migrated, previous: previous) == nil, "Preserve new preferences")
}

// Exercise the same request and decoding as the .app without a network connection.
private let latestRelease = URL(string: "https://api.github.com/repos/clearway-apps/ClickAPK/releases/latest")!

private func mockResponse(_ json: String, status: Int = 200, url: URL = latestRelease) -> (Data, URLResponse) {
    let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    return (Data(json.utf8), http)
}

runAsyncTest("checkForNewerStableMacRelease") {
    let update = try await AppUpdate.check(currentVersion: "1.9.21") { request in
        assertEqual(request.url, latestRelease)
        assertEqual(request.httpMethod, "GET")
        assertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ClickAPK")
        assertEqual(request.value(forHTTPHeaderField: "Authorization"), nil)
        return mockResponse("""
            {"tag_name":"v1.10.0","draft":false,"prerelease":false,"body":"  修复预览问题。\\n",
             "html_url":"https://other.example/not-our-release"}
            """)
    }
    assertEqual(update?.tag, "v1.10.0")
    assertEqual(update?.notes, "修复预览问题。")
    assertEqual(update?.summary, "修复预览问题。")
    let changelog = try await AppUpdate.check(currentVersion: "1.0.0") { _ in
        mockResponse(#"""
            {"tag_name":"v1.0.1","draft":false,"prerelease":false,"body":"### macOS\n\n- Show preview\n- New build"}
            """#)
    }
    assertEqual(changelog?.summary, "Show preview")
    assertEqual(changelog?.notes, "### macOS\n\n- Show preview\n- New build")
    assertEqual(update?.releaseURL.absoluteString, "https://github.com/clearway-apps/ClickAPK/releases/tag/v1.10.0")

    for notes in ["", ",\"body\":null", ",\"body\":\"  \""] {
        let newer = try await AppUpdate.check(currentVersion: "1.1.9") { _ in
            mockResponse("{\"tag_name\":\"v1.1.10\",\"draft\":false,\"prerelease\":false\(notes)}")
        }
        assertEqual(newer?.notes, "", "A new release does not require a body")
    }
}

runAsyncTest("skipOlderDraftPrereleaseAndInvalidMacReleases") {
    for tag in ["v1.10.0", "v1.9.99", "v0.99.99", "v2.0.0-pre.1", "v2.0.0+1",
                "2.0.0", "v02.0.0", "v2..0", "v2.0", "v2.0.0/", "v2.0.0?redirect",
                "v2.0.0/../../other", "v9999999999999999999999999.0.0"] {
        let update = try? await AppUpdate.check(currentVersion: "1.10.0") { _ in
            mockResponse("{\"tag_name\":\"\(tag)\",\"draft\":false,\"prerelease\":false}")
        }
        assertEqual(update, nil, "Ignored \(tag)")
    }
    for json in [
        #"{"tag_name":"v2.0.0","draft":true,"prerelease":false}"#,
        #"{"tag_name":"v2.0.0","draft":false,"prerelease":true}"#,
        #"{"tag_name":"v2.0.0"}"#, "{}", "not JSON"
    ] {
        let update = try? await AppUpdate.check(currentVersion: "1.0.0") { _ in mockResponse(json) }
        assertEqual(update, nil)
    }
    let unknown = try? await AppUpdate.check(currentVersion: "unknown") { _ in
        assertTrue(false, "Invalid local versions must not start requests")
        throw URLError(.badURL)
    }
    assertEqual(unknown, nil)
}

private func expectUpdateFailure(_ fetch: (URLRequest) async throws -> (Data, URLResponse)) async {
    do {
        _ = try await AppUpdate.check(currentVersion: "1.0.0", fetch: fetch)
        assertTrue(false, "Never report a failed request as a valid release check")
    } catch {
        assertTrue(true, "Reported update failure")
    }
}

runAsyncTest("reportMacUpdateCheckFailuresSeparatelyFromCurrent") {
    let newer = #"{"tag_name":"v2.0.0","draft":false,"prerelease":false}"#
    for status in [403, 404, 429, 503] {
        await expectUpdateFailure { _ in mockResponse(newer, status: status) }
    }
    await expectUpdateFailure { _ in
        mockResponse(newer, url: URL(string: "https://api.github.com/repos/other/project/releases/latest")!)
    }
    for failure in [URLError.notConnectedToInternet, .timedOut] {
        await expectUpdateFailure { _ in throw URLError(failure) }
    }
}

runUpdateTests()

print("\nAssertions: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
