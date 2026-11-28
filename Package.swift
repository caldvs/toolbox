// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Notchkit",
    platforms: [.macOS(.v14)],
    dependencies: [
        // On-device speech recognition (Parakeet) for the Murmur feature.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4"),
    ],
    targets: [
        .executableTarget(
            name: "Notchkit",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/Notchkit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
