import XCTest
import CoreImage
@testable import Bombocut

/// Writes shared/parity/*.json: inputs and the iPhone app's outputs of pure functions. The Android app's unit
/// tests load these files and must get the same results (strih/android-plan.md). The Parity workflow runs this
/// on the Mac and commits the files; any other test run writes them too (harmless, nothing commits them).
final class ParityFixtures: XCTestCase {
    /// The repo's shared/parity folder (the simulator can write to the Mac's file system).
    private var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/parity", isDirectory: true)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(value).write(to: folder.appendingPathComponent(name))
    }

    // MARK: Timing: SpeedCurve, Retime, Fade, Canvas, Fmt

    struct CurveCase: Codable { var pts: [SpeedPoint]; var us: [Double]; var values: [Double] }
    struct RetimeCase: Codable {
        var inPoint: Double, length: Double, curve: [SpeedPoint]?, speed: Double, factor: Double
        var segs: [[Double]]
        var outDuration: Double
        var locals: [Double], sources: [Double], speeds: [Double]
        var sourcePoints: [Double], localsAt: [Double]
    }
    struct FadeCase: Codable { var fadeIn: Double, fadeOut: Double, length: Double, fit: [Double], gains: [Double] }
    struct CanvasCase: Codable { var ratioW: Double, ratioH: Double, label: String, size1080: [Int], size720: [Int] }
    struct FmtCase: Codable { var value: Double, speed: String, time: String, duration: String, delta: String }
    struct Timing: Codable {
        var curves: [CurveCase]
        var retimes: [RetimeCase]
        var fades: [FadeCase]
        var canvases: [CanvasCase]
        var fmt: [FmtCase]
    }

    static let curves: [[SpeedPoint]] = [
        [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 1, v: 1)],
        [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 6), SpeedPoint(t: 1, v: 1)],
        [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.4, v: 1), SpeedPoint(t: 0.5, v: 0.25), SpeedPoint(t: 0.6, v: 1), SpeedPoint(t: 1, v: 1)],
        [SpeedPoint(t: 0, v: 0.1), SpeedPoint(t: 0.3, v: 15), SpeedPoint(t: 0.31, v: 0.05), SpeedPoint(t: 1, v: 4)],
        [SpeedPoint(t: 0, v: 2), SpeedPoint(t: 0.25, v: 3), SpeedPoint(t: 0.75, v: 0.5), SpeedPoint(t: 1, v: 0.5)],
        SpeedCurve.flat(2.5),
    ]

    func testWriteTiming() throws {
        let us = stride(from: 0.0, through: 1.0, by: 0.01).map { $0 } + [-0.1, 1.1, 0.305, 0.401]
        let curveCases = Self.curves.map { pts in CurveCase(pts: pts, us: us, values: us.map { SpeedCurve.value(pts, at: $0) }) }

        var retimes: [RetimeCase] = []
        let setups: [(Double, Double, [SpeedPoint]?, Double, Double)] =
            [(0, 5, nil, 1, 1), (2, 3.3, nil, 2.5, 1), (1, 10, nil, 0.25, 2), (0, 0, nil, 1, 1)]
            + Self.curves.flatMap { c in [(1.0, 6.0, c, 1.0, 1.0), (0.5, 0.7, c, 1.0, 1.0), (3.0, 25.0, c, 1.0, 1.5)] }
        for (inPoint, length, curve, speed, factor) in setups {
            let rt = Retime(inPoint: inPoint, length: length, curve: curve, speed: speed, factor: factor)
            let locals = stride(from: -0.1, through: rt.outDuration + 0.1, by: max(rt.outDuration / 37, 0.01)).map { $0 }
            let srcs = stride(from: inPoint - 0.1, through: inPoint + length + 0.1, by: max(length / 41, 0.01)).map { $0 }
            retimes.append(RetimeCase(inPoint: inPoint, length: length, curve: curve, speed: speed, factor: factor,
                                      segs: rt.segs.map { [$0.src0, $0.srcLen, $0.out0, $0.outLen] },
                                      outDuration: rt.outDuration,
                                      locals: locals, sources: locals.map { rt.source(atLocal: $0) },
                                      speeds: locals.map { rt.speed(atLocal: $0) },
                                      sourcePoints: srcs, localsAt: srcs.map { rt.local(atSource: $0) }))
        }

        var fades: [FadeCase] = []
        for (a, b, len) in [(0.0, 0.0, 3.0), (1, 2, 10), (4, 4, 5), (-1, 0.5, 2), (0.3, 0.2, 0), (6, 1, 20)] {
            let f = Fade.fit(a, b, length: len)
            let ts = stride(from: 0.0, through: len, by: max(len / 10, 0.1)).map { $0 }
            fades.append(FadeCase(fadeIn: a, fadeOut: b, length: len, fit: [f.in, f.out],
                                  gains: ts.map { Fade.gain($0, length: len, fades: f) }))
        }

        let shapes: [(Double, Double)] = [(9, 16), (16, 9), (1, 1), (4, 5), (2.39, 1), (21, 9), (3, 2), (1.85, 1), (5, 7)]
        let canvases = shapes.map { w, h -> CanvasCase in
            let c = Canvas(ratioW: w, ratioH: h)
            let a = c.size(shortSide: 1080), b = c.size(shortSide: 720)
            return CanvasCase(ratioW: w, ratioH: h, label: c.label, size1080: [Int(a.width), Int(a.height)],
                              size720: [Int(b.width), Int(b.height)])
        }

        let values: [Double] = [0, 0.05, 0.1, 0.25, 0.33, 0.5, 1, 1.25, 1.5, 2, 3.7, 9.99, 10, 12.4, 59.95, 60, 65.3, 125, 3600.5, -1.25]
        let fmt = values.map { v in FmtCase(value: v, speed: Fmt.speed(v), time: Fmt.time(v), duration: Fmt.duration(v), delta: Fmt.delta(v)) }

        try write(Timing(curves: curveCases, retimes: retimes, fades: fades, canvases: canvases, fmt: fmt), "timing.json")
    }

    // MARK: Hold frames: which drawing of an effect stands when

    /// `stopMotion`: its frames a second on the same clip (0: none), `lead`: the transition's handle before the clip.
    struct HoldCase: Codable { var hold: Int, stopMotion: Double, lead: Double, locals: [Double], drawings: [Int], phases: [Float] }

    func testWriteHolds() throws {
        var cases: [HoldCase] = []
        for hold in [0, 1, 3, 7, 12] {
            for rate in [0.0] + StopMotionFX.rates {
                for (lead, fps) in [(0.0, 30.0), (0.4, 24000.0 / 1001)] {
                    let steps = rate > 0 ? FrameSteps(fps: rate) : nil
                    let ts: [Double] = (0..<60).map { (n: Int) -> Double in
                        let t: Double = Double(n) / fps - lead
                        guard let steps else { return t }
                        return steps.held(t + lead) - lead
                    }
                    let w = WiggleFX(hold: hold)
                    cases.append(HoldCase(hold: hold, stopMotion: rate, lead: lead, locals: ts,
                                          drawings: ts.map { HoldFrames.index($0, hold: hold, steps: steps, lead: lead) },
                                          phases: ts.map { w.phase(at: $0, steps: steps, lead: lead) }))
                }
            }
        }
        try write(cases, "holds.json")
    }

    // MARK: Projects: decode, encode, timeline

    struct ProjectCase: Codable {
        var name: String
        var input: String          // JSON as stored (maybe an old format)
        var output: String         // what the iPhone app writes after reading it
        var duration: Double
        var clipStarts: [Double]
        var clipDurations: [Double]
        var overlayTracks: [Int]
        var clipIndexAt: [Double]   // probe times
        var clipIndex: [Int]        // -1: none
    }

    private static func u(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    /// A project with a bit of everything.
    static func richProject() -> Project {
        var p = Project(name: "Parita")
        p.id = u(1)
        p.created = Date(timeIntervalSinceReferenceDate: 785_000_000.25)
        p.modified = Date(timeIntervalSinceReferenceDate: 785_000_100.5)
        p.canvas = Canvas(ratioW: 9, ratioH: 16)
        var a = Clip(mediaFile: "a.mov", sourceDuration: 12)
        a.id = u(10); a.inPoint = 1; a.outPoint = 7; a.volume = 0.8; a.fill = true; a.aspect = 9.0 / 16
        a.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 4), SpeedPoint(t: 1, v: 1)]
        a.effects.exposure = 0.2; a.effects.curve = [0, 0.05, 0.5, 0.55, 1, 1]
        a.effects.math = 1   // Adjust from before iOS 1.6 (`math` 2 is in loggrade.json, Android doesn't write it yet)
        a.sharedKeyframes = [SharedKeyframe(id: u(11), t: 2, look: Look(), ease: .smooth),
                       SharedKeyframe(id: u(12), t: 5, look: Look(transform: ClipTransform(x: 0.1, y: -0.2, scale: 1.5, rotation: 0.3), opacity: 0.7, effects: Effects()), ease: .bezier, easeDir: .out)]
        a.fadeIn = 0.5
        a.speech = { var f = SpeechFX(); f.denoise = 0.7; f.restore = 0.5; return f }()
        // Audio FX (iOS 1.6), one of them from a newer app: Android keeps them
        a.audioFX = [AudioFXItem(.echo, amount: 0.6, second: 0.3), FullProject.laterEffect]
        var b = Clip(mediaFile: "b.mov", sourceDuration: 20)
        b.id = u(20); b.inPoint = 3; b.outPoint = 9; b.speed = 2
        b.cut = CutTransition(kind: .slideLeft, duration: 0.8, handles: true)
        b.motionBlurOn = true; b.motionBlur = 0.6
        b.crop = { var c = CropRect(); c.left = 0.1; c.flipX = true; return c }()
        b.autoZoom = AutoZoom()
        var c = Clip(mediaFile: "c.mov", sourceDuration: 4)
        c.id = u(30); c.cut = CutTransition(kind: .fade, duration: 1, handles: nil)
        c.filter = LookFilter(id: "bw", strength: 0.8)
        c.key = ChromaKey()
        c.anim = { var x = AnimPair(); x.outAnim = .fade; x.outDur = 0.6; return x }()
        var d = Clip(mediaFile: "d.mov", sourceDuration: 6)
        d.id = u(40)
        p.clips = [a, b, c, d]
        var st = ClipStack(clipIDs: [u(30), u(40)])
        st.id = u(50); st.speed = 1.5; st.opacity = 0.9
        p.stacks = [st]
        p.syncStackSpeeds()
        var t = Overlay(kind: .text("Ahoj světe"), start: 1, duration: 3)
        t.id = u(60); t.track = 0
        t.sharedKeyframes = [OverlayKey(id: u(61), t: 0, transform: ClipTransform(), opacity: 1),
                  OverlayKey(id: u(62), t: 2, transform: ClipTransform(x: 0.2, y: 0, scale: 2, rotation: 0), opacity: 0.5)].map(\.shared)
        var img = Overlay(kind: .image(file: "pic.png"), start: 0.5, duration: 2)
        img.id = u(70); img.track = 1; img.blend = .screen; img.aspect = 1.5
        var vid = Overlay(kind: .video(file: "v.mov", sourceDuration: 10, inPoint: 2), start: 2, duration: 4)
        vid.id = u(80); vid.track = 1; vid.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 1, v: 3)]; vid.curveIn = 1; vid.curveSpan = 8
        vid.speech = { var f = SpeechFX(); f.autotune = AutotuneFX(); return f }()
        vid.audioFX = [AudioFXItem(.phone)]
        var adj = Overlay(kind: .adjustment, start: 0, duration: 5)
        adj.id = u(90); adj.track = 2; adj.effects.saturation = -1; adj.effects.math = 1
        p.overlays = [t, img, vid, adj]
        var song = AudioItem(file: "song.m4a", name: "Song", sourceDuration: 180, start: 0, duration: 9)
        song.id = u(100); song.inPoint = 30; song.fadeOut = 2; song.beatsOn = true
        song.audioFX = [AudioFXItem(.reverb), AudioFXItem(.pitch, amount: 0.25)]
        p.audio = [song]
        let words = [CaptionWord(text: "Ahoj", start: 0.2, end: 0.6, confidence: 0.9), CaptionWord(text: "lidi", start: 0.7, end: 1.1)]
        p.captionTracks = [Captions(language: "cs", words: words,
                                    cues: [CaptionCue(id: u(110), start: 0.2, end: 1.1, text: "Ahoj lidi", words: words)],
                                    style: CaptionStyle(), templateID: nil)]
        p.background = [0.1, 0.2, 0.3]
        p.settleLooks()   // as after every edit in the app: the keyframes count like their clip
        return p
    }

    /// Old project JSON the app still has to open (keys from earlier versions).
    static let legacyJSON: [(String, String)] = [
        ("legacy-captions-and-lanes", """
        {"id":"00000000-0000-0000-0000-000000000201","name":"Old","created":700000000,"modified":700000001,
         "canvas":{"ratioW":16,"ratioH":9},
         "clips":[{"id":"00000000-0000-0000-0000-000000000202","mediaFile":"x.mov","sourceDuration":5,
                   "effects":{"exposure":0.1,"motionBlur":0.4,"curve":[0,0.3,0.5,0.7,1]},
                   "anim":{"inAnim":"none","outAnim":"fade","inDur":0.4,"outDur":0.5}},
                  {"id":"00000000-0000-0000-0000-000000000203","mediaFile":"y.mov","sourceDuration":3,"inPoint":1,
                   "anim":{"inAnim":"fade","outAnim":"none","inDur":0.7,"outDur":0.4},
                   "autoZoom":{"zoomIn":false,"amount":0.3,"focusX":0.2,"focusY":-0.1},
                   "speech":{"denoise":0,"enhance":true,"mixIntensity":0.6},
                   "mask":{"kind":"person","blur":0.5}}],
         "captions":{"language":"en","words":[],"cues":[],"style":{"size":0.05}},
         "overlays":[{"id":"00000000-0000-0000-0000-000000000204","kind":{"text":{"_0":"A"}},"start":0,"duration":2},
                     {"id":"00000000-0000-0000-0000-000000000205","kind":{"text":{"_0":"B"}},"start":1,"duration":2},
                     {"id":"00000000-0000-0000-0000-000000000206","kind":{"image":{"file":"p.png"}},"start":0,"duration":3}],
         "stacks":[{"id":"00000000-0000-0000-0000-000000000207","clipIDs":["00000000-0000-0000-0000-000000000202"],"speed":40}],
         "background":[1,1]}
        """),
        ("legacy-keyframe-blur", """
        {"id":"00000000-0000-0000-0000-000000000301","name":"Blur","created":700000000,"modified":700000001,
         "clips":[{"id":"00000000-0000-0000-0000-000000000302","mediaFile":"x.mov","sourceDuration":8,"outPoint":6,
                   "keyframes":[{"id":"00000000-0000-0000-0000-000000000303","t":1,"look":{"transform":{"x":0,"y":0,"scale":1,"rotation":0},"opacity":1,"effects":{"motionBlur":0.7}},"ease":"smooth"}]}],
         "audio":[{"id":"00000000-0000-0000-0000-000000000304","file":"s.m4a","name":"S","sourceDuration":10,"inPoint":0,"start":0,"duration":5,"speed":1,"volume":1}],
         "layerRows":true}
        """),
    ]

    func testWriteProjects() throws {
        var cases: [ProjectCase] = []
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        func add(_ name: String, input: String) throws {
            let p = try JSONDecoder().decode(Project.self, from: Data(input.utf8))
            let out = String(data: try enc.encode(p), encoding: .utf8)!
            let probes = stride(from: -0.5, through: p.duration + 0.5, by: 0.25).map { $0 }
            cases.append(ProjectCase(name: name, input: input, output: out, duration: p.duration, clipStarts: p.clipStarts,
                                     clipDurations: p.clips.map(\.duration), overlayTracks: p.overlays.map { $0.track ?? -1 },
                                     clipIndexAt: probes, clipIndex: probes.map { p.clipIndex(at: $0)?.index ?? -1 }))
        }
        let rich = String(data: try enc.encode(Self.richProject()), encoding: .utf8)!
        try add("rich", input: rich)
        for (name, json) in Self.legacyJSON { try add(name, input: json) }
        // keyframes of their own for each function (iOS 1.6 11): Android plays the shared ones and hands both lists back
        var groups = Self.richProject()
        groups.name = "Keyframes by function"
        let left = { var c = CropRect(); c.left = 0.2; return c }()
        groups.clips[1].keyframes = [Keyframe(id: Self.u(120), t: 3.5, .move(ClipTransform(x: 0.1))), Keyframe(id: Self.u(121), t: 4, .crop(CropRect())),
                                     Keyframe(id: Self.u(122), t: 4.5, .adjust(AdjustLook(opacity: 0.4)), ease: .quad, easeDir: .in),
                                     Keyframe(id: Self.u(123), t: 6, .move(ClipTransform(x: 0.4, scale: 2))), Keyframe(id: Self.u(124), t: 7, .crop(left)),
                                     Keyframe(id: Self.u(125), t: 8, .adjust(AdjustLook(opacity: 1)))]
        groups.overlays[1].keyframes = [Keyframe(id: Self.u(126), t: 0, .move(ClipTransform())), Keyframe(id: Self.u(127), t: 1, .adjust(AdjustLook(opacity: 0.5)))]
        groups.stacks[0].keyframes = [Keyframe(id: Self.u(128), t: 1, .crop(left))]
        try add("group-keyframes", input: String(data: try enc.encode(groups), encoding: .utf8)!)
        // everything 1.5 to 1.5.2 brought: effects, areas, 3D, cut styles, crops, masks (shared/projects)
        struct Input: Codable { var name: String, json: String }
        let newer = folder.deletingLastPathComponent().appendingPathComponent("projects/v152.json")
        for i in try JSONDecoder().decode([Input].self, from: Data(contentsOf: newer)) { try add(i.name, input: i.json) }
        try write(cases, "projects.json")
    }

    // MARK: Edits: split, delete, trim, move, speed (with captions, overlays and sounds following)

    struct EditCase: Codable { var name: String; var output: String }

    /// EditorModel.mutate without the UI: change, follow the footage, commit's tidy-up.
    @MainActor
    static func edited(_ p: Project, _ change: (inout Project) -> Void) -> Project {
        let before = p
        var q = p
        change(&q)
        q.follow(from: before)
        q.normalizeOverlays()
        q.cleanStacks()
        return q
    }

    @MainActor
    func testWriteEdits() throws {
        let rich = Self.richProject()
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        var cases: [EditCase] = []
        func add(_ name: String, _ change: (inout Project) -> Void) throws {
            let q = Self.edited(rich, change)
            cases.append(EditCase(name: name, output: String(data: try enc.encode(q), encoding: .utf8)!))
        }
        try add("split") { p in
            let c = p.clips[1]
            if let (a, b) = EditorModel.clipHalves(c, at: 6) {
                p.clips[1] = a
                p.clips.insert(b, at: 2)
                p.joinStack(b.id, with: c.id)
            }
        }
        try add("split-curve") { p in
            let c = p.clips[0]
            if let (a, b) = EditorModel.clipHalves(c, at: 3.5) {
                p.clips[0] = a
                p.clips.insert(b, at: 1)
            }
        }
        try add("delete") { p in p.clips.remove(at: 0) }
        try add("trim") { p in p.clips[2].outPoint = 3 }
        try add("move") { p in
            let c = p.clips.remove(at: 3)
            p.clips.insert(c, at: 0)
            p.leaveStackIfMovedAway(c.id)
        }
        try add("speed") { p in p.clips[1].speed = 1 }
        try write(cases, "edits.json")
    }

    // MARK: Empty places on the main track (iOS 1.6 05): Project.settleGaps

    /// `before` and the same project `edited` go in, `settled` and how far everything moved (`shift`) come out. A gap
    /// made on the way has a random id (compare those by their place).
    struct GapCase: Codable { var name: String, before: String, edited: String, settled: String, shift: Double }

    func testWriteGaps() throws {
        func id(_ n: Int) -> UUID { UUID(uuidString: "00000000-0000-0000-0000-0000000006" + String(format: "%02d", n))! }
        func text(_ n: Int, _ start: Double, _ length: Double) -> Overlay {
            var o = Overlay(kind: .text("T\(n)"), start: start, duration: length)
            o.id = id(n)
            return o
        }
        var p = Project(name: "gaps")
        p.id = id(0)
        p.created = Date(timeIntervalSinceReferenceDate: 800_000_000)
        p.modified = p.created
        p.clips = [1, 2].map { k in
            var c = Clip(mediaFile: "clip\(k).mov", sourceDuration: 5)
            c.id = id(10 + k)
            return c
        }
        p.clips[1].cut = CutTransition(kind: .fade, duration: 0.5)
        p.overlays = [text(1, 1, 2), text(2, 5, 1)]
        var song = AudioItem(file: "song.m4a", name: "Song", sourceDuration: 60, start: 1, duration: 40)
        song.id = id(20)
        p.audio = [song]
        var line = CaptionCue(start: 1, end: 2, text: "one two", words: [CaptionWord(text: "one", start: 1, end: 1.4), CaptionWord(text: "two", start: 1.5, end: 2)])
        line.id = id(30)
        p.captionTracks = [Captions(language: "en", words: line.words, cues: [line], style: CaptionTemplate.builtIns[0].style)]
        p.tempo = ProjectTempo(bpm: 120, offset: 0.25)
        p.exportRange = ExportRange(start: 2, end: 6)

        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        func json(_ p: Project) throws -> String { String(data: try enc.encode(p), encoding: .utf8)! }
        var cases: [GapCase] = []
        /// The edit made to the last result; its result is what the next one starts from.
        func step(_ name: String, follow: Bool = false, _ change: (inout Project) -> Void) throws {
            let before = p
            change(&p)
            if follow { p.follow(from: before) }
            let edited = p
            let shift = p.settleGaps(from: before)
            cases.append(GapCase(name: name, before: try json(before), edited: try json(edited), settled: try json(p), shift: shift))
        }
        func layer(_ n: Int, _ p: Project) -> Int { p.overlays.firstIndex { $0.id == id(n) }! }
        try step("a layer that hangs over by itself changes nothing", follow: true) { $0.clips[1].outPoint = 1.2 }
        try step("and neither does a longer clip", follow: true) { $0.clips[1].outPoint = 5 }
        try step("in front of the first clip") { $0.overlays[layer(1, $0)].start = -2 }
        try step("past the last clip") { $0.overlays[layer(2, $0)].start = 13 }
        try step("back over the empty place") { $0.overlays[layer(1, $0)].start = 0.5 }
        try step("further out again") { $0.overlays[layer(1, $0)].start = -1 }
        try step("a clip in front of the title", follow: true) { p in let c = p.clips.remove(at: 1); p.clips.insert(c, at: 0) }
        try step("the title goes") { $0.overlays.remove(at: layer(1, $0)) }
        try step("the end pulled in") { $0.overlays[layer(2, $0)].start = 9.8 }
        try step("past the end again") { $0.overlays[layer(2, $0)].start = 11 }
        try step("closed by hand") { p in p.closeGap(p.clips.last!.id) }
        try step("an adjustment layer past the end") { p in
            var o = Overlay(kind: .adjustment, start: 9, duration: 4)
            o.id = id(3)
            p.overlays.append(o)
        }
        try step("nothing but a title") { p in p.clips = []; p.overlays = []; p.audio = []; p.captionTracks = [] }
        try step("begun with a title") { $0.overlays = [text(4, 0, 3)] }
        try step("two titles") { $0.overlays.append(text(5, 3, 2)) }
        try step("the first one goes") { $0.overlays.removeFirst() }
        try step("and the other") { $0.overlays = [] }
        try write(cases, "gaps.json")
    }

    // MARK: Adjust colors: EffectsRenderer.color in the compositor's Core Image setup (working space Rec. 709)

    struct ColorCase: Codable { var name: String; var effects: Effects; var output: [[Int]] }
    struct ColorFixture: Codable { var input: [[Int]]; var cases: [ColorCase] }

    func testWriteColors() throws {
        let steps: [Int] = [0, 64, 128, 192, 255]
        var colors: [[Int]] = []
        for r in steps { for g in steps { for b in steps { colors.append([r, g, b]) } } }
        let n = colors.count
        let space = FrameCompositor.videoSpace
        let ctx = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])
        func render(_ e: Effects) -> [[Int]] {
            let bytes: [UInt8] = colors.flatMap { c -> [UInt8] in c.map { UInt8($0) } + [255] }
            let img = CIImage(bitmapData: Data(bytes), bytesPerRow: n * 4, size: CGSize(width: n, height: 1), format: .RGBA8, colorSpace: space)
            let out = EffectsRenderer.color(img, e)
            var buf = [UInt8](repeating: 0, count: n * 4)
            ctx.render(out, toBitmap: &buf, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: 1), format: .RGBA8, colorSpace: space)
            return (0..<n).map { [Int(buf[$0 * 4]), Int(buf[$0 * 4 + 1]), Int(buf[$0 * 4 + 2])] }
        }
        func fx(_ set: (inout Effects) -> Void) -> Effects { var e = Effects(); set(&e); e.math = 1; return e }
        let cases: [(String, Effects)] = [
            ("none", Effects()),
            ("exposure+0.5", fx { $0.exposure = 0.5 }), ("exposure-0.5", fx { $0.exposure = -0.5 }),
            ("contrast+0.6", fx { $0.contrast = 0.6 }), ("contrast-0.6", fx { $0.contrast = -0.6 }),
            ("saturation+0.7", fx { $0.saturation = 0.7 }), ("saturation-1", fx { $0.saturation = -1 }),
            ("temperature+0.6", fx { $0.temperature = 0.6 }), ("temperature-0.6", fx { $0.temperature = -0.6 }),
            ("tint+0.6", fx { $0.tint = 0.6 }), ("tint-0.6", fx { $0.tint = -0.6 }),
            ("shadows+0.8", fx { $0.shadows = 0.8 }), ("shadows-0.8", fx { $0.shadows = -0.8 }),
            ("highlights+0.8", fx { $0.highlights = 0.8 }), ("highlights-0.8", fx { $0.highlights = -0.8 }),
            ("combo", fx { $0.exposure = 0.2; $0.contrast = 0.3; $0.saturation = -0.4; $0.temperature = 0.3; $0.shadows = 0.4 }),
        ]
        try write(ColorFixture(input: colors, cases: cases.map { ColorCase(name: $0.0, effects: $0.1, output: render($0.1)) }), "colors.json")
    }

    // MARK: Color wheels (iOS 1.6): WheelMath, in sRGB

    struct WheelCase: Codable { var name: String; var wheels: [Double]; var output: [[Double]] }
    struct WheelFixture: Codable { var input: [[Double]]; var cases: [WheelCase] }

    func testWriteWheels() throws {
        func short(_ v: Double) -> Double { (v * 1_000_000).rounded() / 1_000_000 }
        let greys: [[Double]] = (0...14).map { i in [Double](repeating: Double(i) / 10, count: 3) }
        let input: [[Double]] = greys + [[0.8, 0.6, 0.5], [0.15, 0.7, 0.3], [0.1, 0.2, 0.7], [0.9, 0.3, 0.2]]
        var looks: [(String, [Double])] = [("none", Effects.flatWheels)]
        for w in ColorWheel.allCases {
            for (what, p) in [("red", WheelPoint(x: 1)), ("teal", WheelPoint(x: -0.75, y: -0.25)), ("darker", WheelPoint(light: -1)), ("brighter", WheelPoint(light: 0.5))] {
                var e = Effects()
                e[w] = p
                looks.append(("\(w) \(what)", e.wheels))
            }
        }
        looks.append(("all", [-0.5, -0.3, 0.2, 0.1, 0.4, -0.3, 0.6, 0.5, -0.4]))
        let cases: [WheelCase] = looks.map { name, wheels in
            var e = Effects()
            e.wheels = wheels
            let m = WheelMath(e)
            let out: [[Double]] = input.map { c in let v = m.value([c[0], c[1], c[2]]); return [short(v.x), short(v.y), short(v.z)] }
            return WheelCase(name: name, wheels: wheels, output: out)
        }
        try write(WheelFixture(input: input, cases: cases), "wheels.json")
    }

    // MARK: Adjust on log footage (iOS 1.6): LogMath, what the picture is before the LOG filter or LUT

    struct LogCurveCase: Codable { var curve: String; var lights: [Double]; var signals: [Double]; var backToLight: [Double] }
    /// `output`: nothing converts the picture, the whole Adjust is in it. `beforeFilter`: a LOG filter or a color LUT
    /// comes next, Saturation and HSL wait until after it and are counted like on ordinary footage (colors.json).
    struct LogGradeCase: Codable {
        var name: String, curve: String, effects: Effects
        var output: [[Double]], beforeFilter: [[Double]]
    }
    struct LogGradeFixture: Codable { var curves: [LogCurveCase]; var input: [[Double]]; var cases: [LogGradeCase] }

    func testWriteLogGrade() throws {
        /// Six decimals: the same on every machine.
        func short(_ v: Double) -> Double { (v * 1_000_000).rounded() / 1_000_000 }
        let lights: [Double] = [0, 0.001, 0.005, 0.01, 0.01125, 0.02, 0.045, 0.09, 0.18, 0.36, 0.9, 1.8, 4, 10]
        let curves = LogCurve.allCases.map { c in
            LogCurveCase(curve: c.rawValue, lights: lights, signals: lights.map { short(c.signal($0)) },
                         backToLight: lights.map { short(c.light(c.signal($0))) })
        }
        let greys: [[Double]] = (0...20).map { i in [Double](repeating: Double(i) / 20, count: 3) }
        let input: [[Double]] = greys + [[0.62, 0.35, 0.32], [0.35, 0.6, 0.33], [0.3, 0.38, 0.62], [0.9, 0.45, 0.4], [0.55, 0.47, 0.42]]
        func fx(_ set: (inout Effects) -> Void) -> Effects { var e = Effects(); set(&e); return e }
        let looks: [(String, Effects)] = [
            ("exposure+1", fx { $0.exposure = 1 }), ("exposure+0.5", fx { $0.exposure = 0.5 }),
            ("exposure-0.5", fx { $0.exposure = -0.5 }), ("exposure-1", fx { $0.exposure = -1 }),
            ("temperature+0.6", fx { $0.temperature = 0.6 }), ("temperature-1", fx { $0.temperature = -1 }),
            ("tint+0.6", fx { $0.tint = 0.6 }), ("tint-0.6", fx { $0.tint = -0.6 }),
            ("contrast+0.6", fx { $0.contrast = 0.6 }), ("contrast-0.6", fx { $0.contrast = -0.6 }),
            ("saturation+0.7", fx { $0.saturation = 0.7 }), ("saturation-1", fx { $0.saturation = -1 }),
            ("shadows+0.8", fx { $0.shadows = 0.8 }), ("shadows-0.8", fx { $0.shadows = -0.8 }),
            ("highlights+0.8", fx { $0.highlights = 0.8 }), ("highlights-0.8", fx { $0.highlights = -0.8 }),
            ("curves", fx { $0.curve = [0, 0.1, 0.2, 0.55, 0.8, 0.9]; $0.curveR = [0, 0.3, 0.5, 0.7, 1] }),
            ("combo", fx { $0.exposure = 0.6; $0.contrast = 0.3; $0.saturation = -0.4; $0.temperature = 0.3; $0.shadows = 0.4; $0.highlights = -0.7 }),
        ]
        var cases: [LogGradeCase] = []
        for curve in LogCurve.allCases {
            for (name, e) in looks {
                func run(_ e: Effects) -> [[Double]] {
                    let m = LogMath(e, curve)
                    return input.map { c in
                        let v = m.value(LogMath.RGB(c[0], c[1], c[2]))
                        return [short(v.x), short(v.y), short(v.z)]
                    }
                }
                cases.append(LogGradeCase(name: name, curve: curve.rawValue, effects: e, output: run(e),
                                          beforeFilter: run(e.halves(converted: true).before)))
            }
        }
        try write(LogGradeFixture(curves: curves, input: input, cases: cases), "loggrade.json")
    }

    // MARK: Captions: CaptionCutter (lines from timed words) and restyle after an edit

    struct CutCase: Codable {
        var name: String
        var words: [CaptionWord]
        var style: CaptionStyle
        var cuts: [Double]
        var cues: [CaptionCue]
    }
    struct RestyleCase: Codable { var name: String; var before: Captions; var lines: Int; var maxChars: Int; var after: Captions }
    struct CaptionFixture: Codable { var cuts: [CutCase]; var restyles: [RestyleCase]; var wraps: [[String]] }

    /// Words of a few sentences with speech-like timing: longer words take longer, a pause after a full stop.
    private func timed(_ text: String, from t0: Double = 0.2) -> [CaptionWord] {
        var t = t0
        var out: [CaptionWord] = []
        for part in text.split(separator: " ") {
            let w: String = String(part)
            let d = 0.12 + 0.045 * Double(w.count)
            out.append(CaptionWord(text: w, start: t, end: t + d))
            let last: Character = w.last ?? " "
            t += d + (".?!".contains(last) ? 0.9 : last == "," ? 0.25 : 0.04)
        }
        return out
    }

    func testWriteCaptions() throws {
        let texts = [
            "Ahoj lidi, dneska jedeme do skateparku a ukážu vám nový trik. Je to backflip, který jsem trénoval celé léto.",
            "Tak jsme tady. Počasí vypadá dobře, ale vítr je trochu silnější, než jsem čekal, takže uvidíme.",
            "So this is the spot where we filmed the whole part. It took us three weeks, but it was worth it, and the crew was amazing.",
            "Já si myslím že to je v pohodě a že to zvládneme s klukama za dvě hodiny.",
            "Rychlost 2.5 krát je fakt hodně… Co myslíš? Zkusíme to znovu!",
        ]
        var cases: [CutCase] = []
        for (i, text) in texts.enumerated() {
            let words = timed(text)
            for lines in [1, 2] {
                for maxChars in [16, 26, 42] {
                    for natural in [true, false] {
                        for punct in [false, true] {
                            var st = CaptionStyle()
                            st.lines = lines; st.maxChars = maxChars; st.naturalBreaks = natural; st.punctuation = punct
                            let name = "t\(i) l\(lines) c\(maxChars) \(natural ? "nat" : "greedy") \(punct ? "punct" : "nopunct")"
                            cases.append(CutCase(name: name, words: words, style: st, cuts: [],
                                                 cues: CaptionCutter.cues(from: words, style: st)))
                        }
                    }
                }
            }
            // your own split in the middle of the text
            var st = CaptionStyle()
            let mid = words[words.count / 2]
            cases.append(CutCase(name: "t\(i) cut", words: words, style: st, cuts: [mid.start - 0.01],
                                 cues: CaptionCutter.cues(from: words, style: st, cuts: [mid.start - 0.01])))
            st.lines = 1
            cases.append(CutCase(name: "t\(i) cut l1", words: words, style: st, cuts: [mid.start - 0.01],
                                 cues: CaptionCutter.cues(from: words, style: st, cuts: [mid.start - 0.01])))
        }
        // an edited line survives a new cut (absorbEdits), then the lines are cut again
        var restyles: [RestyleCase] = []
        for (i, text) in texts.prefix(3).enumerated() {
            var caps = Captions(language: "cs", words: timed(text), cues: [], style: CaptionStyle())
            caps.cues = CaptionCutter.cues(from: caps.words, style: caps.style)
            caps.cues[0].setText("Upravený první řádek")
            let before = caps
            caps.restyle { $0.lines = 1; $0.maxChars = 20 }
            restyles.append(RestyleCase(name: "edit t\(i)", before: before, lines: 1, maxChars: 20, after: caps))
        }
        var wraps: [[String]] = []
        for text in texts {
            for (mc, l) in [(16, 2), (26, 2), (20, 3), (12, 1)] {
                wraps.append([text, "\(mc)", "\(l)", CaptionCutter.wrap(text, maxChars: mc, lines: l)])
            }
        }
        try write(CaptionFixture(cuts: cases, restyles: restyles, wraps: wraps), "captions.json")
    }

    // MARK: Remove silence: threshold, quiet stretches, cuts, the clip in pieces

    struct QuietCase: Codable { var levels: [Float]; var auto: Double; var minSilence: Double; var quiet: [[Double]]; var length: Double; var cuts: [[Double]] }
    struct PiecesCase: Codable { var clipIndex: Int; var cuts: [[Double]]; var fade: Double; var pieces: [Clip]? }
    struct SilenceFixture: Codable { var quiet: [QuietCase]; var pieces: [PiecesCase] }

    @MainActor func testWriteSilence() throws {
        // talking (-18...-24 dB) with pauses (-52 dB), a click inside one pause and a quiet start and end
        func talk(_ secs: Double, _ db: Float) -> [Float] { (0..<Int(secs * 100)).map { db + Float($0 % 7) - 3 } }
        func pause(_ secs: Double) -> [Float] { (0..<Int(secs * 100)).map { _ in -52 } }
        let tracks: [[Float]] = [
            pause(0.8) + talk(2.3, -20) + pause(0.7) + talk(1.1, -22) + pause(0.3) + talk(1.5, -19) + pause(1.2),
            talk(1.0, -24) + pause(0.4) + [-15, -15, -15, -15] + pause(0.5) + talk(2.0, -21) + pause(0.6),
            pause(0.2) + talk(3.0, -30) + pause(2.0) + talk(0.5, -30),
        ]
        var quiet: [QuietCase] = []
        for lv in tracks {
            let auto = Silence.autoThreshold(lv)
            for minS in [0.3, 0.5, 1.0] {
                let q = Silence.quiet(lv, threshold: auto, minSilence: minS)
                let length = Double(lv.count) / Silence.rate
                let c = Silence.cuts(q, length: length, settings: Silence.Settings())
                quiet.append(QuietCase(levels: lv, auto: auto, minSilence: minS, quiet: q.map { [$0.lowerBound, $0.upperBound] },
                                       length: length, cuts: c.map { [$0.lowerBound, $0.upperBound] }))
            }
        }
        let rich = Self.richProject()
        var pieces: [PiecesCase] = []
        for (i, c) in rich.clips.enumerated() {
            let len = c.outPoint - c.inPoint
            let sets: [[ClosedRange<Double>]] = [
                [0...min(0.4, len * 0.2)],
                [len * 0.3...len * 0.45, len * 0.6...len * 0.7],
                [len * 0.8...len],
            ]
            for cuts in sets {
                pieces.append(PiecesCase(clipIndex: i, cuts: cuts.map { [$0.lowerBound, $0.upperBound] }, fade: 0.03,
                                         pieces: Silence.pieces(c, cutting: cuts, fade: 0.03)))
            }
        }
        try write(SilenceFixture(quiet: quiet, pieces: pieces), "silence.json")
    }

    // MARK: Beats: the same synthetic drum loop on both sides (kick on the beat, a hat between), beats and tempo

    struct BeatCase: Codable { var bpm: Double; var offset: Double; var seconds: Double; var tempo: Double?; var beats: [Double] }

    /// A kick on every beat and a hat between them; the hat's noise from a plain LCG so Kotlin makes the same.
    static func drumLoop(bpm: Double, offset: Double, seconds: Double) -> [Float] {
        let sr = BeatDetector.sampleRate
        let n = Int(seconds * sr)
        let period = 60 / bpm
        var state: UInt64 = 12345
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sr
            state = (state * 1103515245 + 12345) & 0x7fffffff
            let noise = Double(state) / 2147483648.0 * 2 - 1
            var v = 0.0
            if t >= offset {
                let k = ((t - offset) / period).rounded(.down)
                let dt = t - offset - k * period
                v += sin(2 * .pi * 55 * dt) * exp(-dt * 25)
                let dh = dt - period / 2
                if dh >= 0 && dh < 0.03 { v += noise * exp(-dh * 150) * 0.3 }
            }
            out[i] = Float(v * 0.8)
        }
        return out
    }

    func testWriteBeats() throws {
        var cases: [BeatCase] = []
        for (bpm, offset, seconds) in [(120.0, 0.3, 10.0), (128.0, 0.1, 10.0), (90.0, 0.5, 12.0), (140.0, 0.2, 8.0)] {
            let x = Self.drumLoop(bpm: bpm, offset: offset, seconds: seconds)
            cases.append(BeatCase(bpm: bpm, offset: offset, seconds: seconds, tempo: BeatDetector.tempo(x), beats: BeatDetector.beats(x)))
        }
        try write(cases, "beats.json")
    }

    // MARK: Transitions: Inverted Frame window and Subject Slide In poses (1.4, TRANS-08 and 09)

    struct InvertCase: Codable { var settings: InvertCut; var length: Double; var window: [Double]; var locals: [Double]
                                 var into: [Bool]; var negative: [Double] }
    struct SlideCase: Codable { var settings: SlideInCut; var ps: [Double]; var dx: [Double]; var dy: [Double]; var fill: [Double] }
    struct TransitionFixture: Codable { var minNegativeSeconds: Double; var inverts: [InvertCase]; var slides: [SlideCase] }

    func testWriteTransitions() throws {
        var inverts: [InvertCase] = []
        for (hold, soft, length) in [(0.5, 0.2, 1.0), (0.15, 0.0, 0.3), (1.0, 1.0, 0.8), (0.3, 0.5, 0.05)] {
            var t = InvertCut()
            t.hold = hold
            t.soft = soft
            let w = t.window(length: length)
            let locals = (0...40).map { Double($0) / 40 * length }
            let ph = locals.map { t.phase($0, length: length) }
            inverts.append(InvertCase(settings: t, length: length, window: [w.start, w.end], locals: locals,
                                      into: ph.map(\.into), negative: ph.map(\.negative)))
        }
        var slides: [SlideCase] = []
        for (edge, slide, snap) in [(SlideEdge.right, 0.6, 0.65), (.left, 0.3, 0.0), (.top, 0.9, 1.0), (.bottom, 0.5, 0.4)] {
            var s = SlideInCut()
            s.from = edge
            s.slide = slide
            s.snap = snap
            let ps = (0...40).map { Double($0) / 40 }
            let poses = ps.map { s.pose($0) }
            slides.append(SlideCase(settings: s, ps: ps, dx: poses.map(\.dx), dy: poses.map(\.dy), fill: poses.map(\.fill)))
        }
        try write(TransitionFixture(minNegativeSeconds: InvertCut.minSeconds, inverts: inverts, slides: slides), "transitions.json")
    }

    // MARK: Stabilizer (iOS 1.6 01): the math, the saved record, the paths of every mode, the warp, the measuring

    struct StabMathCase: Codable { var aspect: Double, lens: Double, strengths: [Double], move: [Double], back: [Double], size: Double, points: [Double] }
    struct StabWarpCase: Codable { var t: Double, forward: [Double], terms: [[Double]], lx: Double, ly: Double, places: [Double], source: [Double], target: [Double], plain: [Double] }
    struct StabCurveCase: Codable {
        var name: String, motion: Int, way: String, power: Double, calm: Double, maxZoom: Double, movingZoom: Bool, fixWobble: Bool
        var picked: String, lens: Double, camera: Double, zoom: Double, pressed: Double
        /// Every fifth frame: its eight strengths and its zoom.
        var c: [[Double]], zooms: [Double]
        var warps: [StabWarpCase]
    }
    struct StabMotionCase: Codable { var record: StabMotion, t: [Double], first: [[Double]], sure: [Double], path: [PathSample], repeated: [Bool] }
    struct StabPathCase: Codable { var moved: [Double], dt: Double, loose: [Double], tension: [Double], stiffness: [Double], g: [Double], h: [Double], rows: Int, x: [Double] }
    /// Pictures made by `stabPicture`, `w` x `h`, moved by `moves`; what was measured (compare loosely: 0.002).
    struct StabMeasureCase: Codable { var w: Int, h: Int, moves: [[Double]], measured: [[Double]], sure: [Double] }
    struct StabFixture: Codable {
        var math: [StabMathCase], motions: [StabMotionCase], paths: [StabPathCase], curves: [StabCurveCase]
        var shownIn: [Double], shown: [Double], measure: StabMeasureCase
    }

    /// Eight strengths of a hand-held camera at t seconds: a slow move and a tremble.
    private func stabCamera(_ t: Double, pan: Double, shake: Double) -> StabVec {
        var v = StabVec()
        for j in 0..<8 {
            let a: Double = (j < 3 ? 0.011 : 0.0014) * shake
            for k in 0..<3 {
                // (in small typed steps for the older compiler on GitHub)
                let often: Double = 1.3 + 1.7 * Double(k) + 0.13 * Double(j)
                let turn: Double = 2 * Double.pi * often * t + Double(j * 3 + k)
                v[j] += a / Double(k + 1) * sin(turn)
            }
        }
        v[0] += pan * t
        return v
    }

    /// The scene the measuring looks at: brightness (0...1) at a place, in picture heights from the middle, Y up.
    private func stabPicture(_ x: Double, _ y: Double) -> Double {
        var v = 0.5
        let waves: [(Double, Double, Double)] = [(7.0, 3.0, 0.4), (-4.0, 9.0, 1.1), (15.0, -6.0, 2.0), (11.0, 17.0, 0.2), (-23.0, 12.0, 2.6), (19.0, 29.0, 1.7)]
        let bent: Double = sin(2.3 * x - 1.7 * y) * 1.5
        for (k, (fx, fy, p)) in waves.enumerated() {
            let turn: Double = fx * x + fy * y + p + bent
            let strong: Double = 0.16 / (1 + Double(k) * 0.35)
            v += strong * sin(turn)
        }
        return min(max(v, 0), 1)
    }

    func testWriteStabilizer() throws {
        func list(_ v: StabVec) -> [Double] { v.array }
        // when `n` frames are, at `fps` (sums in small steps with their types: GitHub's older compiler gives up on longer ones)
        func when(_ n: Int, _ fps: Double) -> [Double] {
            var t: [Double] = []
            for i in 0..<n { t.append(Double(i) / fps) }
            return t
        }
        // what moved from one frame to the next
        func moves(_ at: [StabVec], cuts: [Int] = []) -> [StabVec] {
            var out = [StabVec](repeating: StabVec(), count: at.count)
            for i in 1..<at.count where !cuts.contains(i) { out[i] = at[i].minus(at[i - 1]) }
            return out
        }
        var math: [StabMathCase] = []
        let aspects: [Double] = [16.0 / 9, 9.0 / 16, 1.0]
        for aspect in aspects {
            for lens in [0.0, 0.6] {
                for q in [0.3, 1.7] {
                    let b = StabBasis(aspect: aspect, lens: lens), v = stabCamera(q, pan: 0.05, shake: 4), m = b.move(v)
                    let p = m.apply(0.4, 0.3), r = m.apply(-0.2, -0.45)
                    math.append(StabMathCase(aspect: aspect, lens: lens, strengths: list(v), move: m.values, back: list(b.strengths(ofMove: m)),
                                             size: m.size, points: [p.x, p.y, r.x, r.y]))
                }
            }
        }

        // the footage: a hand-held pan with wobbling lines, a camera that stood (a cut in it), 24 frames shown as 30
        func shot(_ n: Int, fps: Double, aspect: Double, pan: Double, shake: Double, readout: [Double], cuts: [Int] = [], unsure: Range<Int>? = nil,
                  shown: (Int) -> Int = { $0 }) -> StabMotion {
            var at: [StabVec] = [], sure: [Double] = []
            for i in 0..<n {
                let t: Double = Double(shown(i)) / fps
                at.append(stabCamera(t, pan: pan, shake: shake))
                sure.append(unsure?.contains(i) == true ? 0.2 : 0.95)
            }
            return StabMotion(aspect: aspect, t: when(n, fps), moves: moves(at, cuts: cuts), sure: sure, cuts: cuts, readout: readout)
        }
        let motions = [shot(90, fps: 30, aspect: 16.0 / 9, pan: 0.12, shake: 1, readout: [0, -0.015], unsure: 40..<44),
                       shot(80, fps: 25, aspect: 9.0 / 16, pan: 0, shake: 0.35, readout: [0, 0], cuts: [45]),
                       shot(90, fps: 30, aspect: 16.0 / 9, pan: 0.1, shake: 1, readout: [0, 0], shown: { $0 * 4 / 5 })]
        let motionCases = try motions.map { m -> StabMotionCase in
            let f = try XCTUnwrap(m.frames)
            return StabMotionCase(record: m, t: f.t, first: f.moves.prefix(12).map(list), sure: f.sure, path: m.plainPath(),
                                  repeated: StabMotion.repeated(f.moves, m.shots(f.t.count)))
        }

        var paths: [StabPathCase] = []
        for half in [1.0, 0.012] {
            let n = 60, walk = moves(when(n, 30).map { (t: Double) -> StabVec in stabCamera(t, pan: 0.1, shake: 1) })
            var moved: [Double] = []
            for v in walk { moved.append(v[0]); moved.append(v[1]) }
            var lim = SteadyLimits(frames: n, rows: 4, d: 2)
            for i in 0..<n {
                let sides: [[Double]] = [[1, 0], [-1, 0], [0, 1], [0, -1]]
                for (r, g) in sides.enumerated() {
                    let row: Int = i * 4 + r
                    lim.g[row * 2] = g[0]
                    lim.g[row * 2 + 1] = g[1]
                    lim.h[row] = half
                }
            }
            let w = SteadyPath.Weights(loose: [1, 1], tension: [0.4, 0.4], stiffness: [2, 2])
            paths.append(StabPathCase(moved: moved, dt: 1.0 / 30, loose: w.loose, tension: w.tension, stiffness: w.stiffness, g: lim.g, h: lim.h, rows: 4,
                                      x: SteadyPath.solve(moved: moved, d: 2, dt: 1.0 / 30, weights: w, limits: lim)))
        }

        var curves: [StabCurveCase] = []
        func add(_ name: String, _ k: Int, _ set: SteadySettings) throws {
            let c = try XCTUnwrap(motions[k].curve(set)), size = CGSize(width: 1920, height: 1920 / motions[k].aspect)
            let picks = Array(stride(from: 0, to: c.t.count, by: 5)), places: [(Double, Double)] = [(0, 0), (0.25, 0.4), (-0.27, -0.3)]
            let late: Double = c.t[33] + 0.01
            let warps = [c.t[7], late].map { (t: Double) -> StabWarpCase in
                let w = c.warp(at: t), a = w.plain(size)
                var at: [Double] = [], source: [Double] = [], target: [Double] = []
                for (x, y) in places {
                    let s = w.source(x, y), g = w.target(x, y)
                    at += [x, y]
                    source += [s.x, s.y]
                    target += [g.x, g.y]
                }
                let plain: [CGFloat] = [a.a, a.b, a.c, a.d, a.tx, a.ty]
                return StabWarpCase(t: t, forward: w.forward.values, terms: w.terms.map(\.values), lx: w.lx, ly: w.ly, places: at,
                                    source: source, target: target, plain: plain.map { Double($0) })
            }
            let strengths: [[Double]] = picks.map { (i: Int) -> [Double] in list(c.frames[i].c) }
            let zooms: [Double] = picks.map { (i: Int) -> Double in c.frames[i].zoom }
            curves.append(StabCurveCase(name: name, motion: k, way: set.way.rawValue, power: set.power, calm: set.calm, maxZoom: set.maxZoom,
                                        movingZoom: set.movingZoom, fixWobble: set.fixWobble, picked: c.way.rawValue, lens: c.lens, camera: c.camera,
                                        zoom: c.zoom, pressed: c.pressed, c: strengths, zooms: zooms, warps: warps))
        }
        try add("as it comes", 0, SteadySettings())
        for way in [StabWay.perspective, .flat, .shift, .tripod] { try add(way.rawValue, 0, SteadySettings(way: way)) }
        try add("the calmest", 0, SteadySettings(way: .perspective, calm: 1))
        try add("half of it, zoom that moves, no lines", 0, SteadySettings(way: .perspective, power: 0.5, calm: 0.2, movingZoom: true, fixWobble: false))
        try add("little room", 0, SteadySettings(way: .perspective, maxZoom: 0.03))
        try add("stood, with a cut", 1, SteadySettings())
        try add("24 in 30", 2, SteadySettings())

        let shownIn: [Double] = [0, 1.0 / 30, 0.5, 1.8666666, 2.0666667, 7.4, 1001.0 / 24000 * 31, 1001.0 / 60000 * 77]

        let w = 320, h = 180, b = StabBasis(aspect: 16.0 / 9), measure = SteadyMeasure(w: w, h: h)
        let at = when(14, 30).map { (t: Double) -> StabVec in stabCamera(t, pan: 0.1, shake: 0.8) }
        let steps = moves(at)
        var place = Mat3.identity
        for i in at.indices {
            if i > 0 { place = b.move(steps[i]).times(place) }
            let back = place.inverse
            measure.add(Double(i) / 30) { out in
                for y in 0..<h { for x in 0..<w {
                    let px: Double = (Double(x) + 0.5 - Double(w) / 2) / Double(h)
                    let py: Double = (Double(h) / 2 - Double(y) - 0.5) / Double(h)
                    let p = back.apply(px, py)
                    out[y * w + x] = Float((stabPicture(p.x, p.y) * 255).rounded())
                } }
            }
        }
        let got = try XCTUnwrap(measure.finish(lines: false).frames)
        for i in 1..<at.count { XCTAssertLessThan(got.moves[i].minus(steps[i]).size, 0.002, "frame \(i)") }
        try write(StabFixture(math: math, motions: motionCases, paths: paths, curves: curves, shownIn: shownIn, shown: shownIn.map { StabCurve.shown($0) },
                              measure: StabMeasureCase(w: w, h: h, moves: steps.map(list),
                                                       measured: got.moves.map(list), sure: got.sure)), "stabilizer.json")
    }
}
