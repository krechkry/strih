import CoreImage
import XCTest
@testable import Bombocut

/// Magic Mask (iOS 1.5): when an analysis still fits the clip, which analyzed frame a moment uses, the cache file,
/// the memory the tracker builds (the same as bench/magicmask/app_models.py, checked against Meta's EdgeTAM),
/// and the download manifest.
final class MagicMaskTests: XCTestCase {
    private func picks(_ anchor: Double = 1.0, _ xy: [Double] = [0.5, 0.5]) -> MaskPicks {
        var p = MaskPicks(anchor: anchor)
        p.strokes = [MaskStroke(add: true, xy: xy)]
        return p
    }

    private func track(_ p: MaskPicks, t0: Double = 2, t1: Double = 6) -> MagicTrack {
        MagicTrack(id: "x", file: "a.mp4", prompt: MagicTrack.promptKey(p), t0: t0, t1: t1, frames: 120)
    }

    // MARK: Cache invalidation

    func testPromptKeyIsStableAndFollowsStrokes() {
        let a = picks(), b = picks()
        XCTAssertEqual(MagicTrack.promptKey(a), MagicTrack.promptKey(b))
        XCTAssertEqual(MagicTrack.promptKey(a).count, 16)
        XCTAssertNotEqual(MagicTrack.promptKey(a), MagicTrack.promptKey(picks(1.0, [0.5, 0.51])))
        XCTAssertNotEqual(MagicTrack.promptKey(a), MagicTrack.promptKey(picks(1.5)))
        var removed = picks()
        removed.strokes.append(MaskStroke(add: false, xy: [0.2, 0.2]))
        XCTAssertNotEqual(MagicTrack.promptKey(a), MagicTrack.promptKey(removed))
        XCTAssertEqual(MagicTrack.promptKey(nil), "")
    }

    func testNotAnalyzedYet() {
        XCTAssertEqual(MagicTrack.state(nil, file: "a.mp4", t0: 2, t1: 6, prompt: "k"), .none)
    }

    func testReadyWhileTheSameFootagePlays() {
        let p = picks(), t = track(p)
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 2, t1: 6, prompt: MagicTrack.promptKey(p)), .ready)
        // trimmed shorter: still covered
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 3, t1: 5, prompt: MagicTrack.promptKey(p)), .ready)
        // the first frame read can start a hair after the in point
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 1.95, t1: 6.05, prompt: MagicTrack.promptKey(p)), .ready)
    }

    func testSpeedNeverNeedsANewAnalysis() {
        // masks are kept by source time: a faster or slower clip plays the same source seconds
        let p = picks()
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 10)
        c.inPoint = 2
        c.outPoint = 6
        let t = track(p, t0: c.inPoint, t1: c.outPoint)
        c.speed = 2
        XCTAssertEqual(MagicTrack.state(t, file: c.mediaFile, t0: c.inPoint, t1: c.outPoint, prompt: t.prompt), .ready)
        c.speed = 0.25
        XCTAssertEqual(MagicTrack.state(t, file: c.mediaFile, t0: c.inPoint, t1: c.outPoint, prompt: t.prompt), .ready)
    }

    func testStaleWhenTrimmedLongerOrOtherFootageOrPaintedAgain() {
        let p = picks(), t = track(p), key = MagicTrack.promptKey(p)
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 1, t1: 6, prompt: key), .stale)
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 2, t1: 7, prompt: key), .stale)
        XCTAssertEqual(MagicTrack.state(t, file: "b.mp4", t0: 2, t1: 6, prompt: key), .stale)
        XCTAssertEqual(MagicTrack.state(t, file: "a.mp4", t0: 2, t1: 6, prompt: MagicTrack.promptKey(picks(1.0, [0.1, 0.1]))), .stale)
    }

    func testMaskKeepsItsAnalysisInTheProject() throws {
        var m = SubjectMask(kind: .magic)
        m.picks = picks()
        m.magic = track(m.picks!)
        let back = try JSONDecoder().decode(SubjectMask.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        XCTAssertTrue(back.kind.painted)
        XCTAssertTrue(SubjectMask.Kind.custom.painted)
        XCTAssertFalse(SubjectMask.Kind.person.painted)
        // an older project without the field still opens
        let old = try JSONDecoder().decode(SubjectMask.self, from: Data(#"{"kind":"custom"}"#.utf8))
        XCTAssertNil(old.magic)
    }

    // MARK: Mask timing

    func testLookupPicksTheFramesAround() throws {
        let times = [1.0, 1.0 + 1 / 30, 1.0 + 2 / 30, 1.1]
        XCTAssertNil(MagicTrack.lookup([], 1))
        XCTAssertNil(MagicTrack.lookup(times, 0.5))
        XCTAssertNil(MagicTrack.lookup(times, 1.3))
        let a = try XCTUnwrap(MagicTrack.lookup(times, 1.0))
        XCTAssertEqual(a.lo, 0)
        XCTAssertEqual(a.f, 0, accuracy: 1e-9)
        let b = try XCTUnwrap(MagicTrack.lookup(times, 1.0 + 0.5 / 30))
        XCTAssertEqual(b.lo, 0)
        XCTAssertEqual(b.hi, 1)
        XCTAssertEqual(b.f, 0.5, accuracy: 1e-6)
        // a hair before the first and after the last analyzed frame: the edge frame
        XCTAssertEqual(try XCTUnwrap(MagicTrack.lookup(times, 0.95)).lo, 0)
        let end = try XCTUnwrap(MagicTrack.lookup(times, 1.15))
        XCTAssertEqual(end.lo, 3)
        XCTAssertEqual(end.hi, 3)
    }

    func testStoredMasksComeBackAtTheirTimes() throws {
        let side = MagicMaskStore.side
        let a = [UInt8](repeating: 0, count: side * side)
        var b = a
        for i in 0..<(side * side / 2) { b[i] = 255 }
        let id = "test-" + UUID().uuidString
        try MagicMaskStore.shared.save(id: id, times: [2.0, 2.5], masks: [a, b])
        defer { try? FileManager.default.removeItem(at: MagicMaskStore.url(id)) }
        var m = SubjectMask(kind: .magic)
        m.picks = picks(2.0)
        m.magic = MagicTrack(id: id, file: "a.mp4", prompt: MagicTrack.promptKey(m.picks), t0: 2, t1: 2.5, frames: 2)
        XCTAssertEqual(MagicMaskStore.shared.bytes(m, at: 2.0), a)
        XCTAssertEqual(MagicMaskStore.shared.bytes(m, at: 2.5), b)
        // halfway: half way between the two masks
        let mid = try XCTUnwrap(MagicMaskStore.shared.bytes(m, at: 2.25))
        XCTAssertEqual(Int(mid[0]), 128, accuracy: 1)
        XCTAssertEqual(mid[side * side - 1], 0)
        XCTAssertNil(MagicMaskStore.shared.bytes(m, at: 4))
        // painted again: the old analysis is not used (only the painted frame's own mask, none yet)
        m.picks = picks(2.0, [0.3, 0.3])
        XCTAssertNil(MagicMaskStore.shared.bytes(m, at: 2.25))
        // and the mask comes out as a picture over the frame
        m.picks = picks(2.0)
        let img = try XCTUnwrap(MagicMaskStore.shared.mask(m, at: 2.5, frame: CGRect(x: 0, y: 0, width: 640, height: 360)))
        XCTAssertEqual(img.extent, CGRect(x: 0, y: 0, width: 640, height: 360))
    }

    func testCacheFileRejectsGarbage() {
        XCTAssertNil(MagicMaskStore.decode(Data("nope".utf8)))
        var d = MagicMaskStore.encode(times: [1], masks: [[UInt8](repeating: 7, count: 256 * 256)])
        XCTAssertEqual(MagicMaskStore.decode(d)?.times, [1])
        d = d.prefix(d.count - 3)
        XCTAssertNil(MagicMaskStore.decode(d))
    }

    func testPaintedFrameMaskShowsOnlyThere() {
        var m = SubjectMask(kind: .magic)
        m.picks = picks(3.0, [0.11, 0.22])
        let key = MagicTrack.promptKey(m.picks)
        let mask = [UInt8](repeating: 200, count: 256 * 256)
        MagicMaskStore.shared.setPrompt(key, mask)
        XCTAssertEqual(MagicMaskStore.shared.bytes(m, at: 3.0), mask)
        XCTAssertNil(MagicMaskStore.shared.bytes(m, at: 3.5))
    }

    // MARK: The tracker's memory (same as Meta's predictor)

    func testMemorySlots() {
        XCTAssertEqual(MagicTracker.memorySlots(index: 1), [0, nil, nil, nil, nil, nil, nil])
        XCTAssertEqual(MagicTracker.memorySlots(index: 3), [0, nil, nil, nil, nil, 1, 2])
        XCTAssertEqual(MagicTracker.memorySlots(index: 10), [0, 4, 5, 6, 7, 8, 9])
    }

    func testPointerFrames() {
        XCTAssertEqual(MagicTracker.pointerFrames(index: 1, total: 100), [0])
        XCTAssertEqual(MagicTracker.pointerFrames(index: 4, total: 100), [0, 3, 2, 1])
        XCTAssertEqual(MagicTracker.pointerFrames(index: 40, total: 100).count, 16)
        XCTAssertEqual(MagicTracker.pointerFrames(index: 40, total: 100).last, 25)
        // a short run has fewer pointers (min(frames, 16))
        XCTAssertEqual(MagicTracker.pointerFrames(index: 9, total: 5), [0, 8, 7, 6, 5])
    }

    func testStrokePointsAreCapped() {
        var p = MaskPicks(anchor: 0)
        p.strokes = [MaskStroke(add: true, xy: (0..<200).flatMap { [Double($0) / 200, 0.5] }),
                     MaskStroke(add: false, xy: [0.9, 0.9])]
        let pts = MagicTrack.points(p)
        XCTAssertEqual(pts.count, 64)
        XCTAssertEqual(MagicTrack.points(picks()).count, 1)
        XCTAssertTrue(MagicTrack.points(picks())[0].keep)
    }

    func testPointEmbedding() throws {
        let g: [[Float]] = [[Float](repeating: 0.25, count: 128), [Float](repeating: 0, count: 128)]
        let c = MagicConstants(gaussian: g, point_pos: [Float](repeating: 1, count: 256), point_neg: [Float](repeating: -1, count: 256),
                               not_a_point: [Float](repeating: 9, count: 256), maskmem_tpos: [[Float]](repeating: [Float](repeating: 0, count: 64), count: 7),
                               mem_frames: 7, mem_tokens: 512, ptrs: 16, ptr_tokens: 4, max_ptrs: 16)
        XCTAssertEqual(c.memLength, 3648)
        XCTAssertEqual(c.embed(x: 0, y: 0, label: -1), c.not_a_point)
        // the middle of the picture: x maps to 0, sin 0 = 0, cos 0 = 1, plus the keep embedding
        let e = c.embed(x: 511.5, y: 511.5, label: 1)
        XCTAssertEqual(e[0], 1, accuracy: 1e-4)
        XCTAssertEqual(e[128], 2, accuracy: 1e-4)
        XCTAssertEqual(c.embed(x: 511.5, y: 511.5, label: 0)[128], 0, accuracy: 1e-4)
    }

    // MARK: Download

    func testManifestAcceptsOnlySafeFiles() throws {
        let sha = String(repeating: "a", count: 64)
        let good = #"{"files":[{"path":"edgetam-v1.zip","size":26000000,"sha256":"\#(sha)","url":"https://github.com/krechkry/bombo-models/releases/download/magicmask-edgetam-v1/edgetam-v1.zip"}]}"#
        let files = try ModelManifest.files(Data(good.utf8))
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].sha256, sha)
        XCTAssertNotNil(files[0].url)
        for bad in [good.replacingOccurrences(of: "https://", with: "http://"),
                    good.replacingOccurrences(of: "edgetam-v1.zip\",\"size", with: "../x.zip\",\"size"),
                    good.replacingOccurrences(of: sha, with: "abc"),
                    good.replacingOccurrences(of: "26000000", with: "0")] {
            XCTAssertThrowsError(try ModelManifest.files(Data(bad.utf8)))
        }
    }

    func testOnlyPhonesWithRoomForIt() {
        XCTAssertFalse(MagicMask.supported(memory: 3_900_000_000))   // 4 GB iPhones
        XCTAssertTrue(MagicMask.supported(memory: 5_900_000_000))    // 6 GB
        XCTAssertTrue(MagicMask.supported(memory: 7_900_000_000))
    }
}
