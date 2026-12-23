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

    /// Whether the system reports the damage when this part is read (some versions of iOS just stop early).
    private func isReported(_ url: URL, _ from: Double, _ to: Double) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 6000),
                                       end: CMTime(seconds: to, preferredTimescale: 6000))
        XCTAssertTrue(reader.startReading())
        while output.copyNextSampleBuffer() != nil {}
        return reader.status == .failed
    }

    /// The footage can't be read on: Reverse says so instead of a copy with a still picture in it.
    func testReverseOfADamagedFileFails() async throws {
        let url = try await damaged()
        let out: URL
        do { out = try await Reverser.reverse(url, from: 0.2, to: 1.2) { _ in } } catch { return }   // (it ends at about 1 s)
        made.append(out)
        guard try await isReported(url, 0.2 - 1.0 / 30, 1.2 + 0.5 / 30) else { throw XCTSkip("this iOS doesn't report the damage") }
        XCTFail("reversed without a word")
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
        let out: URL
        do { out = try await MaskExporter().run(clip: clip, canvasAspect: 1, mode: .matte) { _ in } } catch { return }
        made.append(out)
        guard try await isReported(url, 0, 3) else { throw XCTSkip("this iOS doesn't report the damage") }
        XCTFail("exported without a word")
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

    // MARK: Old camera files

    private func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
    private func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        Array(id.utf8) + le(body.count, 4) + body + (body.count & 1 == 1 ? [0] : [])
    }
    private func list(_ type: String, _ body: [UInt8]) -> [UInt8] { chunk("LIST", Array(type.utf8) + body) }

    /// An old compact camera's file: Motion JPEG and plain sound. `damagedAt`: after this many frames the
    /// rest of the file is rubbish.
    private func avi(frames: Int, soundRate: Int, damagedAt: Int? = nil) throws -> URL {
        let size = CGSize(width: 160, height: 120)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func strh(_ kind: String, _ handler: String, scale: Int, rate: Int, length: Int, sample: Int) -> [UInt8] {
            var b = Array(kind.utf8) + Array(handler.utf8)
            b += le(0, 4) + le(0, 4) + le(0, 4)
            b += le(scale, 4) + le(rate, 4) + le(0, 4) + le(length, 4)
            b += le(0, 4) + le(0, 4) + le(sample, 4) + le(0, 8)
            return b
        }
        let picture = le(40, 4) + le(160, 4) + le(120, 4) + le(1, 2) + le(24, 2) + Array("MJPG".utf8) + le(57_600, 4) + le(0, 16)
        let sound = le(1, 2) + le(1, 2) + le(soundRate, 4) + le(soundRate, 4) + le(1, 2) + le(8, 2)
        let header = list("hdrl", chunk("avih", le(0, 56))
            + list("strl", chunk("strh", strh("vids", "MJPG", scale: 1, rate: 15, length: frames, sample: 0)) + chunk("strf", picture))
            + list("strl", chunk("strh", strh("auds", "\0\0\0\0", scale: 1, rate: soundRate, length: soundRate, sample: 1)) + chunk("strf", sound)))
        var movi: [UInt8] = []
        for k in 0..<frames {
            if let damagedAt, k >= damagedAt { movi += [UInt8](repeating: 0xA5, count: 2_000); continue }
            let img = UIGraphicsImageRenderer(size: size, format: format).image { c in
                UIColor(white: CGFloat(k % 10) / 10, alpha: 1).setFill()
                c.fill(CGRect(origin: .zero, size: size))
            }
            movi += chunk("00dc", Array(try XCTUnwrap(img.jpegData(compressionQuality: 0.8))))
            movi += chunk("01wb", [UInt8](repeating: 128, count: soundRate / 15))
        }
        let body = Array("AVI ".utf8) + header + list("movi", movi)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("silent-\(UUID().uuidString).avi")
        try Data(Array("RIFF".utf8) + le(body.count, 4) + body).write(to: url)
        made.append(url)
        return url
    }

    /// Sound below 8 kHz: the system writer stops the whole app on it. The video comes in without sound, with a note.
    func testOldFileWithVeryLowSoundRate() async throws {
        let r = try await LegacyVideo.convert(try avi(frames: 15, soundRate: 6_000)) { _ in }
        made.append(r.url)
        XCTAssertEqual(r.notes.count, 1, "\(r.notes)")
        let seconds = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertEqual(seconds, 1, accuracy: 0.1)
        // and one with ordinary sound says nothing
        let fine = try await LegacyVideo.convert(try avi(frames: 15, soundRate: 11_025)) { _ in }
        made.append(fine.url)
        XCTAssertEqual(fine.notes, [])
        let sounds = try await AVURLAsset(url: fine.url).loadTracks(withMediaType: .audio)
        XCTAssertEqual(sounds.count, 1)
    }

    /// Numbers of a damaged Matroska file that fit nowhere: read as nonsense, never a crash.
    func testDamagedMatroskaNumbers() {
        // an element id eight bytes long
        XCTAssertEqual(EBML.children([0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x81, 0x00][...]).count, 1)
        XCTAssertGreaterThan(EBML.int(.max), 0)
        XCTAssertGreaterThan(EBML.int64(.max), 0)
        for (rate, channels) in [(Double.nan, 2), (1e300, 2), (0, 2), (48_000, 1 << 30), (48_000, 0)] {
            let a = LegacyAudioTrack(codec: .pcm(bits: 16, bigEndian: false, float: false), timescale: 1, sampleRate: rate, channels: channels)
            XCTAssertNil(LegacyAudioDecoder.make(for: a), "\(rate) \(channels)")
        }
    }

    /// Damaged in the middle: what is before the damage comes in, and it is said that the rest is missing.
    func testDamagedOldFileSaysTheRestIsMissing() async throws {
        let r = try await LegacyVideo.convert(try avi(frames: 30, soundRate: 11_025, damagedAt: 10)) { _ in }
        made.append(r.url)
        XCTAssertEqual(r.notes.count, 1, "\(r.notes)")
        let seconds = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertLessThan(seconds, 1)
    }

    // MARK: Import

    /// A picked file that can't be read: it stays when other projects may use it, and it is named after the import.
    @MainActor
    func testAFileOtherProjectsUseIsNeverDeleted() async throws {
        Paths.ensure()
        let url = Paths.mediaURL("silent-\(UUID().uuidString).mov")
        made.append(url)
        try Data([1, 2, 3]).write(to: url)
        ImportedFiles.remember("silent-test|\(UUID().uuidString)", media: url)
        let work = WorkSteps(title: "Import", steps: ["Skate.mov"])
        let got = await Media.makeClips(from: [url], work: work)
        XCTAssertEqual(got.clips.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testEveryFileLeftOutIsNamed() async throws {
        Paths.ensure()
        let bad = ["mov", "jpg", "gif"].map { Paths.mediaURL("silent-\(UUID().uuidString).\($0)") }
        for u in bad { try Data([1, 2, 3]).write(to: u); made.append(u) }
        let work = WorkSteps(title: "Import", steps: ["One.mov", "Two.jpg", "Three.gif"])
        let got = await Media.makeClips(from: bad, work: work)
        XCTAssertEqual(got.clips.count, 0)
        XCTAssertEqual(work.problems.count, 3, "\(work.problems)")
        XCTAssertTrue(work.problems.first?.hasPrefix("One.mov: ") == true)
    }

    // MARK: Release

    /// Apple asks why the app uses these system calls: every kind the code uses is in the privacy manifest.
    func testPrivacyManifestNamesWhatTheAppUses() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let all = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        let used = (all?["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []).compactMap { $0["NSPrivacyAccessedAPIType"] as? String }
        XCTAssertEqual(Set(used.map { $0.replacingOccurrences(of: "NSPrivacyAccessedAPICategory", with: "") }),
                       ["UserDefaults", "FileTimestamp", "DiskSpace", "SystemBootTime"])
    }

    // MARK: Timeline

    /// Split of everything right after a clip that fades in: its first half is short, the fade gets shorter and all
    /// that follows starts later. A text over the next clip goes along.
    @MainActor
    func testSplitOfEverythingNextToATransition() {
        var p = Project(name: "Split")
        p.clips = (0..<3).map { Clip(mediaFile: "\($0).mov", sourceDuration: 5) }
        var fade = CutTransition()
        fade.handles = nil   // (the two clips overlap)
        p.clips[1].cut = fade
        let third = p.clipStarts[2]
        p.overlays = [Overlay(kind: .text("Hi"), start: third + 1, duration: 1)]
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        model.scrub(to: p.clipStarts[1] + 0.6)
        model.splitAll()
        XCTAssertEqual(model.project.clips.count, 4)
        let now = model.project.clipStarts[3]
        XCTAssertGreaterThan(now, third + 0.05, "(the fade got shorter)")
        XCTAssertEqual(model.project.overlays[0].start, now + 1, accuracy: 0.01)
    }

    /// Split of everything keeps both halves of a layer in its Stack.
    @MainActor
    func testSplitOfEverythingKeepsLayersInTheirStack() {
        var p = Project(name: "Split")
        p.clips = (0..<2).map { Clip(mediaFile: "\($0).mov", sourceDuration: 5) }
        p.overlays = [Overlay(kind: .text("Hi"), start: 1, duration: 3)]
        var st = ClipStack(clipIDs: p.clips.map(\.id))
        st.layerIDs = [p.overlays[0].id]
        p.stacks = [st]
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        model.scrub(to: 2.5)
        model.splitAll()
        XCTAssertEqual(model.project.overlays.count, 2)
        XCTAssertEqual(Set(model.project.stacks[0].layerIDs), Set(model.project.overlays.map(\.id)))
        XCTAssertEqual(model.project.stacks[0].clipIDs.count, 3)
    }

    private func line(_ text: String, _ start: Double, language: String = "en") -> Captions {
        let w = [CaptionWord(text: text, start: start, end: start + 1)]
        return Captions(language: language, words: w, cues: [CaptionCue(start: start, end: start + 1, text: text, words: w)],
                        style: CaptionStyle())
    }

    /// A translation (or captions) is being made and another caption track is tapped meanwhile: the result goes into
    /// the track it was started for, the tapped one stays as it was.
    @MainActor
    func testFinishedCaptionsGoIntoTheirOwnTrack() async {
        var p = Project(name: "Tracks")
        p.clips = [Clip(mediaFile: "nowhere.mov", sourceDuration: 5)]
        p.captionTracks = [line("Hello.", 0), line("Hallo.", 0, language: "de")]
        p.activeCaption = 0
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        await model.translateCaptions(to: "cs") { texts, _ in
            await MainActor.run { model.project.activeCaption = 1 }
            return texts.map { _ in "Ahoj." }
        }
        XCTAssertEqual(model.project.captionTracks.map(\.language), ["cs", "de"])
        XCTAssertEqual(model.project.captionTracks[1].cues.first?.text, "Hallo.")
        XCTAssertEqual(model.project.activeCaption, 1, "what you work on stays active")

        // its track was deleted meanwhile: nothing is overwritten
        let home = EditorModel.CaptionHome({ var q = model.project; q.activeCaption = 0; return q }())
        model.project.captionTracks.remove(at: 0)
        model.project.activeCaption = 0
        model.setCaptions(line("New.", 0), on: home)
        XCTAssertEqual(model.project.captionTracks.map { $0.cues.first?.text }, ["Hallo.", "New."])
    }
}
