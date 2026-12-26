import CoreImage
import XCTest
@testable import Bombocut

/// iOS 1.5.2 (inbox 2026-12-21): every effect on a layer with see-through parts (a GIF, a cut-out, a text) works on
/// the whole picture with its alpha. Its edge gets no black or colored rim (no alpha taken twice), and the blurs and
/// shifts blur and move the edge itself too (it was cut back to the sharp shape); the color ones leave it alone.
final class LayerAlphaEdgeTests: XCTestCase {
    private let side = 480
    private var canvas: CGSize { CGSize(width: side, height: side) }
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let yellow = CIColor(red: 1, green: 0.95, blue: 0.2, alpha: 1)

    /// A yellow disc (radius 140 of the 480 square layer) on nothing, a few pixels of soft edge.
    private var disc: CIImage {
        let g = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: CGFloat(side) / 2, y: CGFloat(side) / 2), "inputRadius0": 138, "inputRadius1": 142,
            "inputColor0": yellow,
            "inputColor1": CIColor(red: 1, green: 0.95, blue: 0.2, alpha: 0),
        ])!.outputImage!
        return g.cropped(to: CGRect(origin: .zero, size: canvas))
    }

    /// The same layer all yellow, nothing see-through: what each effect makes of the color at any spot.
    private var square: CIImage { CIImage(color: yellow).cropped(to: CGRect(origin: .zero, size: canvas)) }

    private func drawn(_ o: Overlay, _ img: CIImage) -> [Float] {
        let layer = OverlayRenderer.shared.layer(o, at: 1, size: canvas, canvasAspect: 1,
                                                 video: { _ in (img, .identity) })!
        var px = [Float](repeating: 0, count: side * side * 4)
        ctx.render(layer, toBitmap: &px, rowBytes: side * 16, bounds: CGRect(origin: .zero, size: canvas),
                   format: .RGBAf, colorSpace: nil)
        return px
    }

    private func layer(_ change: (inout Overlay) -> Void) -> Overlay {
        var o = Overlay(kind: .video(file: "alpha.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 5)
        change(&o)
        return o
    }

    private struct Edge {
        var rim: Float        // the soft edge's own color (un-premultiplied) against the same spots fully there
        var moved: Float      // how much the alpha around the edge changed against the plain layer
        var inside: Float     // alpha well inside
    }

    private func luma(_ px: [Float], _ i: Int) -> Float { 0.2126 * px[i] + 0.7152 * px[i + 1] + 0.0722 * px[i + 2] }

    /// The disc's radius on the canvas: where the plain layer's alpha crosses a half (140 in the layer).
    private func radius(_ px: [Float]) -> Float {
        let y = side / 2
        for x in stride(from: side - 1, through: side / 2, by: -1) where px[((side - 1 - y) * side + x) * 4 + 3] > 0.5 {
            return Float(x) + 0.5 - Float(side) / 2
        }
        return 140
    }

    private func edge(_ px: [Float], reference ref: [Float], plain: [Float], r0: Float) -> Edge {
        let k = r0 / 140
        let c = Float(side) / 2
        var rim: Float = 0, refRim: Float = 0, moved: Float = 0, n: Float = 0
        for y in 0..<side {
            for x in 0..<side {
                let i = ((side - 1 - y) * side + x) * 4
                let a = px[i + 3]
                if a > 0.15, a < 0.85, ref[i + 3] > 0.99 {
                    rim += luma(px, i) / a
                    refRim += luma(ref, i)
                }
                let r = hypot(Float(x) + 0.5 - c, Float(y) + 0.5 - c)
                if r > 120 * k, r < 165 * k {
                    moved += abs(a - plain[i + 3])
                    n += 1
                }
            }
        }
        let mid = ((side - 1 - side / 2) * side + side / 2 + Int(60 * k)) * 4
        return Edge(rim: refRim > 0 ? rim / refRim : 1, moved: n > 0 ? moved / n : 0, inside: px[mid + 3])
    }

    /// Each case: its name, the layer with it, whether it blurs or shifts (the edge must move), whether its edge
    /// is colored on purpose (light spilling past it).
    private var cases: [(String, Overlay, Bool, Bool)] {
        var out: [(String, Overlay, Bool, Bool)] = []
        func fx(_ k: FXKind, _ tweak: (inout ClipFX) -> Void = { _ in }) {
            var f = ClipFX.factory(k)
            tweak(&f)
            out.append((k.rawValue + (f.censor?.style == .blur ? " blur" : ""), layer { $0.fx = f }, true, false))
        }
        fx(.lensBlur) { $0.lens?.amount = 0.74 }
        fx(.helios) { $0.helios?.useSubject = false; $0.helios?.sharpArea = 0 }
        fx(.vhs) { $0.vhs?.intensity = 1 }
        fx(.dadcam)
        fx(.lowQuality)
        fx(.gaussianBlur)
        fx(.wiggle) { $0.wiggle?.amount = 0.8 }    // colors and alpha moved together, the edge wobbles out
        // the lenses too: the disc gets bigger or smaller with its edge (a drawn crop tells this layer has a shape, the
        // file it would be found in isn't there)
        var whole = CropRect()
        whole.kind = .curve
        whole.points = [CropPoint(x: 0, y: 0), CropPoint(x: 1, y: 0), CropPoint(x: 1, y: 1), CropPoint(x: 0, y: 1)]
        for f in [ClipFX(kind: .fisheye, fisheye: FisheyeFX(fringe: 0)), ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: 1)),
                  ClipFX(kind: .lensDistortion, distortion: LensDistortionFX(amount: -0.8))] {
            out.append(("\(f.kind.rawValue) \(f.distortionSettings.amount)", layer { $0.fx = f; $0.crop = whole }, true, false))
        }
        fx(.censor)                                   // the whole picture in squares
        fx(.censor) { $0.censor?.style = .blur }
        // Paper Texture only darkens the colors, the edge stays where it is
        for kind in PaperKind.allCases {
            var f = ClipFX.factory(.paper)
            f.paper = PaperFX(kind: kind, amount: 1)
            out.append(("paper " + kind.rawValue, layer { $0.fx = f }, false, false))
        }
        // Invert Color only turns the colors, the edge stays where it is (all channels, and only red)
        for only in [false, true] {
            var f = ClipFX.factory(.invertColor)
            if only { f.invert = InvertColorFX(red: true, green: false, blue: false) }
            out.append(("invertColor" + (only ? " R" : ""), layer { $0.fx = f }, false, false))
        }
        func adjust(_ name: String, moves: Bool = false, colored: Bool = false, _ change: (inout Effects) -> Void) {
            out.append(("adjust " + name, layer { change(&$0.effects) }, moves, colored))
        }
        adjust("exposure") { $0.exposure = 0.5 }
        adjust("contrast") { $0.contrast = 0.8 }
        adjust("saturation") { $0.saturation = -0.8 }
        adjust("temperature") { $0.temperature = 0.8 }
        adjust("tint") { $0.tint = 0.8 }
        adjust("highlights") { $0.highlights = -0.8 }
        adjust("shadows") { $0.shadows = 0.8 }
        adjust("vignette") { $0.vignette = 0.8 }
        // chromatic aberration, glow and halation spill (colored) light past the edge on purpose
        adjust("aberration", moves: true, colored: true) { $0.aberration = 1 }
        adjust("bloom", moves: true, colored: true) { $0.bloom = 0.8 }
        adjust("halation", moves: true, colored: true) { $0.halation = 0.8 }
        adjust("grain") { $0.grain = 0.8 }
        adjust("clarity") { $0.clarity = 0.8 }
        adjust("texture") { $0.texture = 0.8 }
        adjust("hsl") { $0.hslSat = $0.hslSat.map { _ in 0.8 } }
        for id in ["bw", "orangeTeal", "retro", "warmFilm", "coolNight", "bleach"] {
            out.append(("filter " + id, layer { $0.filter = LookFilter(id: id) }, false, false))
        }
        return out
    }

    func testNoRimAndBlursMoveTheEdge() {
        let plain = drawn(layer { _ in }, disc)
        let r0 = radius(plain)
        XCTAssertGreaterThan(r0, 40)
        var report: [String] = []
        for (name, o, moves, colored) in cases {
            let e = edge(drawn(o, disc), reference: drawn(o, square), plain: plain, r0: r0)
            print("EDGE \(name): rim \(e.rim) moved \(e.moved) inside \(e.inside)")
            var bad: [String] = []
            if !colored, e.rim < 0.9 { bad.append("dark rim \(e.rim)") }
            if !colored, e.rim > 1.1 { bad.append("bright rim \(e.rim)") }
            if moves, e.moved < 0.01 { bad.append("edge stays put \(e.moved)") }
            if !moves, e.moved > 0.005 { bad.append("edge changed \(e.moved)") }
            if e.inside < 0.95 { bad.append("see-through inside \(e.inside)") }
            if !bad.isEmpty { report.append("\(name): " + bad.joined(separator: ", ")) }
        }
        XCTAssertTrue(report.isEmpty, report.joined(separator: " | "))
    }
}
