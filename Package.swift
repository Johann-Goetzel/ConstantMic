// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ConstantMic",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ConstantMicCore",
            targets: ["ConstantMicCore"]
        ),
        .executable(
            name: "ConstantMic",
            targets: ["ConstantMic"]
        )
    ],
    targets: [
        .target(
            name: "ConstantMicCore",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "ConstantMic",
            dependencies: ["ConstantMicCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "ConstantMicCoreTests",
            dependencies: ["ConstantMicCore"]
        )
    ]
)
