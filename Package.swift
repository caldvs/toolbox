// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Notchkit",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Notchkit", path: "Sources/Notchkit")
    ]
)
