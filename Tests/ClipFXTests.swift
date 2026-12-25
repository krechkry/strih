import XCTest
import ImageIO
@testable import Bombocut

/// Effects (1.4 EFF): one per clip, saved with the clip, the shake stays inside the frame.
final class ClipFXTests: XCTestCase {
    func testClipKeepsItsEffect() throws {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        var fx = ClipFX.factory(.cameraShake)
        fx.shake?.intensity = 0.8
        fx.shake?.style = .impact
        c.fx = fx
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.fx, fx)
        // a clip without one doesn't write the key (old files and Android stay the same)
        let plain = String(decoding: try JSONEncoder().encode(Clip(mediaFile: "a.mp4", sourceDuration: 5)), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"fx\""))
    }

    func testMissingSettingsFallBack() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"cameraShake","shake":{"intensity":0.9}}"#.utf8))
        XCTAssertEqual(fx.shakeSettings.intensity, 0.9)
        XCTAssertEqual(fx.shakeSettings.shutter, 180)
        XCTAssertEqual(fx.censorSettings, CensorFX())
    }

    func testShakeIsRepeatableAndMoves() {
        var s = CameraShakeFX()
        s.intensity = 1
        let a = ShakeMotion.offset(s, at: 1.234), b = ShakeMotion.offset(s, at: 1.234)
        XCTAssertEqual(a.x, b.x)
        XCTAssertEqual(a.rotation, b.rotation)
        let moved = stride(from: 0.0, to: 2, by: 0.1).map { ShakeMotion.offset(s, at: $0).x }
        XCTAssertGreaterThan((moved.max() ?? 0) - (moved.min() ?? 0), 0.005)
        var other = s
        other.seed = 2
        XCTAssertNotEqual(ShakeMotion.offset(other, at: 1.234).x, a.x)
        s.intensity = 0
        XCTAssertEqual(ShakeMotion.offset(s, at: 1.234).x, 0)
    }

    /// Hide edges: the zoom covers the farthest the picture moves, for every style.
    func testZoomCoversTheShake() {
        for style in ShakeStyle.allCases {
            var s = CameraShakeFX()
            s.style = style
            s.intensity = 1
            s.rotation = 1
            s.frequency = 1
            let z = ShakeMotion.zoom(s, aspect: 9.0 / 16)
            let far = stride(from: 0.0, to: 6, by: 1.0 / 60).map { t -> Double in
                let o = ShakeMotion.offset(s, at: t)
                return max(abs(o.x), abs(o.y))
            }.max() ?? 0
            // the picture grows by (z - 1) / 2 of the canvas on each side: more than it ever moves
            XCTAssertGreaterThan((z - 1) / 2, far, "\(style)")
        }
    }

    func testShutterTimes() {
        XCTAssertEqual(FXRenderer.shutterTimes(1, shutter: 0, preview: true), [1])
        let t = FXRenderer.shutterTimes(1, shutter: 180, preview: false)
        XCTAssertEqual(t.count, 7)
        XCTAssertEqual(t.first!, 1 - 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(t.last!, 1 + 1.0 / 120, accuracy: 1e-9)
    }

    /// A fast move gets more sub-frames (a smooth smear, no visible copies), capped; a still picture keeps the minimum.
    func testShutterSamplesFollowTheMove() {
        XCTAssertEqual(FXRenderer.shutterSamples(0, preview: true), 3)
        XCTAssertEqual(FXRenderer.shutterSamples(0, preview: false), 7)
        XCTAssertEqual(FXRenderer.shutterSamples(30, preview: true), 9)
        XCTAssertEqual(FXRenderer.shutterSamples(30, preview: false), 21)
        XCTAssertEqual(FXRenderer.shutterSamples(5000, preview: true), 16)
        XCTAssertEqual(FXRenderer.shutterSamples(5000, preview: false), 64)
        // a slide across a 1920 px frame at 2000 px a second: 180 degree shutter = about 33 px of travel
        let t = FXRenderer.shutterTimes(1, shutter: 180, preview: false) { a, b in abs(b - a) * 2000 }
        XCTAssertEqual(t.count, 24)
        XCTAssertEqual(t.first!, 1 - 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(t.last!, 1 + 1.0 / 120, accuracy: 1e-9)
    }

    func testAverageOfManyKeepsBrightness() {
        let rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: rect)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(FXRenderer.average(Array(repeating: red, count: 37)), toBitmap: &px, rowBytes: 4,
                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        XCTAssertEqual(Double(px[0]), 255, accuracy: 3)
        XCTAssertEqual(Double(px[3]), 255, accuracy: 3)
    }

    // MARK: VHS (EFF-03)

    func testVHSSettingsFallBack() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"vhs","vhs":{"noise":0.9,"text":"rec"}}"#.utf8))
        XCTAssertEqual(fx.vhsSettings.noise, 0.9)
        XCTAssertEqual(fx.vhsSettings.text, .rec)
        XCTAssertEqual(fx.vhsSettings.scanlines, VHSFX().scanlines)
        XCTAssertTrue(fx.vhsSettings.tracking)
        XCTAssertEqual(ClipFX.factory(.vhs).vhs, VHSFX())
    }

    /// The tape look keeps the frame, keeps the picture recognisable, and the same frame always looks the same
    /// (preview = export); off (intensity 0) it leaves the picture alone.
    func testVHSRenders() throws {
        let size = CGSize(width: 320, height: 180)
        let rect = CGRect(origin: .zero, size: size)
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)
        var v = VHSFX()
        v.intensity = 1
        let a = FXRenderer.vhs(gray, v, at: 1.5, size: size)
        XCTAssertEqual(a.extent, rect)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        func mean(_ img: CIImage) -> Double {
            let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3 / 255
        }
        let m = mean(a)
        XCTAssertGreaterThan(m, 0.25)
        XCTAssertLessThan(m, 0.75)
        XCTAssertEqual(mean(FXRenderer.vhs(gray, v, at: 1.5, size: size)), m, accuracy: 1e-6)
        v.intensity = 0
        XCTAssertEqual(mean(FXRenderer.vhs(gray, v, at: 1.5, size: size)), mean(gray), accuracy: 1e-6)
    }

    /// iOS 1.5.2: a project saved with the old VHS keeps its values and gets the new parts' defaults; the new
    /// settings (and the tape's own date) are saved and read back.
    func testVHSOldProjectAndNewSettings() throws {
        let old = #"{"kind":"vhs","vhs":{"intensity":0.8,"scanlines":0.5,"noise":0.4,"tracking":true,"trackingAmount":0.5,"jitter":0.4,"bleed":0.5,"text":"play","date":true}}"#
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(old.utf8))
        let v = fx.vhsSettings
        XCTAssertEqual(v.intensity, 0.8)
        XCTAssertEqual(v.scanlines, 0.5)
        XCTAssertEqual(v.softness, VHSFX().softness)
        XCTAssertEqual(v.dropouts, VHSFX().dropouts)
        XCTAssertTrue(v.bottomNoise)
        XCTAssertTrue(v.edges)
        XCTAssertTrue(v.time)
        XCTAssertFalse(v.timecode)

        var n = VHSFX()
        n.softness = 0.2
        n.dropouts = 0.9
        n.bottomNoise = false
        n.edges = false
        n.time = false
        n.timecode = true
        let back = try JSONDecoder().decode(VHSFX.self, from: JSONEncoder().encode(n))
        XCTAssertEqual(back, n)
    }

    /// The tape's kernels compile, every frame of the new look keeps the frame's size and the same frame always
    /// looks the same (preview = export), for a whole frame, a layer and a layer's shape, tall and wide.
    func testVHSTapeRenders() throws {
        XCTAssertNotNil(VHSRenderer.tape)
        XCTAssertNotNil(VHSRenderer.tv)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        func mean(_ img: CIImage, _ r: CGRect) -> Double {
            let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3 / 255
        }
        var v = VHSFX()
        v.intensity = 1
        v.dropouts = 1
        v.timecode = true
        let shot = Date(timeIntervalSince1970: 820_454_400)
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 640, height: 360), CGSize(width: 40, height: 30)] {
            let rect = CGRect(origin: .zero, size: size)
            let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)
            for t in [0.0, 1.5, 7.25] {
                for text in VHSText.allCases {
                    v.text = text
                    let a = VHSRenderer.render(gray, v, at: t, size: size, clock: shot.addingTimeInterval(t))
                    XCTAssertEqual(a.extent, rect)
                    let m = mean(a, rect)
                    if size.width > 100 {   // a tiny picture is mostly screen text
                        XCTAssertGreaterThan(m, 0.2)
                        XCTAssertLessThan(m, 0.85)
                    }
                    XCTAssertEqual(mean(VHSRenderer.render(gray, v, at: t, size: size, clock: shot.addingTimeInterval(t)), rect), m, accuracy: 1e-6)
                }
                XCTAssertEqual(VHSRenderer.render(gray, v, at: t, size: size, whole: false).extent, rect)
                XCTAssertEqual(VHSRenderer.render(gray, v, at: t, size: size, shapeOnly: true, whole: false).extent, rect)
            }
        }
        // dark edges on a whole frame, none on a layer
        let size = CGSize(width: 640, height: 480)
        let rect = CGRect(origin: .zero, size: size)
        let white = CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9)).cropped(to: rect)
        v.text = .off
        v.time = false
        v.date = false
        v.timecode = false
        let leftCol = CGRect(x: 0, y: 100, width: 4, height: 280)
        XCTAssertLessThan(mean(VHSRenderer.render(white, v, at: 2, size: size), leftCol), 0.3)
        XCTAssertGreaterThan(mean(VHSRenderer.render(white, v, at: 2, size: size, whole: false), leftCol), 0.6)
        v.edges = false
        XCTAssertGreaterThan(mean(VHSRenderer.render(white, v, at: 2, size: size), leftCol), 0.6)
    }

    /// The VCR's screen text: every letter it can write is in the pixel font (7 rows, all as wide), and the stamps
    /// look like the reference ("APR 23.20", "3:48 PM", "15:48:47:26").
    func testVHSScreenText() {
        for (c, rows) in VHSFont.glyphs {
            XCTAssertEqual(rows.count, 7, "\(c)")
            XCTAssertEqual(Set(rows.map(\.count)).count, 1, "\(c)")
        }
        for c in "JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC0123456789: .AMPMSPRECTBC\u{25B6}\u{25CF}\u{1}" {
            XCTAssertNotNil(VHSFont.glyphs[c], "\(c)")
        }
        // a clip shot on 1 January 1996 at noon, 1.5 s into it
        let st = VHSRenderer.stamps(at: 1.5, clock: Date(timeIntervalSince1970: 820_497_601.5))
        XCTAssertNotNil(st.date.range(of: #"^[A-Z]{3} \d\d\.\d\d$"#, options: .regularExpression), st.date)
        XCTAssertNotNil(st.time.range(of: #"^\d{1,2}:\d\d (AM|PM)$"#, options: .regularExpression), st.time)
        XCTAssertNotNil(st.code.range(of: #"^\d\d:\d\d:\d\d:15$"#, options: .regularExpression), st.code)
        XCTAssertTrue(st.date.hasSuffix(".96"), st.date)
        // no date of its own: from when the app started, running with the clip
        XCTAssertEqual(VHSRenderer.clock(nil, at: 60).timeIntervalSince(VHSRenderer.sessionStart), 60, accuracy: 1e-6)
        XCTAssertNotNil(VHSFont.image("SP \u{25B6}", dot: 3, ink: .white))
        XCTAssertNotNil(VHSFont.image("15:48:47:26", dot: 3, ink: .white, box: true))
    }

    /// The tape's date is the footage's own (Krystof 2026-12-22): a photo's EXIF date, else the file's date,
    /// read once and kept; no file, no date (the renderer then uses today).
    /// A photo becomes a movie and the photo itself goes: the VHS date still has to be the photo's, not today.
    func testPhotoClipKeepsTheDayItWasShot() async throws {
        let jpg = FileManager.default.temporaryDirectory.appendingPathComponent("shot-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: jpg) }
        let img = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in c.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) }
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil))
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: "1996:01:01 12:00:00", kCGImagePropertyExifOffsetTimeOriginal: "+00:00"]
        CGImageDestinationAddImage(dest, try XCTUnwrap(img.cgImage), [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let movie = try await StillVideo.make(fromImageAt: jpg)
        defer { try? FileManager.default.removeItem(at: movie) }
        XCTAssertEqual(RecordedDate.of(movie.lastPathComponent)?.timeIntervalSince1970, 820_497_600)
        // played backwards it is still from that day
        let back = try await Reverser.reverse(movie, from: 0, to: 2) { _ in }
        defer { try? FileManager.default.removeItem(at: back) }
        XCTAssertEqual(RecordedDate.of(back.lastPathComponent)?.timeIntervalSince1970, 820_497_600)
    }

    func testVHSRecordedDate() throws {
        XCTAssertNil(RecordedDate.of(nil))
        XCTAssertNil(RecordedDate.of("/no/such/file-\(UUID().uuidString).mov"))
        let utc = RecordedDate.exifDate("1996:01:01 12:00:00", offset: "+00:00")
        XCTAssertEqual(utc?.timeIntervalSince1970, 820_497_600)
        XCTAssertNotNil(RecordedDate.exifDate("1996:01:01 12:00:00", offset: nil))
        XCTAssertNil(RecordedDate.exifDate("yesterday", offset: nil))

        // a JPEG with an EXIF date
        let dir = FileManager.default.temporaryDirectory
        let jpg = dir.appendingPathComponent("vhs-\(UUID().uuidString).jpg")
        let cg = CIContext().createCGImage(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)),
                                           from: CGRect(x: 0, y: 0, width: 8, height: 8))!
        let dest = CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil)!
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: "1996:01:01 12:00:00",
                                     kCGImagePropertyExifOffsetTimeOriginal: "+00:00"]
        CGImageDestinationAddImage(dest, cg, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        XCTAssertEqual(RecordedDate.of(jpg.path)?.timeIntervalSince1970, 820_497_600)

        // no date inside: the file's own
        let txt = dir.appendingPathComponent("vhs-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: txt)
        let d = try XCTUnwrap(RecordedDate.of(txt.path))
        XCTAssertLessThan(abs(d.timeIntervalSinceNow), 120)
    }

    /// The VHS filter: blacks lifted to a dull gray, whites a bit dimmer.
    func testVHSFilterWashesOut() {
        let black = FilterLooks.apply("vhs", (0, 0, 0))
        let white = FilterLooks.apply("vhs", (1, 1, 1))
        XCTAssertGreaterThan(black.1, 0.04)
        XCTAssertLessThan(white.1, 0.95)
    }

    /// Averaging sub-frames for motion blur keeps the brightness (it once came out 1/n as bright).
    func testAverageKeepsBrightness() {
        let rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: rect)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: rect)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        var px = [UInt8](repeating: 0, count: 4)
        let avg = FXRenderer.average([red, red, red, blue, blue, blue, red])
        ctx.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        XCTAssertEqual(Double(px[0]), 255 * 4 / 7, accuracy: 3)
        XCTAssertEqual(Double(px[2]), 255 * 3 / 7, accuracy: 3)
        XCTAssertEqual(Double(px[3]), 255, accuracy: 1)
    }
}
