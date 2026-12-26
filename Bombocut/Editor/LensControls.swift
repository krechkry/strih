import SwiftUI
import UIKit

extension EditorModel {
    /// The lens bends the outline of what the panel is on too (a text, a GIF, a cut-out, a Stack of layers): there is no
    /// circle and no edge to hide.
    var lensBendsShape: Bool {
        switch fxTarget {
        case .layer(let i): return !project.overlays[i].isAdjustment && project.overlays[i].bendsAsShape
        case .stack(let k):
            let s = project.stacks[k]
            return s.clipIDs.isEmpty || s.key != nil || s.crop?.bendsAsShape == true
        case .clip(let i):
            let c = project.clips[i]
            return c.key != nil || c.crop?.bendsAsShape == true || SeeThroughMedia.file(c.mediaFile)
        case nil: return false
        }
    }
}

/// iOS 1.6 12 Lens distortion: its Adjust page.
struct LensDistortionControls: View {
    @ObservedObject var model: EditorModel
    let d: LensDistortionFX

    private func set(_ change: (inout LensDistortionFX) -> Void) -> ClipFX.Change {
        var n = d
        change(&n)
        return { $0.distortion = n }
    }

    var body: some View {
        // both ways from the middle, where it holds for a moment
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc("Distortion")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((d.amount * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { d.amount }, set: { x in
                        let v = abs(x) < 0.04 ? 0 : x
                        if v == 0, d.amount != 0 { UISelectionFeedbackGenerator().selectionChanged() }
                        model.editFX(set { $0.amount = v })
                    }), in: -1...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .doubleTapReset { model.liveEditBegan(); model.editFX(set { $0.amount = 0 }); model.liveEditEnded() }
        }
        FXSliderRow(model: model, title: "Color fringe", value: d.fringe) { x in model.editFX(set { $0.fringe = x }) }
        if !model.lensBendsShape {
            OnOffRow(title: "Hide edges", isOn: d.hideEdges) { on in model.changeFX(set { $0.hideEdges = on }) }
        }
    }
}

/// iOS 1.6 12 Fisheye: its Adjust page.
struct FisheyeControls: View {
    @ObservedObject var model: EditorModel
    let f: FisheyeFX

    private func set(_ change: (inout FisheyeFX) -> Void) -> ClipFX.Change {
        var n = f
        change(&n)
        return { $0.fisheye = n }
    }

    var body: some View {
        FXSliderRow(model: model, title: "Distortion", value: f.amount) { x in model.editFX(set { $0.amount = x }) }
        if !model.lensBendsShape {
            FXSliderRow(model: model, title: "Circle size", value: f.size) { x in model.editFX(set { $0.size = x }) }
            FXSliderRow(model: model, title: "Soft edge", value: f.softness) { x in model.editFX(set { $0.softness = x }) }
            FXSliderRow(model: model, title: "Dark edges", value: f.shade) { x in model.editFX(set { $0.shade = x }) }
        }
        FXSliderRow(model: model, title: "Color fringe", value: f.fringe) { x in model.editFX(set { $0.fringe = x }) }
    }
}

/// The library tiles: the little scene with a few straight lines, bent by the same math as the picture.
enum LensPreview {
    static func distortion(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        // out, straight, in, and back
        let d = LensDistortionFX(amount: 0.9 * sin(t * .pi * 2))
        scene(ctx, r, LensBend.of(d, size: r.size))
    }

    static func fisheye(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        ctx.fill(Path(r), with: .color(.black))
        let f = FisheyeFX(amount: 0.45 + 0.4 * (0.5 - 0.5 * cos(t * .pi * 2)))
        let b = LensBend.of(f, size: r.size)
        let ring = Path(ellipseIn: CGRect(x: r.midX - b.circle, y: r.midY - b.circle, width: 2 * b.circle, height: 2 * b.circle))
        var c = ctx
        c.clip(to: ring)
        scene(c, r, b)
        c.fill(Path(r), with: .radialGradient(Gradient(colors: [.clear, .black.opacity(0.75)]), center: CGPoint(x: r.midX, y: r.midY),
                                              startRadius: b.circle * 0.65, endRadius: b.circle))
    }

    /// Where a point of the straight scene ends up.
    private static func bent(_ p: CGPoint, _ r: CGRect, _ b: LensBend) -> CGPoint {
        let dx = Double(p.x - r.midX), dy = Double(p.y - r.midY), d = hypot(dx, dy)
        guard d > 0.01 else { return p }
        var lo = 0.0, hi = d * 6
        for _ in 0..<16 {
            let m = (lo + hi) / 2
            if b.source(m) < d { lo = m } else { hi = m }
        }
        let k = lo / d
        return CGPoint(x: Double(r.midX) + dx * k, y: Double(r.midY) + dy * k)
    }

    private static func scene(_ ctx: GraphicsContext, _ r: CGRect, _ b: LensBend) {
        let look = MiniScene.a
        func line(_ n: Int, _ at: (Double) -> CGPoint) -> Path {
            var p = Path()
            for k in 0...n {
                let q = bent(at(Double(k) / Double(n)), r, b)
                if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            return p
        }
        ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [MiniScene.color(look.top), MiniScene.color(look.bottom)]),
                                                startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
        let sun = CGPoint(x: r.minX + r.width * 0.64, y: r.minY + r.height * 0.36), s = Double(r.height) * 0.15
        ctx.fill(line(24) { CGPoint(x: Double(sun.x) + cos($0 * 2 * .pi) * s, y: Double(sun.y) + sin($0 * 2 * .pi) * s) },
                 with: .color(MiniScene.color(look.sun)))
        var hill = line(24) { CGPoint(x: Double(r.minX) + Double(r.width) * (1.4 * $0 - 0.2), y: Double(r.minY) + Double(r.height) * 0.7) }
        hill.addLine(to: CGPoint(x: r.maxX + r.width, y: r.maxY + r.height))
        hill.addLine(to: CGPoint(x: r.minX - r.width, y: r.maxY + r.height))
        hill.closeSubpath()
        ctx.fill(hill, with: .color(MiniScene.color(look.hill)))
        let step = Double(r.height) / 4
        for k in -4...4 {
            let x = Double(r.midX) + (Double(k) + 0.5) * step, y = Double(r.midY) + (Double(k) + 0.5) * step
            for p in [line(16) { CGPoint(x: x, y: Double(r.minY) + Double(r.height) * (1.4 * $0 - 0.2)) },
                      line(16) { CGPoint(x: Double(r.minX) + Double(r.width) * (1.4 * $0 - 0.2), y: y) }] {
                ctx.stroke(p, with: .color(.white.opacity(0.55)), lineWidth: 0.8)
            }
        }
    }
}
