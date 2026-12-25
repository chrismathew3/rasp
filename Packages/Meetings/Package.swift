// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Meetings",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Meetings", targets: ["Meetings"])],
    dependencies: [.package(path: "../PillCore")],
    targets: [
        .target(name: "Meetings", dependencies: ["PillCore"]),
        .testTarget(name: "MeetingsTests", dependencies: ["Meetings"]),
    ],
    swiftLanguageModes: [.v6]
)
