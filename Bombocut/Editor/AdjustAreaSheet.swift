import SwiftUI
import UIKit

// iOS 1.5.2 28 (Krystof 2026-12-22): Area on an adjustment layer. Its Adjust, Filters and Effects show only in a
// rectangle or an ellipse drawn on the preview (moved, sized and turned there, with keyframes and Track like a
// layer's placement), or on the people / the main subject Vision finds in the frame under it. See AdjustArea.swift.

extension EditorModel {
    /// The selected adjustment layer (nil: something else is selected).
    var selectedAdjustmentIndex: Int? {
        guard let i = selectedOverlayIndex, project.overlays[i].isAdjustment else { return nil }
        return i
    }

    /// The selected adjustment layer's area (nil: the whole frame, or no adjustment layer selected).
    var editedArea: AdjustArea? { selectedAdjustmentIndex.flatMap { project.overlays[$0].area } }

    /// Whole frame (nil), a drawn rectangle / ellipse, people or the main subject. One undo step. A first drawn
    /// area starts as a box half the canvas big in the middle (`Overlay.startDrawnArea`).
    func setAreaShape(_ shape: AdjustArea.Shape?) {
        guard let i = selectedAdjustmentIndex else { return }
        mutateLook { p in
            guard let shape else { p.overlays[i].area = nil; return }
            var a = p.overlays[i].area ?? AdjustArea()
            a.shape = shape
            p.overlays[i].area = a
            if shape.drawn { p.overlays[i].startDrawnArea() }
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A tap on the area's settings (one undo step).
    func changeArea(_ change: (inout AdjustArea) -> Void) {
        guard let i = selectedAdjustmentIndex, var a = project.overlays[i].area else { return }
        change(&a)
        guard a != project.overlays[i].area else { return }
        mutateLook { $0.overlays[i].area = a }
    }

    /// A slider on the area's settings (wrap in liveEditBegan / liveEditEnded).
    func editArea(_ change: (inout AdjustArea) -> Void) {
        guard let i = selectedAdjustmentIndex, var a = project.overlays[i].area else { return }
        change(&a)
        project.overlays[i].area = a
        publishLook()
    }

    /// The drawn area as it shows at the playhead (keyframes and Track applied).
    var areaShownNow: ClipTransform? {
        guard let i = selectedAdjustmentIndex, project.overlays[i].hasDrawnArea else { return nil }
        return OverlayStore.shared.shown(project.overlays[i], at: currentTime)
    }

    /// The area dragged on the preview to `shown` (where it should show at the playhead): its own placement is that
    /// minus what Track adds; the keyframe at the playhead takes it when it has keyframes (a new one if none is
    /// there). Wrap in liveEditBegan / liveEditEnded.
    func moveArea(to shown: ClipTransform) {
        guard let i = selectedAdjustmentIndex, project.overlays[i].hasDrawnArea else { return }
        let now = currentTime
        let own = OverlayStore.shared.base(shown, project.overlays[i], at: now)
        project.overlays[i].changePose(at: now) { tr, _ in tr = own }
        OverlayStore.shared.update(project)
        refreshFrame()
    }

    /// Back to a box half the canvas big in the middle, upright (at the playhead's keyframe when it has keyframes).
    func resetAreaPlace() {
        guard let i = selectedAdjustmentIndex, project.overlays[i].hasDrawnArea else { return }
        let now = currentTime
        mutateLook { p in
            p.overlays[i].changePose(at: now) { tr, _ in tr = ClipTransform(scale: AdjustArea.startScale) }
        }
    }
}

/// The Area panel of an adjustment layer.
struct AdjustAreaSheet: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                Text(loc("Area")).font(.title3.weight(.heavy))
                if model.selectedAdjustmentIndex != nil {
                    let a = model.editedArea
                    shapes(a?.shape)
                    if let a {
                        if a.shape.drawn {
                            Text(loc("Drag the area on the picture to move it, a corner to size it. Without this panel open, two fingers also turn it."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(loc(a.shape == .people
                                     ? "Finds the people in the picture under the layer, frame by frame."
                                     : "Finds the main subject in the picture under the layer, frame by frame."))
                                .font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        feather(a)
                        OnOffRow(title: "Invert area", subtitle: "Changes everything except the area",
                                 isOn: a.invert) { on in model.changeArea { $0.invert = on } }
                        if a.shape.drawn {
                            PanelBreak()
                            Text(loc("Keyframes: the diamond above the timeline keeps the area's place, size and the opacity at the playhead. Track makes the area follow a point of the video under it."))
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Button { model.resetAreaPlace() } label: {
                                Label(loc("Center the area"), systemImage: "arrow.counterclockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity).frame(height: 40)
                                    .background(Theme.panel2, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text(loc("Whole frame: the layer changes everything under it. Pick a shape to change only a part of the picture."))
                            .font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
        }
        .presentationBackground(Theme.panel)
    }

    /// Whole frame, Rectangle, Ellipse, People, Main subject.
    private func shapes(_ current: AdjustArea.Shape?) -> some View {
        let all: [AdjustArea.Shape?] = [nil] + AdjustArea.Shape.allCases.map { Optional($0) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(all, id: \.self) { s in
                let on = s == current
                Button { model.setAreaShape(s) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: s?.icon ?? "rectangle.fill").font(.system(size: 18, weight: .bold))
                        Text(loc(s?.title ?? "Whole frame")).font(.caption.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? .black : .white)
                    .frame(maxWidth: .infinity).frame(height: 58)
                    .background(on ? Theme.accent : Theme.panel2, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func feather(_ a: AdjustArea) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(loc("Soft edge")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text("\(Int((a.feather * 100).rounded()))").font(.subheadline.weight(.bold).monospacedDigit())
            }
            BSlider(value: Binding(get: { a.feather }, set: { v in model.editArea { $0.feather = v } }), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .tint(Theme.accent)
                .doubleTapReset { model.liveEditBegan(); model.editArea { $0.feather = AdjustArea().feather }; model.liveEditEnded() }
        }
    }
}
