// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HortProWatch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "HortProWatch",
            path: "Sources/HortProWatch",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
