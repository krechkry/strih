import CoreML
import XCTest
@testable import UpscalerKit

private typealias Picture = UpscalerKit.Picture

/// Only drawn pictures here, never real footage. Tests with models need UPSCALER_MODELS (the folder with the
/// downloaded models) and are skipped without it, or when their model is not in the folder.
final class UpscalerKitTests: XCTestCase {
    /// Smooth waves with hard edges and a colour on each side: easy to see a seam, a shift or swapped colours.
    private func drawn(_ w: Int, _ h: Int) -> Picture {
        Picture(w: w, h: h) { x, y in
            let u = Float(x) / Float(w), v = Float(y) / Float(h)
            let wave = 0.5 + 0.2 * sin(Float(x) * 0.35 + Float(y) * 0.12) + 0.1 * sin(Float(y) * 0.6)
            let box: Float = (x / 37 + y / 29) % 2 == 0 ? 0.12 : -0.08
            return (min(max(wave + box, 0), 1), min(max(wave * 0.7 + u * 0.2, 0), 1), min(max(0.3 + v * 0.4 - box, 0), 1))
        }
    }

    private func worst(_ a: Picture, _ b: Picture, edge: Int = 0) -> Float {
        XCTAssertEqual(a.size, b.size)
        var m: Float = 0
        for k in 0..<3 { for y in edge..<(a.h - edge) { for x in edge..<(a.w - edge) { m = max(m, abs(a.planes[k][y * a.w + x] - b.planes[k][y * a.w + x])) } } }
        return m
    }

    private func mean(_ a: Picture, _ b: Picture) -> Float {
        var s: Float = 0
        for k in 0..<3 { for i in 0..<(a.w * a.h) { s += abs(a.planes[k][i] - b.planes[k][i]) } }
        return s / Float(3 * a.w * a.h)
    }

    private func model(_ path: String) throws -> URL {
        guard let root = ProcessInfo.processInfo.environment["UPSCALER_MODELS"] else { throw XCTSkip("bez modelů") }
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("chybí \(path)") }
        return url
    }

    func testResizeKeepsPlace() {
        // a slope stays the same slope: no shift by a part of a pixel
        let slope = Picture(w: 64, h: 48) { x, y in (Float(x) / 64, Float(y) / 48, 0.5) }
        let up = slope.resized(w: 256, h: 192)
        let want = Picture(w: 256, h: 192) { x, y in ((Float(x) + 0.5) / 256 - 0.5 / 64, (Float(y) + 0.5) / 192 - 0.5 / 48, 0.5) }
        XCTAssertLessThan(worst(up, want, edge: 16), 0.002)
        XCTAssertLessThan(worst(up.resized(w: 64, h: 48), slope, edge: 4), 0.002)
    }

    func testTurnAndBack() {
        let p = drawn(30, 20)
        XCTAssertEqual(p.turned(clockwise: true).turned(clockwise: false).planes, p.planes)
        XCTAssertEqual(p.turned(clockwise: true).planes[0][0], p.planes[0][19 * 30])   // bottom left goes to top left
    }

    func testBrightnessOnly() {
        let p = drawn(40, 30), moved = p.withLuma(p.luma.map { $0 + 0.05 })
        XCTAssertEqual(moved.planes[2][77], p.planes[2][77] + 0.05, accuracy: 0.001)
    }

    func testLikeness() {
        let p = drawn(200, 120), soft = p.resized(w: 50, h: 30).resized(w: 200, h: 120)
        let same = Measure.likeness(p.luma, p.luma, w: 200, h: 120), worse = Measure.likeness(soft.luma, p.luma, w: 200, h: 120)
        XCTAssertEqual(same.ssim, 1, accuracy: 0.0001)
        XCTAssertEqual(same.detail, 1, accuracy: 0.0001)
        XCTAssertLessThan(worse.psnr, 40)
        XCTAssertLessThan(worse.ssim, same.ssim)
        XCTAssertLessThan(worse.detail, 1)
    }

    func testShimmer() {
        let still = [Float](repeating: 1, count: 100), m = Measure.Shimmer(w: 10, h: 10)
        for i in 0..<5 { m.add([Float](repeating: i % 2 == 0 ? 0.5 : 0.5 + 2 / 255, count: 100), still: still) }
        XCTAssertEqual(m.value, 2, accuracy: 0.01)
    }

    func testTilesCoverEverything() {
        for length in [100, 640, 1249, 1920, 3840] {
            let s = Network.steps(length, tile: 640, border: 16)
            var at = 0
            for t in s { XCTAssertEqual(t.start + t.keep.lowerBound, at); at += t.keep.count }
            XCTAssertEqual(at, length)
        }
    }

    /// The same picture whole and in tiles: no seams.
    private func seams(_ whole: Network, _ tiled: Network, file: StaticString = #filePath, line: UInt = #line) throws {
        let p = drawn(1280, 720), a = try whole.up(p, fresh: true), b = try tiled.up(p, fresh: true)
        XCTAssertGreaterThan(tiled.tiles(for: 1280, 720), 4)
        // the outer edge differs on purpose (tiles repeat the last pixel, the whole picture sees black behind it)
        XCTAssertLessThan(worst(a, b, edge: 40 * whole.factor), 0.03, file: file, line: line)
    }

    func testPiperSeams() throws {
        try seams(Network(name: "", package: model("pipersr-coreml/PiperSR_2x_frame_1280x720.mlpackage"), factor: 2, tile: (1280, 720), border: 14, units: .cpuAndGPU),
                  Network(name: "", package: model("pipersr-coreml/PiperSR_2x_frame_640x360.mlpackage"), factor: 2, tile: (640, 360), border: 14, units: .cpuAndGPU))
    }

    func testEsrganSeams() throws {
        try seams(Network(name: "", package: model("realesrgan-coreml/RealESRGAN_general_x4v3_1280x720.mlpackage"), factor: 4, tile: (1280, 720), border: 34, units: .cpuAndGPU),
                  Network(name: "", package: model("realesrgan-coreml/RealESRGAN_general_x4v3_512x512.mlpackage"), factor: 4, tile: (512, 512), border: 34, units: .cpuAndGPU))
    }

    /// Every model gives the picture in its place, with its colours and brightness.
    func testModelsKeepPlaceAndColour() throws {
        let p = Picture(w: 320, h: 240) { x, y in
            let a = 0.5 + 0.3 * sin(Float(x) * 0.12) * cos(Float(y) * 0.09)
            return (a, a * 0.6 + 0.1, 0.7 - a * 0.4)
        }
        var list: [Upscaler] = [
            try Network(name: "PiperSR", package: model("pipersr-coreml/PiperSR_2x_frame_640x360.mlpackage"), factor: 2, tile: (640, 360), border: 14, units: .cpuAndNeuralEngine),
            AppleScaler(), AppleScaler(still: true),
        ]
        // only PiperSR goes into the app, Real-ESRGAN does not have to be there
        if let esrgan = try? model("realesrgan-coreml/RealESRGAN_general_x4v3_512x512.mlpackage") {
            list.append(try Network(name: "Real-ESRGAN", package: esrgan, factor: 4, tile: (512, 512), border: 34, units: .cpuAndGPU))
        }
        let plain = p.resized(w: 1280, h: 960)
        for u in list {
            let big = try u.enlarge(p, scale: 4, fresh: true)
            print(u.name, "průměrný rozdíl", mean(big, plain), "největší", worst(big, plain, edge: 40))
            XCTAssertLessThan(mean(big, plain), 0.015, u.name)
            // shifted by half a pixel of the small picture either way it must fit worse
            for (dx, dy) in [(2, 0), (-2, 0), (0, 2), (0, -2)] {
                XCTAssertGreaterThan(mean(big.window(x: dx, y: dy, w: 1280, h: 960), plain), mean(big, plain), "\(u.name) posun \(dx) \(dy)")
            }
        }
        // portrait goes through Apple turned on its side
        let tall = p.turned(clockwise: true), up = try AppleScaler().up(tall, fresh: true)
        XCTAssertEqual(up.size, "960x1280")
        XCTAssertLessThan(mean(up, tall.resized(w: 960, h: 1280)), 0.012)
    }
}
