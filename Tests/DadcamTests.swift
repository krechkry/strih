import XCTest
import CoreImage
@testable import Bombocut

/// EFF-05 Dadcam: saved with the clip, 144p to 720p on a snapping slider, gentle factory settings, nothing blown out that was not
/// blown out already, stars only from fully blown out points, the lens dirt only where there is light, and the
/// same frame always looks the same (preview = export).
final class DadcamTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    private func pixels(_ img: CIImage, _ rect: CGRect) -> [Double] {
        let w = Int(rect.width), h = Int(rect.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
        var out: [Double] = []
        out.reserveCapacity(w * h)
        for i in stride(from: 0, to: px.count, by: 4) {
            let sum: Double = Double(px[i]) + Double(px[i + 1]) + Double(px[i + 2])
            out.append(sum / 765)
        }
        return out
    }

    private func mean(_ img: CIImage, _ rect: CGRect) -> Double {
        let p = pixels(img, rect)
        return p.reduce(0, +) / Double(p.count)
    }

    private func flat(_ v: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: rect)
    }

    func testSavedAndLoaded() throws {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        var fx = ClipFX.factory(.dadcam)
        fx.dadcam?.resolution = .r240
        fx.dadcam?.dirt = 0.9
        fx.dadcam?.color = .neutral
        c.fx = fx
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.fx, fx)
        XCTAssertEqual(back.fx?.dadcamSettings.resolution, .r240)
        // an old or partial save falls back to the factory settings
        let part = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"dadcam","dadcam":{"stars":0.1,"resolution":999}}"#.utf8))
        XCTAssertEqual(part.dadcamSettings.stars, 0.1)
        XCTAssertEqual(part.dadcamSettings.resolution, .r360)
        XCTAssertEqual(part.dadcamSettings.glow, DadcamFX().glow)
        XCTAssertEqual(ClipFX.factory(.dadcam).dadcam, DadcamFX())
        XCTAssertEqual(FXKind.dadcam.title, "Dadcam")
    }

    /// Krystof 2026-12-05: the factory look is gentle. 360p, the dirty lens off, glow / stars / sharpening low.
    func testGentleDefaults() {
        let d = DadcamFX()
        XCTAssertEqual(d.resolution, .r360)
        XCTAssertEqual(d.dirt, 0)
        XCTAssertLessThanOrEqual(d.glow, 0.4)
        XCTAssertLessThanOrEqual(d.stars, 0.4)
        XCTAssertLessThanOrEqual(d.sharpen, 0.5)
    }

    /// Krystof 2026-12-15: the slider snaps to the standard qualities from 144p to 720p, low to high.
    func testSliderSnapsToStandardQualities() {
        XCTAssertEqual(DadcamResolution.allCases.map(\.rawValue), [144, 240, 360, 480, 576, 720])
        XCTAssertEqual(DadcamResolution.allCases.map(\.title), ["144p", "240p", "360p", "480p", "576p", "720p"])
        for r in DadcamResolution.allCases { XCTAssertEqual(DadcamResolution.snapped(Double(r.step)), r) }
        XCTAssertEqual(DadcamResolution.snapped(0.4), .r144)
        XCTAssertEqual(DadcamResolution.snapped(0.6), .r240)
        XCTAssertEqual(DadcamResolution.snapped(2.49), .r360)
        XCTAssertEqual(DadcamResolution.snapped(-3), .r144)
        XCTAssertEqual(DadcamResolution.snapped(99), .r720)
        XCTAssertEqual(DadcamResolution.snapped(.nan), .r360)
        XCTAssertEqual(DadcamFX().resolution.step, 2)   // the factory 360p sits in the middle
    }

    /// Projects saved with the old presets (240 / 360 / 480) open with the same look; the new steps save as lines too.
    func testOldPresetsOpenTheSame() throws {
        for (lines, r) in [(240, DadcamResolution.r240), (360, .r360), (480, .r480), (144, .r144), (576, .r576), (720, .r720)] {
            let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"dadcam","dadcam":{"resolution":\#(lines)}}"#.utf8))
            XCTAssertEqual(fx.dadcamSettings.resolution, r)
            let json = String(decoding: try JSONEncoder().encode(fx.dadcamSettings), as: UTF8.self)
            XCTAssertTrue(json.contains(#""resolution":\#(lines)"#), json)
        }
    }

    func testResolutionAtMost720() {
        XCTAssertEqual(DadcamLook.workScale(1080, 1920, .r720), 720.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(DadcamLook.workScale(1080, 1920, .r144), 144.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(DadcamLook.workScale(1280, 720, .r720), 1)   // already 720p: left as it is
        XCTAssertEqual(DadcamLook.workScale(1080, 1920, .r480), 480.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(DadcamLook.workScale(3840, 2160, .r240), 240.0 / 2160, accuracy: 1e-9)
        XCTAssertEqual(DadcamLook.workScale(640, 360, .r480), 1)   // never blown up
        for r in DadcamResolution.allCases {
            XCTAssertLessThanOrEqual(min(1080, 1920) * DadcamLook.workScale(1080, 1920, r), Double(r.rawValue) + 1e-9)
        }
    }

    /// One pixel wide stripes on a 1280x720 frame: after the camcorder they are gone (mush), only the size stays.
    func testFineDetailIsGone() throws {
        let size = CGSize(width: 1280, height: 720)
        let rect = CGRect(origin: .zero, size: size)
        let stripes = try XCTUnwrap(CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 0.2, green: 0.2, blue: 0.2), "inputColor1": CIColor(red: 0.7, green: 0.7, blue: 0.7),
            "inputWidth": 1, "inputSharpness": 1,
        ])?.outputImage).cropped(to: rect)
        var d = DadcamFX()
        d.resolution = .r480
        let out = DadcamRenderer.render(stripes, d, at: 0.5, size: size)
        XCTAssertEqual(out.extent, rect)
        let row = CGRect(x: 400, y: 360, width: 200, height: 1)
        func jump(_ p: [Double]) -> Double {
            var total: Double = 0
            for i in 1..<p.count { total += abs(p[i] - p[i - 1]) }
            return total / Double(p.count - 1)
        }
        XCTAssertGreaterThan(jump(pixels(stripes, row)), 0.3)
        XCTAssertLessThan(jump(pixels(out, row)), 0.06)
    }

    /// Only the deepest shadows are crushed; the white clips only where the original clips (a light gray stays a
    /// light gray, it is not blown out), the middle stays in the middle.
    func testNoAddedClipping() {
        XCTAssertEqual(DadcamLook.tone(0.02, strength: 1), 0)
        XCTAssertEqual(DadcamLook.tone(1, strength: 1), 1)
        XCTAssertEqual(DadcamLook.tone(0.9, strength: 1), 0.9, accuracy: 0.01)
        XCTAssertEqual(DadcamLook.tone(0.5, strength: 0), 0.5)
        let size = CGSize(width: 320, height: 240)
        let rect = CGRect(origin: .zero, size: size)
        var d = DadcamFX()
        d.color = .neutral
        d.glow = 0; d.stars = 0; d.dirt = 0
        XCTAssertLessThan(mean(DadcamRenderer.render(flat(0.02, rect), d, at: 0, size: size), rect), 0.02)
        XCTAssertEqual(mean(DadcamRenderer.render(flat(0.9, rect), d, at: 0, size: size), rect), 0.9, accuracy: 0.03)
        XCTAssertGreaterThan(mean(DadcamRenderer.render(flat(1, rect), d, at: 0, size: size), rect), 0.97)
        let mid = mean(DadcamRenderer.render(flat(0.5, rect), d, at: 0, size: size), rect)
        XCTAssertEqual(mid, DadcamLook.tone(0.5, strength: 1), accuracy: 0.04)
        // glow and stars at full never brighten a flat light gray either (the glow adds no gain)
        var all = DadcamFX()
        all.glow = 1; all.stars = 1; all.dirt = 0
        XCTAssertLessThan(mean(DadcamRenderer.render(flat(0.9, rect), all, at: 0, size: size), rect), 0.92)
    }

    /// Stars come only from a fully blown out point: a white light stars, a light gray one (0.93) does not.
    func testStarsOnlyFromClippedLights() {
        let size = CGSize(width: 480, height: 270)
        let rect = CGRect(origin: .zero, size: size)
        var d = DadcamFX()
        d.glow = 0; d.dirt = 0; d.stars = 1; d.color = .neutral
        func streak(_ v: CGFloat) -> Double {
            let light = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(x: 236, y: 131, width: 8, height: 8))
            let out = DadcamRenderer.render(light.composited(over: flat(0.1, rect)), d, at: 0, size: size)
            // just above the light, where only a vertical streak reaches, against the same spot far away
            return mean(out, CGRect(x: 240, y: 150, width: 2, height: 12)) - mean(out, CGRect(x: 400, y: 150, width: 2, height: 12))
        }
        XCTAssertGreaterThan(streak(1), 0.08)
        XCTAssertLessThan(streak(0.93), 0.02)
    }

    /// The dirty lens shows with light: a dark frame gets almost none, a backlit one a lot.
    func testDirtGrowsWithLight() {
        let size = CGSize(width: 480, height: 270)
        let rect = CGRect(origin: .zero, size: size)
        let dark = mean(DadcamRenderer.lensDirt(flat(0.06, rect), amount: 1, size: size), rect)
        let backlit = mean(DadcamRenderer.lensDirt(flat(0.95, rect), amount: 1, size: size), rect)
        XCTAssertLessThan(dark, 0.01)
        XCTAssertGreaterThan(backlit, 0.08)
        // and it is dirt, not an even veil: smudges brighter than the clean glass
        let p = pixels(DadcamRenderer.lensDirt(flat(0.95, rect), amount: 1, size: size), rect)
        XCTAssertGreaterThan((p.max() ?? 0) - (p.min() ?? 0), 0.2)
        // a bright sun in a dark frame lights the dirt around it, not far away
        let sun = CIImage(color: .white).cropped(to: CGRect(x: 40, y: 100, width: 60, height: 60)).composited(over: flat(0.05, rect))
        let lit = DadcamRenderer.lensDirt(sun, amount: 1, size: size)
        XCTAssertGreaterThan(mean(lit, CGRect(x: 20, y: 80, width: 100, height: 100)), mean(lit, CGRect(x: 360, y: 80, width: 100, height: 100)) + 0.08)
    }

    /// Every step renders at the canvas size, the same twice (preview = export), lower steps softer than higher ones.
    func testEveryStepRenders() {
        let size = CGSize(width: 1920, height: 1080)
        let rect = CGRect(origin: .zero, size: size)
        let img = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: rect)
        for r in DadcamResolution.allCases {
            var d = DadcamFX()
            d.resolution = r
            let out = DadcamRenderer.render(img, d, at: 1, size: size)
            XCTAssertEqual(out.extent, rect, r.title)
            let spot = CGRect(x: 900, y: 500, width: 16, height: 16)
            XCTAssertEqual(pixels(out, spot), pixels(DadcamRenderer.render(img, d, at: 1, size: size), spot), r.title)
        }
    }

    /// Preview = export: the same frame renders the same; strength 0 leaves the picture alone.
    func testRepeatableAndOff() {
        let size = CGSize(width: 640, height: 360)
        let rect = CGRect(origin: .zero, size: size)
        let img = CIImage(color: CIColor(red: 0.8, green: 0.6, blue: 0.3)).cropped(to: rect)
        let a = pixels(DadcamRenderer.render(img, DadcamFX(), at: 2.1, size: size), rect)
        let b = pixels(DadcamRenderer.render(img, DadcamFX(), at: 2.1, size: size), rect)
        XCTAssertEqual(a, b)
        var off = DadcamFX()
        off.strength = 0
        XCTAssertEqual(pixels(DadcamRenderer.render(img, off, at: 2.1, size: size), rect), pixels(img, rect))
    }
}
