// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FortMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "RuntimeCore", targets: ["RuntimeCore"]),
        .executable(name: "runtime-cli", targets: ["runtime-cli"]),
        .executable(name: "FortMac", targets: ["FortMac"])
    ],
    targets: [
        .target(
            name: "RuntimeCore",
            path: "Sources/RuntimeCore"
        ),
        .executableTarget(
            name: "runtime-cli",
            dependencies: ["RuntimeCore"],
            path: "Sources/runtime-cli"
        ),
        .executableTarget(
            name: "FortMac",
            dependencies: ["RuntimeCore"],
            path: "Sources/LauncherApp"
        ),
        .testTarget(
            name: "RuntimeCoreTests",
            dependencies: ["RuntimeCore"],
            path: "Tests/RuntimeCoreTests"
        )
    ]
)
