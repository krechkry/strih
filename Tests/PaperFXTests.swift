import AVFoundation
import CoreImage
import CryptoKit
import ImageIO
import XCTest
@testable import Bombocut

/// Paper Texture (iOS 1.5.2 45, Krystof 2026-12-23): the flaws of real paper over the picture in Multiply. The paper
/// is white, so the picture keeps its brightness; however a sheet is turned, no corner and no seam of it shows; which
/// sheet lies where comes from the clip, so the preview and the export are the same.
final class PaperFXTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                          .workingFormat: CIFormat.RGBAf])

    private func render(_ img: CIImage, _ rect: CGRect) -> [Float] {
        let w = Int(rect.width), h = Int(rect.height)
        var px = [Float](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
        return px
    }

    private func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ size: CGSize, alpha a: CGFloat = 1) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, alpha: a)).cropped(to: CGRect(origin: .zero, size: size))
    }

    private func red(_ px: [Float]) -> [Float] { stride(from: 0, to: px.count, by: 4).map { px[$0] } }
    private func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(max(v.count, 1)) }

    /// The effect as 1.5.2 made it: single papers, Random rotation at 45 degrees.
    private func before(_ kind: PaperKind = .mid, amount: Double = 0.5, rotation: Double = 0.25, hold: Int = 3) -> PaperFX {
        PaperFX(kind: kind, amount: amount, rotation: rotation, hold: hold, family: nil)
    }

    // MARK: Settings

    func testRegisteredLikeTheOthers() {
        XCTAssertEqual(FXKind.paper.title, "Paper Texture")
        XCTAssertTrue(FXKind.library.contains(.paper))
        XCTAssertTrue(FXKind.paper.onWholeFrame)
        XCTAssertTrue(FXKind.paper.fitsStack)
        for o in [Overlay(kind: .adjustment, start: 0, duration: 1), Overlay(kind: .text("Hi"), start: 0, duration: 1),
                  Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)] { XCTAssertTrue(FXKind.paper.fits(o)) }
        XCTAssertEqual(ClipFX.factory(.paper).paperSettings, PaperFX())
        XCTAssertFalse(PaperFX().isStill)
        XCTAssertEqual(PaperFX().hold, WiggleFX().hold)      // both jump at the same moments at first
    }

    func testReadsWhatItCan() throws {
        func read(_ s: String) throws -> PaperFX { try JSONDecoder().decode(PaperFX.self, from: Data(s.utf8)) }
        XCTAssertEqual(try read("{}"), before())          // no `family`: from 1.5.2
        XCTAssertEqual(try read(#"{"family":2}"#), PaperFX())
        XCTAssertEqual(try read(#"{"family":"x"}"#), before())
        XCTAssertEqual(try read(#"{"kind":"torn","amount":"x","hold":2.5,"rotation":1}"#).kind, .mid)
        XCTAssertEqual(try read(#"{"kind":"dirty","amount":0.7,"rotation":0,"hold":0}"#), PaperFX(kind: .dirty, amount: 0.7, rotation: 0, hold: 0, family: nil))
        for p in [PaperFX(kind: .clean, amount: 0.2, rotation: 0.9, hold: 7), before(.dirty, hold: 2)] {
            XCTAssertEqual(try JSONDecoder().decode(PaperFX.self, from: JSONEncoder().encode(p)), p)
        }
        // broken numbers never reach the picture
        XCTAssertEqual(PaperFX(amount: .nan).strength, 0)
        XCTAssertEqual(PaperFX(rotation: .infinity).degrees, 0)
        XCTAssertEqual(PaperFX(amount: 0.5).strength, 1)
        XCTAssertEqual(PaperFX(rotation: 1).degrees, 180)
    }

    /// Older versions don't know the effect: a project with it anywhere says so and opens there to look at only.
    func testAProjectSaysItNeedsThePaper() throws {
        var clip = Clip(mediaFile: "a.mov", sourceDuration: 5)
        var layer = Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)
        var stack = ClipStack(clipIDs: [clip.id])
        var p = Project(name: "paper")
        p.clips = [clip]
        p.overlays = [layer]
        p.stacks = [stack]
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
        let fx = [ClipFX.factory(.wiggle), ClipFX.factory(.paper)]
        clip.fxs = fx
        layer.fxs = fx
        stack.fxs = fx
        for change in [{ $0.clips = [clip] }, { $0.overlays = [layer] }, { $0.stacks = [stack] }] as [(inout Project) -> Void] {
            var q = p
            change(&q)
            XCTAssertEqual(ProjectFormat.needed(by: q).needs, ["fx.paper"])
            XCTAssertEqual(ProjectFormat.needed(by: q).format, 1)
            let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(q))
            XCTAssertFalse(back.isSealed)
            XCTAssertEqual(back, q)
        }
        XCTAssertTrue(ProjectFormat.fits(format: 1, needs: ["fx.paper"]))
    }

    // MARK: Projects from 1.5.2

    /// An effect saved by 1.5.2 keeps its papers and how they lie, to the last digit (numbers and photos taken from
    /// 1.5.2; the finished pictures of both versions were compared too, bit by bit, 2026-12-26), and its file says
    /// the same as before.
    func testAnEffectFromBeforeStaysExactlyAsItWas() throws {
        let file = #"{"amount":0.5,"hold":3,"kind":"dirty","rotation":0.25}"#
        let p = try ProjectCoder.decode(PaperFX.self, from: Data(file.utf8))
        XCTAssertFalse(p.alike)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: ProjectCoder.encode(p)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: Data(file.utf8)) as? NSDictionary)
        let seed = PaperSheet.seed("clip A")
        XCTAssertEqual((0..<4).map { p.sheet($0, seed: seed) }, [
            PaperSheet(photo: 1, angle: -0.00530891434902069, x: 0.05616718344390392, y: 0.2969918972812593, mirrored: false),
            PaperSheet(photo: 2, angle: 0.5415990216703228, x: 0.8231544697191566, y: 0.11180669185705483, mirrored: true),
            PaperSheet(photo: 0, angle: -0.6817602201296897, x: 0.34065633662976325, y: 0.08995527704246342, mirrored: false),
            PaperSheet(photo: 1, angle: 0.39985848062499796, x: 0.048695911187678576, y: 0.6332080061547458, mirrored: false),
        ])
        XCTAssertEqual(before(.clean, rotation: 0, hold: 0).sheet(5, seed: seed),
                       PaperSheet(photo: 0, angle: 0, x: 0.6654794916976243, y: 0.6958735932130367, mirrored: true))
        let dir = try XCTUnwrap(PaperRenderer.folder)
        let photos = ["clean-1": "3b411e554f852fef", "clean-2": "f82e961e710442d9", "clean-3": "1aeddcb68c9b2c9d",
                      "mid-1": "f77543fff45fc8ee", "mid-2": "e32f64d63a6b6887", "mid-3": "3942f19279fc8f87",
                      "dirty-1": "080fb853dafdca71", "dirty-2": "188b70f0c710a173", "dirty-3": "b91a131db9d8204c"]
        for kind in PaperKind.allCases {
            for k in 0..<PaperKind.singles {
                let name = kind.photo(k, family: false)
                let sum = SHA256.hash(data: try Data(contentsOf: dir.appendingPathComponent(name + ".jpg")))
                XCTAssertEqual(sum.prefix(8).map { String(format: "%02x", $0) }.joined(), photos[name], name)
                XCTAssertEqual(PaperRenderer.photo(kind, k, family: false, side: 4400)?.size, 2048)
            }
        }
    }

    /// A copied effect and one saved in Favorites keep their sheets, old and new ones; a new effect takes the settings
    /// used last, but always gets the new sheets, and Reset gives them too.
    func testWhoGetsTheNewSheets() throws {
        for p in [before(.dirty), PaperFX(kind: .dirty)] {
            var clip = Clip(mediaFile: "a.mov", sourceDuration: 5)
            clip.fxs = [ClipFX(kind: .paper, paper: p)]
            let back = try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(clip))
            XCTAssertEqual(back.fxs.first?.paperSettings, p)
            // the way Favorites are kept
            let kept = SavedFXStack(name: "mine", effects: clip.fxs)
            XCTAssertEqual(try XCTUnwrap(FXFavoriteStacks.decode(JSONEncoder().encode([kept]))).first?.effects.first?.paperSettings, p)
        }
        let key = "fxLast.paper", was = UserDefaults.standard.data(forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(ClipFX.remembered(.paper).paperSettings, PaperFX())
        ClipFX(kind: .paper, paper: before(.dirty, amount: 0.8, rotation: 0.6, hold: 6)).remember()
        XCTAssertEqual(ClipFX.remembered(.paper).paperSettings, PaperFX(kind: .dirty, amount: 0.8, rotation: 0, hold: 6))
        ClipFX(kind: .paper, paper: PaperFX(kind: .clean, amount: 0.8, rotation: 0.6, hold: 6)).remember()
        XCTAssertEqual(ClipFX.remembered(.paper).paperSettings, PaperFX(kind: .clean, amount: 0.8, rotation: 0.6, hold: 6))
        XCTAssertTrue(ClipFX.factory(.paper).paperSettings.alike)
    }

    // MARK: Which sheet

    /// The sheets of a family take turns at the same place, so nothing big jumps. Random rotation turns them, and
    /// moves them the more the further it is.
    func testAlikeSheetsStayInPlace() {
        let a = PaperSheet.seed("clip A"), b = PaperSheet.seed("clip B")
        let p = PaperFX()
        let sheets = (-20..<100).map { p.sheet($0, seed: a) }
        for (x, y) in zip(sheets, sheets.dropFirst()) { XCTAssertNotEqual(x.photo, y.photo) }
        XCTAssertEqual(Set(sheets.map(\.photo)), Set(0..<PaperKind.sheets))
        XCTAssertTrue((sheets + (0..<20).map { p.sheet($0, seed: b) }).allSatisfy { $0.angle == 0 && $0.x == 0.5 && $0.y == 0.5 && !$0.mirrored })
        for rotation in [0.02, 0.25, 1] {
            let q = PaperFX(rotation: rotation)
            let all = (0..<400).map { q.sheet($0, seed: a) }
            XCTAssertEqual(all, (0..<400).map { q.sheet($0, seed: a) })
            XCTAssertTrue(all.allSatisfy { abs($0.angle) <= rotation * .pi && abs($0.x - 0.5) <= rotation / 2 && abs($0.y - 0.5) <= rotation / 2 })
            XCTAssertGreaterThan(all.map(\.angle).max()!, 0.8 * rotation * .pi)
            XCTAssertGreaterThan(all.map(\.x).max()! - 0.5, 0.4 * rotation)
        }
        let still = PaperFX(rotation: 1, hold: 0)
        XCTAssertEqual(still.sheet(0, seed: a), still.sheet(7, seed: b))
        XCTAssertGreaterThan(abs(still.sheet(0, seed: a).angle), 0.5)
    }

    func testSheetsAreDrawnByLotFromTheClip() {
        let p = before()
        let seed = PaperSheet.seed("clip A"), other = PaperSheet.seed("clip B")
        XCTAssertEqual(PaperSheet.seed(""), 2_166_136_261)
        let a = (-20..<400).map { p.sheet($0, seed: seed) }
        XCTAssertEqual(a, (-20..<400).map { p.sheet($0, seed: seed) })
        XCTAssertNotEqual(a, (-20..<400).map { p.sheet($0, seed: other) })
        for (x, y) in zip(a, a.dropFirst()) { XCTAssertNotEqual(x.photo, y.photo) }          // never the same twice in a row
        XCTAssertEqual(Set(a.map(\.photo)), Set(0..<PaperKind.singles))
        XCTAssertEqual(Set(a).count, a.count)                                                 // and never lying the same way
        XCTAssertTrue(a.allSatisfy { abs($0.angle) <= 45 * .pi / 180 && (0..<1).contains($0.x) && (0..<1).contains($0.y) })
        let far: Double = 35 * Double.pi / 180
        XCTAssertGreaterThan(a.map(\.angle).max()!, far)
        XCTAssertLessThan(a.map(\.angle).min()!, -far)
        XCTAssertTrue((120...300).contains(a.filter(\.mirrored).count))
        // Random rotation 0: only moved and mirrored
        XCTAssertTrue((0..<50).allSatisfy { before(rotation: 0).sheet($0, seed: seed).angle == 0 })
        // the one that stays is the same on every clip and layer, and Random rotation still turns it
        let still = before(rotation: 1, hold: 0)
        XCTAssertEqual(still.sheet(0, seed: seed), still.sheet(0, seed: PaperSheet.seed("clip B")))
        XCTAssertGreaterThan(abs(still.sheet(0, seed: seed).angle), 0.5)
        XCTAssertNotEqual(before(hold: 1).sheet(0, seed: seed), before(hold: 1).sheet(0, seed: PaperSheet.seed("clip B")))
        // the same moments as Wiggle, or one sheet for good
        for n in 0..<200 {
            let t = Double(n) / 30
            XCTAssertEqual(PaperFX(hold: 4).number(at: t), HoldFrames.index(t, hold: 4))
            XCTAssertEqual(PaperFX(hold: 0).number(at: t), 0)
        }
        let steps = FrameSteps(fps: 12)
        XCTAssertEqual((0..<8).map { PaperFX().number(at: steps.start($0), steps: steps) }, Array(0..<8))
    }

    // MARK: The photos

    private func pixels(_ url: URL) throws -> (n: Int, px: [UInt8]) {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(cg.width, cg.height)
        var px = [UInt8](repeating: 0, count: cg.width * cg.height)
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width,
                      space: cg.colorSpace!, bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        return (cg.width, px)
    }

    /// Every kind has its photos, gray, mostly white, and with no line where they repeat. Small enough all together,
    /// and each says where it is from.
    func testPhotosAreReadyForMultiply() throws {
        let dir = try XCTUnwrap(PaperRenderer.folder, "PaperTextures missing in the app")
        let about = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("sources.json"))) as? [String: Any])
        XCTAssertEqual(about["license"] as? String, "CC0-1.0")
        let sources = try XCTUnwrap(about["sources"] as? [String: [String: String]])
        let textures = try XCTUnwrap(about["textures"] as? [String: [String: Any]])
        XCTAssertEqual(textures.count, PaperKind.allCases.count * (PaperKind.sheets + PaperKind.singles))
        var bytes = 0, darkness: [PaperKind: Double] = [:]
        for (kind, family) in PaperKind.allCases.flatMap({ [($0, false), ($0, true)] }) {
            for k in 0..<kind.sheets(family: family) {
                let name = kind.photo(k, family: family)
                let from = try XCTUnwrap(textures[name]?["from"] as? [String], name)
                XCTAssertFalse(from.isEmpty)
                for f in from { XCTAssertTrue(sources[f]?["url"]?.hasPrefix("https://") == true, "\(name): \(f)") }
                let url = dir.appendingPathComponent(name + ".jpg")
                bytes += try Data(contentsOf: url).count
                let (n, px) = try pixels(url)
                XCTAssertEqual(n, PaperRenderer.full(family: family), name)
                var count = [Int](repeating: 0, count: 256)
                px.withUnsafeBufferPointer { p in for v in p { count[Int(v)] += 1 } }
                XCTAssertGreaterThan(count[241...].reduce(0, +), n * n / 10, "\(name): the paper itself isn't white")
                var light = 0
                for (v, many) in count.enumerated() { light += v * many }
                let avg: Double = Double(light) / Double(n * n * 255)
                XCTAssertGreaterThan(avg, kind == .dirty ? 0.75 : 0.85, "\(name): darkens the whole picture")
                if family { darkness[kind, default: 0] += 1 - avg }
                // a step over the edge is no bigger than a step anywhere inside
                // (between two columns, and between two rows)
                func columns(_ a: Int, _ b: Int) -> Double {
                    var sum = 0
                    for y in 0..<n { sum += abs(Int(px[y * n + a]) - Int(px[y * n + b])) }
                    return Double(sum) / Double(n)
                }
                func rows(_ a: Int, _ b: Int) -> Double {
                    var sum = 0
                    for x in 0..<n { sum += abs(Int(px[a * n + x]) - Int(px[b * n + x])) }
                    return Double(sum) / Double(n)
                }
                let across = max(columns(0, n - 1), rows(0, n - 1))
                var inside = 0.0
                for k in stride(from: 100, to: n - 100, by: 97) { inside = max(inside, columns(k, k + 1), rows(k, k + 1)) }
                XCTAssertLessThan(across, inside * 1.6 + 1, "\(name): a seam")
            }
        }
        XCTAssertLessThan(bytes, 9_000_000)
        XCTAssertLessThan(darkness[.clean]!, darkness[.dirty]!)
        XCTAssertLessThan(darkness[.mid]!, darkness[.dirty]!)
    }

    /// The five sheets of a kind are equally bright and equally strong, the same big folds and stains lie at the same
    /// place on all of them, and still no two are the same. The kinds differ from each other.
    func testSheetsOfAKindAreAlike() throws {
        let dir = try XCTUnwrap(PaperRenderer.folder)
        var contrast: [PaperKind: Double] = [:]
        for kind in PaperKind.allCases {
            var all: [(mean: Double, spread: Double, rough: [Double], px: [UInt8])] = []
            for k in 0..<PaperKind.sheets {
                let (n, px) = try pixels(dir.appendingPathComponent(kind.photo(k, family: true) + ".jpg"))
                var sum = 0, squares = 0
                px.withUnsafeBufferPointer { p in for v in p { sum += Int(v); squares += Int(v) * Int(v) } }
                let mean = Double(sum) / Double(n * n)
                // the big things only: averages of 32 x 32 pixels
                let m = n / 32
                var rough = [Double](repeating: 0, count: m * m)
                px.withUnsafeBufferPointer { p in for y in 0..<n { for x in 0..<n { rough[y / 32 * m + x / 32] += Double(p[y * n + x]) / 1024 } } }
                all.append((mean, (Double(squares) / Double(n * n) - mean * mean).squareRoot(), rough, px))
            }
            for a in all {
                XCTAssertEqual(a.mean, all[0].mean, accuracy: 0.3, "\(kind)")
                XCTAssertEqual(a.spread, all[0].spread, accuracy: 0.3, "\(kind)")
            }
            contrast[kind] = all[0].spread
            for i in 0..<all.count {
                for j in 0..<i {
                    var off = 0, big = 0.0
                    for k in stride(from: 0, to: all[i].px.count, by: 7) { off += abs(Int(all[i].px[k]) - Int(all[j].px[k])) }
                    for k in all[i].rough.indices { big += abs(all[i].rough[k] - all[j].rough[k]) }
                    XCTAssertGreaterThan(Double(off) / Double(all[i].px.count / 7), 1.5, "\(kind) \(i) \(j): the same sheet")
                    XCTAssertLessThan(big / Double(all[i].rough.count), 2.5, "\(kind) \(i) \(j): a big thing jumps")
                }
            }
        }
        XCTAssertGreaterThan(contrast[.dirty]!, contrast[.mid]! * 1.5)
    }

    /// What Krystof saw as flicker: the picture's brightness and its big shapes no longer change from sheet to sheet,
    /// the way they did in 1.5.2. The sheets still change.
    func testDoesNotFlicker() {
        let size = CGSize(width: 270, height: 480), rect = CGRect(origin: .zero, size: CGSize(width: 270, height: 480))
        func change(_ fx: PaperFX) -> (light: Double, shapes: Double, pixels: Double) {
            var last: (Double, [Double], [Float])?
            var light = 0.0, shapes = 0.0, pixels = 0.0
            for n in 0..<10 {
                let v = red(render(PaperRenderer.render(plain(0.8, 0.8, 0.8, size), fx, at: (Double(n) + 0.5) / 10, size: size, key: "clip A"), rect))
                var big = [Double](repeating: 0, count: 27 * 48)
                for y in 0..<480 { for x in 0..<270 { big[y / 10 * 27 + x / 10] += Double(v[y * 270 + x]) * 2.55 } }
                let mean = big.reduce(0, +) / Double(big.count)
                if let (m, b, p) = last {
                    light = max(light, abs(m - mean))
                    shapes += zip(b, big).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(big.count) / 9
                    pixels += zip(p, v).reduce(0) { $0 + Double(abs($1.0 - $1.1)) } * 255 / Double(v.count) / 9
                }
                last = (mean, big, v)
            }
            return (light, shapes, pixels)
        }
        for kind in PaperKind.allCases {
            let now = change(PaperFX(kind: kind)), was = change(before(kind))
            XCTAssertLessThan(now.light, 0.3, "\(kind)")            // steps of 255
            XCTAssertGreaterThan(was.light, 1, "\(kind)")
            XCTAssertLessThan(now.shapes, was.shapes / 2, "\(kind)")
            XCTAssertGreaterThan(now.pixels, 0.8, "\(kind): nothing lives")
        }
    }

    // MARK: The picture

    /// Its own photos for a test: the app's folder comes back after.
    private func withPhotos(_ make: (Int, Int) -> UInt8, _ body: () throws -> Void) throws {
        let n = 2048
        var px = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { px[y * n + x] = make(x, y) } }
        let cg = try px.withUnsafeMutableBytes {
            try XCTUnwrap(CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                    space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("paper-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for kind in PaperKind.allCases {
            for name in (0..<PaperKind.sheets).map({ kind.photo($0, family: true) }) + (0..<PaperKind.singles).map({ kind.photo($0, family: false) }) {
                let url = dir.appendingPathComponent(name + ".jpg")
                let to = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
                CGImageDestinationAddImage(to, cg, [kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
                XCTAssertTrue(CGImageDestinationFinalize(to))
            }
        }
        let was = PaperRenderer.folder
        PaperRenderer.use(folder: dir)
        defer {
            PaperRenderer.use(folder: was)
            try? FileManager.default.removeItem(at: dir)
        }
        try body()
    }

    /// Paper that is one even gray: turned every way, on tall, wide and square pictures, every single pixel has it.
    /// A corner or a gap would leave the picture untouched (or black) there.
    func testNoCornerOrGapEverShows() throws {
        try withPhotos({ _, _ in 128 }) {
            for size in [CGSize(width: 180, height: 320), CGSize(width: 320, height: 135), CGSize(width: 200, height: 200)] {
                for deg in stride(from: -180.0, through: 180, by: 15) {
                    for mirrored in [false, true] {
                        let sheet = PaperSheet(photo: 0, angle: deg * .pi / 180, x: 0.93, y: 0.07, mirrored: mirrored)
                        let out = PaperRenderer.lay(sheet, of: PaperFX(), on: plain(1, 1, 1, size), side: PaperSheet.side(size),
                                                    center: CGPoint(x: size.width / 2, y: size.height / 2))
                        let v = red(render(out, CGRect(origin: .zero, size: size)))
                        XCTAssertEqual(v.min()!, 128.0 / 255, accuracy: 0.01, "\(size) \(deg)")
                        XCTAssertEqual(v.max()!, 128.0 / 255, accuracy: 0.01, "\(size) \(deg)")
                    }
                }
            }
        }
    }

    /// Paper that is a smooth wave (the same at both edges): smooth on the picture too, also where it repeats.
    func testNoSeamWhereItRepeats() throws {
        func wave(_ x: Int, _ y: Int) -> UInt8 {
            let a: Double = Double(x) / 1024 * Double.pi, b: Double = Double(y) / 1024 * Double.pi
            let v: Double = 150 + 50 * sin(a) + 50 * cos(b)
            return UInt8(v)
        }
        try withPhotos(wave) {
            let size = CGSize(width: 180, height: 320)
            for (deg, x) in [(0.0, 0.5), (0, 0.997), (33, 0.5), (-118, 0.2)] {
                let sheet = PaperSheet(photo: 0, angle: deg * .pi / 180, x: x, y: 0.5, mirrored: deg < 0)
                let v = red(render(PaperRenderer.lay(sheet, of: PaperFX(), on: plain(1, 1, 1, size), side: PaperSheet.side(size),
                                                     center: CGPoint(x: 90, y: 160)), CGRect(origin: .zero, size: size)))
                XCTAssertGreaterThan(v.max()! - v.min()!, 0.4)
                var most: Float = 0
                for y in 0..<319 { for x in 0..<179 { most = max(most, abs(v[y * 180 + x] - v[y * 180 + x + 1]), abs(v[y * 180 + x] - v[y * 180 + 180 + x])) } }
                XCTAssertLessThan(most, 0.012, "\(deg) \(x)")
            }
        }
    }

    /// Multiply: white shows the paper, black stays black, a color keeps its hue, nothing gets brighter; the picture
    /// as a whole stays about as bright as it was; Amount 0 changes nothing.
    func testMultipliesOnlyTheFlaws() throws {
        let size = CGSize(width: 270, height: 480), rect = CGRect(origin: .zero, size: CGSize(width: 270, height: 480))
        for kind in PaperKind.allCases {
            for amount in [0.5, 1] {
                let fx = PaperFX(kind: kind, amount: amount)
                func out(_ img: CIImage) -> [Float] { render(PaperRenderer.render(img, fx, at: 0.4, size: size, key: "clip A"), rect) }
                let white = red(out(plain(1, 1, 1, size)))
                XCTAssertLessThan(white.min()!, kind == .clean ? 0.97 : 0.85, "\(kind): nothing to see")
                XCTAssertLessThanOrEqual(white.max()!, 1.0001)
                let least: Float = kind == .dirty ? 0.8 : 0.88, more = Float(amount - 0.5) * 0.3
                XCTAssertGreaterThan(mean(white), least - more, "\(kind) \(amount): too dark")
                XCTAssertEqual(red(out(plain(0, 0, 0, size))).max()!, 0, accuracy: 1e-5)
                let c = out(plain(0.8, 0.4, 0.2, size))
                for i in stride(from: 0, to: white.count, by: 97) {
                    XCTAssertEqual(c[i * 4], 0.8 * white[i], accuracy: 0.002)
                    XCTAssertEqual(c[i * 4 + 1], 0.4 * white[i], accuracy: 0.002)
                    XCTAssertEqual(c[i * 4 + 2], 0.2 * white[i], accuracy: 0.002)
                    XCTAssertEqual(c[i * 4 + 3], 1, accuracy: 0.001)
                }
            }
        }
        let same = render(PaperRenderer.render(plain(0.8, 0.4, 0.2, size), PaperFX(kind: .dirty, amount: 0), at: 0, size: size, key: "a"), rect)
        XCTAssertEqual(red(same).min()!, 0.8, accuracy: 1e-4)
    }

    /// Drawn where the frames are HLG (an HDR export), the picture ends up as in the preview; the whole way through a
    /// project is in `HDRLookTests`.
    func testHDRLooksTheSame() {
        let size = CGSize(width: 240, height: 160), rect = CGRect(origin: .zero, size: CGSize(width: 240, height: 160))
        // gray steps, a skin tone and a green, in the video's own numbers
        let colors: [(Float, Float, Float)] = [(0.1, 0.1, 0.1), (0.35, 0.35, 0.35), (0.6, 0.6, 0.6), (1, 1, 1), (0.88, 0.67, 0.57), (0.15, 0.75, 0.3)]
        var px = [Float](repeating: 1, count: 240 * 160 * 4)
        for i in 0..<(240 * 160) {
            let c = colors[(i % 240) / 40]
            px[i * 4] = c.0; px[i * 4 + 1] = c.1; px[i * 4 + 2] = c.2
        }
        let img = CIImage(bitmapData: px.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: 240 * 16, size: size,
                          format: .RGBAf, colorSpace: FrameCompositor.videoSpace)
        func drawn(_ space: CGColorSpace, _ paper: Bool) -> [Float] {
            let c = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAf])
            let out = paper ? PaperRenderer.render(img, PaperFX(kind: .dirty, amount: 1), at: 0, size: size, key: "clip A") : img
            var px = [Float](repeating: 0, count: 240 * 160 * 4)
            c.render(out, toBitmap: &px, rowBytes: 240 * 16, bounds: rect, format: .RGBAf, colorSpace: FrameCompositor.videoSpace)
            return px
        }
        let sdr = drawn(FrameCompositor.videoSpace, true), hdr = drawn(FrameCompositor.hlgSpace, true)
        let plain = drawn(FrameCompositor.hlgSpace, false), was = drawn(FrameCompositor.videoSpace, false)
        var off: Float = 0, own: Float = 0, flaws: Float = 0
        for i in 0..<sdr.count {
            off = max(off, abs(sdr[i] - hdr[i]))
            own = max(own, abs(plain[i] - was[i]))      // (what the way through HLG alone changes)
            flaws = max(flaws, was[i] - sdr[i])
        }
        XCTAssertGreaterThan(flaws, 0.2)
        XCTAssertLessThan(off, own + 0.012)
    }

    /// On a see-through layer the alpha stays and the colors never get past it.
    func testOnlyWhereThePictureIs() {
        let size = CGSize(width: 200, height: 200), rect = CGRect(origin: .zero, size: size)
        let half = plain(0.5, 0.5, 0.5, size, alpha: 0.5).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 200))
        let out = render(PaperRenderer.layer(half, PaperFX(kind: .dirty, amount: 1), at: 0, box: size, side: 400, key: "layer"), rect)
        var darker = 0
        for y in 0..<200 {
            for x in 0..<200 {
                let i = (y * 200 + x) * 4
                XCTAssertEqual(out[i + 3], x < 100 ? 0.5 : 0, accuracy: 0.003)
                XCTAssertLessThanOrEqual(out[i], out[i + 3] + 0.001)
                if x < 100, out[i] < 0.48 * out[i + 3] / 0.5 { darker += 1 }
            }
        }
        XCTAssertGreaterThan(darker, 100)
    }

    /// What a video usually needs at once (a kind on the clip and on a layer, a small preview beside) is read from its
    /// files once. Everything at once never takes more than the nine single papers of 1.5.2 in all their sizes did, and
    /// five alike sheets no more than its three.
    func testPhotosStayReady() throws {
        PaperRenderer.use(folder: PaperRenderer.folder)
        for kind in PaperKind.allCases {
            for (family, sides) in [(true, [300.0, 1100, 4400]), (false, [4400])] {
                let was = PaperRenderer.kept
                for side in sides { for k in 0..<kind.sheets(family: family) { XCTAssertNotNil(PaperRenderer.photo(kind, k, family: family, side: side)) } }
                if kind == .clean, !family { XCTAssertGreaterThan(PaperRenderer.kept - was, 12_500_000) }
                XCTAssertLessThanOrEqual(PaperRenderer.kept, PaperRenderer.most)
            }
        }
        // full, and the ones used last are still there
        XCTAssertGreaterThan(PaperRenderer.kept, PaperRenderer.most - 5_000_000)
        let first = try (0..<3).map { try XCTUnwrap(PaperRenderer.photo(.dirty, $0, family: false, side: 4400)).image }
        for k in 0..<3 { XCTAssertTrue(PaperRenderer.photo(.dirty, k, family: false, side: 4400)?.image === first[k]) }
        PaperRenderer.use(folder: PaperRenderer.folder)
        for k in 0..<PaperKind.sheets { XCTAssertNotNil(PaperRenderer.photo(.mid, k, family: true, side: 2203)) }
        XCTAssertLessThan(PaperRenderer.kept, 12_600_000)
    }

    /// A layer that grows from nothing (keyframes) has the grain of its full size, not a few pixels of it blown up.
    func testLayerGrowsTogetherWithItsPaper() throws {
        var o = Overlay(kind: .video(file: "paper.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 4)
        o.fxs = [ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1, hold: 0))]
        let size = CGSize(width: 200, height: 200), rect = CGRect(origin: .zero, size: CGSize(width: 200, height: 200))
        func drawn(_ o: Overlay, at t: Double) throws -> [Float] {
            render(try XCTUnwrap(OverlayRenderer.shared.layer(o, at: t, size: size, canvasAspect: 1,
                                                              video: { _ in (self.plain(1, 1, 1, size), .identity) })), rect)
        }
        let fixed = try drawn(o, at: 3)
        var small = o.transform
        small.scale *= 0.02
        o.sharedKeyframes = [OverlayKey(t: 0, transform: small, opacity: 1), OverlayKey(t: 2, transform: o.transform, opacity: 1)].map(\.shared)
        let grown = try drawn(o, at: 3)
        XCTAssertLessThan(red(fixed).filter { $0 > 0.05 }.min()!, 0.8)
        for (a, b) in zip(fixed, grown) { XCTAssertEqual(a, b, accuracy: 0.01) }
    }

    /// A small preview and a big export show the same sheet: the big one made small is the small one.
    func testSameAtAnyResolution() {
        let small = CGSize(width: 180, height: 320), big = CGSize(width: 1080, height: 1920)
        for kind in PaperKind.allCases {
            let fx = PaperFX(kind: kind, amount: 1)
            let a = red(render(PaperRenderer.render(plain(1, 1, 1, small), fx, at: 0.7, size: small, key: "clip A"), CGRect(origin: .zero, size: small)))
            let b = red(render(PaperRenderer.render(plain(1, 1, 1, big), fx, at: 0.7, size: big, key: "clip A"), CGRect(origin: .zero, size: big)))
            // compared in blocks of 10 x 10 (60 x 60) pixels
            var off: Float = 0, worst: Float = 0
            for y in 0..<32 {
                for x in 0..<18 {
                    var s: Float = 0, l: Float = 0
                    for j in 0..<10 { for i in 0..<10 { s += a[(y * 10 + j) * 180 + x * 10 + i] } }
                    for j in 0..<60 { for i in 0..<60 { l += b[(y * 60 + j) * 1080 + x * 60 + i] } }
                    off += abs(s / 100 - l / 3600)
                    worst = max(worst, abs(s / 100 - l / 3600))
                }
            }
            XCTAssertLessThan(off / 576, 0.006, "\(kind)")
            XCTAssertLessThan(worst, 0.04, "\(kind)")
        }
    }

    // MARK: In the finished video

    private static let size = CGSize(width: 90, height: 160)

    private func white() async throws -> String {
        let c = CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: StillVideo.space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(colorSpace: StillVideo.space, components: [0.9, 0.9, 0.9, 1])!)
        c.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
        return try await StillVideo.make(from: c.makeImage()!).lastPathComponent
    }

    @MainActor private func frames(_ p: Project, preview: Bool, fps: Double) async throws -> [(t: Double, px: [Int])] {
        LookStore.shared.update(p.clips)
        StackStore.shared.update(p)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: Self.size, fps: fps, preview: preview)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        let reader = try AVAssetReader(asset: built.composition)
        reader.add(out)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        var all: [(Double, [Int])] = []
        while let s = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(s) {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
            var px: [Int] = []
            for y in 0..<CVPixelBufferGetHeight(pb) { for x in 0..<CVPixelBufferGetWidth(pb) { px.append(Int(base[y * row + x * 4 + 1])) } }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            all.append((CMSampleBufferGetPresentationTimeStamp(s).seconds, px))
        }
        return all
    }

    private func apart(_ a: [Int], _ b: [Int]) -> Double {
        var sum = 0
        for (x, y) in zip(a, b) { sum += abs(x - y) }
        return Double(sum) / Double(max(a.count, 1))
    }

    /// On a clip, a layer, a Stack and an adjustment layer: a new sheet every 5 frames, the same ones in the preview
    /// and in exports at 24 and 60 fps, and between them nothing moves.
    @MainActor func testPreviewAndExportsLayTheSameSheets() async throws {
        let file = try await white()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        let fx = [ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1, rotation: 1, hold: 5))]
        var clip = Clip(mediaFile: file, sourceDuration: 60)
        clip.outPoint = 1
        clip.aspect = 9.0 / 16
        var base = Project(name: "paper")
        base.clips = [clip]
        var cases: [(String, Project)] = []
        var p = base
        p.clips[0].fxs = fx
        cases.append(("clip", p))
        p = base
        var layer = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 1)
        layer.aspect = 9.0 / 16
        layer.fxs = fx
        p.overlays = [layer]
        cases.append(("layer", p))
        p = base
        var adj = Overlay(kind: .adjustment, start: 0, duration: 1)
        adj.fxs = fx
        p.overlays = [adj]
        cases.append(("adjustment", p))
        p = base
        var two = clip
        two.id = UUID()
        p.clips = [clip, two]
        var st = ClipStack(clipIDs: [clip.id, two.id])
        st.fxs = fx
        p.stacks = [st]
        cases.append(("Stack", p))
        for (name, p) in cases {
            var sheets: [Int: [Int]] = [:]
            for (preview, fps) in [(true, 30.0), (false, 24), (false, 60)] {
                let all = try await frames(p, preview: preview, fps: fps)
                XCTAssertGreaterThan(all.count, 20)
                for f in all {
                    let n = HoldFrames.index(f.t, hold: 5)
                    if let seen = sheets[n] {
                        XCTAssertLessThan(apart(seen, f.px), 1, "\(name), preview \(preview), \(fps) fps, \(f.t): another sheet")
                    } else {
                        sheets[n] = f.px
                    }
                }
            }
            XCTAssertGreaterThanOrEqual(sheets.count, 6)
            for n in 1..<sheets.count { XCTAssertGreaterThan(apart(sheets[n - 1]!, sheets[n]!), 3, "\(name): the same sheet twice") }
        }
    }

    /// Hold frames all the way left: the paper stays where it is also behind a cut. A clip and a layer cut in two
    /// (Split, the layer with keyframes that make it grow), and a clip with its pauses cut out (Remove silence): in the
    /// preview and in the exports every picture has the same paper. With other values each piece has its own sheets.
    @MainActor func testStillPaperStaysBehindACut() async throws {
        let file = try await white()
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        func paper(_ hold: Int) -> [ClipFX] { [ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1, rotation: 1, hold: hold))] }
        var clip = Clip(mediaFile: file, sourceDuration: 60)
        clip.outPoint = 1.2
        clip.aspect = 9.0 / 16
        var layer = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 1.2)
        layer.aspect = 9.0 / 16

        func split(_ hold: Int) throws -> Project {
            var c = clip
            c.fxs = paper(hold)
            let (a, b) = try XCTUnwrap(EditorModel.clipHalves(c, at: 0.6))
            XCTAssertNotEqual(a.id, b.id)
            var p = Project(name: "split")
            p.clips = [a, b]
            return p
        }
        func silence(_ hold: Int) throws -> Project {
            var c = clip
            c.fxs = paper(hold)
            var p = Project(name: "silence")
            p.clips = try XCTUnwrap(Silence.pieces(c, cutting: [0.3...0.5, 0.8...0.9], fade: 0))
            XCTAssertEqual(p.clips.count, 3)
            XCTAssertEqual(Set(p.clips.map(\.id)).count, 3)
            return p
        }
        for (name, make) in [("Split", split), ("Remove silence", silence)] {
            let p = try make(0)
            var first: [Int]?
            for (preview, fps) in [(true, 30.0), (false, 24.0), (false, 60.0)] {
                let all = try await frames(p, preview: preview, fps: fps)
                XCTAssertGreaterThan(all.count, 15)
                for f in all {
                    let one = first ?? f.px
                    first = one
                    XCTAssertLessThan(apart(one, f.px), 1, "\(name), preview \(preview), \(fps) fps, \(f.t): the paper jumped")
                }
            }
            XCTAssertGreaterThan((first ?? []).max()! - (first ?? []).min()!, 40, "\(name): no paper at all")
            // held for a while: the pieces have their own sheets, as before
            let other = try await frames(try make(12), preview: true, fps: 30)
            XCTAssertGreaterThan(apart(other[0].px, other[other.count - 1].px), 3, name)
        }

        // a layer that grows: right before and right after the cut the same picture
        var small = layer.transform
        small.scale *= 0.3
        // (evenly, also behind the cut: a new keyframe at the cut eases, that would be the move, not the paper)
        layer.sharedKeyframes = [OverlayKey(t: 0, transform: small, opacity: 1, ease: .linear),
                      OverlayKey(t: 1.2, transform: layer.transform, opacity: 1, ease: .linear)].map(\.shared)
        layer.fxs = paper(0)
        var (a, b) = try XCTUnwrap(EditorModel.overlayHalves(layer, at: 0.6))
        XCTAssertNotEqual(a.id, b.id)
        for k in a.keyframes.indices { a.keyframes[k].ease = .linear }
        for k in b.keyframes.indices { b.keyframes[k].ease = .linear }
        var whole = Project(name: "layer"), cut = whole
        var under = clip
        under.fxs = []
        whole.clips = [under]
        cut.clips = [under]
        whole.overlays = [layer]
        cut.overlays = [a, b]
        for (preview, fps) in [(true, 30.0), (false, 24.0)] {
            let one = try await frames(whole, preview: preview, fps: fps), two = try await frames(cut, preview: preview, fps: fps)
            XCTAssertEqual(one.count, two.count)
            for (f, g) in zip(one, two) {
                XCTAssertLessThan(apart(f.px, g.px), 1.5, "layer, preview \(preview), \(fps) fps, \(f.t): the paper jumped")
            }
        }
    }
}
