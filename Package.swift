// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "quickpop",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "QuickPopCore", targets: ["QuickPopCore"]),
        .executable(name: "QuickPopApp", targets: ["QuickPopApp"]),
        .executable(name: "quickpop", targets: ["QuickPopCLI"]),
    ],
    targets: [
        .target(
            name: "QuickPopCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreServices"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .executableTarget(
            name: "QuickPopApp",
            dependencies: ["QuickPopCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "QuickPopCLI",
            dependencies: ["QuickPopCore"]
        ),
        .testTarget(
            name: "QuickPopCoreTests",
            dependencies: ["QuickPopCore"]
        ),
    ]
)
