import CoreGraphics
import CoreImage
import SwiftUI
import UIKit

/// Bombo stickers (1.5): our own art as layers, offline and bundled. The meme cast (drawn and moving, see
/// MemeView / MemeArt), Bombo's face (the Helper's mark), the Absolute Cinema sticker and the basic circles and
/// arrows (BasicGifs.swift, iOS 1.5.2 34). All are one color
/// (GifColors.swift; a color layer starts lime) on a see-through background. Never anything from `assets/memes` (real memes).
enum Sticker: Hashable, Identifiable {
    case meme(Meme)
    case bombo          // the white bubble with Bombo's face in it (the Helper's button)
    case bomboFilled    // a filled bubble with a dark face
    case cinema         // "ABSOLUTE CINEMA", the green guy with his hands up (art/store/sticker.png)
    case basic(BasicGif)    // circles, arrows, rays, underlines, marks drawn on, then wiggling (BasicGifs.swift, 1.5.2 34, 38)

    /// Not in the GIFs library: one color all over, a color layer (Background, iOS 1.6 10).
    case solid

    static let all: [Sticker] = [.bombo, .bomboFilled] + Meme.allCases.map { .meme($0) } + [.cinema]
        + BasicGif.allCases.map { .basic($0) }

    /// A moment where it looks whole (layer thumbnails, Reduce Motion): the basics draw themselves on first.
    var stillMoment: Double {
        if case .basic = self { return BasicGif.still }
        return 0.4
    }

    /// Saved in the project (`OverlayKind.sticker`).
    var id: String {
        switch self {
        case .meme(let m): return "meme." + m.rawValue
        case .bombo: return "bombo"
        case .bomboFilled: return "bombo.filled"
        case .cinema: return "cinema"
        case .basic(let b): return "basic." + b.rawValue
        case .solid: return "solid"
        }
    }

    init?(id: String) {
        if id.hasPrefix("meme."), let m = Meme(rawValue: String(id.dropFirst(5))) { self = .meme(m); return }
        if id.hasPrefix("basic."), let b = BasicGif(rawValue: String(id.dropFirst(6))) { self = .basic(b); return }
        switch id {
        case "bombo": self = .bombo
        case "bombo.filled": self = .bomboFilled
        case "cinema": self = .cinema
        case "solid": self = .solid
        default: return nil
        }
    }

    /// English name (translated with `loc`).
    var name: String {
        switch self {
        case .bombo: return "Bombo"
        case .bomboFilled: return "Bombo bubble"
        case .cinema: return "Absolute Cinema"
        case .basic(let b): return b.name
        case .solid: return "Color"
        case .meme(let m):
            switch m {
            case .cameraGrin: return "Camera grin"
            case .shocked: return "Shocked"
            case .explosionCat: return "Explosion cat"
            case .investigating: return "Investigating"
            case .trainDuo: return "Train duo"
            case .smugCat: return "Smug cat"
            case .nerdCat: return "Nerd cat"
            case .ipodFloat: return "iPod float"
            case .absoluteCinema: return "Cinema hands"
            case .deadpan: return "The green guy"
            case .suspicious: return "Suspicious"
            case .thumbsUpCat: return "Thumbs up cat"
            }
        }
    }
}

/// Draws a sticker at a moment of its own (seconds since the layer starts): the same picture every time for the
/// same moment, so preview and export match and Reduce Motion never freezes an export.
enum StickerRenderer {
    /// `side` pixels square, transparent around the drawing.
    static func cgImage(_ s: Sticker, color: RGBA, t: Double, side: Int) -> CGImage? {
        let n = max(8, min(side, 2048))
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // the art is drawn y-down (like SwiftUI)
        ctx.translateBy(x: 0, y: CGFloat(n))
        ctx.scaleBy(x: 1, y: -1)
        let ink = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        switch s {
        case .meme(let m): drawMeme(m, in: ctx, side: CGFloat(n), t: t, ink: ink)
        case .bombo, .bomboFilled: drawBombo(filled: s == .bomboFilled, in: ctx, side: CGFloat(n), t: t, ink: ink)
        case .cinema: drawCinema(in: ctx, side: CGFloat(n), t: t, ink: ink)
        case .basic(let b): b.draw(in: ctx, side: CGFloat(n), t: t, ink: ink)
        case .solid:
            ctx.setFillColor(ink)
            ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
        }
        return ctx.makeImage()
    }

    static func ciImage(_ s: Sticker, color: RGBA, t: Double, side: Int) -> CIImage? {
        cgImage(s, color: color, t: t, side: side).map { CIImage(cgImage: $0) }
    }

    // MARK: Memes (same drawing as MemeView.draw, in Core Graphics so it runs while rendering video)

    private static func drawMeme(_ m: Meme, in ctx: CGContext, side: CGFloat, t: Double, ink: CGColor) {
        let s = side / 480
        ctx.saveGState()
        ctx.scaleBy(x: s, y: s)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for layer in MemeCache.shared.layers(m) {
            let state = layer.state(at: t)
            guard state.visible else { continue }
            ctx.saveGState()
            ctx.concatenate(state.transform)
            if let gap = layer.gap {
                ctx.setBlendMode(.destinationOut)
                ctx.addPath(gap.cgPath)
                ctx.setFillColor(gray: 0, alpha: 1)
                ctx.fillPath()
                ctx.setBlendMode(.normal)
            }
            ctx.addPath(layer.path.cgPath)
            ctx.setFillColor(ink)
            ctx.fillPath(using: .evenOdd)
            if let mouth = layer.spec.mouth { cutMouth(mouth, in: ctx) }
            if state.blink > 0 {
                for eye in layer.spec.eyes {
                    let h = 2 * eye.ry * CGFloat(state.blink)
                    ctx.setFillColor(ink)
                    ctx.fillEllipse(in: CGRect(x: eye.x - eye.rx, y: eye.y - h / 2, width: 2 * eye.rx, height: h))
                }
            }
            ctx.restoreGState()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The mood mouth at mood 0 (the drawing as it is), cut out: MemeView.cutMouth with k = 0.
    private static func cutMouth(_ m: MemeMouth, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.setLineCap(.round)
        let line = CGMutablePath()
        line.move(to: CGPoint(x: m.x - m.half, y: m.y))
        line.addQuadCurve(to: CGPoint(x: m.x + m.half, y: m.y), control: CGPoint(x: m.x, y: m.flat))
        ctx.setLineWidth(m.width)
        ctx.addPath(line)
        ctx.strokePath()
        let lower = CGMutablePath()
        lower.move(to: CGPoint(x: m.x - m.lipHalf, y: m.lipY))
        lower.addQuadCurve(to: CGPoint(x: m.x + m.lipHalf, y: m.lipY), control: CGPoint(x: m.x, y: m.lipY + m.lipSag))
        ctx.setLineWidth(m.lipWidth)
        ctx.addPath(lower)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: Bombo (BomboIcon's drawing, with a little bounce)

    private static func drawBombo(filled: Bool, in ctx: CGContext, side: CGFloat, t: Double, ink: CGColor) {
        // a soft hop every 1.6 s, the face tilting with it
        let hop = max(0, sin(2 * Double.pi * t / 1.6))
        let lift = CGFloat(hop * hop) * side * 0.05
        ctx.saveGState()
        ctx.translateBy(x: side / 2, y: side / 2 - lift)
        ctx.rotate(by: CGFloat(sin(2 * Double.pi * t / 3.2)) * 0.06)
        ctx.translateBy(x: -side / 2, y: -side / 2)
        let rect = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.08, dy: side * 0.12)
        let line = max(1.4, rect.width * 0.07)
        let r = rect.insetBy(dx: line / 2, dy: line / 2)
        let bubble = BomboIcon.bubble(in: r).cgPath
        let bodyH = r.height * 0.8
        let mid = CGPoint(x: r.midX, y: r.minY + bodyH / 2 + bodyH * 0.04)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        if filled {
            ctx.addPath(bubble)
            ctx.setFillColor(ink)
            ctx.fillPath()
            face(in: ctx, center: mid, k: bodyH * 0.72, ink: CGColor(gray: 0, alpha: 0.85), blink: blink(t))
        } else {
            ctx.addPath(bubble)
            ctx.setStrokeColor(gray: 1, alpha: 1)
            ctx.setLineWidth(line)
            ctx.strokePath()
            face(in: ctx, center: mid, k: bodyH * 0.72, ink: ink, blink: blink(t))
        }
        ctx.restoreGState()
    }

    /// 0 open ... 1 shut, a quick blink every 3 s.
    private static func blink(_ t: Double) -> Double {
        let u = MemeLayer.frac(t / 3 + 0.3)
        return u < 0.06 ? sin(Double.pi * u / 0.06) : 0
    }

    private static func face(in ctx: CGContext, center o: CGPoint, k: CGFloat, ink: CGColor, blink: Double) {
        let ew = k * 0.17, eh = k * 0.25 * CGFloat(max(0.12, 1 - blink))
        ctx.setFillColor(ink)
        for side in [-1.0, 1.0] {
            let ex = o.x + CGFloat(side) * k * 0.2
            ctx.fillEllipse(in: CGRect(x: ex - ew / 2, y: o.y - k * 0.2 - eh / 2, width: ew, height: eh))
        }
        let smile = CGMutablePath()
        smile.move(to: CGPoint(x: o.x - k * 0.24, y: o.y + k * 0.1))
        smile.addQuadCurve(to: CGPoint(x: o.x + k * 0.24, y: o.y + k * 0.1), control: CGPoint(x: o.x, y: o.y + k * 0.36))
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1, k * 0.09))
        ctx.setLineCap(.round)
        ctx.addPath(smile)
        ctx.strokePath()
    }

    // MARK: Absolute Cinema (bundled picture, used as a shape and filled with the color)

    private static let cinemaArt: CGImage? = {
        guard let url = Bundle.main.url(forResource: "sticker-cinema", withExtension: "png"),
              let img = UIImage(contentsOfFile: url.path) else { return nil }
        return img.cgImage
    }()

    private static func drawCinema(in ctx: CGContext, side: CGFloat, t: Double, ink: CGColor) {
        guard let art = cinemaArt else { return }
        // a gentle pulse, like the memes breathe
        let k = 1 + CGFloat(sin(2 * Double.pi * t / 1.4)) * 0.025
        let r = CGRect(x: 0, y: 0, width: side, height: side)
        ctx.saveGState()
        ctx.translateBy(x: side / 2, y: side / 2)
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -side / 2, y: -side / 2)
        // back to y-up for the picture
        ctx.translateBy(x: 0, y: side)
        ctx.scaleBy(x: 1, y: -1)
        // the picture's shape, filled with the color
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.draw(art, in: r)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(ink)
        ctx.fill(r)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

/// A sticker in the picker: moving (the memes and Bombo, held still with Reduce Motion), in its color.
struct StickerPreview: View {
    let sticker: Sticker
    let color: RGBA

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
            let t = reduceMotion ? sticker.stillMoment : tileMoment(ctx.date.timeIntervalSince(start))
            if let img = StickerRenderer.cgImage(sticker, color: color, t: t, side: 180) {
                Image(decorative: img, scale: 1).resizable().scaledToFit()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// The basics draw themselves on again every 2.5 s in the picker, so you see how they come in.
    private func tileMoment(_ t: Double) -> Double {
        if case .basic = sticker { return t.truncatingRemainder(dividingBy: 2.5) }
        return t
    }
}
