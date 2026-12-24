import AVFoundation
import XCTest
@testable import Bombocut

/// A Stack looks the same after it was cut in two, moved, copied or saved: real frames compared.
@MainActor
final class StackPictureTests: XCTestCase {
    private func frames(_ p: Project, at times: [Double]) async throws -> [[UInt8]] {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 25)
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (.zero, .zero)
        var out: [[UInt8]] = []
        for t in times { out.append(LayerClipTests.pixels(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)) }
        return out
    }
    private func far(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }

    func testTheSamePicture() async throws {
        var p = Project(name: "x")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = [try await Drawn.clip(320, 180, from: 0, to: 3), try await Drawn.clip(320, 180, from: 1, to: 4), try await Drawn.clip(320, 180, from: 2, to: 4)]
        p.overlays = [{ var o = Overlay(kind: .text("NAPIS"), start: 1, duration: 3); o.style.size = 0.2; return o }()]
        var d = ProjectDoc(p)
        let id = UUID(), all = Set(p.clips.prefix(2).map(\.id) + p.overlays.map(\.id))
        try d.change("x", settled: true) { q in
            try q.stackUp(all, id: id)
            var a = Keyframe(t: 0, look: Look()), b = Keyframe(t: 6, look: Look())
            (a.look.transform.scale, b.look.transform.scale, b.look.transform.rotation, b.look.opacity) = (0.5, 1.2, 0.6, 0.6)
            (a.ease, b.ease) = (.linear, .linear)
            q.stacks[0].keyframes = [a, b]
            q.stacks[0].effects.saturation = -0.6
            q.stacks[0].autoZoom = AutoZoom()
        }
        let times = [0.5, 2, 3.4, 4.6, 5.6, 7], was = try await frames(d.project, at: times)
        XCTAssertGreaterThan(far(was[0], was[4]), 5, "it moves")

        // cut in two, through a clip, the title and between the keyframes
        var cut = d
        try cut.change("x", settled: true) { try $0.splitStack(id, at: 3.6) }
        XCTAssertEqual(cut.project.stacks.count, 2)
        for (n, f) in try await frames(cut.project, at: times).enumerated() { XCTAssertLessThan(far(f, was[n]), 1.5, "at \(times[n])") }

        // two seconds later, and a copy of it right after
        var moved = d
        try moved.change("x", settled: true) { q in q.carry(all: q.inside([id]), by: 2) }
        for (n, f) in try await frames(moved.project, at: times.prefix(5).map { $0 + 2 }).enumerated() { XCTAssertLessThan(far(f, was[n]), 1.5, "moved, at \(times[n])") }
        var twice = d
        try twice.change("x", settled: true) { q in q.doubleStack(id) { .made(from: $0.uuidString, "x") } }
        for (n, f) in try await frames(twice.project, at: times.prefix(5).map { $0 + 6 }).enumerated() { XCTAssertLessThan(far(f, was[n]), 1.5, "the copy, at \(times[n])") }

        // through the file the iPhone reads and writes
        let read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(d.project))
        for (n, f) in try await frames(read, at: times).enumerated() { XCTAssertLessThan(far(f, was[n]), 0.5, "from the file, at \(times[n])") }
    }
}
