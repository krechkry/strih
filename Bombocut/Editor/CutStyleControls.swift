import SwiftUI

/// The settings of a transition look (Flash, Shake, Light Leak, Glitch, Flash Mask, Inverted Frame, Subject Slide In), under its Length. A slider shows its
/// change when it's let go (the transition plays again); taps show at once. Each look starts with the settings
/// it was last used with; Reset goes back to the factory ones.
struct CutStyleControls: View {
    @ObservedObject var model: EditorModel
    let style: CutStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch style.kind {
            case .flash: flash(style.flashSettings)
            case .shake: shake(style.shakeSettings)
            case .lightLeak: leak(style.leakSettings)
            case .glitch: glitch(style.glitchSettings)
            case .flashMask: flashMask(style.flashMaskSettings)
            case .invertFrame: invert(style.invertSettings)
            case .subjectSlide: slideIn(style.slideInSettings)
            }
            Button {
                model.resetCutStyle()
                model.previewCut()
            } label: {
                Text("Reset").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .background(Theme.panel2, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Flash

    @ViewBuilder
    private func flash(_ f: FlashCut) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Color")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: f.color, set: { c in tap { $0.flash = { var n = f; n.color = c; return n }() } })
        }
        slider("Intensity", f.intensity) { v in model.cutStyleChanged { $0.flash = { var n = f; n.intensity = v; return n }() } }
        slider("Glow", f.glow) { v in model.cutStyleChanged { $0.flash = { var n = f; n.glow = v; return n }() } }
        slider("Peak", f.peak, range: 0.1...0.9) { v in model.cutStyleChanged { $0.flash = { var n = f; n.peak = v; return n }() } }
    }

    // MARK: Shake

    @ViewBuilder
    private func shake(_ s: ShakeCut) -> some View {
        slider("Intensity", s.intensity) { v in model.cutStyleChanged { $0.shake = { var n = s; n.intensity = v; return n }() } }
        slider("Speed", s.frequency) { v in model.cutStyleChanged { $0.shake = { var n = s; n.frequency = v; return n }() } }
        slider("Rotation", s.rotation) { v in model.cutStyleChanged { $0.shake = { var n = s; n.rotation = v; return n }() } }
        slider("Motion blur", s.shutter, range: 0...360, degrees: true) { v in
            model.cutStyleChanged { $0.shake = { var n = s; n.shutter = v.rounded(); return n }() }
        }
        shuffle { $0.shake = { var n = s; n.seed += 1; return n }() }
    }

    // MARK: Light Leak

    @ViewBuilder
    private func leak(_ l: LeakCut) -> some View {
        HStack(spacing: 8) {
            ForEach(LeakPalette.allCases, id: \.self) { pal in
                let on = l.palette == pal
                Button { tap { $0.leak = { var n = l; n.palette = pal; return n }() } } label: {
                    HStack(spacing: 4) {
                        HStack(spacing: -4) {
                            ForEach(0..<pal.colors.count, id: \.self) { k in
                                Circle().fill(pal.colors[k].color).frame(width: 12, height: 12)
                            }
                        }
                        Text(loc(pal.title)).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? .black : .white)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        slider("Intensity", l.intensity) { v in model.cutStyleChanged { $0.leak = { var n = l; n.intensity = v; return n }() } }
        slider("Speed", l.speed) { v in model.cutStyleChanged { $0.leak = { var n = l; n.speed = v; return n }() } }
        slider("Leaks", Double(l.count), range: 1...6, whole: true) { v in
            model.cutStyleChanged { $0.leak = { var n = l; n.count = Int(v.rounded()); return n }() }
        }
        shuffle { $0.leak = { var n = l; n.seed += 1; return n }() }
    }

    // MARK: Glitch

    @ViewBuilder
    private func glitch(_ g: GlitchCut) -> some View {
        slider("Block size", g.blockSize) { v in model.cutStyleChanged { $0.glitch = { var n = g; n.blockSize = v; return n }() } }
        slider("Randomness", g.randomness) { v in model.cutStyleChanged { $0.glitch = { var n = g; n.randomness = v; return n }() } }
        slider("RGB split", g.rgbSplit) { v in model.cutStyleChanged { $0.glitch = { var n = g; n.rgbSplit = v; return n }() } }
        OnOffRow(title: "Flash at the switch", isOn: g.flash) { on in tap { $0.glitch = { var n = g; n.flash = on; return n }() } }
        shuffle { $0.glitch = { var n = g; n.seed += 1; return n }() }
    }

    // MARK: Flash Mask

    @ViewBuilder
    private func flashMask(_ f: FlashMaskCut) -> some View {
        HStack(spacing: 8) {
            ForEach(SubjectMask.Kind.offered, id: \.self) { k in
                let on = f.subject == k
                Button { tap { $0.flashMask = { var n = f; n.subject = k; return n }() } } label: {
                    Text(loc(k.title)).font(.subheadline.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? .black : .white)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Color")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: f.color, set: { c in tap { $0.flashMask = { var n = f; n.color = c; return n }() } })
        }
        slider("Glow", f.glow) { v in model.cutStyleChanged { $0.flashMask = { var n = f; n.glow = v; return n }() } }
        slider("Mask hold", f.hold, range: 0.2...0.85) { v in model.cutStyleChanged { $0.flashMask = { var n = f; n.hold = v; return n }() } }
        slider("Mask fade in", f.fadeIn) { v in model.cutStyleChanged { $0.flashMask = { var n = f; n.fadeIn = v; return n }() } }
        OnOffRow(title: "Pop in", isOn: f.pop) { on in tap { $0.flashMask = { var n = f; n.pop = on; return n }() } }
        slider("Flash", f.flash) { v in model.cutStyleChanged { $0.flashMask = { var n = f; n.flash = v; return n }() } }
        slider("Flash length", f.flashLength, range: 0.1...1) { v in
            model.cutStyleChanged { $0.flashMask = { var n = f; n.flashLength = v; return n }() }
        }
    }

    // MARK: Inverted Frame

    @ViewBuilder
    private func invert(_ t: InvertCut) -> some View {
        slider("Negative length", t.hold, range: 0.15...1) { v in model.cutStyleChanged { $0.invert = { var n = t; n.hold = v; return n }() } }
        slider("Softness", t.soft) { v in model.cutStyleChanged { $0.invert = { var n = t; n.soft = v; return n }() } }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Tint")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            ColorControl(current: t.tint, set: { c in
                tap { $0.invert = { var n = t; n.tint = c; if n.tintAmount < 0.05 { n.tintAmount = 0.5 }; return n }() }
            })
        }
        slider("Tint amount", t.tintAmount) { v in model.cutStyleChanged { $0.invert = { var n = t; n.tintAmount = v; return n }() } }
    }

    // MARK: Subject Slide In

    @ViewBuilder
    private func slideIn(_ s: SlideInCut) -> some View {
        HStack(spacing: 8) {
            ForEach(SubjectMask.Kind.offered, id: \.self) { k in
                let on = s.subject == k
                Button { tap { $0.slideIn = { var n = s; n.subject = k; return n }() } } label: {
                    Text(loc(k.title)).font(.subheadline.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? .black : .white)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Comes from")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(SlideEdge.allCases, id: \.self) { e in
                    let on = s.from == e
                    Button { tap { $0.slideIn = { var n = s; n.from = e; return n }() } } label: {
                        Label(loc(e.title), systemImage: e.icon).font(.caption.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        slider("Slide time", s.slide, range: 0.3...0.9) { v in model.cutStyleChanged { $0.slideIn = { var n = s; n.slide = v; return n }() } }
        slider("Snappiness", s.snap) { v in model.cutStyleChanged { $0.slideIn = { var n = s; n.snap = v; return n }() } }
        slider("Motion blur", s.shutter, range: 0...360, degrees: true) { v in
            model.cutStyleChanged { $0.slideIn = { var n = s; n.shutter = v.rounded(); return n }() }
        }
    }

    // MARK: Parts

    /// A tap: changed, saved as one undo step, played again.
    private func tap(_ change: (inout CutStyle) -> Void) {
        model.cutStyleChanged(change)
        model.cutDurationEnded()
        model.previewCut()
    }

    private func shuffle(_ change: @escaping (inout CutStyle) -> Void) -> some View {
        Button { tap(change) } label: {
            Label(loc("Shuffle"), systemImage: "dice").font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func slider(_ title: String, _ value: Double, range: ClosedRange<Double> = 0...1, degrees: Bool = false,
                        whole: Bool = false, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: degrees ? "\(Int(value.rounded()))°" : (whole ? "\(Int(value.rounded()))" : "\(Int((value * 100).rounded()))"))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: range,
                    onEditingChanged: { e in
                        if e { model.cutSliderBegan() }
                        if !e {
                            model.cutDurationEnded()
                            model.previewCut()
                        }
                    })
                .tint(Theme.accent)
        }
    }
}
