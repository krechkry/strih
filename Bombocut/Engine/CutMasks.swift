import CoreGraphics
import CoreImage
import Foundation

/// What decides where the subject of the clip coming in is during a transition: which footage, from which moment
/// to which, and how it is placed on the canvas. The masks of Flash Mask and Subject Slide In are kept under it,
/// so trimming or slipping the clip, replacing it, its speed, placement, crop, stabilization... find them again
/// (before, only the clip and the place of the cut counted, and the old silhouette stayed). Color (Adjust, filter)
/// is left out on purpose: it doesn't move anybody, and its sliders shouldn't start a search at every step.
struct CutMaskKey: Hashable {
    /// The picture at one moment, every keyframe and curve already worked out.
    struct Moment: Hashable {
        var source: Double
        var transform: ClipTransform
        var opacity: Double
        var crop: CropRect?
        var stab: StabPose?
        var follow: [Double]
        var followMode: FollowMode?
        var anim: [Double]

        /// `source`: source seconds, `local`: seconds into the clip's own part, `length`: how long that part is.
        init(_ s: LookState, source: Double, local: Double, length: Double) {
            self.source = source
            let look = s.look(atSource: source)
            var tr = look.transform
            if let z = s.autoZoom { tr = z.apply(tr, at: min(max(local / max(length, 0.01), 0), 1)) }
            if let sp = s.spin { tr = sp.apply(tr, at: local) }
            transform = tr
            opacity = look.opacity
            crop = s.crop(atSource: source)
            stab = s.stab?.pose(at: source)
            let f = s.track?.follow(at: source)
            follow = f.map { [$0.now.x, $0.now.y, $0.start.x, $0.start.y, $0.fill ? 1 : 0, $0.span.x, $0.span.y, $0.grow]
                + ($0.hold.map { [$0.low.x, $0.low.y, $0.high.x, $0.high.y] } ?? []) } ?? []
            followMode = f?.mode
            if s.anim.isNone {
                anim = []
            } else {
                let a = s.anim.pose(local: local, length: length)
                anim = [a.dx, a.dy, a.scale, a.opacity]
            }
        }
    }

    /// A clip's or a Stack's picture: its settings that don't change in time, and its first and last moment in the
    /// transition and the one its still mask comes from (the last one tells speed, curve, reverse and the transition's length apart).
    struct Picture: Hashable {
        var first: Moment
        var still: Moment
        var last: Moment
        var fill: Bool
        var desqueeze: CGFloat
        var mask: SubjectMask?
        var key: ChromaKey?
        var fxs: [ClipFX]

        init(_ s: LookState, first: Moment, still: Moment, last: Moment) {
            self.first = first
            self.still = still
            self.last = last
            fill = s.fill
            desqueeze = s.desqueeze
            mask = s.mask
            key = s.key
            fxs = s.fxs
        }
    }

    var media: String
    var off: Bool
    var clip: Picture
    var stack: Picture?

    /// `info` and `state`: the clip coming in, its transition starts with it and lasts `length` seconds. `still`:
    /// how far into it the frame of the still mask is. `stack`:
    /// the Stack's layer drawn on it (nil when it goes on top of the whole transition).
    init(_ info: ClipRenderInfo, state: LookState, length: Double, still: Double = 0, stack l: StackStore.Layer? = nil) {
        media = info.media
        off = info.off
        let own = max(0.01, info.duration - info.lead - info.trail)
        func moment(_ u: Double) -> Moment {
            let held = info.steps?.held(u) ?? u
            return Moment(state, source: info.retime.source(atLocal: held), local: held - info.lead, length: own)
        }
        clip = Picture(state, first: moment(0), still: moment(still), last: moment(length))
        if let l {
            let s = LookState(l)
            func at(_ u: Double) -> Moment {
                let t = info.start + u - l.start
                return Moment(s, source: t, local: t, length: max(l.duration, 0.01))
            }
            stack = Picture(s, first: at(0), still: at(still), last: at(length))
        }
    }
}

extension LookState {
    /// A Stack's layer as a look on Stack time.
    init(_ l: StackStore.Layer) {
        let s = l.stack
        self.init(fill: false, look: s.look, keyframes: s.keyframes, stab: l.stab, track: l.track, mask: s.mask,
                  anim: s.anim, autoZoom: s.autoZoom, crop: s.crop, key: s.key,
                  spin: s.spinTrigger.map { SpinPlan(trigger: $0) }, fxs: s.shownFXs)
    }

    /// The same look without its color (Adjust, filter and the way it mixes with the background): what the subject is searched in.
    var uncolored: LookState {
        var s = self
        s.look.effects = Effects()
        for i in s.keyframes.indices { s.keyframes[i].look.effects = Effects() }
        s.filter = nil
        s.blend = .normal
        return s
    }
}

/// What the mask transitions need to know about the clip coming in.
struct CutMaskSource {
    /// The transition (its clip, preview or export): one mask is kept for each.
    var slot: String
    var key: AnyHashable
    /// The clip's picture in the frame the still mask comes from, whichever frame is being drawn, and where in the
    /// transition that frame is. Made only when the mask has to be found. nil: not available, the frame being drawn
    /// is used.
    var still: (() -> CIImage)?
    var stillAt = 0.0
    /// The clip's picture in the frame being drawn (nil: what is drawn).
    var now: (() -> CIImage)?
    var frame = 1.0 / 30
    var preview = false
}

/// The masks that follow the clip through a transition, frame by frame: the last one found is kept for each, for
/// frames right next to it where Vision loses the subject, and for a preview that can't keep up.
final class LiveCutMasks: @unchecked Sendable {
    private struct Found {
        var key: AnyHashable
        var mask: CIImage
        var at: Double
        var cost: Double
    }

    private let lock = NSLock()
    private var found: [String: Found] = [:]
    private var order: [String] = []
    private var playing = false
    private var lagging = false

    /// How far (seconds) a mask may be from a frame where nobody is found. Farther is another place in the clip.
    static let near = 0.2
    /// The most frames in a row a playing preview shows the mask before.
    static let mostLate = 3

    /// The editor's player started or stopped. True when the picture it stopped on has an older mask: draw it again.
    func setPlaying(_ on: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        playing = on
        defer { lagging = false }
        return !on && lagging
    }

    /// The mask `at` seconds into the transition: `make`'s, the one already found for this very frame, or the last
    /// one when nobody is found here and it is near. nil: nobody. `start`: a mask known before the first frame.
    /// `frame` (a preview; nil in the export, where every frame gets its own): how long a frame may take. While the
    /// preview plays and searching takes longer, the frames in between keep the mask before instead of stuttering.
    func mask(_ slot: String, _ key: AnyHashable, at: Double, start: (mask: CIImage, at: Double)?, frame: Double?,
              clock: () -> Double = { ProcessInfo.processInfo.systemUptime }, make: () -> CIImage?) -> CIImage? {
        lock.lock()
        var had = found[slot].flatMap { $0.key == key ? $0 : nil }
        let late: Int
        if let frame, playing, let h = had { late = min(Self.mostLate, Int(h.cost / max(frame * 0.7, 1e-3))) } else { late = 0 }
        if let h = had, let frame, late > 0, at > h.at, at - h.at < (Double(late) + 0.5) * frame {
            lagging = true
            lock.unlock()
            return h.mask
        }
        lock.unlock()
        if let h = had, abs(h.at - at) < 1e-4 { return h.mask }
        if let start, abs(start.at - at) < 1e-4 {
            keep(slot, Found(key: key, mask: start.mask, at: at, cost: had?.cost ?? 0))
            return start.mask
        }
        let t0 = clock()
        if let m = make() {
            keep(slot, Found(key: key, mask: m, at: at, cost: clock() - t0))
            return m
        }
        // lost here: the nearest mask known, when it is near
        if let start, abs(start.at - at) < abs((had?.at ?? .infinity) - at) {
            had = Found(key: key, mask: start.mask, at: start.at, cost: 0)
        }
        guard let h = had, abs(h.at - at) <= Self.near else { return nil }
        return h.mask
    }

    private func keep(_ slot: String, _ f: Found) {
        lock.lock()
        defer { lock.unlock() }
        if found[slot] == nil { order.append(slot) }
        found[slot] = f
        lagging = false
        if order.count > CutMasks.limit { found[order.removeFirst()] = nil }
    }
}

/// The masks found for transitions: one per transition, replaced when its key changes (so trimming back and forth
/// doesn't pile them up), and at most 24 transitions.
final class CutMasks: @unchecked Sendable {
    private let lock = NSLock()
    private var found: [String: (key: AnyHashable, mask: CIImage)] = [:]
    private var order: [String] = []
    static let limit = 24

    var count: Int { lock.lock(); defer { lock.unlock() }; return found.count }

    private func get(_ slot: String, _ key: AnyHashable) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let f = found[slot], f.key == key else { return nil }
        return f.mask
    }

    func set(_ slot: String, _ key: AnyHashable, _ mask: CIImage) {
        lock.lock()
        defer { lock.unlock() }
        if found[slot] == nil { order.append(slot) }
        found[slot] = (key, mask)
        if order.count > Self.limit { found[order.removeFirst()] = nil }
    }

    /// The mask kept for this transition as it is now, or `make`'s. Nobody found is an answer too (kept as an
    /// empty picture, returned as nil) until the key changes.
    func mask(_ slot: String, _ key: AnyHashable, make: () -> CIImage?) -> CIImage? {
        let m: CIImage
        if let had = get(slot, key) {
            m = had
        } else {
            m = make() ?? CIImage.empty()
            set(slot, key, m)
        }
        return m.extent.isEmpty ? nil : m
    }
}
