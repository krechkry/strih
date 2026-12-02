import SwiftUI
import UIKit

// MARK: Mac graph editor in the timeline (block 22), Blender's Graph Editor as the model
//
// Under the clips an Animation band opens (Ctrl+V, the curve button in the tool bar, the button on a selected clip).
// It shows the selected clip's, layer's or Stack's keyframes on the timeline's own time, and one or more values as
// real curves (`AnimTrack`, the same math as playback). On the left, in the track headers, the values that change
// (`AnimHeader`). Keyframes are picked with a click, Shift or Cmd adds, a drag on empty space draws a box; dragged
// sideways a keyframe goes to another time, up and down its value changes (Shift: one direction only). Right click
// sets the shape of the part after a keyframe (Linear, Ease, Quad, Bezier; In, Out, Both), Delete removes keyframes,
// a double click on a curve adds one. The clip's speed curve is a row of its own, its points move like in the Speed
// panel. Every edit is one undo step. iPhone and iPad keep their panels.

/// What the Animation band has picked and how it is zoomed.
final class AnimUI: ObservableObject {
    static let heightKey = "macAnimHeight"
    /// Points on the screen.
    static let heightRange: ClosedRange<CGFloat> = 100...420
    static let defaultHeight: CGFloat = 160
    static var savedHeight: CGFloat {
        let v = CGFloat(UserDefaults.standard.double(forKey: heightKey))
        return v > 0 ? min(max(v, heightRange.lowerBound), heightRange.upperBound) : defaultHeight
    }

    /// Selected keyframes (ids).
    @Published var keys: Set<UUID> = []
    /// Selected speed points (their index in the curve).
    @Published var speedPoints: Set<Int> = []
    /// The values drawn in the graph (channel ids), the first one gets the value scale.
    @Published var channels: [String] = []
    /// Vertical zoom of the values (Shift + wheel over the band, double click on empty space: back to 1).
    @Published var valueZoom: Double = 1

    /// The item the selection above belongs to.
    var target: AnimTarget?
    /// The pointer is over the band or its header (the wheel zooms the values, a drag doesn't move the playhead).
    var hover = false
    /// Keys held, last seen by the pointer (Shift and Cmd while clicking).
    var mods: UIKeyModifierFlags = []

    func clear() {
        if !keys.isEmpty { keys = [] }
        if !speedPoints.isEmpty { speedPoints = [] }
    }
}

extension EditorModel {
    /// What the Animation band shows: the selected layer, Stack or clip.
    var animTarget: AnimTarget? {
        if let id = selectedOverlayID, project.overlays.contains(where: { $0.id == id }) { return .overlay(id) }
        if let id = selectedStackID, project.stacks.contains(where: { $0.id == id }) { return .stack(id) }
        if let id = selectedClipID, project.clips.contains(where: { $0.id == id }) { return .clip(id) }
        return nil
    }

    var animTrack: AnimTrack? { animTarget.flatMap { AnimTrack(project: project, target: $0) } }

    /// The band's height in the timeline (code points), 0 when it is closed or not on the Mac.
    var animBandHeight: CGFloat {
        Device.mac && animOpen && UIMode.isPro ? TimelineRows.fixed(animScreenHeight) : 0
    }

    func toggleAnimBand() {
        animOpen.toggle()
        animSync()
    }

    /// The selection belongs to one item: another one selected starts fresh.
    func animSync() {
        let t = animTarget
        guard animUI.target != t else { return }
        animUI.target = t
        animUI.clear()
        if animUI.valueZoom != 1 { animUI.valueZoom = 1 }
    }

    /// The values the graph draws: those picked in the header that still change, else the first one that does.
    func animShown(_ tr: AnimTrack) -> [AnimChannel] {
        let live = tr.animated
        let picked = animUI.channels.compactMap { id in live.first { $0.id == id } }
        if !picked.isEmpty { return picked }
        // keyframes first (the speed row is there for clips with a curve)
        if let first = live.first(where: { $0.group != .speed }) ?? live.first { return [first] }
        return []
    }

    func animMoveKeys(_ ids: Set<UUID>, by dt: Double, channel: AnimChannel?, dv: Double) {
        guard let t = animTarget, !ids.isEmpty, dt != 0 || dv != 0 else { return }
        mutateLook { $0.animMove(t, keys: ids, by: dt, channel: channel, dv: dv) }
    }

    func animSetEase(_ ids: Set<UUID>, _ e: Ease, _ dir: EaseDir) {
        guard let t = animTarget, !ids.isEmpty else { return }
        mutateLook { $0.animSetEase(t, keys: ids, e, dir) }
    }

    func animDeleteKeys(_ ids: Set<UUID>) {
        guard let t = animTarget, !ids.isEmpty else { return }
        mutateLook { $0.animDelete(t, keys: ids) }
        animUI.keys.subtract(ids)
    }

    /// A keyframe at timeline time t holding what plays there; it gets selected.
    func animAddKey(at t: Double) {
        guard let target = animTarget else { return }
        var p = project
        guard let id = p.animAddKey(target, at: t) else { return }
        mutateLook { $0 = p }
        animUI.keys = [id]
        animUI.speedPoints = []
    }

    /// The selected clip's speed curve (its length on the timeline follows).
    func animSetSpeed(_ pts: [SpeedPoint]) {
        guard case .clip(let id)? = animTarget, let i = project.clips.firstIndex(where: { $0.id == id }),
              project.clips[i].speedCurve != pts else { return }
        mutate { $0.clips[i].speedCurve = pts }
    }

    /// The clip's length now and with speed points `pts` (timeline seconds).
    func animSpeedLength(_ pts: [SpeedPoint]) -> (now: Double, then: Double)? {
        guard case .clip(let id)? = animTarget, let c = project.clips.first(where: { $0.id == id }) else { return nil }
        var d = c
        d.speedCurve = pts
        return (c.duration, d.duration)
    }

    /// Something picked in the band (Delete removes that, not the clip).
    var animHasSelection: Bool {
        Device.mac && animOpen && (!animUI.keys.isEmpty || !animUI.speedPoints.isEmpty) && animTarget == animUI.target
    }

    /// Delete with keyframes or speed points picked: they go. False when nothing was picked.
    @discardableResult
    func animDeleteSelection() -> Bool {
        guard animHasSelection else { return false }
        if !animUI.keys.isEmpty {
            animDeleteKeys(animUI.keys)
        } else if let s = animTrack?.speed {
            let pts = AnimSpeed.deleted(s.points, animUI.speedPoints)
            animUI.speedPoints = []
            animSetSpeed(pts)
        }
        return true
    }

    /// Block 28: ← / → with keyframes picked in the band move them one frame (instead of the playhead).
    /// False when nothing is picked.
    @discardableResult
    func animNudge(_ frames: Int) -> Bool {
        guard animHasSelection, !animUI.keys.isEmpty else { return false }
        animMoveKeys(animUI.keys, by: Double(frames) / Self.fps, channel: nil, dv: 0)
        return true
    }

    /// Shift + wheel over the band: the values zoom (up = closer).
    func animWheel(_ dy: CGFloat) {
        animUI.valueZoom = min(max(animUI.valueZoom * exp(Double(-dy) / 200), 0.1), 40)
    }

    /// Opening the band: the playhead's value readouts and the rows need the clip in view.
    var animChannelColorsKey: String { animUI.channels.joined(separator: ",") }
}

// MARK: Look of the band

enum AnimLook {
    /// Blender's colors for X and Y, the tool bar's groups for the rest.
    static func color(_ ch: AnimChannel) -> Color {
        switch ch.id {
        case "x", "anchorX", "tiltX", "stretchX": return Color(red: 1, green: 0.42, blue: 0.38)
        case "y", "anchorY", "tiltY", "stretchY": return Color(red: 0.48, green: 0.86, blue: 0.4)
        default: break
        }
        switch ch.group {
        case .position: return Color(red: 1, green: 0.42, blue: 0.38)
        case .scale: return Color(red: 0.45, green: 0.75, blue: 1)
        case .rotation: return Color(red: 1, green: 0.7, blue: 0.3)
        case .opacity: return Color(white: 0.92)
        case .shape: return Color(red: 1, green: 0.55, blue: 0.8)
        case .depth: return Color(red: 0.35, green: 0.85, blue: 0.8)
        case .adjust: return Color(red: 0.74, green: 0.64, blue: 1)
        case .speed: return Color(red: 1, green: 0.74, blue: 0.25)
        }
    }

    /// Speed: faster sky blue, slower amber, about normal gray (like the tool bar's speed colors).
    static func speedColor(_ v: Double) -> Color {
        if v > 1.02 { return Color(red: 0.45, green: 0.75, blue: 1) }
        if v < 0.98 { return Color(red: 1, green: 0.74, blue: 0.25) }
        return Color(white: 0.7)
    }

    static func easeTitle(_ e: Ease) -> String { e.title }
    static func dirTitle(_ d: EaseDir) -> String { d.title }

    /// The row of diamonds on top of the band.
    static var keysRow: CGFloat { TimelineRows.fixed(22) }
    /// A channel's row in the header.
    static var channelRow: CGFloat { TimelineRows.fixed(19) }
    static var font: CGFloat { TimelineRows.fixed(11) }
}

// MARK: The band (in the timeline, under the clips)

struct AnimBand: View {
    /// Mac: redrawn when the timeline zooms (block 28, `EditorModel.pxPerSec`).
    @ObservedObject private var zoom = TimelineZoom.shared
    @ObservedObject var model: EditorModel
    @ObservedObject var ui: AnimUI
    /// x of timeline time 0 in the band (the band is as wide as the view and stays put while the strip scrolls).
    let origin: CGFloat
    let width: CGFloat
    let height: CGFloat

    /// A drag in the band: keyframes, speed points or a selection box.
    struct Drag {
        enum Kind {
            case keys(Set<UUID>, AnimChannel?)
            case speed(Set<Int>)
            case box(add: Bool)
        }
        var kind: Kind
        var start: CGPoint
        var now: CGPoint
        /// Shift held: only sideways or only up and down (whichever moved more).
        var lock: Bool
        /// The value scales and the speed curve's timing as they were when the drag began (nothing jumps under
        /// the mouse while the curve changes).
        var ranges: [String: ClosedRange<Double>]
        var track: AnimTrack
        /// Moving keyframes: the grabbed one's time when the drag began, and the sideways movement snapped to the
        /// playhead or a cut (points), set as the mouse moves (block 28).
        var anchor: Double?
        var snapDX: CGFloat?
    }

    @State private var drag: Drag?
    @State private var lastClick: (at: Date, p: CGPoint)?
    /// Block 28: a keyframe's exact value being typed (double click on it): which one, which value, where.
    @State private var exact: (id: UUID, ch: AnimChannel, at: CGPoint)?
    @State private var exactText = ""
    @FocusState private var exactFocus: Bool
    /// What a right click acts on: the keyframes under the pointer (or the part it is over).
    @State private var menuKeys: Set<UUID> = []
    @State private var menuTime: Double = 0
    @State private var menuSpeed: Int?
    @State private var heightFrom: CGFloat?

    private var px: CGFloat { max(model.pxPerSec, 0.001) }
    private func x(_ t: Double) -> CGFloat { origin + CGFloat(t) * px }
    private func time(_ x: CGFloat) -> Double { Double((x - origin) / px) }
    private var kH: CGFloat { AnimLook.keysRow }
    /// Where the curves are drawn.
    private var graph: CGRect {
        let top = kH + TimelineRows.fixed(6)
        return CGRect(x: 0, y: top, width: width, height: max(20, height - top - TimelineRows.fixed(8)))
    }

    var body: some View {
        let target = model.animTarget
        let base = model.animTrack
        let tr = draftTrack(base) ?? base
        let shown = base.map { model.animShown($0) } ?? []
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.28))
            if let tr {
                SwiftUI.Canvas { ctx, _ in draw(&ctx, tr, base: base!, shown: shown) }
                    // a new drawing after a zoom or scroll (a Canvas could keep its old one, block 28)
                    .id([Double(px), Double(origin), Double(width), Double(height)])
                    .allowsHitTesting(false)
                if tr.keys.isEmpty && tr.speed == nil {
                    hint(loc("No keyframes yet. Add one with the diamond (\u{2318}K) or double click here."))
                }
                speedLength(tr)
            } else {
                hint(loc(target == nil ? "Select a clip, layer or Stack to see its animation." : "Nothing to show."))
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(base == nil ? nil : mouse(base!, shown))
        .contextMenu { if let base { menu(base, shown) } }
        .gesture(AnimHover { p, mods in hovered(p, mods, base, shown) })
        .overlay(alignment: .bottom) { heightHandle }
        .overlay(alignment: .topLeading) { exactField }
        .onAppear { model.animSync() }
        .onChange(of: target) { model.animSync() }
    }

    /// Block 28: the small field for a keyframe's exact value, next to where it was double clicked.
    @ViewBuilder
    private var exactField: some View {
        if let e = exact {
            HStack(spacing: 6) {
                Circle().fill(AnimLook.color(e.ch)).frame(width: 8, height: 8)
                Text(loc(e.ch.title)).font(.ms(12, weight: .bold)).lineLimit(1)
                TextField("", text: $exactText)
                    .textFieldStyle(.roundedBorder)
                    .font(.ms(13, weight: .semibold).monospacedDigit())
                    .frame(width: 80)
                    .focused($exactFocus)
                    .onSubmit(commitExact)
                    .onKeyPress(.escape) { exact = nil; return .handled }
                if !e.ch.unit.isEmpty { Text(verbatim: e.ch.unit).font(.ms(12, weight: .semibold)).foregroundStyle(Theme.muted) }
                Button { commitExact() } label: {
                    Image(systemName: "checkmark").font(.ms(11, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: 24, height: 24).background(Theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                Button { exact = nil } label: {
                    Image(systemName: "xmark").font(.ms(11, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Theme.panel2, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.15)))
            .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
            .fixedSize()
            .offset(x: min(max(8, e.at.x - 60), max(8, width - 320)), y: min(max(4, e.at.y - 46), max(4, height - 40)))
            .onAppear { exactFocus = true }
        }
    }

    /// The typed value goes into the keyframe (one undo step). Anything that isn't a number: nothing changes.
    private func commitExact() {
        guard let e = exact else { return }
        exact = nil
        guard let v = TypedSeconds.value(exactText), let tr = model.animTrack,
              let k = tr.keys.first(where: { $0.id == e.id }) else { return }
        let dv = v - e.ch.shown(k.look)
        if abs(dv) > 1e-9 { model.animMoveKeys([e.id], by: 0, channel: e.ch, dv: dv) }
    }

    private func hint(_ s: String) -> some View {
        Text(s)
            .font(.system(size: AnimLook.font, weight: .semibold))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 10)
            .frame(width: width, height: height)
            .allowsHitTesting(false)
    }

    /// Speed points being dragged: the clip's new length, as the timeline only changes when the mouse lets go.
    @ViewBuilder
    private func speedLength(_ tr: AnimTrack) -> some View {
        if let d = drag, case .speed = d.kind, let s = tr.speed, let len = model.animSpeedLength(s.points) {
            Text(verbatim: Fmt.duration(len.then) + "  (" + String(format: loc("was %@"), Fmt.duration(len.now)) + ")")
                .font(.system(size: AnimLook.font, weight: .bold).monospacedDigit())
                .foregroundStyle(.black)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Theme.accent, in: Capsule())
                .fixedSize()
                .position(x: min(max(d.now.x, 60), width - 60), y: graph.minY + 10)
                .allowsHitTesting(false)
        }
    }

    /// The bottom edge: drag to make the band taller or shorter, double click for the usual height.
    private var heightHandle: some View {
        Color.clear
            .frame(height: 7)
            .contentShape(Rectangle())
            .macPointer(.resizeUpDown)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    let from = heightFrom ?? model.animScreenHeight
                    heightFrom = from
                    let r = AnimUI.heightRange
                    let h = min(max(from + v.translation.height / max(TimelineRows.scale, 0.1), r.lowerBound), r.upperBound)
                    if abs(h - model.animScreenHeight) >= 1 { model.animScreenHeight = h.rounded() }
                }
                .onEnded { _ in heightFrom = nil })
            .onTapGesture(count: 2) { model.animScreenHeight = AnimUI.defaultHeight }
    }

    // MARK: Value scales

    /// The range a channel's scale shows: its keyframes' values with some room, zoomed around the middle.
    private func range(_ ch: AnimChannel, _ tr: AnimTrack) -> ClosedRange<Double> {
        if let d = drag, let r = d.ranges[ch.id] { return r }
        return Self.range(ch, tr, zoom: ui.valueZoom)
    }

    static func range(_ ch: AnimChannel, _ tr: AnimTrack, zoom: Double) -> ClosedRange<Double> {
        var vs = tr.keys.map { ch.shown($0.look) }
        vs.append(tr.value(ch, at: tr.start))
        vs.append(tr.value(ch, at: tr.end))
        var lo = vs.min() ?? 0, hi = vs.max() ?? 1
        if hi - lo < 1e-6 {
            let pad = max(abs(lo) * 0.1, 1)
            lo -= pad; hi += pad
        }
        let mid = (lo + hi) / 2, half = (hi - lo) / 2 * 1.15 / max(zoom, 0.01)
        return (mid - half)...(mid + half)
    }

    /// The part of the Speed panel's scale in view (its 0 = 15x at the top, 1 = 0.05x at the bottom): the curve's
    /// points and 2x to 0.5x at least, with some room, zoomed like the other values.
    private func speedSpan(_ tr: AnimTrack) -> ClosedRange<Double> {
        if let d = drag, let r = d.ranges[AnimChannel.speed.id] { return r }
        return Self.speedSpan(tr, zoom: ui.valueZoom)
    }

    static func speedSpan(_ tr: AnimTrack, zoom: Double) -> ClosedRange<Double> {
        let ys = (tr.speed?.points.map { SpeedGraph.y($0.v) } ?? []) + [SpeedGraph.y(2), SpeedGraph.y(0.5)]
        let lo = ys.min() ?? 0, hi = ys.max() ?? 1
        let mid = (lo + hi) / 2, half = (hi - lo) / 2 * 1.2 / max(zoom, 0.01)
        return (mid - half)...(mid + half)
    }

    /// y of value v (shown units) for a channel.
    private func y(_ v: Double, _ ch: AnimChannel, _ tr: AnimTrack) -> CGFloat {
        let g = graph
        if ch.group == .speed {
            let r = speedSpan(tr)
            return g.minY + CGFloat((SpeedGraph.y(v) - r.lowerBound) / max(r.upperBound - r.lowerBound, 1e-9)) * g.height
        }
        let r = range(ch, tr)
        return g.maxY - CGFloat((v - r.lowerBound) / max(r.upperBound - r.lowerBound, 1e-9)) * g.height
    }

    /// Shown units per point up and down (for dragging a value).
    private func perPoint(_ ch: AnimChannel, _ r: ClosedRange<Double>) -> Double {
        (r.upperBound - r.lowerBound) / Double(max(graph.height, 1))
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, _ tr: AnimTrack, base: AnimTrack, shown: [AnimChannel]) {
        let g = graph
        let x0 = x(tr.start), x1 = x(tr.end)
        // the item's own stretch of time: a little lighter, outside it the values hold
        ctx.fill(Path(CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: height)), with: .color(.white.opacity(0.035)))
        for xe in [x0, x1] {
            ctx.fill(Path(CGRect(x: xe - 0.5, y: 0, width: 1, height: height)), with: .color(.white.opacity(0.14)))
        }
        // the diamonds' row
        ctx.fill(Path(CGRect(x: 0, y: kH, width: width, height: 1)), with: .color(Theme.line))

        // value scale of the first value shown
        if let main = shown.first { grid(&ctx, main, tr) }

        // curves, the first one on top
        for ch in shown.reversed() {
            if ch.group == .speed { speedCurve(&ctx, tr) } else { curve(&ctx, ch, tr, main: ch == shown.first) }
        }

        // keyframes on the curves
        for ch in shown where ch.group != .speed {
            for k in tr.keys {
                let p = CGPoint(x: x(k.time), y: y(ch.shown(k.look), ch, tr))
                guard p.x > -10, p.x < width + 10 else { continue }
                diamond(&ctx, p, size: 9, on: ui.keys.contains(k.id), tint: AnimLook.color(ch))
            }
        }
        if shown.contains(where: { $0.group == .speed }), let s = tr.speed {
            for (i, pt) in s.points.enumerated() {
                let p = CGPoint(x: x(frozenTime(pt.t, tr)), y: y(pt.v, AnimChannel.speed, tr))
                let on = ui.speedPoints.contains(i)
                let r: CGFloat = 4.5
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                         with: .color(on ? Theme.accent : .white))
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(.black.opacity(0.7)), lineWidth: 1)
            }
        }

        // the diamonds' row: every keyframe, with the shape of each part written between them
        for (k, key) in tr.keys.enumerated() {
            let kx = x(key.time)
            if k + 1 < tr.keys.count {
                let nx = x(tr.keys[k + 1].time)
                if nx - kx > 70 && nx > 0 && kx < width {
                    let mid = (max(kx, 0) + min(nx, width)) / 2
                    let name = loc(key.ease.title) + (key.ease == .linear || key.dir == .both ? "" : " " + loc(key.dir.title))
                    ctx.draw(Text(name).font(.system(size: AnimLook.font - 1, weight: .semibold)).foregroundStyle(Theme.muted),
                             at: CGPoint(x: mid, y: kH / 2), anchor: .center)
                }
            }
            guard kx > -10, kx < width + 10 else { continue }
            diamond(&ctx, CGPoint(x: kx, y: kH / 2), size: 11, on: ui.keys.contains(key.id), tint: .white)
        }

        // a box being drawn
        if let d = drag, case .box = d.kind {
            let r = CGRect(x: min(d.start.x, d.now.x), y: min(d.start.y, d.now.y),
                           width: abs(d.now.x - d.start.x), height: abs(d.now.y - d.start.y))
            ctx.fill(Path(r), with: .color(Theme.accent.opacity(0.12)))
            ctx.stroke(Path(r), with: .color(Theme.accent.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func diamond(_ ctx: inout GraphicsContext, _ p: CGPoint, size: CGFloat, on: Bool, tint: Color) {
        let h = size / 2
        var path = Path()
        path.move(to: CGPoint(x: p.x, y: p.y - h))
        path.addLine(to: CGPoint(x: p.x + h, y: p.y))
        path.addLine(to: CGPoint(x: p.x, y: p.y + h))
        path.addLine(to: CGPoint(x: p.x - h, y: p.y))
        path.closeSubpath()
        ctx.fill(path, with: .color(on ? Theme.accent : tint))
        ctx.stroke(path, with: .color(.black.opacity(0.75)), lineWidth: 1)
    }

    private func label(_ ctx: inout GraphicsContext, _ s: String, _ yy: CGFloat, bright: Bool = false) {
        ctx.draw(Text(s).font(.system(size: AnimLook.font - 1, weight: .semibold).monospacedDigit())
                    .foregroundStyle(bright ? Color.white.opacity(0.8) : Theme.muted),
                 at: CGPoint(x: 6, y: yy - 2), anchor: .bottomLeading)
    }

    private func grid(_ ctx: inout GraphicsContext, _ ch: AnimChannel, _ tr: AnimTrack) {
        let g = graph
        if ch.group == .speed {
            var last = -CGFloat.infinity
            for v in [15.0, 8, 4, 2, 1, 0.5, 0.25, 0.1, 0.05] {
                let yy = y(v, ch, tr)
                guard yy >= g.minY - 1, yy <= g.maxY + 1, yy - last >= TimelineRows.fixed(14) || v == 1 else { continue }
                last = yy
                ctx.fill(Path(CGRect(x: 0, y: yy, width: width, height: 1)),
                         with: .color(.white.opacity(v == 1 ? 0.16 : 0.06)))
                label(&ctx, v < 1 ? String(format: "%.2gx", v) : String(format: "%.0fx", v), yy, bright: v == 1)
            }
            return
        }
        let r = range(ch, tr)
        for f in [0.0, 0.5, 1.0] {
            let v = r.lowerBound + (r.upperBound - r.lowerBound) * f
            let yy = g.maxY - CGFloat(f) * g.height
            ctx.fill(Path(CGRect(x: 0, y: yy, width: width, height: 1)), with: .color(.white.opacity(0.06)))
            label(&ctx, ch.text(v), yy)
        }
        // zero, where it is in view (a position or a turn back to the middle)
        if r.contains(0) && r.lowerBound < 0 && ch.group != .scale && ch.group != .opacity {
            let yy = y(0, ch, tr)
            ctx.fill(Path(CGRect(x: 0, y: yy, width: width, height: 1)), with: .color(.white.opacity(0.12)))
        }
    }

    private func curve(_ ctx: inout GraphicsContext, _ ch: AnimChannel, _ tr: AnimTrack, main: Bool) {
        let step = Double(2 / px)
        let pts = tr.samples(ch, from: time(-4), to: time(width + 4), step: step)
        guard let first = pts.first, let last = pts.last else { return }
        var path = Path()
        // before and after the item nothing changes: a faint flat line
        let tint = AnimLook.color(ch)
        let y0 = y(first.v, ch, tr), y1 = y(last.v, ch, tr)
        var held = Path()
        held.move(to: CGPoint(x: max(-4, min(x(tr.start), width)), y: y0))
        held.addLine(to: CGPoint(x: -4, y: y0))
        held.move(to: CGPoint(x: min(width + 4, max(x(tr.end), 0)), y: y1))
        held.addLine(to: CGPoint(x: width + 4, y: y1))
        ctx.stroke(held, with: .color(tint.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        for (k, p) in pts.enumerated() {
            let q = CGPoint(x: x(p.t), y: y(p.v, ch, tr))
            if k == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        ctx.stroke(path, with: .color(tint.opacity(main ? 1 : 0.75)), lineWidth: main ? 2 : 1.5)
    }

    /// Speed points' timeline time: while they are dragged, where they were (the clip only gets its new length when
    /// the mouse lets go).
    private func frozenTime(_ u: Double, _ tr: AnimTrack) -> Double {
        if let d = drag, let s = d.track.speed { return s.time(u) }
        return tr.speed?.time(u) ?? tr.start
    }

    private func speedCurve(_ ctx: inout GraphicsContext, _ tr: AnimTrack) {
        guard let s = tr.speed else { return }
        let ch = AnimChannel.speed
        let n = max(16, min(1200, Int((x(tr.end) - x(tr.start)) / 2)))
        var prev: CGPoint?
        var prevV = 1.0
        for k in 0...n {
            let u = Double(k) / Double(n)
            let v = s.value(at: u)
            let p = CGPoint(x: x(frozenTime(u, tr)), y: y(v, ch, tr))
            if let a = prev, (a.x < width + 4 || p.x < width + 4), (a.x > -4 || p.x > -4) {
                var seg = Path()
                seg.move(to: a)
                seg.addLine(to: p)
                ctx.stroke(seg, with: .color(AnimLook.speedColor((v + prevV) / 2)), lineWidth: 2)
            }
            prev = p
            prevV = v
        }
    }

    // MARK: Finding what is under the mouse

    enum Hit {
        case key(UUID, AnimChannel?)
        case speed(Int)
    }

    private func hit(_ p: CGPoint, _ tr: AnimTrack, _ shown: [AnimChannel]) -> Hit? {
        let r: CGFloat = 7
        var best: (Hit, CGFloat)?
        func consider(_ h: Hit, _ q: CGPoint) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if abs(q.x - p.x) <= r, abs(q.y - p.y) <= r, d < (best?.1 ?? .infinity) { best = (h, d) }
        }
        for k in tr.keys {
            consider(.key(k.id, nil), CGPoint(x: x(k.time), y: kH / 2))
            for ch in shown where ch.group != .speed {
                consider(.key(k.id, ch), CGPoint(x: x(k.time), y: y(ch.shown(k.look), ch, tr)))
            }
        }
        if shown.contains(where: { $0.group == .speed }), let s = tr.speed {
            for (i, pt) in s.points.enumerated() {
                consider(.speed(i), CGPoint(x: x(s.time(pt.t)), y: y(pt.v, AnimChannel.speed, tr)))
            }
        }
        return best?.0
    }

    /// A shown curve passes close to p (a double click there adds a keyframe or a speed point).
    private func onCurve(_ p: CGPoint, _ tr: AnimTrack, _ shown: [AnimChannel]) -> AnimChannel? {
        let t = time(p.x)
        guard t >= tr.start, t <= tr.end else { return nil }
        return shown.first { ch in abs(y(tr.value(ch, at: t), ch, tr) - p.y) < 8 }
    }

    // MARK: Mouse

    private func mouse(_ tr: AnimTrack, _ shown: [AnimChannel]) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if var d = drag {
                    d.now = v.location
                    d.snapDX = snapped(d)
                    drag = d
                    return
                }
                guard hypot(v.translation.width, v.translation.height) > 3 else { return }
                begin(v.startLocation, v.location, tr, shown)
            }
            .onEnded { v in
                if drag != nil { finish(tr) } else { click(v.startLocation, tr, shown) }
            }
    }

    private func ranges(_ tr: AnimTrack, _ shown: [AnimChannel]) -> [String: ClosedRange<Double>] {
        var out: [String: ClosedRange<Double>] = [:]
        for ch in shown where ch.group != .speed { out[ch.id] = Self.range(ch, tr, zoom: ui.valueZoom) }
        out[AnimChannel.speed.id] = Self.speedSpan(tr, zoom: ui.valueZoom)
        return out
    }

    private func begin(_ start: CGPoint, _ now: CGPoint, _ tr: AnimTrack, _ shown: [AnimChannel]) {
        let mods = Device.mac ? MacKeys.held : ui.mods   // the keys down right now (block 27)
        model.pause()
        let kind: Drag.Kind
        switch hit(start, tr, shown) {
        case .key(let id, let ch)?:
            // a keyframe that isn't picked yet: it alone (Shift or Cmd: with the others)
            if !ui.keys.contains(id) {
                ui.keys = mods.contains(.shift) || mods.contains(.command) ? ui.keys.union([id]) : [id]
                ui.speedPoints = []
            }
            kind = .keys(ui.keys, ch)
        case .speed(let i)?:
            if !ui.speedPoints.contains(i) {
                ui.speedPoints = mods.contains(.shift) || mods.contains(.command) ? ui.speedPoints.union([i]) : [i]
                ui.keys = []
            }
            kind = .speed(ui.speedPoints)
        case nil:
            kind = .box(add: mods.contains(.shift) || mods.contains(.command))
        }
        var anchor: Double?
        if case .key(let id, _)? = hit(start, tr, shown) { anchor = tr.keys.first { $0.id == id }?.time }
        drag = Drag(kind: kind, start: start, now: now, lock: mods.contains(.shift), ranges: ranges(tr, shown), track: tr,
                    anchor: anchor)
    }

    /// Block 28: keyframes dragged sideways snap to the playhead, to the cuts between clips and (block 31) to the beat (the grabbed
    /// keyframe lands on them, a lime line shows it). View > Snapping (N) off or ⌘ held: free. nil: no snap.
    private func snapped(_ d: Drag) -> CGFloat? {
        guard case .keys = d.kind, let a = d.anchor, !d.lock, !MacKeys.held.contains(.shift) else {
            model.showSnap(nil)
            return nil
        }
        let reach = model.snapReach
        let t = a + Double((d.now.x - d.start.x) / px)
        var edges = [model.currentTime]
        let starts = model.project.clipStarts
        for (i, c) in model.project.clips.enumerated() { edges.append(starts[i]); edges.append(starts[i] + c.duration) }
        // block 31: the project's BPM grid (or the music's beats) as well
        if let g = model.project.tempo, g.on { edges.append(g.nearest(t)) } else { edges += model.beatTimes() }
        guard let e = edges.min(by: { abs($0 - t) < abs($1 - t) }), abs(e - t) < reach else {
            model.showSnap(nil)
            return nil
        }
        model.showSnap(e)
        return CGFloat(e - a) * px
    }

    /// The drag's movement: timeline seconds and shown units (or the speed scale's 0...1), Shift keeping one.
    private func moved(_ d: Drag) -> (dx: CGFloat, dy: CGFloat) {
        var dx = d.now.x - d.start.x, dy = d.now.y - d.start.y
        if d.lock || MacKeys.held.contains(.shift) { if abs(dx) >= abs(dy) { dy = 0 } else { dx = 0 } }
        if let s = d.snapDX { dx = s }
        return (dx, dy)
    }

    /// The project as the drag would leave it, drawn while the mouse is down (nothing is saved yet).
    private func draftTrack(_ base: AnimTrack?) -> AnimTrack? {
        guard let d = drag, let target = model.animTarget, base != nil else { return nil }
        let m = moved(d)
        var p = model.project
        switch d.kind {
        case .keys(let ids, let ch):
            p.animMove(target, keys: ids, by: Double(m.dx / px), channel: ch,
                       dv: ch.map { -Double(m.dy) * perPoint($0, d.ranges[$0.id] ?? 0...1) } ?? 0)
        case .speed(let sel):
            guard let s = d.track.speed, case .clip(let id) = target,
                  let i = p.clips.firstIndex(where: { $0.id == id }) else { return nil }
            p.clips[i].speedCurve = speedMoved(s, sel, d, m)
        case .box:
            return nil
        }
        return AnimTrack(project: p, target: target)
    }

    private func speedMoved(_ s: AnimTrack.Speed, _ sel: Set<Int>, _ d: Drag, _ m: (dx: CGFloat, dy: CGFloat)) -> [SpeedPoint] {
        let du = s.along(time(d.start.x + m.dx)) - s.along(time(d.start.x))
        let span = d.ranges[AnimChannel.speed.id] ?? 0...1
        return AnimSpeed.moved(s.points, sel, du: du,
                               dy: Double(m.dy / max(graph.height, 1)) * (span.upperBound - span.lowerBound))
    }

    private func finish(_ tr: AnimTrack) {
        guard let d = drag else { return }
        let m = moved(d)
        drag = nil
        model.showSnap(nil)
        switch d.kind {
        case .keys(let ids, let ch):
            let dv = ch.map { -Double(m.dy) * perPoint($0, d.ranges[$0.id] ?? 0...1) } ?? 0
            model.animMoveKeys(ids, by: Double(m.dx / px), channel: ch, dv: dv)
        case .speed(let sel):
            guard let s = d.track.speed else { return }
            model.animSetSpeed(speedMoved(s, sel, d, m))
        case .box(let add):
            let r = CGRect(x: min(d.start.x, d.now.x), y: min(d.start.y, d.now.y),
                           width: abs(d.now.x - d.start.x), height: abs(d.now.y - d.start.y))
            let shown = model.animShown(tr)
            var keys: Set<UUID> = add ? ui.keys : []
            for k in tr.keys {
                if r.contains(CGPoint(x: x(k.time), y: kH / 2)) { keys.insert(k.id); continue }
                for ch in shown where ch.group != .speed {
                    if r.contains(CGPoint(x: x(k.time), y: y(ch.shown(k.look), ch, tr))) { keys.insert(k.id) }
                }
            }
            var pts: Set<Int> = add ? ui.speedPoints : []
            if shown.contains(where: { $0.group == .speed }), let s = tr.speed {
                for (i, pt) in s.points.enumerated()
                where r.contains(CGPoint(x: x(s.time(pt.t)), y: y(pt.v, AnimChannel.speed, tr))) { pts.insert(i) }
            }
            ui.keys = keys
            ui.speedPoints = keys.isEmpty ? pts : []
        }
    }

    private func click(_ p: CGPoint, _ tr: AnimTrack, _ shown: [AnimChannel]) {
        let mods = Device.mac ? MacKeys.held : ui.mods   // the keys down right now (block 27)
        let now = Date()
        var double = false
        if let last = lastClick {
            let near: Bool = hypot(last.p.x - p.x, last.p.y - p.y) < 6
            double = near && now.timeIntervalSince(last.at) < 0.4
        }
        lastClick = double ? nil : (now, p)
        let adding = mods.contains(.shift) || mods.contains(.command)
        switch hit(p, tr, shown) {
        case .key(let id, let ch)?:
            // a double click on a keyframe: type its exact value (the curve's value, or the first value shown)
            if double, !adding, let c = ch ?? shown.first(where: { $0.group != .speed }),
               let k = tr.keys.first(where: { $0.id == id }) {
                ui.keys = [id]
                ui.speedPoints = []
                exactText = TypedSeconds.text(c.shown(k.look)).replacingOccurrences(of: TypedSeconds.separator + "00", with: "")
                exact = (id, c, p)
                return
            }
            if mods.contains(.command) && ui.keys.contains(id) { ui.keys.remove(id) }
            else { ui.keys = adding ? ui.keys.union([id]) : [id] }
            ui.speedPoints = []
            // the playhead goes to the keyframe, so the preview shows it
            if !adding, let k = tr.keys.first(where: { $0.id == id }) { model.pause(); model.scrub(to: k.time) }
        case .speed(let i)?:
            if mods.contains(.command) && ui.speedPoints.contains(i) { ui.speedPoints.remove(i) }
            else { ui.speedPoints = adding ? ui.speedPoints.union([i]) : [i] }
            ui.keys = []
        case nil:
            if double {
                // on a curve (or anywhere when there are no keyframes yet): a new keyframe there; elsewhere the
                // values back to their usual zoom
                let t = time(p.x)
                if let ch = onCurve(p, tr, shown), ch.group == .speed, let s = tr.speed {
                    if let (pts, i) = AnimSpeed.added(s.points, at: s.along(t)) {
                        model.animSetSpeed(pts)
                        ui.speedPoints = [i]
                        ui.keys = []
                    }
                } else if onCurve(p, tr, shown) != nil || (p.y < kH && t >= tr.start && t <= tr.end)
                            || (tr.keys.isEmpty && t >= tr.start && t <= tr.end) {
                    model.animAddKey(at: model.frameTime(t))
                } else {
                    ui.valueZoom = 1
                }
                return
            }
            if !adding { ui.clear() }
            // like the rest of the timeline: a click on an empty spot puts the playhead there
            let t = min(max(time(p.x), 0), model.lastFrameTime)
            model.pause()
            model.scrubFrame(to: t)
        }
    }

    // MARK: Right click

    private func hovered(_ p: CGPoint?, _ mods: UIKeyModifierFlags, _ tr: AnimTrack?, _ shown: [AnimChannel]) {
        ui.mods = mods
        ui.hover = p != nil
        guard let p, let tr else { return }
        // what a right click here would change: the keyframe under the pointer (with the rest picked, when it is
        // one of them), or the part of the curve the pointer is over
        var keys: Set<UUID> = []
        var speed: Int?
        switch hit(p, tr, shown) {
        case .key(let id, _)?: keys = ui.keys.contains(id) ? ui.keys : [id]
        case .speed(let i)?: speed = i
        case nil:
            if let seg = tr.segmentKey(at: time(p.x)) {
                keys = ui.keys.contains(seg.id) ? ui.keys : [seg.id]
            }
        }
        if keys != menuKeys { menuKeys = keys }
        if speed != menuSpeed { menuSpeed = speed }
        let t = model.frameTime(min(max(time(p.x), tr.start), tr.end))
        if abs(t - menuTime) > 0.25 { menuTime = t }
    }

    @ViewBuilder
    private func menu(_ tr: AnimTrack, _ shown: [AnimChannel]) -> some View {
        let keys = menuKeys
        let first = tr.keys.first { keys.contains($0.id) }
        // the last keyframe has no part after it
        let shapeKeys = Set(tr.keys.dropLast().map(\.id)).intersection(keys)
        if !shapeKeys.isEmpty, let first {
            Section(loc("Curve shape")) {
                ForEach(Ease.allCases, id: \.self) { e in
                    Button { model.animSetEase(shapeKeys, e, first.dir) } label: {
                        if first.ease == e { Label(loc(e.title), systemImage: "checkmark") } else { Text(loc(e.title)) }
                    }
                }
            }
            if first.ease != .linear {
                Section(loc("Slow down at")) {
                    ForEach(EaseDir.allCases, id: \.self) { d in
                        Button { model.animSetEase(shapeKeys, first.ease, d) } label: {
                            if first.dir == d { Label(loc(d.title), systemImage: "checkmark") } else { Text(loc(d.title)) }
                        }
                    }
                }
            }
        }
        if let i = menuSpeed, let s = tr.speed, i > 0, i < s.points.count - 1 {
            Button(role: .destructive) {
                model.animSetSpeed(AnimSpeed.deleted(s.points, [i]))
                ui.speedPoints = []
            } label: { Label(loc("Delete point"), systemImage: "trash") }
        }
        Button {
            model.animAddKey(at: menuTime)
        } label: { Label(loc("Add keyframe"), systemImage: "plus") }
        .disabled(tr.keys.contains { abs($0.time - menuTime) < Project.animKeyGap })
        if !keys.isEmpty, menuSpeed == nil, tr.keys.contains(where: { keys.contains($0.id) }) {
            Button(role: .destructive) { model.animDeleteKeys(keys) } label: {
                Label(loc(keys.count > 1 ? "Delete keyframes" : "Delete keyframe"), systemImage: "trash")
            }
        }
    }
}

// MARK: The button on a selected clip

/// Mac: the small curve button on the selected clip that opens or closes the Animation band under it.
struct AnimToggle: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "point.bottomleft.forward.to.point.topright.scurvepath")
                .font(.system(size: TimelineRows.label(9), weight: .bold))
                .foregroundStyle(on ? .black : .white)
                .frame(width: TimelineRows.fixed(20), height: TimelineRows.fixed(18))
                .background(on ? Theme.accent : Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointer(.pointingHand)
        .help(loc(on ? "Hide animation" : "Show animation") + " (\u{2303}V)")
    }
}

// MARK: The header (left of the band, in the track headers)

struct AnimHeader: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var ui: AnimUI
    let height: CGFloat

    var body: some View {
        let tr = model.animTrack
        let live = tr?.animated ?? []
        let shown = tr.map { model.animShown($0) } ?? []
        let rows = max(0, Int((height - AnimLook.keysRow - 6) / AnimLook.channelRow))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "point.bottomleft.forward.to.point.topright.scurvepath")
                    .font(.system(size: TrackHeaders.glyph, weight: .bold))
                Text(loc("Animation")).font(.system(size: TrackHeaders.font, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button { model.animOpen = false } label: {
                    Image(systemName: "xmark").font(.system(size: TrackHeaders.glyph, weight: .bold))
                        .frame(width: TrackHeaders.button, height: TrackHeaders.button)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
                .help(loc("Close") + " (\u{2303}V)")
            }
            .foregroundStyle(.white)
            .padding(.leading, 6)
            .frame(height: AnimLook.keysRow)
            ForEach(Array(live.prefix(live.count > rows ? max(0, rows - 1) : rows)), id: \.id) { ch in
                row(ch, on: shown.contains(ch), tr: tr!)
            }
            if live.count > rows, rows > 0 {
                Text(verbatim: "+\(live.count - rows + 1)")
                    .font(.system(size: AnimLook.font, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .padding(.leading, 8)
                    .frame(height: AnimLook.channelRow)
                    .help(loc("Make the band taller to see every value"))
            }
            Spacer(minLength: 0)
        }
        .frame(height: height, alignment: .top)
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 5))
        .gesture(AnimHover { p, mods in ui.mods = mods; ui.hover = p != nil })
    }

    /// A value: its color, name and what it is at the playhead. Click shows it alone, Shift or Cmd adds it.
    private func row(_ ch: AnimChannel, on: Bool, tr: AnimTrack) -> some View {
        let t = min(max(model.currentTime, tr.start), tr.end)
        let v = tr.value(ch, at: t)
        return HStack(spacing: 5) {
            Circle().fill(AnimLook.color(ch)).frame(width: 7, height: 7).opacity(on ? 1 : 0.45)
            Text(loc(ch.title)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 2)
            Text(verbatim: ch.group == .speed ? Fmt.speed(v) : ch.text(v)).monospacedDigit().lineLimit(1)
                .foregroundStyle(on ? .white : Theme.muted)
        }
        .font(.system(size: AnimLook.font, weight: on ? .bold : .medium))
        .foregroundStyle(on ? .white : Color.white.opacity(0.7))
        .padding(.horizontal, 6)
        .frame(height: AnimLook.channelRow)
        .background(on ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture {
            let ids = model.animShown(tr).map(\.id)
            let mods = Device.mac ? MacKeys.held : ui.mods
            if mods.contains(.shift) || mods.contains(.command) {
                var list = ids
                if let k = list.firstIndex(of: ch.id) { if list.count > 1 { list.remove(at: k) } } else { list.append(ch.id) }
                ui.channels = list
            } else {
                ui.channels = [ch.id]
            }
        }
        .help(loc("Click: show this value. Shift-click: show it with the others."))
    }
}

// MARK: The pointer over the band (where it is and which keys are held)

/// Mac: reports where the pointer is over a view (nil when it leaves) and the keys held, for Shift and Cmd clicks
/// (SwiftUI's own drag and tap don't say which keys are down on iPhone and iPad builds, which the Mac app is).
struct AnimHover: UIGestureRecognizerRepresentable {
    let changed: (CGPoint?, UIKeyModifierFlags) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIHoverGestureRecognizer {
        UIHoverGestureRecognizer()
    }

    func handleUIGestureRecognizerAction(_ g: UIHoverGestureRecognizer, context: Context) {
        switch g.state {
        case .began, .changed: changed(context.converter.localLocation, g.modifierFlags)
        default: changed(nil, g.modifierFlags)
        }
    }
}
