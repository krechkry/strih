import AVFoundation
import CoreImage
import UIKit
import VideoToolbox
import XCTest
@testable import Bombocut

/// Adjust on log footage in numbers (iOS 1.6): counted in the light of the scene, nothing cut before the LUT.
final class LogMathTests: XCTestCase {
    private func ev(_ stops: Double) -> Effects { var e = Effects(); e.exposure = stops / 2; return e }

    /// A grey card and the steps around it, -2 to +2 stops: what comes out is that many stops more or less light.
    func testExposureIsStopsOnTheLens() {
        for curve in LogCurve.allCases {
            for light in [0.0, 0.002, 0.01, 0.02, 0.045, 0.09, 0.18, 0.36, 0.9, 2, 6] {
                for stops in [-2.0, -1, 0, 1, 2] {
                    let m = LogMath(ev(stops), curve)
                    let y = curve.signal(light)
                    let out = curve.light(m.value([y, y, y]).x)
                    XCTAssertEqual(out, light * pow(2, stops), accuracy: 1e-6 + light * 1e-6, "\(curve) \(light) \(stops)")
                }
            }
        }
    }

    /// The same against numbers worked out by hand from Sony's and Apple's papers.
    func testGreyCardByHand() {
        // S-Log3: (420 + log10((light + 0.01) / 0.19) * 261.5) / 1023
        let sony: [(Double, Double)] = [(-2, 0.27293), (-1, 0.33930), (0, 0.41056), (1, 0.48455), (2, 0.55998)]
        for (stops, y) in sony {
            XCTAssertEqual(LogMath(ev(stops), .sLog3).value(.init(repeating: 420.0 / 1023)).x, y, accuracy: 0.0001, "\(stops)")
        }
        // Apple Log: 0.08550479 * log2(light + 0.00964052) + 0.69336945
        let grey = LogCurve.appleLog.grey
        XCTAssertEqual(grey, 0.4883, accuracy: 0.0002)
        let apple: [(Double, Double)] = [(-2, 0.33477), (-1, 0.40888), (1, 0.57060), (2, 0.65449)]
        for (stops, y) in apple {
            XCTAssertEqual(LogMath(ev(stops), .appleLog).value(.init(repeating: grey)).x, y, accuracy: 0.0001, "\(stops)")
        }
    }

    /// Temp: a grey card under a bulb turns neutral, +1 takes back what -1 did, and a neutral stays as bright.
    func testWhiteBalance() {
        for curve in LogCurve.allCases {
            var cool = Effects(), warm = Effects()
            cool.temperature = -1; warm.temperature = 1
            // the card lit by 3500 K, as this camera records it
            let toXYZ = SLog3.toXYZ(curve.primaries)
            let light = toXYZ.inverse * (LogMath.white(3500, 0) * 0.18)
            let seen = LogMath.RGB(curve.signal(light.x), curve.signal(light.y), curve.signal(light.z))
            let out = LogMath(cool, curve).value(seen)
            let neutral = toXYZ.inverse * (LogMath.white(6500, 0) * 0.18)
            for k in 0..<3 { XCTAssertEqual(curve.light(out[k]), neutral[k], accuracy: 0.0005, "\(curve) \(k)") }
            let back = LogMath(warm, curve).value(out)
            for k in 0..<3 { XCTAssertEqual(back[k], seen[k], accuracy: 1e-6) }
            XCTAssertGreaterThan(back.x, out.x)
            XCTAssertLessThan(back.z, out.z)
        }
        var green = Effects(), pink = Effects()
        green.tint = -1; pink.tint = 1
        let g = LogCurve.sLog3.grey
        let a = LogMath(green, .sLog3).value(.init(repeating: g)), b = LogMath(pink, .sLog3).value(.init(repeating: g))
        XCTAssertGreaterThan(a.y, a.x); XCTAssertGreaterThan(a.y, a.z)
        XCTAssertLessThan(b.y, b.x); XCTAssertLessThan(b.y, b.z)
    }

    /// Contrast turns around the grey card, the other sliders keep black, and everything rises from dark to bright.
    func testShapes() {
        for curve in LogCurve.allCases {
            var e = Effects()
            e.contrast = 1
            XCTAssertEqual(LogMath(e, curve).value(.init(repeating: curve.grey)).x, curve.grey, accuracy: 1e-9)
            e = Effects(); e.saturation = -1
            let c = LogMath(e, curve).value([0.6, 0.4, 0.3])
            XCTAssertEqual(c.x, c.y, accuracy: 1e-9); XCTAssertEqual(c.y, c.z, accuracy: 1e-9)
            for (s, h) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (1, -1), (-1, 1), (0.4, 0.3)] {
                for stops in [-2.0, 0, 2] {
                    e = ev(stops); e.shadows = s; e.highlights = h
                    let m = LogMath(e, curve)
                    XCTAssertEqual(m.tone(curve.black, e.curveR), curve.black, accuracy: 0.004, "\(curve) \(s) \(h)")
                    var last = -1.0
                    for i in 0...500 {
                        let v = m.tone(Double(i) / 500 * 1.2, e.curveR)
                        XCTAssertGreaterThanOrEqual(v, last - 1e-9, "\(curve) \(s) \(h) \(stops) at \(i)")
                        last = v
                    }
                }
            }
            // Highlights work on the bright half, Shadows on the dark one
            e = Effects(); e.highlights = -1
            XCTAssertLessThan(LogMath(e, curve).tone(0.8, e.curveR), 0.72)
            e = Effects(); e.shadows = 1
            XCTAssertGreaterThan(LogMath(e, curve).tone(curve.signal(0.02), e.curveR), curve.signal(0.03))
        }
    }

    /// What +2 stops pushed over the top is still there: Highlights bring it back.
    func testNothingIsCutBetweenSliders() {
        var e = ev(2)
        let bright: Double = 0.88, brighter: Double = 0.92
        let m = LogMath(e, .sLog3)
        XCTAssertGreaterThan(m.value(.init(repeating: brighter)).x, 1)
        e.highlights = -1
        let n = LogMath(e, .sLog3)
        let a = n.value(.init(repeating: bright)).x, b = n.value(.init(repeating: brighter)).x
        XCTAssertLessThan(b, 1)
        XCTAssertGreaterThan(b - a, 0.01)
    }

    // MARK: Projects from older versions

    private func clip(_ json: String) throws -> Clip { try JSONDecoder().decode(Clip.self, from: Data(json.utf8)) }

    func testOldProjectsKeepTheirMath() throws {
        let id = UUID().uuidString
        let old = try clip(#"{"id":"\#(id)","mediaFile":"a.mov","sourceDuration":3,"effects":{"exposure":0.5}}"#)
        XCTAssertTrue(old.effects.countsOldWay)
        let plain = try clip(#"{"id":"\#(id)","mediaFile":"a.mov","sourceDuration":3,"effects":{"grain":0.5}}"#)
        XCTAssertEqual(plain.effects.math, Effects.newestMath)   // no colors set there: a new look may start
        // saved again it says nothing new, so an older version reads what it wrote
        let again = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        XCTAssertFalse(again.contains("math"))
        XCTAssertTrue(try JSONDecoder().decode(Clip.self, from: Data(again.utf8)).effects.countsOldWay)
        // set today
        var new = plain
        new.effects.exposure = 0.5
        let saved = String(decoding: try JSONEncoder().encode(new), as: UTF8.self)
        XCTAssertTrue(saved.contains(#""math":2"#))
        XCTAssertFalse(try JSONDecoder().decode(Clip.self, from: Data(saved.utf8)).effects.countsOldWay)
        // nothing set: nothing written
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("math"))
    }

    /// Keyframes: one from an older version is enough and the whole clip stays with the old math, new ones too.
    func testKeyframesCountOneWay() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 3)
        var a = Look(), b = Look()
        a.effects.exposure = 0.3; a.effects.math = 1
        b.effects.exposure = 0.1
        c.sharedKeyframes = [SharedKeyframe(t: 0, look: a), SharedKeyframe(t: 1, look: b)]
        var p = Project(name: "k")
        p.clips = [c]
        p.settleLooks()
        XCTAssertTrue(p.clips[0].keyframes.allSatisfy { $0.adjust?.effects.math == 1 })
        XCTAssertTrue(p.clips[0].look(atSource: 0.5).effects.countsOldWay)
        // read from a file the same
        let read = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertTrue(read.clips[0].look(atSource: 0.5).effects.countsOldWay)
        // all new: new, also in between
        a.effects.math = Effects.newestMath
        p.clips[0].sharedKeyframes = [SharedKeyframe(t: 0, look: a), SharedKeyframe(t: 1, look: b)]
        p.clips[0].effects = Effects()
        p.settleLooks()
        XCTAssertFalse(p.clips[0].look(atSource: 0.5).effects.countsOldWay)
        XCTAssertEqual(p.clips[0].look(atSource: 0.5).effects.math, Effects.newestMath)
    }

    /// Reset to nothing, the clip starts again with the new math; an old look put on another clip takes its math along.
    func testResetAndCopying() {
        var p = Project(name: "r")
        var old = Clip(mediaFile: "a.mov", sourceDuration: 3), fresh = Clip(mediaFile: "b.mov", sourceDuration: 3)
        old.effects.exposure = 0.4; old.effects.math = 1
        fresh.effects = old.effects        // Paste attributes does this
        p.clips = [old, fresh]
        p.settleLooks()
        XCTAssertTrue(p.clips[1].effects.countsOldWay)
        p.clips[0].effects.exposure = 0
        p.settleLooks()
        XCTAssertEqual(p.clips[0].effects.math, Effects.newestMath)
        p.clips[0].effects.exposure = 0.2
        p.settleLooks()
        XCTAssertFalse(p.clips[0].effects.countsOldWay)
    }

    func testWhichLog() {
        XCTAssertNil(LogCurve.of(nil, file: nil))
        XCTAssertNil(LogCurve.of(LookFilter(id: "bw"), file: nil))
        XCTAssertEqual(LogCurve.of(LookFilter(id: "logNeutral"), file: nil), .appleLog)
        XCTAssertEqual(LogCurve.of(LookFilter(id: "sLog3Neutral"), file: nil), .sLog3)
        XCTAssertEqual(LogCurve.of(LookFilter(id: "lut:mine"), file: .sGamut3), .sGamut3)
        for f in FilterLibrary.log { XCTAssertNotNil(FilterLibrary.logCurves[f.id], f.id) }
    }
}

/// The GPU does what `LogMath` says, for every slider, and ordinary pictures don't notice.
final class LogGradeTests: XCTestCase {
    static let space = CGColorSpace(name: CGColorSpace.itur_709)!
    static let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])

    static func image(_ px: [SIMD3<Double>]) -> CIImage {
        var f = [Float]()
        for p in px { f += [Float(p.x), Float(p.y), Float(p.z), 1] }
        let data = f.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: px.count * 16, size: CGSize(width: px.count, height: 1), format: .RGBAf, colorSpace: space)
    }

    static func numbers(_ img: CIImage, _ n: Int) -> [SIMD3<Double>] {
        var out = [Float](repeating: 0, count: n * 4)
        context.render(img, toBitmap: &out, rowBytes: n * 16, bounds: CGRect(x: 0, y: 0, width: n, height: 1), format: .RGBAf, colorSpace: space)
        return (0..<n).map { SIMD3(Double(out[$0 * 4]), Double(out[$0 * 4 + 1]), Double(out[$0 * 4 + 2])) }
    }

    /// Greys from under black to over the top, and colors.
    static let colors: [SIMD3<Double>] = (0...40).map { SIMD3(repeating: Double($0) / 40) } + [
        [0.62, 0.35, 0.32], [0.35, 0.60, 0.33], [0.30, 0.38, 0.62], [0.90, 0.45, 0.40], [0.55, 0.47, 0.42], [0.42, 0.44, 0.55],
    ]

    static func looks() -> [(String, Effects)] {
        var all: [(String, Effects)] = []
        func add(_ name: String, _ set: (inout Effects) -> Void) { var e = Effects(); set(&e); all.append((name, e)) }
        for s in [-2.0, -1, 1, 2] { add("ev \(s)") { $0.exposure = s / 2 } }
        for v in [-1.0, -0.4, 0.4, 1] {
            add("temp \(v)") { $0.temperature = v }
            add("tint \(v)") { $0.tint = v }
            add("contrast \(v)") { $0.contrast = v }
            add("saturation \(v)") { $0.saturation = v }
            add("highlights \(v)") { $0.highlights = v }
            add("shadows \(v)") { $0.shadows = v }
        }
        add("curves") { $0.curve = [0, 0.1, 0.2, 0.55, 0.8, 0.9]; $0.curveR = [0, 0.3, 0.5, 0.7, 1] }
        add("all") { $0.exposure = 0.5; $0.temperature = 0.3; $0.contrast = 0.4; $0.saturation = 0.3; $0.highlights = -0.6; $0.shadows = 0.4 }
        return all
    }

    func testTheGPUCountsLikeLogMath() {
        for curve in LogCurve.allCases {
            for (name, e) in Self.looks() {
                let m = LogMath(e, curve)
                let got = Self.numbers(LogGrade.apply(Self.image(Self.colors), e, nil, log: curve), Self.colors.count)
                for (c, g) in zip(Self.colors, got) {
                    let want = m.value(c)
                    for k in 0..<3 where want[k] > -0.3 && want[k] < 1.6 {
                        XCTAssertEqual(g[k], want[k], accuracy: 0.0025, "\(curve) \(name) \(c) channel \(k)")
                    }
                }
            }
        }
    }

    /// No Adjust, an ordinary picture, or Adjust from an older version: exactly what it was before 1.6.
    func testNothingElseChanges() {
        let img = Self.image(Self.colors), n = Self.colors.count
        for f in [nil, LookFilter(id: "sLog3Neutral"), LookFilter(id: "logNeutral"), LookFilter(id: "bw", strength: 0.7)] as [LookFilter?] {
            for log in [nil, LogCurve.sLog3, .appleLog] as [LogCurve?] {
                XCTAssertEqual(Self.numbers(LogGrade.apply(img, Effects(), f, log: log), n), Self.numbers(FilterRenderer.apply(img, f), n))
                for (name, var e) in Self.looks() {
                    let was = Self.numbers(FilterRenderer.apply(EffectsRenderer.color(img, e), f), n)
                    if LogCurve.of(f, file: log) == nil {
                        XCTAssertEqual(Self.numbers(LogGrade.apply(img, e, f, log: log), n), was, name)
                    }
                    e.math = 1
                    XCTAssertEqual(Self.numbers(LogGrade.apply(img, e, f, log: log), n), was, "old \(name)")
                }
            }
        }
    }

    /// Clouds the LUT shows as one white come apart when Exposure goes down one and two stops.
    func testABurntSkyComesBack() {
        for (curve, id) in [(LogCurve.sLog3, "sLog3Neutral"), (.appleLog, "logNeutral")] {
            let sky = (0...10).map { SIMD3<Double>(repeating: 0.84 + 0.01 * Double($0)) }   // up to 0.94: far over white
            func spread(_ stops: Double) -> Double {
                var e = Effects(); e.exposure = stops / 2
                let v = Self.numbers(LogGrade.apply(Self.image(sky), e, LookFilter(id: id), log: curve), sky.count).map(\.y)
                return (v.max()! - v.min()!) * 255
            }
            fputs("OUT sky \(curve) 0: \(spread(0)) -1: \(spread(-1)) -2: \(spread(-2))\n", stderr)
            XCTAssertGreaterThan(spread(-1), spread(0) * 1.3, "\(curve)")
            XCTAssertGreaterThan(spread(-2), spread(-1) * 1.1, "\(curve)")
            XCTAssertGreaterThan(spread(-2), 8, "\(curve)")
        }
    }

    /// A smooth ramp stays one through every slider and the LUT: no step bigger than the ramp's own slope makes, no way back.
    func testNoSteps() {
        let n = 4000
        for (curve, id) in [(LogCurve.sLog3, "sLog3Neutral"), (.appleLog, "logNeutral")] {
            let from: Double = curve.black
            let ramp = (0..<n).map { SIMD3<Double>(repeating: from + (0.95 - from) * Double($0) / Double(n - 1)) }
            for (name, e) in Self.looks() where name != "curves" {
                let v = Self.numbers(LogGrade.apply(Self.image(ramp), e, LookFilter(id: id), log: curve), n).map(\.y)
                var worst = 0.0, back = 0.0
                for i in 1..<n { worst = max(worst, v[i] - v[i - 1]); back = max(back, v[i - 1] - v[i]) }
                XCTAssertLessThan(worst * 255, 1.2, "\(curve) \(name)")
                XCTAssertLessThan(back * 255, 0.6, "\(curve) \(name)")
            }
        }
    }

    /// Saturation and HSL work on the finished colors when a LOG filter is on, on the log when nothing converts it.
    func testColorsAreChangedAfterTheConversion() {
        let img = Self.image(Self.colors), n = Self.colors.count
        var e = Effects()
        e.saturation = 0.6
        e.hslSat[0] = 0.8
        let f = LookFilter(id: "sLog3Neutral")
        let want = Self.numbers(EffectsRenderer.color(FilterRenderer.apply(img, f), e), n)
        XCTAssertEqual(Self.numbers(LogGrade.apply(img, e, f, log: .sLog3), n), want)
    }

    /// An imported LUT on a clip known to be log: Adjust goes before it just like before a LOG filter (here the same LUT
    /// both ways). On a clip that isn't log it stays the ordinary way.
    func testImportedLUT() throws {
        let from = try XCTUnwrap(Bundle.main.url(forResource: "LogNeutral", withExtension: "cube"))
        let file = "Log test \(UUID().uuidString.prefix(6)).cube"
        try FileManager.default.createDirectory(at: LUTLibrary.folder, withIntermediateDirectories: true)
        let to = LUTLibrary.folder.appendingPathComponent(file)
        try FileManager.default.copyItem(at: from, to: to)
        defer { try? FileManager.default.removeItem(at: to) }
        let own = LookFilter(id: FilterLibrary.lutID(file)), built = LookFilter(id: "logNeutral")
        XCTAssertTrue(FilterRenderer.converts(own))
        XCTAssertFalse(FilterRenderer.converts(LookFilter(id: "bw")))
        let img = Self.image(Self.colors), n = Self.colors.count
        for (name, e) in Self.looks() {
            let mine = Self.numbers(LogGrade.apply(img, e, own, log: .appleLog), n)
            XCTAssertEqual(mine, Self.numbers(LogGrade.apply(img, e, built, log: .appleLog), n), name)
            let ordinary = Self.numbers(LogGrade.apply(img, e, own, log: nil), n)
            XCTAssertEqual(ordinary, Self.numbers(FilterRenderer.apply(EffectsRenderer.color(img, e), own), n), name)
        }
    }
}
