// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Engines",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Engines", targets: ["Engines"])],
    dependencies: [.package(path: "../PillCore")],
    targets: [
        .target(name: "Engines", dependencies: [.product(name: "PillCore", package: "PillCore")]),
        .testTarget(name: "EnginesTests", dependencies: ["Engines"]),
    ],
    swiftLanguageModes: [.v6]
)
