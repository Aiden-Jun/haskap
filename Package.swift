// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Haskap",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "HaskapCore"),
        .executableTarget(name: "Haskap", dependencies: ["HaskapCore"]),
        .executableTarget(name: "haskap-check", dependencies: ["HaskapCore"]),
    ],
    swiftLanguageModes: [.v5]
)
