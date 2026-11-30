import SwiftUI

/// Where the ball wants to be this frame.
enum BallGoal {
    /// A ball resting at a point (bobbing a little).
    case ball(CGPoint)
    /// Wrapped around a control as its outline.
    case outline(CGRect)
    /// Gone (shrinks away at this point).
    case gone(CGPoint)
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
    /// Where the eyes look (unit-ish vector).
    private(set) var look = CGVector(dx: 0, dy: 0.4)
    private var placed = false
    private var last: Date?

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
            }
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
            spring(&pos.x, &vel.dx, to: wantPos.x, k: 95, zeta: 0.72, h: h)
            spring(&pos.y, &vel.dy, to: wantPos.y, k: 95, zeta: 0.72, h: h)
            spring(&size.width, &sizeVel.dx, to: wantSize.width, k: 260, zeta: 0.62, h: h)
            spring(&size.height, &sizeVel.dy, to: wantSize.height, k: 260, zeta: 0.62, h: h)
            spring(&corner, &cornerVel, to: wantCorner, k: 260, zeta: 0.9, h: h)
            spring(&fill, &fillVel, to: wantFill, k: 220, zeta: 1, h: h)
            // stretch follows speed; it's a loose spring, so a sudden stop overshoots into a squash
            let speed = hypot(vel.dx, vel.dy)
            let wantStretch = min(0.55, speed / 1900)
            spring(&stretch, &stretchVel, to: wantStretch, k: 300, zeta: 0.22, h: h)
        }
        size.width = max(0, size.width); size.height = max(0, size.height)
        fill = min(1, max(0, fill))
        stretch = min(0.7, max(-0.35, stretch))

        let speed = hypot(vel.dx, vel.dy)
        if speed > 40 {
            angle = atan2(vel.dy, vel.dx)
            look = CGVector(dx: vel.dx / speed, dy: vel.dy / speed)
        } else {
            // resting: look a little down, at the card
            look = CGVector(dx: look.dx * 0.9, dy: look.dy * 0.9 + 0.04)
        }
    }

    private func spring(_ x: inout CGFloat, _ v: inout CGFloat, to target: CGFloat, k: CGFloat, zeta: CGFloat, h: CGFloat) {
        let c = 2 * zeta * sqrt(k)
        v += (-(x - target) * k - v * c) * h
        x += v * h
    }

    /// The deformation: stretched along `angle`, squeezed across. Outlines bend less than the ball.
    var transform: CGAffineTransform {
        let s = stretch * (0.3 + 0.7 * fill)
        let along = 1 + s
        let across = 1 / (1 + s)
        return CGAffineTransform(translationX: pos.x, y: pos.y)
            .rotated(by: angle)
            .scaledBy(x: along, y: across)
            .rotated(by: -angle)
    }

    var path: Path {
        let r = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        return Path(roundedRect: r, cornerRadius: min(corner, size.width / 2, size.height / 2), style: .continuous)
            .applying(transform)
    }

    /// The ball on its own, no outline (for the dimmed layer's hole while it flies).
    var visible: Bool { size.width > 0.5 && size.height > 0.5 }

    func draw(_ ctx: inout GraphicsContext, in size: CGSize, dim: CGFloat, now: Date) {
        let shape = path
        // the dimmed screen with a hole where the ball or outline is
        if dim > 0.001 {
            var hole = Path(CGRect(origin: .zero, size: size))
            if visible { hole.addPath(shape) }
            ctx.fill(hole, with: .color(.black.opacity(0.58 * dim)), style: FillStyle(eoFill: true))
        }
        guard visible else { return }
        let lime = Theme.accent
        // a soft glow, then the line, then the filled ball
        ctx.stroke(shape, with: .color(lime.opacity(0.22 * (1 - fill))), lineWidth: 10)
        ctx.stroke(shape, with: .color(lime.opacity(0.95)), lineWidth: 2.5)
        if fill > 0.01 {
            ctx.fill(shape, with: .color(lime.opacity(Double(fill))))
        }
        // the eyes, only on the ball
        if fill > 0.45 && self.size.width > 14 {
            let a = Double(min(1, (fill - 0.45) / 0.4))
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
