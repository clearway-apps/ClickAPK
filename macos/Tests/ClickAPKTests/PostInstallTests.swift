import ClickAPKCore
import Foundation

func runPostInstallTests() {
    runAsyncTest("postInstallActionsStayOnTheOriginalDeviceAndUser") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clickapk-launch-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func write(_ name: String, _ value: String) throws {
            try value.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let adb = dir.appendingPathComponent("adb").path
        try write("adb", #"""
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        echo "$*" >> commands
        mode=$(cat mode)
        case "$*" in
          'devices -l')
            echo 'List of devices attached'
            cat devices
            if [ "$mode" = race ]; then echo 'PHONE device model:Pixel_8 transport_id:3' > devices; fi
            if [ "$mode" = scanError ]; then exit 1; fi
            ;;
          *' shell am get-current-user') cat user ;;
          *' shell pm list packages --user 10 com.example.demo')
            echo 'package:com.example.demo.other'
            if [ "$mode" != missing ]; then echo 'package:com.example.demo'; fi
            ;;
          *' shell am start '*)
            if [ "$mode" = failure ]; then echo 'Error: Activity not started'; else echo 'Starting'; fi
            ;;
          *) exit 2 ;;
        esac
        """#)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: adb)

        let original = AndroidDevice(serial: "PHONE", state: .device, model: "Pixel_8", transportId: "1")
        let connected = "PHONE device model:Pixel_8 transport_id:1"
        let reconnected = "PHONE device model:Pixel_8 transport_id:2"
        let other = "OTHER device model:Pixel_8 transport_id:4"
        let log = dir.appendingPathComponent("commands")
        try write("mode", "")
        try write("devices", connected)
        try write("user", "10")
        assertEqual(await ADBService.currentAndroidUser(adbPath: adb, device: original), "10")
        let initialCommands = try String(contentsOf: log, encoding: .utf8)
        assertTrue(initialCommands.contains("-t 1 shell am get-current-user"), "Read the installing user's session")
        try write("user", "unknown")
        assertEqual(await ADBService.currentAndroidUser(adbPath: adb, device: original), nil)

        // A nil target means no activity may be started, even if a different phone is ready.
        func check(_ action: ADBService.PostInstallAction, _ devices: String, target: String? = nil,
                   mode: String = "", device: AndroidDevice = original, expectedUser: String? = "10") async throws {
            try write("commands", "")
            try write("devices", devices)
            try write("mode", mode)
            try write("user", mode == "switched" ? "11" : "10")
            let result = await ADBService.performPostInstallAction(
                action, adbPath: adb, device: device, packageName: "com.example.demo", expectedUser: expectedUser)
            let commands = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
            let label = "\(action) \(mode) \(devices) \(commands)"
            assertEqual(result.success, target != nil && mode != "failure", label)
            assertTrue(!result.message.isEmpty, label)
            assertTrue(!commands.contains(where: { $0.contains("monkey") }), label)
            let starts = commands.filter { $0.contains("am start") }
            if let target {
                let intent = action == .appInfo
                    ? "-a android.settings.APPLICATION_DETAILS_SETTINGS -d package:com.example.demo"
                    : "-a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p com.example.demo"
                assertEqual(starts, ["\(target) shell am start --user 10 \(intent)"], label)
                assertTrue(commands.allSatisfy { $0 == "devices -l" || $0.hasPrefix(target + " shell ") }, label)
            } else {
                assertTrue(starts.isEmpty, label)
            }
        }

        for action in [ADBService.PostInstallAction.launch, .appInfo] {
            try await check(action, other)
            try await check(action, "\(other)\n\(connected)", target: "-t 1")
            try await check(action, "\(other)\n\(reconnected)", target: "-t 2")
            try await check(action, reconnected, mode: "switched")
            try await check(action, reconnected, mode: "missing")
            try await check(action, reconnected, mode: "race")
        }
        for rows in ["", "PHONE offline", "PHONE unauthorized", "PHONE device transport_id:0",
                     "PHONE device model:Other transport_id:2", "\(connected)\n\(reconnected)",
                     "PHONE device model:Pixel_8"] {
            try await check(.launch, rows)
        }
        try await check(.launch, connected, mode: "scanError")
        try await check(.launch, connected, expectedUser: nil)
        try await check(.launch, connected, target: "-t 1", mode: "failure")
        try await check(.autoLaunch, connected, target: "-t 1")
        try await check(.autoLaunch, other)
        try await check(.autoLaunch, connected, mode: "switched")
        try await check(.autoLaunch, reconnected)
        try await check(.launch, "PHONE device", target: "-s PHONE",
                        device: AndroidDevice(serial: "PHONE", state: .device))

        try write("commands", "")
        let invalid = await ADBService.performPostInstallAction(
            .launch, adbPath: adb, device: original, packageName: "com.example.demo;bad", expectedUser: "10")
        assertTrue(!invalid.success, "Reject invalid manifest package names before running ADB")
        assertEqual(try String(contentsOf: log, encoding: .utf8), "")
    }
}
