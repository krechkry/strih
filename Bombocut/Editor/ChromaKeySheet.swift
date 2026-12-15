import SwiftUI

/// Chroma Key, its own tool in the bottom bar (Krystof 2026-12-14, it used to sit at the bottom of the Mask panel):
/// a green or blue screen, or any picked color, made see-through, with the usual keyer controls.
/// Works on the selected clip, Stack, or picture / video layer.
struct ChromaKeySheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                keySection(model.editedKey)
            }
            .padding(20)
            .padding(.bottom, 20)
        }
    }

    @ViewBuilder
    private func keySection(_ k: ChromaKey?) -> some View {
        Text("Chroma Key").font(.title3.weight(.heavy))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill("Off", on: k == nil) { model.setKey(nil) }
                pill("Green", on: k?.screen == .green) { model.setKey(ChromaKey.green) }
                pill("Blue", on: k?.screen == .blue) { model.setKey(ChromaKey.blue) }
                pickPill(k)
            }
        }
        if let k {
            let def = ChromaKey()
            group("Key") {
                slider("Strength", k.strength, def: def.strength) { v in model.editKey { $0.strength = v } }
                slider("Softness", k.softness, def: def.softness) { v in model.editKey { $0.softness = v } }
                slider("Spill removal", k.spill, def: def.spill) { v in model.editKey { $0.spill = v } }
            }
            group("Edge") {
                slider("Shrink / grow", k.edge, range: -1...1, center: true) { v in model.editKey { $0.edge = v } }
                slider("Feather", k.feather) { v in model.editKey { $0.feather = v } }
                slider("Fill holes", k.fillHoles) { v in model.editKey { $0.fillHoles = v } }
            }
            Toggle(isOn: Binding(get: { model.keyMatteOn }, set: { model.keyMatteOn = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show matte").font(.subheadline.weight(.bold))
                    Text("White stays, black goes. Grey is see-through.")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.accent)
        } else {
            Text("Makes a green or blue screen see-through, so whatever is under it shows: the clips below, a layer under it, or the background. Pick any other color with the eyedropper.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The eyedropper chip: a color picked from the video (the key is off while picking).
    private func pickPill(_ k: ChromaKey?) -> some View {
        let picked = k?.screen == .picked
        return Button { model.pickKeyColor() } label: {
            HStack(spacing: 6) {
                if let k, picked {
                    Circle().fill(k.color.color).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                }
                Image(systemName: "eyedropper")
                Text(loc("Pick")).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(picked ? .black : .white)
            .padding(.horizontal, 14).frame(height: 36)
            .background(picked ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Parts

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(loc(title)).font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Theme.muted)
            content()
        }
    }

    private func pill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(loc(title)).font(.subheadline.weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func slider(_ title: String, _ value: Double, range: ClosedRange<Double> = 0...1, center: Bool = false,
                        def: Double = 0, _ set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(center && value > 0.005 ? "+\(Int((value * 100).rounded()))" : "\(Int((value * 100).rounded()))")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .doubleTapNumberReset { model.liveEditBegan(); set(def); model.liveEditEnded() }
            }
            BSlider(value: Binding(get: { value }, set: { v in set(center && abs(v) < 0.04 ? 0 : v) }), in: range,
                   onEditingChanged: { e in
                if e { model.liveEditBegan() } else { model.liveEditEnded() }
            })
            .doubleTapReset { model.liveEditBegan(); set(def); model.liveEditEnded() }
        }
    }
}
