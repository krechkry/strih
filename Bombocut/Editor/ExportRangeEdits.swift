import SwiftUI

/// Export part of the timeline (iOS 1.5): start and end marks next to Play, the dashed line on the ruler, its marks.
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

/// The part on the ruler: a faint dashed line along the ruler's top edge with a mark hanging from each end (the
/// same marks as the buttons next to Play), and the timeline dimmed outside it. Drawn in screen points over the
/// scrolling strip (like the ruler): `offsetX` is how far the strip scrolled, `half` where time 0 sits when it isn't
/// scrolled. Only the marks take touches (44 points around each): drag one to move that end. That doesn't scroll
/// the timeline or move the playhead; at the screen edge the strip slides along (like a dragged layer).
struct ExportRangeLayer: View {
    @ObservedObject var model: EditorModel
    let range: ExportRange
    let offsetX: CGFloat
    let half: CGFloat
    /// The marks take touches (not while clips are moved, trimmed or picked).
    let active: Bool

    /// A drag going on: which end, the range when it began, the finger's movement, the range as it is now (saved
    /// when the finger lifts).
    @State private var drag: (start: Bool, from: ExportRange, dx: CGFloat, now: ExportRange)?

    /// Touch area of a mark: 44 points, whatever its drawn size.
    static let touch: CGFloat = 44
    /// The drawn mark, and a bit bigger while held.
    static let mark = CGSize(width: 11.7, height: 20)
    static let held = CGSize(width: 14, height: 24)
    /// Below the ruler the timeline is dimmed outside the part.
    static let ruler: CGFloat = 26

    private var shown: ExportRange { drag?.now ?? range }
    private func x(_ t: Double) -> CGFloat { CGFloat(t) * model.pxPerSec - offsetX + half }

    var body: some View {
        GeometryReader { geo in
            let r = shown
            let x0 = x(r.start), x1 = x(r.end)
            let held = drag?.start
            ZStack(alignment: .topLeading) {
                SwiftUI.Canvas { ctx, size in
                    let top = Self.ruler
                    let dim = GraphicsContext.Shading.color(.black.opacity(0.45))
                    if x0 > 0 { ctx.fill(Path(CGRect(x: 0, y: top, width: min(x0, size.width), height: size.height - top)), with: dim) }
                    if x1 < size.width { ctx.fill(Path(CGRect(x: max(0, x1), y: top, width: size.width - max(0, x1), height: size.height - top)), with: dim) }
                    // the line: faint and dashed, on the ruler's top edge
                    var line = Path()
                    line.move(to: CGPoint(x: x0, y: 1))
                    line.addLine(to: CGPoint(x: x1, y: 1))
                    ctx.stroke(line, with: .color(Theme.accent.opacity(0.5)), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    // the marks hang from the line, their edge exactly on the part's edge; the held one is bigger,
                    // full colour, with a thin line down the timeline
                    for start in [true, false] {
                        let ex = start ? x0 : x1
                        let on = held == start
                        let m = on ? Self.held : Self.mark
                        if on {
                            ctx.fill(Path(CGRect(x: ex - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(Theme.accent.opacity(0.7)))
                        }
                        let rect = CGRect(x: start ? ex : ex - m.width, y: 0, width: m.width, height: m.height)
                        var c = ctx
                        c.addFilter(.shadow(color: .black.opacity(0.5), radius: 1.5))
                        c.fill(RangeMark(end: !start).path(in: rect), with: .color(Theme.accent.opacity(on ? 1 : 0.8)))
                    }
                }
                .allowsHitTesting(false)
                touchArea(start: true).position(x: x0 + Self.mark.width / 2, y: 12)
                touchArea(start: false).position(x: x1 - Self.mark.width / 2, y: 12)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animation(.easeOut(duration: 0.12), value: held)
        }
        // the strip slid along at the screen edge: the dragged end keeps up with it
        .onChange(of: model.laneAuto) { if let d = drag { update(dx: d.dx) } }
    }

    /// 44 points around a mark: only here does the part take a finger.
    private func touchArea(start: Bool) -> some View {
        Color.clear
            .frame(width: Self.touch, height: Self.touch)
            .contentShape(Rectangle())
            .gesture(dragGesture(start: start), including: active ? .all : .none)
            .accessibilityElement()
            .accessibilityLabel(loc(start ? "Export start" : "Export end"))
    }

    private func dragGesture(start: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                if drag == nil {
                    drag = (start, range, 0, range)
                    UISelectionFeedbackGenerator().selectionChanged()
                    model.laneDragBegan(v.location.x)   // pauses; at the screen edge the strip slides along
                } else {
                    model.laneDragMoved(v.location.x)
                }
                update(dx: v.translation.width)
            }
            .onEnded { _ in
                let d = drag
                drag = nil
                model.laneDragEnded()
                if let d { model.rangeDragEnded(d.now) }
            }
    }

    /// The dragged end where the finger (and the strip, if it slid along) has taken it, snapped.
    private func update(dx: CGFloat) {
        guard let d = drag else { return }
        let dt = Double(dx / max(model.pxPerSec, 0.001)) + model.laneAuto
        let from = d.start ? d.from.start : d.from.end
        let r = d.from.moving(start: d.start, to: model.snapRangeEdge(from + dt), duration: model.duration)
        drag = (d.start, d.from, dx, r)
    }
}

/// The start and end marks next to Play (nothing selected) in a group of their own, so they read as one tool
/// that belongs to the line on the ruler; a quiet × in it once a part is set. Icons only, the words are for
/// VoiceOver. A set part lights the group's outline and underlay, the marks stay white.
struct RangeButtons: View {
    @ObservedObject var model: EditorModel
    /// As tall as the undo / redo arrows.
    static let mark = CGSize(width: 16 * RangeMark.box.width / RangeMark.box.height, height: 16)

    var body: some View {
        HStack(spacing: 0) {
            button(end: false) { model.setRangeIn() }
            button(end: true) { model.setRangeOut() }
            if model.project.exportRange != nil {
                Button { model.clearExportRange() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 18, height: OutlinedGroup.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Export the whole video"))
            }
        }
        .foregroundStyle(.white)
        .outlinedGroup(lit: model.exportPart != nil)
        .padding(.leading, 4)
        .helperAnchor(HelperAnchor.editorRange)
    }

    private func button(end: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RangeMark(end: end)
                .frame(width: Self.mark.width, height: Self.mark.height)
                .frame(width: 28, height: OutlinedGroup.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(end ? "Export end" : "Export start"))
    }
}

/// One look for the small outlined button groups (In / Out, undo / redo) and the + tiles beside the lanes:
/// the same corner, fill and outline everywhere. Lit = lime outline and underlay (a part is set).
enum OutlinedGroup {
    static let radius: CGFloat = 8
    static let height: CGFloat = 30
}

extension View {
    func outlinedGroup(lit: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: OutlinedGroup.radius)
        return self
            .padding(.horizontal, 2)
            .background(lit ? Theme.accent.opacity(0.14) : Theme.panel2, in: shape)
            .overlay(shape.strokeBorder(lit ? Theme.accent.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: lit)
    }
}
