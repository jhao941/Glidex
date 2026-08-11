// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Glidex",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "GlidexCore", targets: ["GlidexCore"]),
        .executable(name: "glidex", targets: ["glidex"]),
        .executable(name: "glidex-capture", targets: ["GlidexCapture"]),
    ],
    targets: [
        .target(
            name: "CGlidexShim",
            publicHeadersPath: "include"
        ),
        .target(
            name: "SimulatorHIDClientTestSupport",
            path: "Tests/SimulatorHIDClientTestSupport",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("Foundation"),
            ]
        ),
        .target(
            name: "GlidexCore",
            dependencies: ["CGlidexShim"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Foundation"),
            ]
        ),
        .target(
            name: "GlidexCLIKit",
            dependencies: ["GlidexCore"]
        ),
        .executableTarget(
            name: "glidex",
            dependencies: ["GlidexCLIKit", "GlidexCore"],
            path: "Sources/glidexCLI"
        ),
        .executableTarget(
            name: "GlidexCapture",
            dependencies: ["GlidexCore"],
            path: "Sources/GlidexCapture",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Foundation"),
            ]
        ),
        .testTarget(
            name: "GlidexCoreTests",
            dependencies: ["CGlidexShim", "GlidexCore", "SimulatorHIDClientTestSupport"],
            resources: [.process("Fixtures")]
        ),
        .testTarget(
            name: "GlidexCaptureTests",
            dependencies: ["GlidexCapture", "GlidexCore"]
        ),
        .testTarget(
            name: "GlidexCLITests",
            dependencies: ["GlidexCLIKit", "GlidexCore"]
        ),
    ]
)
