// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WatchThreaderCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "WatchThreaderCore", targets: ["WatchThreaderCore"])],
    targets: [
        .target(name: "WatchThreaderCore"),
        .testTarget(name: "WatchThreaderCoreTests", dependencies: ["WatchThreaderCore"]),
    ]
)
