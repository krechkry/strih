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

    func rangeDragEnded(_ r: ExportRange) {
        setSnap(nil)
        setExportRange(r)
    }
}

/// The lime band on the ruler with a handle at each end, and the timeline dimmed outside it. Drawn in screen
/// points over the scrolling strip (like the ruler): `offsetX` is how far the strip scrolled, `half` where time 0
/// sits when it isn't scrolled.
struct ExportRangeLayer: View {
    @ObservedObject var model: EditorModel
    let range: ExportRange
    let offsetX: CGFloat
    let half: CGFloat
    /// Handles take touches (not while clips are moved, trimmed or picked).
    let active: Bool

    /// A handle being dragged: which one and the range as it is now (saved when the finger lifts).
    @State private var drag: (start: Bool, from: ExportRange, now: ExportRange)?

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
                    ctx.fill(Path(roundedRect: band, cornerRadius: 1.5), with: .color(Theme.accent.opacity(0.85)))
                }
                .allowsHitTesting(false)
                handle(start: true).position(x: x0, y: 11)
                handle(start: false).position(x: x1, y: 11)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// "[" at the start, "]" at the end: a lime bracket with a wide touch area around it.
    private func handle(start: Bool) -> some View {
        Path { p in
            // the bracket: an upright bar and two short arms pointing into the range
            let w: CGFloat = 6, h: CGFloat = 18, bar: CGFloat = 3
            let ox: CGFloat = start ? 0 : -w
            p.addRect(CGRect(x: start ? ox : ox + w - bar, y: 0, width: bar, height: h))
            p.addRect(CGRect(x: ox, y: 0, width: w, height: 2.5))
            p.addRect(CGRect(x: ox, y: h - 2.5, width: w, height: 2.5))
        }
        .fill(Theme.accent)
        .frame(width: 6, height: 18)
        .offset(x: start ? 3 : -3)
        .shadow(color: .black.opacity(0.5), radius: 1.5)
        .frame(width: 34, height: 26)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { v in
                    let from = drag?.from ?? range
                    if drag == nil { model.pause() }
                    let t0 = start ? from.start : from.end
                    let t = model.snapRangeEdge(t0 + Double(v.translation.width / max(model.pxPerSec, 0.001)))
                    drag = (start, from, from.moving(start: start, to: t, duration: model.duration))
                }
                .onEnded { _ in
                    if let d = drag { model.rangeDragEnded(d.now) }
                    drag = nil
                }
        , including: active ? .all : .none)
        .accessibilityLabel(loc(start ? "Export start" : "Export end"))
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
