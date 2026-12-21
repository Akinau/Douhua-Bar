// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DouhuaBar",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "DouhuaBarCore",
            targets: ["DouhuaBarCore"]
        ),
        .executable(
            name: "DouhuaBar",
            targets: ["DouhuaBarApp"]
        )
    ],
    targets: [
        .target(
            name: "DouhuaBarCore",
            path: "Sources/DouhuaBarCore"
        ),
        .executableTarget(
            name: "DouhuaBarApp",
            dependencies: ["DouhuaBarCore"],
            path: "Sources/DouhuaBarApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "DouhuaBarCoreTests",
            dependencies: ["DouhuaBarCore"],
            path: "Tests/DouhuaBarCoreTests"
        )
    ]
)
