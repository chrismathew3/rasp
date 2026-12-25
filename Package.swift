// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Rasp",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "Packages/PillCore"),
        .package(path: "Packages/Engines"),
        .package(path: "Packages/Library"),
        .package(path: "Packages/Meetings"),
        .package(path: "Packages/Parakeet"),
        .package(path: "Packages/Press"),
    ],
    targets: [
        .executableTarget(
            name: "Rasp",
            dependencies: [
                .product(name: "PillCore", package: "PillCore"), .product(name: "Engines", package: "Engines"),
                .product(name: "LibraryStore", package: "Library"), .product(name: "Parakeet", package: "Parakeet"),
                .product(name: "Meetings", package: "Meetings"),
                .product(name: "Press", package: "Press"),
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ]
)
