// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Clippy",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ClippyCore"),
        .executableTarget(name: "Clippy", dependencies: ["ClippyCore"]),
        .testTarget(name: "ClippyCoreTests", dependencies: ["ClippyCore"]),
    ]
)
