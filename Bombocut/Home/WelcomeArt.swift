import SwiftUI

/// The welcome page's picture: a small editor that runs by itself. The timeline slides under Bombo, who sits on the
/// playhead, and the video above shows the clip he is on, with its caption: film it, cut it, add effects, done.
/// Drawn live from our own characters (MemeArt), nothing loaded. Holds still with Reduce Motion.
struct WelcomeArt: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        let words = Self.scenes.map { loc($0.words) }
        SwiftUI.TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { ctx in
            let t = reduceMotion ? Self.stillTime : ctx.date.timeIntervalSince(start)
            WelcomeArtFrame(t: t, words: words)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct Scene {
        let meme: Meme
        let words: String
        /// The clip's color: a hue of the same family as the editor drawing in `EditorMock`.
        let hue: Double
    }

    static let scenes: [Scene] = [
        Scene(meme: .cameraGrin, words: "Film it.", hue: 0.62),
        Scene(meme: .nerdCat, words: "Cut it.", hue: 0.76),
        Scene(meme: .explosionCat, words: "Add effects.", hue: 0.92),
        Scene(meme: .thumbsUpCat, words: "Done.", hue: 0.5),
    ]
    /// Seconds a clip stays under the playhead.
    static let sceneLength = 2.4
    static let loopLength = sceneLength * Double(scenes.count)
    /// The picture for Reduce Motion: the first clip, its caption all there.
    static let stillTime = 1.3
}

/// One moment of the picture (no clock of its own, so a test can draw it too).
struct WelcomeArtFrame: View {
    let t: Double
    let words: [String]

    var body: some View {
        SwiftUI.Canvas { ctx, size in Self.draw(&ctx, size: size, t: t, words: words) }
            .clipped()
    }

    /// Which clip is under the playhead, and how far through it (0...1).
    static func place(at t: Double) -> (index: Int, part: Double) {
        let loop = WelcomeArt.loopLength
        let inLoop = t - (t / loop).rounded(.down) * loop
        let pos = inLoop / WelcomeArt.sceneLength
        let i = min(WelcomeArt.scenes.count - 1, max(0, Int(pos)))
        return (i, pos - Double(i))
    }

    private static func color(_ hue: Double, _ top: Bool) -> Color {
        Color(hue: hue, saturation: top ? 0.4 : 0.42, brightness: top ? 0.52 : 0.2)
    }

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, words: [String]) {
        guard size.width > 40, size.height > 120 else { return }
        // the timeline takes a third, the video the rest
        let laneH = min(118, max(84, size.height * 0.28))
        let gap: CGFloat = 26
        let videoH = size.height - laneH - gap
        let videoW = min(size.width * 0.78, videoH * 0.86)
        let video = CGRect(x: (size.width - videoW) / 2, y: 0, width: videoW, height: videoH)
        let now = place(at: t)
        drawVideo(&ctx, in: video, t: t, now: now, words: words)
        let lanes = CGRect(x: 0, y: videoH + gap, width: size.width, height: laneH)
        drawTimeline(&ctx, in: lanes, t: t, now: now, words: words)
    }

    // MARK: the video

    private static func drawVideo(_ ctx: inout GraphicsContext, in r: CGRect, t: Double, now: (index: Int, part: Double), words: [String]) {
        let scene = WelcomeArt.scenes[now.index]
        let frame = Path(roundedRect: r, cornerRadius: 26, style: .continuous)
        let inScene = now.part * WelcomeArt.sceneLength
        ctx.drawLayer { l in
            l.clip(to: frame)
            l.fill(Path(r), with: .linearGradient(Gradient(colors: [color(scene.hue, true), color(scene.hue, false)]),
                                                  startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
            // the character lands with a small bounce on every cut
            let land = 1 + 0.16 * exp(-inScene * 7) * cos(inScene * 16)
            let side = min(r.width * 0.86, r.height * 0.74) * CGFloat(land)
            let at = CGPoint(x: r.midX - side / 2, y: r.minY + r.height * 0.42 - side / 2)
            var m = l
            m.translateBy(x: at.x, y: at.y)
            MemeView.draw(MemeCache.shared.layers(scene.meme), in: m, size: CGSize(width: side, height: side), t: t, mood: 0, color: Theme.accent)
        }
        ctx.stroke(frame, with: .color(.white.opacity(0.14)), lineWidth: 1)
        // the caption, the way the app's captions pop in
        let text = words.indices.contains(now.index) ? words[now.index] : ""
        let pop = min(1, max(0, (inScene - 0.18) / 0.16))
        guard pop > 0 else { return }
        let k = CGFloat(0.8 + 0.2 * pop)
        var c = ctx
        c.opacity = pop
        c.translateBy(x: r.midX, y: r.maxY - r.height * 0.115)
        c.scaleBy(x: k, y: k)
        let fontSize = min(34, r.width * 0.125)
        let label = ctx.resolve(Text(verbatim: text).font(.system(size: fontSize)).fontWeight(.black).foregroundStyle(Color.white))
        let shade = ctx.resolve(Text(verbatim: text).font(.system(size: fontSize)).fontWeight(.black).foregroundStyle(Color.black))
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * Double.pi
            c.draw(shade, at: CGPoint(x: cos(a) * 2.6, y: sin(a) * 2.6 + 1), anchor: .center)
        }
        c.draw(label, at: .zero, anchor: .center)
    }

    // MARK: the timeline

    private static func drawTimeline(_ ctx: inout GraphicsContext, in r: CGRect, t: Double, now: (index: Int, part: Double), words: [String]) {
        let count = WelcomeArt.scenes.count
        let clipW = min(190, max(132, r.width * 0.4))
        let mid = r.midX
        let loop = (t / WelcomeArt.loopLength).rounded(.down)
        let here = loop * Double(count) + Double(now.index) + now.part
        let chipH = r.height * 0.21
        let clipH = r.height * 0.46
        let waveH = r.height * 0.21
        let space = (r.height - chipH - clipH - waveH) / 2
        let reach = Int((r.width / 2 / clipW).rounded(.up)) + 1
        let first = Int(here.rounded(.down)) - reach
        for i in first...(first + 2 * reach) {
            let k = ((i % count) + count) % count
            let scene = WelcomeArt.scenes[k]
            let x = mid + CGFloat(Double(i) - here) * clipW
            let clip = CGRect(x: x + 1.5, y: r.minY + chipH + space, width: clipW - 3, height: clipH)
            guard clip.maxX > r.minX, clip.minX < r.maxX else { continue }
            let on = k == now.index && x <= mid && x + clipW > mid
            drawClip(&ctx, clip, scene, on: on)
            let chip = CGRect(x: x + clipW * 0.1, y: r.minY, width: clipW * 0.72, height: chipH)
            drawChip(&ctx, chip, words.indices.contains(k) ? words[k] : "", on: on)
            let wave = CGRect(x: x, y: clip.maxY + space, width: clipW, height: waveH)
            drawWave(&ctx, wave, seed: k)
        }
        // the playhead, with Bombo on it
        let line = CGRect(x: mid - 1.25, y: r.minY - 8, width: 2.5, height: r.height + 8)
        ctx.fill(Path(roundedRect: line, cornerRadius: 1.25), with: .color(.white))
        let hop = CGFloat(abs(sin(t * Double.pi / 0.6))) * 3
        BomboHead.draw(&ctx, center: CGPoint(x: mid, y: r.minY - 13 - hop), size: 30, t: t)
    }

    private static func drawClip(_ ctx: inout GraphicsContext, _ r: CGRect, _ scene: WelcomeArt.Scene, on: Bool) {
        let tile = Path(roundedRect: r, cornerRadius: 9, style: .continuous)
        ctx.drawLayer { l in
            l.clip(to: tile)
            l.fill(Path(r), with: .linearGradient(Gradient(colors: [color(scene.hue, true), color(scene.hue, false)]),
                                                  startPoint: CGPoint(x: r.minX, y: r.minY), endPoint: CGPoint(x: r.minX, y: r.maxY)))
            // the filmstrip: the same character over and over, still
            let side = r.height
            let layers = MemeCache.shared.layers(scene.meme)
            var x = r.minX
            while x < r.maxX {
                var m = l
                m.translateBy(x: x + 3, y: r.minY + 3)
                MemeView.draw(layers, in: m, size: CGSize(width: side - 6, height: side - 6), t: 0, mood: 0, color: Theme.accent.opacity(on ? 1 : 0.62))
                x += side
                l.fill(Path(CGRect(x: x - 0.4, y: r.minY, width: 0.8, height: r.height)), with: .color(.black.opacity(0.25)))
            }
        }
        if on { ctx.stroke(tile, with: .color(Theme.accent), lineWidth: 2) }
    }

    private static func drawChip(_ ctx: inout GraphicsContext, _ r: CGRect, _ text: String, on: Bool) {
        let tile = Path(roundedRect: r, cornerRadius: r.height * 0.3, style: .continuous)
        ctx.fill(tile, with: .color(on ? Theme.accent : Theme.panel2))
        let label = ctx.resolve(Text(verbatim: text).font(.system(size: r.height * 0.55)).fontWeight(.heavy)
            .foregroundStyle(on ? Color.black : Color.white.opacity(0.7)))
        ctx.draw(label, at: CGPoint(x: r.minX + 8, y: r.midY), anchor: .leading)
    }

    private static func drawWave(_ ctx: inout GraphicsContext, _ r: CGRect, seed: Int) {
        let step: CGFloat = 4
        let bars = Int(r.width / step)
        guard bars > 0 else { return }
        var p = Path()
        for i in 0..<bars {
            // made up, the same every time
            let a = sin(Double(i) * 0.9 + Double(seed) * 2.1)
            let b = sin(Double(i) * 0.37 + Double(seed))
            let level = 0.22 + 0.78 * abs(a * b)
            let h = max(2, r.height * CGFloat(level))
            let bar = CGRect(x: r.minX + CGFloat(i) * (r.width / CGFloat(bars)), y: r.midY - h / 2, width: 2.2, height: h)
            p.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.1, height: 1.1))
        }
        ctx.fill(p, with: .color(Theme.accent.opacity(0.5)))
    }
}

/// Bombo's head on its own: the Helper's lime ball with his eyes and smile (`BomboIcon.face`).
enum BomboHead {
    static func draw(_ ctx: inout GraphicsContext, center: CGPoint, size: CGFloat, t: Double) {
        let ball = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        ctx.fill(Path(ellipseIn: ball), with: .color(Theme.accent))
        BomboIcon.face(&ctx, center: CGPoint(x: center.x, y: center.y + size * 0.02), k: size * 0.92, color: .black.opacity(0.85))
    }
}
