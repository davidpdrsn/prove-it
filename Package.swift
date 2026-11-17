// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "prove-it",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "prove-it", targets: ["ProveItCLI"]),
        .executable(name: "ProveIt", targets: ["ProveItApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        // Request/response types and the on-disk inbox. Shared by the CLI and the app.
        .target(name: "ProveItCore"),
        .executableTarget(
            name: "ProveItCLI",
            dependencies: [
                "ProveItCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            plugins: ["EmbedSkill"]
        ),
        // Compiles skills/prove-it/SKILL.md into the CLI for `prove-it skill`.
        .executableTarget(name: "EmbedText"),
        .plugin(name: "EmbedSkill", capability: .buildTool(), dependencies: ["EmbedText"]),
        .executableTarget(name: "ProveItApp", dependencies: ["ProveItCore"]),
        .testTarget(name: "ProveItCoreTests", dependencies: ["ProveItCore"]),
    ]
)
