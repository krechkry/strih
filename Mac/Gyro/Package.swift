// swift-tools-version:5.9
import PackageDescription

// Čtečka pohybových dat z kamer Sony a měření, jak dobře gyro sedí na obraz.
// Soubory v `Sources/SonyMotion` jsou odkazy na společný kód appky (`Bombocut/Engine/Gyro`), `gyro-check` je jen pro nás.
// GitHub zkouší jen čtečku: jeho starší překladač dlouhé součty v měřicím programu vzdá a nikdo ho tam nepotřebuje.
let tool = Context.environment["GYRO_READER_ONLY"] == nil

let package = Package(
    name: "BomboGyro",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SonyMotion", targets: ["SonyMotion"])] + (tool ? [.executable(name: "gyro-check", targets: ["gyro-check"])] : []),
    targets: [
        .target(name: "SonyMotion"),
        .testTarget(name: "SonyMotionTests", dependencies: ["SonyMotion"]),
    ] + (tool ? [.executableTarget(name: "gyro-check", dependencies: ["SonyMotion"], swiftSettings: [.unsafeFlags(["-Ounchecked"])])] : [])
)
