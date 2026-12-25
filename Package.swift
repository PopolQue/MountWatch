// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MountWatch",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "MountWatchCore",
            targets: ["MountWatchCore"]
        ),
        .executable(
            name: "MountWatch",
            targets: ["MountWatch"]
        ),
        .executable(
            name: "mountwatch-cli",
            targets: ["MountWatchCLI"]
        ),
    ],
    targets: [
        .target(
            name: "MountWatchIOKitSmart",
            path: "Sources/MountWatchIOKitSmart",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "MountWatchCore",
            dependencies: ["MountWatchIOKitSmart"],
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("IOKit"),
            ]
        ),
        .executableTarget(
            name: "MountWatch",
            dependencies: ["MountWatchCore"],
            linkerSettings: [
                .linkedFramework("AppIntents"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "MountWatchCLI",
            dependencies: ["MountWatchCore"]
        ),
        .testTarget(
            name: "MountWatchCoreTests",
            dependencies: ["MountWatchCore"]
        ),
    ]
)
