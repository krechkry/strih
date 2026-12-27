import SwiftUI

/// Remove silence: the pauses in the selected clip (or all clips) are found from its sound and cut out in one
/// step. The picture shows the clip's loudness, the silence line and, in red, what goes. Auto needs no settings, Manual
/// unfolds them.
struct SilenceSheet: View {
    @ObservedObject var model: EditorModel
    /// Manual's settings, kept while Auto is on.
    @State private var own = Silence.Settings.saved
    @State private var manual = Silence.Settings.manual
    /// What the picture shows and the button does.
    private var s: Silence.Settings { .used(manual: manual, own: own) }
    @State private var all = false
    /// The pieces of each clip become one Stack (Krystof 2026-12-22: on by default, remembered).
    @AppStorage("silenceMergeStack") private var mergeStack = true

    private var targets: [Clip] { model.silenceTargets(all: all) }
    private var oneClip: Bool { model.selectedIndex != nil }

    @Environment(\.closePanel) private var close
    /// The panel is short (iPhone SE, mini): the picture and the button get a little lower so the settings
    /// still have room to scroll between them.
    @State private var compact = false

    var body: some View {
        VStack(spacing: 0) {
            // always on top: which clips and the picture (the panel at its lowest still shows what goes)
            VStack(spacing: compact ? 8 : 12) {
                if oneClip {
                    Picker("", selection: $all) {
                        Text("This clip").tag(false)
                        Text("All clips").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                picture
                    .overlay(alignment: .topTrailing) {
                        if model.silenceReading { ProgressView().tint(.white).padding(6) }
                    }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            // the settings scroll in between: one row each, the name on the left, the wheel on the right
            ScrollView {
                PanelStack(spacing: 12, span: 2) {
                    TwoSideToggle(left: ("Auto", "wand.and.stars"), right: ("Manual", "slider.horizontal.3"),
                                  leftOn: Binding(get: { !manual }, set: { auto in withAnimation(.snappy(duration: 0.3)) { manual = !auto } }))
                    if manual {
                        Group {
                            thresholdRow
                            wheelRow("Shortest pause", own.minSilence, 0.2...2, step: 0.1) { own.minSilence = $0 }
                            HStack(alignment: .top, spacing: 8) {
                                keepWheel("Keep before speech", own.before) { own.before = $0 }
                                keepWheel("Keep after speech", own.after) { own.after = $0 }
                            }
                            wheelRow("Soft cuts", own.fade, 0...0.2, step: 0.01) { own.fade = $0 }
                        }
                        .transition(.opacity)
                    }
                    OnOffRow(title: "Merge into Group", subtitle: "The pieces of each clip stay together as one",
                             isOn: mergeStack) { mergeStack = $0 }
                    Text("Captions, texts and sounds move along with their footage. Undo brings everything back.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            removeBar
        }
        .onGeometryChange(for: Bool.self) { $0.size.height < 330 } action: { compact = $0 }
        .onAppear { model.readSilence(targets) }
        .onChange(of: own) { Silence.Settings.saved = own }
        .onChange(of: manual) { Silence.Settings.manual = manual }
        .onChange(of: all) { model.readSilence(targets) }
        .onChange(of: model.selectedClipID) { model.readSilence(targets) }
    }

    /// Always at the bottom, inside the panel: the lime button that does it (like Export).
    /// The panel's own cross above only closes it.
    private var removeBar: some View {
        VStack(spacing: 0) {
            Button { remove() } label: {
                Text("Remove silence").font(.headline.weight(.heavy)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: compact ? 48 : 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                    .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(!canRemove)
            .opacity(canRemove ? 1 : 0.4)
        }
        .padding(.horizontal, 20)
        .padding(.top, compact ? 8 : 10)
        // the panel runs under the home indicator
        .padding(.bottom, max(12, Self.homeIndicator + 4))
        .background(alignment: .top) {
            // a hairline, so the settings scrolling under it read as going under
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
        }
    }

    /// Height of the home indicator strip (0 on iPhones with a Home button).
    private static var homeIndicator: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let w = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        return w?.safeAreaInsets.bottom ?? 0
    }

    /// Something to cut, and every clip is read: tapped earlier with All clips on, only the clips read so far were
    /// cut and the rest kept their pauses, without a word (audit 1.5.2).
    private var canRemove: Bool { totals.pauses > 0 && model.silenceRead(targets) }

    /// The pauses go (one undo step) and the panel closes.
    private func remove() {
        guard canRemove else { return }
        model.removeSilence(targets, s, stack: mergeStack)
        close()
    }

    // MARK: Picture

    /// The targets one after the other: loudness bars (from -70 dB), the silence line, cuts in red.
    private var picture: some View {
        SwiftUI.Canvas { ctx, size in
            let clips = targets
            let total = clips.reduce(0) { $0 + ($1.outPoint - $1.inPoint) }
            guard total > 0 else { return }
            let pxs = size.width / CGFloat(total)
            var x0: CGFloat = 0
            for c in clips {
                let len = c.outPoint - c.inPoint
                let w = CGFloat(len) * pxs
                if let lv = model.silenceLevels[EditorModel.silenceKey(c)], !lv.isEmpty {
                    let thr = s.threshold ?? Silence.autoThreshold(lv)
                    // loudness: one bar per pixel column, the loudest step in it
                    let cols = max(1, Int(w))
                    var bars = Path()
                    for i in 0..<cols {
                        let a = i * lv.count / cols, b = max(a + 1, (i + 1) * lv.count / cols)
                        let v = lv[a..<min(b, lv.count)].max() ?? -100
                        let h = CGFloat(min(max((Double(v) + 70) / 70, 0), 1)) * size.height
                        bars.addRect(CGRect(x: x0 + CGFloat(i), y: size.height - h, width: 1, height: h))
                    }
                    ctx.fill(bars, with: .color(.white.opacity(0.55)))
                    for q in model.silenceCuts(c, s) ?? [] {
                        let r = CGRect(x: x0 + CGFloat(q.lowerBound) * pxs, y: 0,
                                       width: max(1, CGFloat(q.upperBound - q.lowerBound) * pxs), height: size.height)
                        ctx.fill(Path(r), with: .color(.red.opacity(0.45)))
                    }
                    let y = size.height * (1 - CGFloat(min(max((thr + 70) / 70, 0), 1)))
                    ctx.fill(Path(CGRect(x: x0, y: y - 0.75, width: w, height: 1.5)), with: .color(Theme.accent))
                } else {
                    ctx.fill(Path(CGRect(x: x0, y: size.height / 2 - 1, width: w, height: 2)), with: .color(.white.opacity(0.2)))
                }
                // where one clip ends and the next starts
                x0 += w
                if x0 < size.width - 1 {
                    ctx.fill(Path(CGRect(x: x0 - 0.5, y: 0, width: 1, height: size.height)), with: .color(.black))
                }
            }
        }
        .frame(height: compact ? 54 : 70)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var totals: (pauses: Int, seconds: Double) {
        var n = 0, t = 0.0
        for c in targets {
            let cuts = model.silenceCuts(c, s) ?? []
            n += cuts.count
            // the timeline seconds those source seconds play for
            let rt = c.retime
            for q in cuts {
                t += rt.local(atSource: c.inPoint + q.upperBound) - rt.local(atSource: c.inPoint + q.lowerBound)
            }
        }
        return (n, t)
    }

    // MARK: Settings

    /// The silence line: Auto (from each clip's own noise and voice) or a level of its own. A slider, like the other
    /// ones in the app: dragging it sets a level of its own, a double tap or Auto goes back.
    private var thresholdRow: some View {
        let auto = own.threshold == nil
        let shown = own.threshold ?? autoShown
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Silence below").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Button { own.threshold = auto ? autoShown.rounded() : nil } label: {
                    Text("Auto").font(.caption.weight(.heavy))
                        .foregroundStyle(.white.opacity(auto ? 1 : 0.4))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        // grey: the lime ones here are the numbers and the button
                        .background(auto ? Color.white.opacity(0.16) : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(auto ? .isSelected : [])
                Spacer(minLength: 4)
                Text(verbatim: "\(Int(shown.rounded())) dB").font(.subheadline.weight(.bold).monospacedDigit())
                    .doubleTapNumberReset { own.threshold = nil }
            }
            BSlider(value: Binding(get: { shown }, set: { v in
                if own.threshold != v.rounded() { own.threshold = v.rounded() }
            }), in: -70...(-10))
                .doubleTapReset { own.threshold = nil }
                .accessibilityLabel(loc("Silence below"))
                .accessibilityValue(Text(verbatim: "\(Int(shown.rounded())) dB"))
        }
    }

    /// Width of the names on the left, so the wheels line up.
    private static let labelW: CGFloat = 118

    /// What Auto works out (the first target's), to start the slider from.
    private var autoShown: Double {
        for c in targets { if let lv = model.silenceLevels[EditorModel.silenceKey(c)], !lv.isEmpty { return Silence.autoThreshold(lv) } }
        return -40
    }

    /// What stays around speech, 0 to 0.5 s in hundredths: half a row, the name above the wheel.
    private func keepWheel(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        TitledWheel(title: title, unit: "s") {
            NumberWheel(values: Array(0...50), value: min(max(Int((value * 100).rounded()), 0), 50), live: { set(Double($0) / 100) },
                        text: { String(format: "%.2f", Double($0) / 100) }, itemW: 56) { set(Double($0) / 100) }
        }
    }

    /// A setting in seconds, in one row: its name and value on the left, the wheel (in `step`s) on the right.
    private func wheelRow(_ title: String, _ value: Double, _ range: ClosedRange<Double>, step: Double,
                          _ set: @escaping (Double) -> Void) -> some View {
        let n = Int(((range.upperBound - range.lowerBound) / step).rounded())
        let values = Array(0...n)
        let at = min(max(Int(((value - range.lowerBound) / step).rounded()), 0), n)
        let sec: (Int) -> Double = { range.lowerBound + Double($0) * step }
        let off = value < 0.005 && range.lowerBound == 0
        let digits = step < 0.1 ? 2 : 1
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(verbatim: off ? loc("Off") : String(format: "%.\(digits)f s", value))
                    .font(.footnote.weight(.bold).monospacedDigit())
            }
            .frame(width: Self.labelW, alignment: .leading)
            NumberWheel(values: values, value: at, live: { set(sec($0)) },
                        text: { String(format: "%.\(digits)f", sec($0)) }, itemW: 56) { set(sec($0)) }
                .accessibilityLabel(loc(title))
        }
    }
}
