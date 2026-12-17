// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Whitespace",
    platforms: [
        .macOS(.v14)   // + Big Desktop Calendar port (SwiftUI @Observable / ImageRenderer)
    ],
    targets: [
        .executableTarget(
            name: "Whitespace",
            path: "Sources/Whitespace"
        ),
        .testTarget(name: "WhitespaceTests", dependencies: ["Whitespace"])
    ]
)
