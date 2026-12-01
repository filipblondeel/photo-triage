// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhotoTriage",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "PhotoTriage", path: "Sources/PhotoTriage")
    ]
)
