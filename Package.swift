// swift-tools-version: 6.0
import Foundation
import PackageDescription

let updaterEnabled = ProcessInfo.processInfo.environment["HUSH_ENABLE_UPDATER"] == "1"
let updateFramework: [Target] = updaterEnabled ? [
    .binaryTarget(
        name: "Sparkle",
        url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip",
        checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
    ),
] : []

let package = Package(
    name: "Hush",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Hush", targets: ["Hush"])],
    targets: [
        .executableTarget(
            name: "Hush",
            dependencies: updaterEnabled ? ["Sparkle"] : [],
            swiftSettings: updaterEnabled ? [.define("HUSH_ENABLE_UPDATER")] : [],
            linkerSettings: updaterEnabled ? [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ] : []
        ),
    ] + updateFramework
)
