// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Driftland",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Driftland", path: "Sources/Driftland")
    ]
)
