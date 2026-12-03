// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Ghostbar",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "Ghostbar",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Ghostbar",
            resources: [.copy("Resources/WebAssets"), .copy("Resources/Scrapling")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
