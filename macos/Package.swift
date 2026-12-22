// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ePhotoGuide",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "ePhotoGuide"),
        .testTarget(name: "ePhotoGuideTests", dependencies: ["ePhotoGuide"]),
    ],
    swiftLanguageModes: [.v5]
)
