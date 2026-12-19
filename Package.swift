// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Whitespace",
    platforms: [
        .macOS(.v14)   // + Big Desktop Calendar port (SwiftUI @Observable / ImageRenderer)
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Whitespace",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Whitespace"
        ),
        .testTarget(name: "WhitespaceTests", dependencies: ["Whitespace"])
    ]
)
