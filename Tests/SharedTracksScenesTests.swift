import AVFoundation
import XCTest
@testable import Bombocut

/// The projects where shared tracks (`SharedTracksTests`) could show or sound different: transitions, a Stack with its
/// own speed, layers sped up and with keyframes, see-through layers, layers that overlap by a hair. Each one frame by
/// frame against a track for every layer, in the preview, the export and the HDR export, and its sound sample by sample.
@MainActor
final class SharedTracksScenesTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() async throws {
        TestMedia.remove(made)
        made = []
        OverlayStore.shared.update(Project(name: ""))
    }

    /// Layers in a row across crossfades, a slide, a zoom, a flash and the ones that hold a still for their mask.
    func testTransitions() async throws {
        let a = try await video(), b = try await video(hevc: true, sound: true), c = try await video(sound: true)
        var p = Project(name: "Transitions")
        p.clips = (0..<8).map { k in
            var x = Clip(mediaFile: [a, b, c][k % 3], sourceDuration: 4)
            x.inPoint = 1       // footage left past both ends
            x.outPoint = 2.4
            return x
        }
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.5)
        p.clips[2].cut = CutTransition(kind: .slideLeft, duration: 0.4)
        p.clips[3].cut = CutTransition(kind: .zoomIn, duration: 0.6)
        for (k, kind) in [(4, CutStyleKind.flash), (5, .flashMask), (6, .subjectSlideUp)] {
            p.clips[k].cut = CutTransition(kind: .fade, duration: 0.5)
            p.clips[k].cut?.style = CutStyle(kind: kind)
        }
        p.clips[7].cut = CutTransition(kind: .fade, duration: 0.5)
        p.clips[7].cut?.handles = nil          // the older kind: the clips overlap
        p.overlays = (0..<14).map { k in layer([a, c][k % 2], 0.2 + Double(k) * 0.7, k % 3 == 0 ? 0.7 : 0.4, k) }
        try await same(p, "transitions")
    }

    /// Clips and layers inside a Stack that plays at twice its speed, with a volume, fades and keyframes of its own,
    /// and layers after it.
    func testAStackWithItsOwnSpeed() async throws {
        let a = try await video(sound: true), b = try await video(hevc: true, sound: true)
        var p = Project(name: "Stack")
        p.clips = (0..<5).map { Clip(mediaFile: [a, b][$0 % 2], sourceDuration: 4) }
        p.clips[2].cut = CutTransition(kind: .fade, duration: 0.4)
        p.overlays = (0..<12).map { k in layer([a, b][k / 2 % 2], 0.15 + Double(k) * 0.8, k % 4 == 1 ? 0.8 : 0.45, k) }
        var st = ClipStack(clipIDs: p.clips[1...3].map(\.id))
        st.speed = 2
        st.volume = 0.6
        st.fadeIn = 0.4
        st.fadeOut = 0.5
        p.stacks = [st]
        p.syncStackSpeeds()
        let range = try XCTUnwrap(p.stackTime(p.stacks[0]))
        p.stacks[0].layerIDs = p.overlays.filter { $0.start > range.start && $0.end < range.end }.map(\.id)
        XCTAssertGreaterThan(p.stacks[0].layerIDs.count, 2)
        var from = Look(), to = Look()
        from.transform.scale = 0.7
        to.transform.rotation = 20
        p.stacks[0].keyframes = [Keyframe(t: 0, look: from), Keyframe(t: 2, look: to)]
        try await same(p, "Stack")
    }

    /// Layers sped up, slowed down and on a speed curve, moving, turning and fading on keyframes, with sound.
    func testLayersWithSpeedAndKeyframes() async throws {
        let a = try await video(), b = try await video(hevc: true, sound: true)
        var p = Project(name: "Layers")
        p.clips = [Clip(mediaFile: a, sourceDuration: 4), Clip(mediaFile: a, sourceDuration: 4)]
        p.overlays = (0..<12).map { k in
            var o = layer(b, 0.1 + Double(k) * 0.65, 0.35, k)
            o.speed = [1, 2, 0.5, 3][k % 4]
            if k % 5 == 4 {
                o.speed = 1
                o.speedCurve = [SpeedPoint(t: 0, v: 0.6), SpeedPoint(t: 0.5, v: 2.5), SpeedPoint(t: 1, v: 0.8)]
                o.curveIn = 0
                o.curveSpan = 4
            }
            var there = o.transform
            there.x += 0.3
            there.rotation = 60
            there.scale *= 1.6
            o.keys = [OverlayKey(t: 0, transform: o.transform, opacity: 0.2), OverlayKey(t: 0.3, transform: there, opacity: 1)]
            return o
        }
        try await same(p, "speed and keyframes")
    }

    /// GIFs, cut-out figures and full pictures by turns: a see-through one never leaves its edges to the next.
    func testSeeThroughLayers() async throws {
        let a = try await video(), gif = try await TestMedia.gif()
        made.append(gif.file)
        guard let figure = try await TestMedia.cutout(seconds: 2) else { throw XCTSkip("this simulator can't write video with transparency") }
        made.append(figure)
        var p = Project(name: "See-through")
        p.clips = [Clip(mediaFile: a, sourceDuration: 4), Clip(mediaFile: a, sourceDuration: 4)]
        for k in 0..<16 {
            var o = layer([gif.file, figure, a][(k / 2) % 3], 0.1 + Double(k) * 0.48, k % 3 == 0 ? 0.48 : 0.2, k)
            if case .video(gif.file, _, _) = o.kind {
                o.kind = .video(file: gif.file, sourceDuration: gif.length, inPoint: 0)
                o.loop = gif.loop
            }
            if o.kind != .video(file: a, sourceDuration: 4, inPoint: 0) { o.aspect = 1 }
            o.transform.scale = 0.7
            p.overlays.append(o)
        }
        try await same(p, "see-through")
    }

    /// Ends and starts that meet within a frame, on it, or with just about the pause two on one track need.
    func testLayersThatOverlapByAHair() async throws {
        let a = try await video(), b = try await video(sound: true)
        var p = Project(name: "Hair")
        p.clips = [Clip(mediaFile: a, sourceDuration: 4), Clip(mediaFile: a, sourceDuration: 4)]
        var t = 0.1
        for (k, gap) in [-0.001, 0, 0.001, -1.0 / 30, 1.0 / 30, -0.02, 0.2499, 0.25, 0.2501, -0.05, 0.24, 0.26, -0.3, 0.3].enumerated() {
            let o = layer(b, t, 0.41, k)
            p.overlays.append(o)
            t = o.end + gap
        }
        try await same(p, "a hair")
    }

    // MARK: Helpers

    #if os(macOS)
    /// The Mac's stretching picks one of two phases for the end of a sound, just as loud.
    private static let stretch: Float = 0.12
    #else
    private static let stretch: Float = 0.005
    #endif

    /// The same with shared tracks as with a track for each layer, everywhere.
    private func same(_ p: Project, _ what: String) async throws {
        let old = try await tracks(p, sharing: false), new = try await tracks(p, sharing: true)
        XCTAssertLessThan(new, old, "\(what): nothing shares a track, this would prove nothing")
        for (mode, preview, hdr) in [("preview", true, false), ("export", false, false), ("HDR export", false, true)] {
            let a = try await TestRender.frames(p, preview: preview, hdr: hdr, sharing: false)
            let b = try await TestRender.frames(p, preview: preview, hdr: hdr, sharing: true)
            XCTAssertGreaterThan(a.count, 100)
            XCTAssertEqual(a.map(\.t), b.map(\.t))
            let off = zip(a, b).filter { $0.sum != $1.sum }.map { String(format: "%.3f", $0.0.t) }
            XCTAssertEqual(off, [], "\(what), \(mode): another picture")
            XCTAssertGreaterThan(Set(a.map(\.sum)).count, a.count / 2, "\(what), \(mode): the picture hardly changes, this would prove nothing")
        }
        let heard = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30).soundTracks
        if heard > 0 { try await sameSound(p, what) }
    }

    /// To the sample (0.0001), except where iOS itself mixes the very same project a little differently every time, a
    /// track for each layer or not: a sound it stretches (0.005 inside it, its last moments and what rings out after
    /// the last one are left out) and the first moments of a crossfade (0.005).
    private func sameSound(_ p: Project, _ what: String) async throws {
        let starts = p.clipStarts
        var soft: [ClosedRange<Double>] = [], loose: [ClosedRange<Double>] = []
        func retimed(_ start: Double, _ end: Double) {
            soft.append(start...max(start, end))
            loose.append((end - 0.2)...(end + 0.1))
        }
        for o in p.overlays where o.speed != 1 || o.speedCurve != nil { retimed(o.start, o.end) }
        for (k, c) in p.clips.enumerated() {
            if c.rate != 1 { retimed(starts[k] - 0.3, starts[k] + c.duration) }
            if c.cut != nil { soft.append((starts[k] - 0.4)...(starts[k] + 0.4)) }
        }
        let stretched = !loose.isEmpty
        if stretched { loose.append((p.duration - 0.25)...(p.duration + 1)) }
        var said = ""
        // (a stretched sound: another try when the system mixed the two differently, a real fault is there every time)
        for _ in 0..<(stretched ? 4 : 1) {
            let a = try await TestRender.samples(p, sharing: false), b = try await TestRender.samples(p, sharing: true)
            XCTAssertGreaterThan(a.map(abs).max() ?? 0, 0.05)
            if !stretched { XCTAssertEqual(a.count, b.count) }
            var first: [String] = [], off = 0, most: Float = 0, compared = 0
            for i in 0..<min(a.count, b.count) {
                let t = Double(i) / 96_000
                if loose.contains(where: { $0.contains(t) }) { continue }
                compared += 1
                let d = abs(a[i] - b[i])
                guard d > 0.0001, d > (soft.contains(where: { $0.contains(t) }) ? Self.stretch : 0.0001) else { continue }
                off += 1
                most = max(most, d)
                if first.count < 5 { first.append(String(format: "%.4f s: %.4f", t, d)) }
            }
            XCTAssertGreaterThan(compared, a.count / 2)
            if off == 0 { return }
            said = "\(off) samples sound different, by \(most) at most: \(first)"
            print("\(what): \(said)")
        }
        XCTFail("\(what): \(said)")
    }

    private func tracks(_ p: Project, sharing: Bool) async throws -> Int {
        try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, sharing: sharing).videoTracks
    }

    private func layer(_ f: String, _ start: Double, _ duration: Double, _ k: Int) -> Overlay {
        var o = Overlay(kind: .video(file: f, sourceDuration: 4, inPoint: 0), start: start, duration: duration)
        o.aspect = 9.0 / 16
        o.transform.scale = 0.35
        o.transform.x = [-0.3, 0, 0.3][k % 3]
        o.transform.y = [-0.25, 0.25][k % 2]
        return o
    }

    private func video(hevc: Bool = false, sound: Bool = false) async throws -> String {
        let f = try await TestMedia.video(seconds: 4, hevc: hevc, sound: sound)
        made.append(f)
        return f
    }
}
