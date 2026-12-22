// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FotoPoisk",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "FotoPoisk"),
        .testTarget(name: "FotoPoiskTests", dependencies: ["FotoPoisk"]),
    ],
    swiftLanguageModes: [.v5]
)
