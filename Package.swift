// swift-tools-version: 6.0
import Foundation
import PackageDescription

let updaterEnabled = ProcessInfo.processInfo.environment["HUSH_ENABLE_UPDATER"] == "1"

let package = Package(
    name: "Hush",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Hush", targets: ["Hush"])],
    dependencies: updaterEnabled ? [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ] : [],
    targets: [
        .executableTarget(
            name: "Hush",
            dependencies: updaterEnabled ? [.product(name: "Sparkle", package: "Sparkle")] : [],
            swiftSettings: updaterEnabled ? [.define("HUSH_ENABLE_UPDATER")] : [],
            linkerSettings: updaterEnabled ? [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ] : []
        ),
    ]
)
