// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SuperMonitor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SuperMonitorCore",
            targets: ["SuperMonitorCore"]
        ),
        .executable(
            name: "SuperMonitorApp",
            targets: ["SuperMonitorApp"]
        )
    ],
    targets: [
        .target(
            name: "SuperMonitorCore",
            path: "Sources/SuperMonitorCore"
        ),
        .executableTarget(
            name: "SuperMonitorApp",
            dependencies: ["SuperMonitorCore"],
            path: "Sources/SuperMonitorApp"
        ),
        .testTarget(
            name: "SuperMonitorCoreTests",
            dependencies: ["SuperMonitorCore"],
            path: "Tests/SuperMonitorCoreTests"
        )
    ]
)
