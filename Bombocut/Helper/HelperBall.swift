import SwiftUI

/// Where the ball wants to be this frame.
enum BallGoal {
    /// A ball resting at a point (bobbing a little).
    case ball(CGPoint)
    /// Wrapped around a control as its outline.
    case outline(CGRect)
    /// Gone (shrinks away at this point).
    case gone(CGPoint)
    /// Acting out a gesture on this control (`HelperMime`): a tap or hold presses the outline, a swipe is a
    /// finger sliding over the lit-up area, a pinch splits the ball into two halves that move apart and back.
    case mime(CGRect, HelperGesture, HelperMimePose)
}

/// The Helper's lime ball, all springs: it never jumps, it always flies. On the way it stretches along its
/// direction (squash and stretch); when it stops the stretch overshoots into a squash, a little splat.
/// Next to a control it shrinks to a ball, flies over and opens up into that control's outline.
final class HelperBall {
    static let ballSize: CGFloat = 34
    /// Room between a control and its outline.
    static let pad: CGFloat = 6

    private(set) var pos = CGPoint(x: -100, y: -100)
    private var vel = CGVector.zero
    private(set) var size = CGSize(width: 0, height: 0)
    private var sizeVel = CGVector.zero
    private(set) var corner: CGFloat = 0
    private var cornerVel: CGFloat = 0
    /// 1: a filled ball, 0: just the outline.
    private(set) var fill: CGFloat = 1
    private var fillVel: CGFloat = 0
    /// How much it's stretched along `angle` (below 0: squashed).
    private(set) var stretch: CGFloat = 0
    private var stretchVel: CGFloat = 0
    private(set) var angle: CGFloat = 0
    /// Pinch: how far apart the two halves are (0: one ball).
    private(set) var split: CGFloat = 0
    private var splitVel: CGFloat = 0
    /// Tap and hold: pressed in.
    private(set) var press: CGFloat = 0
    private var pressVel: CGFloat = 0
    /// Swipe: the finger is up in the air (fainter).
    private(set) var lift: CGFloat = 0
    private var liftVel: CGFloat = 0
    /// The control's area stays lit while the ball acts over it (a swipe, a pinch).
    private(set) var area = CGRect.zero
    private(set) var areaAlpha: CGFloat = 0
    private var areaVel: CGFloat = 0
    /// Where the eyes look (unit-ish vector).
    private(set) var look = CGVector(dx: 0, dy: 0.4)
    private var placed = false
    private var last: Date?
    /// The lime outline around the control the step shows (the ball itself rests next to it, by its bubble).
    private(set) var light = CGRect.zero
    private(set) var lightAlpha: CGFloat = 0
    private var lightVel: CGFloat = 0
    /// Tap and hold: the outline presses in.
    private(set) var lightPress: CGFloat = 0
    private var lightPressVel: CGFloat = 0
    private var lightLast: Date?

    /// Which opening of the Helper it last came out for (`Helper.appearance`).
    var appearance = -1
    /// The last cheer and nudge it reacted to (`Helper.cheerStart`, `Helper.nudgedAt`).
    var cheered = Date.distantPast
    var nudged = Date.distantPast
    /// Happy eyes (^ ^) while it cheers.
    var happy = false

    /// A little jump for joy: it shoots up, the springs bring it back down with a squash.
    func hop() {
        vel.dy -= 620
        stretchVel += 6
    }

    /// Shakes its head: a tap went somewhere the Helper doesn't show.
    func shake() {
        vel.dx += 520
    }

    /// Starts from nothing at this point (the help button), then grows and flies to its goal.
    func appear(at p: CGPoint) {
        pos = p; vel = .zero
        size = .zero; sizeVel = .zero
        corner = 0; cornerVel = 0
        fill = 1; fillVel = 0
        stretch = 0; stretchVel = 0
        split = 0; splitVel = 0; press = 0; pressVel = 0; lift = 0; liftVel = 0
        areaAlpha = 0; areaVel = 0
        placed = true
    }

    /// Moves everything one frame towards the goal.
    func step(_ now: Date, goal: BallGoal) {
        let dt = min(1.0 / 30, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        let t = now.timeIntervalSinceReferenceDate

        var wantPos: CGPoint
        var wantSize: CGSize
        var wantCorner: CGFloat
        var wantFill: CGFloat
        let ball = CGSize(width: Self.ballSize, height: Self.ballSize)
        var wantSplit: CGFloat = 0, wantPress: CGFloat = 0, wantLift: CGFloat = 0, wantArea: CGFloat = 0
        var pressK: CGFloat = 700
        // a tap or hold acts on the outline itself
        var goal = goal
        if case .mime(let r, let g, let pose) = goal, g == .tap || g == .hold {
            goal = .outline(r)
            wantPress = pose.press
            if g == .hold { pressK = 90 }   // held: it sinks in slowly and stays
        }
        switch goal {
        case .ball(let p):
            // a gentle float while waiting
            wantPos = CGPoint(x: p.x, y: p.y + CGFloat(sin(t * 2.2)) * 3)
            wantSize = ball; wantCorner = Self.ballSize / 2; wantFill = 1
        case .gone(let p):
            wantPos = p; wantSize = .zero; wantCorner = 0; wantFill = 1
        case .outline(let r):
            let c = CGPoint(x: r.midX, y: r.midY)
            let far = hypot(c.x - pos.x, c.y - pos.y) > 36
            if far {
                // big outline elsewhere: shrink back into a ball first, then fly
                wantPos = size.width > Self.ballSize * 1.6 || size.height > Self.ballSize * 1.6 ? pos : c
                wantSize = ball; wantCorner = Self.ballSize / 2; wantFill = 1
            } else {
                wantPos = c
                wantSize = CGSize(width: r.width + Self.pad * 2, height: r.height + Self.pad * 2)
                wantCorner = min(16, wantSize.height / 2)
                wantFill = 0
                if wantPress > 0 {
                    // pressed: the outline sinks in a little and fills up a bit
                    let inset = min(7, wantSize.width * 0.12, wantSize.height * 0.12) * wantPress
                    wantSize = CGSize(width: wantSize.width - inset * 2, height: wantSize.height - inset * 2)
                    wantFill = 0.32 * wantPress
                }
            }
        case .mime(let r, let g, let pose):
            area = r.insetBy(dx: -Self.pad, dy: -Self.pad)
            wantArea = 1
            let finger = Self.ballSize * 0.8
            if g == .pinch {
                wantPos = CGPoint(x: r.midX, y: r.midY)
                wantSize = CGSize(width: finger, height: finger)
                wantSplit = pose.split
            } else {
                // a swipe from the right to the left, at most a good thumb's length
                let span = min(220, max(0, r.width - finger * 2))
                let x = r.midX + span / 2 - span * pose.along
                wantPos = CGPoint(x: x, y: r.midY - pose.lift * 10)
                let k = 1 - 0.35 * pose.lift
                wantSize = CGSize(width: finger * k, height: finger * k)
                wantLift = pose.lift
            }
            wantCorner = wantSize.width / 2
            wantFill = 1
        }

        if !placed {
            // first frame: appear where it should be, from nothing
            placed = true
            pos = wantPos
            size = .zero
        }

        // springs, a few small steps for stability
        let n = 3
        let h = CGFloat(dt) / CGFloat(n)
        for _ in 0..<n {
            Self.fly(&pos, &vel, to: wantPos, h: h)
            Self.spring(&size.width, &sizeVel.dx, to: wantSize.width, k: 260, zeta: 0.62, h: h)
            Self.spring(&size.height, &sizeVel.dy, to: wantSize.height, k: 260, zeta: 0.62, h: h)
            Self.spring(&corner, &cornerVel, to: wantCorner, k: 260, zeta: 0.9, h: h)
            Self.spring(&fill, &fillVel, to: wantFill, k: 220, zeta: 1, h: h)
            Self.spring(&split, &splitVel, to: wantSplit, k: 160, zeta: 0.75, h: h)
            Self.spring(&press, &pressVel, to: wantPress, k: pressK, zeta: 0.8, h: h)
            Self.spring(&lift, &liftVel, to: wantLift, k: 220, zeta: 1, h: h)
            Self.spring(&areaAlpha, &areaVel, to: wantArea, k: 160, zeta: 1, h: h)
            // stretch follows speed; it's a loose spring, so a sudden stop overshoots into a squash
            Self.pull(&stretch, &stretchVel, to: Self.stretch(at: hypot(vel.dx, vel.dy)), h: h)
        }
        size.width = max(0, size.width); size.height = max(0, size.height)
        fill = min(1, max(0, fill))
        split = min(1.15, max(0, split)); lift = min(1, max(0, lift)); areaAlpha = min(1, max(0, areaAlpha))
        stretch = min(0.7, max(-0.35, stretch))
        Self.turn(&angle, &look, going: vel)
    }

    // MARK: How he moves, for whoever else moves him (`WelcomeFilm`)

    /// A flight towards a point.
    static func fly(_ pos: inout CGPoint, _ vel: inout CGVector, to p: CGPoint, h: CGFloat) {
        spring(&pos.x, &vel.dx, to: p.x, k: 95, zeta: 0.72, h: h)
        spring(&pos.y, &vel.dy, to: p.y, k: 95, zeta: 0.72, h: h)
    }

    static func stretch(at speed: CGFloat) -> CGFloat { min(0.55, speed / 1900) }

    static func pull(_ stretch: inout CGFloat, _ vel: inout CGFloat, to target: CGFloat, h: CGFloat) {
        spring(&stretch, &vel, to: target, k: 300, zeta: 0.22, h: h)
    }

    /// Where he's stretched and where he looks. Once every 60th of a second.
    static func turn(_ angle: inout CGFloat, _ look: inout CGVector, going vel: CGVector) {
        let speed = hypot(vel.dx, vel.dy)
        if speed > 40 {
            angle = atan2(vel.dy, vel.dx)
            look = CGVector(dx: vel.dx / speed, dy: vel.dy / speed)
        } else {
            // resting: look a little down, at the card
            look = CGVector(dx: look.dx * 0.9, dy: look.dy * 0.9 + 0.04)
        }
    }

    /// Stretched by `s` along `angle`, squeezed across.
    static func transform(at p: CGPoint, stretch s: CGFloat, angle: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: p.x, y: p.y)
            .rotated(by: angle)
            .scaledBy(x: 1 + s, y: 1 / (1 + s))
            .rotated(by: -angle)
    }

    /// Moves the outline one frame towards the control (nil: it fades). `press`: tap or hold acted out on it.
    func light(_ now: Date, around r: CGRect?, press: CGFloat) {
        let dt = CGFloat(min(1.0 / 30, max(0, now.timeIntervalSince(lightLast ?? now))))
        lightLast = now
        if let r {
            let want = r.insetBy(dx: -Self.pad, dy: -Self.pad)
            if lightAlpha < 0.05 || light == .zero {
                light = want
            } else {
                let k = min(1, dt * 14)
                light = CGRect(x: light.minX + (want.minX - light.minX) * k, y: light.minY + (want.minY - light.minY) * k,
                               width: light.width + (want.width - light.width) * k, height: light.height + (want.height - light.height) * k)
            }
        }
        let h = dt / 3
        for _ in 0..<3 {
            Self.spring(&lightAlpha, &lightVel, to: r == nil ? 0 : 1, k: 160, zeta: 1, h: h)
            Self.spring(&lightPress, &lightPressVel, to: press, k: 500, zeta: 0.8, h: h)
        }
        lightAlpha = min(1, max(0, lightAlpha))
        lightPress = min(1, max(0, lightPress))
    }

    private var lightPath: Path {
        let inset = min(5, light.width * 0.1, light.height * 0.1) * lightPress
        let r = light.insetBy(dx: inset, dy: inset)
        return Path(roundedRect: r, cornerRadius: min(16, r.height / 2), style: .continuous)
    }

    static func spring(_ x: inout CGFloat, _ v: inout CGFloat, to target: CGFloat, k: CGFloat, zeta: CGFloat, h: CGFloat) {
        let c = 2 * zeta * sqrt(k)
        v += (-(x - target) * k - v * c) * h
        x += v * h
    }

    /// The deformation: stretched along `angle`, squeezed across. Outlines bend less than the ball.
    var transform: CGAffineTransform {
        Self.transform(at: pos, stretch: stretch * (0.3 + 0.7 * fill), angle: angle)
    }

    var path: Path {
        let r = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        return Path(roundedRect: r, cornerRadius: min(corner, size.width / 2, size.height / 2), style: .continuous)
            .applying(transform)
    }

    /// The ball on its own, no outline (for the dimmed layer's hole while it flies).
    var visible: Bool { size.width > 0.5 && size.height > 0.5 }

    /// The pinch axis: one half goes up and right, the other down and left, like two fingers.
    private static let pinchAxis = CGVector(dx: 0.7071, dy: -0.7071)

    /// The two halves of a split ball (pinch), each with its centre.
    private var halves: [(path: Path, center: CGPoint)] {
        let r = size.width / 2
        let gap = split * 46 + min(split, 0.1) * 20
        let a = atan2(Self.pinchAxis.dy, Self.pinchAxis.dx)
        return [1.0, -1.0].map { side in
            let c = CGPoint(x: pos.x + Self.pinchAxis.dx * gap * CGFloat(side), y: pos.y + Self.pinchAxis.dy * gap * CGFloat(side))
            let start = side > 0 ? a - .pi / 2 : a + .pi / 2
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .radians(Double(start)), endAngle: .radians(Double(start + .pi)), clockwise: false)
            p.closeSubpath()
            let mid = CGPoint(x: c.x + Self.pinchAxis.dx * r * 0.42 * CGFloat(side), y: c.y + Self.pinchAxis.dy * r * 0.42 * CGFloat(side))
            return (p, mid)
        }
    }

    private var areaPath: Path {
        Path(roundedRect: area, cornerRadius: min(16, area.height / 2), style: .continuous)
    }

    /// `ball`: draw the ball itself; `rest`: the dimmed screen and the outlines. Split when the ball sits on
    /// something drawn between them (Bombo in the list's header).
    func draw(_ ctx: inout GraphicsContext, in size: CGSize, dim: CGFloat, now: Date, ball: Bool = true, rest: Bool = true) {
        let pinching = split > 0.02
        let shape = path
        let alpha = Double(1 - 0.45 * lift)
        if rest { drawRest(&ctx, in: size, dim: dim, shape: shape, pinching: pinching, holeForBall: ball) }
        guard ball else { return }
        drawBall(&ctx, shape: shape, pinching: pinching, alpha: alpha, now: now)
    }

    private func drawRest(_ ctx: inout GraphicsContext, in size: CGSize, dim: CGFloat, shape: Path, pinching: Bool, holeForBall: Bool) {
        // the dimmed screen with a hole where the ball, the outline or the acted-on area is
        if dim > 0.001 {
            ctx.drawLayer { l in
                l.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.58 * dim)))
                l.blendMode = .destinationOut
                if areaAlpha > 0.01 { l.fill(areaPath, with: .color(.black.opacity(Double(areaAlpha)))) }
                if lightAlpha > 0.01 { l.fill(lightPath, with: .color(.black.opacity(Double(lightAlpha)))) }
                if visible && holeForBall {
                    if pinching { for h in halves { l.fill(h.path, with: .color(.black)) } } else { l.fill(shape, with: .color(.black)) }
                }
            }
        }
        let lime = Theme.accent
        if lightAlpha > 0.01 {
            let a = Double(lightAlpha)
            ctx.stroke(lightPath, with: .color(lime.opacity(0.22 * a)), lineWidth: 10)
            ctx.stroke(lightPath, with: .color(lime.opacity(0.95 * a)), lineWidth: 2.5)
            if lightPress > 0.01 { ctx.fill(lightPath, with: .color(lime.opacity(0.3 * Double(lightPress) * a))) }
        }
        if areaAlpha > 0.01 {
            ctx.stroke(areaPath, with: .color(lime.opacity(0.18 * Double(areaAlpha))), lineWidth: 8)
            ctx.stroke(areaPath, with: .color(lime.opacity(0.55 * Double(areaAlpha))), lineWidth: 1.5)
        }
    }

    private func drawBall(_ ctx: inout GraphicsContext, shape: Path, pinching: Bool, alpha: Double, now: Date) {
        let lime = Theme.accent
        guard visible else { return }
        if pinching {
            // two halves, one eye each
            let k = self.size.width / Self.ballSize
            for h in halves {
                ctx.fill(h.path, with: .color(lime.opacity(alpha)))
                ctx.stroke(h.path, with: .color(lime.opacity(0.95)), lineWidth: 1.5)
                let w = 4.2 * k, eh = 6.2 * k
                ctx.fill(Path(ellipseIn: CGRect(x: h.center.x - w / 2, y: h.center.y - eh / 2 - 1 * k, width: w, height: eh)),
                         with: .color(.black.opacity(0.85)))
            }
            return
        }
        // a soft glow, then the line, then the filled ball
        ctx.stroke(shape, with: .color(lime.opacity(0.22 * (1 - fill))), lineWidth: 10)
        ctx.stroke(shape, with: .color(lime.opacity(0.95 * alpha)), lineWidth: 2.5)
        if fill > 0.01 {
            ctx.fill(shape, with: .color(lime.opacity(Double(fill) * alpha)))
        }
        // the eyes, only on the ball
        if fill > 0.45 && self.size.width > 14 {
            let a = Double(min(1, (fill - 0.45) / 0.4)) * alpha
            let t = now.timeIntervalSinceReferenceDate
            // a blink every few seconds
            let blink = t.truncatingRemainder(dividingBy: 3.7) < 0.13 ? 0.15 : 1.0
            let k = self.size.width / Self.ballSize
            for side in [-1.0, 1.0] {
                let ex = CGFloat(side) * 5.5 * k + look.dx * 3.5 * k
                let ey = -2 * k + look.dy * 3 * k
                if happy {
                    // ^ ^
                    var arc = Path()
                    arc.move(to: CGPoint(x: ex - 2.6 * k, y: ey + 1.4 * k))
                    arc.addQuadCurve(to: CGPoint(x: ex + 2.6 * k, y: ey + 1.4 * k), control: CGPoint(x: ex, y: ey - 3.4 * k))
                    ctx.stroke(arc.applying(transform), with: .color(.black.opacity(0.85 * a)),
                               style: StrokeStyle(lineWidth: 1.8 * k, lineCap: .round))
                    continue
                }
                let w = 4.2 * k, eh = 6.2 * k * CGFloat(blink)
                let eye = Path(ellipseIn: CGRect(x: ex - w / 2, y: ey - eh / 2, width: w, height: eh)).applying(transform)
                ctx.fill(eye, with: .color(.black.opacity(0.85 * a)))
            }
        }
    }
}
