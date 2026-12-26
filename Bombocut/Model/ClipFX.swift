import Foundation
import CoreGraphics

// Effects (1.4, EFF in docs/1.4-backlog.md): video effects made from the clip's own picture. Since iOS 1.5 13 they
// stack (Krystof 2026-12-14: "Chci aby effects šly stackovat"): a clip or layer has any number, at most one of each
// kind, in an order the Effects panel's Order list changes (1 goes on first). Each effect still works at its own
// step of the picture (Censor on the footage, Lens distortion and Fisheye as its lens, Camera Shake and the time effects on the movement, the shadows under
// the placed picture, VHS and Dadcam on the finished frame), the order decides between effects of the same step.
// Each effect remembers the settings last used (app-wide) and starts with them next time; Reset goes back to the
// factory ones.
// Not the Adjust "effects" (`Effects` in Look.swift: color and film), those stay where they are.

enum FXKind: String, Codable, CaseIterable, Identifiable {
    // Censor Blur keeps the raw value "mosaic" it had as Mosaic Blur: old projects and favorites open unchanged
    // Censor Bar (iOS 1.5 11, Krystof 2026-12-14: "cenzura 1 + cenzura 2"): the bar over the eyes, its own effect
    // Low Quality (iOS 1.5 17): the toy camera's digital damage
    // Lens Blur and Helios (iOS 1.5 16, Krystof 2026-12-15): bokeh blurs, see BokehFX.swift
    // Gaussian Blur (iOS 1.5.2, Krystof 2026-12-21): a plain soft blur, see GaussianBlurFX.swift
    // Invert Color (iOS 1.5.2, Krystof 2026-12-21): the colors' negative, see InvertColorFX.swift
    // Wiggle (iOS 1.5.2 37, Krystof 2026-12-22): the picture moved by a smooth noise, see WiggleFX.swift
    // Paper Texture (iOS 1.5.2 45, Krystof 2026-12-23): the flaws of real paper in Multiply, see PaperFX.swift
    // Lens distortion and Fisheye (iOS 1.6 12, Krystof 2026-12-26): another lens, see LensFX.swift
    case cameraShake, censor = "mosaic", vhs, dropShadow, stopMotion, slowShutter, dadcam, contactShadow, censorBar, lowQuality, lensBlur, helios, gaussianBlur, invertColor, wiggle, paper, lensDistortion, fisheye

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraShake: return "Camera Shake"
        case .censor: return "Censor Blur"
        case .censorBar: return "Censor Bar"
        case .vhs: return "VHS Overlay"
        case .dropShadow: return "Drop Shadow"
        case .stopMotion: return "Stop Motion"
        case .slowShutter: return "Slow Shutter"
        case .dadcam: return "Dadcam"
        case .contactShadow: return "Contact Shadow"
        case .lowQuality: return "Low Quality"
        case .lensBlur: return "Lens Blur"
        case .helios: return "Helios"
        case .gaussianBlur: return "Gaussian Blur"
        case .invertColor: return "Invert Color"
        case .wiggle: return "Wiggle"
        case .paper: return "Paper Texture"
        case .lensDistortion: return "Lens distortion"
        case .fisheye: return "Fisheye"
        }
    }

    var icon: String {
        switch self {
        case .cameraShake: return "iphone.gen3.radiowaves.left.and.right"
        case .censor: return "eye.slash"
        case .censorBar: return "minus.rectangle.fill"
        case .vhs: return "tv"
        case .dropShadow: return "shadow"
        case .stopMotion: return "film.stack"
        case .slowShutter: return "camera.aperture"
        case .dadcam: return "video"
        case .contactShadow: return "square.bottomhalf.filled"
        case .lowQuality: return "square.grid.3x3.fill"
        case .lensBlur: return "circle.hexagongrid"
        case .helios: return "hurricane"
        case .gaussianBlur: return "drop.halffull"
        case .invertColor: return "circle.righthalf.filled"
        case .wiggle: return "water.waves"
        case .paper: return "newspaper"
        case .lensDistortion: return "field.of.view.ultrawide"
        case .fisheye: return "eye.circle"
        }
    }

    /// Works as the lens the picture is shot through: on the picture itself while it is placed, before every look of the
    /// finished picture, wherever it is in the order.
    var isLens: Bool { self == .lensDistortion || self == .fisheye }
}

extension FXKind {
    /// Whether the effect works on this layer (iOS 1.4.1, Krystof 2026-12-10: "Efekty musí jít přidat i na overlays a
    /// texts"). Pictures and videos take all of them. Texts take the ones that move or hold them (Camera Shake, Stop
    /// Motion, Slow Shutter), the squares, the shadow and Low Quality (a text over toy camera footage gets the same
    /// digital damage, Krystof 2026-12-15); VHS and Dadcam are whole picture looks (tape noise, screen
    /// text, a camcorder) that would only make a box around the letters or vanish, so a text doesn't offer them.
    /// Adjustment layers (iOS 1.5 24) have no picture of their own: they take the effects that work on the whole
    /// finished frame under them (see `onAdjustment`).
    func fits(_ o: Overlay) -> Bool {
        if o.isAdjustment { return onAdjustment }
        if o.isText { return self != .vhs && self != .dadcam && self != .censorBar && self != .lensBlur && self != .helios }
        return true
    }

    /// Works on a finished frame, whatever made it (iOS 1.5 24, an adjustment layer's effects): the picture shaken
    /// as a whole and the looks of the whole picture (VHS, Dadcam, Low Quality, Lens Blur, Helios). Not the ones
    /// that need the footage itself (Censor finds faces and eyes in a clip's own frames, Stop Motion and Slow
    /// Shutter hold the clip's frames) or a cut-out shape (the shadows: a whole frame has no edge to cast one).
    var onWholeFrame: Bool {
        switch self {
        case .cameraShake, .vhs, .dadcam, .lowQuality, .lensBlur, .helios, .gaussianBlur, .invertColor, .wiggle, .paper, .lensDistortion, .fisheye: return true
        case .censor, .censorBar, .dropShadow, .contactShadow, .stopMotion, .slowShutter: return false
        }
    }

    /// Works on an adjustment layer: the whole frame ones, and since iOS 1.5.2 28 (Krystof 2026-12-22: "Kromě režimu
    /// prolnutí to všechno přidej do adjustment layer") also Censor Blur and Censor Bar, which find faces, people
    /// and eyes in the finished frame under the layer as it plays (`LiveCensor`), and Stop Motion and Slow Shutter,
    /// which hold the whole finished frame under it (`FrameHold`). The shadows still not: a whole frame has no edge.
    var onAdjustment: Bool {
        onWholeFrame || self == .censor || self == .censorBar || self == .stopMotion || self == .slowShutter
    }

    /// Works on a Stack (iOS 1.5 24): on its composed picture, like on one clip. The whole frame ones, and the two
    /// shadows (a Stack zoomed out or cropped has an edge). Censor, Stop Motion and Slow Shutter need one clip's
    /// own footage: put them on the clips inside the Stack (open it).
    var fitsStack: Bool { onWholeFrame || self == .dropShadow || self == .contactShadow }
}

enum ShakeStyle: String, Codable, CaseIterable {
    case handheld, impact, earthquake

    var title: String {
        switch self {
        case .handheld: return "Handheld"
        case .impact: return "Impact"
        case .earthquake: return "Earthquake"
        }
    }
}

/// EFF-02: the picture shakes like a handheld camera, a hit or an earthquake.
struct CameraShakeFX: Codable, Hashable {
    var extra = Extra()
    var style = ShakeStyle.handheld
    var intensity = 0.4      // 0...1 how far it moves
    var frequency = 0.5      // 0...1 how fast
    var rotation = 0.3       // 0...1 how much it tilts
    var shutter = 180.0      // motion blur, shutter angle in degrees (0 = none, 180 = a normal camera)
    var seed = 1             // another seed, another shake
    var autoZoom = true      // zooms in just enough that the edges never show

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = CameraShakeFX()
        style = (try? c.decodeIfPresent(ShakeStyle.self, forKey: .style)) ?? base.style
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        frequency = (try? c.decodeIfPresent(Double.self, forKey: .frequency)) ?? base.frequency
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? base.rotation
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        seed = (try? c.decodeIfPresent(Int.self, forKey: .seed)) ?? base.seed
        autoZoom = (try? c.decodeIfPresent(Bool.self, forKey: .autoZoom)) ?? base.autoZoom
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// What the VHS overlay writes on the screen, like a VCR or a camcorder.
enum VHSText: String, Codable, CaseIterable {
    case off, play, rec

    var title: String {
        switch self {
        case .off: return "Off"
        case .play: return "PLAY"
        case .rec: return "REC"
        }
    }
}

/// EFF-03: the picture as if played from an old VHS tape. iOS 1.5.2 (Krystof 2026-12-22, his VCR references): the
/// whole chain of a real tape, not lines over a sharp picture: low resolution and soft detail sideways, colors
/// blurred and running to the right, lines and the whole picture jittering, white dropouts, the tracking band, the
/// torn strip at the bottom, ragged dark edges, and the VCR's own blocky screen text (`VHSRenderer`).
/// Projects from before keep their values; what is new falls back to the defaults.
struct VHSFX: Codable, Hashable {
    var extra = Extra()
    var intensity = 0.7      // 0...1 the whole look
    var scanlines = 0.2      // 0...1 faint dark lines across
    var noise = 0.4          // 0...1 tape static (fine gray and blotchy color noise)
    var tracking = true      // the noisy band rolling near the bottom
    var trackingAmount = 0.5 // 0...1 how big and wild it is
    var jitter = 0.4         // 0...1 lines and the whole picture shake sideways
    var bleed = 0.5          // 0...1 colors smear and run past their edges
    var text = VHSText.play  // PLAY / REC in the corners
    var date = true          // the date stamp bottom right
    var softness = 0.6       // 0...1 how little detail the tape keeps (iOS 1.5.2)
    var dropouts = 0.4       // 0...1 white flecks and streaks where the tape lost its signal
    var bottomNoise = true   // the torn, noisy strip at the very bottom (head switching)
    var edges = true         // ragged dark edges left and right
    var time = true          // the clock under SP, "3:48 PM"
    var timecode = false     // a running timecode in a black box, "15:48:47:26"

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = VHSFX()
        intensity = (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? base.intensity
        scanlines = (try? c.decodeIfPresent(Double.self, forKey: .scanlines)) ?? base.scanlines
        noise = (try? c.decodeIfPresent(Double.self, forKey: .noise)) ?? base.noise
        tracking = (try? c.decodeIfPresent(Bool.self, forKey: .tracking)) ?? base.tracking
        trackingAmount = (try? c.decodeIfPresent(Double.self, forKey: .trackingAmount)) ?? base.trackingAmount
        jitter = (try? c.decodeIfPresent(Double.self, forKey: .jitter)) ?? base.jitter
        bleed = (try? c.decodeIfPresent(Double.self, forKey: .bleed)) ?? base.bleed
        text = (try? c.decodeIfPresent(VHSText.self, forKey: .text)) ?? base.text
        date = (try? c.decodeIfPresent(Bool.self, forKey: .date)) ?? base.date
        softness = (try? c.decodeIfPresent(Double.self, forKey: .softness)) ?? base.softness
        dropouts = (try? c.decodeIfPresent(Double.self, forKey: .dropouts)) ?? base.dropouts
        bottomNoise = (try? c.decodeIfPresent(Bool.self, forKey: .bottomNoise)) ?? base.bottomNoise
        edges = (try? c.decodeIfPresent(Bool.self, forKey: .edges)) ?? base.edges
        time = (try? c.decodeIfPresent(Bool.self, forKey: .time)) ?? base.time
        timecode = (try? c.decodeIfPresent(Bool.self, forKey: .timecode)) ?? base.timecode
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// EFF-06 Drop Shadow: a shadow behind the clip's picture, like the one under text. It follows the picture's shape
/// after the crop (a cropped, zoomed out or moving picture casts its own outline), so it shows where the picture
/// doesn't fill the frame.
struct DropShadowFX: Codable, Hashable {
    var extra = Extra()
    var opacity = 0.7        // 0...1
    var blur = 0.4           // 0...1 soft edge (up to 6 % of the picture's short side)
    var distance = 0.3       // 0...1 how far it falls (up to 8 % of the picture's short side)
    var angle = 45.0         // degrees, the way it falls: 0 = right, 90 = straight down (like the text shadow)
    var color = RGBA.black

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = DropShadowFX()
        opacity = (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? base.opacity
        blur = (try? c.decodeIfPresent(Double.self, forKey: .blur)) ?? base.blur
        distance = (try? c.decodeIfPresent(Double.self, forKey: .distance)) ?? base.distance
        angle = (try? c.decodeIfPresent(Double.self, forKey: .angle)) ?? base.angle
        color = (try? c.decodeIfPresent(RGBA.self, forKey: .color)) ?? base.color
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// The shadow in canvas pixels for a picture drawn at `scale` on a canvas of `size`: offset (y up, the way
    /// Core Image counts) and blur radius.
    func geometry(size: CGSize, scale: Double) -> (dx: Double, dy: Double, radius: Double) {
        let side = Double(min(size.width, size.height)) * max(0.05, min(scale, 8))
        let dist = side * 0.08 * min(max(distance, 0), 1)
        let a = angle * .pi / 180
        return (cos(a) * dist, -sin(a) * dist, side * 0.06 * min(max(blur, 0), 1))
    }
}

/// iOS 1.5 07 Contact Shadow (Krystof 2026-12-13): the picture's bottom edge stands on a floor. Its shape (the
/// alpha: a cut-out person, a sticker, a GIF, a crop; else the rectangle) is flipped down at its lowest point (or laid
/// back behind it), squashed to `length`, leaned by `angle`, filled black, faded and blurred more the farther it gets
/// from the contact, and drawn under the picture.
struct ContactShadowFX: Codable, Hashable {
    var extra = Extra()
    var opacity = 0.5        // 0...1
    var blur = 0.4           // 0...1 how soft (sharper at the contact, softer away from it)
    var length = 0.2         // 0...1 how long, 5 % to 150 % of the object's height (a plain mirror at about 0.66)
    var angle = 20.0         // -75...75 degrees, the lean: 0 = straight, + = to the right
    var behind = false       // false: falls toward the viewer (flipped, under the object); true: lies back behind it
    var fade = 0.6           // 0...1 how much it fades toward its far end

    static let angles: ClosedRange<Double> = -75...75

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = ContactShadowFX()
        opacity = (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? base.opacity
        blur = (try? c.decodeIfPresent(Double.self, forKey: .blur)) ?? base.blur
        length = (try? c.decodeIfPresent(Double.self, forKey: .length)) ?? base.length
        angle = (try? c.decodeIfPresent(Double.self, forKey: .angle)) ?? base.angle
        behind = (try? c.decodeIfPresent(Bool.self, forKey: .behind)) ?? base.behind
        fade = (try? c.decodeIfPresent(Double.self, forKey: .fade)) ?? base.fade
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    private static func unit(_ v: Double) -> Double { min(max(v, 0), 1) }

    /// The shadow's height for each unit of the object's height (0.05...1.5).
    var stretch: Double { 0.05 + 1.45 * Self.unit(length) }

    /// Sideways move for each unit of the shadow's own height (the lean).
    var lean: Double { tan(min(max(angle, Self.angles.lowerBound), Self.angles.upperBound) * .pi / 180) }

    /// Where a point of the picture lands on the floor at `floor` (Core Image's y-up space): its height above the
    /// floor is squashed by `stretch` and flipped down (in front) or kept up (behind), and leaned sideways the
    /// same way either side (+ angle: the far end goes right).
    func transform(floor y0: Double) -> CGAffineTransform {
        let ky = behind ? stretch : -stretch
        let kx = lean * stretch
        return CGAffineTransform(a: 1, b: 0, c: kx, d: ky, tx: -kx * y0, ty: y0 - ky * y0)
    }

    /// The far end's y for an object `height` tall standing at `floor`.
    func tip(floor: Double, height: Double) -> Double { floor + (behind ? 1 : -1) * height * stretch }

    /// The blur at the far end, in canvas pixels (the contact gets a sixth of it).
    func radius(height: Double, side: Double) -> Double {
        Self.unit(blur) * (0.01 * side + 0.12 * height * stretch)
    }
}

/// EFF-07 Stop Motion: the clip plays at a low frame rate (each picture held for 1 / fps), its keyframes too
/// (position, scale, rotation, crop, color), like animation shot frame by frame. Only a hold: nothing slows
/// down, the clip's own frames and keyframes stay as they are (off again = smooth again).
struct StopMotionFX: Codable, Hashable {
    var extra = Extra()
    var fps = 12.0

    /// The frame rates on offer (above 15 a hold is too short to read as stop motion).
    static let rates: [Double] = [4, 6, 8, 12, 15]

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        fps = (try? c.decodeIfPresent(Double.self, forKey: .fps)) ?? StopMotionFX().fps
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// EFF-08 Slow Shutter: a long exposure per frame (strong motion blur of what moves in the shot and of the
/// clip's own keyframed moves), then held like stop motion.
struct SlowShutterFX: Codable, Hashable {
    var extra = Extra()
    var fps = 8.0
    var shutter = 0.75       // 0.1...1 how long the shutter stays open, of each held frame (1 = the whole 1 / fps)

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let base = SlowShutterFX()
        fps = (try? c.decodeIfPresent(Double.self, forKey: .fps)) ?? base.fps
        shutter = (try? c.decodeIfPresent(Double.self, forKey: .shutter)) ?? base.shutter
        extra = try c.decode(Extra.self, forKey: .extra)
    }
}

/// How a clip's picture is held (Stop Motion, Slow Shutter): the frame rate and how long the shutter of each held
/// frame stays open (0: a plain hold). Pure, used by the composition (which source frame is held) and the
/// compositor (where the keyframes are read), so both always agree.
struct FrameSteps: Hashable {
    var fps: Double
    var open: Double = 0     // seconds of clip time the shutter stays open

    init(fps: Double, open: Double = 0) {
        self.fps = min(max(fps, 1), 30)
        self.open = min(max(open, 0), 1 / self.fps)
    }

    var step: Double { 1 / fps }

    /// The held frame's number at `local` seconds into the clip (a hair of slack so a frame exactly on a step
    /// boundary isn't counted in the step before).
    func index(_ local: Double) -> Int { Int(((max(local, 0) + 1e-6) * fps).rounded(.down)) }

    /// Where held frame k starts (clip seconds).
    func start(_ k: Int) -> Double { Double(k) / fps }

    /// The moment shown for `local`: the start of its step, or the middle of the open shutter.
    func held(_ local: Double) -> Double { start(index(local)) + open / 2 }

    /// Moments across the open shutter of the frame held at `local` (`count` of them, ends included).
    func shutterTimes(_ local: Double, count: Int) -> [Double] {
        let a = start(index(local))
        guard open > 0.0001, count > 1 else { return [held(local)] }
        return (0..<count).map { a + open * Double($0) / Double(count - 1) }
    }

    /// Sub-frames for the long shutter: 8 while editing (4 when the phone is saving power), 32 in the export.
    /// Each is the whole picture placed again, so this is what the 4 GB phones can take at 1080p and 4K.
    static func samples(preview: Bool, saving: Bool = false) -> Int { preview ? (saving ? 4 : 8) : 32 }
}

/// The effect on a clip. Only `kind` plays; the settings of the other kinds are not kept.
struct ClipFX: Codable, Hashable {
    var extra = Extra()
    var kind: FXKind
    var shake: CameraShakeFX?
    var censor: CensorFX?        // saved as "mosaic" (it was Mosaic Blur, its block size carries over)
    var vhs: VHSFX?
    var shadow: DropShadowFX?
    var stopMotion: StopMotionFX?
    var slowShutter: SlowShutterFX?
    var dadcam: DadcamFX?
    var contact: ContactShadowFX?
    var lowQuality: LowQualityFX?
    var lens: LensBlurFX?
    var helios: HeliosFX?
    var gaussian: GaussianBlurFX?
    var invert: InvertColorFX?
    var wiggle: WiggleFX?
    var paper: PaperFX?
    var distortion: LensDistortionFX?
    var fisheye: FisheyeFX?

    enum CodingKeys: String, CodingKey {
        case extra, kind, shake, censor = "mosaic", vhs, shadow, stopMotion, slowShutter, dadcam, contact, lowQuality, lens, helios, gaussian, invert, wiggle, paper, distortion, fisheye
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        do { kind = try c.decode(FXKind.self, forKey: .kind) } catch {
            ReadLog.of(d)?.miss()   // an effect from a newer version: the project opens to look at only
            throw error
        }
        shake = try c.decodeIfPresent(CameraShakeFX.self, forKey: .shake)
        censor = try c.decodeIfPresent(CensorFX.self, forKey: .censor)
        vhs = try c.decodeIfPresent(VHSFX.self, forKey: .vhs)
        shadow = try c.decodeIfPresent(DropShadowFX.self, forKey: .shadow)
        stopMotion = try c.decodeIfPresent(StopMotionFX.self, forKey: .stopMotion)
        slowShutter = try c.decodeIfPresent(SlowShutterFX.self, forKey: .slowShutter)
        dadcam = try c.decodeIfPresent(DadcamFX.self, forKey: .dadcam)
        contact = try c.decodeIfPresent(ContactShadowFX.self, forKey: .contact)
        lowQuality = try? c.decodeIfPresent(LowQualityFX.self, forKey: .lowQuality)
        lens = try c.decodeIfPresent(LensBlurFX.self, forKey: .lens)
        helios = try c.decodeIfPresent(HeliosFX.self, forKey: .helios)
        gaussian = try? c.decodeIfPresent(GaussianBlurFX.self, forKey: .gaussian)
        invert = try? c.decodeIfPresent(InvertColorFX.self, forKey: .invert)
        wiggle = try? c.decodeIfPresent(WiggleFX.self, forKey: .wiggle)
        paper = try? c.decodeIfPresent(PaperFX.self, forKey: .paper)
        distortion = try? c.decodeIfPresent(LensDistortionFX.self, forKey: .distortion)
        fisheye = try? c.decodeIfPresent(FisheyeFX.self, forKey: .fisheye)
        // a Censor Blur from build 1.5 (2612140646) that was only the bar over the eyes is the Censor Bar now
        // (one with the bar and something else keeps both: the bar still draws, see CensorFX.eyes)
        if kind == .censor, censor?.onlyBar == true { kind = .censorBar }
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    init(kind: FXKind, shake: CameraShakeFX? = nil, censor: CensorFX? = nil, vhs: VHSFX? = nil, shadow: DropShadowFX? = nil,
         stopMotion: StopMotionFX? = nil, slowShutter: SlowShutterFX? = nil, dadcam: DadcamFX? = nil,
         contact: ContactShadowFX? = nil, lowQuality: LowQualityFX? = nil, lens: LensBlurFX? = nil,
         helios: HeliosFX? = nil, gaussian: GaussianBlurFX? = nil, invert: InvertColorFX? = nil, wiggle: WiggleFX? = nil,
         paper: PaperFX? = nil, distortion: LensDistortionFX? = nil, fisheye: FisheyeFX? = nil) {
        self.kind = kind; self.shake = shake; self.censor = censor; self.vhs = vhs; self.shadow = shadow
        self.stopMotion = stopMotion; self.slowShutter = slowShutter; self.dadcam = dadcam; self.contact = contact
        self.lowQuality = lowQuality; self.lens = lens; self.helios = helios; self.gaussian = gaussian
        self.invert = invert; self.wiggle = wiggle; self.paper = paper
        self.distortion = distortion; self.fisheye = fisheye
    }

    /// A new effect with the settings last used for it (or the factory ones).
    static func remembered(_ kind: FXKind) -> ClipFX {
        var fx = ClipFX(kind: kind)
        switch kind {
        case .cameraShake: fx.shake = FXMemory.load(CameraShakeFX.self, kind) ?? CameraShakeFX()
        case .censor: fx.censor = FXMemory.load(CensorFX.self, kind) ?? CensorFX()
        case .censorBar: fx.censor = (FXMemory.load(CensorFX.self, kind) ?? CensorFX()).asBar
        case .vhs: fx.vhs = FXMemory.load(VHSFX.self, kind) ?? VHSFX()
        case .dropShadow: fx.shadow = FXMemory.load(DropShadowFX.self, kind) ?? DropShadowFX()
        case .stopMotion: fx.stopMotion = FXMemory.load(StopMotionFX.self, kind) ?? StopMotionFX()
        case .slowShutter: fx.slowShutter = FXMemory.load(SlowShutterFX.self, kind) ?? SlowShutterFX()
        case .dadcam: fx.dadcam = FXMemory.load(DadcamFX.self, kind) ?? DadcamFX()
        case .contactShadow: fx.contact = FXMemory.load(ContactShadowFX.self, kind) ?? ContactShadowFX()
        case .lowQuality: fx.lowQuality = FXMemory.load(LowQualityFX.self, kind) ?? LowQualityFX()
        case .lensBlur: fx.lens = FXMemory.load(LensBlurFX.self, kind) ?? LensBlurFX()
        case .helios: fx.helios = FXMemory.load(HeliosFX.self, kind) ?? HeliosFX()
        case .gaussianBlur: fx.gaussian = FXMemory.load(GaussianBlurFX.self, kind) ?? GaussianBlurFX()
        case .invertColor: fx.invert = FXMemory.load(InvertColorFX.self, kind) ?? InvertColorFX()
        case .wiggle: fx.wiggle = WiggleFX.last ?? WiggleFX()
        case .paper: fx.paper = PaperFX.last ?? PaperFX()
        case .lensDistortion: fx.distortion = FXMemory.load(LensDistortionFX.self, kind) ?? LensDistortionFX()
        case .fisheye: fx.fisheye = FXMemory.load(FisheyeFX.self, kind) ?? FisheyeFX()
        }
        return fx
    }

    /// The same effect with its factory settings.
    static func factory(_ kind: FXKind) -> ClipFX {
        switch kind {
        case .cameraShake: return ClipFX(kind: kind, shake: CameraShakeFX())
        case .censor: return ClipFX(kind: kind, censor: CensorFX())
        case .censorBar: return ClipFX(kind: kind, censor: CensorFX().asBar)
        case .vhs: return ClipFX(kind: kind, vhs: VHSFX())
        case .dropShadow: return ClipFX(kind: kind, shadow: DropShadowFX())
        case .stopMotion: return ClipFX(kind: kind, stopMotion: StopMotionFX())
        case .slowShutter: return ClipFX(kind: kind, slowShutter: SlowShutterFX())
        case .dadcam: return ClipFX(kind: kind, dadcam: DadcamFX())
        case .contactShadow: return ClipFX(kind: kind, contact: ContactShadowFX())
        case .lowQuality: return ClipFX(kind: kind, lowQuality: LowQualityFX())
        case .lensBlur: return ClipFX(kind: kind, lens: LensBlurFX())
        case .helios: return ClipFX(kind: kind, helios: HeliosFX())
        case .gaussianBlur: return ClipFX(kind: kind, gaussian: GaussianBlurFX())
        case .invertColor: return ClipFX(kind: kind, invert: InvertColorFX())
        case .wiggle: return ClipFX(kind: kind, wiggle: WiggleFX())
        case .paper: return ClipFX(kind: kind, paper: PaperFX())
        case .lensDistortion: return ClipFX(kind: kind, distortion: LensDistortionFX())
        case .fisheye: return ClipFX(kind: kind, fisheye: FisheyeFX())
        }
    }

    /// Settings that are always there (an old or broken save falls back to the factory ones).
    var shakeSettings: CameraShakeFX { shake ?? CameraShakeFX() }
    var censorSettings: CensorFX { censor ?? (kind == .censorBar ? CensorFX().asBar : CensorFX()) }

    /// What the renderers cover: Censor Blur as set, Censor Bar as the bar alone; nil for the other effects.
    var censorRendered: CensorFX? {
        switch kind {
        case .censor: return censorSettings
        case .censorBar: return censorSettings.asBar
        default: return nil
        }
    }

    var isCensor: Bool { kind == .censor || kind == .censorBar }
    /// Made for a whole picture: see-through parts come out of it filled (the others keep them see-through).
    var fillsFrame: Bool {
        switch kind {
        case .vhs, .dadcam, .lowQuality, .lensBlur, .helios: return true
        default: return false
        }
    }
    var vhsSettings: VHSFX { vhs ?? VHSFX() }
    var shadowSettings: DropShadowFX { shadow ?? DropShadowFX() }
    var stopMotionSettings: StopMotionFX { stopMotion ?? StopMotionFX() }
    var slowShutterSettings: SlowShutterFX { slowShutter ?? SlowShutterFX() }

    /// How the picture is held (Stop Motion, Slow Shutter), nil for the other effects.
    var steps: FrameSteps? {
        switch kind {
        case .stopMotion: return FrameSteps(fps: stopMotionSettings.fps)
        case .slowShutter:
            let s = slowShutterSettings
            let fps = min(max(s.fps, 1), 30)
            return FrameSteps(fps: fps, open: min(max(s.shutter, 0.1), 1) / fps)
        default: return nil
        }
    }
    var dadcamSettings: DadcamFX { dadcam ?? DadcamFX() }
    var contactSettings: ContactShadowFX { contact ?? ContactShadowFX() }
    var lowQualitySettings: LowQualityFX { lowQuality ?? LowQualityFX() }
    var lensSettings: LensBlurFX { lens ?? LensBlurFX() }
    var heliosSettings: HeliosFX { helios ?? HeliosFX() }
    var gaussianSettings: GaussianBlurFX { gaussian ?? GaussianBlurFX() }
    var invertSettings: InvertColorFX { invert ?? InvertColorFX() }
    var wiggleSettings: WiggleFX { wiggle ?? WiggleFX(hold: 0) }   // (none saved: as before Hold frames)
    var paperSettings: PaperFX { paper ?? PaperFX(rotation: PaperFX.singlesRotation, family: nil) }
    var distortionSettings: LensDistortionFX { distortion ?? LensDistortionFX() }
    var fisheyeSettings: FisheyeFX { fisheye ?? FisheyeFX() }

    /// Lens Blur and Helios: what the bokeh renderer draws; nil for the other effects.
    var bokeh: BokehParams? {
        switch kind {
        case .lensBlur: return lensSettings.params
        case .helios: return heliosSettings.params
        default: return nil
        }
    }

    /// Remembered as the settings to start with next time.
    func remember() {
        switch kind {
        case .cameraShake: FXMemory.save(shakeSettings, kind)
        case .censor, .censorBar: FXMemory.save(censorSettings.remembered, kind)
        case .vhs: FXMemory.save(vhsSettings, kind)
        case .dropShadow: FXMemory.save(shadowSettings, kind)
        case .stopMotion: FXMemory.save(stopMotionSettings, kind)
        case .slowShutter: FXMemory.save(slowShutterSettings, kind)
        case .dadcam: FXMemory.save(dadcamSettings, kind)
        case .contactShadow: FXMemory.save(contactSettings, kind)
        case .lowQuality: FXMemory.save(lowQualitySettings, kind)
        case .lensBlur: FXMemory.save(lensSettings, kind)
        case .helios: FXMemory.save(heliosSettings, kind)
        case .gaussianBlur: FXMemory.save(gaussianSettings, kind)
        case .invertColor: FXMemory.save(invertSettings, kind)
        case .wiggle: FXMemory.save(wiggleSettings, kind)
        case .paper: FXMemory.save(paperSettings, kind)
        case .lensDistortion: FXMemory.save(distortionSettings, kind)
        case .fisheye: FXMemory.save(fisheyeSettings, kind)
        }
    }
}

// MARK: Stack (iOS 1.5 13)

/// Several effects on one clip or layer: saved as `fx` (the first, all an older app or Android reads) and `moreFX`
/// (the rest, in order), so a project with one effect is saved exactly as before.
enum FXStack {
    static func joined(_ first: ClipFX?, _ more: [ClipFX]?) -> [ClipFX] {
        var all: [ClipFX] = []
        for f in (first.map { [$0] } ?? []) + (more ?? []) where !all.contains(where: { $0.kind == f.kind }) {
            all.append(f)   // one of each kind (a broken save with two keeps the first)
        }
        return all
    }

    static func split(_ all: [ClipFX]) -> (ClipFX?, [ClipFX]?) {
        let one = joined(nil, all)
        return (one.first, one.count > 1 ? Array(one.dropFirst()) : nil)
    }

    /// The effects on top, read one by one (one this app doesn't know is left out, the rest still open).
    static func decodeMore<K: CodingKey>(_ c: KeyedDecodingContainer<K>, forKey key: K) -> [ClipFX]? {
        guard var list = try? c.nestedUnkeyedContainer(forKey: key) else { return nil }
        var out: [ClipFX] = [], all = true
        while !list.isAtEnd {
            if let f = try? list.decode(ClipFX.self) { out.append(f) } else { all = false; _ = try? list.decode(ReadLog.Missed.self) }
        }
        // the whole list stays in the file as it was until the effects are changed here (KeepUnknown)
        if !all { _ = try? c.decode([ClipFX].self, forKey: key) }
        return out.isEmpty ? nil : out
    }

    /// Time effects (they hold the picture): only the first one in the order plays.
    static let timeKinds: Set<FXKind> = [.stopMotion, .slowShutter]

    /// How much work each effect is for the preview (roughly), for the "lots at once" note.
    static func weight(_ f: ClipFX) -> Int {
        switch f.kind {
        case .slowShutter, .dadcam: return 3
        case .censor, .censorBar, .lowQuality: return 2
        case .cameraShake: return f.shakeSettings.shutter > 1 ? 2 : 1
        case .lensBlur, .helios: return f.bokeh?.subject == nil ? 2 : 3
        case .vhs, .dropShadow, .contactShadow, .stopMotion, .gaussianBlur, .invertColor, .wiggle, .paper, .lensDistortion, .fisheye: return 1
        }
    }

    /// A short, non blocking note for effects that don't go well together (nil: all fine). English key, translated.
    static func warning(_ all: [ClipFX]) -> String? {
        let kinds = all.map(\.kind)
        if kinds.filter({ timeKinds.contains($0) }).count > 1 {
            return "Stop Motion and Slow Shutter both hold the picture: only the first one in the order plays."
        }
        if kinds.contains(.cameraShake), kinds.contains(.slowShutter) {
            return "With Camera Shake on, Slow Shutter only holds the frames, the shake makes the smear."
        }
        if all.map(weight).reduce(0, +) >= 6 {
            return "Lots of heavy effects at once: the preview may stutter. The export comes out fine."
        }
        return nil
    }
}

extension Array where Element == ClipFX {
    func first(_ kind: FXKind) -> ClipFX? { first { $0.kind == kind } }

    /// How the picture is held: the first time effect in the order (Stop Motion or Slow Shutter).
    var steps: FrameSteps? { lazy.compactMap(\.steps).first }

    /// Camera Shake's settings when it is on.
    var shake: CameraShakeFX? { first(.cameraShake)?.shakeSettings }
}

/// The settings each effect was last used with (app-wide, kept across restarts).
enum FXMemory {
    private static func key(_ kind: FXKind) -> String { "fxLast." + kind.rawValue }

    static func load<T: Decodable>(_ type: T.Type, _ kind: FXKind) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key(kind)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// Whether the settings kept for this effect say anything about `field` (ones from an older version don't know
    /// a newer slider).
    static func has(_ field: String, _ kind: FXKind) -> Bool {
        guard let d = UserDefaults.standard.data(forKey: key(kind)),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return o[field] != nil
    }

    static func save<T: Encodable>(_ value: T, _ kind: FXKind) {
        if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key(kind)) }
    }
}

// MARK: Camera shake motion (pure)

enum ShakeMotion {
    /// The shake at `t` seconds into the clip: offset (canvas fractions) and turn (radians).
    static func offset(_ s: CameraShakeFX, at t: Double) -> (x: Double, y: Double, rotation: Double) {
        let amp = max(0, min(1, s.intensity))
        guard amp > 0.0001 else { return (0, 0, 0) }
        let f = max(0, min(1, s.frequency))
        var x = 0.0, y = 0.0, r = 0.0
        switch s.style {
        case .handheld:
            // slow, smooth drift with a little jitter: a camera held in the hand
            let hz = 0.6 + f * 3.4
            x = noise(t * hz, s.seed, 0) * 0.025
            y = noise(t * hz, s.seed, 1) * 0.025
            r = noise(t * hz * 0.8, s.seed, 2)
        case .impact:
            // hits that ring out quickly: a fast shake that dies away, again and again
            let every = 1.6 - f * 1.2                      // seconds between hits
            let since = t.truncatingRemainder(dividingBy: every)
            let decay = exp(-since * 9)
            let hz = 12 + f * 14
            x = sin(2 * .pi * hz * since + phase(s.seed, 3)) * 0.05 * decay
            y = sin(2 * .pi * hz * 1.13 * since + phase(s.seed, 4)) * 0.05 * decay
            r = sin(2 * .pi * hz * 0.9 * since + phase(s.seed, 5)) * decay
        case .earthquake:
            // fast rumble that never settles
            let hz = 5 + f * 9
            x = noise(t * hz, s.seed, 6) * 0.03
            y = noise(t * hz, s.seed, 7) * 0.04
            r = noise(t * hz * 0.7, s.seed, 8)
        }
        let maxTurn = 2.5 * Double.pi / 180 * max(0, min(1, s.rotation))
        return (x * amp, y * amp, r * maxTurn * amp)
    }

    /// How much bigger the picture is drawn so its edges never show while it shakes.
    static func zoom(_ s: CameraShakeFX, aspect: Double) -> Double {
        guard s.autoZoom else { return 1 }
        let amp = max(0, min(1, s.intensity))
        let peak: Double
        switch s.style {
        case .handheld: peak = 0.025 * 1.6
        case .impact: peak = 0.05
        case .earthquake: peak = 0.04 * 1.6
        }
        let turn = 2.5 * Double.pi / 180 * max(0, min(1, s.rotation)) * amp
        // a turned frame needs to be bigger to cover the corners (both sides of the canvas)
        let a = max(aspect, 1 / max(aspect, 0.01))
        let turnCover = cos(turn) + a * sin(turn)
        return (1 + 2 * peak * amp) * turnCover
    }

    /// Smooth noise in -1...1 (a few sines with fixed odd ratios and the seed's phases): no repeats you can see.
    private static func noise(_ u: Double, _ seed: Int, _ channel: Int) -> Double {
        let a = sin(u * 1.0 + phase(seed, channel * 3))
        let b = sin(u * 2.31 + phase(seed, channel * 3 + 1)) * 0.5
        let c = sin(u * 5.17 + phase(seed, channel * 3 + 2)) * 0.25
        return (a + b + c) / 1.75
    }

    private static func phase(_ seed: Int, _ k: Int) -> Double {
        var h = UInt64(bitPattern: Int64(seed &* 7919 &+ k &* 104_729))
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        return Double(h % 10_000) / 10_000 * 2 * .pi
    }
}
