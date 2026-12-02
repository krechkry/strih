import AVFoundation
import XCTest
@testable import Bombocut

/// Volume in dB: the conversion, the slider, old projects, and sound past 0 dB really getting louder.
final class GainTests: XCTestCase {
    func testDecibels() {
        XCTAssertEqual(Gain.gain(db: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(Gain.gain(db: -6), 0.501, accuracy: 0.001)
        XCTAssertEqual(Gain.gain(db: 32), 39.81, accuracy: 0.01)
        XCTAssertEqual(Gain.max, 39.81, accuracy: 0.01)
        XCTAssertEqual(Gain.gain(db: -.infinity), 0)
        XCTAssertEqual(Gain.db(1), 0, accuracy: 1e-9)
        XCTAssertEqual(Gain.db(0), -.infinity)
        for d in stride(from: -32.0, through: 32, by: 0.5) {
            XCTAssertEqual(Gain.db(Gain.gain(db: d)), d, accuracy: 1e-9)
        }
    }

    func testLabels() {
        XCTAssertEqual(Gain.label(1), "0 dB")
        XCTAssertEqual(Gain.label(0.5), "-6 dB")
        XCTAssertEqual(Gain.label(Gain.gain(db: 6)), "+6 dB")
        XCTAssertEqual(Gain.label(Gain.gain(db: -3.5)), "-3.5 dB")
        XCTAssertEqual(Gain.label(Gain.gain(db: 32)), "+32 dB")
        XCTAssertEqual(Gain.label(0), "-∞ dB")
    }

    func testSlider() {
        // left end silent, middle 0 dB, right end +32 dB
        XCTAssertEqual(Gain.gain(position: 0), 0)
        XCTAssertEqual(Gain.gain(position: 1), Gain.max, accuracy: 0.01)
        XCTAssertEqual(Gain.gain(position: Gain.position(1)), 1)
        XCTAssertEqual(Gain.position(0), 0)
        XCTAssertEqual(Gain.position(Gain.max), 1, accuracy: 1e-9)
        XCTAssertEqual(Gain.gain(position: Gain.silentEnd + 1e-6), Gain.gain(db: -32), accuracy: 1e-4)
        // finer near 0 dB: the middle tenth of the slider covers only a few dB
        XCTAssertLessThan(Gain.db(Gain.gain(position: Gain.position(1) + 0.05)), 4)
        // going up the slider never gets quieter
        var last = -1.0
        for i in 0...200 {
            let g = Gain.gain(position: Double(i) / 200)
            XCTAssertGreaterThanOrEqual(g, last)
            last = g
        }
        // every step round-trips through its own position
        for d in [-32.0, -12, -6, -1.5, -0.5, 0.5, 3, 6, 12, 24, 32] {
            let g = Gain.gain(db: d)
            XCTAssertEqual(Gain.db(Gain.gain(position: Gain.position(g))), d, accuracy: 1e-6, "\(d) dB")
        }
    }

    /// Projects keep a plain gain: an old project with volume 0.5 opens as it was, shown as -6 dB.
    func testOldProjectKeepsItsVolume() throws {
        var c = Clip(mediaFile: "x.mp4", sourceDuration: 3)
        c.volume = 0.5
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.volume, 0.5)
        XCTAssertEqual(Gain.label(back.volume), "-6 dB")
        c.volume = Gain.gain(db: 12)
        let loud = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(Gain.db(loud.volume), 12, accuracy: 1e-9)
    }

    func testSplit() {
        XCTAssertEqual(GainTap.split(0.5).mix, 0.5)
        XCTAssertEqual(GainTap.split(0.5).boost, 1)
        XCTAssertEqual(GainTap.split(4).mix, 1)
        XCTAssertEqual(GainTap.split(4).boost, 4)
        XCTAssertNil(GainTap.make(gain: 1))
        XCTAssertNotNil(GainTap.make(gain: 4))
    }

    // MARK: Louder for real

    private static let file = "test-red.mp4"   // 2 s with a quiet 440 Hz tone (1/8 of full scale)

    private func media() throws -> String {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        let from = URL(fileURLWithPath: dir).appendingPathComponent(Self.file)
        guard FileManager.default.fileExists(atPath: from.path) else { throw XCTSkip("No \(Self.file)") }
        Paths.ensure()
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let to = Paths.mediaURL(Self.file)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.copyItem(at: from, to: to)
        return Self.file
    }

    /// RMS and peak of the mixed sound, as the export reads it (the composition with its audio mix).
    private func level(_ p: Project) async throws -> (rms: Double, peak: Float) {
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30)
        let tracks = try await built.composition.loadTracks(withMediaType: .audio)
        XCTAssertFalse(tracks.isEmpty)
        let reader = try AVAssetReader(asset: built.composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        out.audioMix = built.audioMix
        out.audioTimePitchAlgorithm = .spectral
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var sum = 0.0, count = 0, peak: Float = 0
        while let sb = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let n = CMBlockBufferGetDataLength(block) / 4
            var samples = [Float](repeating: 0, count: n)
            _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }
            for v in samples {
                sum += Double(v * v)
                peak = max(peak, abs(v))
            }
            count += n
        }
        return (sqrt(sum / Double(max(count, 1))), peak)
    }

    func testClipPast0dBIsLouder() async throws {
        let file = try media()
        var p = Project(name: "gain")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        let flat = try await level(p)
        XCTAssertGreaterThan(flat.rms, 0.01, "there is sound")
        p.clips[0].volume = Gain.gain(db: 12)
        let loud = try await level(p)
        // +12 dB is about 4 times the level (the tone is quiet enough not to clip)
        XCTAssertEqual(loud.rms / flat.rms, 3.98, accuracy: 0.6)
        p.clips[0].volume = Gain.gain(db: -6)
        let quiet = try await level(p)
        XCTAssertEqual(quiet.rms / flat.rms, 0.5, accuracy: 0.08)
        // all the way up: clipped at full scale (resampling after the tap can overshoot a little, never far)
        p.clips[0].volume = Gain.max
        let fried = try await level(p)
        // Mac Catalyst's mixer overshoots a bit more after the clip (1.13 against 1.03 on iPhone, same file; the
        // levels below full scale are the same): still fried on purpose, not louder
        #if targetEnvironment(macCatalyst)
        XCTAssertLessThanOrEqual(fried.peak, 1.2)
        #else
        XCTAssertLessThanOrEqual(fried.peak, 1.1)
        #endif
        XCTAssertGreaterThan(fried.rms, loud.rms)
    }

    func testSoundPast0dBIsLouder() async throws {
        let file = try media()
        var p = Project(name: "gain")
        var c = Clip(mediaFile: file, sourceDuration: 2)
        c.volume = 0
        p.clips = [c]
        p.audio = [AudioItem(file: file, name: "tone", sourceDuration: 2, start: 0, duration: 2)]
        let flat = try await level(p)
        XCTAssertGreaterThan(flat.rms, 0.01, "there is sound")
        p.audio[0].volume = Gain.gain(db: 12)
        let loud = try await level(p)
        XCTAssertEqual(loud.rms / flat.rms, 3.98, accuracy: 0.6)
    }

    /// Block 33: a whole sound row turned up past 0 dB (track header) is louder in the mix the export reads.
    func testTrackPast0dBIsLouder() async throws {
        let file = try media()
        var p = Project(name: "gain")
        var c = Clip(mediaFile: file, sourceDuration: 2)
        c.volume = 0
        p.clips = [c]
        p.audio = [AudioItem(file: file, name: "tone", sourceDuration: 2, start: 0, duration: 2)]
        let flat = try await level(p)
        XCTAssertGreaterThan(flat.rms, 0.01, "there is sound")
        p.setTrackState("a1") { $0.volume = Gain.gain(db: 12) }
        let loud = try await level(p)
        XCTAssertEqual(loud.rms / flat.rms, 3.98, accuracy: 0.6)
    }
}
