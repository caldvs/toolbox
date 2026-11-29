// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Toolbox",
    platforms: [.macOS(.v14)],
    dependencies: [
        // On-device speech recognition (Parakeet) for the Murmur feature.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4"),
        // Auto-updates from appcast.xml on this repo's main branch.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Toolbox",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Toolbox",
            swiftSettings: [.swiftLanguageMode(.v5)],
            // Sparkle.framework is copied into Toolbox.app/Contents/Frameworks by build-app.sh.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
