// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "BomboCore", platforms: [.macOS("26.0")],
  products: [.library(name: "BomboCore", targets: ["BomboCore"])],
  dependencies: [.package(path: "ZIPFoundation"), .package(url: "https://github.com/FluidInference/FluidAudio", revision: "61d41b3ca04833d1cb80632c82ba401f117a01ef")],
  targets: [
    .target(name: "UIKit"),
    .target(name: "BomboCore", dependencies: ["UIKit", "ZIPFoundation", .product(name: "FluidAudio", package: "FluidAudio")]),
    .executableTarget(name: "Bench", dependencies: ["BomboCore"])],
  swiftLanguageVersions: [.v5])
