import AVFoundation
import UIKit
import XCTest
@testable import Bombocut

/// Faults the audit of 1.5.2 found that never said anything: the result was wrong, cut short or missing.
final class SilentFaultTests: XCTestCase {
    private var made: [URL] = []

    override func tearDown() async throws {
        for u in made { try? FileManager.default.removeItem(at: u) }
    }

    /// A gray video in Media getting lighter by the frame, 30 fps.
    private func video(frames: Int, size: CGSize = CGSize(width: 180, height: 320), indexFirst: Bool = false) async throws -> URL {
        Paths.ensure()
        let url = Paths.mediaURL("silent-\(UUID().uuidString).mov")
        made.append(url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        w.shouldOptimizeForNetworkUse = indexFirst
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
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
            let bytes = CVPixelBufferGetBytesPerRow(px) * CVPixelBufferGetHeight(px)
            let p = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self)
            // noise, so every frame takes up room in the file
            var seed = UInt32(k + 1)
            for i in stride(from: 0, to: bytes, by: 4) {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let v = UInt8(truncatingIfNeeded: seed >> 24) / 2 &+ UInt8(min(k, 120))
                p[i] = v; p[i + 1] = v; p[i + 2] = v; p[i + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(px, [])
            XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed)
        return url
    }

    /// A tone in Media (a .caf, 48 kHz stereo).
    private func tone(seconds: Double) throws -> URL {
        Paths.ensure()
        let url = Paths.mediaURL("silent-\(UUID().uuidString).caf")
        made.append(url)
        let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings)
        let n = AVAudioFrameCount(48_000)
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n))
        buf.frameLength = n
        for c in 0..<2 { for i in 0..<Int(n) { buf.floatChannelData![c][i] = 0.3 * sin(Float(i) * 0.05) } }
        for _ in 0..<Int(seconds) { try f.write(from: buf) }
        return url
    }

    // MARK: Sound

    /// Reading a long sound for Speech cleanup takes time in proportion to its length (every small buffer used to copy
    /// all of it: a minute four times as long took sixteen times the time, and gigabytes of memory).
    func testLongSoundIsReadInNoTime() async throws {
        let url = try tone(seconds: 240)
        let asset = AVURLAsset(url: url)
        let found = await AudioPick.track(asset)
        let track = try XCTUnwrap(found)
        let start = Date()
        let (l, r) = try await SpeechCleanup.decode(asset, tracks: [track], mix: nil)
        XCTAssertEqual(Double(l.count), 240 * 48_000, accuracy: 4_800)
        XCTAssertEqual(l.count, r.count)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
    }

    // MARK: Reverse

    /// Trimmed while its reversed copy was being made: it plays its own part of the footage, backwards.
    func testReverseOfAClipTrimmedMeanwhile() {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 20)
        c.inPoint = 4; c.outPoint = 8
        // the copy was made when the clip was still 2...10
        let r = c.reversing(to: "r.mov", length: 8, made: 2...10)
        XCTAssertEqual(r.inPoint, 2, accuracy: 1e-9)
        XCTAssertEqual(r.outPoint, 6, accuracy: 1e-9)
        let back = r.unreversed()
        XCTAssertEqual(back.mediaFile, "a.mov")
        XCTAssertEqual(back.inPoint, 4, accuracy: 1e-9)
        XCTAssertEqual(back.outPoint, 8, accuracy: 1e-9)
        // not touched meanwhile: as before
        let whole = c.reversing(to: "r.mov", length: 4)
        XCTAssertEqual(whole.inPoint, 0)
        XCTAssertEqual(whole.outPoint, 4)
        // made longer meanwhile: as much as the copy has
        c.inPoint = 0; c.outPoint = 12
        let long = c.reversing(to: "r.mov", length: 8, made: 2...10)
        XCTAssertEqual(long.inPoint, 0)
        XCTAssertEqual(long.outPoint, 8)
    }

    /// A damaged file: its index says 3 seconds, the footage ends early.
    private func damaged() async throws -> URL {
        let url = try await video(frames: 90, size: CGSize(width: 640, height: 640), indexFirst: true)
        let h = try FileHandle(forUpdating: url)
        let size = try h.seekToEnd()
        try h.truncate(atOffset: size / 3)
        try h.close()
        return url
    }

    /// The footage can't be read on: Reverse says so instead of a copy with a still picture in it.
    func testReverseOfADamagedFileFails() async throws {
        let url = try await damaged()
        do {
            let out = try await Reverser.reverse(url, from: 0, to: 3) { _ in }
            made.append(out)
            XCTFail("reversed without a word")
        } catch {}
    }

    // MARK: Translate

    /// Cancel while the translation is running: the captions stay as they are.
    @MainActor
    func testCancelledTranslationChangesNothing() async throws {
        var p = Project(name: "Translate")
        p.clips = [Clip(mediaFile: "nowhere.mov", sourceDuration: 5)]
        p.captions = Captions(language: "en", words: [CaptionWord(text: "Hello.", start: 0, end: 1)],
                              cues: [CaptionCue(start: 0, end: 1, text: "Hello.", words: [CaptionWord(text: "Hello.", start: 0, end: 1)])], style: CaptionStyle())
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        await model.translateCaptions(to: "cs") { texts, _ in
            await model.cancelTranslation()
            return texts.map { _ in "Ahoj." }
        }
        XCTAssertEqual(model.project.captions?.language, "en")
        XCTAssertNil(model.translateJob)
        // and one that isn't cancelled goes in
        await model.translateCaptions(to: "cs") { texts, _ in texts.map { _ in "Ahoj." } }
        XCTAssertEqual(model.project.captions?.language, "cs")
        XCTAssertNil(model.translateJob)
    }

    // MARK: Cut-out

    /// The clip can't be read on: exporting the cut-out says so (its last frame used to stand there to the end).
    func testCutOutOfADamagedFileFails() async throws {
        let url = try await damaged()
        let clip = Clip(mediaFile: url.lastPathComponent, sourceDuration: 3)
        do {
            let out = try await MaskExporter().run(clip: clip, canvasAspect: 1, mode: .matte) { _ in }
            made.append(out)
            XCTFail("exported without a word")
        } catch {}
    }

    // MARK: Export

    /// Enhance voice without its model on the phone: the export goes out with the sound as recorded, and says so.
    /// A clip that has no sound anyway misses nothing.
    @MainActor
    func testExportSaysWhenAVoiceCouldNotBeCleaned() async throws {
        try XCTSkipIf(VoiceRestore.available, "the voice model is here")
        let sound = try tone(seconds: 1), silent = try await video(frames: 10)
        var p = Project(name: "Voice")
        p.clips = [Clip(mediaFile: silent.lastPathComponent, sourceDuration: 0.3)]
        p.audio = [AudioItem(file: sound.lastPathComponent, name: "Tone", sourceDuration: 1, start: 0, duration: 1)]
        var clean = await SpeechCleanup.shared.leftOut(in: p)
        XCTAssertFalse(clean, "nothing set")
        var fx = SpeechFX()
        fx.restore = 1
        p.clips[0].speech = fx
        clean = await SpeechCleanup.shared.leftOut(in: p)
        XCTAssertFalse(clean, "no sound in the video")
        p.audio[0].speech = fx
        clean = await SpeechCleanup.shared.leftOut(in: p)
        XCTAssertTrue(clean)
    }

    // MARK: Preview

    /// The fingers' points come in the whole preview area, the zoom counts from the canvas: a wide video on a tall
    /// screen zoomed somewhere else than between the fingers.
    func testPinchZoomsBetweenTheFingers() {
        let area = CGSize(width: 390, height: 600), canvas = CGSize(width: 390, height: 219)
        XCTAssertEqual(ViewZoom.onCanvas(CGPoint(x: 195, y: 300), canvas: canvas, area: area), CGPoint(x: 195, y: 109.5))
        // two fingers on the picture's middle, spread: the middle stays the middle
        let at = ViewZoom.onCanvas(CGPoint(x: 195, y: 300), canvas: canvas, area: area)
        let v = ViewZoom.pinch(zoom0: 1, offset0: .zero, from: at, to: at, spread: 4, canvas: canvas, area: area)
        XCTAssertEqual(v.offset.width, 0, accuracy: 1e-6)
        XCTAssertEqual(v.offset.height, 0, accuracy: 1e-6)
    }

    // MARK: Panels

    /// A saved stack of effects with Censor Bar: the eyes are looked for as it goes on (it covered nobody).
    @MainActor
    func testSavedCensorBarLooksForTheEyes() async throws {
        let url = try await video(frames: 15)
        var p = Project(name: "Bar")
        p.clips = [Clip(mediaFile: url.lastPathComponent, sourceDuration: 0.5)]
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        model.selectedClipID = model.project.clips[0].id
        model.applyFXStack(SavedFXStack(name: "Bar", effects: [ClipFX.factory(.censorBar), ClipFX.factory(.vhs)]))
        XCTAssertNotNil(model.analysis)
        for _ in 0..<500 where model.analysis != nil { try await Task.sleep(for: .milliseconds(20)) }
        let bar = try XCTUnwrap(model.project.clips[0].fxs.first { $0.kind == .censorBar })
        XCTAssertEqual(bar.censorSettings.eyeTrack?.file, url.lastPathComponent)
        XCTAssertNil(model.selectedFX, "no effect's settings opened by it")
    }

    /// Remove silence on All clips waits until the sound of every one of them is read.
    @MainActor
    func testSilenceWaitsForEveryClip() {
        var p = Project(name: "Silence")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5), Clip(mediaFile: "b.mov", sourceDuration: 5)]
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        XCTAssertFalse(model.silenceRead(p.clips))
        model.silenceLevels[EditorModel.silenceKey(p.clips[0])] = [-20, -60]
        XCTAssertFalse(model.silenceRead(p.clips))
        XCTAssertTrue(model.silenceRead([p.clips[0]]))
        model.silenceLevels[EditorModel.silenceKey(p.clips[1])] = []
        XCTAssertTrue(model.silenceRead(p.clips), "read, with nothing in it")
    }

    // MARK: The phone stays awake

    @MainActor
    func testThePhoneStaysAwakeUntilTheLastJobEnds() {
        let before = KeepAwake.jobs
        KeepAwake.begin()   // an export
        KeepAwake.begin()   // captions
        KeepAwake.end()     // the captions are done
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "the export is still running")
        KeepAwake.end()
        XCTAssertEqual(KeepAwake.jobs, before)
        XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, before > 0)
    }
}
