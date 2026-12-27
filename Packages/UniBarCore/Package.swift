// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "UniBarCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "UniBarCore", targets: ["UniBarCore"])],
    targets: [
        .target(name: "UniBarCore"),
        .testTarget(name: "UniBarCoreTests", dependencies: ["UniBarCore"]),
    ]
)
