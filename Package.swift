// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NVControl",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "NVControlCore", targets: ["NVControlCore"]),
        .executable(name: "NVControl", targets: ["NVControl"])
    ],
    targets: [
        .target(
            name: "NVControlCore",
            path: "Sources/NVControlCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalFX"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo")
            ]
        ),
        .executableTarget(
            name: "NVControl",
            dependencies: ["NVControlCore"],
            path: "Sources/NVControl",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "NVControlCoreTests",
            dependencies: ["NVControlCore"],
            path: "Tests/NVControlCoreTests"
        ),
        .testTarget(
            name: "NVControlTests",
            dependencies: ["NVControl", "NVControlCore"]
        )
    ]
)
