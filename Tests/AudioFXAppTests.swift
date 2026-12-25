import AVFoundation
import XCTest
@testable import Bombocut

/// Audio FX in the app: what is made for a clip, a layer and a sound, where it plays, and what the panel changes.
/// (How the effects sound is in AudioFXTests.)
final class AudioFXAppTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() async throws {
        for f in made { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        made = []
    }

    // MARK: What is made

    private func voice(_ chain: [AudioFXItem], from a: Double, to b: Double, length: Double = 60) -> Clip {
        var c = Clip(mediaFile: "voice.mov", sourceDuration: length)
        c.inPoint = a
        c.outPoint = b
        c.audioFX = chain
        return c
    }

    /// Autotune and cleaning keep the file they always had, effects or not: old projects play what they played.
    func testVoiceUnderTheEffectsKeepsItsFile() throws {
        var c = voice([], from: 1, to: 4)
        var fx = SpeechFX()
        fx.autotune = AutotuneFX(key: MusicKey(tonic: 2, minor: true))
        c.speech = fx
        let before = try XCTUnwrap(SpeechCleanup.key(c))
        XCTAssertEqual(SpeechCleanup.key(c.soundSource), before)
        c.audioFX = [AudioFXItem(.echo)]
        XCTAssertEqual(SpeechCleanup.key(c), before)
        let src = try XCTUnwrap(c.soundSource)
        XCTAssertEqual(src.steps.compactMap { SpeechCleanup.key($0) }.first, before)
        XCTAssertEqual(src.steps.count, 2, "the tuned voice, then the echo on it")
        XCTAssertNotEqual(SpeechCleanup.key(src), before)
    }

    /// Trimming and splitting need no new sound, except for effects that ring on or stop at the end.
    func testWhatATrimMakesAgain() {
        let key = { (c: Clip) in SpeechCleanup.key(c.soundSource) }
        XCTAssertEqual(key(voice([AudioFXItem(.phone)], from: 1, to: 9)), key(voice([AudioFXItem(.phone)], from: 3, to: 5)))
        XCTAssertNotEqual(key(voice([AudioFXItem(.echo)], from: 1, to: 9)), key(voice([AudioFXItem(.echo)], from: 3, to: 5)))
        XCTAssertNotEqual(key(voice([AudioFXItem(.phone), AudioFXItem(.echo)], from: 1, to: 9)),
                          key(voice([AudioFXItem(.echo), AudioFXItem(.phone)], from: 1, to: 9)), "the order counts")
        // a long file: only the minutes around the clip
        let long = voice([AudioFXItem(.phone)], from: 610, to: 615, length: 3600).soundSource?.effects
        XCTAssertEqual(long.map { $0.window.count / 48_000 }, 60)
        XCTAssertEqual(long?.window.contains(610 * 48_000), true)
    }

    func testNothingIsMadeForNothing() {
        XCTAssertNil(voice([], from: 0, to: 5).soundSource)
        XCTAssertNil(voice([AudioFXItem(.echo, amount: 0)], from: 0, to: 5).soundSource, "turned all the way down")
        XCTAssertNil(voice([FullProject.laterEffect], from: 0, to: 5).soundSource, "an effect of a newer app plays nothing")
        var c = voice([AudioFXItem(.echo)], from: 0, to: 5)
        c.volume = 0
        XCTAssertNil(c.soundSource, "a muted clip")
    }

    // MARK: The list

    func testUnknownEffectKeepsItsPlace() {
        let later = FullProject.laterEffect
        let chain = [AudioFXItem(.echo), later, AudioFXItem(.phone), AudioFXItem(.fan)]
        XCTAssertEqual(chain.known.map(\.name), ["echo", "phone", "fan"])
        let turned = chain.reordered([AudioFXItem(.fan), AudioFXItem(.phone), AudioFXItem(.echo)])
        XCTAssertEqual(turned.map(\.name), ["fan", later.name, "phone", "echo"])
        XCTAssertEqual(chain.reordered([AudioFXItem(.fan)]).map(\.name), ["fan", later.name])
        var c = chain
        c.toggle(.phone)
        XCTAssertEqual(c.map(\.name), ["echo", later.name, "fan"])
        c.toggle(.robot)
        XCTAssertEqual(c.last?.kind, .robot)
    }

    func testLibraryHasEveryEffectOnce() {
        XCTAssertEqual(AudioFXTile.library.count, AudioFXKind.allCases.count + 1)
        XCTAssertEqual(AudioFXTile.library.first, .autotune)
        XCTAssertEqual(Set(AudioFXTile.library.map(\.title)).count, AudioFXTile.library.count)
        let known = Set(AudioFXTile.categories.map(\.id))
        for t in AudioFXTile.library {
            XCTAssertFalse(known.isDisjoint(with: t.categories), t.id)
            XCTAssertNotNil(UIImage(systemName: t.icon), t.icon)
        }
        for k in AudioFXKind.allCases {
            for v in [0, 0.3, 1.0] {
                XCTAssertFalse(k.amountText(v).isEmpty)
                XCTAssertFalse(k.secondText(v).isEmpty)
            }
        }
        XCTAssertEqual(AudioFXKind.pitch.amountText(0.5), "0")
        XCTAssertEqual(AudioFXKind.pitch.amountText(1), "+12")
    }

    /// The Czech and English names people type find the effect.
    func testBomboFindsEffects() {
        for (q, id) in [("autotune", "effect.autotune"), ("echo", "effect.echo"), ("ozvěna", "effect.echo"), ("reverb", "effect.reverb"),
                        ("telefon", "effect.phone"), ("robot", "effect.robot"), ("komár", "effect.mosquito"), ("bzučák", "effect.buzzer"),
                        ("větrák", "effect.fan"), ("8D", "effect.8d"), ("pod vodou", "effect.underwater"),
                        ("panning", "effect.panning"), ("vpravo", "effect.panning")] {
            let found = HelperKnowledge.search(q).prefix(3)
            XCTAssertTrue(found.contains { $0.id == id }, "\(q): \(found.map(\.id))")
        }
        XCTAssertEqual(HelperKnowledge.entries.filter { $0.kind == "effect" }.count, AudioFXTile.library.count)
        XCTAssertEqual(HelperKnowledge.entries.first { $0.id == "effect.echo" }?.guide?.steps.last?.anchor, "tool.Audio FX")
    }

    // MARK: Where it plays

    /// The echo is heard after the sound ends, what the file has after the cut isn't, and the export has the same.
    func testEchoRingsOnAfterTheEnd() async throws {
        let picture = try await movie(seconds: 3)
        // one second of tone that plays, then more of it after the out point
        let tone = try sound(seconds: 3) { t in 0.3 * sin(2 * .pi * 440 * t) }
        var p = Project(name: "Echo")
        p.clips = [Clip(mediaFile: picture, sourceDuration: 3)]
        var a = AudioItem(file: tone, name: "Tone", sourceDuration: 3, start: 0.5, duration: 1)
        p.audio = [a]
        let plain = try await play(p)
        XCTAssertGreaterThan(level(plain, 0.7, 1.3), 0.1)
        XCTAssertLessThan(level(plain, 1.6, 2.4), 0.001)

        a.audioFX = [AudioFXItem(.phone)]
        p.audio = [a]
        let phone = try await play(p)
        XCTAssertGreaterThan(level(phone, 0.7, 1.3), 0.05)
        XCTAssertLessThan(level(phone, 1.6, 2.4), 0.001, "what was cut off stays cut off")

        a.audioFX = [AudioFXItem(.echo, amount: 0.8, second: 0.5)]
        p.audio = [a]
        let echo = try await play(p)
        XCTAssertGreaterThan(level(echo, 1.55, 1.9), 0.01, "it rings on")
        XCTAssertLessThan(level(echo, 0, 0.45), 0.001)

        let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)
        let file = try await Exporter().export(project: p, settings: settings) { _ in }
        let out = try await samples(AVURLAsset(url: file), mix: nil)
        for (x, y) in [(0.6, 1.4), (1.55, 1.9), (2.0, 2.4)] {
            XCTAssertEqual(level(out, x, y), level(echo, x, y), accuracy: 0.02, "\(x) to \(y) s")
        }
        let length = try await AVURLAsset(url: file).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1, "the video isn't longer for it")

        // faded out: nothing after the fade
        a.fadeOut = 0.5
        p.audio = [a]
        let faded = try await play(p)
        XCTAssertLessThan(level(faded, 1.55, 2.4), 0.002)
    }

    /// What rings on keeps the volume of its own sound to the end, also when a quiet one rings on after it (what rings on
    /// shares a track, and iOS slides from one volume set on it to the next).
    func testAnEchoKeepsItsVolumeBeforeAQuietOne() async throws {
        let picture = try await movie(seconds: 7)
        let tone = try sound(seconds: 1) { t in 0.3 * sin(2 * .pi * 440 * t) }
        var p = Project(name: "Echoes")
        p.clips = [Clip(mediaFile: picture, sourceDuration: 7)]
        var loud = AudioItem(file: tone, name: "Loud", sourceDuration: 1, start: 0.2, duration: 0.5)
        loud.audioFX = [AudioFXItem(.echo, amount: 0.8, second: 0.5)]
        var quiet = AudioItem(file: tone, name: "Quiet", sourceDuration: 1, start: 4, duration: 0.5)
        quiet.audioFX = loud.audioFX
        quiet.volume = 0.1
        p.audio = [loud]
        let alone = try await play(p)
        p.audio = [loud, quiet]
        let both = try await play(p)
        for (a, b) in [(0.75, 1.2), (1.2, 1.7), (1.7, 2.2)] {
            let want = level(alone, a, b)
            XCTAssertGreaterThan(want, 0.0005, "it rings from \(a) to \(b) s")
            XCTAssertEqual(level(both, a, b), want, accuracy: want * 0.03, "\(a) to \(b) s")
        }
    }

    /// The same moment of the file plays at the same time with an effect as without, at any speed and out of the
    /// middle of a long file, in a sound, a clip and a video layer.
    func testEffectsStayInTime() async throws {
        let picture = try await movie(seconds: 3)
        // a short beep at 1 s and at 121 s
        let beep = { (t: Double) in abs(t - 1.05) < 0.05 || abs(t - 121.05) < 0.05 ? 0.5 * sin(2 * .pi * 1000 * t) : 0 }
        let short = try sound(seconds: 3, beep)
        let long = try sound(seconds: 125, beep)
        var p = Project(name: "Time")
        p.clips = [Clip(mediaFile: picture, sourceDuration: 3)]
        let setups: [(file: String, length: Double, from: Double, speed: Double, at: Double)] =
            [(short, 3, 0, 1, 1), (short, 3, 0.5, 2, 0.25), (long, 125, 120.4, 1, 0.6)]
        for s in setups {
            var a = AudioItem(file: s.file, name: "Beep", sourceDuration: s.length, start: 0.5, duration: 1.2)
            a.inPoint = s.from
            a.speed = s.speed
            for chain in [nil, [AudioFXItem(.phone)], [AudioFXItem(.phone), AudioFXItem(.reverb, amount: 0.3)]] {
                a.audioFX = chain
                p.audio = [a]
                let x = try await play(p)
                let onset = try XCTUnwrap(x.firstIndex { abs($0) > 0.05 })
                XCTAssertEqual(Double(onset) / 48_000, 0.5 + s.at, accuracy: 0.02, "\(s) \(chain?.count ?? 0) effects")
            }
        }

        // a video with the beep in it, as a clip (cut) and as a layer
        p.audio = [AudioItem(file: short, name: "Beep", sourceDuration: 3, start: 0, duration: 3)]
        let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)
        let out = try await Exporter().export(project: p, settings: settings) { _ in }
        let video = "audiofx-\(UUID().uuidString).mp4"
        try FileManager.default.copyItem(at: out, to: Paths.mediaURL(video))
        made.append(video)
        p.audio = []
        var c = Clip(mediaFile: video, sourceDuration: 3)
        c.inPoint = 0.6
        c.audioFX = [AudioFXItem(.fried), AudioFXItem(.echo)]
        p.clips = [c]
        let clip = try await play(p)
        XCTAssertEqual(Double(try XCTUnwrap(clip.firstIndex { abs($0) > 0.05 })) / 48_000, 0.4, accuracy: 0.03)

        p.clips = [Clip(mediaFile: picture, sourceDuration: 3)]
        var o = Overlay(kind: .video(file: video, sourceDuration: 3, inPoint: 0.5), start: 1, duration: 2)
        o.volume = 1
        o.audioFX = [AudioFXItem(.phone)]
        p.overlays = [o]
        let layer = try await play(p)
        XCTAssertEqual(Double(try XCTUnwrap(layer.firstIndex { abs($0) > 0.05 })) / 48_000, 1.5, accuracy: 0.03)
    }

    /// Panning goes to its side in the preview and in the export, from a mono and a stereo file, on a sound, a clip and a
    /// video layer, behind the wall too.
    func testPanningIsHeardOnItsSide() async throws {
        let picture = try await movie(seconds: 2)
        let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)
        let tone = { (t: Double) in 0.2 * sin(2 * .pi * 200 * t) }
        func check(_ p: Project, _ what: String) async throws {
            await SpeechCleanup.shared.prepare(p)
            let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, preview: true)
            let seen = try await sides(b.composition, mix: b.audioMix)
            let out = try await sides(AVURLAsset(url: try await Exporter().export(project: p, settings: settings) { _ in }), mix: nil)
            for (l, r) in [seen, out] {
                XCTAssertGreaterThan(level(r, 0.4, 1.6), 0.02, what)
                XCTAssertGreaterThan(level(r, 0.4, 1.6), 3 * level(l, 0.4, 1.6), what)
            }
            XCTAssertEqual(level(out.r, 0.4, 1.6), level(seen.r, 0.4, 1.6), accuracy: 0.02, what)
        }
        var p = Project(name: "Sides")
        p.clips = [Clip(mediaFile: picture, sourceDuration: 2)]
        for channels in [1, 2] {
            var a = AudioItem(file: try sound(seconds: 2, channels: channels, tone), name: "Tone", sourceDuration: 2, start: 0, duration: 2)
            for chain in [[AudioFXItem(.pan)], [AudioFXItem(.pan), AudioFXItem(.wall)], [AudioFXItem(.wall), AudioFXItem(.pan)]] {
                a.audioFX = chain
                p.audio = [a]
                try await check(p, "\(channels) \(chain.map(\.name))")
            }
        }
        // a video that has the tone in it, as a clip and as a layer
        p.audio[0].audioFX = nil
        let file = try await Exporter().export(project: p, settings: settings) { _ in }
        let video = "audiofx-\(UUID().uuidString).mp4"
        try FileManager.default.copyItem(at: file, to: Paths.mediaURL(video))
        made.append(video)
        p.audio = []
        var c = Clip(mediaFile: video, sourceDuration: 2)
        c.audioFX = [AudioFXItem(.pan)]
        p.clips = [c]
        try await check(p, "clip")
        p.clips = [Clip(mediaFile: picture, sourceDuration: 2)]
        var o = Overlay(kind: .video(file: video, sourceDuration: 2, inPoint: 0), start: 0, duration: 2)
        o.volume = 1
        o.audioFX = c.audioFX
        p.overlays = [o]
        try await check(p, "layer")
    }

    // MARK: The panel

    /// What the sliders, the switch and the choice say.
    func testWhatThePanelSays() {
        XCTAssertNil(AudioFXKind.underwater.secondTitle, "no bubbles")
        XCTAssertNil(AudioFXKind.robot.secondTitle)
        XCTAssertNotNil(AudioFXKind.robot.switchTitle)
        XCTAssertEqual(AudioFXKind.pan.amountText(0.5), "0")
        XCTAssertTrue(AudioFXKind.pan.amountText(0).contains("100"))
        XCTAssertNotEqual(AudioFXKind.pan.amountText(0), AudioFXKind.pan.amountText(1))
        XCTAssertEqual(Set(Brake.Place.allCases.map(\.title)).count, 3)
        XCTAssertEqual(Set(Brake.Place.allCases.map(\.note)).count, 3)
        // kept for the next time the way it plays
        let was = AudioFXMemory.last(.brake)
        defer { AudioFXMemory.keep(was) }
        AudioFXMemory.keep(AudioFXItem(.brake, amount: 0.3, second: Brake.Place.start.rawValue))
        XCTAssertEqual(Brake.Place(AudioFXMemory.last(.brake).b), .start)
    }

    @MainActor
    func testPanelChangesOneUndoStepAtATime() {
        var a = Clip(mediaFile: "a.mov", sourceDuration: 5), b = Clip(mediaFile: "b.mov", sourceDuration: 5)
        a.audioFX = [FullProject.laterEffect]
        b.speech = SpeechFX(); b.speech?.denoise = 0.5
        var p = Project(name: "Panel")
        p.clips = [a, b, Clip(mediaFile: "c.mov", sourceDuration: 5)]
        p.audio = [AudioItem(file: "s.m4a", name: "S", sourceDuration: 9, start: 0, duration: 3)]
        p.stacks = [ClipStack(clipIDs: [a.id, b.id])]
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { m.tearDown() }

        m.selectedAudioID = p.audio[0].id
        XCTAssertFalse(m.audioFXOn)
        m.toggleAudioFX(.robot)
        m.toggleAudioFX(.echo)
        XCTAssertEqual(m.project.audio[0].audioFX?.map(\.name), ["robot", "echo"])
        XCTAssertTrue(m.audioFXOn)
        m.setAudioFXOrder(m.editedSound.chain.reversed())
        XCTAssertEqual(m.project.audio[0].audioFX?.map(\.name), ["echo", "robot"])
        m.undo()
        XCTAssertEqual(m.project.audio[0].audioFX?.map(\.name), ["robot", "echo"])
        m.toggleAudioFX(.robot)
        m.toggleAudioFX(.echo)
        XCTAssertNil(m.project.audio[0].audioFX, "nothing on: nothing in the file")
        XCTAssertNil(m.speechWait, "nobody waits for an effect")

        // a Stack: every clip in it, each keeps its own cleaning
        m.selectedAudioID = nil
        m.selectedStackID = m.project.stacks[0].id
        m.setAutotune(AutotuneFX())
        m.toggleAudioFX(.phone)
        XCTAssertEqual(m.project.clips[0].audioFX?.last?.kind, .phone)
        XCTAssertEqual(m.project.clips[1].audioFX?.last?.kind, .phone)
        XCTAssertNil(m.project.clips[2].audioFX)
        XCTAssertEqual(m.project.clips[1].speech?.denoise, 0.5)
        XCTAssertNotNil(m.project.clips[1].speech?.autotune)
        XCTAssertNotNil(m.project.clips[0].speech?.autotune)
        XCTAssertNil(m.speechWait)
        m.undo(); m.undo()
        XCTAssertEqual(m.project.clips, p.clips)
    }

    /// Apply to: the effects and Autotune go over, the rest of the voice settings stays; split and duplicated clips
    /// keep them.
    @MainActor
    func testEffectsGoAlong() throws {
        var a = Clip(mediaFile: "a.mov", sourceDuration: 5), b = Clip(mediaFile: "b.mov", sourceDuration: 5)
        a.audioFX = [AudioFXItem(.tape)]
        a.speech = SpeechFX(); a.speech?.denoise = 1; a.speech?.autotune = AutotuneFX()
        b.speech = SpeechFX(); b.speech?.denoise = 0.5
        var p = Project(name: "Along")
        p.clips = [a, b]
        p.overlays = [Overlay(kind: .video(file: "v.mov", sourceDuration: 5, inPoint: 0), start: 0, duration: 2),
                      Overlay(kind: .text("T"), start: 0, duration: 2)]
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { m.tearDown() }
        m.selectedClipID = a.id
        m.applyToAll(.audioFX)
        XCTAssertEqual(m.project.clips[1].audioFX, a.audioFX)
        XCTAssertEqual(m.project.clips[1].speech?.denoise, 0.5)
        XCTAssertNotNil(m.project.clips[1].speech?.autotune)

        let took = try XCTUnwrap(CrossCopy.take(.audioFX, from: .clip(a.id), in: p, at: 0))
        XCTAssertTrue(CrossCopy.canTake(took, .overlay(p.overlays[0].id), in: p))
        XCTAssertFalse(CrossCopy.canTake(took, .overlay(p.overlays[1].id), in: p), "a text has no sound")
        _ = CrossCopy.give(took, to: .overlay(p.overlays[0].id), in: &p)
        XCTAssertEqual(p.overlays[0].audioFX, a.audioFX)
        XCTAssertNotNil(p.overlays[0].speech?.autotune)

        m.selectedClipID = a.id
        m.duplicateSelected()
        XCTAssertEqual(m.project.clips.filter { $0.audioFX == a.audioFX }.count, 3)
    }

    // MARK: Media

    /// A black video `seconds` long.
    private func movie(seconds: Int) async throws -> String {
        let name = "audiofx-\(UUID().uuidString).mov"
        made.append(name)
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
        for k in 0..<seconds * 30 {
            var px: CVPixelBuffer?
            CVPixelBufferCreate(nil, 180, 320, kCVPixelFormatType_32BGRA, nil, &px)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            if let px { XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30))) }
        }
        input.markAsFinished()
        w.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await w.finishWriting()
        return name
    }

    private func sound(seconds: Int, channels: Int = 2, _ f: (Double) -> Double) throws -> String {
        let name = "audiofx-\(UUID().uuidString).caf"
        made.append(name)
        let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: AVAudioChannelCount(channels)))
        let file = try AVAudioFile(forWriting: Paths.mediaURL(name), settings: fmt.settings)
        let n = seconds * 48_000
        let buf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)))
        buf.frameLength = AVAudioFrameCount(n)
        let data = try XCTUnwrap(buf.floatChannelData)
        for i in 0..<n {
            let v = Float(f(Double(i) / 48_000))
            for c in 0..<channels { data[c][i] = v }
        }
        try file.write(from: buf)
        return name
    }

    /// What the preview plays, from the start (left channel, 48 kHz), once every sound is made.
    private func play(_ p: Project) async throws -> [Float] {
        await SpeechCleanup.shared.prepare(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, preview: true)
        return try await samples(b.composition, mix: b.audioMix)
    }

    private func samples(_ asset: AVAsset, mix: AVAudioMix?) async throws -> [Float] { try await sides(asset, mix: mix).l }

    /// Both sides.
    private func sides(_ asset: AVAsset, mix: AVAudioMix?) async throws -> (l: [Float], r: [Float]) {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        o.audioMix = mix
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [Float] = [], right: [Float] = []
        while let sb = o.copyNextSampleBuffer() {
            guard let block = sb.dataBuffer else { continue }
            let at = Int((sb.presentationTimeStamp.seconds * 48_000).rounded())
            if at > out.count {
                let gap = [Float](repeating: 0, count: at - out.count)
                out += gap; right += gap
            }
            var data = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            data.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: raw.baseAddress!)
            }
            for i in stride(from: 0, to: data.count, by: 2) { out.append(data[i]); right.append(data[i + 1]) }
        }
        return (out, right)
    }

    /// The loudness (RMS) between two seconds.
    private func level(_ x: [Float], _ a: Double, _ b: Double) -> Double {
        let from = min(Int(a * 48_000), x.count), to = min(Int(b * 48_000), x.count)
        guard to > from else { return 0 }
        var sum = 0.0
        for v in x[from..<to] { sum += Double(v) * Double(v) }
        return (sum / Double(to - from)).squareRoot()
    }
}
