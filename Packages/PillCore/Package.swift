// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PillCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "PillCore", targets: ["PillCore"])],
    targets: [
        .target(name: "PillCore"),
        .testTarget(name: "PillCoreTests", dependencies: ["PillCore"]),
    ],
    swiftLanguageModes: [.v6]
)
