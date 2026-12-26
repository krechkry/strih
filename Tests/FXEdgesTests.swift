import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// A picture with an effect ends where it ends without one, wherever it is moved: in a Stack made smaller, moved, turned
/// or in 3D, in a transition that moves the clips, under a shaken adjustment layer. Lens Blur, Helios and Wiggle drew their
/// edge pixels on and on over the whole canvas, and what mixes a picture with its blurred copy did so faintly on footage
/// smaller than the canvas (`CIImage.bounded`).
@MainActor
final class FXEdgesTests: XCTestCase {
    private var green = "", violet = ""
    private let size = CGSize(width: 270, height: 480)
    private var files: [String] = []

    override func setUp() async throws {
        Paths.ensure()
        // smaller than the canvas, with something in it for the effects to work on
        green = try await still(CGColor(red: 0.1, green: 0.8, blue: 0.15, alpha: 1), dots: true)
        violet = try await still(CGColor(red: 0.9, green: 0.1, blue: 0.9, alpha: 1), dots: false)
        files = [green, violet]
    }

    override func tearDown() async throws {
        for f in files { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        StackStore.shared.update(Project(name: "none"))
        OverlayStore.shared.update(Project(name: "none"))
    }

    private func still(_ color: CGColor, dots: Bool) async throws -> String {
        let w = 180, h = 320
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(color)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if dots {
            for i in 0..<40 {
                c.setFillColor(CGColor(red: i % 2 == 0 ? 1 : 0.6, green: 1, blue: i % 3 == 0 ? 1 : 0.2, alpha: 1))
                c.fill(CGRect(x: (i * 37) % w, y: (i * 61) % h, width: 12, height: 12))
            }
        }
        return try await StillVideo.make(from: try XCTUnwrap(c.makeImage())).lastPathComponent
    }

    private struct Look {
        var name: String
        var fxs: [ClipFX] = []
        var effects = Effects()
    }

    /// Everything that blurs or moves a picture's edge, or mixes the picture with a copy of itself.
    private var looks: [Look] {
        var small = LensBlurFX(), helios = HeliosFX(), low = LowQualityFX(), tape = VHSFX(), dirty = DadcamFX(), censor = CensorFX()
        small.amount = 0.1
        helios.useSubject = false
        low.pixelation = 0; low.colorLoss = 1
        tape.intensity = 1
        dirty.dirt = 1
        censor.style = .blur
        var out = [Look(name: "Lens Blur", fxs: [.factory(.lensBlur)]), Look(name: "a little Lens Blur", fxs: [ClipFX(kind: .lensBlur, lens: small)]),
                   Look(name: "Helios", fxs: [ClipFX(kind: .helios, helios: helios)]), Look(name: "Wiggle", fxs: [.factory(.wiggle)]),
                   Look(name: "Wiggle and Lens Blur", fxs: [.factory(.wiggle), ClipFX(kind: .lensBlur, lens: small)]),
                   Look(name: "Gaussian Blur", fxs: [.factory(.gaussianBlur)]), Look(name: "VHS", fxs: [ClipFX(kind: .vhs, vhs: tape)]),
                   Look(name: "Dadcam", fxs: [ClipFX(kind: .dadcam, dadcam: dirty)]), Look(name: "Low Quality", fxs: [.factory(.lowQuality)]),
                   Look(name: "Color loss", fxs: [ClipFX(kind: .lowQuality, lowQuality: low)]), Look(name: "Invert Color", fxs: [.factory(.invertColor)]),
                   Look(name: "Paper Texture", fxs: [.factory(.paper)]), Look(name: "Censor Blur", fxs: [ClipFX(kind: .censor, censor: censor)]),
                   Look(name: "Camera Shake", fxs: [.factory(.cameraShake)]), Look(name: "Fisheye", fxs: [.factory(.fisheye)]),
                   Look(name: "Lens distortion", fxs: [ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: 1, fringe: 1))]),
                   Look(name: "Lens distortion in", fxs: [ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: -1))]),
                   Look(name: "Lens distortion with its edges", fxs: [ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: 1, fringe: 1, hideEdges: false))])]
        func adjust(_ name: String, _ change: (inout Effects) -> Void) {
            var l = Look(name: name)
            change(&l.effects)
            out.append(l)
        }
        adjust("Grain") { $0.grain = 1 }
        adjust("Glow") { $0.bloom = 1; $0.bloomThreshold = 0.4 }
        adjust("Halation") { $0.halation = 1; $0.halationSize = 1 }
        adjust("Clarity down") { $0.clarity = -1 }
        adjust("Texture down") { $0.texture = -1 }
        adjust("Chroma") { $0.aberration = 1 }
        return out
    }

    private func looks(_ names: String...) -> [Look] { looks.filter { names.contains($0.name) } }

    private func clip(_ file: String, _ look: Look? = nil) -> Clip {
        var c = Clip(mediaFile: file, sourceDuration: 3)
        c.aspect = 9.0 / 16
        if let look { c.fxs = look.fxs; c.effects = look.effects }
        return c
    }

    private func project(_ clips: [Clip]) -> Project {
        var p = Project(name: "Edges")
        p.background = [0.35, 0.2, 0.6]
        p.clips = clips
        return p
    }

    /// The finished picture through the whole app, 4 bytes a pixel.
    private func picture(_ p: Project, at s: Double = 1, preview: Bool = false, hdr: Bool = false) async throws -> [UInt8] {
        LookStore.shared.clear()
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: preview, hdr: hdr)
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let img = try await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image
        let w = Int(size.width), h = Int(size.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let c = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(img, in: CGRect(origin: .zero, size: size))
        return px
    }

    /// The pixels of `plain` with nothing but `color` two pixels around them.
    private func only(_ color: [UInt8], in plain: [UInt8]) -> [Int] {
        let w = Int(size.width), h = Int(size.height)
        let here = (0..<(w * h)).map { i in (0..<3).allSatisfy { abs(Int(plain[i * 4 + $0]) - Int(color[$0])) < 5 } }
        var out: [Int] = []
        for y in 0..<h {
            for x in 0..<w where here[y * w + x] {
                var all = true
                for v in max(0, y - 2)...min(h - 1, y + 2) where all {
                    for u in max(0, x - 2)...min(w - 1, x + 2) where !here[v * w + u] { all = false }
                }
                if all { out.append(y * w + x) }
            }
        }
        return out
    }

    /// How much two pictures differ at most in these pixels.
    private func most(_ a: [UInt8], _ b: [UInt8], _ pixels: [Int]) -> Int {
        var m = 0
        for i in pixels { for k in 0..<3 { m = max(m, abs(Int(a[i * 4 + k]) - Int(b[i * 4 + k]))) } }
        return m
    }

    private func color(_ file: String?) async throws -> [UInt8] {
        // (the empty space around the clips: a clip made tiny)
        var c = clip(file ?? green)
        if file == nil { c.transform.scale = 0.05 }
        return Array(try await picture(project([c]))[4000..<4003])
    }

    private var ways: [(String, ClipTransform)] {
        var small = ClipTransform(), moved = ClipTransform(), turned = ClipTransform(), card = ClipTransform()
        small.scale = 0.5
        moved.x = 0.3; moved.y = -0.25
        turned.scale = 0.6; turned.rotation = -0.3; turned.anchorX = 0.3; turned.stretchY = 0.8
        card.scale = 0.7; card.tiltY = 0.7; card.tiltX = 0.3
        return [("smaller", small), ("moved", moved), ("turned", turned), ("in 3D", card)]
    }

    /// On a clip, and on an adjustment layer in the Stack over it.
    func testInAStackThatIsNotTheWholeCanvas() async throws {
        let ground = try await color(nil)
        for (way, t) in ways {
            func stacked(_ clip: Clip, _ layer: Overlay? = nil) -> Project {
                var p = project([clip])
                var s = ClipStack(clipIDs: [clip.id])
                s.transform = t
                if let layer { p.overlays = [layer]; s.layerIDs = [layer.id] }
                p.stacks = [s]
                return p
            }
            let plain = try await picture(stacked(clip(green))), around = only(ground, in: plain)
            XCTAssertGreaterThan(around.count, 10_000, way)
            for l in looks {
                let out = try await picture(stacked(clip(green, l)))
                XCTAssertLessThan(most(out, plain, around), 7, "\(l.name), \(way)")
            }
            guard way == "smaller" else { continue }
            for l in looks {
                let out = try await picture(stacked(clip(green, l)), preview: true)
                XCTAssertLessThan(most(out, plain, around), 7, "\(l.name), preview")
                var layer = Overlay(kind: .adjustment, start: 0, duration: 3)
                layer.fxs = l.fxs
                layer.effects = l.effects
                let under = try await picture(stacked(clip(green), layer))
                XCTAssertLessThan(most(under, plain, around), 7, "\(l.name) on an adjustment layer")
            }
            // an HDR export draws with its own numbers
            let wide = try await picture(stacked(clip(green)), hdr: true), space = only(Array(wide[4000..<4003]), in: wide)
            XCTAssertGreaterThan(space.count, 10_000)
            for l in looks("Lens Blur", "a little Lens Blur", "Helios", "Wiggle", "Grain", "Halation", "Fisheye", "Lens distortion") {
                let out = try await picture(stacked(clip(green, l)), hdr: true)
                XCTAssertLessThan(most(out, wide, space), 7, "\(l.name), HDR")
            }
        }
    }

    /// A Stack's own in / out animation and its shake with the edges left in the picture move it too.
    func testInAStackThatMovesByItself() async throws {
        let ground = try await color(nil)
        func stacked(_ l: Look?, _ change: (inout ClipStack) -> Void) -> Project {
            let c = clip(green, l)
            var p = project([c]), s = ClipStack(clipIDs: [c.id])
            change(&s)
            p.stacks = [s]
            return p
        }
        var shake = CameraShakeFX()
        shake.autoZoom = false; shake.intensity = 1; shake.rotation = 1; shake.shutter = 0
        let moves: [(String, Double, (inout ClipStack) -> Void)] = [
            ("in", 0.15, { $0.anim.inAnim = .pop; $0.anim.inDur = 1 }),
            ("shaken", 1.4, { $0.fxs = [ClipFX(kind: .cameraShake, shake: shake)] }),
        ]
        for (name, at, change) in moves {
            let plain = try await picture(stacked(nil, change), at: at), around = only(ground, in: plain)
            XCTAssertGreaterThan(around.count, 50, name)
            for l in looks("Lens Blur", "Helios", "Wiggle", "Grain", "Fisheye", "Lens distortion", "Lens distortion with its edges") {
                let out = try await picture(stacked(l, change), at: at)
                XCTAssertLessThan(most(out, plain, around), 7, "\(l.name), \(name)")
            }
        }
    }

    /// The clip with the effect slides in over another one: that one stays as it is where it still shows.
    func testInATransitionThatMovesIt() async throws {
        let other = try await color(violet)
        var cuts: [(String, CutTransition)] = []
        for (name, kind) in [("slide left", MotionAnim.slideLeft), ("slide down", .slideDown)] {
            for shutter in [0.0, 180] {
                var c = CutTransition()
                c.kind = kind; c.duration = 1; c.shutter = shutter
                cuts.append(("\(name), shutter \(Int(shutter))", c))
            }
        }
        // (nobody in it: the whole picture slides in)
        var c = CutTransition()
        c.duration = 1; c.style = CutStyle(kind: .subjectSlideUp)
        cuts.append(("subject slide", c))
        for (name, cut) in cuts {
            func joined(_ l: Look?) -> Project {
                var a = clip(violet), b = clip(green, l)
                a.outPoint = 2; b.inPoint = 1; b.cut = cut
                return project([a, b])
            }
            let at = cut.style == nil ? 1.9 : 1.75
            let plain = try await picture(joined(nil), at: at), rest = only(other, in: plain)
            XCTAssertGreaterThan(rest.count, 5000, name)
            for l in looks("Lens Blur", "Helios", "Wiggle", "Grain", "VHS", "Gaussian Blur", "Fisheye", "Lens distortion") {
                let out = try await picture(joined(l), at: at)
                XCTAssertLessThan(most(out, plain, rest), 7, "\(l.name), \(name)")
            }
        }
    }

    /// Pop and the zooms fill up a clip that gets smaller with its mirrored copies: with Wiggle one of them used to cover
    /// everything in a single color.
    func testInATransitionThatMakesItSmaller() async throws {
        var gentle = WiggleFX(), blur = LensBlurFX()
        gentle.amount = 0.1
        blur.amount = 0.05
        for (kind, at) in [(MotionAnim.pop, 2.2), (.zoomIn, 2.2), (.zoomOut, 1.8)] {
            func joined(_ fxs: [ClipFX]) -> Project {
                var a = clip(green), b = clip(green)
                a.fxs = fxs; b.fxs = fxs
                a.outPoint = 2; b.inPoint = 1
                var cut = CutTransition()
                cut.kind = kind; cut.duration = 1; cut.shutter = 0
                b.cut = cut
                return project([a, b])
            }
            let plain = try await picture(joined([]), at: at)
            for (name, fx) in [("Wiggle", ClipFX(kind: .wiggle, wiggle: gentle)), ("Lens Blur", ClipFX(kind: .lensBlur, lens: blur))] {
                let out = try await picture(joined([fx]), at: at)
                var sum = 0
                for i in plain.indices { sum += abs(Int(plain[i]) - Int(out[i])) }
                XCTAssertLessThan(Double(sum) / Double(plain.count), 6, "\(name), \(kind): a gentle one looks about as without it")
            }
        }
    }

    /// Everything shaken by an adjustment layer, its edges left in the picture.
    func testUnderAShakenAdjustmentLayer() async throws {
        let ground = try await color(nil)
        var shake = CameraShakeFX()
        shake.autoZoom = false; shake.intensity = 1; shake.rotation = 1; shake.shutter = 0
        func shaken(_ l: Look?) -> Project {
            var p = project([clip(green, l)])
            var o = Overlay(kind: .adjustment, start: 0, duration: 3)
            o.fxs = [ClipFX(kind: .cameraShake, shake: shake)]
            p.overlays = [o]
            return p
        }
        let plain = try await picture(shaken(nil), at: 1.4), around = only(ground, in: plain)
        XCTAssertGreaterThan(around.count, 50)
        for l in looks("Lens Blur", "Helios", "Wiggle", "Grain", "Color loss", "Fisheye", "Lens distortion") {
            let out = try await picture(shaken(l), at: 1.4)
            XCTAssertLessThan(most(out, plain, around), 7, l.name)
        }
    }

    /// On a layer the edge blurs and wobbles out a little, far from it nothing shows.
    func testOnALayer() async throws {
        let other = try await color(violet)
        for (way, t) in ways {
            func layered(_ l: Look?) -> Project {
                var p = project([clip(violet)])
                var o = Overlay(kind: .video(file: green, sourceDuration: 3, inPoint: 0), start: 0, duration: 3)
                o.aspect = 9.0 / 16
                o.transform = t
                o.transform.scale *= 0.6
                if let l { o.fxs = l.fxs; o.effects = l.effects }
                p.overlays = [o]
                return p
            }
            let plain = try await picture(layered(nil))
            // (a layer that much bigger covers all the effects may reach)
            var room = layered(nil)
            room.overlays[0].transform.scale *= 1.45
            let far = only(other, in: try await picture(room))
            XCTAssertGreaterThan(far.count, 10_000, way)
            for l in looks {
                let out = try await picture(layered(l))
                XCTAssertLessThan(most(out, plain, far), 7, "\(l.name), \(way)")
            }
        }
    }

    /// The crop itself: a kernel that would draw on and on past its frame ends there once it is moved.
    func testBoundedEndsAtTheFrame() throws {
        let frame = CGRect(x: 0, y: 0, width: 60, height: 40)
        let half = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: frame)
        let k = try XCTUnwrap(CIWarpKernel(source: "kernel vec2 nudge(float by) { return destCoord() + vec2(by, 0.0); }"))
        let on = try XCTUnwrap(k.apply(extent: frame, roiCallback: { _, r in r.insetBy(dx: -4, dy: -4) }, image: half.clampedToExtent(), arguments: [1.0]))
        let out = on.bounded(to: frame)
        XCTAssertEqual(out.extent, frame)
        let moved = out.transformed(by: CGAffineTransform(translationX: 30, y: 20))
        var px = [UInt8](repeating: 0, count: 120 * 80 * 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(moved, toBitmap: &px, rowBytes: 120 * 4, bounds: CGRect(x: 0, y: 0, width: 120, height: 80),
                                                                  format: .RGBA8, colorSpace: nil)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { px[((79 - y) * 120 + x) * 4 + 3] }
        XCTAssertEqual([alpha(60, 40), alpha(31, 21), alpha(88, 58)], [255, 255, 255])
        XCTAssertEqual([alpha(10, 40), alpha(110, 40), alpha(60, 5), alpha(60, 75)], [0, 0, 0, 0])
    }
}
