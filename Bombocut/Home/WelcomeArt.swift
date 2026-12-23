import SwiftUI

// The hello (iOS 1.5.2 46, second round with Krystof 2026-12-23): an empty page with only "Hi, welcome to BOMBOCUT"
// in the middle, time to read it, it slides down and away, and one small timeline takes its place.
// Black, white and lime, two characters: Bombo Jr. (the Helper's ball) and Bombo Deadpan.

/// When things happen on the hello page, in seconds from its start.
enum WelcomeTimes {
    static let hello = 0.35
    static let fade = 0.6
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

    static func picture(at t: Double) -> Double { ease((t - WelcomeTimes.picture) / WelcomeTimes.fade) }

    static func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }

    var body: some View {
        let hello = Self.hello(at: t), picture = Self.picture(at: t)
        ZStack {
            if picture > 0 {
                WelcomeArtFrame(t: t - WelcomeTimes.picture, words: WelcomeArt.words.map(loc), calm: calm).opacity(picture)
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

/// One timeline that gets made: Bombo Jr. rolls over it and leaves a clip behind, goes back and cuts it, adds
/// effects, and it's done.
enum WelcomeArt {
    static let words = ["Film it.", "Cut it.", "Add effects.", "Done."]
    /// Seconds for one of them.
    static let sceneLength = 2.4
    static let loopLength = sceneLength * Double(words.count)
    /// Where the clip is cut (parts of its length).
    static let cuts = [0.25, 0.75]
}

struct WelcomeArtFrame: View {
    let t: Double
    let words: [String]
    var calm = false

    var body: some View {
        SwiftUI.Canvas { ctx, size in
            guard size.width > 120, size.height > 120 else { return }
            var c = ctx
            var time = t
            if calm {
                // every step as a still picture, one fading into the next
                let now = Self.place(at: t)
                time = (Double(now.index) + 0.8) * WelcomeArt.sceneLength
                c.opacity = WelcomeStage.ease(now.part / 0.18) * WelcomeStage.ease((1 - now.part) / 0.18)
            }
            Self.draw(&c, size: size, t: time, words: words)
        }
    }

    /// Which step it is, and how far through it (0...1).
    static func place(at t: Double) -> (index: Int, part: Double) {
        let inLoop = t - (t / WelcomeArt.loopLength).rounded(.down) * WelcomeArt.loopLength
        let pos = inLoop / WelcomeArt.sceneLength
        let i = min(WelcomeArt.words.count - 1, max(0, Int(pos)))
        return (i, pos - Double(i))
    }

    /// Everything that changes, worked out from the time.
    struct Moment: Equatable {
        /// Bombo Jr. on the timeline (0: its start, 1: its end).
        var head = 0.0
        /// How much of the clip is there, how open the cuts are, how much of the effects, how much of it is done.
        var filmed = 0.0
        var cut = [0.0, 0.0]
        var effects = 0.0
        var done = 0.0
        /// All of it, fading before it starts over.
        var shown = 1.0
    }

    static func moment(at t: Double) -> Moment {
        let (index, part) = place(at: t)
        let ease = WelcomeStage.ease
        var m = Moment()
        switch index {
        case 0:
            m.head = ease((part - 0.08) / 0.74)
            m.filmed = m.head
            m.shown = ease(part / 0.12)
        case 1:
            m.filmed = 1
            // back to the start, with a stop at each cut
            let first = ease((part - 0.06) / 0.2), second = ease((part - 0.36) / 0.26), last = ease((part - 0.72) / 0.18)
            m.head = 1 - 0.25 * first - 0.5 * second - 0.25 * last
            m.cut = [ease((part - 0.6) / 0.1), ease((part - 0.24) / 0.1)]
        case 2:
            m.filmed = 1; m.cut = [1, 1]
            m.head = ease((part - 0.08) / 0.74)
            m.effects = m.head
        default:
            m.filmed = 1; m.cut = [1, 1]; m.effects = 1
            m.head = 1 - 0.5 * ease(part / 0.24)
            m.done = ease((part - 0.2) / 0.22)
            m.shown = 1 - ease((part - 0.88) / 0.12)
        }
        return m
    }

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, words: [String]) {
        let now = place(at: t)
        let m = moment(at: t)
        let width = min(size.width - 72, 560, size.height * 0.95)
        let tile = width / 4
        let strip = CGRect(x: (size.width - width) / 2, y: size.height / 2 - tile * 0.32, width: width, height: tile)
        ctx.opacity *= m.shown

        drawClips(&ctx, strip, m, t: t)
        drawEffects(&ctx, strip, m)

        // the playhead and Bombo Jr. on it; when it's done, he jumps for joy
        let x = strip.minX + strip.width * CGFloat(m.head) + CGFloat(spread(m.head, m)) * gap
        let ball = max(36, tile * 0.46)
        let line = CGRect(x: x - 1.25, y: strip.minY - 10, width: 2.5, height: strip.height + 20)
        ctx.fill(Path(roundedRect: line, cornerRadius: 1.25), with: .color(.white.opacity(1 - m.done)))
        let jump = m.done > 0.5 ? abs(sin((now.part - 0.3) * WelcomeArt.sceneLength * Double.pi / 0.42)) : 0
        let y = strip.minY - 10 - ball / 2 - CGFloat(jump) * ball * 0.4
        BomboJr.draw(&ctx, center: CGPoint(x: x, y: y), size: ball, t: t, happy: m.done > 0.5)

        // the word for it, quiet and clean
        let fade = WelcomeStage.ease(now.part / 0.12) * WelcomeStage.ease((1 - now.part) / 0.08)
        var c = ctx
        c.opacity *= fade
        let text = words.indices.contains(now.index) ? words[now.index] : ""
        let label = ctx.resolve(Text(verbatim: text).font(.system(size: min(38, max(26, width * 0.09)))).fontWeight(.semibold).foregroundStyle(Color.white))
        c.draw(label, at: CGPoint(x: size.width / 2, y: strip.minY - ball * 1.5 - 52), anchor: .center)
    }

    /// Room between the pieces.
    private static let gap: CGFloat = 7

    /// How far the cuts have pushed what is at `p` aside, in gaps. Smooth over a cut, so Bombo Jr. rolls across it.
    static func spread(_ p: Double, _ m: Moment) -> Double {
        let before = 1 - WelcomeStage.ease((p - WelcomeArt.cuts[0] + 0.05) / 0.1)
        let after = WelcomeStage.ease((p - WelcomeArt.cuts[1] + 0.05) / 0.1)
        return after * m.cut[1] - before * m.cut[0]
    }

    private static func pieces(_ strip: CGRect, _ m: Moment) -> [CGRect] {
        let ends = [0] + WelcomeArt.cuts + [1]
        return (0..<ends.count - 1).map { i in
            let push = CGFloat(i == 0 ? -m.cut[0] : i == 2 ? m.cut[1] : 0) * gap
            return CGRect(x: strip.minX + strip.width * CGFloat(ends[i]) + push, y: strip.minY,
                          width: strip.width * CGFloat(ends[i + 1] - ends[i]), height: strip.height)
        }
    }

    private static func drawClips(_ ctx: inout GraphicsContext, _ strip: CGRect, _ m: Moment, t: Double) {
        let end = strip.minX + strip.width * CGFloat(m.filmed)
        guard end - strip.minX > 1 else { return }
        let round = strip.height * 0.16
        let all = pieces(strip, m)
        for (i, piece) in all.enumerated() {
            // still being filmed: only up to Bombo Jr.
            let r = m.filmed < 1 ? CGRect(x: piece.minX, y: piece.minY, width: min(piece.width, max(0, end - piece.minX)), height: piece.height) : piece
            guard r.width > 0.5 else { continue }
            let left = i == 0 ? round : round * CGFloat(m.cut[i - 1])
            let last = i == all.count - 1 || (m.filmed < 1 && r.width < piece.width)
            let right = last ? min(round, r.width / 2) : round * CGFloat(m.cut[i])
            let corners = RectangleCornerRadii(topLeading: min(left, r.width / 2), bottomLeading: min(left, r.width / 2),
                                               bottomTrailing: right, topTrailing: right)
            let shape = Path(roundedRect: r, cornerRadii: corners, style: .continuous)
            ctx.drawLayer { l in
                l.clip(to: shape)
                l.fill(Path(r), with: .color(Theme.panel2))
                drawFaces(l, piece, strip, grin: m.done, t: t)
            }
            if m.done > 0 { ctx.stroke(shape, with: .color(Theme.accent.opacity(m.done)), lineWidth: 2) }
        }
    }

    /// The film: Bombo Deadpan, over and over. Only his face, without the arms and legs.
    private static func drawFaces(_ ctx: GraphicsContext, _ piece: CGRect, _ strip: CGRect, grin: Double, t: Double) {
        let face = Array(MemeCache.shared.layers(.deadpan).prefix(1))
        let tile = strip.width / 4
        // his face is a circle around (240, 195) in the drawing's 480 points, a quarter of them across
        let side = tile * 1.22
        for k in 0..<Int((piece.width / tile).rounded()) {
            var c = ctx
            c.translateBy(x: piece.minX + tile * (CGFloat(k) + 0.5) - side / 2, y: strip.midY - side * 195 / 480)
            c.clip(to: Path(CGRect(x: 0, y: 0, width: side, height: side * 317 / 480)))
            MemeView.draw(face, in: c, size: CGSize(width: side, height: side), t: t, mood: grin, color: Theme.accent)
        }
    }

    private static func drawEffects(_ ctx: inout GraphicsContext, _ strip: CGRect, _ m: Moment) {
        guard m.effects > 0 else { return }
        let h = max(6, strip.height * 0.085)
        let y = strip.maxY + strip.height * 0.17
        let end = strip.minX + strip.width * CGFloat(m.effects)
        for (i, piece) in pieces(strip, m).enumerated() {
            // the long clip has two
            let bars = i == 1 ? [CGRect(x: piece.minX, y: y, width: piece.width * 0.58, height: h), CGRect(x: piece.minX + piece.width * 0.66, y: y, width: piece.width * 0.34, height: h)]
                : [CGRect(x: piece.minX, y: y, width: piece.width, height: h)]
            for bar in bars {
                let w = m.effects < 1 ? min(bar.width, end - bar.minX) : bar.width
                guard w > 1 else { continue }
                ctx.fill(Path(roundedRect: CGRect(x: bar.minX, y: y, width: w, height: h), cornerRadius: h / 2), with: .color(Theme.accent))
            }
        }
    }
}

/// Bombo Jr., the way the Helper's guides draw him (`HelperBall`): a lime ball, two eyes, a blink now and then.
enum BomboJr {
    static func draw(_ ctx: inout GraphicsContext, center: CGPoint, size: CGFloat, t: Double, happy: Bool = false) {
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)), with: .color(Theme.accent))
        let k = size / HelperBall.ballSize
        let ink = Color.black.opacity(0.85)
        let blink: CGFloat = t.truncatingRemainder(dividingBy: 3.7) > 3.57 ? 0.15 : 1
        for side in [-1.0, 1.0] {
            let x = center.x + CGFloat(side) * 5.5 * k, y = center.y - 1.5 * k
            if happy {
                var arc = Path()
                arc.move(to: CGPoint(x: x - 2.6 * k, y: y + 1.4 * k))
                arc.addQuadCurve(to: CGPoint(x: x + 2.6 * k, y: y + 1.4 * k), control: CGPoint(x: x, y: y - 3.4 * k))
                ctx.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: 1.8 * k, lineCap: .round))
            } else {
                let w = 4.2 * k, h = 6.2 * k * blink
                ctx.fill(Path(ellipseIn: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)), with: .color(ink))
            }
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
