import SwiftUI

/// Low Quality (iOS 1.5 17): its Adjust page. The four controls Krystof asked for, then the noise.
struct LowQualityControls: View {
    @ObservedObject var model: EditorModel
    let q: LowQualityFX

    var body: some View {
        slider("Pixelation", q.pixelation) { x in model.editFX { $0.lowQuality = { var n = q; n.pixelation = x; return n }() } }
        slider("Color loss", q.colorLoss) { x in model.editFX { $0.lowQuality = { var n = q; n.colorLoss = x; return n }() } }
        slider("Sharpness loss", q.blur) { x in model.editFX { $0.lowQuality = { var n = q; n.blur = x; return n }() } }
        slider("Sharpening", q.sharpen) { x in model.editFX { $0.lowQuality = { var n = q; n.sharpen = x; return n }() } }
        slider("Noise", q.noise) { x in model.editFX { $0.lowQuality = { var n = q; n.noise = x; return n }() } }
        Text(loc("Put the same Low Quality on a text or a sticker over the clip: it gets the same blocks, so it matches."))
            .font(.footnote).foregroundStyle(Theme.muted)
    }

    private func slider(_ title: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((value * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        }
    }
}

/// The Low Quality library tile: the little scene in blocks that grow and shrink, with few, washed out colors.
enum LowQualityPreview {
    static func draw(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        let block = 3 + 5 * (0.5 - 0.5 * cos(t * .pi * 2))
        let cols = Int(ceil(r.width / block)), rows = Int(ceil(r.height / block))
        let aspect = r.width / max(r.height, 1)
        func cheap(_ x: Double) -> Double {
            let washed = 0.1 + 0.8 * x
            return (washed * 5).rounded() / 5
        }
        for j in 0..<rows {
            for i in 0..<cols {
                let u = (Double(i) + 0.5) * block / r.width, v = (Double(j) + 0.5) * block / r.height
                let c = MiniScene.sample(MiniScene.a, u: u, v: v, aspect: aspect)
                let g = (c.0 + c.1 + c.2) / 3
                ctx.fill(Path(CGRect(x: r.minX + Double(i) * block, y: r.minY + Double(j) * block, width: block + 0.5, height: block + 0.5)),
                         with: .color(Color(red: cheap(g + 0.7 * (c.0 - g)), green: cheap(g + 0.7 * (c.1 - g)),
                                            blue: cheap(g + 0.7 * (c.2 - g)))))
            }
        }
    }
}
