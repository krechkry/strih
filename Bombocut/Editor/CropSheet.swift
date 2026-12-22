import SwiftUI

/// The Transform panel of the selected clip, Stack or picture / video layer. Transform opens it on two tabs
/// (Transform and 3D), Crop (its own toolbar button) opens it on the crop alone. The parts:
/// Transform (position, scale, stretch, rotation, anchor point, mirror; the same values the fingers on the preview
/// change), Crop (Rectangle: drag the lime edges on the preview, softness, rounded corners; Ellipse: drag it, its
/// handles or pinch; Curve: draw around something with one finger, or tap point after point and tap the first one to
/// close it, then drag the points; Ellipse and Curve have a soft edge and can keep
/// the outside instead; the crop works on the picture itself, before stabilization, tracking and masks) and 3D
/// (the whole picture turned as a card, after crop and the flat placement). Mirror is stored with the crop and
/// flips the picture as it is placed, so the crop stays on the same footage.
struct CropSheet: View {
    @ObservedObject var model: EditorModel
    /// Crop > Curve (iOS 1.5.2 30): one finger draws the outline (true) or moves the shape (false, Points).
    @AppStorage("curveDraws") private var curveDraws = true

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.editsTransform {
                let c = model.editedCrop ?? CropRect()
                // text layers have no picture to crop: Transform and 3D only
                let crops = model.editsCrop
                let tab: TransformTab = !crops && model.transformTab == .crop ? .transform : model.transformTab
                HStack(spacing: 6) {
                    if tab == .crop {
                        // Crop is its own tool (its own toolbar button); Transform is just 2D and 3D
                        // (the Mac's side panel has the name on top)
                        if !Device.mac { Text("Crop").font(.pTitle3.weight(.heavy)) }
                    } else {
                        panelTab("Transform", .transform, shown: tab)
                        panelTab("3D", .threeD, shown: tab)
                    }
                    Spacer(minLength: 4)
                    if Device.mac {
                        MacResetButton { reset(c, tab) }
                    } else {
                    Button { reset(c, tab) } label: {
                        Image(systemName: "arrow.counterclockwise").font(.pSubheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 36, height: 36)
                            .background(Theme.panel2, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Reset this tab"))
                    }
                }
                switch tab {
                case .transform:
                    TransformTabView(model: model)
                case .crop:
                    cropTab(c)
                case .threeD:
                    ThreeDTabView(model: model)
                }
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        // a text layer opened while the Crop tab was the last one: it starts on Transform (texts have no crop)
        .onAppear { if !model.editsCrop && model.transformTab == .crop { model.transformTab = .transform } }
    }

    /// Transform | Crop | 3D, the app's tab capsules (lime and bold when picked).
    private func panelTab(_ title: String, _ tab: TransformTab, shown: TransformTab) -> some View {
        let on = shown == tab
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            model.transformTab = tab
        } label: {
            Text(loc(title)).font(.pSubheadline.weight(on ? .heavy : .bold))
                .foregroundStyle(on ? .black : .white)
                .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func cropTab(_ c: CropRect) -> some View {
        tabs(c)
        switch c.kind {
        case .rect:
            hint("Drag the lime edges on the preview, or inside the frame to move it.")
            slider("Softness", c.softness) { v in model.editCrop { $0.softness = v } }
            slider("Rounded corners", c.radius) { v in model.editCrop { $0.radius = v } }
        case .ellipse:
            hint("Drag the ellipse to move it, its lime handles or two fingers to size it.")
            shapeControls(c)
        case .curve:
            HStack(spacing: 6) {
                drawTab("Draw", "hand.draw", draws: true)
                drawTab("Points", "point.topleft.down.to.point.bottomright.curvepath", draws: false)
            }
            hint(curveHint(c))
            HStack(spacing: 6) {
                lineTab("Choppy", "pentagon", choppy: true, c)
                lineTab("Smooth", "scribble", choppy: false, c)
            }
            shapeControls(c)
        }
        // Apply to: other clips, or other pictures and videos (a layer's crop, iOS 1.4.1)
        if model.selectedStackIndex == nil {
            ApplyRow(model: model, kind: model.selectedOverlayIndex != nil ? .overlayCrop : .crop)
        }
    }

    private func tabs(_ c: CropRect) -> some View {
        HStack(spacing: 6) {
            tab("Rectangle", "rectangle", .rect, c)
            tab("Ellipse", "circle", .ellipse, c)
            tab("Curve", "scribble", .curve, c)
        }
    }

    /// Curve (iOS 1.5.2 30): what one finger on the video does, draw the outline or move the shape.
    private func drawTab(_ title: String, _ icon: String, draws: Bool) -> some View {
        let on = curveDraws == draws
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            curveDraws = draws
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(loc(title)).font(.subheadline.weight(.bold))
            }
            .foregroundStyle(on ? .black : .white)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func curveHint(_ c: CropRect) -> String {
        if c.points.count >= 3 && !c.closed { return "Tap the next point. Tap the first point to close the mask." }
        if curveDraws {
            return c.points.count < 3 ? "Draw around what you want to keep with one finger, or tap the video point by point."
                                      : "Draw again to start over. Drag a point to adjust it, tap the line to add one, double tap one to remove it."
        }
        return c.points.count < 3 ? "Tap the video point by point around what you want to keep, then tap the first point to close it."
                                  : "Drag a point to adjust it, tap the line to add one, double tap one to remove it. Drag inside to move it all."
    }

    /// Curve: straight lines with sharp corners (Choppy) or a rounded line through the points (Smooth).
    private func lineTab(_ title: String, _ icon: String, choppy: Bool, _ c: CropRect) -> some View {
        let on = c.choppy == choppy
        return Button {
            guard !on else { return }
            var n = c
            n.choppy = choppy
            model.setCropShape(n)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(loc(title)).font(.pSubheadline.weight(.bold))
            }
            .foregroundStyle(on ? .black : .white)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func tab(_ title: String, _ icon: String, _ kind: CropKind, _ c: CropRect) -> some View {
        let on = c.kind == kind
        return Button {
            guard !on else { return }
            var n = c
            n.kind = kind
            model.setCropShape(n)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.ms(12, weight: .bold))
                Text(loc(title)).font(.pSubheadline.weight(.bold))
            }
            .foregroundStyle(on ? .black : .white)
            .lineLimit(1).minimumScaleFactor(Device.mac ? max(0.7, 0.9) : 0.7)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(on ? Theme.accent : Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func shapeControls(_ c: CropRect) -> some View {
        slider("Feather", c.feather) { v in model.editCrop { $0.feather = v } }
        OnOffRow(title: "Invert", subtitle: "Keep the outside instead.", isOn: c.invert) { v in
            var n = c
            n.invert = v
            model.setCropShape(n)
        }
    }

    /// Reset: what the tab shows goes back (Transform: the flat placement, 3D: the turn, Crop: the shape being
    /// edited starts over, the others stay as they are). The mirror stays.
    private func reset(_ c: CropRect, _ tab: TransformTab) {
        switch tab {
        case .transform:
            model.setTransform { t in
                let keep = t
                t = ClipTransform()
                t.tiltX = keep.tiltX; t.tiltY = keep.tiltY; t.roll = keep.roll
                t.perspective = keep.perspective; t.depth = keep.depth; t.hideBack = keep.hideBack
            }
            return
        case .threeD:
            model.setTransform { t in
                t.tiltX = 0; t.tiltY = 0; t.roll = 0; t.perspective = 0.5; t.depth = 0; t.hideBack = false
            }
            return
        case .crop:
            break
        }
        var n = c
        switch c.kind {
        case .rect:
            // the shape starts over, the mirror stays
            var m = CropRect()
            m.flipX = c.flipX
            m.flipY = c.flipY
            model.setCrop(m)
            return
        case .ellipse: n.ellipse = nil
        case .curve: n.points = []; n.closed = false
        }
        n.feather = 0
        n.invert = false
        model.setCropShape(n)
    }

    private func hint(_ s: String) -> some View {
        Text(loc(s))
            .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func slider(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        if Device.mac {
            MacSliderRow(title: title, value: Binding(get: { value }, set: set), range: 0...1,
                         display: { "\(Int(($0 * 100).rounded()))" },
                         onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } },
                         reset: { model.liveEditBegan(); set(0); model.liveEditEnded() })
        } else {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(loc(title)).font(.pSubheadline.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((value * 100).rounded()))").font(.pSubheadline.weight(.bold).monospacedDigit())
                    .doubleTapNumberReset { model.liveEditBegan(); set(0); model.liveEditEnded() }
            }
            BSlider(value: Binding(get: { value }, set: set), in: 0...1,
                    onEditingChanged: { e in if e { model.liveEditBegan() } else { model.liveEditEnded() } })
                .doubleTapReset { model.liveEditBegan(); set(0); model.liveEditEnded() }
        }
        }
    }
}
