// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tito",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Tito", targets: ["Tito"]),
    ],
    targets: [
        // Pure logic: no audio, no UI, no network. Everything here is unit-tested.
        .target(name: "TitoCore"),
        // The app: audio capture, on-device speech-to-text, the panel.
        .executableTarget(
            name: "Tito",
            dependencies: ["TitoCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // A plain executable with its own small runner (see Tests/TitoCoreTests/Harness.swift).
        .executableTarget(
            name: "TitoCoreTests",
            dependencies: ["TitoCore"],
            path: "Tests/TitoCoreTests"
        ),
    ]
)
