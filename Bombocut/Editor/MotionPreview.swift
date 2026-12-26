import SwiftUI

// Live previews (1.4, Krystof 3. 12.: "ikonky jsou k hovnu"): the ways in / out (Layout > Animation of texts,
// pictures, clips and Stacks), the transitions between clips and the clip effects show a tiny looping picture of
// what they do instead of an icon. The moves come from the same math as the video (AnimPair.pose,
// CutTransition.poses), so a tile moves like the real thing.
// Cost: one small Canvas per tile at 30 frames a second, only while the tile is on screen (lazy rows, onAppear /
// onDisappear), never with Reduce Motion on or the app in the background.

// MARK: Loop

/// A loop position 0...1 that runs only while the view is on screen and the app is in front.
struct LoopClock<Content: View>: View {
    var period: Double = 1.8
    /// A still picture at this moment instead of the loop (the saved effect stacks' cards, iOS 1.5.2 37).
    var frozen: Double? = nil
    @ViewBuilder let content: (Double) -> Content

    @State private var onScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if let frozen {
            content(frozen)
        } else {
            looping
        }
    }

    private var looping: some View {
        let still = reduceMotion || scenePhase != .active
        return SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !onScreen || still)) { ctx in
            // Reduce Motion: one telling moment instead of a loop
            let t = still ? 0.5 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            content(t)
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }
}

// MARK: Tile

/// A preview on top, the name under it; the picked one gets a lime frame and a lime name.
struct PreviewTile<Picture: View>: View {
    let title: String
    let selected: Bool
    var width: CGFloat? = 84
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        VStack(spacing: 4) {
            picture()
                .frame(height: 44)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(loc(title)).font(.caption2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(selected ? Theme.accent : .white)
        }
        .padding(5)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2.5))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: The little pictures

/// Two tiny landscapes (clip A and clip B) drawn from shapes, plus their color at any point (for Mosaic).
enum MiniScene {
    struct Look {
        let top: (Double, Double, Double), bottom: (Double, Double, Double)
        let sun: (Double, Double, Double), hill: (Double, Double, Double)
    }
    static let a = Look(top: (0.13, 0.36, 0.82), bottom: (0.55, 0.8, 0.98), sun: (1, 0.84, 0.3), hill: (0.09, 0.33, 0.24))
    static let b = Look(top: (0.5, 0.13, 0.45), bottom: (1, 0.55, 0.36), sun: (1, 0.95, 0.8), hill: (0.2, 0.07, 0.2))

    static func color(_ c: (Double, Double, Double), _ o: Double = 1) -> Color { Color(red: c.0, green: c.1, blue: c.2).opacity(o) }

    private static func hillY(_ u: Double) -> Double { 0.7 + 0.08 * sin(u * .pi * 2.4 + 0.6) }
    private static let sunAt = (u: 0.68, v: 0.38), sunR = 0.15   // sun radius: fraction of the height

    static func draw(_ ctx: GraphicsContext, _ r: CGRect, _ l: Look) {
        ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [color(l.top), color(l.bottom)]),
                                                startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
        let s = r.height * sunR
        let c = CGPoint(x: r.minX + r.width * sunAt.u, y: r.minY + r.height * sunAt.v)
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - s, y: c.y - s, width: s * 2, height: s * 2)), with: .color(color(l.sun)))
        var hill = Path()
        hill.move(to: CGPoint(x: r.minX, y: r.maxY))
        for k in 0...24 {
            let u = Double(k) / 24
            hill.addLine(to: CGPoint(x: r.minX + r.width * u, y: r.minY + r.height * hillY(u)))
        }
        hill.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        hill.closeSubpath()
        ctx.fill(hill, with: .color(color(l.hill)))
    }

    /// The scene's color at u, v (0...1 across and down), the same picture `draw` makes.
    static func sample(_ l: Look, u: Double, v: Double, aspect: Double) -> (Double, Double, Double) {
        if v > hillY(u) { return l.hill }
        let du = (u - sunAt.u) * aspect, dv = v - sunAt.v
        if du * du + dv * dv < sunR * sunR { return l.sun }
        let k = min(max(v, 0), 1)
        return (l.top.0 + (l.bottom.0 - l.top.0) * k, l.top.1 + (l.bottom.1 - l.top.1) * k, l.top.2 + (l.bottom.2 - l.top.2) * k)
    }

    /// The scene moved (fractions of the size), scaled around the middle and faded.
    static func draw(_ ctx: GraphicsContext, _ r: CGRect, _ l: Look, dx: Double = 0, dy: Double = 0,
                     scale: Double = 1, rotation: Double = 0, opacity: Double = 1) {
        guard opacity > 0.001 else { return }
        var c = ctx
        c.opacity = opacity
        c.translateBy(x: r.midX + dx * r.width, y: r.midY + dy * r.height)
        c.rotate(by: .radians(rotation))
        c.scaleBy(x: scale, y: scale)
        c.translateBy(x: -r.midX, y: -r.midY)
        draw(c, r, l)
    }
}

private func smoothstep(_ x: Double) -> Double { let p = min(max(x, 0), 1); return p * p * (3 - 2 * p) }

/// A way in or out (texts, pictures, clips, Stacks): a sample "Aa" (or a little picture) comes in, holds and goes,
/// moving exactly like AnimPair moves the real thing.
struct InOutPreview: View {
    let anim: MotionAnim
    /// true: the way out (holds first, then leaves); false: the way in.
    let exiting: Bool
    /// Clips and Stacks move a picture; texts and layers a sample word.
    var picture = false

    var body: some View {
        LoopClock(period: 1.8) { t in
            SwiftUI.Canvas { ctx, size in
                let r = CGRect(origin: .zero, size: size)
                ctx.fill(Path(r), with: .color(Color(white: 0.06)))
                let p = pose(t)
                guard p.opacity > 0.001 else { return }
                var c = ctx
                c.opacity = p.opacity
                c.translateBy(x: r.midX + p.dx * r.width, y: r.midY + p.dy * r.height)
                c.scaleBy(x: p.scale, y: p.scale)
                if picture {
                    let card = CGRect(x: -r.width * 0.34, y: -r.height * 0.36, width: r.width * 0.68, height: r.height * 0.72)
                    var cc = c
                    cc.clip(to: Path(roundedRect: card, cornerRadius: 3))
                    MiniScene.draw(cc, card, MiniScene.a)
                } else {
                    let text = Text("Aa").font(.system(size: 22, weight: .black)).foregroundStyle(.white)
                    c.draw(text, at: .zero, anchor: .center)
                }
            }
        }
    }

    private func pose(_ t: Double) -> (dx: Double, dy: Double, scale: Double, opacity: Double) {
        let period = 1.8, move = 0.5
        var a = AnimPair()
        if exiting {
            // shown, then out, then a short empty beat
            a.outAnim = anim
            a.outDur = move
            let local = t * period
            let length = 1.4
            if local >= length { return (0, 0, 1, 0) }
            return a.pose(local: local, length: length)
        }
        a.inAnim = anim
        a.inDur = move
        let local = t * period - 0.2
        if local < 0 { return (0, 0, 1, 0) }
        // a quick fade at the end of the loop, so it can come in again
        let p = a.pose(local: local, length: 10)
        let tail = t > 0.9 ? max(0, 1 - (t - 0.9) / 0.08) : 1
        return (p.dx, p.dy, p.scale, p.opacity * tail)
    }
}

/// A transition between two clips: clip A, the transition, clip B (the same poses as the video).
struct TransitionPreview: View {
    let kind: MotionAnim
    var style: CutStyleKind? = nil

    var body: some View {
        LoopClock(period: 2.0) { t in
            SwiftUI.Canvas { ctx, size in
                let r = CGRect(origin: .zero, size: size)
                ctx.fill(Path(r), with: .color(.black))
                // A for a beat, the transition in the middle half, B for a beat
                let p = min(max((t - 0.22) / 0.56, 0), 1)
                if let style { drawStyle(style, ctx, r, p) } else { drawKind(ctx, r, p) }
            }
        }
    }

    private func drawKind(_ ctx: GraphicsContext, _ r: CGRect, _ p: Double) {
        let cut = CutTransition(kind: kind, duration: 1)
        let ps = cut.poses(p, length: 1)
        MiniScene.draw(ctx, r, MiniScene.a, dx: ps.out.dx, dy: ps.out.dy, scale: ps.out.scale, opacity: ps.out.opacity)
        MiniScene.draw(ctx, r, MiniScene.b, dx: ps.into.dx, dy: ps.into.dy, scale: ps.into.scale, opacity: ps.into.opacity)
    }

    private func drawStyle(_ s: CutStyleKind, _ ctx: GraphicsContext, _ r: CGRect, _ p: Double) {
        let scene = p < 0.5 ? MiniScene.a : MiniScene.b
        let peak = exp(-pow((p - 0.5) / 0.13, 2))     // 1 right at the cut
        switch s {
        case .flash:
            MiniScene.draw(ctx, r, scene)
            ctx.fill(Path(r), with: .color(.white.opacity(0.95 * peak)))
        case .shake:
            let k = p * 40
            let amp = peak * 0.12
            MiniScene.draw(ctx, r, scene, dx: amp * (sin(k * 1.7) + 0.5 * sin(k * 4.3)) / 1.5,
                           dy: amp * (cos(k * 2.3) + 0.5 * sin(k * 5.1)) / 1.5, scale: 1 + 0.25 * peak,
                           rotation: 0.12 * peak * sin(k * 2.9))
        case .lightLeak:
            // the clips blend under a warm glow that sweeps across
            MiniScene.draw(ctx, r, MiniScene.a, opacity: 1)
            MiniScene.draw(ctx, r, MiniScene.b, opacity: smoothstep((p - 0.3) / 0.4))
            let x = r.minX + r.width * (-0.3 + 1.6 * p)
            var glow = ctx
            glow.blendMode = .screen
            glow.fill(Path(r), with: .radialGradient(
                Gradient(colors: [Color(red: 1, green: 0.62, blue: 0.2).opacity(0.95 * peak + 0.15 * (1 - peak) * (p > 0 && p < 1 ? 1 : 0)),
                                  Color(red: 1, green: 0.25, blue: 0.1).opacity(0.5 * peak), .clear]),
                center: CGPoint(x: x, y: r.midY * 0.8), startRadius: 0, endRadius: r.width * 0.7))
        case .flashMask:
            // a glowing figure of the next clip over the darkened first one, then a flash into it
            let cut = 0.6
            if p < cut {
                let a = pow(min(1, p / 0.4), 2)
                MiniScene.draw(ctx, r, MiniScene.a)
                ctx.fill(Path(r), with: .color(.black.opacity(0.55 * a)))
                let s = r.height * (0.86 + 0.14 * a)
                let head = CGRect(x: r.midX - s * 0.1, y: r.maxY - s * 0.92, width: s * 0.2, height: s * 0.2)
                let body = CGRect(x: r.midX - s * 0.2, y: r.maxY - s * 0.68, width: s * 0.4, height: s * 0.7)
                var figure = Path(ellipseIn: head)
                figure.addRoundedRect(in: body, cornerSize: CGSize(width: s * 0.16, height: s * 0.16))
                var glow = ctx
                glow.addFilter(.blur(radius: r.width * 0.05))
                glow.fill(figure, with: .color(.white.opacity(0.9 * a)))
                ctx.fill(figure, with: .color(.white.opacity(a)))
            } else {
                MiniScene.draw(ctx, r, MiniScene.b)
                let q = min(1, (p - cut) / 0.25)
                ctx.fill(Path(r), with: .color(.white.opacity(0.95 * (1 - q) * (1 - q))))
            }
        case .invertFrame:
            // A, its last frame red, a short look at the negative of B in the middle, then B
            if p < 0.38 {
                MiniScene.draw(ctx, r, MiniScene.a)
                if p >= 0.3 {
                    // (longer than one frame here, so it can be seen on the small tile)
                    var red = ctx
                    red.blendMode = .multiply
                    red.fill(Path(r), with: .color(Color(red: 1, green: 0, blue: 0)))
                }
            } else {
                MiniScene.draw(ctx, r, MiniScene.b)
                if p < 0.62 {
                    var neg = ctx
                    neg.blendMode = .difference
                    neg.fill(Path(r), with: .color(.white))
                }
            }
        case .subjectSlideUp, .subjectSlideDown, .subjectSlideLeft, .subjectSlideRight:
            // a figure from B slides in from its edge over A (motion blur: a few faded copies), then B fills in
            let e = CutTransition.snappy(min(1, p / 0.6), CutTransition.defaultSnap)
            let fill = p <= 0.6 ? 0 : smoothstep((p - 0.6) / 0.4)
            MiniScene.draw(ctx, r, MiniScene.a)
            MiniScene.draw(ctx, r, MiniScene.b, opacity: fill)
            let edge = (s.slideEdge ?? .right).start
            let s = r.height
            func figure(_ k: Double) -> Path {
                let x = r.midX + edge.dx * k * r.width, y = edge.dy * k * r.height
                let head = CGRect(x: x - s * 0.1, y: y + r.maxY - s * 0.92, width: s * 0.2, height: s * 0.2)
                let body = CGRect(x: x - s * 0.2, y: y + r.maxY - s * 0.68, width: s * 0.4, height: s * 0.7)
                var f = Path(ellipseIn: head)
                f.addRoundedRect(in: body, cornerSize: CGSize(width: s * 0.16, height: s * 0.16))
                return f
            }
            let c = MiniScene.color(MiniScene.b.sun)
            let dx = 1 - e
            let speed = p < 0.6 ? abs(CutTransition.snappy(min(1, (p + 0.02) / 0.6), CutTransition.defaultSnap) - e) : 0
            for k in 0..<4 {
                ctx.fill(figure(dx + Double(k) * speed * 1.5), with: .color(c.opacity(k == 0 ? 1 : 0.25)))
            }
        case .glitch:
            // slices jump sideways, the picture flickers between the clips, magenta / cyan bars
            let step = Int(p * 22)
            let on = peak > 0.2
            let flicker = on && step % 3 == 0 ? (p < 0.5 ? MiniScene.b : MiniScene.a) : scene
            let bands = 6
            for b in 0..<bands {
                let band = CGRect(x: r.minX, y: r.minY + r.height * Double(b) / Double(bands),
                                  width: r.width, height: r.height / Double(bands) + 0.5)
                var c = ctx
                c.clip(to: Path(band))
                let shift = on ? sin(Double(step * 7 + b * 13)) * 0.18 * peak : 0
                MiniScene.draw(c, r, flicker, dx: shift)
            }
            if on {
                for b in 0..<3 {
                    let y = r.minY + r.height * (0.5 + 0.45 * sin(Double(step * 5 + b * 11)))
                    let bar = CGRect(x: r.minX, y: y, width: r.width, height: 2.5)
                    ctx.fill(Path(bar), with: .color((b % 2 == 0 ? Color(red: 1, green: 0.1, blue: 0.9) : Color(red: 0.1, green: 1, blue: 1)).opacity(0.8 * peak)))
                }
            }
        }
    }
}

/// A clip effect on a little picture, playing on a loop (None: the picture as it is).
struct FXPreview: View {
    let kind: FXKind?
    /// A still picture at this moment of the loop (0...1) instead of playing.
    var still: Double? = nil

    var body: some View {
        LoopClock(period: kind == .censor || kind == .censorBar ? 2.4 : 1.6, frozen: still) { t in
            SwiftUI.Canvas { ctx, size in
                let r = CGRect(origin: .zero, size: size)
                switch kind {
                case nil:
                    MiniScene.draw(ctx, r, MiniScene.a)
                case .cameraShake:
                    let k = t * .pi * 2
                    MiniScene.draw(ctx, r, MiniScene.a,
                                   dx: 0.035 * (sin(k * 3) + 0.6 * sin(k * 7 + 1)), dy: 0.04 * (cos(k * 4) + 0.5 * sin(k * 9)),
                                   scale: 1.2, rotation: 0.035 * sin(k * 5))
                case .censor:
                    // a patch of squares that follows something across the picture (a face being censored)
                    MiniScene.draw(ctx, r, MiniScene.a)
                    let block = 5.0
                    let aspect = r.width / max(r.height, 1)
                    let cx = r.width * (0.3 + 0.4 * (0.5 - 0.5 * cos(t * .pi * 2))), cy = r.height * 0.45
                    let rad = min(r.width, r.height) * 0.26
                    let cols = Int(ceil(r.width / block)), rows = Int(ceil(r.height / block))
                    for j in 0..<rows {
                        for i in 0..<cols {
                            let x = (Double(i) + 0.5) * block, y = (Double(j) + 0.5) * block
                            guard hypot((x - cx) / 1.0, (y - cy) / 1.15) < rad else { continue }
                            let c = MiniScene.sample(MiniScene.a, u: x / r.width, v: y / r.height, aspect: aspect)
                            ctx.fill(Path(CGRect(x: Double(i) * block, y: Double(j) * block, width: block + 0.5, height: block + 0.5)),
                                     with: .color(MiniScene.color(c)))
                        }
                    }
                case .censorBar:
                    // a black bar over the eyes, moving and turning a little with the head
                    MiniScene.draw(ctx, r, MiniScene.a)
                    let cx = r.width * (0.5 + 0.12 * sin(t * .pi * 2)), cy = r.height * (0.36 + 0.03 * cos(t * .pi * 2))
                    let bar = Path(roundedRect: CGRect(x: -r.width * 0.2, y: -r.height * 0.06, width: r.width * 0.4,
                                                       height: r.height * 0.12), cornerRadius: 1)
                    ctx.fill(bar.applying(CGAffineTransform(rotationAngle: 0.12 * sin(t * .pi * 2))
                                            .concatenating(CGAffineTransform(translationX: cx, y: cy))), with: .color(.black))
                case .dadcam:
                    DadcamPreview.draw(ctx, r, t: t)
                case .lowQuality:
                    LowQualityPreview.draw(ctx, r, t: t)
                case .lensBlur:
                    BokehPreview.lens(ctx, r, t: t)
                case .helios:
                    BokehPreview.helios(ctx, r, t: t)
                case .gaussianBlur:
                    // the little scene going soft and sharp again
                    var soft = ctx
                    soft.addFilter(.blur(radius: 0.5 + 3.5 * (0.5 - 0.5 * cos(t * .pi * 2))))
                    MiniScene.draw(soft, r, MiniScene.a)
                case .wiggle:
                    // the little scene drawn in thin slices, each pushed sideways by its own wave, a new drawing
                    // ten times a second (stop motion, as a new Wiggle starts)
                    let n = 14
                    let drawing = (t * 16).rounded(.down)
                    for k in 0..<n {
                        let y0 = r.minY + r.height * Double(k) / Double(n)
                        var slice = ctx
                        slice.clip(to: Path(CGRect(x: r.minX, y: y0, width: r.width, height: r.height / Double(n) + 0.5)))
                        let wave = sin(Double(k) * 0.9 + drawing * 2.4) * 0.6 + sin(Double(k) * 2.3 - drawing * 4.1) * 0.4
                        MiniScene.draw(slice, r, MiniScene.a, dx: 0.022 * wave, scale: 1.05)
                    }
                case .paper:
                    // the little scene on stained paper, another sheet ten times a second (the app's own photos)
                    MiniScene.draw(ctx, r, MiniScene.a)
                    let n = Int((t * 16).rounded(.down))
                    let sheet = PaperFX(kind: .dirty).sheet(n, seed: 7)
                    if let photo = PaperRenderer.thumb(.dirty, sheet.photo) {
                        var over = ctx
                        over.clip(to: Path(r))
                        over.blendMode = .multiply
                        over.translateBy(x: r.midX, y: r.midY)
                        over.rotate(by: .radians(sheet.angle))
                        // big enough to reach over the tile's corners however it is turned
                        let side = hypot(r.width, r.height) * 1.02
                        let at = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
                        for _ in 0..<2 { over.draw(photo, in: at) }   // twice: the little picture washes the flaws out
                    }
                case .lensDistortion:
                    LensPreview.distortion(ctx, r, t: t)
                case .fisheye:
                    LensPreview.fisheye(ctx, r, t: t)
                case .invertColor:
                    // the little scene flipping to its negative and back
                    var neg = ctx
                    if sin(t * .pi * 2) > 0 { neg.addFilter(.colorInvert()) }
                    MiniScene.draw(neg, r, MiniScene.a)
                case .vhs:
                    // a soft tape picture: colors running right, a jittery line now and then, white dropouts,
                    // ragged dark edges and the VCR's screen text (iOS 1.5.2)
                    let jitter = sin(t * 97) > 0.85 ? 0.015 : 0
                    var soft = ctx
                    soft.addFilter(.blur(radius: 0.7))
                    MiniScene.draw(soft, r, MiniScene.a, dx: jitter)
                    var red = ctx
                    red.blendMode = .screen
                    red.addFilter(.blur(radius: 1.2))
                    MiniScene.draw(red, r, MiniScene.a, dx: 0.03 + jitter, opacity: 0.3)
                    ctx.fill(Path(r), with: .color(Color(red: 0.12, green: 0.05, blue: 0.0).opacity(0.12)))
                    for i in 0..<5 {
                        let f = Double(i) * 0.37 + floor(t * 12) * 0.13
                        let x = r.minX + r.width * (f * 7.1).truncatingRemainder(dividingBy: 1)
                        let y = r.minY + r.height * (f * 3.3).truncatingRemainder(dividingBy: 1)
                        ctx.fill(Path(CGRect(x: x, y: y, width: r.width * 0.12, height: 1)), with: .color(.white.opacity(0.8)))
                    }
                    ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: 2 + jitter * 60, height: r.height)), with: .color(.black.opacity(0.85)))
                    ctx.fill(Path(CGRect(x: r.maxX - 1.5, y: r.minY, width: 1.5, height: r.height)), with: .color(.black.opacity(0.85)))
                    ctx.draw(Text("SP \u{25B6}").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.9)),
                             at: CGPoint(x: r.maxX - 4, y: r.minY + 3), anchor: .topTrailing)
                case .dropShadow:
                    // a smaller picture floating over a plain background, its shadow falling down right
                    ctx.fill(Path(r), with: .color(Color(white: 0.82)))
                    let inner = r.insetBy(dx: r.width * 0.2, dy: r.height * 0.2)
                    let lift = 0.5 + 0.5 * sin(t * .pi * 2)
                    var sh = ctx
                    sh.addFilter(.blur(radius: 2 + 2 * lift))
                    sh.fill(Path(inner.offsetBy(dx: 3 + 3 * lift, dy: 3 + 3 * lift)), with: .color(.black.opacity(0.55)))
                    var pic = ctx
                    pic.clip(to: Path(inner))
                    MiniScene.draw(pic, inner, MiniScene.a)
                case .contactShadow:
                    // a picture standing on a pale floor, its shadow lying in front of it and swinging left and right
                    ctx.fill(Path(r), with: .color(Color(white: 0.86)))
                    let pic = CGRect(x: r.midX - r.width * 0.2, y: r.minY + r.height * 0.14,
                                     width: r.width * 0.4, height: r.height * 0.5)
                    let lean = 0.6 * sin(t * .pi * 2)
                    let len = r.height * 0.26
                    var floor = Path()
                    floor.move(to: CGPoint(x: pic.minX, y: pic.maxY))
                    floor.addLine(to: CGPoint(x: pic.maxX, y: pic.maxY))
                    floor.addLine(to: CGPoint(x: pic.maxX + lean * len, y: pic.maxY + len))
                    floor.addLine(to: CGPoint(x: pic.minX + lean * len, y: pic.maxY + len))
                    floor.closeSubpath()
                    var sh = ctx
                    sh.addFilter(.blur(radius: 2.5))
                    sh.fill(floor, with: .linearGradient(Gradient(colors: [.black.opacity(0.6), .black.opacity(0.1)]),
                                                         startPoint: CGPoint(x: 0, y: pic.maxY),
                                                         endPoint: CGPoint(x: 0, y: pic.maxY + len)))
                    var p = ctx
                    p.clip(to: Path(pic))
                    MiniScene.draw(p, pic, MiniScene.a)
                case .stopMotion, .slowShutter:
                    // the scene moving in steps (8 a second); Slow Shutter smears each step
                    let fps = 8.0
                    let held = (t * 1.6 * fps).rounded(.down) / (1.6 * fps)
                    let x = { (u: Double) in -0.2 + 0.4 * (0.5 - 0.5 * cos(u * .pi * 2)) }
                    if kind == .slowShutter {
                        for k in 0..<6 {
                            MiniScene.draw(ctx, r, MiniScene.a, dx: x(held + Double(k) * 0.012), scale: 1.4, opacity: k == 0 ? 1 : 0.3)
                        }
                    } else {
                        MiniScene.draw(ctx, r, MiniScene.a, dx: x(held), scale: 1.4)
                    }
                }
            }
        }
    }
}
