import XCTest
@testable import Bombocut

/// A project that uses every saved type there is (each at least once), for tests about what survives a save.
enum FullProject {
    static func u(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    static func make() -> Project {
        var p = ParityFixtures.richProject()
        p.name = "Everything"
        p.backdrop = Backdrop(kind: .glow, blur: 0.3, zoom: 1.5, reach: 0.7)
        var c = p.clips[1]
        c.stabilization = Stabilization(strength: 0.4, path: [PathSample(t: 0, x: 0, y: 0), PathSample(t: 1, x: 0.1, y: 0.2)])
        c.stabilization?.motion = StabMotion(aspect: 16.0 / 9, t: [0, 0.5, 1], moves: [StabVec(), StabVec([0.1, 0.2]), StabVec()], sure: [1, 1, 1],
                                             cuts: [2], readout: [0, -0.01])
        c.stabilization?.steady = SteadySettings(way: .perspective, power: 0.9, calm: 0.4, maxZoom: 0.15, movingZoom: true, fixWobble: false)
        c.tracking = Tracking(samples: [TrackSample(t: 0, x: 0.5, y: 0.5, w: 0.2, h: 0.2), TrackSample(t: 1, x: 0.6, y: 0.5, w: 0.2, h: 0.2)])
        c.mask = {
            var m = SubjectMask(kind: .magic, blur: 0.4)
            m.picks = MaskPicks(anchor: 1, strokes: [MaskStroke(add: true, xy: [0.1, 0.2])], samples: [PickSample(t: 1, keep: [0.1, 0.1], drop: [])])
            m.magic = MagicTrack(id: "masks-1", file: "b.mov", prompt: "k", t0: 0, t1: 2, frames: 60)
            return m
        }()
        c.crop = {
            var r = CropRect()
            r.kind = .curve
            r.ellipse = CropEllipse()
            r.points = [CropPoint(x: 0, y: 0), CropPoint(x: 1, y: 0), CropPoint(x: 1, y: 1)]
            r.closed = true
            r.moreShapes = [CropShape(points: [CropPoint(x: 0.5, y: 0.5), CropPoint(x: 1, y: 0.5), CropPoint(x: 1, y: 1)], closed: true)]
            r.grow = 0.25
            return r
        }()
        c.spinTrigger = SpinTrigger(times: [1.5], seed: UInt64.max - 5)
        c.asset = "photos-1"
        c.speech = {
            var f = SpeechFX()
            f.denoise = 0.5
            f.autotune = AutotuneFX(key: MusicKey(tonic: 2, minor: true), found: MusicKey(tonic: 5, minor: false))
            return f
        }()
        c.transform.stretchX = 1.2
        c.effects[.shadows] = WheelPoint(x: 0.5, y: -0.25, light: 0.125)
        // each function's keyframes on their own (iOS 1.6 11)
        c.keyframes = [Keyframe(id: u(470), t: 3.5, .move(ClipTransform(x: 0.1))), Keyframe(id: u(471), t: 4, .crop(c.crop ?? CropRect()), ease: .linear),
                       Keyframe(id: u(472), t: 5, .adjust(AdjustLook(opacity: 0.4)), ease: .quad, easeDir: .in),
                       Keyframe(id: u(473), t: 6, .move(ClipTransform(x: 0.4, scale: 2)))]
        // every effect, each with its settings
        c.fxs = FXKind.allCases.map { ClipFX.remembered($0) }
        if let k = c.moreFX?.firstIndex(where: { $0.kind == .censor }) ?? nil {
            var s = c.moreFX![k].censorSettings
            s.target = CensorBox()
            s.areaTrack = CensorAreaTrack(file: "b.mov", t0: 0, t1: 1, anchor: 0, box: CensorBox(), samples: [TrackSample(t: 0, x: 0, y: 0, w: 1, h: 1)])
            s.faceTrack = CensorFaceTrack(file: "b.mov", t0: 0, t1: 1, faces: [[TrackSample(t: 0, x: 0, y: 0, w: 1, h: 1)]])
            s.eyeTrack = CensorEyeTrack(file: "b.mov", t0: 0, t1: 1, eyes: [[EyeSample(t: 0, lx: 0.4, ly: 0.4, rx: 0.6, ry: 0.4)]])
            c.moreFX![k].censor = s
        }
        // Audio FX: every effect, and one from a newer app
        c.audioFX = AudioFXKind.allCases.map { AudioFXItem($0) } + [Self.laterEffect]
        p.clips[1] = c
        // a clip per transition look
        for (n, kind) in CutStyleKind.allCases.enumerated() {
            var x = Clip(mediaFile: "cut\(n).mov", sourceDuration: 4)
            x.id = u(400 + n)
            x.cut = CutTransition(kind: .fade, duration: 0.5, handles: true, style: CutStyle.factory(kind), snap: 0.4, shutter: 90)
            p.clips.append(x)
        }
        // backwards, and a rendered Stack from before 1.4 with a clip inside
        var back = Clip(mediaFile: "forward.mov", sourceDuration: 5).reversing(to: "reversed-1.mov", length: 5)
        back.id = u(430)
        var inside = Clip(mediaFile: "inside.mov", sourceDuration: 5)
        inside.id = u(431)
        var old = Clip(mediaFile: "stacked.mov", sourceDuration: 5)
        old.id = u(432)
        old.stack = [inside]
        p.clips += [back, old]

        p.overlays[0].pin = {
            var pin = OverlayPin(media: "b.mov", ref: 1, samples: [PinSample(t: 1, x: 0.5, y: 0.5, a: 0, z: 0)], box: CGSize(width: 0.1, height: 0.1))
            pin.rotation = false
            return pin
        }()
        p.overlays[0].style.wordColors = [nil, .lime]
        p.overlays[0].style.shadowColor = .red
        p.overlays[0].style.activeColors = [.cyan]
        p.overlays[0].style.rules = .white
        // a text with an animation, a piece of a cut one (iOS 1.6 15)
        p.overlays[0].style.maxWords = 2
        p.overlays[0].style.motion = {
            var m = TextMotion(anim: .popWords)
            m.pace = 4.5
            m.lines = 2
            m.chars = 18
            return m
        }()
        p.overlays[0].textWords = {
            var w = TextWords()
            w.starts = [0, 0.4]
            w.length = 2.5
            w.big = [true, nil]
            w.offset = 0.5
            w.span = 4
            return w
        }()
        p.overlays[3].area = AdjustArea(shape: .rect)
        var sticker = Overlay(kind: .sticker("arrow", color: .pink), start: 1, duration: 2)
        sticker.id = u(440)
        sticker.track = 3
        p.overlays.append(sticker)

        if let v = p.overlays.firstIndex(where: { $0.kind.isVideo }) {
            p.overlays[v].speech = SpeechFX()
            p.overlays[v].speech?.autotune = AutotuneFX()
            p.overlays[v].audioFX = [AudioFXItem(.reverb)]
        }
        var song = AudioItem(file: "back.m4a", name: "Back", sourceDuration: 9, start: 1, duration: 3)
        song.id = u(450)
        song.reverse = AudioReverse(file: "front.m4a", sourceDuration: 9)
        song.robo = SongMap(id: "robo", title: "T", artist: "A", duration: 9, bpm: 120, firstBeat: 0, key: 1, minor: false,
                            sections: [.init(kind: .verse, startBar: 0, bars: 4)], accents: [.init(kind: .drop, bar: 2, strength: 1)], source: "estimate")
        song.audioFX = [AudioFXItem(.tape, amount: 0.3, second: 0.9)]
        p.audio.append(song)
        p.autoMix = AutoMixState(settings: AutoMixSettings(),
                                 sources: [AutoMixSource(id: u(10), isClip: true, name: "a", guessed: .dialogue, category: .dialogue, lufs: -20,
                                                         span: TimeSpan(start: 0, end: 2), speech: [TimeSpan(start: 0, end: 1)], before: 1)],
                                 ducks: [AutoMixDuck(audioID: u(100), spans: [TimeSpan(start: 0, end: 1)], depthDB: 10)])
        p.tempo = ProjectTempo(bpm: 128)
        p.exportRange = ExportRange(start: 1, end: 4)
        p.cloudPhotos = [ProjectFile.PhotosRef(file: "b.mov", cloud: "photos-1", size: 1000)]
        p.captionTracks[0].templateID = u(460)
        p.captionTracks[0].cuts = [0.65]
        return p
    }

    /// An effect on a sound this version doesn't know.
    static var laterEffect: AudioFXItem {
        var f = AudioFXItem(.echo, amount: 0.4, second: 0.6)
        f.name = "effect-from-1.9"
        return f
    }

    /// Every type a project is saved from, `extra` holders all (the test fails when one is missing in `make`).
    static let types: Set<String> = [
        "Project", "Backdrop", "Canvas", "Clip", "ClipTransform", "SpeedPoint", "Effects", "AdjustLook", "Keyframe", "AutoZoom", "Framing", "CropRect", "CropShape", "CropEllipse",
        "CropPoint", "LookFilter", "ChromaKey", "RGBA", "SpinTrigger", "SpeechFX", "AutotuneFX", "MusicKey", "AudioFXItem", "Stabilization", "StabMotion", "PathSample", "Tracking",
        "TrackSample", "SubjectMask", "MaskPicks", "MaskStroke", "PickSample", "MagicTrack", "ReverseOrigin", "AnimPair", "CutTransition", "CutStyle",
        "FlashCut", "ShakeCut", "LeakCut", "GlitchCut", "FlashMaskCut", "InvertCut", "SlideInCut", "ClipFX", "CameraShakeFX", "VHSFX", "DropShadowFX",
        "ContactShadowFX", "StopMotionFX", "SlowShutterFX", "CensorFX", "CensorBox", "CensorAreaTrack", "CensorFaceTrack", "CensorEyeTrack", "EyeSample",
        "LensBlurFX", "HeliosFX", "DadcamFX", "LowQualityFX", "GaussianBlurFX", "InvertColorFX", "WiggleFX", "PaperFX", "LensDistortionFX", "FisheyeFX", "ClipStack", "Overlay",
        "CaptionStyle", "TextMotion", "TextWords", "OverlayPin", "PinSample", "AdjustArea", "AudioItem", "AudioReverse", "SongMap", "Section", "Accent", "Guesses", "Captions",
        "CaptionCue", "CaptionWord", "AutoMixState", "AutoMixSettings", "AutoMixSource", "AutoMixDuck", "TimeSpan", "ProjectTempo", "ExportRange", "PhotosRef",
    ]
}
