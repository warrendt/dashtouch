// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dashtouch",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "DashtouchCore"),
        .executableTarget(name: "Dashtouch", dependencies: ["DashtouchCore"]),
        .testTarget(name: "DashtouchCoreTests", dependencies: ["DashtouchCore"]),
    ]
)
