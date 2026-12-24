import SwiftUI

// The hello (iOS 1.5.2 46, third round with Krystof 2026-12-23): an empty page with only "Hi, welcome to BOMBOCUT"
// in the middle, time to read it, it slides down and away, and one small timeline takes its place (`WelcomeFilm`).
// Black, white, dark gray and lime, and one character: Bombo Jr., the ball from the guides.

/// When things happen on the hello page, in seconds from its start.
enum WelcomeTimes {
    static let hello = 0.35
    static let fade = 0.6
    /// The button jumps up with the first clip.
    static let button = 0.4
    /// The greeting starts to leave: a bit over two seconds to read four words.
    static let leave = 3.0
    static let gone = 3.7
    /// The timeline and the button come in.
    static let picture = 3.75
}

/// The middle of the hello page at one moment (no clock of its own, so a test can draw it too).
struct WelcomeStage: View {
    let t: Double
    /// Reduce Motion: things only fade.
    var calm = false
    @ScaledMetric(relativeTo: .largeTitle) private var scale = 1.0

    /// How much of the greeting shows, and how far down it has slid (0...1).
    static func hello(at t: Double) -> (shown: Double, slid: Double) {
        let come = ease((t - WelcomeTimes.hello) / WelcomeTimes.fade)
        let go = min(1, max(0, (t - WelcomeTimes.leave) / (WelcomeTimes.gone - WelcomeTimes.leave)))
        return (come * (1 - ease((go - 0.35) / 0.65)), go * go)
    }

    static func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }

    var body: some View {
        let hello = Self.hello(at: t)
        ZStack {
            if t >= WelcomeTimes.picture {
                WelcomeArtFrame(t: t - WelcomeTimes.picture, words: WelcomeArt.words.map(loc), calm: calm)
            }
            if hello.shown > 0 {
                VStack(spacing: 2) {
                    Text(loc("Hi, welcome to")).foregroundStyle(.white)
                    Text(verbatim: "BOMBOCUT").foregroundStyle(Theme.accent)
                }
                .font(.system(size: 42 * min(1.6, scale))).fontWeight(.heavy)
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.horizontal, 22)
                .offset(y: calm ? 0 : hello.slid * 230)
                .opacity(hello.shown)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

/// The drawing under the greeting: what `WelcomeFilm` worked out and the word for it.
enum WelcomeArt {
    static let words = ["Film it.", "Cut it.", "Add effects.", "Done."]
    static let loopLength = WelcomeFilm.Times.end
    /// How long one step stays with Reduce Motion.
    static let stillLength = 2.2
    /// The clips: Bombo's curtain in the guides, dark enough for him to stand out on.
    static let gray = Color(red: 0.17, green: 0.175, blue: 0.19)
}

struct WelcomeArtFrame: View {
    let t: Double
    let words: [String]
    var calm = false

    var body: some View {
        SwiftUI.Canvas { ctx, size in
            guard size.width > 120, size.height > 120 else { return }
            let scale = Self.scale(size)
            var c = ctx
            // the clip's top left is the zero of the film; the word, the clip and what comes around it sit in the middle
            c.translateBy(x: size.width / 2 - WelcomeFilm.width / 2 * scale, y: size.height / 2 + 6 * scale)
            c.scaleBy(x: scale, y: scale)
            if calm {
                Self.drawStill(&c, t, words)
            } else {
                let time = Self.inLoop(t)
                Self.draw(&c, Films.film(edge: size.width / 2 / scale).frame(at: time), blink: time)
                Self.drawWords(&c, words, time, edge: size.width / 2 / scale)
            }
        }
    }

    /// The film is 320 wide and needs about 290 of height.
    static func scale(_ size: CGSize) -> CGFloat { min((size.width - 84) / WelcomeFilm.width, 1.75, size.height / 330) }

    /// The films by the width of the screen (an iPad turns).
    private enum Films {
        private static let lock = NSLock()
        private nonisolated(unsafe) static var made: [Int: WelcomeFilm] = [:]

        static func film(edge: CGFloat) -> WelcomeFilm {
            lock.lock()
            defer { lock.unlock() }
            let key = Int(edge.rounded(.up))
            if let f = made[key] { return f }
            let f = WelcomeFilm(edge: CGFloat(key))
            made[key] = f
            return f
        }
    }

    static func inLoop(_ t: Double) -> Double {
        let t = max(0, t)
        return t - (t / WelcomeArt.loopLength).rounded(.down) * WelcomeArt.loopLength
    }

    // MARK: words

    private static let wordY: CGFloat = -134

    /// Every word jumps in on a spring and makes room for the next one. The first comes with the clip, the last leaves
    /// with the rest.
    private static func drawWords(_ ctx: inout GraphicsContext, _ words: [String], _ t: Double, edge: CGFloat) {
        for (i, time) in WelcomeFilm.words.enumerated() where words.indices.contains(i) && t >= time.from && t < time.to {
            // it's gone before the next one comes
            let age = t - time.from, left = t - (time.to - 0.1)
            let come = CGFloat(spring(age, k: 330, zeta: 0.5))
            var c = ctx
            var at = CGPoint(x: WelcomeFilm.width / 2, y: wordY)
            if i == 0 { at.x -= (1 - CGFloat(spring(age, k: 150, zeta: 0.66))) * (edge + 100) } else { at.y += (1 - come) * 12 }
            if i == words.count - 1 {
                at.x += WelcomeFilm.sent(t - 0.03, far: WelcomeFilm.far(edge))
            } else if left > 0 {
                let go = CGFloat(left / 0.1)
                at.y -= go * go * 22
                c.opacity = Double(1 - go)
            }
            if i > 0 { c.opacity *= min(1, age / 0.07) }
            c.translateBy(x: at.x, y: at.y)
            if i > 0 { c.scaleBy(x: 0.8 + 0.2 * come, y: 0.8 + 0.2 * come) }
            c.draw(word(ctx, words[i]), at: .zero, anchor: .center)
        }
    }

    private static func word(_ ctx: GraphicsContext, _ text: String) -> GraphicsContext.ResolvedText {
        ctx.resolve(Text(verbatim: text).font(.system(size: 30)).fontWeight(.semibold).foregroundStyle(Color.white))
    }

    /// From 0 to 1 the way a spring gets there.
    static func spring(_ t: Double, k: Double, zeta: Double) -> Double {
        guard t > 0 else { return 0 }
        let w = k.squareRoot(), d = w * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * w * t) * (cos(d * t) + zeta * w / d * sin(d * t))
    }

    // MARK: Reduce Motion

    /// Every step as a still picture, one fading into the next.
    private static func drawStill(_ ctx: inout GraphicsContext, _ t: Double, _ words: [String]) {
        let pos = max(0, t) / WelcomeArt.stillLength
        let i = Int(pos) % max(1, words.count), part = pos - pos.rounded(.down)
        ctx.opacity = WelcomeStage.ease(part / 0.14) * WelcomeStage.ease((1 - part) / 0.14)
        draw(&ctx, WelcomeFilm.still(i), blink: 0)
        ctx.draw(word(ctx, words[i]), at: CGPoint(x: WelcomeFilm.width / 2, y: wordY), anchor: .center)
    }

    // MARK: the timeline

    private static func draw(_ ctx: inout GraphicsContext, _ frame: WelcomeFilm.Frame, blink: Double) {
        for piece in frame.pieces {
            let shape = path(piece)
            let lime = piece.lime
            if lime >= 1.4 {
                ctx.fill(shape, with: .color(Theme.accent))
                continue
            }
            ctx.fill(shape, with: .color(WelcomeArt.gray))
            guard lime > 0.001 else { continue }
            // it runs out from where he landed
            var c = ctx
            c.clip(to: shape)
            let w = piece.right - piece.left, from = CGPoint(x: piece.left + w * piece.limeAt, y: piece.y - piece.tall / 2)
            let r = lime * hypot(w * max(piece.limeAt, 1 - piece.limeAt), piece.tall) * 1.15
            c.fill(Path(ellipseIn: CGRect(x: from.x - r, y: from.y - r, width: r * 2, height: r * 2)), with: .color(Theme.accent))
        }
        BomboJr.draw(&ctx, frame.ball, size: HelperBall.ballSize, blink: blink)
    }

    /// A rounded piece, bent where something pressed it, leaning and turned. Drawn from short lines, so it can bend.
    static func path(_ p: WelcomeFilm.Piece) -> Path {
        let w = p.right - p.left, h = p.tall
        guard w > 0.5, h > 0.5 else { return Path() }
        let most = min(12, w / 2, h / 2)
        let rl = most * p.roundLeft, rr = most * p.roundRight
        var points: [CGPoint] = []
        func corner(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ from: Double) {
            for i in 0...7 {
                let a = (from + Double(i) / 7 * 90) * .pi / 180
                points.append(CGPoint(x: x + r * CGFloat(cos(a)), y: y + r * CGFloat(sin(a))))
            }
        }
        func edge(_ from: CGFloat, _ to: CGFloat, _ y: CGFloat) {
            for i in 1..<28 { points.append(CGPoint(x: from + (to - from) * CGFloat(i) / 28, y: y)) }
        }
        corner(-w / 2 + rl, -h / 2 + rl, rl, 180)
        edge(-w / 2 + rl, w / 2 - rr, -h / 2)
        corner(w / 2 - rr, -h / 2 + rr, rr, 270)
        corner(w / 2 - rr, h / 2 - rr, rr, 0)
        edge(w / 2 - rr, -w / 2 + rl, h / 2)
        corner(-w / 2 + rl, h / 2 - rl, rl, 90)
        let pressed = (p.dentAt - 0.5) * w
        for i in points.indices {
            var q = points[i]
            if p.dent != 0 {
                let away = (q.x - pressed) / 34
                // the ends lift a little when the middle goes down
                let bend = exp(-away * away / 2) - 0.22
                q.y += p.dent * bend * (q.y < 0 ? 1 : 0.62)
            }
            q.x -= p.lean * -q.y
            points[i] = q
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path.applying(CGAffineTransform(translationX: (p.left + p.right) / 2, y: p.y).rotated(by: p.turn))
    }
}

/// Bombo Jr., the way the Helper's guides draw him (`HelperBall`): a lime ball, two eyes, a blink now and then.
enum BomboJr {
    static func draw(_ ctx: inout GraphicsContext, center: CGPoint, size: CGFloat, t: Double, happy: Bool = false) {
        draw(&ctx, WelcomeFilm.Ball(at: center, look: CGVector(dx: 0, dy: 0.15), happy: happy), size: size, blink: t, ring: false)
    }

    /// Longer on the way, bent as he flies, pressed when he lands (`Ball.place`), looking where he goes.
    /// `ring`: a dark edge, so he stands out on lime.
    static func draw(_ ctx: inout GraphicsContext, _ ball: WelcomeFilm.Ball, size: CGFloat, blink t: Double, ring: Bool = true) {
        let k = size / HelperBall.ballSize
        func shape(_ points: [CGPoint], closed: Bool = true) -> Path {
            var path = Path()
            path.addLines(points.map { p in
                let q = ball.place(p)
                return CGPoint(x: ball.at.x + q.x * k, y: ball.at.y + q.y * k)
            })
            if closed { path.closeSubpath() }
            return path
        }
        let body = shape(oval(.zero, WelcomeFilm.radius, WelcomeFilm.radius, 72))
        if ring { ctx.stroke(body, with: .color(Theme.bg), lineWidth: 6 * k) }
        ctx.fill(body, with: .color(Theme.accent))
        let ink = Color.black.opacity(0.85)
        let blink: CGFloat = t.truncatingRemainder(dividingBy: 3.7) > 3.57 ? 0.15 : 1
        // his face leans a little with him, never on its side
        let lean = ball.pull.dy * 1.6
        for side in [-1.0, 1.0] {
            let x = CGFloat(side) * 5.5 + ball.look.dx * 3.5, y = -2 + ball.look.dy * 3
            func leaning(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * cos(lean) - p.y * sin(lean), y: p.x * sin(lean) + p.y * cos(lean)) }
            if ball.happy {
                let arc = (0...8).map { i -> CGPoint in
                    let a = CGFloat(i) / 4 - 1
                    return leaning(CGPoint(x: x + a * 2.6, y: y + 1.4 - (1 - a * a) * 2.4))
                }
                ctx.stroke(shape(arc, closed: false), with: .color(ink), style: StrokeStyle(lineWidth: 1.8 * k, lineCap: .round))
            } else {
                ctx.fill(shape(oval(CGPoint(x: x, y: y), 2.1, 3.1 * blink, 24).map(leaning)), with: .color(ink))
            }
        }
    }

    private static func oval(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ n: Int) -> [CGPoint] {
        (0..<n).map { i in
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            return CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
        }
    }
}

/// Him on a page, floating a little. Still with Reduce Motion.
struct BomboJrView: View {
    var moving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || !moving)) { time in
            let t = reduceMotion || !moving ? 0 : time.date.timeIntervalSince(start)
            SwiftUI.Canvas { ctx, size in
                let ball = min(size.width, size.height) * 0.88
                let float = CGFloat(sin(t * 2.2)) * ball * 0.05
                BomboJr.draw(&ctx, center: CGPoint(x: size.width / 2, y: size.height / 2 + float), size: ball, t: t)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
