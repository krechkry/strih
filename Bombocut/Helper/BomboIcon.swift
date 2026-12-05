import SwiftUI

/// Bombo's mark (the Helper's button): a comic speech bubble with Bombo inside, the lime ball with two eyes and
/// a smile, like the ball that flies out of it. Our own drawing, reserved like the rest of the app's art
/// (TRADEMARK.md). Three looks were drawn on 2026-12-05; `.ball` is the one in the app.
struct BomboIcon: View {
    enum Look: CaseIterable {
        /// White bubble outline, the lime ball with a face inside (the app's).
        case ball
        /// White bubble outline, a lime face drawn straight in it.
        case face
        /// A lime bubble with a dark face.
        case filled
    }

    var look: Look = .ball
    var size: CGFloat = 24

    var body: some View {
        SwiftUI.Canvas { ctx, s in BomboIcon.draw(&ctx, in: CGRect(origin: .zero, size: s), look: look) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The bubble: a rounded body and a short tail at the bottom right, in `r`.
    static func bubble(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let bodyH = h * 0.8
        let c = min(w, bodyH) * 0.26
        let x0 = r.minX, y0 = r.minY, x1 = r.minX + w, yb = r.minY + bodyH
        var p = Path()
        p.move(to: CGPoint(x: x0 + c, y: y0))
        p.addArc(tangent1End: CGPoint(x: x1, y: y0), tangent2End: CGPoint(x: x1, y: yb), radius: c)
        p.addArc(tangent1End: CGPoint(x: x1, y: yb), tangent2End: CGPoint(x: x0, y: yb), radius: c)
        p.addLine(to: CGPoint(x: x0 + w * 0.8, y: yb))
        p.addLine(to: CGPoint(x: x0 + w * 0.86, y: r.maxY))
        p.addLine(to: CGPoint(x: x0 + w * 0.56, y: yb))
        p.addArc(tangent1End: CGPoint(x: x0, y: yb), tangent2End: CGPoint(x: x0, y: y0), radius: c)
        p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x1, y: y0), radius: c)
        p.closeSubpath()
        return p
    }

    /// Two eyes and a smile around `center`, `k` = face size.
    static func face(_ ctx: inout GraphicsContext, center o: CGPoint, k: CGFloat, color: Color) {
        let ew = k * 0.17, eh = k * 0.25
        for side in [-1.0, 1.0] {
            let ex = o.x + CGFloat(side) * k * 0.2
            ctx.fill(Path(ellipseIn: CGRect(x: ex - ew / 2, y: o.y - k * 0.2 - eh / 2, width: ew, height: eh)), with: .color(color))
        }
        var smile = Path()
        smile.move(to: CGPoint(x: o.x - k * 0.24, y: o.y + k * 0.1))
        smile.addQuadCurve(to: CGPoint(x: o.x + k * 0.24, y: o.y + k * 0.1), control: CGPoint(x: o.x, y: o.y + k * 0.36))
        ctx.stroke(smile, with: .color(color), style: StrokeStyle(lineWidth: max(1, k * 0.09), lineCap: .round))
    }

    static func draw(_ ctx: inout GraphicsContext, in rect: CGRect, look: Look) {
        let line = max(1.4, rect.width * 0.085)
        let r = rect.insetBy(dx: line / 2 + rect.width * 0.02, dy: line / 2 + rect.height * 0.04)
        let bubble = bubble(in: r)
        let bodyH = r.height * 0.8
        let mid = CGPoint(x: r.midX, y: r.minY + bodyH / 2)
        let lime = Theme.accent
        let dark = Color.black.opacity(0.85)
        let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        switch look {
        case .ball:
            ctx.stroke(bubble, with: .color(.white), style: style)
            let d = bodyH * 0.66
            ctx.fill(Path(ellipseIn: CGRect(x: mid.x - d / 2, y: mid.y - d / 2, width: d, height: d)), with: .color(lime))
            face(&ctx, center: CGPoint(x: mid.x, y: mid.y + d * 0.02), k: d, color: dark)
        case .face:
            ctx.stroke(bubble, with: .color(.white), style: style)
            face(&ctx, center: CGPoint(x: mid.x, y: mid.y + bodyH * 0.04), k: bodyH * 0.72, color: lime)
        case .filled:
            ctx.fill(bubble, with: .color(lime))
            ctx.stroke(bubble, with: .color(lime), style: style)
            face(&ctx, center: CGPoint(x: mid.x, y: mid.y + bodyH * 0.04), k: bodyH * 0.72, color: dark)
        }
    }
}
