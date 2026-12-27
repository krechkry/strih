import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Replace on a GIF layer (iOS 1.6 10): only the picture changes, whatever sort of GIF goes in or out.
@MainActor
final class GifReplaceTests: XCTestCase {
    private let purple = RGBA(r: 0.5, g: 0.1, b: 0.9)
    private let arrow = GifItem.sticker(.basic(.arrow)), thin = GifItem.sticker(.basic(.thinArrow))
    private var kept: [MyGifs.Item] = []

    override func tearDown() async throws {
        kept.forEach { MyGifs.shared.delete($0) }
        kept = []
    }

    /// A drawing with everything set on it that a layer can have.
    private func dressed() -> Overlay {
        var o = Overlay(kind: .sticker(Sticker.basic(.arrow).id, color: purple), start: 1, duration: 4)
        o.aspect = 1
        o.transform = ClipTransform(x: 0.1, y: -0.2, scale: 0.5, rotation: 0.4)
        o.transform.tiltX = 0.3
        o.opacity = 0.7
        o.blend = .screen
        o.anim.inAnim = .slideUp
        o.anim.outAnim = .fade
        o.fxs = [ClipFX.remembered(.dropShadow), ClipFX.remembered(.wiggle), ClipFX.remembered(.gaussianBlur)]
        o.sharedKeyframes = [OverlayKey(t: 0, transform: o.transform, opacity: 0.7), OverlayKey(t: 2, transform: ClipTransform(x: 0.3, y: 0.1, scale: 0.8), opacity: 1)].map(\.shared)
        o.mask = SubjectMask(kind: .subject)
        o.crop = CropRect()
        o.crop?.left = 0.1
        o.effects.saturation = 0.4
        o.filter = LookFilter(id: "bw", strength: 0.5)
        o.autoZoom = AutoZoom()
        o.pin = OverlayPin(media: "a.mov", ref: 1, samples: [PinSample(t: 1, x: 0.5, y: 0.5, a: 0, z: 0)], box: CGSize(width: 0.1, height: 0.1))
        o.behindSubject = true
        return o
    }

    private func editor(_ layer: Overlay, tempo: ProjectTempo? = nil) -> EditorModel {
        var p = Project(name: "Replace")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        p.overlays = [layer]
        p.tempo = tempo
        p.normalizeOverlays()
        let m = EditorModel(project: p, store: ProjectStore())
        m.selectedOverlayID = layer.id
        return m
    }

    /// The dances as small movies made before (a big one takes GitHub's Mac half a minute to encode).
    private func quickDances(_ m: EditorModel) async throws {
        let small = try gif(40, 40, frames: 4)
        for d in BomboDance.allCases {
            let made = try await GifVideo.make(from: small.url, exactLoop: d.loop)
            m.gifMovies[GifItem.dance(d).id] = .movie(file: made.url.lastPathComponent, length: made.loop * 16, loop: made.loop, aspect: 1, pace: 1)
        }
    }

    /// A tile tapped, waited for until it is on the layer.
    private func tap(_ m: EditorModel, _ item: GifItem) async throws {
        m.replaceGif(with: item)
        for _ in 0..<1200 where m.gifLoading != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(m.gifLoading)
        XCTAssertEqual(m.gifLayer?.gifID, item.id)
    }

    /// Everything but the picture itself, its shape and what follows from it.
    private func rest(_ o: Overlay) -> Overlay {
        var r = o
        r.kind = .adjustment
        (r.aspect, r.gif, r.gifColor, r.loop, r.speed, r.volume, r.track) = (nil, nil, nil, nil, 1, 1, nil)
        r.transform.scale = 1
        r.keyframes.editTransforms { $0.scale = 1 }
        return r
    }

    /// The room it takes (part of the canvas) at a moment.
    private func area(_ o: Overlay, _ A: Double, at t: Double) -> Double {
        let b = o.baseFraction(canvasAspect: A), s = o.pose(at: t).transform.scale
        return Double(b.width * b.height) * s * s
    }

    private func gif(_ w: Int, _ h: Int, frames: Int) throws -> MyGifs.Item {
        let data = NSMutableData()
        let type = frames > 1 ? UTType.gif : .png
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil))
        for k in 0..<frames {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(red: 1, green: CGFloat(k) / 4, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let item = try XCTUnwrap(MyGifs.shared.add(data: data as Data))
        kept.append(item)
        return item
    }

    /// Drawing, dance, an own wide GIF, a still picture and back: everything set on the layer stays, the room it
    /// takes too, all of it is one undo step, and the drawing gets its color back.
    func testEverySortOfGifKeepsEverything() async throws {
        let wide = try gif(120, 40, frames: 4), still = try gif(50, 100, frames: 1)
        let layer = dressed()
        let m = editor(layer)
        defer { m.tearDown() }
        let before = m.project.overlays, A = m.project.canvas.aspect
        let was = m.project.overlays[0]
        try await quickDances(m)
        for item in [thin, .dance(.squat), .mine(wide.id), .sticker(.bombo), .mine(still.id), .dance(.armWave), thin] {
            try await tap(m, item)
            let o = m.project.overlays[0]
            XCTAssertEqual(rest(o), rest(was), item.id)
            XCTAssertEqual(o.id, was.id)
            XCTAssertEqual([o.start, o.duration], [1, 4], item.id)
            for t in [1.0, 2, 3, 4.5] { XCTAssertEqual(area(o, A, at: t), area(was, A, at: t), accuracy: 1e-6, item.id) }
            switch o.kind {
            case .video(let file, let length, let inPoint):
                XCTAssertEqual(inPoint, 0, "the loop starts with the layer")
                XCTAssertGreaterThanOrEqual(length, 4 * o.speed - 0.01)
                XCTAssertNotNil(o.gifLoop)
                XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(file).path))
                XCTAssertEqual(o.gifColor, purple)
            case .sticker(_, let color): XCTAssertEqual(color, purple, "its own color again")
            case .image: XCTAssertEqual(o.gifColor, purple)
            default: XCTFail("\(o.kind)")
            }
            XCTAssertTrue(o.isGif)
        }
        XCTAssertEqual(m.project.overlays[0].aspect, 1)
        m.undo()
        XCTAssertEqual(m.project.overlays, before, "one undo step for all of it")
        XCTAssertFalse(m.canUndo)
        m.redo()
        XCTAssertEqual(m.project.overlays[0].gifID, thin.id)
    }

    /// Back on the first one, or closed without a tap: nothing changed, no undo step.
    func testBackOnTheFirstOneLeavesNoStep() async throws {
        let m = editor(dressed())
        defer { m.tearDown() }
        let before = m.project.overlays
        m.gifPanelOpened()
        XCTAssertFalse(m.canUndo)
        m.replaceGif(with: arrow)
        XCTAssertFalse(m.canUndo)
        XCTAssertEqual(m.project.overlays, before)
        try await quickDances(m)
        try await tap(m, thin)
        try await tap(m, .dance(.sway))
        XCTAssertTrue(m.canUndo)
        try await tap(m, arrow)
        XCTAssertEqual(m.project.overlays, before)
        XCTAssertFalse(m.canUndo)
    }

    /// Another change in between (or the panel opened again): the next GIF is a step of its own.
    func testAnotherEditBetweenIsItsOwnStep() async throws {
        let m = editor(dressed())
        defer { m.tearDown() }
        try await tap(m, thin)
        m.setOverlay { $0.opacity = 0.2 }
        try await tap(m, .sticker(.basic(.circle)))
        XCTAssertEqual(m.project.overlays[0].opacity, 0.2)
        m.undo()
        XCTAssertEqual(m.gifLayer?.gifID, thin.id)
        XCTAssertEqual(m.project.overlays[0].opacity, 0.2)
        m.undo(); m.undo()
        XCTAssertEqual(m.gifLayer?.gifID, arrow.id)
        try await tap(m, thin)
        m.gifPanelOpened()
        try await tap(m, .sticker(.cinema))
        m.undo()
        XCTAssertEqual(m.gifLayer?.gifID, thin.id)
    }

    /// Only the last of quick taps counts.
    func testQuickTaps() async throws {
        let m = editor(dressed())
        defer { m.tearDown() }
        m.replaceGif(with: .dance(.squat))
        m.replaceGif(with: .dance(.sway))
        try await tap(m, thin)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(m.gifLayer?.gifID, thin.id)
        m.undo()
        XCTAssertFalse(m.canUndo)
    }

    /// Dances go on the project's tempo, other GIFs at their own; between two of a sort the layer's own speed stays.
    func testDancesFollowTheTempo() async throws {
        let own = try gif(40, 40, frames: 3)
        let tempo = ProjectTempo(bpm: 120)
        let m = editor(dressed(), tempo: tempo)
        defer { m.tearDown() }
        try await quickDances(m)
        try await tap(m, .dance(.squat))
        XCTAssertEqual(m.project.overlays[0].speed, 120.0 / 132, accuracy: 1e-9)
        try await tap(m, .mine(own.id))
        XCTAssertEqual(m.project.overlays[0].speed, 1)
        var slow = Overlay(kind: .video(file: "gif-old.mov", sourceDuration: 60, inPoint: 3), start: 0, duration: 4)
        slow.loop = BomboDance.squat.loop   // from before 1.6: it doesn't say which dance it is
        slow.speed = 0.5
        XCTAssertNil(slow.gifID)
        XCTAssertTrue(slow.isGif)
        XCTAssertEqual(slow.gifSpeed(for: GifItem.dance(.sway).id, pace: 0.9), 0.5)
        XCTAssertEqual(slow.gifSpeed(for: GifItem.mine("x").id, pace: 1), 1)
    }

    /// A layer that turns around another point than its middle: the middle still doesn't move, on any canvas.
    func testTheMiddleStaysWithAMovedAnchor() {
        for A in [9.0 / 16, 1, 16.0 / 9] {
            var o = dressed()
            o.transform.anchorX = 0.4
            o.transform.anchorY = -0.3
            let last = o.keyframes.lastIndex { $0.group == .move }!
            o.keyframes[last].transform?.anchorX = -0.5
            let n = o.showing(.movie(file: "w.mov", length: 60, loop: 1, aspect: 3, pace: 1), id: "mine.w", canvasAspect: A)
            let canvas = CGSize(width: 1000 * A, height: 1000)
            func middle(_ o: Overlay, _ t: ClipTransform) -> CGPoint {
                let b = o.baseFraction(canvasAspect: A)
                return CGPoint.zero.applying(t.onCanvas(b.width * canvas.width, b.height * canvas.height, canvas: canvas))
            }
            for (a, b) in [(middle(o, o.transform), middle(n, n.transform)), (middle(o, o.keyframes[last].transform!), middle(n, n.keyframes[last].transform!))] {
                XCTAssertEqual(a.x, b.x, accuracy: 0.001)
                XCTAssertEqual(a.y, b.y, accuracy: 0.001)
            }
            // never stretched: as wide to high as the GIF
            let b = n.baseFraction(canvasAspect: A)
            XCTAssertEqual(Double(b.width / b.height) * A, 3, accuracy: 1e-6)
            XCTAssertEqual(n.transform.stretchX, 1)
        }
    }

    /// What belonged to the old footage doesn't move the new one.
    func testTheOldFootageIsForgotten() {
        var o = Overlay(kind: .video(file: "gif-a.mov", sourceDuration: 60, inPoint: 2), start: 0, duration: 4)
        o.loop = 1
        o.asset = "photos-1"
        o.stabilization = Stabilization(strength: 0.4, path: [PathSample(t: 0, x: 0, y: 0), PathSample(t: 1, x: 0.1, y: 0.2)])
        o.tracking = Tracking(samples: [TrackSample(t: 0, x: 0.5, y: 0.5, w: 0.2, h: 0.2)])
        let n = o.showing(.drawing(.bombo), id: "sticker.bombo", canvasAspect: 1)
        XCTAssertNil(n.asset); XCTAssertNil(n.stabilization); XCTAssertNil(n.tracking); XCTAssertNil(n.loop)
        XCTAssertEqual(n.kind, .sticker("bombo", color: GifColors.color(of: .bombo)))   // iOS 1.6 14
    }

    func testWhatHasReplace() {
        func layer(_ k: OverlayKind) -> Overlay { Overlay(kind: k, start: 0, duration: 1) }
        XCTAssertTrue(layer(.sticker("bombo", color: .lime)).isGif)
        XCTAssertTrue(layer(.image(file: "mygif-1.png")).isGif)
        XCTAssertFalse(layer(.sticker(Sticker.solid.id, color: .lime)).isGif)
        XCTAssertFalse(layer(.image(file: "photo.png")).isGif)
        XCTAssertFalse(layer(.video(file: "v.mov", sourceDuration: 3, inPoint: 0)).isGif)
        XCTAssertFalse(layer(.text("Hi")).isGif)
        XCTAssertFalse(layer(.adjustment).isGif)
    }

    /// The two new fields are saved, and a project without them is written as before.
    func testSavedAndOldProjectsStay() throws {
        var p = Project(name: "saved")
        p.overlays = [dressed().showing(.movie(file: "gif-1.mov", length: 60, loop: 1, aspect: 1, pace: 1), id: "dance.bombo-deadpan-sway", canvasAspect: 1)]
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back.overlays, p.overlays)
        XCTAssertEqual(back.overlays[0].gifID, "dance.bombo-deadpan-sway")
        XCTAssertEqual(back.overlays[0].gifColor, purple)
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
        let old = String(decoding: try ProjectCoder.encode(dressed()), as: UTF8.self)
        XCTAssertFalse(old.contains("\"gif"))
    }

    /// The finished frame: the preview's picture is the export's, and the new GIF sits where the old one did.
    func testTheNewGifIsDrawnWhereTheOldOneWas() async throws {
        let own = try gif(120, 60, frames: 2)
        var o = Overlay(kind: .sticker(Sticker.bomboFilled.id, color: purple), start: 0, duration: 2)
        o.aspect = 1
        o.transform = ClipTransform(x: 0.2, y: 0.2, scale: 0.6)
        let file = try await TestMedia.video(seconds: 2, level: 0)
        defer { TestMedia.remove([file]) }
        var p = Project(name: "drawn")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        p.clips[0].aspect = 9.0 / 16
        p.overlays = [o]
        let m = EditorModel(project: p, store: ProjectStore())
        m.selectedOverlayID = o.id
        try await tap(m, .mine(own.id))
        let q = m.project
        m.tearDown()
        LookStore.shared.update(q.clips); StackStore.shared.update(q); OverlayStore.shared.update(q)
        let url = try await Exporter().export(project: q, settings: ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 4, hevc: false),
                                              endCard: false) { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let cg = try await AVAssetImageGenerator(asset: AVURLAsset(url: url)).image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        let img = CIImage(cgImage: cg)
        func red(_ x: Double, _ y: Double) -> Int {
            var px = [UInt8](repeating: 0, count: 4)
            CIContext().render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: 320 - y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return Int(px[0])
        }
        // its middle at 70 %, 70 %, twice as wide as high, the same room as the square one (75.6 x 75.6)
        let (cx, cy) = (180 * 0.7, 320 * 0.7), w = 75.6 * 2.0.squareRoot(), h = 75.6 / 2.0.squareRoot()
        XCTAssertGreaterThan(red(cx, cy), 180)
        for (dx, dy) in [(-w / 2 + 4, 0), (0, h / 2 - 4), (0, -h / 2 + 4)] { XCTAssertGreaterThan(red(cx + dx, cy + dy), 180, "inside \(dx), \(dy)") }
        for (dx, dy) in [(-w / 2 - 4, 0), (0, h / 2 + 4), (0, -h / 2 - 4)] { XCTAssertLessThan(red(cx + dx, cy + dy), 60, "outside \(dx), \(dy)") }
    }
}
