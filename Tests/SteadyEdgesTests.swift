import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// A stabilized clip is a clean rectangle, whatever its size, place and turn: the first builds of 1.6 drew the edge pixels of
/// one made smaller on and on across the whole picture (a crop that Core Image skips on an iPhone).
@MainActor
final class SteadyEdgesTests: XCTestCase {
    private var green = "", black = "", wide = ""

    override func setUp() async throws {
        Paths.ensure()
        green = try await still(270, 480, CGColor(red: 0.1, green: 0.9, blue: 0.1, alpha: 1))
        wide = try await still(480, 270, CGColor(red: 0.1, green: 0.9, blue: 0.1, alpha: 1))
        black = try await still(270, 480, CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    }

    override func tearDown() async throws {
        for f in [green, wide, black] { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        StackStore.shared.update(Project(name: "none"))
        OverlayStore.shared.update(Project(name: "none"))
    }

    private func still(_ w: Int, _ h: Int, _ color: CGColor) async throws -> String {
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(color)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return try await StillVideo.make(from: try XCTUnwrap(c.makeImage())).lastPathComponent
    }

    /// A camera shaken hard, with quick swings to the side that no zoom could hide, and lines read out one after another.
    private func wild(_ aspect: Double, seconds: Double = 3, much: Double = 1) -> StabMotion {
        let n = Int(seconds * 30)
        var t: [Double] = [], moves: [StabVec] = []
        for i in 0..<n {
            let s = Double(i) / 30
            t.append(s)
            var v = StabVec()
            let swing: Double = i > n / 2 && i < n / 2 + 12 ? 0.25 : 0
            v[0] = much * (0.05 * sin(s * 17) + swing)
            v[1] = much * 0.04 * cos(s * 13)
            v[2] = much * 0.04 * sin(s * 11)
            v[3] = much * 0.01 * sin(s * 9)
            v[6] = much * 0.01 * cos(s * 15)
            v[7] = much * 0.01 * sin(s * 19)
            moves.append(i == 0 ? StabVec() : v)
        }
        return StabMotion(aspect: aspect, t: t, moves: moves, sure: [Double](repeating: 1, count: n), cuts: [],
                          readout: aspect < 1 ? [-0.0085, 0] : [0, -0.0085])
    }

    private let size = CGSize(width: 270, height: 480)

    /// Which pixels of the finished picture are green, through the whole app.
    private func shape(_ p: Project, at s: Double, preview: Bool = false) async throws -> [Bool] {
        try await levels(p, at: s, preview: preview).map { $0 > 110 }
    }

    /// How green each pixel of the finished picture is.
    private func levels(_ p: Project, at s: Double, preview: Bool = false) async throws -> [UInt8] {
        LookStore.shared.clear()
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30, preview: preview)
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
        return (0..<(w * h)).map { px[$0 * 4 + 1] }
    }

    /// The same outline as without the stabilizer, a pixel along it aside.
    private func same(_ a: [Bool], _ b: [Bool], _ what: String, line: UInt = #line) {
        let w = Int(size.width), h = Int(size.height)
        var off = 0, inside = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                if b[i] { inside += 1 }
                guard a[i] != b[i] else { continue }
                // on the outline itself?
                let around = [b[i - 1], b[i + 1], b[i - w], b[i + w], b[i - w - 1], b[i - w + 1], b[i + w - 1], b[i + w + 1]]
                if !around.contains(!b[i]) { off += 1 }
            }
        }
        XCTAssertEqual(off, 0, what + ": pixels that shouldn't be there or are missing", line: line)
        XCTAssertGreaterThan(inside, 500, what + ": there is something to compare", line: line)
        XCTAssertLessThan(inside, w * h - 500, what + ": and something around it", line: line)
    }

    private var ways: [(String, ClipTransform)] {
        var small = ClipTransform(), moved = ClipTransform(), turned = ClipTransform(), card = ClipTransform(), all = ClipTransform()
        small.scale = 0.5
        moved.x = 0.3; moved.y = -0.25
        turned.scale = 0.24; turned.rotation = 84 * .pi / 180
        card.scale = 0.7; card.tiltY = 0.7; card.tiltX = 0.3
        all.scale = 0.6; all.x = -0.2; all.y = 0.15; all.rotation = -0.3; all.anchorX = 0.3; all.stretchY = 0.8
        return [("smaller", small), ("moved", moved), ("smaller and turned", turned), ("in 3D", card), ("everything", all)]
    }

    func testAClipIsACleanRectangle() async throws {
        for (name, t) in ways {
            var p = Project(name: "Edges")
            var c = Clip(mediaFile: green, sourceDuration: 3)
            c.aspect = 9.0 / 16
            c.transform = t
            p.clips = [c]
            let plain = try await shape(p, at: 1)
            p.clips[0].stabilization = Stabilization(wild(9.0 / 16))
            for s in [1, 1.6, 1.75, 2.9] { same(try await shape(p, at: s), plain, "\(name), \(s) s") }
            same(try await shape(p, at: 1.6, preview: true), plain, "\(name), preview")
        }
    }

    /// The edges are as smooth as without the stabilizer, also when the clip is turned a little.
    func testItsEdgesAreSmooth() async throws {
        var limit = 25
        // (Core Image of macOS 15 covers a pixel on the edge of a turned clip differently, by a quarter at most; the outline
        // is the same one)
        #if os(macOS)
        if #unavailable(macOS 26.0) { limit = 70 }
        #endif
        for (name, angle, scale, tilt) in [("straight", 0.0, 0.503, 0.0), ("a few degrees", 0.07, 0.5, 0), ("a hundred", 1.75, 0.45, 0), ("in 3D", 0.05, 0.6, 0.6)] {
            var p = Project(name: "Edges")
            var c = Clip(mediaFile: green, sourceDuration: 3)
            c.aspect = 9.0 / 16
            c.transform.scale = scale
            c.transform.rotation = angle
            c.transform.tiltY = tilt
            p.clips = [c]
            let plain = try await levels(p, at: 1)
            p.clips[0].stabilization = Stabilization(wild(9.0 / 16))
            let steady = try await levels(p, at: 1.6)
            func half(_ a: [UInt8]) -> Int { a.count { $0 > 40 && $0 < 190 } }
            var most = 0
            for i in plain.indices { most = max(most, abs(Int(plain[i]) - Int(steady[i]))) }
            XCTAssertLessThan(most, limit, name + ": an edge pixel is as much covered as without it")
            if angle != 0 { XCTAssertGreaterThan(half(steady), 100, name + ": and there are some in between") }
        }
    }

    func testEveryModeDoes() async throws {
        var p = Project(name: "Edges")
        var c = Clip(mediaFile: wide, sourceDuration: 3)
        c.aspect = 16.0 / 9
        c.fill = true
        c.transform.scale = 0.25
        c.transform.rotation = 0.2
        p.clips = [c]
        let plain = try await shape(p, at: 1)
        for way in [StabWay.auto, .perspective, .flat, .shift, .tripod] {
            for zoom in [0.02, 0.25] {
                var st = Stabilization(wild(16.0 / 9))
                var set = st.steady
                set.way = way
                set.maxZoom = zoom
                set.calm = 1
                st.steady = set
                p.clips[0].stabilization = st
                for s in [1.6, 1.75] { same(try await shape(p, at: s), plain, "\(way), at most \(zoom), \(s) s") }
            }
        }
    }

    func testAVideoLayerIsToo() async throws {
        for (name, t) in ways {
            var p = Project(name: "Edges")
            var c = Clip(mediaFile: black, sourceDuration: 3)
            c.aspect = 9.0 / 16
            p.clips = [c]
            var layer = Overlay(kind: .video(file: green, sourceDuration: 3, inPoint: 0), start: 0, duration: 3)
            layer.aspect = 9.0 / 16
            layer.transform = t
            p.overlays = [layer]
            let plain = try await shape(p, at: 1)
            p.overlays[0].stabilization = Stabilization(wild(9.0 / 16))
            for s in [1, 1.6, 1.75] { same(try await shape(p, at: s), plain, "\(name), \(s) s") }
        }
    }

    func testAStackIsToo() async throws {
        for (name, t) in ways {
            var p = Project(name: "Edges")
            var a = Clip(mediaFile: green, sourceDuration: 3), b = a
            b.id = UUID()
            a.aspect = 9.0 / 16
            b.aspect = 9.0 / 16
            a.outPoint = 1.5
            b.inPoint = 1.5
            p.clips = [a, b]
            var st = ClipStack(clipIDs: [a.id, b.id])
            st.transform = t
            p.stacks = [st]
            let plain = try await shape(p, at: 1)
            var motion = wild(9.0 / 16)
            motion.readout = [0, 0]
            p.stacks[0].stabilization = Stabilization(motion)
            for s in [1, 1.6, 1.75] { same(try await shape(p, at: s), plain, "\(name), \(s) s") }
        }
    }

    /// On subject: the subject is held inside the clip's own frame, and that frame gets smaller, moved and turned like any
    /// other (it used to grow back over the whole canvas).
    func testAHeldSubjectIsToo() async throws {
        var samples: [TrackSample] = []
        for i in 0..<90 {
            let t = Double(i) / 30
            let x: Double = 0.5 + 0.06 * sin(t * 8), y: Double = 0.45 + 0.05 * cos(t * 6)
            samples.append(TrackSample(t: t, x: x, y: y, w: 0.2, h: 0.2))
        }
        var tr = Tracking(samples: samples, mode: .inPlace, smooth: 0, anchor: 1, noBorders: true)
        tr.hold = SubjectHold(frame: 1.0 / 30)
        for file in [green, wide] {
            for (name, t) in ways {
                var p = Project(name: "Edges")
                var c = Clip(mediaFile: file, sourceDuration: 3)
                c.aspect = file == wide ? 16.0 / 9 : 9.0 / 16
                c.transform = t
                p.clips = [c]
                let plain = try await shape(p, at: 1)
                p.clips[0].tracking = tr
                for s in [1, 1.6] { same(try await shape(p, at: s), plain, "\(name), wide \(file == wide), \(s) s") }

                // and the subject stands on its place in it
                let source = file == wide ? CGSize(width: 480, height: 270) : size, curve = try XCTUnwrap(tr.curve())
                func subject(_ i: Int) -> CGPoint {
                    let q = samples[i], m = FrameCompositor.placement(source: source, fill: false, transform: t, stab: nil, follow: curve.follow(at: q.t), in: size)
                    return CGPoint(x: q.x * source.width, y: (1 - q.y) * source.height).applying(m.place)
                }
                let first = subject(5)
                for i in 6..<85 {
                    XCTAssertEqual(subject(i).x, first.x, accuracy: 2, "\(name), frame \(i)")
                    XCTAssertEqual(subject(i).y, first.y, accuracy: 2, "\(name), frame \(i)")
                }
            }
        }
    }

    /// No zoom hides a swing like this one: the correction lets go there instead of showing an edge.
    func testAnEdgeNeverComesIntoThePicture() throws {
        for aspect in [9.0 / 16, 16.0 / 9] {
            for much in [0.3, 1, 3] {
                let motion = wild(aspect, much: much)
                for way in [StabWay.auto, .perspective, .flat, .shift, .tripod] {
                    for (zoom, moving) in [(0.0, false), (0.05, false), (0.25, false), (0.5, true)] {
                        var set = SteadySettings()
                        set.way = way
                        set.calm = 1
                        set.maxZoom = zoom
                        set.movingZoom = moving
                        let c = try XCTUnwrap(motion.curve(set))
                        var over = 0.0
                        for t in motion.frames?.t ?? [] {
                            let w = c.warp(at: t)
                            for k in 0...8 {
                                let u = Double(k) / 8 - 0.5
                                for (x, y) in [(u * aspect, -0.5), (u * aspect, 0.5), (-aspect / 2, u), (aspect / 2, u)] {
                                    let p = w.source(x, y)
                                    over = max(over, abs(p.x) - aspect / 2, abs(p.y) - 0.5)
                                }
                            }
                        }
                        // (a picture 1080 high: less than two pixels, that is what the renderer lets pass)
                        XCTAssertLessThan(over * 1080, 1.5, "\(way), moves x \(much), at most \(zoom), aspect \(aspect)")
                    }
                }
            }
        }
    }

    /// And should one come after all: nothing is drawn there, no pixel is ever stretched.
    func testPastTheFootageThereIsNothing() throws {
        let b = StabBasis(aspect: 9.0 / 16), full = CGRect(origin: .zero, size: size)
        var f = SteadyFrame()
        f.c[0] = 0.2
        let w = SteadyWarp(basis: b, camera: b, frame: f, readout: (0, 0))
        let img = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: full)
        let out = SteadyRenderer.render(img, w, size: size)
        XCTAssertEqual(out.extent, full)
        var px = [UInt8](repeating: 0, count: 270 * 480 * 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(out, toBitmap: &px, rowBytes: 270 * 4, bounds: full, format: .RGBA8, colorSpace: nil)
        func alpha(_ x: Int) -> UInt8 { px[(240 * 270 + x) * 4 + 3] }
        // moved by a fifth of its height: 96 pixels at one side are empty
        let sides = [alpha(2), alpha(90), alpha(180), alpha(267)]
        XCTAssertTrue(sides == [0, 0, 255, 255] || sides == [255, 255, 0, 0], "\(sides)")
    }
}
