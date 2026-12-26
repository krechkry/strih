import Foundation

// Evening out the sharpness of a stabilized shot (iOS 1.6 01). A hand that shakes blurs some frames and leaves others
// sharp. In the footage the shake hides it; once the picture stands still, it flickers. The blurred frames borrow their
// fine detail from the finished frame before them and the sharpest ones are softened a little.
//
// Here is what is decided without the pictures (plain Doubles, for the other apps): which frame borrows from which, how
// one moved into the other, where the borrowing starts anew, how much each is softened. The pictures: `SteadyEvener`.

/// What evening out a clip needs to know. Made only when it is on and the clip was measured for it.
struct EvenSource: Hashable {
    /// By the picture, also when the clip goes by the gyro: it is the picture that is borrowed from.
    var motion: StabMotion
    /// Where the first and the last frame of the analysis are on the clip's (or the Stack's) time.
    var ends: [Double]
}

extension Stabilization {
    /// How sharp the frames are, measured later than the rest.
    mutating func take(sharp: String) {
        motion?.sharp = sharp
        gyro?.other?.sharp = sharp
    }
}

extension StabMotion {
    /// It was measured by a version that writes down how sharp each frame is.
    var hasSharpness: Bool {
        guard let s = sharp, readable else { return false }
        // (two bytes a frame here, eight in `times`)
        func bytes(_ s: String) -> Int { s.utf8.count / 4 * 3 - s.utf8.suffix(2).filter { $0 == UInt8(ascii: "=") }.count }
        return bytes(s) * 4 == bytes(times)
    }

    static func pack(sharp v: [Double]) -> String {
        v.map { UInt16(min(max($0.isFinite ? $0 * 64 : 0, 0), 65535)).littleEndian }.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString()
    }

    /// How sharp each frame is; nil when it wasn't measured.
    var sharpness: [Double]? {
        guard hasSharpness, let d = sharp.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return d.withUnsafeBytes { r in
            (0..<d.count / 2).map { Double(UInt16(littleEndian: r.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self))) / 64 }
        }
    }
}

/// The pictures one clip, layer or Stack shows, in order, and what evening them out does with each. It depends on nothing
/// but the project: an export of a part of the video, or one started somewhere else, makes the very same frames.
final class EvenPlan: @unchecked Sendable {
    /// One picture on the screen (held for more frames of the video when it is slowed down).
    struct Step {
        /// Which frame of the analysis it is, with a fraction for one made between two of them.
        var at: Double
        /// The first frame of the finished video that shows it.
        var first: Int
        /// It borrows nothing: another shot, a big jump, or a frame that is sharp enough by itself.
        var fresh = true
        /// Another shot or a big jump: nothing of the picture before belongs to it.
        var apart = true
        /// Where its points were in the picture before it (picture heights from the middle, y up).
        var back = Mat3.identity
        /// How much too sharp it is next to its neighbours, 0...1.
        var soft = 0.0
    }

    /// No picture borrows further back than this many, so that is the most an export of a part has to look back.
    static let reach = 48
    /// The borrowed detail fades by this much with every picture.
    static let fade = 0.98
    /// The points of the picture before are looked for this far at the most (picture heights).
    static let far = 0.3

    let aspect: Double
    /// When it comes on, seconds of the finished video.
    let begins: Double
    let steps: [Step]
    private let start: Int
    private let shown: [Int32]
    private let frame: Double
    /// Which picture is on the screen at a time of the video.
    private let place: (Double) -> Double

    /// `from`, `to`: when it is on, seconds of the finished video, whose frames come every `frame` seconds.
    /// `show`: which moment of the footage (or of the Stack) is shown at a time of the video, and whether that is a picture
    /// made between two frames of the footage (smooth slow motion, a Stack) and not one of them.
    init(_ s: EvenSource, from: Double, to: Double, frame: Double, show: @escaping (Double) -> (at: Double, between: Bool)) {
        let aspect = s.motion.aspect
        self.aspect = aspect
        begins = from
        self.frame = max(frame, 1e-4)
        start = Int(((from - 1e-4) / self.frame).rounded(.up))
        guard let (t, moves, sure) = s.motion.frames, let sharp = s.motion.sharpness, sharp.count == t.count, t.count > 1 else {
            (steps, shown, place) = ([], [], { _ in 0 })
            return
        }
        let ends = s.ends, place = { (time: Double) -> Double in
            let now = show(time)
            return Self.place(now.at, t, ends, between: now.between)
        }
        self.place = place
        // what is on the screen
        var steps: [Step] = [], shown: [Int32] = [], n = start
        while Double(n) * self.frame < to - 1e-4 {
            let at = place(Double(n) * self.frame)
            if steps.isEmpty || abs(steps[steps.count - 1].at - at) > 1e-4 { steps.append(Step(at: at, first: n)) }
            shown.append(Int32(steps.count - 1))
            n += 1
        }
        func crisp(_ x: Double) -> Double {
            let i = min(max(Int(x), 0), sharp.count - 1), j = min(i + 1, sharp.count - 1), f = x - Double(i)
            return max(sharp[i] + (sharp[j] - sharp[i]) * f, 0.02)
        }
        let own = steps.map { crisp($0.at) }
        // where the picture before can't help: another shot, or too far from it
        // (a frame whose move couldn't be measured may be another shot that nobody noticed)
        let basis = StabBasis(aspect: aspect), cuts = Set(s.motion.cuts), lost = t.indices.map { cuts.contains($0) || $0 > 0 && sure[$0] < 0.02 }
        for k in steps.indices.dropFirst() {
            let a = steps[k - 1].at, b = steps[k].at
            guard b > a, b - a < 12, !lost[min(Int(a + 1e-6) + 1, t.count - 1)...min(Int(b.rounded(.up)), t.count - 1)].contains(true) else { continue }
            let m = Self.way(a, b, moves, basis).inverse
            var most = 0.0
            for c in 0..<4 {
                let x = c % 2 == 0 ? -aspect / 2 : aspect / 2, y = c < 2 ? -0.5 : 0.5
                let p = m.apply(x, y)
                most = max(most, hypot(p.x - x, p.y - y))
            }
            guard most < Self.far else { continue }
            steps[k].back = m
            (steps[k].fresh, steps[k].apart) = (false, false)
        }
        // Somewhere it has to start anew, or a part of the video could never be made the same as the whole of it. It does
        // where nothing is lost by it: on a frame about as sharp as what it would have borrowed.
        var k = 0
        while k < steps.count {
            var end = k + 1
            while end < steps.count, !steps[end].fresh { end += 1 }
            var last = k
            while end - last > 1 {
                var have = own[last], best = (share: 0.0, at: -1), found = -1
                for j in (last + 1)..<min(end, last + Self.reach + 1) {
                    have *= Self.fade
                    let share = own[j] / max(have, own[j])
                    if j - last >= 12 {
                        if share > best.share { best = (share, j) }
                        if share > 0.97 { found = j; break }
                    }
                    have = max(have, own[j])
                }
                if found < 0 { if end - last <= Self.reach { break }; found = best.at }
                guard found > last else { break }
                steps[found].fresh = true
                last = found
            }
            // the sharpest ones: as soft as the middle one of their neighbours
            for i in k..<end {
                let near = own[max(k, i - 4)...min(end - 1, i + 4)].sorted()
                steps[i].soft = 1 - min(1, near[near.count / 2] / own[i])
            }
            k = end
        }
        self.steps = steps
        self.shown = shown
    }

    /// The picture on the screen at `time` of the video. nil: none of these (a playhead paused between two frames of the
    /// video, on one of the footage's own that the video skips).
    func step(at time: Double) -> Int? {
        let i = Int((time / frame + 0.02).rounded(.down)) - start
        guard !shown.isEmpty, i >= -1, i <= shown.count else { return nil }
        let k = Int(shown[min(max(i, 0), shown.count - 1)])
        return abs(place(time) - steps[k].at) < 1e-3 ? k : nil
    }

    /// When the video has to be started for the picture shown at `time` to come out as in the whole of it.
    func lead(_ time: Double) -> Double {
        let i = Int((time / frame + 0.02).rounded(.down)) - start
        guard !shown.isEmpty, i >= 0 else { return time }
        var k = Int(shown[min(i, shown.count - 1)])
        while k > 0, !steps[k].fresh { k -= 1 }
        return min(time, Double(steps[k].first) * frame)
    }

    /// Where moment `s` of the clip is in the analysis: the frame on the screen, or between which two it is.
    static func place(_ s: Double, _ t: [Double], _ ends: [Double], between: Bool) -> Double {
        let x = StabCurve.shown(StabCurve.measured(s, ends: ends, of: t)), i = SteadyCurve.index(at: x, in: t)
        guard between, i + 1 < t.count, t[i + 1] > t[i] else { return Double(i) }
        return Double(i) + min(max((x - t[i]) / (t[i + 1] - t[i]), 0), 1)
    }

    /// How the picture moved from place `a` of the analysis to place `b`.
    private static func way(_ a: Double, _ b: Double, _ moves: [StabVec], _ basis: StabBasis) -> Mat3 {
        var m = Mat3.identity, p = a
        while p < b - 1e-9 {
            let j = Int((p + 1e-9).rounded(.down)) + 1, e = min(Double(j), b)
            guard moves.indices.contains(j) else { break }
            m = basis.move(moves[j].times(e - p)).times(m)
            p = e
        }
        return m
    }
}
