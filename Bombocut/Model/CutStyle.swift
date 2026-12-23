import Foundation

// Transition looks (1.4, TRANS in docs/1.4-backlog.md): Flash, Camera Shake, Film Light Leak and Glitch Flash.
// They sit on a cut as `CutTransition.style`, next to the plain kinds (crossfade, slides, zooms...). The cut's
// `kind` stays a crossfade underneath, so an app that doesn't know the style (Android for now, older versions)
// still plays a normal transition. Like effects, each one remembers the settings it was last used with (app-wide)
// and starts with them next time; Reset goes back to the factory ones.

enum CutStyleKind: String, Codable, CaseIterable, Identifiable {
    case flash, shake, lightLeak, glitch, flashMask, invertFrame
    /// Subject Slide In, one per direction the subject moves (1.4.1, Krystof 2026-12-10: four tiles instead of one
    /// with a "Comes from" setting). Up comes in from the bottom edge, Left from the right edge.
    case subjectSlideUp, subjectSlideDown, subjectSlideLeft, subjectSlideRight

    var id: String { rawValue }

    /// The one Subject Slide In of 1.4 (its direction was a setting). `CutStyle` turns it into the matching one.
    static let legacySubjectSlide = "subjectSlide"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let k = Self(rawValue: raw) {
            self = k
        } else if raw == Self.legacySubjectSlide {
            // its own default came in from the right (`CutStyle` reads the saved edge)
            self = .subjectSlideLeft
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown transition look \(raw)"))
        }
    }

    /// A Subject Slide In: the edge its subject comes in from. Nil for the other looks.
    var slideEdge: SlideEdge? {
        switch self {
        case .subjectSlideUp: return .bottom
        case .subjectSlideDown: return .top
        case .subjectSlideLeft: return .right
        case .subjectSlideRight: return .left
        default: return nil
        }
    }

    /// Cuts the subject out of the clip coming in (Flash Mask, Subject Slide In).
    var needsMask: Bool { self == .flashMask || slideEdge != nil }

    /// The Subject Slide In whose subject comes in from `edge`.
    static func subjectSlide(from edge: SlideEdge) -> CutStyleKind {
        switch edge {
        case .bottom: return .subjectSlideUp
        case .top: return .subjectSlideDown
        case .right: return .subjectSlideLeft
        case .left: return .subjectSlideRight
        }
    }

    var title: String {
        switch self {
        case .flash: return "Flash"
        case .shake: return "Shake"
        case .lightLeak: return "Light Leak"
        case .glitch: return "Glitch"
        case .flashMask: return "Flash Mask"
        case .invertFrame: return "Inverted Frame"
        case .subjectSlideUp: return "Subject Slide Up"
        case .subjectSlideDown: return "Subject Slide Down"
        case .subjectSlideLeft: return "Subject Slide Left"
        case .subjectSlideRight: return "Subject Slide Right"
        }
    }

    var icon: String {
        switch self {
        case .flash: return "bolt.fill"
        case .shake: return "iphone.gen3.radiowaves.left.and.right"
        case .lightLeak: return "sun.max.fill"
        case .glitch: return "square.grid.3x3.middle.filled"
        case .flashMask: return "person.fill"
        case .invertFrame: return "circle.lefthalf.filled"
        case .subjectSlideUp: return "arrow.up"
        case .subjectSlideDown: return "arrow.down"
        case .subjectSlideLeft: return "arrow.left"
        case .subjectSlideRight: return "arrow.right"
        }
    }
}

/// TRANS-01: a quick flash to a bright color right at the cut.
struct FlashCut: Codable, Hashable {
    var extra = Extra()
    var color = RGBA.white
    var intensity = 0.9      // 0...1 how far it goes to the color
    var glow = 0.5           // 0...1 bloom around the bright parts as it flashes
    var peak = 0.5           // 0...1 where in the transition it is brightest (and the clips switch)

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = FlashCut()
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? base.color
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        glow = (try? c.decodeIfPresent(Double.self, forKey: .glow)) ?? base.glow
        peak = (try? c.decodeIfPresent(Double.self, forKey: .peak)) ?? base.peak
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// TRANS-02: the picture shakes hard around the cut, peaking at it and settling after.
struct ShakeCut: Codable, Hashable {
    var extra = Extra()
    var intensity = 0.6      // 0...1 how far it moves
    var frequency = 0.5      // 0...1 how fast
    var rotation = 0.4       // 0...1 how much it tilts
    var shutter = 180.0      // motion blur, shutter angle in degrees
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = ShakeCut()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        frequency = (try? c.decodeIfPresent(Double.self, forKey: .frequency)) ?? base.frequency
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? base.rotation
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// The light colors of a light leak.
enum LeakPalette: String, Codable, CaseIterable {
    case warm, red, gold, pink

    var title: String {
        switch self {
        case .warm: return "Warm"
        case .red: return "Red"
        case .gold: return "Gold"
        case .pink: return "Pink"
        }
    }

    /// The leaks take turns through these (linear-ish RGB, bright).
    var colors: [RGBA] {
        switch self {
        case .warm: return [RGBA(r: 1, g: 0.45, b: 0.08), RGBA(r: 1, g: 0.2, b: 0.05), RGBA(r: 1, g: 0.78, b: 0.25)]
        case .red: return [RGBA(r: 1, g: 0.12, b: 0.05), RGBA(r: 0.9, g: 0.05, b: 0.15), RGBA(r: 1, g: 0.4, b: 0.1)]
        case .gold: return [RGBA(r: 1, g: 0.75, b: 0.2), RGBA(r: 1, g: 0.9, b: 0.45), RGBA(r: 1, g: 0.55, b: 0.1)]
        case .pink: return [RGBA(r: 1, g: 0.3, b: 0.5), RGBA(r: 1, g: 0.55, b: 0.3), RGBA(r: 0.85, g: 0.25, b: 0.8)]
        }
    }
}

/// TRANS-03: film stock light leaks, blurred patches of warm light racing across the frame; the cut hides
/// under the brightest moment.
struct LeakCut: Codable, Hashable {
    var extra = Extra()
    var intensity = 0.8      // 0...1
    var speed = 0.6          // 0...1 how fast the light crosses
    var count = 3            // 1...6 patches of light
    var palette = LeakPalette.warm
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = LeakCut()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? base.speed
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? base.count
        palette = (try? c.decodeIfPresent(LeakPalette.self, forKey: .palette)) ?? base.palette
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// TRANS-04: the clip going out breaks into blocks of solid color that scramble, then they rebuild into the
/// clip coming in.
struct GlitchCut: Codable, Hashable {
    var extra = Extra()
    var blockSize = 0.4      // 0...1 small to big blocks
    var randomness = 0.6     // 0...1 how far the blocks jump
    var rgbSplit = 0.5       // 0...1 red and blue pulled apart
    var flash = true         // a white flash at the switch
    var seed = 1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = GlitchCut()
        blockSize = (try? c.decodeIfPresent(Double.self, forKey: .blockSize)) ?? base.blockSize
        randomness = (try? c.decodeIfPresent(Double.self, forKey: .randomness)) ?? base.randomness
        rgbSplit = (try? c.decodeIfPresent(Double.self, forKey: .rgbSplit)) ?? base.rgbSplit
        flash = (try? c.decodeIfPresent(Bool.self, forKey: .flash)) ?? base.flash
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// TRANS-05: the person (or main subject) of the clip coming in, frozen as it is when the transition starts, lights
/// up as a glowing silhouette over the clip going out; then a hard cut to the new clip, which flashes.
struct FlashMaskCut: Codable, Hashable {
    var extra = Extra()
    var color = RGBA.white
    var glow = 0.6           // 0...1 glow around the silhouette
    var hold = 0.6           // 0.2...0.85 how long the silhouette shows before the cut (part of the transition)
    var fadeIn = 0.6         // 0...1 part of the hold time the silhouette takes to light up (0: it is just there)
    var pop = true           // the silhouette grows a little as it lights up (off: same size all the time)
    var flash = 0.8          // 0...1 the flash at the cut
    var flashLength = 0.6    // 0.1...1 how long the flash fades (part of the time after the cut)
    var subject = SubjectMask.Kind.subject   // new transitions start on the main subject (Krystof 2026-12-05)

    /// Where the clips switch, as a part of the transition.
    var cutPart: Double { min(max(hold, 0.2), 0.85) }

    /// Whether the clip coming in shows `local` seconds into a transition `length` long (a hair of slack, so a
    /// frame right on the cut counts as after it, whatever the rounding says).
    func showsInto(_ local: Double, length: Double) -> Bool { local >= length * cutPart - 1e-6 }

    /// The first frame the clip coming in shows, in seconds into the transition, when the transition starts at
    /// `start` and the video's frames are `frame` seconds apart.
    func firstShown(start: Double, length: Double, frame: Double) -> Double {
        let cut = length * cutPart
        guard frame > 1e-6 else { return cut }
        let t = ((start + cut - 1e-6) / frame).rounded(.up) * frame
        return min(max(t - start, 0), length)
    }

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = FlashMaskCut()
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? base.color
        glow = (try? c.decodeIfPresent(Double.self, forKey: .glow)) ?? base.glow
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? base.hold
        fadeIn = (try? c.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? base.fadeIn
        pop = (try? c.decodeIfPresent(Bool.self, forKey: .pop)) ?? base.pop
        flash = (try? c.decodeIfPresent(Double.self, forKey: .flash)) ?? base.flash
        flashLength = (try? c.decodeIfPresent(Double.self, forKey: .flashLength)) ?? base.flashLength
        subject = (try? c.decodeIfPresent(SubjectMask.Kind.self, forKey: .subject)) ?? .person   // older saves without it: people, as before
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// TRANS-08: a quick look at the negative of the clip coming in (its colors inverted), then the cut to it. The
/// negative sits in the middle of the transition and shows once (never a flicker): at least `minSeconds` long,
/// fading into the clip if asked. Since 1.4.1 the last frame of the clip going out is red, right before it.
struct InvertCut: Codable, Hashable {
    var extra = Extra()
    var hold = 0.5           // 0.15...1 part of the transition the negative shows
    var soft = 0.2           // 0...1 how gently the negative turns into the clip (0: a hard cut)
    var tint = RGBA.cyan     // a color laid over the negative
    var tintAmount = 0.0     // 0...1 how much of that color (0: the plain negative)

    /// The shortest negative, in seconds: about 3 frames at 30 fps. Shorter reads as a stroboscopic blink, not a
    /// look at a picture (and it shows only once, so the transition never flickers).
    static let minSeconds = 0.1

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = InvertCut()
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? base.hold
        soft = (try? c.decodeIfPresent(Double.self, forKey: .soft)) ?? base.soft
        tint = (try? c.decodeIfPresent(RGBA.self, forKey: .tint)) ?? base.tint
        tintAmount = (try? c.decodeIfPresent(Double.self, forKey: .tintAmount)) ?? base.tintAmount
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// When the negative shows, in seconds into a transition `length` long: centered on the middle, `hold` of it
    /// but never under `minSeconds` (nor longer than the transition).
    func window(length: Double) -> (start: Double, end: Double) {
        let len = max(length, 0)
        let h = min(len, max(Self.minSeconds, len * min(max(hold, 0.15), 1)))
        let start = (len - h) / 2
        return (start, start + h)
    }

    /// What one frame of the transition shows.
    enum Shown: Equatable {
        case out                        // the clip going out
        case red                        // its last frame, red
        case into(negative: Double)     // the clip coming in, this far turned into its negative (0...1)
    }

    /// What shows `local` seconds into the transition when frames are `frame` seconds apart: the clip going out,
    /// one red frame of it, the negative, the clip coming in. The red lasts exactly one frame's time, so exactly one
    /// frame falls in it wherever the transition starts. It always fits: with no room before the negative it takes
    /// the transition's first frame and the negative follows (still `minSeconds` long if the transition allows).
    /// Hard cuts up to the negative, a softness there would wash the red out; it only softens the negative's end.
    func shown(_ local: Double, length: Double, frame: Double) -> Shown {
        let w = window(length: length)
        let red = max(0, w.start - max(frame, 0))
        let start = red + max(frame, 0)
        let end = max(w.end, min(max(length, 0), start + Self.minSeconds))
        // a hair of slack: a frame right on a border counts as after it, whatever the rounding says
        let t = local + 1e-6
        if t < red { return .out }
        if t < start { return .red }
        if t < end { return .into(negative: 1) }
        let ramp = (w.end - w.start) * min(max(soft, 0), 1) * 0.5
        return .into(negative: ramp > 1e-6 ? max(0, 1 - (t - end) / ramp) : 0)
    }

    /// 1.4's timing without the red frame (Android still plays it, the parity fixtures compare it).
    /// `local` seconds into the transition: which clip is underneath (false: the one going out) and how far it is
    /// turned into the negative (0...1).
    func phase(_ local: Double, length: Double) -> (into: Bool, negative: Double) {
        let w = window(length: length)
        let h = w.end - w.start
        guard local >= w.start else {
            // a soft start: the clip going out melts into the negative just before it
            let ramp = h * min(max(soft, 0), 1) * 0.5
            guard ramp > 1e-6, local > w.start - ramp else { return (false, 0) }
            return (false, (local - (w.start - ramp)) / ramp)
        }
        if local < w.end { return (true, 1) }
        let ramp = h * min(max(soft, 0), 1) * 0.5
        guard ramp > 1e-6, local < w.end + ramp else { return (true, 0) }
        return (true, 1 - (local - w.end) / ramp)
    }
}

/// Where the subject of a Subject Slide In comes from (each direction is its own look, `CutStyleKind.slideEdge`).
enum SlideEdge: String, Codable, CaseIterable {
    case top, bottom, left, right

    var title: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        case .left: return "Left"
        case .right: return "Right"
        }
    }

    var icon: String {
        switch self {
        case .top: return "arrow.down"
        case .bottom: return "arrow.up"
        case .left: return "arrow.right"
        case .right: return "arrow.left"
        }
    }

    /// The start offset (canvas fractions, + = right / down): a whole canvas off that edge.
    var start: (dx: Double, dy: Double) {
        switch self {
        case .top: return (0, -1)
        case .bottom: return (0, 1)
        case .left: return (-1, 0)
        case .right: return (1, 0)
        }
    }
}

/// TRANS-09: the person (or main subject) of the clip coming in slides into the picture from one edge over the
/// clip going out, then the rest of that clip fills in around it. Snappy ease and real motion blur like the
/// slides. Nobody in the clip: the whole picture slides in.
struct SlideInCut: Codable, Hashable {
    var extra = Extra()
    /// Set by the look (`CutStyle.slideInSettings`); kept in the file so 1.4 reads the right direction.
    var from = SlideEdge.right
    var slide = 0.6          // 0.3...0.9 part of the transition the subject takes to arrive
    var snap = CutTransition.defaultSnap   // 0...1 the ease: 0 gentle, 1 slow start, very fast middle
    var shutter = CutTransition.defaultShutter   // motion blur, shutter angle in degrees
    var subject = SubjectMask.Kind.subject   // new transitions start on the main subject (Krystof 2026-12-05)

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = SlideInCut()
        from = (try? c.decodeIfPresent(SlideEdge.self, forKey: .from)) ?? base.from
        slide = (try? c.decodeIfPresent(Double.self, forKey: .slide)) ?? base.slide
        snap = (try? c.decodeIfPresent(Double.self, forKey: .snap)) ?? base.snap
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        subject = (try? c.decodeIfPresent(SubjectMask.Kind.self, forKey: .subject)) ?? .person   // older saves without it: people, as before
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// `p` (0...1) into the transition: the subject's offset (canvas fractions, 0 = in place) and how much of the
    /// rest of the clip coming in shows (0...1).
    func pose(_ p: Double) -> (dx: Double, dy: Double, fill: Double) {
        let cut = min(max(slide, 0.3), 0.9)
        let x = min(max(p, 0), 1)
        let e = CutTransition.snappy(min(1, x / cut), snap)
        let s = from.start
        let fill = x <= cut ? 0 : CutStyleCurve.snappy((x - cut) / (1 - cut))
        return (s.dx * (1 - e), s.dy * (1 - e), fill)
    }
}

/// The look of a transition. Only `kind` plays; the settings of the other kinds are not kept.
struct CutStyle: Codable, Hashable {
    var extra = Extra()
    init(kind: CutStyleKind, flash: FlashCut? = nil, shake: ShakeCut? = nil, leak: LeakCut? = nil, glitch: GlitchCut? = nil,
         flashMask: FlashMaskCut? = nil, invert: InvertCut? = nil, slideIn: SlideInCut? = nil) {
        self.kind = kind
        self.flash = flash
        self.shake = shake
        self.leak = leak
        self.glitch = glitch
        self.flashMask = flashMask
        self.invert = invert
        self.slideIn = slideIn
        if let e = kind.slideEdge { self.slideIn = { var n = slideIn ?? SlideInCut(); n.from = e; return n }() }
    }

    private enum CodingKeys: String, CodingKey { case extra, kind, flash, shake, leak, glitch, flashMask, invert, slideIn }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let raw = try c.decode(String.self, forKey: .kind)
        let slideIn = try c.decodeIfPresent(SlideInCut.self, forKey: .slideIn)
        var kind: CutStyleKind
        do { kind = try c.decode(CutStyleKind.self, forKey: .kind) } catch {
            ReadLog.of(d)?.miss()   // a transition from a newer version
            throw error
        }
        // 1.4's one Subject Slide In: the one of the four going the way it went
        if raw == CutStyleKind.legacySubjectSlide { kind = .subjectSlide(from: slideIn?.from ?? SlideInCut().from) }
        self.init(kind: kind,
                  flash: try c.decodeIfPresent(FlashCut.self, forKey: .flash),
                  shake: try c.decodeIfPresent(ShakeCut.self, forKey: .shake),
                  leak: try c.decodeIfPresent(LeakCut.self, forKey: .leak),
                  glitch: try c.decodeIfPresent(GlitchCut.self, forKey: .glitch),
                  flashMask: try c.decodeIfPresent(FlashMaskCut.self, forKey: .flashMask),
                  invert: try c.decodeIfPresent(InvertCut.self, forKey: .invert),
                  slideIn: slideIn)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// The four Subject Slide In directions are saved the 1.4 way (one kind, the edge in its settings), so 1.4 on
    /// another device (iCloud) and the Android app still play them, going the right way.
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(extra, forKey: .extra)
        try c.encode(kind.slideEdge == nil ? kind.rawValue : CutStyleKind.legacySubjectSlide, forKey: .kind)
        try c.encodeIfPresent(flash, forKey: .flash)
        try c.encodeIfPresent(shake, forKey: .shake)
        try c.encodeIfPresent(leak, forKey: .leak)
        try c.encodeIfPresent(glitch, forKey: .glitch)
        try c.encodeIfPresent(flashMask, forKey: .flashMask)
        try c.encodeIfPresent(invert, forKey: .invert)
        try c.encodeIfPresent(kind.slideEdge == nil ? slideIn : slideInSettings, forKey: .slideIn)
    }

    var kind: CutStyleKind
    var flash: FlashCut?
    var shake: ShakeCut?
    var leak: LeakCut?
    var glitch: GlitchCut?
    var flashMask: FlashMaskCut?
    var invert: InvertCut?
    var slideIn: SlideInCut?

    var flashSettings: FlashCut { flash ?? FlashCut() }
    var shakeSettings: ShakeCut { shake ?? ShakeCut() }
    var leakSettings: LeakCut { leak ?? LeakCut() }
    var glitchSettings: GlitchCut { glitch ?? GlitchCut() }
    var flashMaskSettings: FlashMaskCut { flashMask ?? FlashMaskCut() }
    var invertSettings: InvertCut { invert ?? InvertCut() }
    /// Always going the look's own way.
    var slideInSettings: SlideInCut {
        var s = slideIn ?? SlideInCut()
        if let e = kind.slideEdge { s.from = e }
        return s
    }

    /// With the settings last used for it (or the factory ones).
    static func remembered(_ kind: CutStyleKind) -> CutStyle {
        var s = CutStyle(kind: kind)
        switch kind {
        case .flash: s.flash = CutMemory.load(FlashCut.self, kind) ?? FlashCut()
        case .shake: s.shake = CutMemory.load(ShakeCut.self, kind) ?? ShakeCut()
        case .lightLeak: s.leak = CutMemory.load(LeakCut.self, kind) ?? LeakCut()
        case .glitch: s.glitch = CutMemory.load(GlitchCut.self, kind) ?? GlitchCut()
        case .flashMask: s.flashMask = CutMemory.load(FlashMaskCut.self, kind) ?? FlashMaskCut()
        case .invertFrame: s.invert = CutMemory.load(InvertCut.self, kind) ?? InvertCut()
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight:
            // a direction not used yet starts with the settings of 1.4's one Subject Slide In
            var n = CutMemory.load(SlideInCut.self, kind) ?? CutMemory.load(SlideInCut.self, key: CutStyleKind.legacySubjectSlide)
                ?? SlideInCut()
            if let e = kind.slideEdge { n.from = e }
            s.slideIn = n
        }
        return s
    }

    static func factory(_ kind: CutStyleKind) -> CutStyle {
        switch kind {
        case .flash: return CutStyle(kind: kind, flash: FlashCut())
        case .shake: return CutStyle(kind: kind, shake: ShakeCut())
        case .lightLeak: return CutStyle(kind: kind, leak: LeakCut())
        case .glitch: return CutStyle(kind: kind, glitch: GlitchCut())
        case .flashMask: return CutStyle(kind: kind, flashMask: FlashMaskCut())
        case .invertFrame: return CutStyle(kind: kind, invert: InvertCut())
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight: return CutStyle(kind: kind, slideIn: SlideInCut())
        }
    }

    /// Remembered as the settings to start with next time.
    func remember() {
        switch kind {
        case .flash: CutMemory.save(flashSettings, kind)
        case .shake: CutMemory.save(shakeSettings, kind)
        case .lightLeak: CutMemory.save(leakSettings, kind)
        case .glitch: CutMemory.save(glitchSettings, kind)
        case .flashMask: CutMemory.save(flashMaskSettings, kind)
        case .invertFrame: CutMemory.save(invertSettings, kind)
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight: CutMemory.save(slideInSettings, kind)
        }
    }
}

/// The settings each transition look was last used with (app-wide, kept across restarts).
enum CutMemory {
    private static func key(_ kind: CutStyleKind) -> String { "cutLast." + kind.rawValue }

    static func load<T: Decodable>(_ type: T.Type, _ kind: CutStyleKind) -> T? {
        load(type, key: kind.rawValue)
    }

    /// By the look's name (also one that is gone, like 1.4's single Subject Slide In).
    static func load<T: Decodable>(_ type: T.Type, key name: String) -> T? {
        guard let d = UserDefaults.standard.data(forKey: "cutLast." + name) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ value: T, _ kind: CutStyleKind) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key(kind)) }
    }
}

/// The snappiness and motion blur last used for a zoom, slide or pop (app-wide, kept across restarts).
enum CutMotionMemory {
    static var snap: Double {
        get { UserDefaults.standard.object(forKey: "cutLast.snap") as? Double ?? CutTransition.defaultSnap }
        set { UserDefaults.standard.set(newValue, forKey: "cutLast.snap") }
    }

    static var shutter: Double {
        get { UserDefaults.standard.object(forKey: "cutLast.shutter") as? Double ?? CutTransition.defaultShutter }
        set { UserDefaults.standard.set(newValue, forKey: "cutLast.shutter") }
    }
}

// MARK: Timing (pure, shared by the renderer and the tests)

enum CutStyleCurve {
    /// The snappy ease of the backlog's rules (like cubic-bezier(0.7, 0, 0.2, 1)): slow start, fast middle,
    /// soft landing. 0...1 in and out.
    static func snappy(_ p: Double) -> Double {
        bezier(min(max(p, 0), 1), 0.7, 0, 0.2, 1)
    }

    /// How bright a flash is `p` into the transition, peaking (1) at `peak`: a fast rise and a slower fade,
    /// both on the snappy curve.
    static func flash(_ p: Double, peak: Double) -> Double {
        let pk = min(max(peak, 0.1), 0.9)
        if p <= pk { return pow(snappy(p / pk), 2) }
        return pow(1 - snappy((p - pk) / (1 - pk)), 1.6)
    }

    /// The shake's strength `p` into the transition: strongest at the cut, gone at both ends.
    static func shake(_ p: Double) -> Double {
        let x = (min(max(p, 0), 1) - 0.5) / 0.5
        // a hard hit at the cut that settles: steeper after the switch
        let w = x < 0 ? 1 - x * x : pow(1 - x, 2.2)
        return max(0, w)
    }

    /// Cubic bezier easing from (0, 0) to (1, 1) through (x1, y1) and (x2, y2): y at x.
    static func bezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        func cx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func cy(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        // x(t) always rises, so halving finds t
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if cx(mid) < x { lo = mid } else { hi = mid }
        }
        return cy((lo + hi) / 2)
    }
}
