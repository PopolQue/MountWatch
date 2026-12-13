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
    ],
    targets: [
        .target(
            name: "MountWatchCore",
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("IOKit"),
            ]
        ),
        .executableTarget(
            name: "MountWatch",
            dependencies: ["MountWatchCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "MountWatchCoreTests",
            dependencies: ["MountWatchCore"]
        ),
    ]
)
