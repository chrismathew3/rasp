// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Library",
    platforms: [.macOS(.v26)],
    products: [.library(name: "LibraryStore", targets: ["LibraryStore"])],
    dependencies: [.package(path: "../PillCore")],
    targets: [
        .target(name: "LibraryStore", dependencies: ["PillCore"]),
        .testTarget(name: "LibraryStoreTests", dependencies: ["LibraryStore", "PillCore"]),
    ],
    swiftLanguageModes: [.v6]
)
