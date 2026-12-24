// swift-tools-version:5.10
import PackageDescription

// Měření upscalerů pro verzi 1.6. Do appky nepatří, jen porovnává modely na Macu (macOS 26 a novější).
let package = Package(
    name: "UpscalerBench",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "UpscalerKit"),
        .executableTarget(name: "upscalerbench", dependencies: ["UpscalerKit"]),
        .testTarget(name: "UpscalerKitTests", dependencies: ["UpscalerKit"]),
    ]
)
