// swift-tools-version: 6.4
import PackageDescription

#if !compiler(>=6.4.4) || compiler(>=6.4.5)
#error("UniBar requires Swift 6.4.4")
#endif

let package = Package(
    name: "UniBarCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "UniBarCore", targets: ["UniBarCore"])],
    targets: [
        .target(name: "UniBarCore"),
        .testTarget(name: "UniBarCoreTests", dependencies: ["UniBarCore"]),
    ]
)
