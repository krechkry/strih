import AVFoundation
import XCTest
@testable import Bombocut

/// Every clip plays at its own volume from its first moment to its last. iOS slides from one volume set on a track to
/// the next one the whole way, so a clip with a quieter one coming two clips later faded towards it (1.5.2 47: a clip
/// before a clip at 10 % ended at about 60 %, in the preview and in the export).
@MainActor
final class ClipVolumeTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() async throws {
        TestMedia.remove(made)
        made = []
        OverlayStore.shared.update(Project(name: ""))
    }

    func testAClipKeepsItsVolumeToItsEnd() async throws {
        var p = try await clips(5)
        p.clips[2].volume = 0.1
        p.clips[3].volume = 0.5
        for preview in [false, true] {
            let v = try await volumes(p, preview: preview)
            for (k, want) in [1, 1, 0.1, 0.5, 1].enumerated() {
                for part in [0.1, 0.5, 0.95] {
                    XCTAssertEqual(try at(v, Double(k) * 2 + part * 1.9), want, accuracy: 0.02, "clip \(k + 1), \(Int(part * 100)) %")
                }
            }
        }
    }

    /// The clip that comes in over the next one starts from silence: the one two clips before it must not sink to it.
    func testAClipBeforeACrossfadeAndAStackKeepsItsVolume() async throws {
        var p = try await clips(6)
        p.clips[3].cut = CutTransition(kind: .fade, duration: 0.5)
        var st = ClipStack(clipIDs: [p.clips[4].id, p.clips[5].id])
        st.volume = 0.2
        p.stacks = [st]
        let v = try await volumes(p)
        for k in 0..<3 { for part in [0.1, 0.5, 0.75] { XCTAssertEqual(try at(v, Double(k) * 2 + part * 1.9), 1, accuracy: 0.02, "clip \(k + 1), \(part)") } }
        let starts = p.clipStarts
        XCTAssertEqual(try at(v, starts[3] + 1), 1, accuracy: 0.02)
        for k in 4..<6 { for t in [0.2, 1.7] { XCTAssertEqual(try at(v, starts[k] + t), 0.2, accuracy: 0.02, "clip \(k + 1)") } }
    }

    /// Fades and crossfades are where they were, as loud as they were.
    func testFadesAndCrossfadesStay() async throws {
        var p = try await clips(4)
        p.clips[0].fadeIn = 0.5
        p.clips[0].fadeOut = 1
        p.clips[1].volume = 0.4
        p.clips[2].cut = CutTransition(kind: .fade, duration: 0.8)
        p.clips[2].cut?.handles = nil
        p.clips[3].fadeIn = 1
        let v = try await volumes(p)
        // up in half a second, down in the last one
        for (t, want) in [(0.25, 0.5), (0.7, 1), (1.25, 0.75), (1.5, 0.5), (1.75, 0.25)] { XCTAssertEqual(try at(v, t), want, accuracy: 0.05, "\(t) s") }
        XCTAssertEqual(try at(v, 2.6), 0.4, accuracy: 0.02)
        // into each other over 0.8 s (3.2 to 4): the same tone in both, so it goes from 0.4 to 1 through their sum
        let lone = try await volumes(p, only: 1), next = try await volumes(p, only: 2)
        for t in [3.3, 3.6, 3.85] {
            XCTAssertEqual(try at(lone, t), 0.4 * (4 - t) / 0.8, accuracy: 0.03, "out at \(t)")
            XCTAssertEqual(try at(next, t), (t - 3.2) / 0.8, accuracy: 0.03, "in at \(t)")
        }
        XCTAssertEqual(try at(next, 4.6), 1, accuracy: 0.02)
        XCTAssertEqual(try at(v, 5.2 + 0.5), 0.5, accuracy: 0.05)
        XCTAssertEqual(try at(v, 5.2 + 1.5), 1, accuracy: 0.02)
    }

    // MARK: Helpers

    /// Clips of 2 s with a steady tone.
    private func clips(_ n: Int) async throws -> Project {
        let f = try await TestMedia.video(seconds: 2, sound: true)
        made.append(f)
        var p = Project(name: "Volumes")
        p.clips = (0..<n).map { _ in Clip(mediaFile: f, sourceDuration: 2) }
        return p
    }

    /// How loud it is next to the clip's own sound, in steps of 20 ms. `only`: just this clip heard.
    private func volumes(_ p: Project, preview: Bool = false, only: Int? = nil) async throws -> [Double] {
        var q = p
        if let only { for k in q.clips.indices where k != only { q.clips[k].volume = 0.0011 } }
        let s = try await TestRender.samples(q, preview: preview)
        let step = 1920         // 20 ms of left and right
        // the tone's own level: the first clip alone at full volume
        var one = Project(name: "one")
        one.clips = [p.clips[0]]
        one.clips[0].volume = 1
        one.clips[0].fadeIn = 0
        one.clips[0].fadeOut = 0
        let r = try await TestRender.samples(one)
        func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }
        let full = rms(r[(48_000)..<(144_000)])
        return stride(from: 0, to: s.count - step, by: step).map { rms(s[$0..<($0 + step)]) / full }
    }

    private func at(_ v: [Double], _ t: Double) throws -> Double {
        let k = Int(t / 0.02)
        XCTAssertLessThan(k, v.count)
        return v[min(k, v.count - 1)]
    }
}
