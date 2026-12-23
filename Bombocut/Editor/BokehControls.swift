import SwiftUI

/// iOS 1.5 16 Lens Blur: its Adjust page.
struct LensBlurControls: View {
    @ObservedObject var model: EditorModel
    let l: LensBlurFX

    private func set(_ change: (inout LensBlurFX) -> Void) -> ClipFX.Change {
        var n = l
        change(&n)
        return { $0.lens = n }
    }

    var body: some View {
        FXSliderRow(model: model, title: "Amount", value: l.amount) { x in model.editFX(set { $0.amount = x }) }
        FXChoiceRow(title: "Blades", all: BokehBlades.allCases, current: l.blades, label: { loc($0.title) }) { b in
            model.changeFX(set { $0.blades = b })
        }
        FXSliderRow(model: model, title: "Imperfections", value: l.imperfections) { x in model.editFX(set { $0.imperfections = x }) }
        FXSliderRow(model: model, title: "Highlights", value: l.highlights) { x in model.editFX(set { $0.highlights = x }) }
        OnOffRow(title: "Use subject", subtitle: "The subject stays sharp, only the background blurs, like a shallow focus",
                 isOn: l.useSubject) { on in model.changeFX(set { $0.useSubject = on }) }
        if l.useSubject {
            FXChoiceRow(title: "Subject", all: BokehSubject.allCases, current: l.subject, label: { loc($0.title) }) { s in
                model.changeFX(set { $0.subject = s })
            }
        }
    }
}

/// iOS 1.5 16 Helios: its Adjust page.
struct HeliosControls: View {
    @ObservedObject var model: EditorModel
    let h: HeliosFX

    private func set(_ change: (inout HeliosFX) -> Void) -> ClipFX.Change {
        var n = h
        change(&n)
        return { $0.helios = n }
    }

    var body: some View {
        FXSliderRow(model: model, title: "Amount", value: h.amount) { x in model.editFX(set { $0.amount = x }) }
        FXSliderRow(model: model, title: "Swirl", value: h.swirl) { x in model.editFX(set { $0.swirl = x }) }
        FXSliderRow(model: model, title: "Sharp area", value: h.sharpArea) { x in model.editFX(set { $0.sharpArea = x }) }
        FXSliderRow(model: model, title: "Highlights", value: h.highlights) { x in model.editFX(set { $0.highlights = x }) }
        OnOffRow(title: "Keep the subject sharp", subtitle: "The subject stays sharp anywhere in the frame, not only in the middle",
                 isOn: h.useSubject) { on in model.changeFX(set { $0.useSubject = on }) }
        if h.useSubject {
            FXChoiceRow(title: "Subject", all: BokehSubject.allCases, current: h.subject, label: { loc($0.title) }) { s in
                model.changeFX(set { $0.subject = s })
            }
        }
    }
}

extension ClipFX {
    typealias Change = (inout ClipFX) -> Void
}

/// A 0...100 slider for an effect setting (live while dragging, one undo step).
/// Gaussian Blur (iOS 1.5.2): one slider.
struct GaussianBlurControls: View {
    @ObservedObject var model: EditorModel
    let g: GaussianBlurFX

    var body: some View {
        FXSliderRow(model: model, title: "Amount", value: g.amount) { x in
            model.editFX { $0.gaussian = GaussianBlurFX(amount: x) }
        }
        Text(loc("Softens the whole picture. On a GIF, a cut-out or a text its edge blurs too."))
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

/// Invert Color (iOS 1.5.2): no slider, it just inverts. The one choice: which channels (R, G, B, each on or off).
struct InvertColorControls: View {
    @ObservedObject var model: EditorModel
    let v: InvertColorFX

    private func channel(_ name: String, _ on: Bool, _ flip: @escaping (inout InvertColorFX) -> Void) -> some View {
        Button {
            var n = v
            flip(&n)
            model.changeFX { $0.invert = n }
        } label: {
            Text(verbatim: name).font(.subheadline.weight(.bold))
                .foregroundStyle(on ? .black : .white)
                .frame(maxWidth: .infinity).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Channels")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                channel("R", v.red) { $0.red.toggle() }
                channel("G", v.green) { $0.green.toggle() }
                channel("B", v.blue) { $0.blue.toggle() }
            }
        }
        Text(loc("Turns the colors to their negative. Switch R, G or B off to keep that channel as it is. On a GIF, a cut-out or a text the see-through parts stay see-through."))
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

/// Wiggle (iOS 1.5.2 37): Amount, Size and Hold frames; flowing smoothly (Hold frames all the way left) also Speed.
struct WiggleControls: View {
    @ObservedObject var model: EditorModel
    let w: WiggleFX

    var body: some View {
        FXSliderRow(model: model, title: "Amount", value: w.amount) { x in
            model.editFX { $0.wiggle = { var n = w; n.amount = x; return n }() }
        }
        FXSliderRow(model: model, title: "Size", value: w.size) { x in
            model.editFX { $0.wiggle = { var n = w; n.size = x; return n }() }
        }
        HoldFramesRow(model: model, hold: w.hold, off: "Smooth") { x in
            model.editFX { $0.wiggle = { var n = w; n.hold = x; return n }() }
        }
        if w.isSmooth {
            FXSliderRow(model: model, title: "Speed", value: w.speed) { x in
                model.editFX { $0.wiggle = { var n = w; n.speed = x; return n }() }
            }
        }
        Text(loc("Moves the picture a little, like a hand drawn animation. Hold frames is how long one drawing stays before it jumps to the next, all the way left it flows smoothly. On a GIF, a cut-out or a text the edge wobbles too."))
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

/// Paper Texture (iOS 1.5.2 45): which paper, Amount, Random rotation and Hold frames (all the way left one sheet
/// stays; a rotation still gives it its own angle).
struct PaperControls: View {
    @ObservedObject var model: EditorModel
    let p: PaperFX

    private func set(_ change: (inout PaperFX) -> Void) -> ClipFX.Change {
        var n = p
        change(&n)
        return { $0.paper = n }
    }

    var body: some View {
        FXChoiceRow(title: "Paper", all: PaperKind.allCases, current: p.kind, label: { loc($0.title) }) { k in
            model.changeFX(set { $0.kind = k })
        }
        FXSliderRow(model: model, title: "Amount", value: p.amount) { x in model.editFX(set { $0.amount = x }) }
        FXSliderRow(model: model, title: "Random rotation", value: p.rotation, shown: "\(Int(p.degrees.rounded()))°") { x in
            model.editFX(set { $0.rotation = x })
        }
        HoldFramesRow(model: model, hold: p.hold, off: "Still") { x in model.editFX(set { $0.hold = x }) }
        Text(loc("Lays the flaws of real paper over the picture: grain, folds and stains. Hold frames is how long one sheet stays before the next one comes, all the way left it is always the same one. Random rotation is how far each new sheet may turn. The flaws only darken, so they don't show on black."))
            .font(.footnote).foregroundStyle(Theme.muted)
    }
}

/// Hold frames (iOS 1.5.2 45): how many frames one drawing of an effect stands, a light tick on each. All the way
/// left (0) it is off, called `off` there.
struct HoldFramesRow: View {
    @ObservedObject var model: EditorModel
    let hold: Int
    let off: String
    let set: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc("Hold frames")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: hold <= 0 ? loc(off) : "\(hold)").font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { Double(min(max(hold, 0), HoldFrames.most)) }, set: { x in
                        let n = Int(x.rounded())
                        guard n != hold else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        set(n)
                    }), in: 0...Double(HoldFrames.most),
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
            HStack {
                Text(loc(off))
                Spacer()
                Text(verbatim: "\(HoldFrames.most)")
            }
            .font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
        }
    }
}

struct FXSliderRow: View {
    @ObservedObject var model: EditorModel
    let title: String
    let value: Double
    /// What it says on the right instead of 0...100.
    var shown: String? = nil
    let set: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: shown ?? "\(Int((value * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        }
    }
}

/// A row of capsules to pick one of a few settings.
struct FXChoiceRow<T: Hashable>: View {
    let title: String
    let all: [T]
    let current: T
    let label: (T) -> String
    let set: (T) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                ForEach(all, id: \.self) { v in
                    Button { set(v) } label: {
                        Text(verbatim: label(v)).font(.subheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(current == v ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(current == v ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// The library tiles: the little scene thrown out of focus, its lights opened up into bokeh discs (hexagons for
/// Lens Blur; for Helios ovals running around a sharp middle, turning slowly).
enum BokehPreview {
    private static let lights: [(Double, Double, Double)] = [
        (0.12, 0.2, 0.9), (0.3, 0.12, 0.7), (0.52, 0.22, 1), (0.78, 0.15, 0.8), (0.9, 0.35, 0.9), (0.2, 0.45, 0.6),
        (0.85, 0.62, 0.7), (0.1, 0.75, 0.8), (0.35, 0.85, 0.6), (0.65, 0.88, 0.9), (0.92, 0.88, 0.6), (0.6, 0.5, 0.5),
    ]

    static func lens(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        var blurred = ctx
        blurred.addFilter(.blur(radius: 3 + 1.5 * sin(t * .pi * 2)))
        MiniScene.draw(blurred, r, MiniScene.b)
        var glow = ctx
        glow.blendMode = .screen
        let size: Double = Double(r.height) * (0.15 + 0.03 * Foundation.sin(t * .pi * 2))
        for l in lights {
            let c = CGPoint(x: r.minX + r.width * l.0, y: r.minY + r.height * l.1)
            glow.fill(polygon(c, size * (0.7 + 0.3 * l.2), sides: 6, turn: 0.3),
                      with: .color(Color(red: 1, green: 0.92, blue: 0.75).opacity(0.45 * l.2)))
            glow.stroke(polygon(c, size * (0.7 + 0.3 * l.2), sides: 6, turn: 0.3),
                        with: .color(Color(red: 1, green: 0.95, blue: 0.85).opacity(0.5 * l.2)), lineWidth: 0.8)
        }
    }

    static func helios(_ ctx: GraphicsContext, _ r: CGRect, t: Double) {
        var blurred = ctx
        blurred.addFilter(.blur(radius: 3))
        MiniScene.draw(blurred, r, MiniScene.a)
        // the sharp middle
        var middle = ctx
        middle.clip(to: Path(ellipseIn: r.insetBy(dx: r.width * 0.3, dy: r.height * 0.28)))
        MiniScene.draw(middle, r, MiniScene.a)
        var glow = ctx
        glow.blendMode = .screen
        let center = CGPoint(x: r.midX, y: r.midY)
        let spin = t * .pi * 2 * 0.08
        for (i, l) in lights.enumerated() {
            let dx: Double = (l.0 - 0.5) * Double(r.width), dy: Double = (l.1 - 0.5) * Double(r.height)
            let a: Double = atan2(dy, dx) + spin * (i % 2 == 0 ? 1 : 0.8)
            let d: Double = hypot(dx, dy)
            guard d > Double(r.height) * 0.22 else { continue }
            let p = CGPoint(x: Double(center.x) + Foundation.cos(a) * d, y: Double(center.y) + Foundation.sin(a) * d)
            let long: Double = Double(r.height) * 0.11
            let thin: Double = long * (0.85 - 0.5 * min(1, d / (Double(r.width) * 0.5)))
            let oval = Path(ellipseIn: CGRect(x: -thin, y: -long, width: thin * 2, height: long * 2))
                .applying(CGAffineTransform(rotationAngle: a).concatenating(CGAffineTransform(translationX: p.x, y: p.y)))
            glow.fill(oval, with: .color(Color(red: 1, green: 0.95, blue: 0.8).opacity(0.25 * l.2)))
            glow.stroke(oval, with: .color(.white.opacity(0.6 * l.2)), lineWidth: 1)
        }
    }

    private static func polygon(_ c: CGPoint, _ rad: Double, sides: Int, turn: Double) -> Path {
        var p = Path()
        for k in 0..<sides {
            let a = turn + Double(k) / Double(sides) * .pi * 2
            let pt = CGPoint(x: Double(c.x) + Foundation.cos(a) * rad, y: Double(c.y) + Foundation.sin(a) * rad)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}
