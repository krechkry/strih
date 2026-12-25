import SwiftUI

// The little film of the hello page (third round with Krystof 2026-12-23): a clip shoots in, Bombo Jr. jumps on it and
// cuts it where he lands, lands on one piece and it turns lime, flies under and over it and leaves sound and overlays
// behind him. It rests for half a second and all of it is sent off to the right. Then again.
// Everything hangs on springs. It's worked out once, step by step, and then only played, so any moment can be drawn.

/// Sizes are in points of an iPhone (the timeline is 320 wide); the drawing scales them. Zero is the clip's top left.
struct WelcomeFilm {
    /// One soft piece on the timeline.
    struct Piece: Equatable {
        enum Row: Int { case over, clip, sound, sound2 }
        var row = Row.clip
        var left: CGFloat = 0, right: CGFloat = 0
        /// The middle, and the height.
        var y: CGFloat = 0, tall: CGFloat = 0
        var turn: CGFloat = 0
        /// Pressed in at this part of its width.
        var dent: CGFloat = 0, dentAt: CGFloat = 0.5
        /// Its top hangs back when it moves fast.
        var lean: CGFloat = 0
        /// 0: a fresh cut, square, 1: round.
        var roundLeft: CGFloat = 1, roundRight: CGFloat = 1
        /// How far lime has spread from where he landed.
        var lime: CGFloat = 0, limeAt: CGFloat = 0.5
    }

    /// Bombo Jr. His soft body follows the path he flies (`Shape`). Nothing here is an angle that could flip over, so any
    /// two moments can be mixed.
    struct Ball: Equatable {
        var at = CGPoint.zero
        /// How much longer he is along the line he flies. The length is the amount (0.2: a fifth), the angle is twice
        /// the angle of the line, so there and back is the same.
        var pull = CGVector.zero
        /// The bend of his path: it points to the middle of the curve, as long as 1 / its radius.
        var bend = CGVector.zero
        /// Pressed down (0.25: a quarter lower and that much wider). Below zero he reaches up.
        var press: CGFloat = 0
        /// How flat his bottom sits on what he stands on. Nothing in the air.
        var flat: CGFloat = 0
        var look = CGVector(dx: 0, dy: 0.4)
        var happy = false

        /// Where a point of the round ball (measured from its middle) is on his body. The area stays the same.
        func place(_ p: CGPoint) -> CGPoint {
            let r = WelcomeFilm.radius
            // pressed: the bottom stays where it was, the rest comes down to it
            let tall = (1 - press) / (1 - flat / 2)
            let wide = 1 / (tall * (1 - flat * 3 / 8))
            let low = max(0, p.y / r)
            let x = p.x * wide
            let y = p.y * (1 - flat * low * low) * tall + r - r * (1 - flat) * tall
            // stretched along his line and squeezed across it
            let s = hypot(pull.dx, pull.dy), line = atan2(pull.dy, pull.dx) / 2
            let ex = cos(line), ey = sin(line)
            let u = (x * ex + y * ey) * (1 + s), w = (y * ex - x * ey) / (1 + s)
            // and that line bent the way he flies
            let curve = bend.dy * ex - bend.dx * ey
            let turned = curve * u, half = Self.sinc(turned / 2)
            let along = u * Self.sinc(turned) - w * sin(turned)
            let across = w * cos(turned) + u * turned / 2 * half * half
            return CGPoint(x: along * ex - across * ey, y: along * ey + across * ex)
        }

        private static func sinc(_ x: CGFloat) -> CGFloat { abs(x) < 0.0001 ? 1 : sin(x) / x }
    }

    struct Frame: Equatable {
        var pieces: [Piece] = []
        var ball = Ball()
    }

    static let width: CGFloat = 320, height: CGFloat = 62, gap: CGFloat = 6
    /// Between the rows, and how tall the others are.
    static let space: CGFloat = 8, low: CGFloat = 26
    static let radius = HelperBall.ballSize / 2

    static func middle(_ row: Piece.Row) -> CGFloat {
        switch row {
        case .over: return -space - low / 2
        case .clip: return height / 2
        case .sound: return height + space + low / 2
        case .sound2: return height + space * 2 + low * 1.5
        }
    }

    /// Where he lands: the first three cut the clip, the last one colours what he lands on.
    static let cuts: [CGFloat] = [86, 192, 262]
    static let colored: CGFloat = 139

    /// The rest of the timeline, in the order he leaves it behind: right to left under the clips, left to right over them.
    private static let sounds: [Piece] = [
        Piece(row: .sound, left: 150, right: 323), Piece(row: .sound2, left: 86, right: 236, lime: 1), Piece(row: .sound, left: -3, right: 142),
    ]
    private static let overlays: [Piece] = [
        Piece(row: .over, left: 24, right: 128), Piece(row: .over, left: 170, right: 292, lime: 1),
    ]

    // MARK: times

    enum Times {
        static let ball = 0.1
        static let landings = [1.46, 1.96, 2.46]
        static let color = 3.06
        /// He's off again, under the clips.
        static let off = 3.18
        /// The whole timeline stands still for half a second, takes a breath and it's gone.
        static let whole = 5.0
        static let breath = whole + 0.5
        static let send = breath + 0.24
        static let end = send + 0.43
    }

    /// The word for what's going on: when it comes and when the next one takes its place.
    static let words: [(from: Double, to: Double)] = [(0.04, 1.42), (1.42, 2.8), (2.8, 4.82), (4.82, Times.end)]

    // MARK: playing

    static let rate = 120.0
    let frames: [Frame]

    /// `edge`: from the middle to the side of the screen.
    init(edge: CGFloat) {
        var maker = Maker(edge: edge)
        frames = maker.film()
    }

    /// One moment, between two worked out ones.
    func frame(at t: Double) -> Frame {
        let p = min(max(0, t), Times.end) * Self.rate
        let i = min(Int(p), frames.count - 1), j = min(i + 1, frames.count - 1)
        return Self.between(frames[i], frames[j], CGFloat(p - Double(i)))
    }

    private static func between(_ a: Frame, _ b: Frame, _ k: CGFloat) -> Frame {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        // cut, or something came: no way between
        guard a.pieces.count == b.pieces.count else { return a }
        var f = a
        for i in f.pieces.indices {
            let p = a.pieces[i], q = b.pieces[i]
            f.pieces[i].left = mix(p.left, q.left); f.pieces[i].right = mix(p.right, q.right)
            f.pieces[i].y = mix(p.y, q.y); f.pieces[i].tall = mix(p.tall, q.tall)
            f.pieces[i].turn = mix(p.turn, q.turn); f.pieces[i].dent = mix(p.dent, q.dent)
            f.pieces[i].lean = mix(p.lean, q.lean); f.pieces[i].lime = mix(p.lime, q.lime)
        }
        f.ball.at = CGPoint(x: mix(a.ball.at.x, b.ball.at.x), y: mix(a.ball.at.y, b.ball.at.y))
        f.ball.pull = CGVector(dx: mix(a.ball.pull.dx, b.ball.pull.dx), dy: mix(a.ball.pull.dy, b.ball.pull.dy))
        f.ball.bend = CGVector(dx: mix(a.ball.bend.dx, b.ball.bend.dx), dy: mix(a.ball.bend.dy, b.ball.bend.dy))
        f.ball.press = mix(a.ball.press, b.ball.press)
        f.ball.flat = mix(a.ball.flat, b.ball.flat)
        f.ball.look = CGVector(dx: mix(a.ball.look.dx, b.ball.look.dx), dy: mix(a.ball.look.dy, b.ball.look.dy))
        return f
    }

    /// Far enough for all of it to be outside.
    static func far(_ edge: CGFloat) -> CGFloat { edge + width / 2 + 40 }

    /// The whole timeline being sent off: a breath to the left, then faster and faster to the right.
    static func sent(_ t: Double, far: CGFloat) -> CGFloat {
        if t <= Times.breath { return 0 }
        let breath: CGFloat = -20
        if t < Times.send {
            let p = CGFloat((t - Times.breath) / (Times.send - Times.breath))
            return breath * p * p * (3 - 2 * p)
        }
        let p = CGFloat((t - Times.send) / 0.36)
        return breath + (far - breath) * p * p
    }

    // MARK: still pictures (Reduce Motion)

    /// One step as it looks when nothing moves.
    static func still(_ step: Int) -> Frame {
        var f = Frame()
        let ends = step == 0 ? [0, width] : [0] + cuts + [width]
        for i in 0..<ends.count - 1 {
            let push = step == 0 ? 0 : (CGFloat(i) - CGFloat(ends.count - 2) / 2) * gap
            var p = Piece(row: .clip, left: ends[i] + push, right: ends[i + 1] + push, y: middle(.clip), tall: height)
            if step >= 2, i == 1 { p.lime = 1 }
            f.pieces.append(p)
        }
        if step >= 2 {
            for var p in sounds + overlays { p.y = middle(p.row); p.tall = low; f.pieces.append(p) }
        }
        f.ball.at = step < 2 ? CGPoint(x: step == 0 ? 60 : cuts[1], y: -radius - (step == 0 ? 34 : 0)) : CGPoint(x: 148, y: -radius)
        f.ball.happy = step == 3
        return f
    }

    // MARK: his body

    /// What his body does, from the path that is already known: longer the faster he goes, bent as the path bends,
    /// pressed when he lands. No springs, so nothing swings on by itself.
    enum Shape {
        /// He stood on the clips from then till then and hit them this fast.
        struct Landing { var at: Double, off: Double, hit: CGFloat }

        /// A fifth longer at his fastest (1300 points a second), next to nothing at the top of a jump.
        static func longer(_ speed: CGFloat) -> CGFloat { 0.24 * speed * speed / (speed * speed + 650 * 650) }

        /// How far he's pressed down when he hits something.
        static func pressed(_ hit: CGFloat) -> CGFloat { min(0.3, max(0.12, hit / 1800)) }

        /// His feet stay on the clip a moment longer than his middle, that's how he reaches up.
        static let feet = 0.0225
        private static let up: CGFloat = 0.13
        private static let catchUp = 0.045

        static func apply(_ frames: inout [Frame], floors: [CGFloat], landings: [Landing], hops: [Double]) {
            let n = frames.count, rate = CGFloat(WelcomeFilm.rate)
            for i in 0..<n {
                let t = Double(i) / WelcomeFilm.rate
                for l in landings where t > l.off && t < l.off + feet + catchUp {
                    let k = 1 - ease((t - l.off - feet) / catchUp)
                    let from = frames[Int((l.off * WelcomeFilm.rate).rounded(.down))].ball.at.x
                    frames[i].ball.at.x += (from - frames[i].ball.at.x) * k
                    frames[i].ball.at.y += (floors[i] - WelcomeFilm.radius - frames[i].ball.at.y) * k
                }
                let down = landings.map { press($0, t) }.reduce(0, +)
                frames[i].ball.press = down + hops.map { crouch(t - $0) }.reduce(0, +)
                frames[i].ball.flat = max(0, down)
            }
            // his speed over some 60 thousandths of a second: enough for no jerk, too short to lag behind
            let at = frames.map(\.ball.at)
            func speed(_ i: Int) -> CGVector {
                let a = at[max(0, i - 1)], b = at[min(n - 1, i + 1)]
                return CGVector(dx: (b.x - a.x) * rate / 2, dy: (b.y - a.y) * rate / 2)
            }
            let reach = 5
            let weights = (-reach...reach).map { pow(cos(CGFloat($0) / CGFloat(reach + 1) * .pi / 2), 2) }
            let whole = weights.reduce(0, +)
            let going: [CGVector] = (0..<n).map { i in
                var v = CGVector.zero
                for (k, w) in weights.enumerated() {
                    let s = speed(min(n - 1, max(0, i + k - reach)))
                    v.dx += s.dx * w / whole; v.dy += s.dy * w / whole
                }
                return v
            }
            for i in 0..<n {
                let v = going[i], square = v.dx * v.dx + v.dy * v.dy
                guard square > 1 else { continue }
                // on the clip he's only pressed, and a push has no curve
                let t = Double(i) / WelcomeFilm.rate
                let free = 1 - (landings.map { within(t, $0.at - 0.02, $0.at + 0.005, $0.off + feet, $0.off + feet + 0.05) }.max() ?? 0)
                let pushed = hops.map { within(t, $0 - 0.06, $0 - 0.03, $0 + 0.03, $0 + 0.06) }.max() ?? 0
                let s = longer(square.squareRoot()) * free
                frames[i].ball.pull = CGVector(dx: s * (v.dx * v.dx - v.dy * v.dy) / square, dy: s * 2 * v.dx * v.dy / square)
                // the curve he's flying: how fast his direction turns against how fast he goes
                let a = going[max(0, i - 1)], b = going[min(n - 1, i + 1)]
                let turn = CGVector(dx: (b.dx - a.dx) * rate / 2, dy: (b.dy - a.dy) * rate / 2)
                let forward = (turn.dx * v.dx + turn.dy * v.dy) / square
                var bend = CGVector(dx: (turn.dx - v.dx * forward) / square, dy: (turn.dy - v.dy * forward) / square)
                // a slow ball is round, and nobody bends tighter than his own size
                let tight = hypot(bend.dx, bend.dy) * WelcomeFilm.radius / 0.8
                let slow = square * square / (square * square + pow(330, 4))
                let k = slow / (1 + tight * tight).squareRoot() * free * (1 - pushed)
                bend.dx *= k; bend.dy *= k
                frames[i].ball.bend = bend
            }
        }

        /// Down as he hits it, up again as he pushes off, one small reach up and round.
        static func press(_ l: Landing, _ t: Double) -> CGFloat {
            let since = t - l.at
            guard since > 0 else { return 0 }
            let most = pressed(l.hit), length = l.off - l.at
            let down = 0.02, push = max(down, length - 0.012), free = length + feet
            if since < down { return most * CGFloat(sin(since / down * .pi / 2)) }
            if since < free { return most - (most + up) * ease((since - push) / (free - push)) }
            return -up * (1 - ease((since - free) / 0.11))
        }

        /// He ducks before he jumps from where he floats.
        static func crouch(_ t: Double) -> CGFloat {
            if t < -0.03 { return 0.15 * ease((t + 0.15) / 0.12) }
            if t < 0.05 { return 0.15 - (0.15 + up) * ease((t + 0.03) / 0.08) }
            return -up * (1 - ease((t - 0.05) / 0.11))
        }

        /// 1 between `b` and `c`, nothing before `a` and after `d`.
        private static func within(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> CGFloat {
            ease((t - a) / (b - a)) * (1 - ease((t - c) / (d - c)))
        }

        private static func ease(_ x: Double) -> CGFloat {
            let p = CGFloat(min(1, max(0, x)))
            return p * p * (3 - 2 * p)
        }
    }

    // MARK: working it out

    /// A value on a spring.
    private struct Wire {
        var x: CGFloat
        var v: CGFloat = 0
        mutating func step(to want: CGFloat, k: CGFloat, zeta: CGFloat, h: CGFloat) { HelperBall.spring(&x, &v, to: want, k: k, zeta: zeta, h: h) }
    }

    /// A piece with all its springs. Its two ends move on their own, so it stretches, squashes and settles by itself.
    private struct Body {
        var piece: Piece
        var left: Wire, right: Wire
        var wantLeft: CGFloat, wantRight: CGFloat
        /// How wide it is when nothing pulls it.
        var calm: CGFloat
        var y = Wire(x: 0), turn = Wire(x: 0), dent = Wire(x: 0), lean = Wire(x: 0)
        var tall = Wire(x: 1), thin = Wire(x: 1), lime = Wire(x: 0)
        var roundLeft = Wire(x: 1), roundRight = Wire(x: 1)
        var wantLime: CGFloat = 0
        /// The clip on its way in is on softer springs than the pieces.
        var k: CGFloat = 300, zeta: CGFloat = 0.42
        /// The left end sets off a moment after the right one.
        var leftFrom = 0.0
        /// Pulled out behind him: this end follows him until it's where it belongs.
        var pulled: Int = 0
        /// The middle a step ago, for its speed.
        var was: CGFloat?

        mutating func step(_ t: Double, h: CGFloat, ball: CGPoint) {
            var wl = wantLeft, wr = wantRight
            if pulled < 0 { if ball.x > wantLeft + 10 { wl = min(right.x - 4, ball.x) } else { pulled = 0 } }
            if pulled > 0 { if ball.x < wantRight - 10 { wr = max(left.x + 4, ball.x) } else { pulled = 0 } }
            if t >= leftFrom { left.step(to: wl, k: k, zeta: zeta, h: h) }
            right.step(to: wr, k: k, zeta: zeta, h: h)
            y.step(to: 0, k: 320, zeta: 0.34, h: h)
            turn.step(to: 0, k: 260, zeta: 0.3, h: h)
            dent.step(to: 0, k: 380, zeta: 0.26, h: h)
            tall.step(to: 1, k: 320, zeta: 0.42, h: h)
            lime.step(to: wantLime, k: 130, zeta: 0.9, h: h)
            roundLeft.step(to: 1, k: 420, zeta: 0.8, h: h)
            roundRight.step(to: 1, k: 420, zeta: 0.8, h: h)
        }

        /// What gets drawn. `off`: how far each end has been sent.
        mutating func drawn(h: CGFloat, off: (CGFloat) -> CGFloat) -> Piece {
            var p = piece
            p.left = left.x + off(left.x); p.right = max(p.left + 0.5, right.x + off(right.x))
            let middle = (p.left + p.right) / 2
            let speed = was.map { (middle - $0) / h } ?? 0
            was = middle
            lean.step(to: min(0.3, max(-0.3, speed / 5200)), k: 240, zeta: 0.32, h: h)
            // pulled wide it gets thin, pushed together it bulges
            thin.step(to: pulled == 0 ? min(1.3, max(0.72, (calm / max(1, p.right - p.left)).squareRoot())) : 1, k: 520, zeta: 0.6, h: h)
            let height = piece.row == .clip ? WelcomeFilm.height : WelcomeFilm.low
            p.tall = max(0.5, height * tall.x * thin.x)
            p.y = WelcomeFilm.middle(piece.row) + y.x
            p.turn = turn.x; p.dent = dent.x; p.lean = lean.x
            p.lime = max(0, lime.x)
            p.roundLeft = min(1, max(0, roundLeft.x)); p.roundRight = min(1, max(0, roundRight.x))
            return p
        }
    }

    private struct Maker {
        let edge: CGFloat
        var t = 0.0
        var bodies: [Body] = []
        var waiting: [Piece] = []

        var ball = Ball()
        var vel = CGVector.zero
        /// Which way he flies, for his eyes (`HelperBall.turn`).
        var angle: CGFloat = 0
        /// Up in the air he falls (`gravity`), on the way somewhere he flies like in the guides.
        var falling = false
        /// Standing on the clips until then.
        var standing: Double?
        var goal = CGPoint.zero
        /// For his body: when he stood on what, and when he jumps in the air.
        var landings: [Shape.Landing] = [], hops: [Double] = []
        var plan: [(at: Double, what: (inout Maker) -> Void)] = []

        /// The one of his hops in the guides (`BomboJump`: 46 points up and down again in 0.44 s).
        static let gravity: CGFloat = 1900
        static let contact = 0.06

        init(edge: CGFloat) {
            self.edge = edge
            let out = WelcomeFilm.width / 2 + edge + 6
            // the clip, still outside on the left
            var clip = Body(piece: Piece(), left: Wire(x: -out), right: Wire(x: -out + WelcomeFilm.width), wantLeft: 0, wantRight: WelcomeFilm.width, calm: WelcomeFilm.width)
            clip.k = 150; clip.zeta = 0.66; clip.leftFrom = 0.045
            bodies = [clip]
            waiting = WelcomeFilm.sounds + WelcomeFilm.overlays
            ball.at = CGPoint(x: WelcomeFilm.width / 2 - edge - WelcomeFilm.radius * 2, y: 30)
            goal = ball.at
            script()
        }

        mutating func script() {
            let r = WelcomeFilm.radius, cuts = WelcomeFilm.cuts, times = Times.landings
            func at(_ t: Double, _ what: @escaping (inout Maker) -> Void) { plan.append((t, what)) }
            func fly(_ t: Double, _ x: CGFloat, _ y: CGFloat) { at(t) { $0.falling = false; $0.goal = CGPoint(x: x, y: y) } }
            // after the clip, over it to the other end and back, to have a look
            fly(Times.ball, 210, -58)
            fly(0.52, 62, -66)
            at(times[0] - 0.36) { $0.hops.append($0.t); $0.jump(to: cuts[0], in: 0.36) }
            for i in cuts.indices {
                at(times[i]) { $0.land(cutting: true) }
                if i + 1 < cuts.count { at(times[i] + Self.contact) { $0.jump(to: cuts[i + 1], in: times[i + 1] - times[i] - Self.contact) } }
            }
            // the big one, back to the middle
            at(times[2] + Self.contact) { $0.jump(to: WelcomeFilm.colored, in: Times.color - times[2] - Self.contact) }
            at(Times.color) { $0.land(cutting: false) }
            // off to the right, around the end, under the clips to the left, around and over them back
            at(Times.off) { m in
                m.leaveFloor(); m.falling = false
                m.vel = CGVector(dx: 330, dy: -560)
                m.goal = CGPoint(x: 318, y: -40)
            }
            let low = (WelcomeFilm.middle(.sound) + WelcomeFilm.middle(.sound2)) / 2
            fly(3.4, 352, 56)
            fly(3.57, 250, low + 14)
            fly(3.72, 40, low)
            fly(3.98, -40, 40)
            fly(4.13, 10, -46)
            fly(4.26, 150, WelcomeFilm.middle(.over))
            fly(4.38, 320, WelcomeFilm.middle(.over))
            fly(4.64, 231, -34 - r - 12)
            at(4.92) { $0.ball.happy = true; $0.vel.dy -= 400; $0.hops.append($0.t) }
            // he leans back with the rest and goes after it
            fly(Times.breath, 196, -34 - r - 8)
            fly(Times.send + 0.11, WelcomeFilm.width / 2 + edge + 160, -34 - r)
            plan.sort { $0.at < $1.at }
        }

        // MARK: Bombo Jr.

        /// A jump that comes down at `x` after `time`.
        mutating func jump(to x: CGFloat, in time: Double) {
            leaveFloor(); falling = true
            let s = CGFloat(time), floor = -WelcomeFilm.radius
            vel = CGVector(dx: (x - ball.at.x) / s, dy: (floor - ball.at.y) / s - Self.gravity * s / 2)
        }

        mutating func leaveFloor() {
            if standing != nil { landings[landings.count - 1].off = t }
            standing = nil
        }

        mutating func land(cutting: Bool) {
            falling = false; standing = ball.at.x
            let x = ball.at.x, hit = vel.dy
            vel = .zero
            landings.append(Shape.Landing(at: t, off: t, hit: hit))
            angle = .pi / 2
            ball.look = CGVector(dx: 0, dy: 1)
            if cutting { cut(at: x, hit) } else { press(at: x, hit) }
        }

        /// The clip under him falls apart: the halves jump away from each other and break inwards, the rest makes room.
        mutating func cut(at x: CGFloat, _ hit: CGFloat) {
            guard let i = bodies.firstIndex(where: { $0.piece.row == .clip && $0.left.x < x && $0.right.x > x }) else { return }
            var a = bodies[i], b = bodies[i]
            a.right.x = x; b.left.x = x
            a.roundRight = Wire(x: 0); b.roundLeft = Wire(x: 0)
            bodies.replaceSubrange(i...i, with: [a, b])
            let clips = bodies.filter { $0.piece.row == .clip }.count
            let ends = [0] + WelcomeFilm.cuts.prefix(clips - 1) + [WelcomeFilm.width]
            for n in 0..<clips {
                let push = (CGFloat(n) - CGFloat(clips - 1) / 2) * WelcomeFilm.gap
                bodies[n].wantLeft = ends[n] + push; bodies[n].wantRight = ends[n + 1] + push
                bodies[n].calm = ends[n + 1] - ends[n]
                bodies[n].k = 300; bodies[n].zeta = 0.62; bodies[n].leftFrom = 0
                let side: CGFloat = n <= i ? -1 : 1
                let away = n <= i ? i - n : n - i - 1
                let near = pow(0.45, CGFloat(away))
                // the end he hit goes first
                if side < 0 { bodies[n].right.v -= 380 * near; bodies[n].left.v -= 200 * near } else { bodies[n].left.v += 380 * near; bodies[n].right.v += 200 * near }
                bodies[n].y.v += hit * 0.42 * near
                bodies[n].turn.v -= side * 175 / (bodies[n].calm / 2 + 34) * near
            }
        }

        /// He lands in the middle of one: it bends under him, lime spreads from there, the ones beside it move over.
        mutating func press(at x: CGFloat, _ hit: CGFloat) {
            guard let i = bodies.firstIndex(where: { $0.piece.row == .clip && $0.left.x < x && $0.right.x > x }) else { return }
            let part = (x - bodies[i].left.x) / (bodies[i].right.x - bodies[i].left.x)
            bodies[i].piece.dentAt = part; bodies[i].piece.limeAt = part
            bodies[i].dent.v += hit * 0.62
            bodies[i].y.v += hit * 0.34
            bodies[i].left.v -= 170; bodies[i].right.v += 170
            bodies[i].wantLime = 1; bodies[i].lime.v = 5
            for n in bodies.indices where n != i && bodies[n].piece.row == .clip {
                let side: CGFloat = n < i ? -1 : 1
                let near = pow(0.55, CGFloat(abs(n - i) - 1))
                bodies[n].left.v += side * 150 * near; bodies[n].right.v += side * 150 * near
                bodies[n].y.v -= hit * 0.1 * near
                bodies[n].turn.v += side * 0.8 * near
            }
        }

        /// How high the clips are at `x` right now.
        func floor(_ x: CGFloat) -> CGFloat {
            var tops: [CGFloat] = []
            for b in bodies where b.piece.row == .clip && b.left.x - 14 < x && b.right.x + 14 > x {
                let middle = (b.left.x + b.right.x) / 2
                tops.append(b.y.x + b.dent.x + (min(b.right.x, max(b.left.x, x)) - middle) * tan(b.turn.x))
            }
            return tops.isEmpty ? 0 : tops.reduce(0, +) / CGFloat(tops.count)
        }

        /// Whatever he has just flown past comes out behind him.
        mutating func leave() {
            guard t > Times.off, let next = waiting.first else { return }
            let over = next.row == .over
            guard over ? ball.at.y < 0 && vel.dx > 0 && ball.at.x > next.left + 8 : ball.at.y > WelcomeFilm.height && ball.at.x < next.right - 8 else { return }
            waiting.removeFirst()
            let from = over ? next.left : next.right
            var b = Body(piece: next, left: Wire(x: from - 2), right: Wire(x: from + 2), wantLeft: next.left, wantRight: next.right, calm: next.right - next.left)
            b.k = 260; b.zeta = 0.5
            b.pulled = over ? 1 : -1
            if over { b.right.v = vel.dx } else { b.left.v = vel.dx }
            b.tall = Wire(x: 0.25, v: 6)
            b.y = Wire(x: over ? 5 : -5)
            b.wantLime = next.lime > 0 ? 1 : 0
            b.lime = Wire(x: b.wantLime); b.piece.limeAt = over ? 0 : 1
            bodies.append(b)
        }

        // MARK: the clock

        mutating func film() -> [Frame] {
            let fine = 4, h = CGFloat(1 / (WelcomeFilm.rate * Double(fine)))
            let count = Int((Times.end * WelcomeFilm.rate).rounded(.up)) + 1
            var out: [Frame] = []
            out.reserveCapacity(count)
            var floors: [CGFloat] = []
            for n in 0..<count {
                out.append(frame(h: CGFloat(1 / WelcomeFilm.rate)))
                floors.append(floor(ball.at.x))
                for _ in 0..<fine {
                    t += Double(h)
                    while let next = plan.first, next.at <= t { plan.removeFirst(); next.what(&self) }
                    move(h)
                }
                if n % 2 == 0, standing == nil { HelperBall.turn(&angle, &ball.look, going: vel) }
            }
            Shape.apply(&out, floors: floors, landings: landings, hops: hops)
            return out
        }

        mutating func move(_ h: CGFloat) {
            for i in bodies.indices { bodies[i].step(t, h: h, ball: ball.at) }
            leave()
            if let x = standing {
                ball.at = CGPoint(x: x, y: floor(x) - WelcomeFilm.radius)
                return
            }
            if falling {
                ball.at.x += vel.dx * h
                ball.at.y += (vel.dy + Self.gravity * h / 2) * h
                vel.dy += Self.gravity * h
            } else {
                // the gentle float of the guides while he waits
                let float = CGFloat(sin(t * 2.2)) * 3
                HelperBall.fly(&ball.at, &vel, to: CGPoint(x: goal.x, y: goal.y + float), h: h)
            }
        }

        mutating func frame(h: CGFloat) -> Frame {
            let t = t, far = WelcomeFilm.far(edge)
            // the right end goes first, the left one hangs back
            let off = { (x: CGFloat) in WelcomeFilm.sent(t - Double(1 - x / WelcomeFilm.width) * 0.055, far: far) }
            return Frame(pieces: bodies.indices.map { bodies[$0].drawn(h: h, off: off) }, ball: ball)
        }
    }
}
