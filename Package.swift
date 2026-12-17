// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FanControl",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "FanControlCore", targets: ["FanControlCore"]),
        .executable(name: "FanControlApp", targets: ["FanControlApp"]),
        .executable(name: "FanControlHelper", targets: ["FanControlHelper"]),
        .executable(name: "fanctl", targets: ["FanControlCLI"])
    ],
    targets: [
        .target(
            name: "CSMC",
            path: "Sources/CSMC",
            publicHeadersPath: "include"
        ),
        .target(
            name: "FanControlCore",
            dependencies: ["CSMC"],
            path: "Sources/FanControlCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "FanControlHelper",
            dependencies: ["FanControlCore"],
            path: "Sources/FanControlHelper"
        ),
        .executableTarget(
            name: "FanControlCLI",
            dependencies: ["FanControlCore"],
            path: "Sources/FanControlCLI"
        ),
        .executableTarget(
            name: "FanControlApp",
            dependencies: ["FanControlCore"],
            path: "Sources/FanControlApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "FanControlCoreTests",
            dependencies: ["FanControlCore"],
            path: "Tests/FanControlCoreTests"
        )
    ]
)
