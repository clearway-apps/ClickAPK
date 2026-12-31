// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClickAPK",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "ClickAPKCore", targets: ["ClickAPKCore"]),
        .executable(name: "ClickAPK", targets: ["ClickAPK"]),
        .executable(name: "ClickAPKUpdater", targets: ["ClickAPKUpdater"])
    ],
    targets: [
        .target(
            name: "ClickAPKCore",
            path: "Sources/ClickAPKCore"
        ),
        .executableTarget(
            name: "ClickAPK",
            dependencies: ["ClickAPKCore"],
            path: "Sources/ClickAPK"
        ),
        .executableTarget(
            name: "ClickAPKUpdater",
            path: "Sources/ClickAPKUpdater"
        ),
        .executableTarget(
            name: "ClickAPKTestRunner",
            dependencies: ["ClickAPKCore"],
            path: "Tests/ClickAPKTests"
        )
    ]
)
