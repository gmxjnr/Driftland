// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Driftland",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Automatic updates.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Driftland",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Driftland",
            linkerSettings: [
                // Sparkle.framework is embedded in Driftland.app/Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                              "-Xlinker", "-rpath", "-Xlinker", "@executable_path"]),
            ]
        )
    ]
)
