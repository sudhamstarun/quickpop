// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "paneopen",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "PaneOpenCore", targets: ["PaneOpenCore"]),
        .executable(name: "PaneOpenApp", targets: ["PaneOpenApp"]),
        .executable(name: "paneopen", targets: ["PaneOpenCLI"]),
    ],
    targets: [
        .target(
            name: "PaneOpenCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreServices"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .executableTarget(
            name: "PaneOpenApp",
            dependencies: ["PaneOpenCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "PaneOpenCLI",
            dependencies: ["PaneOpenCore"]
        ),
        .testTarget(
            name: "PaneOpenCoreTests",
            dependencies: ["PaneOpenCore"]
        ),
    ]
)
