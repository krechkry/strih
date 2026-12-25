// swift-tools-version:5.9
import PackageDescription

// Čtečka pohybových dat z kamer Sony a měření, jak dobře gyro sedí na obraz.
// Zatím stojí samo vedle appky, nic z ní se do Bombocutu nepřibaluje.
let package = Package(
    name: "BomboGyro",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SonyMotion", targets: ["SonyMotion"]),
        .executable(name: "gyro-check", targets: ["gyro-check"]),
    ],
    targets: [
        .target(name: "SonyMotion"),
        .executableTarget(name: "gyro-check", dependencies: ["SonyMotion"], swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
        .testTarget(name: "SonyMotionTests", dependencies: ["SonyMotion"]),
    ]
)
