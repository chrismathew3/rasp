// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Parakeet",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Parakeet", targets: ["Parakeet"])],
    dependencies: [
        .package(path: "../PillCore"),
        // Listening only. Without its traits, FluidAudio builds no voices or speaker models and links no prebuilt library.
        // SwiftPM still downloads that library (about 200 MB, build machine only).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
    ],
    targets: [
        .target(name: "Parakeet", dependencies: [
            .product(name: "PillCore", package: "PillCore"), .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        .testTarget(name: "ParakeetTests", dependencies: ["Parakeet"]),
    ],
    swiftLanguageModes: [.v6]
)
