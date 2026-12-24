import AVFoundation
import XCTest
@testable import Bombocut

/// Video layers and sounds that never meet share tracks (1.5.2 47: a project with many layers killed the preview for
/// good, each one kept its decoded frames ready the whole time). What is seen and heard stays the same to the frame
/// and to the sample.
@MainActor
final class SharedTracksTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() async throws {
        for f in made { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        made = []
        OverlayStore.shared.update(Project(name: ""))
    }

    // MARK: How many tracks

    func testLayersInARowTakeTwoTracks() async throws {
        let f = try await video(seconds: 2)
        var p = Project(name: "Row")
        p.clips = (0..<20).map { _ in Clip(mediaFile: f, sourceDuration: 2) }
        p.overlays = (0..<40).map { layer(f, 2, Double($0), 1) }
        let b = try await build(p)
        XCTAssertEqual(videoTracks(b), 1 + 2)
        let before = try await build(p, sharing: false)
        XCTAssertEqual(videoTracks(before), 1 + 40, "a track each, as it was")
    }

    func testLayersOnTopOfEachOtherKeepTheirOwn() async throws {
        let f = try await video(seconds: 2)
        var p = Project(name: "Pile")
        p.clips = [Clip(mediaFile: f, sourceDuration: 2)]
        p.overlays = (0..<6).map { _ in layer(f, 2, 0, 2) }
        let b = try await build(p)
        XCTAssertEqual(videoTracks(b), 1 + 6)
    }

    func testSoundsShareOnlyWhenTheyAreAlike() async throws {
        let f = try await video(seconds: 2), s = try tone(1), mono = try tone(1, channels: 1)
        var p = Project(name: "Sounds")
        p.clips = (0..<10).map { _ in Clip(mediaFile: f, sourceDuration: 2) }
        p.audio = (0..<18).map { sound(s, Double($0), 0.7) }
        var b = try await build(p)
        XCTAssertEqual(soundTracks(b), 1, "one after another")
        p.audio[3].speed = 1.5
        p.audio[5].volume = 2
        p.audio[7].file = mono
        b = try await build(p)
        XCTAssertEqual(soundTracks(b), 4, "retimed, boosted and mono ones on tracks of their own")
    }

    /// Two layers on one track are always apart, and each knows its own time (not the whole track's).
    func testEveryLayerKnowsItsOwnPlace() async throws {
        let p = try await busy()
        let b = try await build(p)
        var seen: [UUID: OverlayTrack] = [:]
        for i in b.videoComposition.instructions.compactMap({ $0 as? ClipInstruction }) {
            seen.merge(i.overlayTracks) { a, _ in a }
            let ids = (i.requiredSourceTrackIDs ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
            XCTAssertEqual(ids.count, Set(ids).count, "a track asked for twice")
        }
        let end = p.duration
        for o in p.overlays where o.kind.isVideo && o.start < end - 0.05 {
            let t = try XCTUnwrap(seen[o.id], "layer at \(o.start) isn't there")
            XCTAssertEqual(t.start, o.start, accuracy: 0.0001)
            XCTAssertLessThanOrEqual(t.end, min(o.end, end) + 0.0002)
        }
        for (_, group) in Dictionary(grouping: seen.values, by: \.trackID) {
            let g = group.sorted { $0.start < $1.start }
            for (a, c) in zip(g, g.dropFirst()) { XCTAssertGreaterThan(c.start - a.end, 0.249) }
        }
        XCTAssertLessThan(Set(seen.values.map(\.trackID)).count, seen.count)
    }

    // MARK: The same picture and sound as with a track each

    func testEveryFrameIsTheSame() async throws {
        let p = try await busy()
        for (preview, fps) in [(false, 30.0), (false, 23.976), (true, 30.0)] {
            let old = try await frames(p, fps: fps, preview: preview, sharing: false)
            let new = try await frames(p, fps: fps, preview: preview, sharing: true)
            XCTAssertGreaterThan(old.count, 200)
            XCTAssertEqual(old.count, new.count)
            for (a, b) in zip(old, new) {
                XCTAssertEqual(a.t, b.t)
                XCTAssertEqual(a.sum, b.sum, "fps \(fps) preview \(preview): another picture at \(a.t)")
            }
            XCTAssertGreaterThan(Set(old.map(\.sum)).count, 150, "the picture hardly changes, this would prove nothing")
        }
    }

    func testEverySampleIsTheSame() async throws {
        let p = try await busy()
        let old = try await samples(p, sharing: false), new = try await samples(p, sharing: true)
        XCTAssertGreaterThan(old.count, 48_000 * 10)
        XCTAssertGreaterThan(old.map(abs).max() ?? 0, 0.05)
        // how a retimed sound's last moments (60 ms, twice that at half speed) come out of iOS's stretching changes with anything else in the project (it
        // did with a track each too: one more sound anywhere was enough), so those are left out
        var tails = p.audio.filter { $0.speed != 1 }.map(\.end)
        tails += p.overlays.filter { $0.speed != 1 || $0.speedCurve != nil }.map(\.end)
        XCTAssertEqual(tails.count, 5)
        var worst: Float = 0, at = 0
        for i in 0..<min(old.count, new.count) where abs(old[i] - new[i]) > worst {
            let t = Double(i) / 96_000
            if tails.contains(where: { t > $0 - 0.2 && t < $0 + 0.08 }) { continue }
            worst = abs(old[i] - new[i])
            at = i
        }
        XCTAssertLessThan(worst, 0.0001, "differs at \(Double(at) / 96_000) s")
    }

    /// Played for real: a layer is on screen from its first frame to its last, also right after another one on the
    /// same track (its decoder starts while the video runs).
    func testPlayingShowsEveryLayerFromItsFirstFrame() async throws {
        let dark = try await video(seconds: 6, level: 20), light = try await video(seconds: 6, level: 235)
        var p = Project(name: "Blink")
        p.clips = [Clip(mediaFile: dark, sourceDuration: 6)]
        p.overlays = (0..<6).map { layer(light, 6, 0.5 + Double($0) * 0.9, 0.6) }
        for k in p.overlays.indices { p.overlays[k].transform.scale = 1 }
        share(p)
        let b = try await build(p, preview: true)
        XCTAssertEqual(videoTracks(b), 2, "all six on one")
        let item = AVPlayerItem(asset: b.composition)
        item.videoComposition = b.videoComposition
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(out)
        let player = AVPlayer(playerItem: item)
        defer { player.replaceCurrentItem(with: nil) }
        for _ in 0..<500 where item.status == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(item.status, .readyToPlay)
        player.play()
        var got = 0, wrong: [String] = []
        let until = Date().addingTimeInterval(12)
        while player.currentTime().seconds < 5.8, Date() < until {
            var shown = CMTime.zero
            if let pb = out.copyPixelBuffer(forItemTime: out.itemTime(forHostTime: CACurrentMediaTime()), itemTimeForDisplay: &shown) {
                got += 1
                let lit = middle(pb) > 128
                let should = p.overlays.contains { TimelineSnap.covers(shown.seconds, start: $0.start, end: $0.end) }
                if lit != should { wrong.append(String(format: "%.3f %@", shown.seconds, lit ? "layer" : "no layer")) }
            }
            try await Task.sleep(for: .milliseconds(4))
        }
        XCTAssertGreaterThan(got, 60)
        XCTAssertEqual(wrong, [])
    }

    // MARK: Helpers

    /// Three clips with a transition, layers one after another, touching, nearly touching, over each other, retimed,
    /// with held frames, of two codecs; sounds the same way, with fades, ducks and boosts.
    private func busy() async throws -> Project {
        let a = try await video(seconds: 4), b = try await video(seconds: 4, hevc: true, sound: true), s = try tone(3), s2 = try tone(2, pitch: 0.11)
        var p = Project(name: "Busy")
        p.clips = [Clip(mediaFile: a, sourceDuration: 4), Clip(mediaFile: b, sourceDuration: 4), Clip(mediaFile: a, sourceDuration: 4)]
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.5)
        var layers: [Overlay] = []
        // touching, on seconds that don't fall on frames
        var t = 0.1 + 0.2
        for k in 0..<9 { let d = 0.7 + Double(k % 3) * 0.13; layers.append(layer(k % 4 == 3 ? b : a, 4, t, d, in: Double(k) * 0.2)); t += d }
        layers.append(layer(a, 4, 1, 2.5, in: 0.3))            // over them
        layers.append(layer(b, 4, 2, 1.1, in: 0.5))
        layers.append(layer(a, 4, 3.75, 1.0))                  // 0.25 s after the one at 1 ends
        layers.append(layer(a, 4, 5.0, 1.0))
        layers.append(layer(a, 4, 6.1, 1.0))                   // 0.1 s after
        for (at, v) in [(7.3, 2.0), (8.6, 0.5), (9.7, 1.37)] { var o = layer(b, 4, at, 0.8); o.speed = v; layers.append(o) }
        var curved = layer(a, 4, 4.4, 1.2)
        curved.speedCurve = [SpeedPoint(t: 0, v: 0.6), SpeedPoint(t: 0.5, v: 2.5), SpeedPoint(t: 1, v: 0.8)]
        curved.curveIn = 0
        curved.curveSpan = 4
        layers.append(curved)
        var held = layer(a, 4, 8.0, 1.5)
        var stop = ClipFX.factory(.stopMotion)
        stop.stopMotion?.fps = 8
        held.fxs = [stop]
        layers.append(held)
        layers.append(layer(a, 4, 10.6, 3))                    // past the end
        for k in layers.indices {
            layers[k].transform.scale = 0.3
            layers[k].transform.x = [-0.3, 0, 0.3][k % 3]
            layers[k].transform.y = [-0.25, 0.25][k % 2]
        }
        p.overlays = layers.reversed()                         // drawn in another order than they start
        var sounds: [AudioItem] = []
        for k in 0..<10 { var x = sound(s, Double(k) * 1.05, 0.8, in: Double(k) * 0.1); x.volume = [1, 0.4, 0.7][k % 3]; sounds.append(x) }
        sounds[2].fadeIn = 0.3
        sounds[3].fadeOut = 0.4
        sounds[4].fadeIn = 0.2
        sounds[4].fadeOut = 0.2
        sounds[6].volume = 1.8
        sounds[8].volume = 1.8
        sounds[7].speed = 1.4
        sounds.append(sound(s2, 0.5, 1.5))
        sounds.append(sound(s2, 2.0, 1.5))                     // touching
        sounds.append(sound(s2, 3.6, 1.5))
        p.audio = sounds.reversed()
        var mix = AutoMixState()
        mix.ducks = [AutoMixDuck(audioID: sounds[5].id, spans: [TimeSpan(start: 5.4, end: 5.7)], depthDB: 10)]
        p.autoMix = mix
        return p
    }

    private func layer(_ f: String, _ length: Double, _ start: Double, _ duration: Double, in inPoint: Double = 0) -> Overlay {
        var o = Overlay(kind: .video(file: f, sourceDuration: length, inPoint: inPoint), start: start, duration: duration)
        o.aspect = 9.0 / 16
        return o
    }

    private func sound(_ f: String, _ start: Double, _ duration: Double, in inPoint: Double = 0) -> AudioItem {
        var a = AudioItem(file: f, name: "s", sourceDuration: 3, start: start, duration: duration)
        a.inPoint = inPoint
        return a
    }

    private func build(_ p: Project, preview: Bool = false, fps: Double = 30, sharing: Bool = true) async throws -> BuiltComposition {
        try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: fps, preview: preview, sharing: sharing)
    }

    private func videoTracks(_ b: BuiltComposition) -> Int { b.composition.tracks(withMediaType: .video).count }
    private func soundTracks(_ b: BuiltComposition) -> Int { b.composition.tracks(withMediaType: .audio).count }

    private func share(_ p: Project) {
        LookStore.shared.update(p.clips)
        CutLive.shared.update(p.clips)
        StackStore.shared.update(p)
        CaptionStore.shared.update([])
        OverlayStore.shared.update(p)
    }

    private func frames(_ p: Project, fps: Double, preview: Bool, sharing: Bool) async throws -> [(t: Double, sum: Int)] {
        share(p)
        let b = try await build(p, preview: preview, fps: fps, sharing: sharing)
        let r = try AVAssetReader(asset: b.composition)
        let o = AVAssetReaderVideoCompositionOutput(videoTracks: b.composition.tracks(withMediaType: .video),
                                                    videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = b.videoComposition
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [(Double, Int)] = []
        while let s = o.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            var h = Hasher()
            let row = CVPixelBufferGetBytesPerRow(pb), w = CVPixelBufferGetWidth(pb) * 4
            for y in 0..<CVPixelBufferGetHeight(pb) {
                h.combine(bytes: UnsafeRawBufferPointer(start: CVPixelBufferGetBaseAddress(pb)! + y * row, count: w))
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            out.append((s.presentationTimeStamp.seconds, h.finalize()))
        }
        XCTAssertEqual(r.status, .completed, r.error?.localizedDescription ?? "")
        return out.map { (t: $0.0, sum: $0.1) }
    }

    private func samples(_ p: Project, sharing: Bool) async throws -> [Float] {
        let b = try await build(p, sharing: sharing)
        let r = try AVAssetReader(asset: b.composition)
        let o = AVAssetReaderAudioMixOutput(audioTracks: b.composition.tracks(withMediaType: .audio), audioSettings: AutoMixAnalyzer.floatStereo)
        o.audioMix = b.audioMix
        o.audioTimePitchAlgorithm = .spectral
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [Float] = []
        while let s = o.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(s) else { continue }
            var part = [Float](repeating: 0, count: CMBlockBufferGetDataLength(d) / 4)
            _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            out += part
        }
        XCTAssertEqual(r.status, .completed, r.error?.localizedDescription ?? "")
        return out
    }

    private func middle(_ pb: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let at = CVPixelBufferGetBytesPerRow(pb) * (CVPixelBufferGetHeight(pb) / 2) + CVPixelBufferGetWidth(pb) / 2 * 4 + 1
        return Int(CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)[at])
    }

    /// Every frame looks different (a bar that moves), or all of one grey (`level`).
    private func video(seconds: Int, hevc: Bool = false, sound: Bool = false, level: Int32? = nil) async throws -> String {
        let name = "shared-test-\(UUID().uuidString).mov"
        Paths.ensure()
        let w = 180, h = 320
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for k in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let pb = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(pb, [])
            let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
            memset(base, level ?? (hevc ? 90 : 40), row * h)
            if level == nil { memset(base + ((k * 5) % (h - 24)) * row, 220, row * 24) }
            CVPixelBufferUnlockBaseAddress(pb, [])
            XCTAssertTrue(adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        made.append(name)
        guard sound else { return name }
        // the same picture with a sound of its own
        let both = AVMutableComposition(), t = try tone(Double(seconds), pitch: 0.05)
        let length = CMTimeRange(start: .zero, duration: CMTime(value: CMTimeValue(seconds), timescale: 1))
        for (f, type) in [(name, AVMediaType.video), (t, .audio)] {
            let asset = AVURLAsset(url: Paths.mediaURL(f))
            let track = try await asset.loadTracks(withMediaType: type)[0]
            try both.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(length, of: track, at: .zero)
            withExtendedLifetime(asset) {}
        }
        let joined = "shared-test-\(UUID().uuidString).mov"
        let session = try XCTUnwrap(AVAssetExportSession(asset: both, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: Paths.mediaURL(joined), as: .mov)
        made.append(joined)
        return joined
    }

    private func tone(_ seconds: Double, channels: UInt32 = 2, pitch: Float = 0.06) throws -> String {
        let name = "shared-test-\(UUID().uuidString).m4a"
        Paths.ensure()
        let f = try AVAudioFile(forWriting: Paths.mediaURL(name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels])
        let n = AVAudioFrameCount(seconds * 48_000)
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n))
        b.frameLength = n
        for c in 0..<Int(channels) { for i in 0..<Int(n) { b.floatChannelData![c][i] = 0.15 * sin(Float(i) * (pitch + Float(i) * 1e-7)) } }
        try f.write(from: b)
        made.append(name)
        return name
    }
}
