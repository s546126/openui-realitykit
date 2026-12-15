// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "openui-realitykit",
    platforms: [
        .visionOS(.v2),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "OpenUISpatialCore",
            targets: ["OpenUISpatialCore"]
        ),
        .library(
            name: "OpenUIRealityKit",
            targets: ["OpenUIRealityKit"]
        ),
    ],
    targets: [
        .target(
            name: "OpenUISpatialCore",
            path: "Sources/OpenUISpatialCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .target(
            name: "OpenUIRealityKit",
            dependencies: ["OpenUISpatialCore"],
            path: "Sources/OpenUIRealityKit",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "OpenUISpatialCoreTests",
            dependencies: ["OpenUISpatialCore"],
            path: "Tests/OpenUISpatialCoreTests"
        ),
    ]
)
