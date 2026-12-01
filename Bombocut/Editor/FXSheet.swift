import SwiftUI
import UIKit

// MARK: Model actions

extension EditorModel {
    /// Where the effect being edited lives: the selected clip's, or the selected picture / video in an upper
    /// track (video is video wherever it lies).
    private var fxPath: WritableKeyPath<Project, ClipFX?>? {
        if let oi = selectedOverlayIndex {
            return project.overlays[oi].isMedia ? \Project.overlays[oi].fx : nil
        }
        return selectedIndex.map { \Project.clips[$0].fx }
    }

    /// Something that takes an effect is selected.
    var editsFX: Bool { fxPath != nil }

    /// The selected clip's (or layer's) effect.
    var selectedFX: ClipFX? { fxPath.flatMap { project[keyPath: $0] } }

    /// Puts an effect on the selected clip (nil: none). One per clip: another one replaces it, with a short note.
    func setFX(_ kind: FXKind?) {
        guard let path = fxPath else { return }
        let old = project[keyPath: path]
        guard old?.kind != kind else { return }
        if let kind {
            if old != nil { showToast(loc("Only one effect per clip, replacing the previous one")) }
            mutateLook { $0[keyPath: path] = ClipFX.remembered(kind) }
        } else {
            mutateLook { $0[keyPath: path] = nil }
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A slider moving (wrap in liveEditBegan / liveEditEnded): seen right away, remembered for next time.
    func editFX(_ change: (inout ClipFX) -> Void) {
        guard let path = fxPath, var fx = project[keyPath: path] else { return }
        change(&fx)
        project[keyPath: path] = fx
        publishLook()
        fx.remember()
    }

    /// A tap (a style, a switch, a new seed): one undo step, remembered for next time.
    func changeFX(_ change: (inout ClipFX) -> Void) {
        guard let path = fxPath, var fx = project[keyPath: path] else { return }
        change(&fx)
        guard fx != project[keyPath: path] else { return }
        mutateLook { $0[keyPath: path] = fx }
        fx.remember()
    }

    /// The effect's factory settings (also what it starts with next time).
    func resetFX() {
        guard let path = fxPath, let fx = project[keyPath: path] else { return }
        let fresh = ClipFX.factory(fx.kind)
        mutateLook { $0[keyPath: path] = fresh }
        fresh.remember()
    }
}

// MARK: Panel

/// Effects: pick one for the clip (or none), then its settings.
struct FXSheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                Text("Effects").font(.pTitle3.weight(.heavy))
                if model.editsFX {
                    let fx = model.selectedFX
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
                                        GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        tile(icon: "circle.slash", title: "None", on: fx == nil) { model.setFX(nil) }
                        ForEach(FXKind.allCases) { k in
                            tile(icon: k.icon, title: k.title, on: fx?.kind == k) { model.setFX(k) }
                        }
                    }
                    if let fx {
                        switch fx.kind {
                        case .cameraShake: shakeControls(fx.shakeSettings)
                        case .mosaic: mosaicControls(fx.mosaicSettings)
                        case .vhs: vhsControls(fx.vhsSettings)
                        }
                        Button { model.resetFX() } label: {
                            Text("Reset").font(.pSubheadline.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(Theme.panel2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Text("One effect per clip. It starts with the settings you used last.")
                        .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
    }

    private func tile(icon: String, title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.ms(18, weight: .semibold))
                Text(loc(title)).font(.pCaption.weight(.bold)).lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
            }
            .foregroundStyle(on ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    // MARK: Camera Shake

    @ViewBuilder
    private func shakeControls(_ s: CameraShakeFX) -> some View {
        HStack(spacing: 8) {
            ForEach(ShakeStyle.allCases, id: \.self) { st in
                Button { model.changeFX { $0.shake = { var n = s; n.style = st; return n }() } } label: {
                    Text(loc(st.title)).font(.pSubheadline.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                        .foregroundStyle(s.style == st ? .black : .white)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(s.style == st ? Theme.accent : Theme.panel2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        slider("Intensity", s.intensity, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.intensity = v; return n }() } }
        slider("Speed", s.frequency, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.frequency = v; return n }() } }
        slider("Rotation", s.rotation, 0...1, percent: true) { v in model.editFX { $0.shake = { var n = s; n.rotation = v; return n }() } }
        slider("Motion blur", s.shutter, 0...360, percent: false) { v in model.editFX { $0.shake = { var n = s; n.shutter = v.rounded(); return n }() } }
        OnOffRow(title: "Hide edges", subtitle: "Zooms in just enough that the frame's edges never show", isOn: s.autoZoom) { on in
            model.changeFX { $0.shake = { var n = s; n.autoZoom = on; return n }() }
        }
        Button { model.changeFX { $0.shake = { var n = s; n.seed += 1; return n }() } } label: {
            Label(loc("Shuffle"), systemImage: "dice").font(.pSubheadline.weight(.semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Mosaic

    @ViewBuilder
    private func mosaicControls(_ m: MosaicFX) -> some View {
        slider("Block size", m.blockSize, 0...1, percent: true) { v in model.editFX { $0.mosaic = { var n = m; n.blockSize = v; return n }() } }
    }

    // MARK: VHS

    @ViewBuilder
    private func vhsControls(_ v: VHSFX) -> some View {
        slider("Intensity", v.intensity, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.intensity = x; return n }() } }
        slider("Scanlines", v.scanlines, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.scanlines = x; return n }() } }
        slider("Noise", v.noise, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.noise = x; return n }() } }
        slider("Jitter", v.jitter, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.jitter = x; return n }() } }
        slider("Color bleed", v.bleed, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.bleed = x; return n }() } }
        OnOffRow(title: "Tracking band", subtitle: "The noisy, torn strip near the bottom of the picture", isOn: v.tracking) { on in
            model.changeFX { $0.vhs = { var n = v; n.tracking = on; return n }() }
        }
        if v.tracking {
            slider("Tracking", v.trackingAmount, 0...1, percent: true) { x in model.editFX { $0.vhs = { var n = v; n.trackingAmount = x; return n }() } }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(loc("Screen text")).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                ForEach(VHSText.allCases, id: \.self) { tx in
                    Button { model.changeFX { $0.vhs = { var n = v; n.text = tx; return n }() } } label: {
                        Text(loc(tx.title)).font(.pSubheadline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                            .foregroundStyle(v.text == tx ? .black : .white)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background(v.text == tx ? Theme.accent : Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        OnOffRow(title: "Date stamp", subtitle: "Today's date in the corner, like a camcorder", isOn: v.date) { on in
            model.changeFX { $0.vhs = { var n = v; n.date = on; return n }() }
        }
    }

    @ViewBuilder
    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, percent: Bool,
                        set: @escaping (Double) -> Void) -> some View {
        if Device.mac {
            MacSliderRow(title: title, value: Binding(get: { value }, set: set), range: range,
                         display: { percent ? "\(Int(($0 * 100).rounded()))" : "\(Int($0.rounded()))°" },
                         onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        } else {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: percent ? "\(Int((value * 100).rounded()))" : "\(Int(value.rounded()))°")
                    .font(.pSubheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { value }, set: set), in: range,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
        }
        }
    }
}
