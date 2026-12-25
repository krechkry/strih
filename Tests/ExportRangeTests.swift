import AVFoundation
import XCTest
@testable import Bombocut

/// Export part of the timeline (iOS 1.5): In / Out, the handles snapping, the export reading only that part
/// (frame-exact, the end card after it), captions cut to it, the range kept in the project.
@MainActor
final class ExportRangeTests: XCTestCase {

    // MARK: Setting In and Out

    func testInAndOut() {
        // nothing set: In keeps the end of the video, Out keeps the start
        XCTAssertEqual(ExportRange.settingIn(nil, at: 2.4, duration: 16.1), ExportRange(start: 2.4, end: 16.1))
        XCTAssertEqual(ExportRange.settingOut(nil, at: 7.9, duration: 16.1), ExportRange(start: 0, end: 7.9))
        // then the other one: the first stays
        let r = ExportRange.settingIn(nil, at: 2.4, duration: 16.1)
        XCTAssertEqual(ExportRange.settingOut(r, at: 7.9, duration: 16.1), ExportRange(start: 2.4, end: 7.9))
        // In after the Out: the end goes to the end of the video; Out before the In: the start goes to 0
        XCTAssertEqual(ExportRange.settingIn(ExportRange(start: 1, end: 3), at: 5, duration: 10), ExportRange(start: 5, end: 10))
        XCTAssertEqual(ExportRange.settingOut(ExportRange(start: 5, end: 8), at: 2, duration: 10), ExportRange(start: 0, end: 2))
        // too close to an edge: nothing to export
        XCTAssertNil(ExportRange.settingIn(nil, at: 10, duration: 10))
        XCTAssertNil(ExportRange.settingOut(nil, at: 0, duration: 10))
    }

    func testRangeFollowsAShorterVideo() {
        let r = ExportRange(start: 2, end: 9)
        XCTAssertEqual(r.clamped(to: 6), ExportRange(start: 2, end: 6))
        XCTAssertNil(r.clamped(to: 2.05), "less than a tenth of a second left")
        var p = Project(name: "x")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        p.exportRange = r
        XCTAssertEqual(p.exportPart, ExportRange(start: 2, end: 5))
    }

    // MARK: The handles

    func testHandlesSnapToCutsFirst() {
        let cuts = [0.0, 3.0, 5.5]
        // a beat closer than the cut: the cut still wins while it's within its reach
        XCTAssertEqual(ExportRange.snap(3.08, cuts: cuts, others: [3.1], cutReach: 0.14, reach: 0.1), 3.0)
        // no cut near: the beat, the playhead
        XCTAssertEqual(ExportRange.snap(4.02, cuts: cuts, others: [4.0, 8], cutReach: 0.14, reach: 0.1), 4.0)
        XCTAssertNil(ExportRange.snap(4.5, cuts: cuts, others: [4.0], cutReach: 0.14, reach: 0.1))
    }

    func testHandlesKeepTheirDistance() {
        let r = ExportRange(start: 2, end: 4)
        XCTAssertEqual(r.moving(start: true, to: 5, duration: 10), ExportRange(start: 3.9, end: 4))
        XCTAssertEqual(r.moving(start: true, to: -1, duration: 10), ExportRange(start: 0, end: 4))
        XCTAssertEqual(r.moving(start: false, to: 1, duration: 10).end, 2.1, accuracy: 1e-9)
        XCTAssertEqual(r.moving(start: false, to: 12, duration: 10), ExportRange(start: 2, end: 10))
    }

    func testBandMovesTheWholePart() {
        let r = ExportRange(start: 2, end: 4)
        XCTAssertEqual(r.sliding(to: 5, duration: 10), ExportRange(start: 5, end: 7))
        XCTAssertEqual(r.sliding(to: 9, duration: 10), ExportRange(start: 8, end: 10), "stops at the end, same length")
        XCTAssertEqual(r.sliding(to: -3, duration: 10), ExportRange(start: 0, end: 2))
        // its end lands on a cut (the nearer edge wins), a cut beats a closer beat
        let m = ExportRange.snapMove(start: 3.95, length: 2, cuts: [6.0, 10], others: [3.98], cutReach: 0.14, reach: 0.1)
        XCTAssertEqual(m.start, 4, accuracy: 1e-9)
        XCTAssertEqual(m.at, 6)
        let n = ExportRange.snapMove(start: 4.5, length: 2, cuts: [6.0], others: [], cutReach: 0.14, reach: 0.1)
        XCTAssertEqual(n.start, 4.5)
        XCTAssertNil(n.at)
    }

    // MARK: Frames

    func testFramesOnTheExportGrid() {
        let r = ExportRange(start: 2.4, end: 7.9)
        XCTAssertTrue(r.frames(frameDuration: 1.0 / 30) == (72, 237))
        let t = r.timeRange(frameDuration: CMTime(value: 1, timescale: 30))
        XCTAssertEqual(t.start, CMTime(value: 72, timescale: 30))
        XCTAssertEqual(t.end, CMTime(value: 237, timescale: 30))
        // NTSC: frames of 1001/30000 s
        let ntsc = CMTime(value: 1001, timescale: 30000)
        let n = ExportRange(start: 1.001, end: 2.002).timeRange(frameDuration: ntsc)
        XCTAssertEqual(n.start, CMTimeMultiply(ntsc, multiplier: 30))
        XCTAssertEqual(n.end, CMTimeMultiply(ntsc, multiplier: 60))
        // never zero frames
        XCTAssertTrue(ExportRange(start: 1, end: 1.001).frames(frameDuration: 1.0 / 30) == (30, 31))
    }

    /// In on a cut that isn't on a frame of the export: the part starts with the first frame of the clip after the cut
    /// (the nearest one was the last frame of the clip before, or of the video before the end card).
    func testPartNeverStartsBeforeTheCut() throws {
        XCTAssertEqual(ExportRange(start: 3.71, end: 9).frames(frameDuration: 1.0 / 30).first, 112, "3.733, not 3.7")
        XCTAssertEqual(ExportRange(start: 1, end: 3.71).frames(frameDuration: 1.0 / 30).end, 112, "3.7 is still the clip before")
        let fd = CMTime(value: 1, timescale: 30)
        let p = try XCTUnwrap(ExportPlan.make(range: ExportRange(start: 2, end: 4), total: 11.01, cardStart: 10.01, frameDuration: fd))
        XCTAssertGreaterThanOrEqual(p.segments[1].source.start.seconds, 10.01 - 1e-4)
    }

    func testPlanPutsTheEndCardAfterThePart() throws {
        let fd = CMTime(value: 1, timescale: 30)
        XCTAssertNil(ExportPlan.make(range: nil, total: 17.1, cardStart: 16.1, frameDuration: fd))
        let p = try XCTUnwrap(ExportPlan.make(range: ExportRange(start: 2.4, end: 7.9), total: 17.1, cardStart: 16.1, frameDuration: fd))
        XCTAssertEqual(p.segments.count, 2)
        XCTAssertEqual(p.segments[0].source.start.seconds, 2.4, accuracy: 1e-6)
        XCTAssertEqual(p.segments[0].source.end.seconds, 7.9, accuracy: 1e-6)
        XCTAssertEqual(p.segments[1].source.start.seconds, 16.1, accuracy: 1e-6)
        XCTAssertEqual(p.segments[1].outStart.seconds, 5.5, accuracy: 1e-6)
        XCTAssertEqual(p.length, 6.5, accuracy: 1e-3)
        XCTAssertEqual(p.segments[1].out(CMTime(seconds: 16.6, preferredTimescale: 600)).seconds, 6.0, accuracy: 1e-3)
        // a part up to the end: one stretch with the card in it
        let q = try XCTUnwrap(ExportPlan.make(range: ExportRange(start: 10, end: 16.1), total: 17.1, cardStart: 16.1, frameDuration: fd))
        XCTAssertEqual(q.segments.count, 1)
        XCTAssertEqual(q.length, 7.1, accuracy: 1e-3)
        // no card
        let n = try XCTUnwrap(ExportPlan.make(range: ExportRange(start: 1, end: 2), total: 16.1, cardStart: nil, frameDuration: fd))
        XCTAssertEqual(n.segments.count, 1)
        XCTAssertEqual(n.length, 1, accuracy: 1e-6)
    }

    func testSoundEdgesAreFaded() {
        let rate = 48_000.0
        var s = [Float](repeating: 1, count: 2 * 960)   // 20 ms of stereo from the part's start
        ExportPlan.fadeEdges(&s, channels: 2, rate: rate, t0: 0, start: 0, end: 10)
        XCTAssertEqual(s[0], 0, "starts from silence (no click)")
        XCTAssertEqual(s[1], 0)
        XCTAssertEqual(s[2 * 192], 0.5, accuracy: 0.01, "half way through the 8 ms fade")
        XCTAssertEqual(s[2 * 959], 1)
        var e = [Float](repeating: 1, count: 2 * 480)   // the last 10 ms
        ExportPlan.fadeEdges(&e, channels: 2, rate: rate, t0: 10 - 0.01, start: 0, end: 10)
        XCTAssertEqual(e[0], 1)
        XCTAssertLessThan(e[2 * 479], 0.01, "ends in silence")
    }

    // MARK: Captions

    func testSRTIsCutToThePart() {
        let words = [CaptionWord(text: "a", start: 0, end: 1)]
        let c = Captions(language: "cs", words: words, cues: [
            CaptionCue(start: 0.5, end: 1.5, text: "pred", words: []),
            CaptionCue(start: 2.0, end: 3.0, text: "pres zacatek", words: []),
            CaptionCue(start: 4.0, end: 5.0, text: "uvnitr", words: []),
            CaptionCue(start: 7.5, end: 9.0, text: "pres konec", words: []),
            CaptionCue(start: 9.0, end: 10.0, text: "za", words: []),
        ], style: CaptionStyle(), templateID: nil)
        let srt = CaptionExport.srt(c, duration: 12, part: ExportRange(start: 2.5, end: 8))
        XCTAssertEqual(srt.replacingOccurrences(of: "\r\n", with: "\n"), """
        1
        00:00:00,000 --> 00:00:00,500
        pres zacatek

        2
        00:00:01,500 --> 00:00:02,500
        uvnitr

        3
        00:00:05,000 --> 00:00:05,500
        pres konec

        """)
        // no part: as before
        XCTAssertTrue(CaptionExport.srt(c, duration: 12).contains("00:00:00,500 --> 00:00:01,500"))
    }

    // MARK: Saved in the project

    func testSavedWithTheProject() throws {
        var p = Project(name: "Kousek")
        p.exportRange = ExportRange(start: 2.4, end: 7.9)
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data).exportRange, ExportRange(start: 2.4, end: 7.9))
        // none set: the key isn't written at all, old projects open without one
        let plain = String(data: try JSONEncoder().encode(Project(name: "Cele")), encoding: .utf8)!
        XCTAssertFalse(plain.contains("exportRange"))
        let old = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"Old","clips":[]}"#.utf8))
        XCTAssertNil(old.exportRange)
        // a broken value never stops the project from opening
        let broken = try JSONDecoder().decode(Project.self, from: Data(#"{"name":"B","exportRange":{"start":"x"}}"#.utf8))
        XCTAssertNil(broken.exportRange)
    }

    // MARK: The real export

    private var file = ""

    override func tearDown() async throws {
        if !file.isEmpty { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
    }

    /// The exported part starts and ends on the same frames as the timeline: its first frame is the full export's
    /// frame at In, its last the one just before Out; the end card comes after it.
    func testExportedPartIsFrameExact() async throws {
        file = try await video(frames: 60)
        var p = Project(name: "Range")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        let s = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 2, hevc: false)
        let full = try await frameLevels(try await Exporter().export(project: p, settings: s) { _ in })
        XCTAssertEqual(full.count, 60)
        let part = try await Exporter().export(project: p, settings: s, range: ExportRange(start: 1, end: 1.5)) { _ in }
        let levels = try await frameLevels(part)
        XCTAssertEqual(levels.count, 15, "1.0 to 1.5 s at 30 fps")
        func nearest(_ v: Double) -> Int { full.indices.min { abs(full[$0] - v) < abs(full[$1] - v) }! }
        XCTAssertEqual(nearest(levels[0]), 30, "first frame is the frame at In")
        XCTAssertEqual(nearest(levels[14]), 44, "last frame is the one before Out")
        let d = try await AVURLAsset(url: part).load(.duration).seconds
        XCTAssertEqual(d, 0.5, accuracy: 0.05)

        // with the end card: the part, then the card
        let carded = try await Exporter().export(project: p, settings: s, endCard: true, range: ExportRange(start: 1, end: 1.5)) { _ in }
        let cd = try await AVURLAsset(url: carded).load(.duration).seconds
        XCTAssertEqual(cd, 0.5 + EndCard.length, accuracy: 0.15)
        let cl = try await frameLevels(carded)
        XCTAssertEqual(nearest(cl[0]), 30)
        XCTAssertEqual(nearest(cl[14]), 44)
    }

    /// A part with sound and the end card: the sound is read in two stretches too, and lasts as long as the video.
    func testExportedPartWithSound() async throws {
        file = try await video(frames: 60)
        let tone = "range-tone-\(UUID().uuidString).caf"
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(tone)) }
        let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let f = try AVAudioFile(forWriting: Paths.mediaURL(tone), settings: fmt.settings)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 96_000))
        buf.frameLength = 96_000
        for c in 0..<2 { for i in 0..<96_000 { buf.floatChannelData![c][i] = 0.3 * sin(Float(i) * 0.05) } }
        try f.write(from: buf)
        var p = Project(name: "Range sound")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        p.audio = [AudioItem(file: tone, name: "Tone", sourceDuration: 2, start: 0, duration: 2)]
        let s = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)
        for card in [false, true] {
            let url = try await Exporter().export(project: p, settings: s, endCard: card, range: ExportRange(start: 0.7, end: 1.6)) { _ in }
            let asset = AVURLAsset(url: url)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let a = try XCTUnwrap(audio.first)
            let range = try await a.load(.timeRange)
            let want = 0.9 + (card ? EndCard.length : 0)
            XCTAssertEqual(range.start.seconds, 0, accuracy: 0.03, "card \(card)")
            XCTAssertEqual(range.end.seconds, want, accuracy: 0.1, "card \(card)")
            let d = try await asset.load(.duration).seconds
            XCTAssertEqual(d, want, accuracy: 0.1, "card \(card)")
        }
    }

    /// The middle pixel's brightness of every frame (each test frame is one flat gray).
    private func frameLevels(_ url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [Double] = []
        while let sb = o.copyNextSampleBuffer() {
            guard let px = CMSampleBufferGetImageBuffer(sb) else { continue }
            CVPixelBufferLockBaseAddress(px, .readOnly)
            let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(px)
            let x = CVPixelBufferGetWidth(px) / 2, y = CVPixelBufferGetHeight(px) / 2
            out.append(Double(base[y * row + x * 4 + 1]))
            CVPixelBufferUnlockBaseAddress(px, .readOnly)
        }
        return out
    }

    /// A video whose frame k is a flat gray of 10 + 4 k (every frame its own level).
    private func video(frames: Int) async throws -> String {
        let name = "range-test-\(UUID().uuidString).mov"
        let w = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 180, AVVideoHeightKey: 320,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 180, kCVPixelBufferHeightKey as String: 320,
        ])
        w.add(input)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        for k in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let px = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(px, [])
            memset(CVPixelBufferGetBaseAddress(px), Int32(10 + 4 * k), CVPixelBufferGetBytesPerRow(px) * 320)
            CVPixelBufferUnlockBaseAddress(px, [])
            XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return name
    }
}
