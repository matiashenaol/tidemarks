// swift-tools-version:6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Tidemarks",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Tidemarks", targets: ["Tidemarks"]),
        .executable(name: "tidemarks-bridge", targets: ["tidemarks-bridge"]),
        .library(name: "TidemarksCore", targets: ["TidemarksCore"]),
    ],
    targets: [
        // Sync engine, persistence and browser integrations. No UI code.
        .target(
            name: "TidemarksCore",
            path: "Sources/TidemarksCore",
            swiftSettings: v5,
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // The SwiftUI application.
        .executableTarget(
            name: "Tidemarks",
            dependencies: ["TidemarksCore"],
            path: "Sources/TidemarksApp",
            swiftSettings: v5
        ),
        // Native Messaging host launched by Chrome/Brave. Relays framed
        // messages between the browser extension and the running app.
        .executableTarget(
            name: "tidemarks-bridge",
            path: "Sources/TidemarksBridge",
            swiftSettings: v5
        ),
        .testTarget(
            name: "TidemarksCoreTests",
            dependencies: ["TidemarksCore"],
            path: "Tests/TidemarksCoreTests",
            swiftSettings: v5
        ),
    ]
)
