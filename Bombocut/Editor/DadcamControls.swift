import SwiftUI

/// EFF-05 Dadcam: its Adjust page (few controls on purpose, the factory look is the reference look).
struct DadcamControls: View {
    @ObservedObject var model: EditorModel
    let d: DadcamFX

    var body: some View {
        slider("Strength", d.strength) { x in model.editFX { $0.dadcam = { var n = d; n.strength = x; return n }() } }
        resolution
        slider("Glow", d.glow) { x in model.editFX { $0.dadcam = { var n = d; n.glow = x; return n }() } }
        slider("Stars", d.stars) { x in model.editFX { $0.dadcam = { var n = d; n.stars = x; return n }() } }
        slider("Lens dirt", d.dirt) { x in model.editFX { $0.dadcam = { var n = d; n.dirt = x; return n }() } }
        slider("Sharpening", d.sharpen) { x in model.editFX { $0.dadcam = { var n = d; n.sharpen = x; return n }() } }
        choice("Color", DadcamColor.allCases, d.color, title: { loc($0.title) }) { c in
            model.changeFX { $0.dadcam = { var n = d; n.color = c; return n }() }
        }
    }

    /// Krystof 2026-12-15: one slider from 144p to 720p that snaps to the standard qualities, a light tick on each.
    private var resolution: some View {
        let all = DadcamResolution.allCases
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc("Resolution")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: d.resolution.title).font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { Double(d.resolution.step) }, set: { x in
                        let r = DadcamResolution.snapped(x)
                        guard r != d.resolution else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        model.editFX { $0.dadcam = { var n = d; n.resolution = r; return n }() }
                    }), in: 0...Double(all.count - 1),
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
            HStack {
                Text(verbatim: all.first?.title ?? "")
                Spacer()
                Text(verbatim: all.last?.title ?? "")
            }
            .font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
        }
    }

    private func choice<T: Hashable>(_ label: String, _ all: [T], _ current: T, title: @escaping (T) -> String,
                                     set: @escaping (T) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc(label)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(all, id: \.self) { v in
                    Button { set(v) } label: {
                        Text(verbatim: title(v)).font(.pSubheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(current == v ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(current == v ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func slider(_ title: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((value * 100).rounded()))").font(.pSubheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        }
    }
}

/// The Dadcam library tile: the little scene chunky and warm, the sun blown out with a glow and a star, the dirty
/// lens lighting up around it while the hand held camera drifts.
enum DadcamPreview {
    static func draw(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        let k = t * .pi * 2
        let drift = (x: 0.04 * sin(k) + 0.012 * sin(k * 3.1), y: 0.03 * cos(k * 0.9))
        let block = 3.5
        let cols = Int(ceil(r.width / block)), rows = Int(ceil(r.height / block))
        let aspect = r.width / max(r.height, 1)
        for j in 0..<rows {
            for i in 0..<cols {
                let u = (Double(i) + 0.5) * block / r.width - drift.x, v = (Double(j) + 0.5) * block / r.height - drift.y
                let c = MiniScene.sample(MiniScene.a, u: u, v: v, aspect: aspect)
                // clipped histogram and a warm cast
                func cut(_ x: Double) -> Double { min(max((x - 0.08) / 0.76, 0), 1) }
                ctx.fill(Path(CGRect(x: Double(i) * block, y: Double(j) * block, width: block + 0.5, height: block + 0.5)),
                         with: .color(Color(red: cut(c.0 * 1.06), green: cut(c.1 * 1.01), blue: cut(c.2 * 0.85))))
            }
        }
        let sun = CGPoint(x: r.minX + r.width * (0.68 + drift.x), y: r.minY + r.height * (0.38 + drift.y))
        let s = r.height
        var glow = ctx
        glow.blendMode = .screen
        glow.fill(Path(ellipseIn: CGRect(x: sun.x - s * 0.4, y: sun.y - s * 0.4, width: s * 0.8, height: s * 0.8)),
                  with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.75).opacity(0.9), .clear]),
                                        center: sun, startRadius: 0, endRadius: s * 0.4))
        glow.fill(Path(CGRect(x: sun.x - s * 0.7, y: sun.y - 0.6, width: s * 1.4, height: 1.2)), with: .color(.white.opacity(0.6)))
        glow.fill(Path(CGRect(x: sun.x - 0.6, y: sun.y - s * 0.6, width: 1.2, height: s * 1.2)), with: .color(.white.opacity(0.7)))
        // dirt on the glass: fixed squares that glow brighter the nearer the sun passes
        let spots: [(Double, Double, Double)] = [(0.55, 0.25, 7), (0.8, 0.55, 9), (0.62, 0.62, 5), (0.9, 0.2, 6), (0.3, 0.3, 8)]
        for p in spots {
            let c = CGPoint(x: r.minX + r.width * p.0, y: r.minY + r.height * p.1)
            let near = max(0, 1 - hypot(c.x - sun.x, c.y - sun.y) / (s * 0.8))
            glow.fill(Path(roundedRect: CGRect(x: c.x - p.2 / 2, y: c.y - p.2 / 2, width: p.2, height: p.2), cornerRadius: 1.5),
                      with: .color(Color(red: 1, green: 0.85, blue: 0.6).opacity(0.65 * near)))
        }
    }
}
