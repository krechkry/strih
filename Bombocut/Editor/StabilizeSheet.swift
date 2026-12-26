import SwiftUI

/// Stabilize (iOS 1.6 01): the modes, how much and how calmly, how much it may zoom in. Something analyzed before 1.6
/// keeps its own two modes until it is analyzed again.
struct StabilizeSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.closePanel) private var dismiss

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                Text("Stabilize").font(.title3.weight(.heavy))
                if model.selectedIndex != nil || model.selectedStackIndex != nil {
                    if let st = model.editedStabilization {
                        if st.way == .subject || st.isNew { modes(st.way ?? .auto) }
                        if st.way == .subject {
                            subject
                        } else if st.isNew {
                            settings(st)
                        } else {
                            older(st)
                        }
                    } else if model.holdsSubject {
                        subject
                        analyze
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            note(model.selectedStackIndex != nil
                                 ? "BOMBOCUT measures how the picture of the whole stack shakes, tilts and wobbles (each shot on its own), then smooths it out on top of its clips and zooms in slightly to hide the edges."
                                 : "BOMBOCUT measures how the camera shakes, tilts and wobbles in this clip (things moving in the shot are ignored), then smooths it out and zooms in slightly to hide the edges.")
                            GyroPart(model: model)
                        }
                        analyze
                        Button { pick(.subject) } label: {
                            Label("Hold a subject in place", systemImage: "viewfinder").font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        note("Tap a person or a thing in the picture and it stays in its place, the rest moves around it.")
                    }
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .presentationBackground(Theme.panel)
    }

    // MARK: Parts

    private func note(_ text: String, _ color: Color = Theme.muted) -> some View {
        Text(loc(text)).font(.footnote.weight(.semibold)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Picking a subject takes this panel's place by itself. (Closed here as well, the picking ended before it began and
    /// nothing happened, iOS 1.6 build 2612251155.)
    private func pick(_ way: StabWay) { _ = model.setStabWay(way) }

    /// One change that is one undo step.
    private func change(_ c: @escaping (inout Stabilization) -> Void) {
        model.liveEditBegan()
        model.editStabilization(c)
        model.liveEditEnded()
    }

    private func slider(_ title: String, _ value: Double, in range: ClosedRange<Double>, reset: Double, percent: Bool = false,
                        _ set: @escaping (inout Stabilization, Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((value * 100).rounded()))" + (percent ? " %" : "")).font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: { v in model.editStabilization { set(&$0, v) } }), in: range,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .tint(Theme.accent)
                .doubleTapReset { change { set(&$0, reset) } }
        }
    }

    private func modes(_ now: StabWay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(StabWay.allCases, id: \.self) { w in chip(w.title, on: now == w) { pick(w) } }
            }
            if now != .subject { note("On subject: tap a person or a thing in the picture and it stays in its place.") }
        }
    }

    private var analyze: some View {
        Button { model.analyzeStabilization(); dismiss() } label: {
            Label("Analyze & stabilize", systemImage: "gyroscope")
                .font(.headline.weight(.bold)).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func buttons(again: String, _ symbol: String, _ redo: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: redo) {
                Label(loc(again), systemImage: symbol).font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
            }
            Button(role: .destructive, action: remove) {
                Label("Remove", systemImage: "trash").font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14).frame(height: 38).background(Theme.panel2, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    // MARK: The new stabilizer

    @ViewBuilder private func settings(_ st: Stabilization) -> some View {
        let set = st.steady, usual = SteadySettings()
        VStack(alignment: .leading, spacing: 0) {
            SteadyNote(stabilization: st, aspect: model.editedAspect)
            GyroPart(model: model)
        }
        slider("Strength", set.power, in: 0...1, reset: usual.power) { $0.steady.power = $1 }
        if set.way != .tripod {
            slider("Calmness", set.calm, in: 0...1, reset: usual.calm) { $0.steady.calm = $1 }
        }
        PanelBreak()
        slider("Max zoom", set.maxZoom, in: 0.03...0.5, reset: usual.maxZoom, percent: true) { $0.steady.maxZoom = $1 }
        HStack(spacing: 8) {
            chip("Constant zoom", on: !set.movingZoom) { change { $0.steady.movingZoom = false } }
            chip("Moving zoom", on: set.movingZoom) { change { $0.steady.movingZoom = true } }
        }
        // (a Stack's picture is composed, it has no lines of its own; the first build of 1.6 didn't write that down)
        let wobbles = st.motion?.wobbles ?? false, byHand = model.selectedStackIndex != nil && !wobbles ? nil : st.motion?.byHand
        HStack {
            Image(systemName: "water.waves").font(.body.weight(.semibold)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Fix wobble").font(.body.weight(.semibold))
                Text(loc(wobbles ? "Straightens the jelly look of quick moves" : byHand != nil ? "Not found by itself, try turning it on" : "No wobble found in this shot"))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { wobbles && set.fixWobble }, set: { on in
                change { st in
                    st.steady.fixWobble = on
                    if on, let byHand { st.motion?.readout = byHand }
                }
            }))
                .labelsHidden().tint(Theme.accent)
                .accessibilityLabel(loc("Fix wobble"))
        }
        .padding(.horizontal, 14).frame(height: 56)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
        .disabled(byHand == nil)
        .opacity(byHand == nil ? 0.55 : 1)
        buttons(again: "Analyze again", "arrow.clockwise", { model.analyzeStabilization(); dismiss() }, remove: { model.removeStabilization() })
    }

    // MARK: On a subject

    @ViewBuilder private var subject: some View {
        VStack(alignment: .leading, spacing: 0) {
            note("The picked subject stays where it is, the rest of the picture moves around it.")
            GyroPart(model: model, held: true)
        }
        if let tr = model.editedTracking {
            VStack(alignment: .leading, spacing: 8) {
                Text("Smoothness").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                BSlider(value: Binding(get: { tr.smooth }, set: { v in model.editTracking { $0.smooth = v } }), in: 0...1,
                        onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                    .tint(Theme.accent)
                    .doubleTapReset { model.liveEditBegan(); model.editTracking { $0.smooth = $0.hold != nil ? 0 : 0.5 }; model.liveEditEnded() }
            }
        }
        buttons(again: "Pick again", "viewfinder", { model.startSubjectStabilization() }, remove: { model.removeSubjectStabilization() })
    }

    // MARK: Analyzed before 1.6

    @ViewBuilder private func older(_ st: Stabilization) -> some View {
        HStack(spacing: 8) {
            ForEach(StabMode.allCases, id: \.self) { m in chip(m.title, on: st.mode == m) { change { $0.mode = m } } }
        }
        if st.mode == .smooth {
            slider("Strength", st.strength, in: 0...1, reset: 0.6) { $0.strength = $1 }
        } else {
            note("Holds the shot still as if on a tripod. Where the camera really moves, it follows as little as the zoom allows.")
        }
        PanelBreak()
        slider("Max zoom", st.maxZoom, in: 0.03...0.4, reset: 0.15, percent: true) { $0.maxZoom = $1 }
        if let curve = st.curve(aspect: model.editedAspect) {
            note(String(format: loc("Zoomed in %lld %% to hide the moving edges. More zoom lets it take out bigger shakes."), Int(((curve.crop - 1) * 100).rounded())))
        }
        note("Analyzed by an older version. Analyze again for the new stabilizer: calmer, without jerks and wobble, with more modes.", .orange)
        buttons(again: "Analyze again", "arrow.clockwise", { model.analyzeStabilization(); dismiss() }, remove: { model.removeStabilization() })
    }
}

extension StabWay {
    var title: String {
        switch self {
        case .auto: return "Automatic"
        case .perspective: return "Perspective"
        case .flat: return "No perspective"
        case .shift: return "Shift only"
        case .tripod: return "Tripod"
        case .subject: return "On subject"
        }
    }

    /// When to use it.
    var hint: String {
        switch self {
        case .auto: return "Picks the mode by how the camera moved."
        case .perspective: return "Evens out shift, turn, zoom and perspective. The best one for most handheld shots."
        case .flat: return "Evens out shift, turn and zoom. Try it when the picture leans or bends with Perspective."
        case .shift: return "Only moves the picture, never turns or bends it."
        case .tripod: return "Stands still as if on a tripod. For a camera that stayed in one place: in a walking shot the picture would lean."
        case .subject: return "The picked subject stays where it is, the rest of the picture moves around it."
        }
    }
}

/// What the mode does and how much it had to zoom in (worked out beside, so the panel never waits for it).
private struct SteadyNote: View {
    let stabilization: Stabilization
    let aspect: Double
    @State private var zoom: Double?
    @State private var short = false
    @State private var way: StabWay?

    var body: some View {
        let set = stabilization.steady
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: loc(set.way.hint) + (set.way == .auto && way != nil ? " " + String(format: loc("Now: %@."), loc(way!.title)) : ""))
            if let zoom {
                Text(String(format: loc(short ? "Zoomed in %lld %%, all that Max zoom allows. With more of it this shot would be calmer."
                                              : "Zoomed in %lld %% to hide the moving edges."), Int((zoom * 100).rounded())))
                    .foregroundStyle(short ? .orange : Theme.muted)
            }
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: stabilization) {
            guard let job = stabilization.curve(aspect: aspect)?.steady else { return }
            let c = await Task.detached(priority: .userInitiated) { job.curve }.value
            guard !Task.isCancelled else { return }
            zoom = c.map { $0.zoom - 1 }
            way = c?.way
            short = c?.isShort ?? false
        }
    }
}
