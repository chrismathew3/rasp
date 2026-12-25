// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Press",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Press", targets: ["Press"])],
    targets: [.target(name: "Press", swiftSettings: [.defaultIsolation(MainActor.self)])],
    swiftLanguageModes: [.v6]
)
