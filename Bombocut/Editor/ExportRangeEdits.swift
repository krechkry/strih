import SwiftUI

/// Export part of the timeline (iOS 1.5): "[ In" and "Out ]" next to Play, the lime band on the ruler, its handles.
extension EditorModel {
    /// The two buttons show next to Play only when nothing is selected (that spot belongs to the keyframe buttons
    /// otherwise) and there is something to export.
    var showsRangeButtons: Bool {
        !project.clips.isEmpty && selectedIndex == nil && selectedOverlayIndex == nil && selectedStackIndex == nil
            && selectedAudioIndex == nil && !captionsSelected && pick == nil && slip == nil && voiceover == nil
    }

    /// The part being exported, as it is now (nil: none, or nothing of it left inside the video).
    var exportPart: ExportRange? { project.exportPart }

    /// "[ In": the export starts at the playhead.
    func setRangeIn() {
        pause()
        guard let r = ExportRange.settingIn(project.exportRange, at: currentTime, duration: duration) else {
            showNote(loc("Too close to the end: move the playhead back a bit."))
            return
        }
        setExportRange(r)
    }

    /// "Out ]": the export ends at the playhead.
    func setRangeOut() {
        pause()
        guard let r = ExportRange.settingOut(project.exportRange, at: currentTime, duration: duration) else {
            showNote(loc("Too close to the start: move the playhead on a bit."))
            return
        }
        setExportRange(r)
    }

    /// ×: the whole video gets exported again.
    func clearExportRange() {
        guard project.exportRange != nil else { return }
        setExportRange(nil)
    }

    /// One undo step, saved with the project. Nothing in the video changes, so nothing is rebuilt.
    func setExportRange(_ r: ExportRange?) {
        guard project.exportRange != r else { return }
        mutateLook { $0.exportRange = r }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A range handle dragged to `t`: onto a cut first (they always catch it), then a beat, the playhead, the start
    /// or the end. Shows the snap line like other drags.
    func snapRangeEdge(_ t: Double) -> Double {
        let starts = project.clipStarts
        var cuts: [Double] = []
        for (i, c) in project.clips.enumerated() { cuts.append(starts[i]); cuts.append(starts[i] + c.duration) }
        let others = [currentTime, 0, duration] + beatTimes()
        let e = ExportRange.snap(t, cuts: cuts, others: others, cutReach: snapReach * 1.4, reach: snapReach)
        setSnap(e)
        return e ?? t
    }

    /// The whole part dragged to start at `start`: its start or its end lands on the nearest cut, beat or playhead.
    func snapRangeMove(start: Double, length: Double) -> Double {
        let starts = project.clipStarts
        var cuts: [Double] = []
        for (i, c) in project.clips.enumerated() { cuts.append(starts[i]); cuts.append(starts[i] + c.duration) }
        let others = [currentTime, 0, duration] + beatTimes()
        let s = ExportRange.snapMove(start: start, length: length, cuts: cuts, others: others,
                                     cutReach: snapReach * 1.4, reach: snapReach)
        setSnap(s.at)
        return s.start
    }

    func rangeDragEnded(_ r: ExportRange) {
        setSnap(nil)
        setExportRange(r)
    }
}

/// The lime band on the ruler with a handle at each end, and the timeline dimmed outside it. Drawn in screen
/// points over the scrolling strip (like the ruler): `offsetX` is how far the strip scrolled, `half` where time 0
/// sits when it isn't scrolled. By finger: drag a handle to move that end, drag the band to move the whole part
/// (same length). Neither scrolls the timeline or moves the playhead; at the screen edge the strip slides along
/// (like a dragged layer, `laneFinger` / `laneAuto`).
struct ExportRangeLayer: View {
    @ObservedObject var model: EditorModel
    let range: ExportRange
    let offsetX: CGFloat
    let half: CGFloat
    /// Handles and band take touches (not while clips are moved, trimmed or picked).
    let active: Bool

    enum Part { case start, end, band }
    /// A drag going on: what is dragged, the range when it began, the finger's movement, the range as it is now
    /// (saved when the finger lifts).
    @State private var drag: (part: Part, from: ExportRange, dx: CGFloat, now: ExportRange)?

    /// Touch area of a handle: 44 points, whatever the drawn bracket's size.
    static let touch: CGFloat = 44

    private var shown: ExportRange { drag?.now ?? range }
    private func x(_ t: Double) -> CGFloat { CGFloat(t) * model.pxPerSec - offsetX + half }

    var body: some View {
        GeometryReader { geo in
            let r = shown
            let x0 = x(r.start), x1 = x(r.end)
            ZStack(alignment: .topLeading) {
                // outside the range the timeline is dimmed (below the ruler)
                SwiftUI.Canvas { ctx, size in
                    let top: CGFloat = 20
                    if x0 > 0 { ctx.fill(Path(CGRect(x: 0, y: top, width: min(x0, size.width), height: size.height - top)), with: .color(.black.opacity(0.45))) }
                    if x1 < size.width { ctx.fill(Path(CGRect(x: max(0, x1), y: top, width: size.width - max(0, x1), height: size.height - top)), with: .color(.black.opacity(0.45))) }
                    // the band on the ruler
                    let band = CGRect(x: x0, y: 14, width: max(1, x1 - x0), height: 5)
                    ctx.fill(Path(roundedRect: band, cornerRadius: 1.5), with: .color(Theme.accent.opacity(drag?.part == .band ? 1 : 0.85)))
                }
                .allowsHitTesting(false)
                // the band between the handles moves the whole part (only the part of it on screen takes touches)
                let bx0 = max(x0 + Self.touch / 2, 0), bx1 = min(x1 - Self.touch / 2, geo.size.width)
                if bx1 - bx0 > 12 {
                    Color.clear
                        .frame(width: bx1 - bx0, height: 26)
                        .contentShape(Rectangle())
                        .gesture(dragGesture(.band), including: active ? .all : .none)
                        .position(x: (bx0 + bx1) / 2, y: 13)
                }
                handle(start: true).position(x: x0, y: 14)
                handle(start: false).position(x: x1, y: 14)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // the strip slid along at the screen edge: the dragged part keeps up with it
        .onChange(of: model.laneAuto) { if let d = drag { update(d.part, dx: d.dx) } }
    }

    /// "[" at the start, "]" at the end: a lime bracket with a 44-point touch area around it.
    private func handle(start: Bool) -> some View {
        let held = drag.map { $0.part == (start ? .start : .end) } ?? false
        return Path { p in
            // the bracket: an upright bar and two short arms pointing into the range
            let w: CGFloat = 6, h: CGFloat = 18, bar: CGFloat = 3
            let ox: CGFloat = start ? 0 : -w
            p.addRect(CGRect(x: start ? ox : ox + w - bar, y: 0, width: bar, height: h))
            p.addRect(CGRect(x: ox, y: 0, width: w, height: 2.5))
            p.addRect(CGRect(x: ox, y: h - 2.5, width: w, height: 2.5))
        }
        .fill(Theme.accent)
        .frame(width: 6, height: 18)
        .scaleEffect(held ? 1.25 : 1)
        .offset(x: start ? 3 : -3, y: -3)
        .shadow(color: .black.opacity(0.5), radius: 1.5)
        .frame(width: Self.touch, height: Self.touch)
        .contentShape(Rectangle())
        .gesture(dragGesture(start ? .start : .end), including: active ? .all : .none)
        .animation(.easeOut(duration: 0.12), value: held)
        .accessibilityLabel(loc(start ? "Export start" : "Export end"))
    }

    private func dragGesture(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                if drag == nil {
                    drag = (part, range, 0, range)
                    model.laneDragBegan(v.location.x)   // pauses; at the screen edge the strip slides along
                } else {
                    model.laneDragMoved(v.location.x)
                }
                update(part, dx: v.translation.width)
            }
            .onEnded { _ in
                let d = drag
                drag = nil
                model.laneDragEnded()
                if let d { model.rangeDragEnded(d.now) }
            }
    }

    /// The dragged part where the finger (and the strip, if it slid along) has taken it, snapped.
    private func update(_ part: Part, dx: CGFloat) {
        guard let d = drag else { return }
        let dt = Double(dx / max(model.pxPerSec, 0.001)) + model.laneAuto
        let r: ExportRange
        switch part {
        case .start:
            r = d.from.moving(start: true, to: model.snapRangeEdge(d.from.start + dt), duration: model.duration)
        case .end:
            r = d.from.moving(start: false, to: model.snapRangeEdge(d.from.end + dt), duration: model.duration)
        case .band:
            r = d.from.sliding(to: model.snapRangeMove(start: d.from.start + dt, length: d.from.length), duration: model.duration)
        }
        drag = (part, d.from, dx, r)
    }
}

/// "[ In" and "Out ]" next to Play (nothing selected), and × once a range is set.
struct RangeButtons: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            button(glyph: "[", label: "Range in", on: model.exportPart != nil) { model.setRangeIn() }
            button(glyph: "]", label: "Range out", on: model.exportPart != nil) { model.setRangeOut() }
            if model.project.exportRange != nil {
                Button { model.clearExportRange() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 18, height: 18)
                        .background(Theme.panel2, in: Circle())
                        .frame(width: 24, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Export the whole video"))
            }
        }
        .helperAnchor(HelperAnchor.editorRange)
    }

    private func button(glyph: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(verbatim: glyph).font(.system(size: 17, weight: .heavy, design: .rounded))
                Text(loc(label)).font(.system(size: 8.5, weight: .bold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Theme.accent : .white)
            .frame(minWidth: 34, minHeight: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(label == "Range in" ? "Export start" : "Export end"))
    }
}
