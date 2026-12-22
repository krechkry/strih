import ImageIO
import SwiftUI

/// Timeline: fixed playhead in the middle, the strip scrolls under it.
/// Swipe to scrub, pinch to zoom, tap a clip to select, drag its edges to ripple-trim.
/// Mac (block 19b): like a desktop editor instead. Time 0 sits at the left edge, the playhead moves along the strip
/// and the strip pages on when the playhead runs off the right edge; scrolling only moves the view.
struct TimelineView: View {
    @ObservedObject var model: EditorModel
    /// Mac: redrawn when the timeline zooms (block 28, `EditorModel.pxPerSec`).
    @ObservedObject private var zoom = TimelineZoom.shared
    @State private var scrollPos = ScrollPosition(edge: .leading)
    /// Mac (block 29): the clip something from the workspace is being dragged over.
    @State private var dropClip: UUID?
    @State private var phase: ScrollPhase = .idle
    @State private var offsetX: CGFloat = 0
    @State private var zoomBase: CGFloat = 60
    /// Pinching: the time that stays under the playhead, taken from where the strip really is when the
    /// fingers land (mid-swipe or mid-fling the playhead time can still be catching up).
    @State private var zoomAnchor: Double?
    @State private var reorder: Reorder?
    /// A swipe up that started on the selected clip (which clip, where the finger started).
    @State private var swipeFrom: (id: UUID, start: CGPoint)?
    @State private var screenW: CGFloat = 390
    @State private var paintingPick = false
    /// Picking clips: a held finger sliding across them, on screen (near an edge the strip slides on, iOS 1.5.2 33).
    @State private var pickFinger: CGFloat?
    /// Trimming: where the finger is, how far it moved, and the extra the strip scrolled by itself
    /// (the finger at a screen edge keeps trimming and the strip follows).
    @State private var trimFinger: (id: UUID, leading: Bool, delta: Double, x: CGFloat)?
    @State private var trimAuto: Double = 0
    /// Mac, dragging with the mouse: the time where the drag started (nil when no mouse scrub is going on).
    @State private var mouseFrom: Double?
    /// Mac, zooming with Cmd and the wheel: the spot that stays put (its x in the view and its time).
    @State private var zoomPivot: (x: CGFloat, t: Double)?
    @State private var openedZoom = false
    /// Mac: a drag on the clips' row, what it does and where it was pressed (docs/mac.md "Audit 1.5.2").
    @State private var rowDrag: RowDrag?
    /// Mac: where the pointer is over the clips' row (the blade cuts there).
    @State private var rowPointer = RowPointer()
    /// Mac: the box drawn from an empty spot, in the strip's content (corner pressed, corner under the pointer).
    @State private var box: (from: CGPoint, to: CGPoint)?
    /// Mac: how far the strip can scroll sideways (its content minus the view).
    @State private var maxOffsetX: CGFloat = .infinity

    /// Mac: time 0 at the left edge and a moving playhead (desktop), not the iPhone's playhead in the middle.
    static var desk: Bool { Device.mac }
    /// Mac: the room before time 0, so the first clip doesn't touch the track headers.
    static let deskLead: CGFloat = 14

    private var stripHeight: CGFloat { LaneLayout.strip }
    private let gap: CGFloat = 2

    /// Mac: what a drag on the clips' row does, decided by where it was pressed and with which tool.
    struct RowDrag {
        enum Kind { case move(UUID), lift(UUID), trim(UUID, leading: Bool), roll(UUID), slip, reorder(UUID), box, nothing }
        var kind: Kind
        var press: CGPoint
        var moved: CGSize = .zero
    }

    /// Hold a clip, then slide it: the strip zooms out so the neighbours are in view.
    struct Reorder {
        var id: UUID
        /// What moves: the held clip, or every clip of its closed Stack (neighbours, in order).
        var ids: [UUID]
        var from: Int
        var to: Int
        var savedPx: CGFloat
        var dragX: CGFloat = 0        // finger movement on screen
        var scrolled: CGFloat = 0     // auto-scroll since the drag began
        var fingerX: CGFloat = 0      // finger position on screen
        var scrollX: CGFloat = 0      // programmatic scroll target
    }

    /// While trimming a head, everything left of the cut slides with your finger so the clip's
    /// right side stays put and nothing ever detaches (DaVinci-style ripple trim).
    private var headShift: CGFloat {
        guard let tr = model.trim, tr.leading, !tr.free, let c = model.project.clips.first(where: { $0.id == tr.id }) else { return 0 }
        return CGFloat(tr.startDuration - c.duration) * model.pxPerSec
    }

    /// Clips in the order shown (the dragged one sits at its new slot).
    private var shownClips: [Clip] {
        var cs = model.project.clips
        guard let r = reorder else { return cs }
        let block = cs.filter { r.ids.contains($0.id) }
        guard !block.isEmpty else { return cs }
        cs.removeAll { r.ids.contains($0.id) }
        cs.insert(contentsOf: block, at: min(r.to, cs.count))
        return cs
    }

    /// A clip's slot. iPhone: at least 6 points. Mac: exactly its length (1.4.1 02: zoomed out over a long podcast,
    /// 300 clips of 6 points each were wider than the project, and the clips no longer lined up with their sound).
    private func width(_ c: Clip) -> CGFloat {
        Self.desk ? CGFloat(c.duration) * model.pxPerSec : max(6, CGFloat(c.duration) * model.pxPerSec)
    }

    /// Mac: the stretch of the clips' row (its own x) that is built: the view and a quarter view either side.
    private func rowWindow(_ half: CGFloat) -> (CGFloat, CGFloat) {
        (offsetX - Self.deskLead - half / 2, offsetX - Self.deskLead + half * 2.5)
    }

    /// One entry of the clips' row: a clip, or (Mac) a run of clips far out of view as one empty block.
    struct RowItem: Identifiable {
        enum Kind { case clip(Int), gap(CGFloat) }
        let id: RowID
        let kind: Kind
    }

    enum RowID: Hashable { case clip(UUID), gap(UUID) }

    /// The clips' row as built. iPhone, and on the Mac while the order on screen differs from the project's: every
    /// clip. Mac (1.4.1 02, Krystof 2026-12-13 "zasekaný jak prase"): only the clips in view and half a view either
    /// side, plus the ones being worked on; each run of the others is one empty block exactly as wide. Over a long
    /// project every zoom step and every scroll rebuilt all 300 clips with their menus, gestures and overlays.
    private func rowItems(_ shown: [Clip], xs: [CGFloat], overlaps: [CGFloat], half: CGFloat) -> [RowItem] {
        let all = shown.indices.map { RowItem(id: .clip(shown[$0].id), kind: .clip($0)) }
        guard Self.desk, reorder == nil, shown.count > 12, xs.count == shown.count + 1,
              shown.map(\.id) == model.project.clips.map(\.id) else { return all }
        let (lo, hi) = rowWindow(half)
        var keep = Set<UUID>()
        for id in [model.selectedClipID, model.trim?.id, model.slip?.id, model.roll?.leftID, model.roll?.rightID,
                   dropClip, model.quickMenuClipID] { if let id { keep.insert(id) } }
        keep.formUnion(model.moreClipIDs)
        if let sid = model.selectedStackID, let st = model.project.stacks.first(where: { $0.id == sid }) {
            keep.formUnion(st.clipIDs)
        }
        func ov(_ k: Int) -> CGFloat { k < overlaps.count ? max(0, overlaps[k]) : 0 }
        var out: [RowItem] = []
        out.reserveCapacity(64)
        var runStart: Int?
        func closeRun(before k: Int) {
            guard let a = runStart else { return }
            // from where clip a's frame starts to where clip k-1's ends (see the row's layout: each clip's frame is
            // its slot minus the gap, pulled left by its overlap)
            let w = xs[k] + ov(k) - gap - (xs[a] + ov(a))
            out.append(RowItem(id: .gap(shown[a].id), kind: .gap(w)))
            runStart = nil
        }
        for k in shown.indices {
            // a clip this narrow is drawn by `ClipStubs` (one drawing for all of them), unless it is being worked on
            let near = xs[k + 1] >= lo && xs[k] <= hi && xs[k + 1] - xs[k] >= ClipStubs.narrow
            if near || keep.contains(shown[k].id) {
                closeRun(before: k)
                out.append(all[k])
            } else if runStart == nil {
                runStart = k
            }
        }
        closeRun(before: shown.count)
        return out
    }

    /// Left edge of slot k when `clips` are laid out in a row (overlapping where a transition blends them).
    private func slotX(_ clips: [Clip], _ k: Int) -> CGFloat {
        let xs = slotXs(clips)
        return xs[max(0, min(k, xs.count - 1))]
    }

    /// The left edge of every slot at once (and the end of the last clip as the extra last entry). Worked out
    /// once per frame: asking `slotX` for each cut walked all the clips before it every time, and with a hundred
    /// cuts on screen (zoomed in) that ran on every playback tick and made the timeline lag (1.4.1).
    private func slotXs(_ clips: [Clip]) -> [CGFloat] {
        let ov = overlapsPx(clips)
        var xs: [CGFloat] = [0]
        xs.reserveCapacity(clips.count + 1)
        var x: CGFloat = 0
        for j in clips.indices {
            // a clip's slot is exactly its duration (the gap is drawn inside the tile), so x matches time
            x += width(clips[j])
            if j + 1 < ov.count, ov[j + 1] > 0 { x -= ov[j + 1] }
            xs.append(x)
        }
        return xs
    }

    /// The part of the clip row (in its own points) that is on screen, with a screen's half to spare either side:
    /// cut buttons and transition marks outside it are not built at all.
    private func visibleRow(half: CGFloat, shift: CGFloat) -> ClosedRange<CGFloat> {
        let lo = offsetX - shift - 2 * half - 40
        return lo...(lo + 4 * half + 80)
    }

    /// How far each clip slides over the one before it (transitions), in points. None while reordering or
    /// picking: then clips sit side by side.
    private func overlapsPx(_ clips: [Clip]) -> [CGFloat] {
        guard reorder == nil, model.pick == nil, clips.map(\.id) == model.project.clips.map(\.id) else {
            return Array(repeating: 0, count: clips.count)
        }
        return clips.indices.map { CGFloat(model.project.overlap($0)) * model.pxPerSec }
    }

    /// Which clips are on screen or near it (a screen and a half either side of the playhead): only those draw
    /// filmstrip frames. With every clip drawing (and asking for) its frames on every playback tick, a project
    /// with 50 clips stuttered. nil: draw them all (the order on screen differs from the project's).
    /// Mac workspace: the color given to this clip's media file, as a thin bar on top of the clip.
    @ViewBuilder
    private func mediaColorBar(_ clip: Clip, inset: CGFloat) -> some View {
        if let c = model.project.mediaBin?.color(of: clip.mediaFile) {
            RoundedRectangle(cornerRadius: 2).fill(c.color)
                .frame(height: 4)
                .padding(.leading, 4).padding(.trailing, inset + 4).padding(.top, 2)
                .allowsHitTesting(false)
        }
    }

    /// Mac (block 28): which clips are in view (a quarter view more on each side): only those carry the right-click
    /// menu and the drop target. nil: all of them (the order on screen differs from the project's).
    private func clipsInView(_ shown: [Clip], half: CGFloat) -> [Bool]? {
        let clips = model.project.clips
        guard shown.count == clips.count, zip(shown, clips).allSatisfy({ $0.id == $1.id }) else { return nil }
        let starts = model.project.clipStarts
        let px = max(model.pxPerSec, 0.001), screen = half * 2
        let a = Double((offsetX - Self.deskLead - screen / 4) / px), b = Double((offsetX - Self.deskLead + screen * 1.25) / px)
        return clips.indices.map { k in starts[k] + clips[k].duration >= a && starts[k] <= b }
    }

    private func clipsOnScreen(_ shown: [Clip], half: CGFloat) -> [Bool]? {
        let clips = model.project.clips
        guard shown.count == clips.count, zip(shown, clips).allSatisfy({ $0.id == $1.id }) else { return nil }
        let starts = model.project.clipStarts
        let reach = Double(half * 3 / max(model.pxPerSec, 0.001))
        // Mac: around the middle of what is in view (the playhead can be anywhere, or off screen)
        let t = Self.desk ? Double((offsetX + half - Self.deskLead) / max(model.pxPerSec, 0.001))
            : (zoomAnchor ?? model.currentTime)
        return clips.indices.map { k in
            let s = starts[k]
            return s + clips[k].duration >= t - reach && s <= t + reach
        }
    }

    var body: some View {
        let _ = ZoomBench.count("timeline")
        GeometryReader { geo in
            let half = geo.size.width / 2
            // where time 0 is in the strip: half the view in (iPhone, the playhead in the middle), or just in (Mac)
            let lead = Self.desk ? Self.deskLead : half
            let shift = headShift
            let shown = shownClips
            let xs = slotXs(shown)
            let vis = visibleRow(half: half, shift: shift)
            ZStack(alignment: .top) {
                // Project BPM: beats and bars as faint lines behind the lanes (a lime notch per bar in the ruler)
                if let g = model.project.tempo, g.on {
                    TempoGridView(tempo: g, offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width,
                                  half: lead, end: max(model.duration, model.project.contentEnd),
                                  top: Self.desk ? LaneLayout.top : 20, notches: !Self.desk)
                        .allowsHitTesting(false)
                }
                if Self.desk {
                    // Mac: the captions' band behind their rows, with a line under it
                    captionBand(geo.size.height)
                } else {
                    RulerView(offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width, half: lead)
                        .frame(height: 20)
                        .allowsHitTesting(false)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: LaneLayout.gap) {
                    let lanes = LaneLayout(model.project, pro: UIMode.isPro, liveTake: model.voiceover?.recording == true, newCaption: model.captionGhostLane,
                                         anim: model.animBandHeight)
                    // desktop order, top to bottom: captions, layers (texts, pictures, videos), clips, sound.
                    // While clips are reordered the other lanes only fade, so the strip stays where it is.
                    if !model.project.captionTracks.isEmpty {
                        // one lane per caption track (a second language, a second style…)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(model.project.captionTracks.indices), id: \.self) { k in
                                let key = TrackKey.captions(k + 1)
                                CaptionLane(model: model, track: k, layersHeight: lanes.captionToLayers(k))
                                    .frame(height: CaptionLane.height, alignment: .top)
                                    // track headers: a hidden track fades, a locked one only says it's locked
                                    .opacity(model.project.trackState(key).isHidden ? 0.35 : 1)
                                    .allowsHitTesting(!model.trackLocked(key))
                                    .overlay { LockedRowCatcher(model: model, key: key) }
                                    .zIndex(model.captionsSelected && model.project.activeCaption == k ? 1 : 0)
                            }
                            // picking where captions go: the new track, where it will be
                            if model.captionGhostLane, let r = model.captionTrackPickRange {
                                CaptionPickMark(range: r, px: model.pxPerSec, label: loc("New track"))
                                    .frame(height: CaptionLane.height, alignment: .topLeading)
                            }
                        }
                        // picking a subject: the lanes above the strip fold away, the strip moves up
                        .frame(height: model.trackPick ? 0 : lanes.captions, alignment: .top)
                        .clipped()
                        // Mac: the captions' own band, apart from the video rows
                        .padding(.bottom, model.trackPick ? 0 : LaneLayout.captionGap - LaneLayout.gap)
                        .helperAnchor(HelperAnchor.editorCaptions)
                        .opacity(reorder == nil ? (model.trackPick ? 0 : 1) : 0)
                        .allowsHitTesting(reorder == nil && !model.trackPick)
                    }
                    // texts, pictures and videos share one stack of rows: the higher row is drawn on top,
                    // the lowest sits right above the clips
                    lane(model.trackPick ? 0 : lanes.layers, empty: model.project.overlays.isEmpty, alignment: .bottom) {
                        OverlayLane(model: model)
                            // the Helper points at the texts and pictures themselves (an empty row isn't marked)
                            .helperAnchor(HelperAnchor.editorLayers)
                    }
                    .clipped()
                    .opacity(reorder == nil ? (model.mergePick == nil && !model.trackPick ? 1 : (model.trackPick ? 0 : 0.3)) : 0)
                    .allowsHitTesting(reorder == nil && !model.trackPick)
                    let overlaps = overlapsPx(shown)
                    let onScreen = clipsOnScreen(shown, half: half)
                    let inView = Self.desk ? clipsInView(shown, half: half) : nil
                    HStack(spacing: gap) {
                        ForEach(rowItems(shown, xs: xs, overlaps: overlaps, half: half)) { item in
                          if case .gap(let gw) = item.kind {
                            // Mac: clips far out of view are one empty block (1.4.1 02)
                            Color.clear.frame(width: max(0, gw), height: stripHeight)
                          } else if case .clip(let k) = item.kind {
                            let clip = shown[k]
                            if clip.isGap {
                                GapTile(width: width(clip) - gap, height: stripHeight, selected: model.selectedGapID == clip.id)
                                    .onTapGesture { if model.pick == nil && !model.trackPick { model.macClick(clip.id) } }
                                    .macMenu { GapContextMenu(model: model, id: clip.id) }
                                    .padding(.trailing, 0)
                            } else {
                            let dragged = reorder?.ids.contains(clip.id) == true
                            let slipping = model.slip?.id == clip.id
                            let edges = stackEdges(clip.id)
                            ClipTile(clip: clip,
                                     pxPerSec: model.pxPerSec,
                                     height: stripHeight,
                                     inset: gap,
                                     selected: (clip.id == model.selectedClipID || edges != nil) && reorder == nil && model.slip == nil
                                         && model.pick == nil && !model.trackPick,   // picking a subject: plain clips, no handles
                                     trim: model.trim?.id == clip.id ? model.trim : nil,
                                     lifted: dragged,
                                     lead: edges?.lead ?? true,
                                     trail: edges?.trail ?? true,
                                     onTap: {
                                         if model.trackPick { return }
                                         // picking cuts for a transition: the cuts are clicked, not the clips
                                         if let pk = model.pick { if pk.kind != .cut { model.togglePick(clip.id) }; return }
                                         // Mac: Cmd-click adds a clip to the selection, Shift-click all up to it (block 27)
                                         clipClicked(clip.id)
                                     },
                                     onKeyframe: { kf in model.jump(toKeyframe: kf, in: clip.id) },
                                     onTrim: { leading, phase, delta, x in trim(clip.id, leading, phase, delta, x) },
                                     rollLead: k > 0, rollTrail: k < shown.count - 1,
                                     rollEdge: rollEdge(clip.id),
                                     rollAtLimit: model.roll?.atLimit == true,
                                     rollDelta: model.roll?.delta ?? 0,
                                     onRoll: { leading, phase, delta, x in roll(clip.id, leading, phase, delta, x) },
                                     onReorder: { phase, x, fx in reorderEvent(clip.id, phase, x, fx) },
                                     // Mac: only the clips in view (and a quarter view around): frames further out
                                     // were drawn again on every zoom step for nothing (block 28)
                                     showFrames: (Self.desk ? inView : onScreen).map { k < $0.count && $0[k] } ?? true,
                                     color: Device.mac ? model.project.color(ofClip: clip) : nil)
                                .equatable()
                                // Mac: right click (block 29), and effects, filters, transitions and media dragged from
                                // the workspace. Only on the clips in view: on every clip they made zooming stutter (block 28)
                                .modifier(ClipMenuAndDrop(live: inView.map { k < $0.count && $0[k] } ?? true, model: model, id: clip.id,
                                                          width: width(clip), dropClip: $dropClip))
                                .overlay { if dropClip == clip.id { DropMark(inset: gap) } }
                                .overlay {
                                    if let pk = model.pick, pk.kind.picksClips {
                                        // picking cuts: every clip only steps back, the cuts carry the marks
                                        if pk.kind == .cut { PickMark(source: false, picked: false, plain: true) }
                                        else { PickMark(source: pk.source == clip.id, picked: pk.picked.contains(clip.id)) }
                                    }
                                }
                                .overlay(alignment: .top) { mediaColorBar(clip, inset: gap) }
                                .overlay {
                                    // Mac: one of more selected clips (Cmd or Shift-click)
                                    if model.moreClipIDs.contains(clip.id) && model.pick == nil {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: 3)
                                            .padding(.trailing, gap)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    // a Stack: several clips in one
                                    if clip.stack != nil && width(clip) > 30 {
                                        Image(systemName: "square.stack.3d.up.fill").font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.black)
                                            .padding(4).background(Theme.accent, in: RoundedRectangle(cornerRadius: 4))
                                            .padding(5)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) { animToggle(clip) }
                                .background(alignment: .leading) { if slipping { SlipStrip(clip: clip, pxPerSec: model.pxPerSec, height: stripHeight) } }
                                .overlay {
                                    if slipping {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(model.slip?.atLimit == true ? Color.red : Theme.accent, lineWidth: 3)
                                            .padding(.trailing, gap)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .offset(x: dragged ? draggedOffset(shown) : 0)
                                .zIndex(dragged || slipping ? 3 : (clip.id == model.selectedClipID || edges != nil ? 1 : 0))
                                .opacity(reorder != nil && !dragged ? 0.6 : (model.slip != nil && !slipping ? 0.35 : 1))
                                // a transition: this clip slides over the end of the one before
                                .padding(.leading, k < overlaps.count && overlaps[k] > 0 ? -overlaps[k] : 0)
                            }
                          }
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        // Mac (1.4.1 02): clips too narrow for a tile (zoomed far out), all in one drawing
                        if Self.desk, reorder == nil, shown.count > 12, shown.map(\.id) == model.project.clips.map(\.id) {
                            let (lo, hi) = rowWindow(half)
                            ClipStubs(clips: shown, xs: xs, window: max(0, lo)...max(max(0, lo) + 1, hi), height: stripHeight,
                                      gap: gap, colors: shown.map { model.project.color(ofClip: $0) },
                                      selected: model.selectedClipID, more: model.moreClipIDs) { id in
                                if model.trackPick { return }
                                if let pk = model.pick { if pk.kind != .cut { model.togglePick(id) }; return }
                                clipClicked(id)
                            }
                        }
                    }
                    .opacity(model.mergePick == nil ? 1 : 0.3)   // merging caption lines: the rest of the timeline steps back
                    .gesture(SwipeUp(enabled: !Self.desk, changed: swipeUp))
                    // the Helper outlines the clips themselves ("tap a clip"), not the whole timeline
                    .helperAnchor(HelperAnchor.editorClips)
                    .overlay(alignment: .leading) {
                        // transitions: a diagonal across the overlap, tap it to change the transition
                        if reorder == nil && model.pick == nil && shown.count > 1 && shown.map(\.id) == model.project.clips.map(\.id) {
                            ZStack(alignment: .leading) {
                                ForEach(1..<shown.count, id: \.self) { k in
                                    // the whole transition: over the clip before's handle, the overlap, and this
                                    // clip's handle (centered on the cut where the clips have footage past it);
                                    // only near the screen (1.4.1)
                                    if vis.contains(xs[k]) {
                                    let sh = model.project.cutShape(k)
                                    let span = CGFloat(sh.head + sh.shrink + sh.tail) * model.pxPerSec
                                    if k < overlaps.count, span > 0.5, !shown[k].isGap, !shown[k - 1].isGap {
                                        let busy = model.edgeEditing || shown[k].id == model.selectedClipID
                                            || shown[k - 1].id == model.selectedClipID
                                        TransitionMark(selected: model.transitionCut == k - 1)
                                            .frame(width: max(span, 8), height: stripHeight)
                                            .contentShape(Rectangle())
                                            .macPointer(.pointingHand)
                                            .onTapGesture { model.openTransition(cut: k - 1) }
                                            .macMenu { TransitionContextMenu(model: model, cut: k - 1) }
                                            .allowsHitTesting(!busy && UIMode.isPro)   // Basic has no transitions
                                            .offset(x: xs[k] - CGFloat(sh.head) * model.pxPerSec)
                                    }
                                    }
                                }
                            }
                        }
                    }
                    .overlay(alignment: .leading) {
                        // picking a property that Stacks take too (iOS 1.5 24): the frames show, with a pick chip
                        if (model.pick == nil || model.pick?.kind.picksStacks == true) && model.slip == nil { stackFrames(shown, xs) }
                    }
                    .overlay(alignment: .topLeading) {
                        // Mac (block 28): a video layer pulled down into V1 goes in at this cut
                        if let id = model.mainDropID, let o = model.project.overlays.first(where: { $0.id == id }) {
                            let k = model.project.mainCut(near: o.start)
                            RoundedRectangle(cornerRadius: 2).fill(Theme.accent)
                                .frame(width: 5, height: stripHeight + 8)
                                .shadow(color: .black.opacity(0.6), radius: 3)
                                .offset(x: xs[min(k, xs.count - 1)] - 2.5, y: -4)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .leading) { cutButtons(shown, xs, visible: vis) }
                    .overlay(alignment: .leading) { cutPickMarks(shown, xs, visible: vis) }
                    .modifier(RowMouse(on: Self.desk, drag: { phase, press, moved, x in rowDragged(phase, press, moved, x) },
                                       hover: { x in rowHover(x, xs) }))
                    .animation(reorder == nil ? nil : .easeOut(duration: 0.18), value: reorder?.to)
                    .paintSelect(enabled: model.pick?.kind.picksClips == true, ids: shown.map(\.id),
                                 selection: Binding(get: { model.pick?.picked ?? [] }, set: { model.setPicked($0) }),
                                 painting: $paintingPick, axis: .horizontal,
                                 scrollX: offsetX, finger: $pickFinger, onHoldEnd: { model.mutePickTaps() },
                                 canSelect: { id in model.pick.map { $0.kind.picksClips && $0.source != id } ?? false }) { pt in
                        // picking cuts: the cut nearest to x (as the clip after it, which carries the transition)
                        if model.pick?.kind == .cut, shown.count > 1 {
                            var best = 1
                            for k in 1..<shown.count where abs(xs[k] - pt.x) < abs(xs[best] - pt.x) { best = k }
                            return best
                        }
                        // which clip is under x
                        var x: CGFloat = 0
                        for (k, c) in shown.enumerated() {
                            let w = width(c)
                            if pt.x < x + w { return k }
                            x += w
                        }
                        return shown.isEmpty ? nil : shown.count - 1
                    }
                    // track headers: the clips' row (V1) hidden fades, locked takes no clicks or drags
                    .opacity(model.project.mainHidden ? 0.35 : 1)
                    .allowsHitTesting(!model.trackLocked(TrackKey.main))
                    .overlay { LockedRowCatcher(model: model, key: TrackKey.main) }
                    if lanes.anim > 0 { animRow(lanes.anim, x0: max(0, lead + shift)) }
                    if lanes.linked > 0 {
                        // Mac (block 28): the videos' own sound, linked to them
                        LinkedSoundLane(model: model, visible: Self.inView(offsetX: offsetX, width: screenW, lead: lead + shift,
                                                                           px: model.pxPerSec))
                            .frame(height: lanes.linked, alignment: .top)
                            .opacity(reorder == nil ? (model.mergePick == nil && !model.trackPick ? 1 : 0.3) : 0)
                            .allowsHitTesting(reorder == nil && !model.trackPick && model.pick == nil)
                    }
                    lane(lanes.music, empty: model.project.audio.isEmpty && model.voiceover?.recording != true) {
                        AudioLane(model: model)
                            .helperAnchor(HelperAnchor.editorSounds)
                    }
                    .opacity(reorder == nil ? (model.mergePick == nil && !model.trackPick ? 1 : 0.3) : 0)
                    .allowsHitTesting(reorder == nil && !model.trackPick)
                    }
                    .modifier(RowOffset(scroll: model.rowScroll, limit: rowLimit(geo.size.height)))
                    .overlay(alignment: .topLeading) {
                        // the edge a dragged block snapped to
                        if let t = model.snapTime {
                            // a head being trimmed: the strip slides by `shift`, the line goes on the edge as drawn
                            let x: CGFloat = CGFloat(t) * model.pxPerSec - shift
                            SnapLine()
                                .frame(width: 14)
                                .offset(x: x - 7)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.leading, max(0, lead + shift))
                    // the + after the last clip sits inside the trailing room, so the strip stops with the
                    // playhead on the end of the last clip instead of scrolling past it
                    .padding(.trailing, half)
                    .padding(.top, LaneLayout.top)
                    .frame(height: geo.size.height, alignment: .top)
                    .contentShape(Rectangle())
                    .macMenu { TimelineContextMenu(model: model) }   // Mac: right click on an empty spot (block 29)
                    .dropDestination(for: String.self) { items, p in
                        model.macDrop(items, at: Self.mouseTime(atContentX: p.x, lead: lead + shift, pxPerSec: model.pxPerSec,
                                                                duration: model.duration))
                    }
                    .onTapGesture(coordinateSpace: .local) { p in
                        if model.trackPick { return }
                        // Mac: a click on the ruler or an empty spot also puts the playhead there, like other
                        // editors (the strip slides so that spot comes under the playhead). The ruler keeps the selection.
                        // Mac: only the ruler moves the playhead, an empty spot lets go of the selection
                        if Device.mac && mouseScrubFree && p.y < LaneLayout.top {
                            model.pause()
                            model.scrubFrame(to: Self.mouseTime(atContentX: p.x, lead: lead + shift, pxPerSec: model.pxPerSec,
                                                                duration: model.lastFrameTime))
                            return
                        }
                        if model.selectedGapID != nil { model.selectedGapID = nil }
                        // a tap on an empty spot lets go of whatever is selected, a Stack too
                        model.selectedClipID = nil; model.selectedOverlayID = nil; model.selectedAudioID = nil
                        model.selectedStackID = nil
                        if model.mergePick != nil { model.mergePick = nil } else { model.captionsSelected = false }
                        // a lane drag whose block went away mid-touch (a caption's trim edge disappearing as the
                        // captions let go) never ended and kept the timeline from scrolling: a tap here ends it
                        if model.laneFinger != nil { model.laneDragEnded() }
                        // the same for a clip move that lost its finger
                        if let r = reorder { reorderEvent(r.id, .ended, 0, 0) }
                    }
                    // slipping: a finger anywhere on the timeline slides the footage (not just on the clip itself)
                    .highPriorityGesture(slipGesture, including: model.slip != nil ? .all : .subviews)
                }
                .scrollPosition($scrollPos)
                // Mac (block 28): the strip never scrolls by itself, `WheelScrub` takes every scroll (Shift + wheel
                // would otherwise slide it sideways, macOS turns that into a sideways scroll)
                .scrollDisabled(Self.desk || model.edgeEditing || reorder != nil || paintingPick || zoomAnchor != nil || model.laneFinger != nil
                                || model.slip != nil)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in
                    offsetX = x
                    // Mac: scrolling only moves the view, the playhead stays at its time
                    if !Self.desk && reorder == nil && zoomAnchor == nil && (phase == .interacting || phase == .decelerating) {
                        model.scrubFrame(to: Double(max(0, x) / model.pxPerSec))
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.width - $0.containerSize.width }) { _, m in
                    maxOffsetX = max(0, m)
                }
                .onScrollPhaseChange { old, new in
                    phase = new
                    // a finger only resting on the strip (.tracking) is not a move: every tap on a cut button starts one
                    if CleanTap.moves(old) || CleanTap.moves(new) { model.timelineMovedAt = Date() }
                    model.timelineMoving = CleanTap.moves(new) || zoomAnchor != nil
                    let user = new == .interacting || new == .decelerating
                    if Self.desk {
                        if user && model.quickMenuClipID != nil { model.quickMenuClipID = nil }
                        if user && model.quickMenuStackID != nil { model.quickMenuStackID = nil }
                        return
                    }
                    if user && !model.isScrubbing && model.isPlaying { model.pause() }
                    if user && model.quickMenuClipID != nil { model.quickMenuClipID = nil }
                    if user && model.quickMenuStackID != nil { model.quickMenuStackID = nil }
                    model.isScrubbing = user && reorder == nil
                }

                // export part of the timeline: the lime band on the ruler, the rest dimmed (iOS 1.5)
                if let r = model.exportPart, reorder == nil {
                    ExportRangeLayer(model: model, range: r, offsetX: offsetX - shift, half: half,
                                     active: !model.edgeEditing && model.pick == nil && model.slip == nil && !model.trackPick)
                }

                if let qid = model.quickMenuClipID, reorder == nil, !model.edgeEditing, model.pick == nil,
                   let k = shown.firstIndex(where: { $0.id == qid }) {
                    // over the visible part of the clip, kept on screen
                    let x0 = lead + shift + xs[k] - offsetX
                    let mid = (max(x0, 0) + min(x0 + width(shown[k]), geo.size.width)) / 2
                    let stacked = shown[k].stack != nil
                    let actions = model.quickActions(for: shown[k])
                    let w = QuickMenu.width(count: actions.count + (stacked ? 1 : 0))
                    let cx = min(max(mid, w / 2 + 8), geo.size.width - w / 2 - 8)
                    QuickMenu(pointer: mid - cx, actions: actions,
                              unstack: stacked ? { model.quickMenuClipID = nil; model.unstackSelected() } : nil,
                              perform: { model.performQuick($0) },
                              off: { $0 == .slip && !model.canSlip },
                              clipOff: shown[k].disabled == true)
                        .position(x: cx, y: LaneLayout.top + LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane).aboveStrip - 8 - QuickMenu.height / 2
                              - min(model.rowScroll.y, rowLimit(geo.size.height)))
                        .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                        .zIndex(5)
                }

                if let sid = model.quickMenuStackID, reorder == nil, !model.edgeEditing, model.pick == nil,
                   let st = model.project.stacks.first(where: { $0.id == sid }),
                   let k0 = shown.firstIndex(where: { st.clipIDs.contains($0.id) }),
                   let k1 = shown.lastIndex(where: { st.clipIDs.contains($0.id) }) {
                    // the Stack's own quick menu, over the visible part of the Stack
                    let x0 = lead + shift + xs[k0] - offsetX
                    let x1 = lead + shift + xs[k1] + width(shown[k1]) - offsetX
                    let mid = (max(x0, 0) + min(x1, geo.size.width)) / 2
                    let items = stackQuickItems(st)
                    let w = QuickMenu.width(count: items.count)
                    let cx = min(max(mid, w / 2 + 8), geo.size.width - w / 2 - 8)
                    QuickMenu(pointer: mid - cx, actions: [], perform: { _ in }, items: items)
                        .position(x: cx, y: LaneLayout.top + LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane).aboveStrip - 8 - QuickMenu.height / 2
                              - min(model.rowScroll.y, rowLimit(geo.size.height)))
                        .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                        .zIndex(5)
                }

                if Self.desk {
                    // Mac: the ruler on top, the rows scroll under it. A click puts the playhead there (a drag goes on
                    // with `MouseScrub`), the selection stays.
                    RulerView(offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width, half: lead)
                        .frame(height: LaneLayout.top)
                        .background(Theme.bg)
                        .overlay {
                            // Project BPM: a lime notch on every bar, at the bottom of the ruler
                            if let g = model.project.tempo, g.on {
                                TempoGridView(tempo: g, offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width,
                                              half: lead, end: max(model.duration, model.project.contentEnd),
                                              notchY: LaneLayout.top - 7, lines: false)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { p in
                            guard mouseScrubFree, !model.trackPick else { return }
                            model.pause()
                            model.scrubFrame(to: Self.mouseTime(atContentX: offsetX + p.x, lead: lead + shift,
                                                                pxPerSec: model.pxPerSec, duration: model.lastFrameTime))
                        }
                }

                // Playhead
                if Self.desk {
                    // Mac: moves along the strip on every frame by itself (block 28: the rest of the timeline hears
                    // the time while playing only 4 times a second), hidden while its time is scrolled out of view
                    DeskPlayhead(clock: model.clock, x0: lead + shift - offsetX, px: model.pxPerSec, half: half,
                                 width: geo.size.width, dim: model.edgeEditing || reorder != nil)
                } else {
                    VStack(spacing: 0) {
                        Circle().fill(.white).frame(width: 8, height: 8)
                        Rectangle().fill(.white).frame(width: 2)
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 6)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .opacity(!model.edgeEditing && reorder == nil ? 1 : 0.25)
                    .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in
                        guard reorder == nil else { return }
                        if zoomAnchor == nil && Self.desk {
                            // Mac: zoom around the playhead (it stays where it is on screen)
                            zoomAnchor = model.currentTime
                            zoomBase = model.pxPerSec
                        }
                        model.timelineMovedAt = Date()
                        model.timelineMoving = true
                        if zoomAnchor == nil {
                            // freeze the strip where it is (stops a fling) and zoom around that spot
                            let t = min(max(0, Double(offsetX / model.pxPerSec)), model.duration)
                            zoomAnchor = t
                            zoomBase = model.pxPerSec
                            model.scrubFrame(to: t)
                        }
                        model.pxPerSec = TimelineZoom.shared.clamp(zoomBase * v.magnification, duration: model.duration)
                    }
                    .onEnded { _ in
                        zoomBase = model.pxPerSec
                        if !Self.desk, let t = zoomAnchor { model.scrubFrame(to: t) }
                        zoomAnchor = nil
                        model.timelineMovedAt = Date()
                        model.timelineMoving = CleanTap.moves(phase)
                    }
            )
            // mouse wheel / trackpad (iPad, Mac): scrolling up and down moves along the timeline like sideways does,
            // with ⌘ or ⌥ it zooms around the pointer
            .gesture(WheelScrub(enabled: reorder == nil && !model.edgeEditing && model.slip == nil, both: Self.desk) { dx, dy, mods, x in
                if Self.desk {
                    // Mac (block 28): Shift the rows' height, Option zoom, Control or sideways along the timeline
                    deskWheel(WheelAction.mac(dx: dx, dy: dy, mods: mods), x: x, limit: rowLimit(geo.size.height))
                    return
                }
                wheel(dy, zoom: !mods.intersection([.command, .alternate]).isEmpty, at: x - half, x: x)
            })
            // Mac: a drag along the ruler moves the playhead, a drag from an empty spot draws a box that selects
            .gesture(MouseScrub(enabled: Device.mac, canStart: { mouseScrubFree && rowDrag == nil }) { phase, start, moved in
                if phase == .began ? start.y >= LaneLayout.top : box != nil {
                    boxDragged(phase, start: start, moved: moved, height: geo.size.height)
                } else {
                    mouseScrub(phase, startX: start.x, dx: moved.width, half: lead)
                }
            })
            .overlay(alignment: .topLeading) {
                if let b = box {
                    SelectionBox(rect: CGRect(x: min(b.from.x, b.to.x) - offsetX, y: min(b.from.y, b.to.y),
                                              width: abs(b.to.x - b.from.x), height: abs(b.to.y - b.from.y)))
                }
            }
            .clipped()
            .onAppear {
                screenW = geo.size.width
                TimelineZoom.shared.viewWidth = geo.size.width
                if Self.desk && !openedZoom { openedZoom = true; model.zoomOnOpen() }
                #if DEBUG
                if Self.desk { ZoomBench.pan = { d in deskScroll(min(max(0, offsetX + d), maxOffsetX)) } }
                #endif
            }
            .onChange(of: geo.size.width) { _, w in screenW = w; TimelineZoom.shared.viewWidth = w }
            .onChange(of: geo.frame(in: .global).minX, initial: true) { _, x in TimelineZoom.shared.viewLeft = x }
            // Mac: the Animation band opened under the clips: the rows scroll up so it shows (never past the clips)
            .onChange(of: model.animOpen) { _, open in
                guard open, Self.desk else { return }
                let lanes = LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane, anim: model.animBandHeight)
                let bottom = LaneLayout.top + lanes.aboveStrip + LaneLayout.strip + LaneLayout.gap + lanes.anim + LaneLayout.gap
                let need = min(max(0, bottom - geo.size.height), lanes.aboveStrip)
                if need > model.rowScroll.y { withAnimation(.easeOut(duration: 0.2)) { model.rowScroll.y = need } }
            }
        }
        .animation(.spring(duration: 0.22, bounce: 0.15), value: model.quickMenuClipID)
        .animation(.spring(duration: 0.22, bounce: 0.15), value: model.quickMenuStackID)
        .onAppear { zoomBase = model.pxPerSec; follow() }
        .onPlayheadChange(model.clock) { _, _ in follow() }
        .onChange(of: model.pxPerSec) { old, new in
            guard reorder == nil else { return }
            if Self.desk { deskZoomed(from: old, to: new); return }
            scrollPos.scrollTo(x: CGFloat(zoomAnchor ?? model.currentTime) * model.pxPerSec)
        }
        .onChange(of: model.project.clips) { if !model.edgeEditing { follow() } }
        .task(id: reorder != nil) { await autoScroll() }
        .task(id: model.edgeEditing) { await trimScroll() }
        // the precise trim popup closed: the strip goes to the trimmed edge, like letting go of a handle
        .onChange(of: model.preciseTrim == nil) { _, closed in
            if closed { withAnimation(.easeOut(duration: 0.25)) { follow() } }
        }
        .task(id: model.laneFinger != nil) { await laneScroll() }
        .onChange(of: model.laneAuto) { rowDragApply() }   // Mac: the strip slid on under a dragged clip
        .task(id: pickFinger != nil) { await pickScroll() }
        .onChange(of: model.laneFinger == nil) { _, ended in
            // the strip scrolled along with a dragged block: the playhead stays where the view is now
            if ended && abs(model.laneAuto) > 1e-6 {
                model.laneAuto = 0
                if Self.desk { return }   // Mac: the playhead doesn't sit on the view
                model.scrub(to: Double(max(0, offsetX) / model.pxPerSec))
            } else if ended {
                follow()   // a trimmed layer: the playhead went to its edge while the finger was down
            }
        }
        .task {
            guard Demo.mode == "reorder" else { return }
            try? await Task.sleep(for: .seconds(4))
            let c = model.project.clips
            guard c.count > 2 else { return }
            reorderEvent(c[0].id, .began, 0, 150)
            try? await Task.sleep(for: .seconds(0.5))
            reorderEvent(c[0].id, .changed, 70, 220)
        }
    }

    /// Mac (block 22): the Animation band under the clips, as wide as the view and pinned to it while the strip
    /// scrolls (its curves are drawn for the time in view only). `x0`: where time 0 is in the strip.
    private func animRow(_ height: CGFloat, x0: CGFloat) -> some View {
        Color.clear
            .frame(width: 1, height: height)
            .overlay(alignment: .topLeading) {
                AnimBand(model: model, ui: model.animUI, origin: x0 - offsetX, width: screenW, height: height)
                    .offset(x: offsetX - x0)
            }
            .opacity(reorder == nil ? 1 : 0)
            .allowsHitTesting(reorder == nil && model.pick == nil && !model.trackPick)
            .zIndex(2)
    }

    /// Mac (block 22): the button on the selected clip that opens or closes the Animation band under it.
    @ViewBuilder
    private func animToggle(_ clip: Clip) -> some View {
        let free = reorder == nil && model.pick == nil && model.slip == nil && !model.edgeEditing
        if Self.desk && UIMode.isPro && clip.id == model.selectedClipID && width(clip) > 80 && free {
            AnimToggle(on: model.animOpen) { model.toggleAnimBand() }
                .padding(.trailing, gap + 4)
                .padding(.bottom, 4)
        }
    }

    /// Mac: how far the rows can scroll up (what doesn't fit under the ruler).
    private func rowLimit(_ height: CGFloat) -> CGFloat {
        guard Self.desk else { return 0 }
        let lanes = LaneLayout(model.project, pro: UIMode.isPro, liveTake: model.voiceover?.recording == true, newCaption: model.captionGhostLane,
                                         anim: model.animBandHeight)
        return max(0, lanes.total - height)
    }

    /// Mac: a faint band behind the caption rows and a line under it, across the whole width.
    @ViewBuilder
    private func captionBand(_ height: CGFloat) -> some View {
        let lanes = LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane)
        if lanes.captions > 0 && !model.trackPick {
            VStack(spacing: 0) {
                Rectangle().fill(TrackHeaders.captionTint).frame(height: lanes.captions + LaneLayout.captionGap / 2 + 4)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
            .padding(.top, LaneLayout.top - 4)
            .modifier(RowOffset(scroll: model.rowScroll, limit: rowLimit(height)))
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
    }

    /// Nothing selected and nothing being dragged, trimmed or picked: the cuts get their round transition buttons.
    private var showCutButtons: Bool {
        UIMode.isPro && reorder == nil && model.pick == nil && model.slip == nil && !model.edgeEditing
            && !model.trackPick && model.mergePick == nil
            && model.selectedClipID == nil && model.selectedStackID == nil && model.selectedOverlayID == nil
            && model.selectedAudioID == nil && !model.captionsSelected
    }

    /// A round button on each cut of the main track, centered on it (on the transition when there is one):
    /// grey = plain cut, white = a transition; a clean tap opens the transitions there (None until one is picked). Half a button on the video's
    /// start and end (from / to black).
    @ViewBuilder
    private func cutButtons(_ shown: [Clip], _ xs: [CGFloat], visible: ClosedRange<CGFloat>) -> some View {
        if showCutButtons, shown.map(\.id) == model.project.clips.map(\.id) {
            let px = model.pxPerSec
            ZStack(alignment: .leading) {
                // only the cuts near the screen get a button: zoomed in every cut has one, and building a hundred
                // of them on every playback tick made the timeline lag (1.4.1)
                let all = model.project.cutButtons(pxPerSec: Double(px))
                let edges = model.project.edgeButtons(pxPerSec: Double(px))
                let centers = all.map { b in
                    let k = b.cut + 1
                    let sh = model.project.cutShape(k)
                    let span = CGFloat(sh.head + sh.shrink + sh.tail) * px
                    return b.hasTransition && span > 0.5
                        ? xs[k] - CGFloat(sh.head) * px + span / 2
                        : xs[k] - gap / 2
                }
                let edgeXs = edges.map { $0.start ? xs[0] : xs[shown.count] - gap }
                // the tap areas: the strip's height, up to 30 pt to each side, split with the neighbours (iOS 1.5.2)
                // Mac: just the circle, the rest of the cut belongs to trimming
                let reach = CutButtons.reaches((centers + edgeXs).map(Double.init)).map { r in
                    Self.desk ? (left: min(r.left, CutButtons.size / 2), right: min(r.right, CutButtons.size / 2)) : r
                }
                let visibleCuts = all.filter { visible.contains(xs[$0.cut + 1]) }
                let index = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.cut, $0) })
                ForEach(visibleCuts, id: \.cut) { b in
                    let i = index[b.cut] ?? 0, x = centers[i], r = reach[i]
                    CutTransitionButton(filled: b.hasTransition, left: r.left, right: r.right, height: stripHeight,
                                        // Bombo's Transitions tour points at the first one on screen
                                        anchor: b.cut == visibleCuts.first?.cut ? .cut : nil,
                                        model: model) { model.quickTransition(cut: b.cut) }
                        .offset(x: x - CGFloat(r.left))
                }
                // the video's two ends: half a button, the way in from black / out to black; its tap area also
                // reaches out into the empty space past the edge
                ForEach(edges, id: \.start) { b in
                    let i = edges.firstIndex(of: b) ?? 0, x = edgeXs[i], r = reach[all.count + i]
                    CutTransitionButton(filled: b.hasTransition, half: b.start ? .start : .end, left: r.left, right: r.right,
                                        height: stripHeight, anchor: b.start ? .fadeIn : nil, model: model) {
                        model.quickEdgeTransition(start: b.start)
                    }
                    .offset(x: x - CGFloat(r.left))
                }
            }
            .frame(height: stripHeight)
            .transition(.opacity)
        }
    }

    /// Picking where a transition goes (Transition panel > Apply to > Pick): a dashed box on every cut between two
    /// clips, tap it to pick that cut. The cut the panel is on carries a star. Only the cuts near the screen.
    @ViewBuilder
    private func cutPickMarks(_ shown: [Clip], _ xs: [CGFloat], visible: ClosedRange<CGFloat>) -> some View {
        if let pk = model.pick, pk.kind == .cut, shown.count > 1, shown.map(\.id) == model.project.clips.map(\.id) {
            ZStack(alignment: .leading) {
                ForEach(Array((1..<shown.count).filter { visible.contains(xs[$0]) }), id: \.self) { k in
                    let id = shown[k].id
                    CutPickMark(source: pk.source == id, picked: pk.picked.contains(id))
                        .frame(width: CutPickMark.hit, height: stripHeight + 8)
                        .contentShape(Rectangle())
                        .onTapGesture { model.togglePick(id) }
                        .offset(x: xs[k] - gap / 2 - CutPickMark.hit / 2)
                }
            }
            .frame(height: stripHeight)
        }
    }

    /// The selected (closed) Stack's first and last clip: where its outer handles go. Nil for any other clip.
    private func stackEdges(_ id: UUID) -> (lead: Bool, trail: Bool)? {
        guard let st = model.selectedStack, !st.open, st.clipIDs.contains(id),
              let r = model.project.stackRange(st) else { return nil }
        let clips = model.project.clips
        return (clips[r.lowerBound].id == id, clips[r.upperBound].id == id)
    }

    /// Every Stack as a white frame around its clips (one group), with a chip that opens it (edit the clips
    /// inside) or closes it (it acts as one clip). Closed: solid. Open: dashed. While clips are reordered the
    /// frames stay on (no chip) and the Stack being moved turns lime and travels with the finger.
    @ViewBuilder
    private func stackFrames(_ shown: [Clip], _ xs: [CGFloat]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.project.stacks) { st in
                if let r = shownRange(st, shown) {
                    stackFrame(st, shown, xs, r)
                }
            }
        }
        .frame(height: stripHeight, alignment: .topLeading)
    }

    /// A Stack's clips as they are shown right now (mid-reorder the order differs from the project's).
    private func shownRange(_ st: ClipStack, _ shown: [Clip]) -> ClosedRange<Int>? {
        let ix = st.clipIDs.compactMap { id in shown.firstIndex { $0.id == id } }
        guard let a = ix.min(), let b = ix.max(), b < shown.count else { return nil }
        return a...b
    }

    @ViewBuilder
    private func stackFrame(_ st: ClipStack, _ shown: [Clip], _ xs: [CGFloat], _ r: ClosedRange<Int>) -> some View {
        let moving: Bool = reorder.map { rr in st.clipIDs.contains { rr.ids.contains($0) } } ?? false
        let block: Int = reorder?.ids.count ?? 0
        let shift: CGFloat = (moving && block > 1) ? draggedOffset(shown) : 0
        let x0: CGFloat = xs[r.lowerBound] + shift
        let x1: CGFloat = xs[r.upperBound] + width(shown[r.upperBound]) - gap + shift
        let selected = model.selectedStackID == st.id && reorder == nil && model.pick == nil
        let color: Color = moving ? Theme.accent : Color.white.opacity(selected && !st.open ? 0 : 0.9)
        RoundedRectangle(cornerRadius: 7)
            .strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: st.open ? [5, 4] : []))
            .frame(width: max(6, x1 - x0), height: stripHeight)
            .offset(x: x0)
            .allowsHitTesting(false)
        // the Stack's own keyframes, along its bottom edge (white, so they read apart from the clips' lime ones)
        if reorder == nil {
            ForEach(st.keyframes) { kf in
                Image(systemName: "diamond.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 1.5)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .macPointer(.pointingHand)
                    .offset(x: x0 + CGFloat(kf.t) * model.pxPerSec - 11, y: stripHeight - 20)
                    .onTapGesture { model.jump(toStackKey: kf, in: st.id) }
            }
        }
        if let pk = model.pick, pk.kind.picksStacks {
            stackPickChip(st, pk)
                .offset(x: x0 + 2, y: -3)
        } else if x1 - x0 > 34 && reorder == nil {
            stackChip(st)
                .offset(x: x1 - 50, y: -3)
                .frame(width: 50, alignment: .trailing)
        }
    }

    /// Picking: the whole Stack takes the settings (its clips are picked one by one, as before).
    private func stackPickChip(_ st: ClipStack, _ pk: EditorModel.PickSession) -> some View {
        let picked = pk.picked.contains(st.id), source = pk.source == st.id
        return Button { model.togglePick(st.id) } label: {
            HStack(spacing: 3) {
                Image(systemName: picked ? "checkmark.circle.fill" : source ? "star.fill" : "square.stack.3d.up.fill")
                Text("Stack")
            }
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(picked || source ? .black : .white)
            .padding(.horizontal, 6).frame(height: 20)
            .background(picked || source ? Theme.accent : Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.accent.opacity(picked || source ? 0 : 0.9), lineWidth: 1) }
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(picked ? "Picked" : "Pick"))
    }

    private func stackChip(_ st: ClipStack) -> some View {
        Button { model.toggleStackOpen(st.id) } label: {
            HStack(spacing: 3) {
                Image(systemName: st.open ? "square.stack.3d.up" : "square.stack.3d.up.fill")
                Image(systemName: st.open ? "lock.open.fill" : "lock.fill").font(.system(size: 8, weight: .heavy))
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(st.open ? .white : .black)
            .padding(.horizontal, 5).frame(height: 18)
            .background(st.open ? Color.black.opacity(0.65) : Color.white, in: RoundedRectangle(cornerRadius: 5))
            .overlay { if st.open { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.75), lineWidth: 1) } }
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointer(.pointingHand)
        .accessibilityLabel(loc(st.open ? "Close stack" : "Open stack"))
    }

    /// One lane at its fixed height; an empty lane is a faint strip as long as the video.
    @ViewBuilder
    private func lane<V: View>(_ height: CGFloat, empty: Bool, alignment: Alignment = .top,
                               @ViewBuilder _ content: () -> V) -> some View {
        Group {
            if empty {
                RoundedRectangle(cornerRadius: 5)
                    .fill(.white.opacity(0.045))
                    .frame(width: max(10, CGFloat(model.duration) * model.pxPerSec), height: max(LaneLayout.empty, height))
                    .allowsHitTesting(false)
            } else {
                content()
            }
        }
        .frame(height: height, alignment: alignment)
    }

    /// Slip: dragging the clip slides its footage through it (the clip stays where it is).
    private var slipGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in model.slipDrag(v.translation.width, done: false) }
            .onEnded { v in model.slipDrag(v.translation.width, done: true) }
    }

    /// Nothing else has the mouse: no trim, roll, slip, move, pick or lane drag going on.
    private var mouseScrubFree: Bool {
        reorder == nil && !model.edgeEditing && model.slip == nil && model.pick == nil && model.laneFinger == nil
            && model.clipLift == nil && model.preciseTrim == nil && zoomAnchor == nil && !paintingPick
            && !model.project.clips.isEmpty && !(model.animOpen && model.animUI.hover)
    }

    /// Mac: the timeline seconds in view, with half a view more on each side (block 28).
    static func inView(offsetX: CGFloat, width: CGFloat, lead: CGFloat, px: CGFloat) -> ClosedRange<Double> {
        let p = max(px, 0.001)
        let a = Double((offsetX - lead - width / 2) / p), b = Double((offsetX - lead + width * 1.5) / p)
        return a...max(a, b)
    }

    /// The timeline time at `x` in the strip's content (`lead`: the room before time 0).
    static func mouseTime(atContentX x: CGFloat, lead: CGFloat, pxPerSec: CGFloat, duration: Double) -> Double {
        min(max(0, Double((x - lead) / max(pxPerSec, 0.001))), max(0, duration))
    }

    /// Mac, click and drag: the playhead first goes to the spot that was pressed, then follows the mouse
    /// (right = later), as if the strip stood still while the playhead moves along it. Another gesture taking
    /// over (a clip held to move it) stops it.
    private func mouseScrub(_ phase: ClipTile.TrimPhase, startX: CGFloat, dx: CGFloat, half: CGFloat) {
        switch phase {
        case .began:
            guard mouseScrubFree else { return }
            if model.isPlaying { model.pause() }
            model.quickMenuClipID = nil; model.quickMenuStackID = nil
            let t0 = Self.mouseTime(atContentX: offsetX + startX, lead: half, pxPerSec: model.pxPerSec,
                                    duration: model.lastFrameTime)
            mouseFrom = t0
            model.isScrubbing = true
            mouseScrubTo(t0, dx)
        case .changed:
            guard let t0 = mouseFrom else { return }
            guard mouseScrubFree else { mouseFrom = nil; model.isScrubbing = false; return }
            mouseScrubTo(t0, dx)
        case .ended:
            if mouseFrom != nil { model.isScrubbing = false }
            mouseFrom = nil
        }
    }

    /// The playhead `dx` points after `t0`, and the strip slides along right away (`follow` waits while scrubbing).
    private func mouseScrubTo(_ t0: Double, _ dx: CGFloat) {
        model.scrubFrame(to: min(max(0, t0 + Double(dx / max(model.pxPerSec, 0.001))), model.lastFrameTime))
        if Self.desk {
            // Mac: the strip stands still, it only slides when the playhead reaches an edge of the view
            let x = headX(Self.deskLead)
            if x > screenW - 16 { deskScroll(offsetX + x - (screenW - 16)) } else if x < Self.deskLead { deskScroll(offsetX - (Self.deskLead - x)) }
            return
        }
        scrollPos.scrollTo(x: CGFloat(model.currentTime) * model.pxPerSec)
    }

    /// Mac: where the playhead is across the view (`lead`: where time 0 is in the strip).
    private func headX(_ lead: CGFloat) -> CGFloat { lead + CGFloat(model.currentTime) * model.pxPerSec - offsetX }

    /// Mac: scrolls the view to `x` (never before the start) and keeps `offsetX` up to date right away.
    private func deskScroll(_ x: CGFloat) {
        let v = max(0, x)
        scrollPos.scrollTo(x: v)
        offsetX = v
    }

    /// Mac: scrolls so time `t` is `at` points across the view.
    private func deskShow(_ t: Double, at: CGFloat) { deskScroll(Self.deskLead + CGFloat(t) * model.pxPerSec - at) }

    /// Mac, the zoom changed: the spot under the pointer (wheel), else the playhead, else the middle stays put.
    private func deskZoomed(from old: CGFloat, to new: CGFloat) {
        let lead = Self.deskLead
        if TimelineZoom.shared.fromStart {
            TimelineZoom.shared.fromStart = false
            zoomPivot = nil
            deskScroll(0)
            return
        }
        var pivot: (x: CGFloat, t: Double)
        if let p = zoomPivot {
            pivot = p
            zoomPivot = nil
        } else {
            let hx = lead + CGFloat(model.currentTime) * old - offsetX
            pivot = (0...screenW).contains(hx) ? (hx, model.currentTime)
                : (screenW / 2, Double((offsetX + screenW / 2 - lead) / max(old, 0.001)))
        }
        deskScroll(lead + CGFloat(pivot.t) * new - pivot.x)
    }

    /// Mac (block 28): a scroll over the timeline, sorted by `WheelAction.mac`.
    private func deskWheel(_ a: WheelAction?, x: CGFloat, limit: CGFloat) {
        switch a {
        case .rowHeight(let d)?: model.wheelRowHeight(d)
        case .zoom(let d)?: wheel(d, zoom: true, at: 0, x: x)
        case .pan(let d)?: deskScroll(min(offsetX - d, maxOffsetX))
        case .rows(let d)?:
            // rows that all fit: the wheel moves along the timeline instead (as before)
            if !model.wheelRows(d, limit: limit) { deskScroll(min(offsetX - d, maxOffsetX)) }
        case nil: break
        }
    }

    /// A mouse wheel or trackpad scroll over the timeline: down moves forward in time. With ⌘ or ⌥ it zooms, and
    /// the spot under the pointer stays under the pointer (`fromHead`: how far the pointer is from the playhead).
    /// The playhead stays in the middle, so that moves the playhead. While playing it zooms around the playhead.
    private func wheel(_ dy: CGFloat, zoom: Bool, at fromHead: CGFloat, x: CGFloat) {
        if Self.desk {
            if zoom {
                // Mac: the spot under the pointer stays under the pointer, the playhead keeps its time
                let old = model.pxPerSec
                let px = TimelineZoom.shared.clamp(old * exp(-dy / 200), duration: model.duration)
                guard px != old else { return }
                zoomPivot = (x, Double((offsetX + x - Self.deskLead) / max(old, 0.001)))
                model.pxPerSec = px
                zoomBase = px
            } else {
                // Mac: the wheel moves the view along the timeline, not the playhead
                deskScroll(min(offsetX - dy, maxOffsetX))
            }
            return
        }
        if zoom {
            let k: CGFloat = exp(-dy / 200)
            let old = model.pxPerSec
            let px = TimelineZoom.shared.clamp(old * k, duration: model.duration)
            guard px != old else { return }
            if !model.isPlaying && abs(fromHead) > 2 {
                let under = model.currentTime + Double(fromHead / old)
                let t = under - Double(fromHead / px)
                model.scrubFrame(to: min(max(0, t), model.duration))
            }
            model.pxPerSec = px
            zoomBase = px
            return
        }
        if model.isPlaying { model.pause() }
        let dt = Double(-dy / max(model.pxPerSec, 1))
        model.scrubFrame(to: min(max(0, model.currentTime + dt), model.duration))
    }

    /// Keeps the strip under the playhead when time changes from playback, edits or undo.
    private func follow() {
        // a finger on a layer (moving or trimming it): the strip stays put, even when the preview shows the edge
        guard !model.isScrubbing, !model.edgeEditing, reorder == nil, model.laneFinger == nil else { return }
        if Self.desk {
            // Mac: the view only moves when the playhead leaves it. Playing on past the right edge turns a page
            // (the playhead starts again at the left, like Final Cut), a jump elsewhere puts it a third in.
            let x = headX(Self.deskLead)
            guard x < Self.deskLead - 1 || x > screenW - 24 else { return }
            deskShow(model.currentTime, at: model.isPlaying && x > screenW - 24 ? Self.deskLead + 24 : screenW * 0.3)
            return
        }
        scrollPos.scrollTo(x: CGFloat(model.currentTime) * model.pxPerSec)
    }

    /// While rolling: which edge of this clip is the cut (true = its head), so both sides light up.
    private func rollEdge(_ id: UUID) -> Bool? {
        guard let r = model.roll else { return nil }
        if r.leftID == id { return false }
        if r.rightID == id { return true }
        return nil
    }

    private func trim(_ id: UUID, _ leading: Bool, _ phase: ClipTile.TrimPhase, _ delta: Double, _ x: CGFloat) {
        switch phase {
        case .began:
            trimAuto = 0
            trimFinger = (id, leading, 0, x)
            // Mac: with the selection tool the rest of the timeline stays where it is, the trim tool ripples
            model.trimBegan(id, leading: leading, free: Self.desk && model.macTool == .select)
        case .changed:
            trimFinger = (id, leading, delta, x)
            model.trimChanged(id, leading: leading, delta: delta + trimAuto)
        case .ended:
            trimFinger = nil
            trimAuto = 0
            model.trimEnded(id, leading: leading)
            if !Self.desk { withAnimation(.easeOut(duration: 0.25)) { follow() } }
        }
    }

    /// Roll edit from a held handle: the trim that the touch started is undone and the cut slides instead.
    private func roll(_ id: UUID, _ leading: Bool, _ phase: ClipTile.TrimPhase, _ delta: Double, _ x: CGFloat) {
        switch phase {
        case .began:
            model.trimCancelled()
            trimAuto = 0
            trimFinger = (id, leading, 0, x)
            model.rollBegan(id, leading: leading)
        case .changed:
            trimFinger = (id, leading, delta, x)
            model.rollChanged(delta: delta + trimAuto)
        case .ended:
            trimFinger = nil
            trimAuto = 0
            model.rollEnded()
            withAnimation(.easeOut(duration: 0.25)) { follow() }
        }
    }

    // MARK: The mouse on the clips' row (Mac)

    /// A click on a clip: the blade cuts where the pointer is, Cmd and Shift add to the selection, on the Mac a plain
    /// click selects and leaves the playhead alone.
    private func clipClicked(_ id: UUID) {
        if Self.desk, model.macTool == .blade {
            if let x = rowPointer.x { model.bladeClip(at: Double(x / max(model.pxPerSec, 0.001))) }
            return
        }
        // Mac: Cmd-click adds a clip to the selection, Shift-click all up to it (block 27)
        let keys = MacKeys.held
        if !keys.isDisjoint(with: [.command, .shift]) && model.selectedClipID != nil {
            model.extendSelection(to: id, range: keys.contains(.shift))
        } else if Self.desk {
            model.macClick(id)
        } else {
            model.tapClip(id)
        }
    }

    private func rowZone(_ x: CGFloat) -> MacTimeline.Zone {
        let clips = model.project.clips
        return MacTimeline.zone(x, xs: slotXs(clips), gaps: clips.map(\.isGap))
    }

    /// The pointer over the clips' row (nil: it left): what a drag from here would do shows as its shape.
    private func rowHover(_ x: CGFloat?, _ xs: [CGFloat]) {
        rowPointer.x = x
        guard rowDrag == nil else { return }
        guard let x, model.pick == nil, model.slip == nil, !model.trackPick, reorder == nil else { MacCursor.set("arrowCursor"); return }
        if model.macTool == .blade { MacCursor.set("crosshairCursor"); return }
        let clips = model.project.clips
        guard xs.count == clips.count + 1 else { return }
        switch MacTimeline.zone(x, xs: xs, gaps: clips.map(\.isGap)) {
        case .cut: MacCursor.set("resizeLeftRightCursor")
        case .head: MacCursor.set("resizeRightCursor")
        case .tail: MacCursor.set("resizeLeftCursor")
        case .clip: MacCursor.set(model.macTool == .trim ? "openHandCursor" : "arrowCursor")
        default: MacCursor.set("arrowCursor")
        }
    }

    /// A drag that started on the clips' row. `press` and `x` are in the row, whose left end is time 0.
    private func rowDragged(_ phase: MacRowDrag.Phase, _ press: CGPoint, _ moved: CGSize, _ x: CGFloat) {
        // where the pointer is across the view (at its edges the strip slides on)
        let viewX = Self.deskLead + x - offsetX
        switch phase {
        case .began:
            guard rowDrag == nil, mouseScrubFree, !model.trackPick, !model.trackLocked(TrackKey.main) else { return }
            rowDrag = RowDrag(kind: rowDragKind(press.x, viewX), press: press, moved: moved)
            rowDragApply(viewX)
        case .changed:
            guard rowDrag != nil else { return }
            rowDrag?.moved = moved
            rowDragApply(viewX)
        case .ended, .cancelled:
            guard let d = rowDrag else { return }
            rowDrag = nil
            let px = Double(d.moved.width / max(model.pxPerSec, 0.001))
            switch d.kind {
            case .move: model.clipMoveEnded(keep: phase == .ended); model.laneDragEnded()
            case .lift: model.liftEnd(keep: phase == .ended); model.laneDragEnded()
            case .trim(let id, let leading): trim(id, leading, .ended, px, viewX)
            case .roll(let id): roll(id, true, .ended, px, viewX)
            case .slip: model.slipDrag(d.moved.width, done: true); model.finishSlip(apply: phase == .ended)
            case .reorder(let id): reorderEvent(id, .ended, 0, 0)
            case .box: box = nil
            case .nothing: break
            }
            MacCursor.set("arrowCursor")
        }
    }

    /// What the drag does, and its start.
    private func rowDragKind(_ x: CGFloat, _ viewX: CGFloat) -> RowDrag.Kind {
        let clips = model.project.clips
        if model.macTool == .blade { return .nothing }
        // an edge of a clip in a closed Stack: the Stack moves as one, only its outer edges trim
        func inside(_ k: Int, _ leading: Bool) -> Bool {
            guard let st = model.project.stack(of: clips[k].id), !st.open, let r = model.project.stackRange(st) else { return false }
            return leading ? k != r.lowerBound : k != r.upperBound
        }
        switch rowZone(x) {
        case .cut(let k) where !inside(k, true):
            roll(clips[k].id, true, .began, 0, viewX)
            return model.roll == nil ? .nothing : .roll(clips[k].id)
        case .head(let k) where !inside(k, true):
            trim(clips[k].id, true, .began, 0, viewX)
            return .trim(clips[k].id, leading: true)
        case .tail(let k) where !inside(k, false):
            trim(clips[k].id, false, .began, 0, viewX)
            return .trim(clips[k].id, leading: false)
        case .cut(let k), .head(let k), .tail(let k), .clip(let k):
            let id = clips[k].id
            if model.macTool == .trim {
                // the footage slides through the clip, the clip stays
                model.macClick(id)
                guard model.canSlip else { return .nothing }
                model.startSlip()
                return model.slip == nil ? .nothing : .slip
            }
            if MacKeys.held.isSuperset(of: [.command, .shift]) {
                // Cmd+Shift: the clip changes places with the others, nothing is overwritten
                model.macClick(id)
                reorderEvent(id, .began, 0, viewX)
                return .reorder(id)
            }
            model.clipMoveBegan(id)
            guard model.clipMove != nil else { return .nothing }
            model.laneDragBegan(viewX)
            return .move(id)
        case .gap, .none:
            return .nothing
        }
    }

    /// Mac: the drag again where it is now (the pointer moved, or the strip slid under it).
    private func rowDragApply(_ viewX: CGFloat? = nil) {
        guard let d = rowDrag else { return }
        let px = max(model.pxPerSec, 0.001)
        let dt = Double(d.moved.width / px)
        let x = viewX ?? model.laneFinger ?? 0
        switch d.kind {
        case .move(let id):
            // pulled up out of the row: it goes into a layer, its place stays empty
            if d.moved.height < -stripHeight * 0.55, model.clipMove?.ids.count == 1 {
                model.clipMoveEnded(keep: false)
                if model.liftBegin(id, copy: false, gap: true) {
                    rowDrag?.kind = .lift(id)
                    model.liftRow(Self.liftRow(up: -d.moved.height, rows: model.liftRows))
                    model.liftMove(by: dt + model.laneAuto)
                } else {
                    model.clipMoveBegan(id)
                }
                return
            }
            if viewX != nil { model.laneDragMoved(x) }
            model.clipMoveChanged(by: dt + model.laneAuto)
        case .lift(let id):
            // back down into the row: a move along it again
            if d.moved.height > -stripHeight * 0.35 {
                model.liftEnd(keep: false)
                model.clipMoveBegan(id)
                rowDrag?.kind = .move(id)
                model.clipMoveChanged(by: dt + model.laneAuto)
                return
            }
            if viewX != nil { model.laneDragMoved(x) }
            model.liftRow(Self.liftRow(up: -d.moved.height, rows: model.liftRows))
            model.liftMove(by: dt + model.laneAuto)
        case .trim(let id, let leading): if viewX != nil { trim(id, leading, .changed, dt, x) }
        case .roll(let id): if viewX != nil { roll(id, true, .changed, dt, x) }
        case .slip: if viewX != nil { model.slipDrag(d.moved.width, done: false) }
        case .reorder(let id): if viewX != nil { reorderEvent(id, .changed, d.moved.width, x) }
        case .box, .nothing: break
        }
    }

    /// Mac: the box from an empty spot: every clip it touches is selected.
    private func boxDragged(_ phase: ClipTile.TrimPhase, start: CGPoint, moved: CGSize, height: CGFloat) {
        switch phase {
        case .began:
            let p = CGPoint(x: start.x + offsetX, y: start.y)
            box = (p, p)
            if MacKeys.held.isDisjoint(with: [.command, .shift]) { model.deselectAll() }
        case .changed:
            guard let b = box else { return }
            let to = CGPoint(x: start.x + moved.width + offsetX, y: min(max(start.y + moved.height, LaneLayout.top), height))
            box = (b.from, to)
            let lanes = LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane, anim: model.animBandHeight)
            let row0 = LaneLayout.top + lanes.aboveStrip - min(model.rowScroll.y, rowLimit(height)), row1 = row0 + stripHeight
            var ids: [UUID] = []
            if max(b.from.y, to.y) >= row0, min(b.from.y, to.y) <= row1 {
                let px = max(model.pxPerSec, 0.001)
                let t0 = Double((min(b.from.x, to.x) - Self.deskLead) / px), t1 = Double((max(b.from.x, to.x) - Self.deskLead) / px)
                ids = model.project.placedClips.filter { $0.end > t0 && $0.start < t1 }.map(\.clip.id)
            }
            if Set(ids) != model.macClipIDs { if ids.isEmpty { model.selectedClipID = nil } else { model.select(clips: ids) } }
        case .ended:
            box = nil
        }
    }

    // MARK: Reorder

    /// Where the dragged tile is drawn relative to its current slot, so it stays under the finger.
    private func draggedOffset(_ shown: [Clip]) -> CGFloat {
        guard let r = reorder else { return 0 }
        let original = model.project.clips
        return slotX(original, r.from) + r.dragX + r.scrolled - slotX(shown, r.to)
    }

    /// A straight swipe up on the selected clip copies it as an overlay (see `EditorModel.liftBegin`): up a
    /// little and the copy is there, sideways moves it, back down takes it away, let go keeps it. Mac (a free canvas):
    /// the clip itself moves up into that track; a copy is made with Copy as overlay (the bar, right click).
    private func swipeUp(_ phase: ClipTile.TrimPhase, start: CGPoint, moved: CGSize) {
        switch phase {
        case .began:
            swipeFrom = nil
            let clips = model.project.clips
            // Mac (block 28, a free canvas): any clip, not only the selected one, goes up by dragging it
            if Self.desk, reorder == nil, model.slip == nil, model.trim == nil, model.pick == nil, clips.count > 1,
               let k = clips.indices.first(where: { start.x >= slotX(clips, $0) && start.x <= slotX(clips, $0) + width(clips[$0]) }),
               clips[k].id != model.selectedClipID, !model.trackLocked(TrackKey.main) {
                model.tapClip(clips[k].id)
            }
            guard reorder == nil, model.slip == nil, model.trim == nil, model.pick == nil,
                  let id = model.selectedClipID,
                  let i = model.project.clips.firstIndex(where: { $0.id == id }) else { return }
            let x0: CGFloat = slotX(clips, i)
            let x1: CGFloat = x0 + width(clips[i])
            guard start.x >= x0, start.x <= x1 else { return }
            swipeFrom = (id, start)
            swipeMoved(moved)
        case .changed:
            swipeMoved(moved)
        case .ended:
            guard swipeFrom != nil else { return }
            swipeFrom = nil
            model.liftEnd(keep: true)
        }
    }

    private func swipeMoved(_ m: CGSize) {
        guard let f = swipeFrom else { return }
        let dy: CGFloat = m.height
        let dx: CGFloat = m.width
        if model.clipLift == nil {
            if dy < -18 { model.liftBegin(f.id) }
        } else if dy > -8 {
            model.liftEnd(keep: false)
        }
        if model.clipLift != nil {
            if Self.desk { model.liftRow(Self.liftRow(up: -dy, rows: model.liftRows)) }
            model.liftMove(by: Double(dx / max(model.pxPerSec, 0.001)))
        }
    }

    /// Mac (block 28): which layer row a clip dragged `up` points up out of the clips' row lands in, with `rows`
    /// layer rows above the clips (counted from the top; -1: a new row on top). Just out of the clips: the row right
    /// above them (where it fits, nil). The rows sit right above the clips, one `OverlayLane.rowStep` each.
    static func liftRow(up: CGFloat, rows: Int) -> Int? {
        guard rows > 0 else { return nil }
        let above = up - LaneLayout.strip / 2 - LaneLayout.gap
        guard above > 0 else { return nil }
        let k = Int(above / OverlayLane.rowStep)      // 0: the lowest row
        return max(rows - 1 - k, -1)
    }

    private func reorderEvent(_ id: UUID, _ phase: ClipTile.TrimPhase, _ dx: CGFloat, _ fingerX: CGFloat) {
        let clips = model.project.clips
        switch phase {
        case .began:
            guard !model.edgeEditing, model.pick == nil, let k = clips.firstIndex(where: { $0.id == id }) else { return }
            // a closed Stack moves as one block
            var ids = [id]
            if let st = model.project.stack(of: id), !st.open, let r = model.project.stackRange(st) {
                ids = clips[r].map(\.id)
            }
            let i = clips.firstIndex { ids.contains($0.id) } ?? k
            let blockLen = clips.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.duration }
            model.pause()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let saved = model.pxPerSec
            // zoom out until the whole block and one whole neighbour on each side fit (or the whole timeline)
            let last = i + ids.count - 1
            let near = (i > 0 ? clips[i - 1].duration : 0) + blockLen + (last + 1 < clips.count ? clips[last + 1].duration : 0)
            let fitNear = 0.85 * screenW / CGFloat(max(near, 0.1))
            let fitAll = 0.85 * screenW / CGFloat(max(model.duration, 0.1))
            let px = min(saved, max(fitAll, fitNear * 0.4))
            // bring the dragged block's middle under the playhead line
            model.pxPerSec = max(px, 2)
            var target = slotX(clips, i) + blockWidth(clips, ids) / 2
            // Mac: the block's middle in the middle of the view
            if Self.desk { target = max(0, Self.deskLead + target - screenW / 2) }
            scrollPos.scrollTo(x: target)
            reorder = Reorder(id: id, ids: ids, from: i, to: i, savedPx: saved, fingerX: fingerX, scrollX: target)
        case .changed:
            guard var r = reorder, r.id == id else { return }
            r.dragX = dx
            r.fingerX = fingerX
            // which slot does the block's middle fall into?
            let others = clips.filter { !r.ids.contains($0.id) }
            let mid = slotX(clips, r.from) + r.dragX + r.scrolled + blockWidth(clips, r.ids) / 2
            // a closed Stack is one unit here: the block goes before or after it, never between its clips
            var to = 0
            var x: CGFloat = 0
            for unit in reorderUnits(others) {
                let w: CGFloat = unit.reduce(0) { $0 + width($1) }
                if mid > x + w / 2 { to += unit.count }
                x += w
            }
            if to != r.to { UISelectionFeedbackGenerator().selectionChanged() }
            r.to = to
            reorder = r
        case .ended:
            // any tile's end finishes the move (the held tile may have been rebuilt under the finger)
            guard let r = reorder else { return }
            reorder = nil
            model.pxPerSec = r.savedPx
            zoomBase = r.savedPx
            let stack = r.ids.count > 1 ? model.project.stack(of: r.id) : nil
            if r.to != r.from {
                model.moveClips(r.ids, to: r.to)
            } else if stack == nil {
                model.selectedClipID = r.id
            }
            if let stack { model.selectStack(stack.id) }
            // land on the moved block: the playhead on its start, once the strip has its normal zoom again
            let land = model.project.clips.firstIndex(where: { r.ids.contains($0.id) }).map { model.project.clipStarts[$0] } ?? model.currentTime
            model.scrub(to: land)
            if Self.desk {
                deskShow(land, at: screenW * 0.3)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    deskShow(land, at: screenW * 0.3)
                }
                return
            }
            scrollPos.scrollTo(x: CGFloat(land) * model.pxPerSec)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                scrollPos.scrollTo(x: CGFloat(land) * model.pxPerSec)
            }
        }
    }

    /// The clips that stay put during a reorder, grouped: each closed (locked) Stack is one group, every
    /// other clip a group of its own.
    private func reorderUnits(_ others: [Clip]) -> [[Clip]] {
        var units: [[Clip]] = []
        var lastStack: UUID?
        for c in others {
            let st = model.project.stack(of: c.id)
            let locked: UUID? = (st?.open == false) ? st?.id : nil
            if let locked, locked == lastStack, !units.isEmpty {
                units[units.count - 1].append(c)
            } else {
                units.append([c])
            }
            lastStack = locked
        }
        return units
    }

    private func blockWidth(_ clips: [Clip], _ ids: [UUID]) -> CGFloat {
        clips.filter { ids.contains($0.id) }.reduce(0) { $0 + width($1) }
    }

    /// Finger near the left or right edge while trimming: keep trimming that way and slide the strip along,
    /// so the edge stays under the finger.
    private func trimScroll() async {
        while !Task.isCancelled, model.edgeEditing {
            let limit = model.roll?.atLimit ?? model.trim?.atLimit ?? false
            if let f = trimFinger, !limit {
                let zone: CGFloat = 50
                let push: CGFloat = f.x < zone ? -(zone - f.x) / zone : (f.x > screenW - zone ? (f.x - (screenW - zone)) / zone : 0)
                if push != 0 {
                    let step = push * 9
                    let next = offsetX + step
                    if next >= 0 {
                        trimAuto += Double(step / model.pxPerSec)
                        if model.roll != nil {
                            model.rollChanged(delta: f.delta + trimAuto)
                        } else {
                            model.trimChanged(f.id, leading: f.leading, delta: f.delta + trimAuto)
                        }
                        scrollPos.scrollTo(x: next)
                        offsetX = next
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Finger near the left or right edge while moving or trimming a text, picture, sound or caption: the strip
    /// slides that way and the block keeps going with it (the lanes add `laneAuto` to the finger's movement).
    private func laneScroll() async {
        while !Task.isCancelled, let x = model.laneFinger {
            let zone: CGFloat = 50
            let push: CGFloat = x < zone ? -(zone - x) / zone : (x > screenW - zone ? (x - (screenW - zone)) / zone : 0)
            if push != 0 {
                let maxX = max(0, CGFloat(model.duration) * model.pxPerSec)
                let next = min(max(offsetX + push * 9, 0), maxX)
                let moved = next - offsetX
                if abs(moved) > 0.01 {
                    scrollPos.scrollTo(x: next)
                    offsetX = next
                    model.laneAuto += Double(moved / model.pxPerSec)
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Picking clips with a held finger near the left or right edge: the strip slides that way and the clips that
    /// come under the finger get picked (`PaintSelect` follows `offsetX`).
    private func pickScroll() async {
        while !Task.isCancelled, let x = pickFinger {
            let zone: CGFloat = 50
            let push: CGFloat = x < zone ? -(zone - x) / zone : (x > screenW - zone ? (x - (screenW - zone)) / zone : 0)
            if push != 0 {
                let maxX = max(0, CGFloat(model.duration) * model.pxPerSec)
                let next = min(max(offsetX + push * 9, 0), maxX)
                if abs(next - offsetX) > 0.01 {
                    scrollPos.scrollTo(x: next)
                    offsetX = next
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Finger near the left or right edge while dragging a clip: slide the strip that way.
    private func autoScroll() async {
        while !Task.isCancelled, reorder != nil {
            if var r = reorder {
                let edge: CGFloat = r.fingerX < 56 ? -1 : (r.fingerX > screenW - 56 ? 1 : 0)
                if edge != 0 {
                    let maxX = slotX(model.project.clips, model.project.clips.count)
                    let next = min(max(r.scrollX + edge * 7, 0), maxX)
                    let moved = next - r.scrollX
                    if abs(moved) > 0.01 {
                        r.scrollX = next
                        r.scrolled += moved
                        scrollPos.scrollTo(x: next)
                        reorder = r
                        reorderEvent(r.id, .changed, r.dragX, r.fingerX)
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

/// Slip: the clip's whole footage, dimmed, behind the clip, lined up so the part that plays sits in the clip.
/// Mac: a clip's right-click menu and drop target (block 29), only while `live` (in view, block 28).
struct ClipMenuAndDrop: ViewModifier {
    let live: Bool
    let model: EditorModel
    let id: UUID
    let width: CGFloat
    @Binding var dropClip: UUID?

    func body(content: Content) -> some View {
        if live {
            content
                .macMenu { ClipContextMenu(model: model, id: id) }
                .dropDestination(for: String.self) { items, p in
                    model.macDrop(items, onClip: id, side: Double(p.x / max(width, 1)))
                } isTargeted: { on in dropClip = on ? id : (dropClip == id ? nil : dropClip) }
        } else {
            content
        }
    }
}

/// Mac: things dragged from the workspace onto a layer. iPhone and iPad: nothing.
struct LayerDrop: ViewModifier {
    let model: EditorModel
    let id: UUID
    let px: CGFloat
    @Binding var target: UUID?

    func body(content: Content) -> some View {
        if Device.mac {
            content.dropDestination(for: String.self) { items, p in
                model.macDrop(items, onLayer: id, at: Double(p.x / max(px, 0.001)))
            } isTargeted: { on in target = on ? id : (target == id ? nil : target) }
        } else {
            content
        }
    }
}

/// Mac: the playhead line, drawn from `PlayheadClock` so it moves on every frame while playing without redrawing the
/// timeline (block 28). `x0`: where time 0 is across the view.
struct DeskPlayhead: View {
    @ObservedObject var clock: PlayheadClock
    let x0: CGFloat
    let px: CGFloat
    let half: CGFloat
    let width: CGFloat
    let dim: Bool

    var body: some View {
        let x = x0 + CGFloat(clock.time) * px
        VStack(spacing: 0) {
            Circle().fill(.white).frame(width: 8, height: 8)
            Rectangle().fill(.white).frame(width: 2)
        }
        .padding(.top, 18)
        .padding(.bottom, 6)
        .shadow(color: .black.opacity(0.6), radius: 2)
        .opacity(dim ? 0.25 : 1)
        .offset(x: x - half)
        .opacity((-4...(width + 4)).contains(x) ? 1 : 0)
        .allowsHitTesting(false)
    }
}

/// Mac: the playhead's time as text, from `PlayheadClock` (every frame while playing, block 28).
struct ClockTime: View {
    @ObservedObject var clock: PlayheadClock
    // Mac: to the frame, like every desktop editor
    var body: some View { Text(verbatim: Fmt.timecode(clock.time, fps: EditorModel.fps)) }
}

private struct SlipStrip: View {
    let clip: Clip
    let pxPerSec: CGFloat
    let height: CGFloat
    @ObservedObject private var thumbs = ThumbnailCache.shared

    var body: some View {
        let len = max(clip.outPoint - clip.inPoint, 1e-6)
        let pxSrc = pxPerSec * CGFloat(clip.duration / len)       // points per second of footage
        let full = CGFloat(clip.sourceDuration) * pxSrc
        let slot: CGFloat = 36
        let n = max(1, min(400, Int((full / slot).rounded(.up))))
        HStack(spacing: 0) {
            ForEach(0..<n, id: \.self) { k in
                let t = (Double(k) + 0.5) * Double(slot / pxSrc)
                Group {
                    if let img = thumbs.image(file: clip.mediaFile, at: min(t, clip.sourceDuration)) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Theme.panel2
                    }
                }
                .frame(width: slot, height: height)
                .clipped()
            }
        }
        .frame(width: full, height: height, alignment: .leading)
        .clipped()
        .overlay(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .offset(x: -CGFloat(clip.inPoint) * pxSrc)
        .allowsHitTesting(false)
    }
}

/// Picking clips to receive settings: lime = picked, dashed = the clip the settings come from.
private struct PickMark: View {
    let source: Bool
    let picked: Bool
    /// Only darkened, no outline (picking cuts: the marks are on the cuts).
    var plain = false

    var body: some View {
        if plain {
            RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)).allowsHitTesting(false)
        } else {
            marked
        }
    }

    private var marked: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(picked ? Theme.accent.opacity(0.5) : (source ? Color.clear : Color.black.opacity(0.35)))
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(source || picked ? Theme.accent : .white.opacity(0.35),
                              style: StrokeStyle(lineWidth: 2, dash: source ? [5, 3] : []))
            if picked {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.black, Theme.accent)
            } else if source {
                Image(systemName: "star.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One cut while picking where a transition goes: a dashed lime box around the join. Picked: filled, with a tick.
/// The cut the transition comes from: a star.
private struct CutPickMark: View {
    let source: Bool
    let picked: Bool
    static let hit: CGFloat = 44
    static let box: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(picked ? Theme.accent : Color.black.opacity(0.55))
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Theme.accent.opacity(picked || source ? 1 : 0.8),
                              style: StrokeStyle(lineWidth: 2, dash: picked ? [] : [4, 3]))
            if picked {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
            } else if source {
                Image(systemName: "star.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
            }
        }
        .frame(width: Self.box)
        .shadow(color: .black.opacity(0.5), radius: 2)
    }
}

/// Project BPM on the timeline: a line on every mark of the grid's note value, faint on beats, brighter on bars,
/// fainter still between beats; only the visible part is drawn. Zoomed out the finer marks drop away (beats,
/// then everything but bars), like the beat notches on a sound.
struct TempoGridView: View {
    let tempo: ProjectTempo
    let offsetX: CGFloat
    let pxPerSec: CGFloat
    let width: CGFloat
    let half: CGFloat
    let end: Double
    /// Where the lines start (under the ruler) and where a bar's lime notch sits (Mac: in the ruler on top).
    var top: CGFloat = 20
    var notchY: CGFloat = 0
    var lines = true
    var notches = true

    /// The weakest mark level still readable at this zoom (3 = none at all).
    static func least(_ tempo: ProjectTempo, pxPerSec: CGFloat, minGap: CGFloat = 6) -> Int {
        let n = tempo.note ?? 4
        let beatPx = CGFloat(tempo.beat) * pxPerSec
        let barPx = beatPx * CGFloat(max(1, tempo.beatsPerBar))
        if n >= 8, beatPx / CGFloat(n / 4) >= minGap { return 0 }
        if n == 2, beatPx * 2 >= minGap { return 1 }
        if n >= 4, beatPx >= minGap { return 1 }
        return barPx >= minGap ? 2 : 3
    }

    var body: some View {
        SwiftUI.Canvas { ctx, size in
            let least = Self.least(tempo, pxPerSec: pxPerSec)
            guard least < 3 else { return }
            let t0 = max(0, Double((offsetX - half) / pxPerSec))
            let t1 = min(end, Double((offsetX - half + width) / pxPerSec))
            guard t1 > t0 else { return }
            for m in tempo.marks(from: t0, to: t1) where m.level >= least {
                let x = (CGFloat(m.t) * pxPerSec - offsetX + half).rounded() + 0.5
                let a: Double = m.level == 2 ? 0.16 : m.level == 1 ? 0.07 : 0.035
                if lines {
                    ctx.fill(Path(CGRect(x: x - 0.5, y: top, width: 1, height: size.height - top)), with: .color(.white.opacity(a)))
                }
                if notches, m.level == 2 {
                    ctx.fill(Path(CGRect(x: x - 1, y: notchY, width: 2, height: 7)), with: .color(Theme.accent.opacity(0.8)))
                }
            }
        }
    }
}

/// Time labels for the visible part of the timeline only (cheap at any zoom).
private struct RulerView: View {
    let offsetX: CGFloat
    let pxPerSec: CGFloat
    let width: CGFloat
    let half: CGFloat

    var body: some View {
        SwiftUI.Canvas { ctx, size in
            // pick a label step that keeps labels ~70pt apart
            let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
            let step = steps.first { CGFloat($0) * pxPerSec >= 70 } ?? 7200
            let t0 = Double((offsetX - half) / pxPerSec)
            let t1 = Double((offsetX - half + width) / pxPerSec)
            var t = (max(0, t0) / step).rounded(.down) * step
            while t <= t1 {
                let x = CGFloat(t) * pxPerSec - offsetX + half
                ctx.fill(Path(CGRect(x: x, y: size.height - 6, width: 1, height: 6)), with: .color(.white.opacity(0.35)))
                // an hour and more (Mac, long projects): 1:05:00
                let label = step < 1 ? String(format: "%.1f", t)
                    : t >= 3600 ? String(format: "%d:%02d:%02d", Int(t) / 3600, Int(t) % 3600 / 60, Int(t) % 60)
                    : Fmt.duration(t).replacingOccurrences(of: ".0s", with: "s")
                ctx.draw(Text(label).font(.system(size: Device.mac ? TimelineRows.fixed(11) : 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(Device.mac ? 0.6 : 0.5)),
                         at: CGPoint(x: x + 3, y: size.height - 12), anchor: .leading)
                let hx = x + CGFloat(step / 2) * pxPerSec
                ctx.fill(Path(ellipseIn: CGRect(x: hx - 1, y: size.height - 4, width: 2, height: 2)), with: .color(.white.opacity(0.25)))
                t += step
            }
        }
        // a new drawing for every zoom and scroll: a Canvas kept its old drawing after the zoom changed
        // (the clips had the new scale, the ruler still the old one, block 28)
        .id(RulerKey(px: pxPerSec, x: offsetX, w: width, lead: half))
    }

    private struct RulerKey: Hashable { let px, x, w, lead: CGFloat }
}

/// Mac (1.4.1 02): the clips narrower than `narrow` points (a long project zoomed far out), drawn together in one
/// drawing over the part of the row in view: their color and a frame from their middle, a darker line between them.
/// A click picks the clip under the pointer. 300 clip tiles, each with its own gestures, menus and overlays, made
/// zooming out stutter.
struct ClipStubs: View {
    static let narrow: CGFloat = 40

    let clips: [Clip]
    let xs: [CGFloat]
    let window: ClosedRange<CGFloat>
    let height: CGFloat
    let gap: CGFloat
    let colors: [TrackColor?]
    let selected: UUID?
    let more: Set<UUID>
    let onTap: (UUID) -> Void
    @ObservedObject private var thumbs = ThumbnailCache.shared

    private var stubs: [Int] {
        guard xs.count == clips.count + 1 else { return [] }
        return clips.indices.filter { k in
            xs[k + 1] - xs[k] < Self.narrow && xs[k + 1] >= window.lowerBound && xs[k] <= window.upperBound
        }
    }

    var body: some View {
        let list = stubs
        let x0 = window.lowerBound
        if !list.isEmpty {
            SwiftUI.Canvas { ctx, size in
                ctx.translateBy(x: -x0, y: 0)
                for k in list {
                    let w = max(1, xs[k + 1] - xs[k] - (xs[k + 1] - xs[k] > 3 ? 1 : 0))
                    let r = CGRect(x: xs[k], y: 0, width: w, height: size.height)
                    let fill = colors[k].map { $0.color.opacity(0.85) } ?? ClipTile.tint(clips[k].mediaFile)
                    ctx.fill(Path(r), with: .color(fill))
                    if w >= 10, let img = thumbs.image(file: clips[k].mediaFile, at: (clips[k].inPoint + clips[k].outPoint) / 2) {
                        // a frame from the clip's middle, filling the height, cut to the clip
                        let aspect = img.size.height > 0 ? img.size.width / img.size.height : 16 / 9
                        let iw = size.height * aspect
                        var c = ctx
                        c.clip(to: Path(r))
                        c.opacity = colors[k] == nil ? 1 : 0.75
                        c.draw(Image(uiImage: img), in: CGRect(x: r.midX - iw / 2, y: 0, width: iw, height: size.height))
                    }
                    if clips[k].id == selected || more.contains(clips[k].id) {
                        ctx.fill(Path(CGRect(x: r.minX, y: 0, width: w, height: 3)), with: .color(Theme.accent))
                        ctx.fill(Path(CGRect(x: r.minX, y: size.height - 3, width: w, height: 3)), with: .color(Theme.accent))
                    }
                }
            }
            .id(StubKey(x0: x0, count: list.count, first: list.first ?? 0, w: xs.last ?? 0, selected: selected, more: more.count))
            .frame(width: max(1, window.upperBound - window.lowerBound), height: height)
            .offset(x: x0)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in
                let x = p.x + x0
                if let k = list.first(where: { x >= xs[$0] && x < xs[$0 + 1] }) { onTap(clips[k].id) }
            }
        }
    }

    private struct StubKey: Hashable {
        let x0: CGFloat
        let count: Int
        let first: Int
        let w: CGFloat
        let selected: UUID?
        let more: Int
    }
}

/// One clip on the strip: filmstrip thumbnails, duration and speed labels, trim handles when selected.
struct ClipTile: View, Equatable {
    enum TrimPhase { case began, changed, ended }

    let clip: Clip
    let pxPerSec: CGFloat
    let height: CGFloat
    /// Drawn this much narrower than its duration: the gap to the next clip, inside its own slot.
    var inset: CGFloat = 0
    let selected: Bool
    let trim: TrimState?
    var lifted = false
    /// A selected Stack: only its first clip gets the head handle and its last the tail handle.
    var lead = true
    var trail = true
    let onTap: () -> Void
    let onKeyframe: (Keyframe) -> Void
    let onTrim: (_ leading: Bool, _ phase: TrimPhase, _ delta: Double, _ x: CGFloat) -> Void
    /// Hold a handle still: roll edit on that cut (only where there is a clip on the other side).
    var rollLead = false
    var rollTrail = false
    /// Rolling: this clip's edge at the cut (true = head).
    var rollEdge: Bool? = nil
    var rollAtLimit = false
    /// Rolling: how far the cut moved (timeline seconds, + = right).
    var rollDelta: Double = 0
    var onRoll: (_ leading: Bool, _ phase: TrimPhase, _ delta: Double, _ x: CGFloat) -> Void = { _, _, _, _ in }
    var onReorder: (_ phase: TrimPhase, _ dx: CGFloat, _ fingerX: CGFloat) -> Void = { _, _, _ in }
    /// Off screen: a plain tile, no filmstrip frames (see `TimelineView.clipsOnScreen`).
    var showFrames = true
    /// Mac (block 33): its color (its own, else V1's): the body is tinted, a solid line along its bottom.
    var color: TrackColor? = nil

    /// A calm color of its own for each media file (the same every time), shown while its frames are still being
    /// made or the clip is off screen, so nothing looks missing.
    static func tint(_ file: String) -> Color {
        let h = file.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Color(hue: Double(h % 360) / 360, saturation: 0.38, brightness: 0.36)
    }

    @ObservedObject private var thumbs = ThumbnailCache.shared
    @ObservedObject private var waves = WaveformCache.shared
    @State private var dragging: Bool? = nil   // which edge is being dragged (true = leading)
    @State private var holding = false
    @State private var rolling = false
    @State private var rollFrom: Double = 0          // finger movement (s) when the roll began
    @State private var handleMoved = false
    @State private var lastTranslation: CGFloat = 0
    @State private var lastX: CGFloat = 0
    @State private var holdTimer: Timer?
    /// True while a finger is on a handle. Resets by itself when the system cancels the touch (onEnded doesn't
    /// run then), so a trim never stays stuck (the editor locks other touches while one is going).
    @GestureState private var handleDown = false
    /// How long a handle has to be held still before it rolls instead of trimming.
    static let rollHold: TimeInterval = 0.45

    private let handleW: CGFloat = 16

    /// Only what it draws (the closures always do the same for this clip): playback ticks redraw the timeline
    /// 60 times a second, and a tile whose clip, zoom and state didn't change is skipped (block 28).
    static func == (a: ClipTile, b: ClipTile) -> Bool {
        a.clip == b.clip && a.pxPerSec == b.pxPerSec && a.height == b.height && a.inset == b.inset
            && a.selected == b.selected && a.trim == b.trim && a.lifted == b.lifted && a.lead == b.lead
            && a.trail == b.trail && a.rollLead == b.rollLead && a.rollTrail == b.rollTrail && a.rollEdge == b.rollEdge
            && a.rollAtLimit == b.rollAtLimit && a.rollDelta == b.rollDelta && a.showFrames == b.showFrames
            && a.color == b.color
    }

    var body: some View {
        let _ = ZoomBench.count("clip")
        // Mac: exactly its length, however far out the timeline is zoomed (iPhone: 6 points at least)
        let w = max(Device.mac ? 1 : 6, CGFloat(clip.duration) * pxPerSec - inset)
        let strip = filmstrip(width: w)
        let rt = clip.retime

        HStack(spacing: 0) {
            ForEach(0..<(showFrames ? strip.count : 0), id: \.self) { k in
                Group {
                    if let img = thumbs.image(file: clip.mediaFile, at: strip.time(k)) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Color.clear   // the clip's own color shows until its frames are made
                    }
                }
                .frame(width: strip.slot, height: height)
                .clipped()
            }
        }
        .offset(x: -strip.phase)
        .frame(width: w, height: height, alignment: .leading)
        .background(color.map { $0.color.opacity(0.85) } ?? Self.tint(clip.mediaFile))
        .overlay {
            // block 33: tinted, light enough that the frames still read
            if let c = color { c.color.opacity(0.3).allowsHitTesting(false) }
        }
        .overlay(alignment: .bottom) {
            if let c = color { Rectangle().fill(c.color).frame(height: 3).allowsHitTesting(false) }
        }
        .clipped()
        .overlay(alignment: .topLeading) {
            if w > 44 {
                HStack(spacing: 4) {
                    Text(Fmt.duration(clip.duration))
                    if let s = clip.speedLabel {
                        if clip.hasCurve {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: TimelineRows.label(9), weight: .bold))
                        } else {
                            Text(s)
                        }
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .font(.system(size: TimelineRows.label(10), weight: .bold).monospacedDigit())
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                .padding(4)
            }
        }
        .overlay(alignment: .bottomLeading) { clipWave(w) }
        .overlay(alignment: .bottomLeading) {
            if clip.volume < 0.999 && w > 30 {
                Image(systemName: clip.volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.1.fill")
                    .font(.system(size: TimelineRows.label(9)))
                    .padding(4)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(4)
            }
        }
        .overlay { clipFades(w) }
        .overlay(alignment: .leading) {
            // a GIF: a faint line where each loop ends
            if let l = clip.gifLoop {
                LoopMarks(origin: -clip.inPoint / clip.rate, loop: l, rate: clip.rate, length: clip.duration,
                          pxPerSec: pxPerSec, height: height)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        // tap and hold-to-move belong to the clip itself; the trim handles below sit outside it and keep
        // their own (bigger) touch area, which a touch shape on the whole tile would cut off
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .gesture(holdToMove)
        .overlay(alignment: .bottomLeading) {
            ForEach(clip.keyframes) { kf in
                Image(systemName: "diamond.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .shadow(color: .black.opacity(0.8), radius: 1.5)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .macPointer(.pointingHand)
                    .offset(x: CGFloat(rt.local(atSource: kf.t)) * pxPerSec - 11, y: -2)
                    .onTapGesture { onKeyframe(kf) }
            }
        }
        .overlay(alignment: .leading) {
            if let tr = trim { trimBand(tr, width: w) }
        }
        .overlay(alignment: .leading) {
            if let edge = rollEdge { rollBand(edge, width: w) }
        }
        .overlay(alignment: .leading) {
            // the handles sit outside the clip, so its first and last frames (and keyframes there) stay in view;
            // rolling, the clip on the other side of the cut is outlined too (it changes as well)
            // (Mac: just the frame, the edges are grabbed inside the clip, see `MacTimeline.zone`)
            if Device.mac {
                if selected || rollEdge != nil {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(edgeAtLimit ? Color.red : Theme.accent, lineWidth: 3)
                        .frame(width: w, height: height)
                        .allowsHitTesting(false)
                }
            } else if selected || rollEdge != nil {
                let color = edgeAtLimit ? Color.red : Theme.accent
                HStack(spacing: 0) {
                    if lead && selected { handle(leading: true) } else { Color.clear.frame(width: handleW, height: height).allowsHitTesting(false) }
                    Rectangle().fill(.clear).frame(width: w, height: height)
                        .overlay(alignment: .top) { Rectangle().fill(color).frame(height: 2.5) }
                        .overlay(alignment: .bottom) { Rectangle().fill(color).frame(height: 2.5) }
                        .allowsHitTesting(false)
                    if trail && selected { handle(leading: false).helperAnchor(HelperAnchor.editorTrim) } else { Color.clear.frame(width: handleW, height: height).allowsHitTesting(false) }
                }
                .offset(x: -handleW)
            }
        }
        .overlay(alignment: rollEdge == true ? .topLeading : .topTrailing) {
            // rolling: what each clip gains (lime) or gives up (white)
            if let edge = rollEdge {
                let change = edge ? -rollDelta : rollDelta
                Text(verbatim: Fmt.delta(change))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(change >= 0 ? Theme.accent : Color.white, in: Capsule())
                    .fixedSize()
                    .offset(x: edge ? 14 : -14, y: -24)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: trim?.leading == true ? .topLeading : .topTrailing) {
            if let tr = trim {
                // the pencil: a second tap anywhere types the length exactly
                HStack(spacing: 3) {
                    Text(verbatim: Fmt.delta(clip.duration - tr.startDuration))
                    Image(systemName: "pencil").font(.system(size: 9, weight: .heavy))
                }
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.accent, in: Capsule())
                    .fixedSize()
                    .offset(x: tr.leading ? -6 : 6, y: -24)
            }
        }
        .overlay {
            if lifted { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2) }
        }
        .disabledLook(clip.isOff)
        .scaleEffect(lifted ? 1.06 : 1)
        .shadow(color: .black.opacity(lifted ? 0.7 : 0), radius: lifted ? 8 : 0, y: lifted ? 4 : 0)
    }

    /// The filmstrip's frames sit on a grid tied to the footage, not to the clip's left edge: moving the head
    /// (trim, roll) reveals or hides frames at the edge while the rest stay where they are.
    private func filmstrip(width w: CGFloat) -> Filmstrip {
        let rt = clip.retime
        // cap the thumbnail count on long clips (from the whole file, so it doesn't change while trimming)
        let slot: CGFloat = max(36, CGFloat(clip.sourceDuration) * pxPerSec / 250)
        let slotSec = Double(slot / max(pxPerSec, 0.001))
        let speed0 = max(rt.speed(atLocal: 0), 0.01)
        let phaseSec = (clip.inPoint / speed0).truncatingRemainder(dividingBy: slotSec)
        let phase = CGFloat(phaseSec) * pxPerSec
        let n = max(1, Int(((w + phase) / slot).rounded(.up)))
        let lo = clip.inPoint, hi = clip.outPoint
        return Filmstrip(slot: slot, phase: phase, count: n) { k in
            let t = rt.source(atLocal: (Double(k) + 0.5) * slotSec - phaseSec)
            return min(max(t, lo), hi)
        }
    }

    struct Filmstrip {
        let slot: CGFloat
        let phase: CGFloat
        let count: Int
        let time: (Int) -> Double
    }

    /// Hold, then slide to move the clip. A UIKit long press, so a normal swipe still scrolls the strip.
    private var holdToMove: HoldToDrag {
        HoldToDrag(
            onBegan: { x in
                guard trim == nil, dragging == nil else { return }
                holding = true
                onReorder(.began, 0, x)
            },
            onChanged: { dx, x in if holding { onReorder(.changed, dx, x) } },
            onEnded: {
                if holding {
                    holding = false
                    onReorder(.ended, 0, 0)
                }
            },
            // only a selected clip (or Stack) moves: a slow drag along the timeline must never pick one up.
            // `selected` turns false as soon as the move starts (no handles while moving), so the hold keeps itself
            // on while it is going: switching it off mid-hold cancelled it without an end, and the move stayed stuck
            // (tester, 1.3: the clip went white, wouldn't move, and the editor froze until the project was reopened)
            // Mac: the whole row takes the mouse (`MacRowDrag`)
            enabled: !Device.mac && (selected || holding))
    }

    /// The clip's own sound as a waveform along its bottom edge (AUD-03), like the sound rows draw theirs: it
    /// follows trims, speed (curves too) and fades; dim when the clip is muted. Nothing for a clip without sound.
    @ViewBuilder
    private func clipWave(_ w: CGFloat) -> some View {
        // Mac (block 28): the sound has a row of its own under the clips (`LinkedSoundLane`)
        if showFrames, !Device.mac, !clip.still, w > 12, let peaks = waves.peaks(clip.mediaFile), !peaks.isEmpty {
            let f = clip.fades
            let len = max(clip.duration, 0.01)
            let full = CGFloat(clip.duration) * pxPerSec
            let band = max(12, (height * 0.3).rounded())
            WaveformShape(peaks: peaks, from: 0, length: 0, fadeIn: f.in / len, fadeOut: f.out / len, retime: clip.retime)
                .fill(Color.white.opacity(clip.volume < 0.01 ? 0.3 : 0.85))
                .frame(width: full, height: band)
                .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: w, height: band, alignment: .leading)
                .clipped()
                .allowsHitTesting(false)
        }
    }

    /// The clip's sound fades as ramps at its ends (none on a muted clip).
    @ViewBuilder
    private func clipFades(_ w: CGFloat) -> some View {
        let f = clip.fades
        if clip.volume > 0.001, f.in > 0.01 || f.out > 0.01 {
            FadeRamp(fadeIn: CGFloat(f.in) * pxPerSec, fadeOut: CGFloat(f.out) * pxPerSec)
                .frame(width: w, height: height)
        }
    }

    private var edgeAtLimit: Bool { rollEdge != nil ? rollAtLimit : trim?.atLimit == true }

    /// Rolling: the stretch of footage that changed hands, drawn on the clip that took it over.
    @ViewBuilder
    private func rollBand(_ edgeIsHead: Bool, width w: CGFloat) -> some View {
        let bw = min(abs(CGFloat(rollDelta)) * pxPerSec, w)
        let gains = edgeIsHead ? rollDelta < 0 : rollDelta > 0
        if gains && bw > 1 {
            Rectangle()
                .fill(Theme.accent.opacity(0.22))
                .overlay(Rectangle().strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .frame(width: bw, height: height)
                .offset(x: edgeIsHead ? 0 : w - bw)
                .allowsHitTesting(false)
        }
    }

    /// Shows how much is being cut away (red) or added (lime) compared to where the edge started.
    @ViewBuilder
    private func trimBand(_ tr: TrimState, width w: CGFloat) -> some View {
        let delta = clip.duration - tr.startDuration
        let bw = abs(CGFloat(delta)) * pxPerSec
        if bw > 1 {
            let x: CGFloat = tr.leading ? (delta < 0 ? -bw : 0) : (delta < 0 ? w : w - bw)
            let color = delta < 0 ? Color.red : Theme.accent
            Rectangle()
                .fill(color.opacity(delta < 0 ? 0.3 : 0.22))
                .overlay(Rectangle().strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .frame(width: bw, height: height)
                .offset(x: x)
                .allowsHitTesting(false)
        }
    }

    private func handle(leading: Bool) -> some View {
        // rolling: the handle sits on the cut, rounded on both sides, as it works on both clips
        let onCut = rollEdge == leading
        let otherEnd = rollEdge != nil && !onCut
        let outer: CGFloat = 6
        return UnevenRoundedRectangle(topLeadingRadius: leading || onCut ? outer : 0, bottomLeadingRadius: leading || onCut ? outer : 0,
                                      bottomTrailingRadius: !leading || onCut ? outer : 0, topTrailingRadius: !leading || onCut ? outer : 0)
            .fill(edgeAtLimit ? Color.red : Theme.accent)
            .frame(width: onCut ? handleW + 6 : handleW, height: height)
            .frame(width: handleW)
            .overlay {
                HStack(spacing: -4) {
                    if onCut || leading {
                        Image(systemName: "chevron.compact.left")
                    }
                    if onCut || !leading {
                        Image(systemName: "chevron.compact.right")
                    }
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.black)
            }
            .offset(x: onCut ? (leading ? handleW / 2 : -handleW / 2) : 0)
            .opacity(otherEnd ? 0.3 : 1)
            .contentShape(OutsetX(dx: 12))   // wider sideways, never above or below the clip
            .macPointer(.resizeLeftRight)
            .highPriorityGesture(handleGesture(leading: leading))
            .onChange(of: handleDown) { _, down in
                // the touch was cancelled: end what it started, like letting go
                if !down, dragging == leading { finishHandle(leading: leading, x: lastX) }
            }
    }

    /// Drag a handle to trim. Hold it still first (with a clip on the other side) and the drag rolls the cut.
    private func handleGesture(leading: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($handleDown) { _, down, _ in down = true }
            .onChanged { v in
                lastTranslation = v.translation.width
                lastX = v.location.x
                if dragging == nil {
                    dragging = leading
                    rolling = false
                    handleMoved = false
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onTrim(leading, .began, 0, v.location.x)
                    if leading ? rollLead : rollTrail { startHoldTimer(leading: leading) }
                }
                if abs(v.translation.width) > 6 && !handleMoved && !rolling {
                    handleMoved = true
                    holdTimer?.invalidate()
                    holdTimer = nil
                }
                // Head: dragging right shortens. Tail: dragging right lengthens. Roll: right moves the cut right.
                let d = Double(v.translation.width / pxPerSec)
                if rolling {
                    onRoll(leading, .changed, d - rollFrom, v.location.x)
                } else {
                    onTrim(leading, .changed, d, v.location.x)
                }
            }
            .onEnded { v in finishHandle(leading: leading, x: v.location.x) }
    }

    /// The finger left the handle (or the touch was cancelled): the trim or roll ends, once.
    private func finishHandle(leading: Bool, x: CGFloat) {
        guard dragging == leading else { return }
        holdTimer?.invalidate()
        holdTimer = nil
        dragging = nil
        if rolling {
            rolling = false
            onRoll(leading, .ended, 0, x)
        } else {
            onTrim(leading, .ended, 0, x)
        }
    }

    private func startHoldTimer(leading: Bool) {
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.rollHold, repeats: false) { _ in
            Task { @MainActor in
                holdTimer = nil
                guard dragging == leading, !handleMoved, !rolling else { return }
                rolling = true
                rollFrom = Double(lastTranslation / pxPerSec)
                onRoll(leading, .began, 0, lastX)
            }
        }
    }
}

/// One caption track under the clips. Once it is selected (tap a line), its lines can be held and moved, the
/// tapped line's ends dragged, and a line held and pulled down into the layers becomes a text with the captions' look.
struct CaptionLane: View {
    /// Mac: redrawn when the timeline zooms (block 28, `EditorModel.pxPerSec`).
    @ObservedObject private var zoom = TimelineZoom.shared
    @ObservedObject var model: EditorModel
    let track: Int
    /// How far down the layer rows are (a line pulled down past this becomes a text).
    var layersHeight: CGFloat = 30
    @State private var dragStart: (id: UUID, start: Double, end: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?
    @State private var lift: CGFloat = 0
    @State private var grab = GrabPoint()

    /// Mac: 50 points on the screen, so a caption's words can be read in the timeline.
    static var height: CGFloat { Device.mac ? TimelineRows.row(50) : 18 }

    private var captions: Captions? { model.project.captionTracks.indices.contains(track) ? model.project.captionTracks[track] : nil }
    private var selected: Bool { model.captionsSelected && model.project.activeCaption == track }
    /// Pulled down into the layers far enough to turn into a text.
    private var lifted: Bool { lift > max(20, layersHeight) }

    var body: some View {
        // follows the playhead: since 1.5 the time is on `model.clock`, which doesn't redraw the editor
        PlayheadReader(clock: model.clock) { _ in timedBody }
    }

    @ViewBuilder private var timedBody: some View {
        let px = model.pxPerSec
        let cues = captions?.cues ?? []
        let total = cues.last?.end ?? 0
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: CGFloat(total) * px, height: Self.height)
            // only the lines near the playhead (the strip is always centered on it), unless the captions are
            // selected for editing: every line of a long video was built again on every playback tick (1.4.1).
            // Mac: every line (the playhead can be anywhere in the strip, and playing doesn't draw the lane again)
            let reach = Double(2000 / max(px, 0.001))
            let now = model.currentTime
            ForEach(Device.mac || selected || dragStart != nil ? cues : cues.filter { $0.end >= now - reach && $0.start <= now + reach }) { cue in
                block(cue, px: px)
            }
            // picking where captions go: this track, over the part they will cover
            if model.captionTrackPick?.choice == track, model.captionTrackPick != nil, let r = model.captionTrackPickRange {
                CaptionPickMark(range: r, px: px)
            }
        }
        .opacity(captions?.isOff == true ? 0.35 : 1)
        .onChange(of: model.laneAuto) { apply() }
        // the captions let go while a line's edge or the line was held: end that drag (its view went away and never
        // told us, which froze the timeline's scrolling)
        .onChange(of: selected) { _, on in if !on && dragStart != nil { finish() } }
        .onDisappear { if dragStart != nil { finish() } }
        // the playhead left the picked line (it stays on the track), or reached a neighbour while merging
        .onChange(of: model.currentTime) { old, new in
            if selected && dragStart == nil { model.captionPlayheadMoved(from: old, to: new) }
        }
    }

    private func block(_ cue: CaptionCue, px: CGFloat) -> some View {
        let on = model.currentTime >= cue.start && model.currentTime < cue.end
        let tapped = selected && model.tappedCue == cue.id
        let moving = dragStart?.id == cue.id
        let width: CGFloat = max(4, CGFloat(cue.end - cue.start) * px - 1)
        let role = mergeRole(cue)
        // merging: the picked line full lime, the two it can join a dimmer lime (so they read apart), the rest faded
        let lit = (on || tapped) && role != .target
        // Mac (block 33): a line's color (its own, else its track's) instead of the faint lime
        let tint = Device.mac ? model.project.color(ofCue: cue, track: track) : nil
        let fill: Color = role == .target ? Theme.accent.opacity(0.45) : lit ? Theme.accent
            : (tint?.color ?? Theme.accent).opacity(tint != nil ? (selected ? 0.75 : 0.55) : (selected ? 0.4 : 0.22))
        return label(cue, width: width, on: on, dark: lit, px: px)
            .frame(width: width, height: Self.height, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 1))
            .overlay {
                // merging: the lines it can join wear a dashed white edge
                if role == .target {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                }
            }
            .clipped()
            .opacity(role == .dim ? 0.25 : 1)
            .overlay(alignment: .leading) {
                // no ends to drag while merging
                // (Mac: the ends are grabbed inside the line)
                if tapped && model.mergePick == nil && !Device.mac {
                    HStack(spacing: 0) {
                        edge(cue, leading: true, px: px)
                        Color.clear.frame(width: max(4, CGFloat(cue.end - cue.start) * px - 1)).allowsHitTesting(false)
                        edge(cue, leading: false, px: px)
                    }
                    .offset(x: -LaneEdge.width)
                }
            }
            .overlay(alignment: .topLeading) {
                if moving && lifted {
                    Label(loc("Text"), systemImage: "textformat")
                        .font(.system(size: 10, weight: .heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.white, in: Capsule())
                        .fixedSize()
                        .offset(y: 20)
                }
            }
            .contentShape(OutsetX(dx: tapped && model.mergePick == nil && !Device.mac ? LaneEdge.width + 8 : 0))
            .modifier(EdgePointer(width: width))
            .macMenu { CaptionContextMenu(model: model, cue: cue, track: track) }
            .onTapGesture {
                switch role {
                case .none: model.selectInPlace { model.tapCaption(cue, track: track) }
                case .target: model.finishMerge(with: cue.id)
                case .source, .dim: model.mergePick = nil
                }
            }
            .gesture(HoldToDrag(
                onBegan: { x in
                    // Mac: a line can be dragged without selecting the captions first
                    guard selected || Device.mac, model.mergePick == nil else { return }
                    if !selected || model.tappedCue != cue.id { model.selectInPlace { model.tapCaption(cue, track: track) } }
                    dragStart = (cue.id, cue.start, cue.end)
                    active = (cue.id, LaneDragMode.at(grab.x, width: width), 0)
                    lift = 0
                    model.laneDragBegan(x)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                },
                onChanged: { dx, x in
                    guard active?.id == cue.id else { return }
                    active?.dx = dx
                    model.laneDragMoved(x)
                    apply()
                },
                onEnded: { finish() },
                onVertical: { dy in
                    guard active?.id == cue.id, active?.mode == .move else { return }
                    let was = lifted
                    lift = max(0, dy)
                    if was != lifted { UISelectionFeedbackGenerator().selectionChanged() }
                },
                pressedAt: { grab.x = $0 }))
            .disabledLook(cue.disabled == true)
            .offset(x: CGFloat(cue.start) * px, y: moving ? lift : 0)
            .shadow(color: .black.opacity(moving ? 0.5 : 0), radius: 6, y: 3)
            .zIndex(moving ? 2 : (tapped ? 1 : 0))
    }

    /// Room for every word at the time it is said: each word sits where it starts (pushed right only as far as
    /// the word before needs), on the line under the playhead the word being said is lit and the rest faded.
    /// Too tight for that: the line under the playhead shows the word being said with its neighbours, the others
    /// their text from the start.
    @ViewBuilder
    private func label(_ cue: CaptionCue, width: CGFloat, on: Bool, dark: Bool, px: CGFloat) -> some View {
        let flat = cue.text.replacingOccurrences(of: "\n", with: " ")
        let fits = LaneText.width(flat) + 8 <= width
        if on, cue.words.count > 1, !fits {
            spoken(cue, width: width, px: px)
        } else if fits, cue.words.count > 1, let xs = wordSpots(cue, width: width, px: px) {
            timedWords(cue, xs, width: width, on: on, dark: dark)
        } else {
            Text(flat)
                .font(LaneText.font)
                .foregroundStyle(dark ? .black : .white.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
    }

    enum MergeRole { case none, source, target, dim }

    /// Merging (Merge tapped): the picked line, the neighbours it can join, everything else dimmed.
    private func mergeRole(_ cue: CaptionCue) -> MergeRole {
        guard let pick = model.mergePick else { return .none }
        guard selected else { return .dim }
        if cue.id == pick { return .source }
        return model.mergeNeighbours.contains(cue.id) ? .target : .dim
    }

    /// Where each word goes in the block (nil: they don't all fit at their times).
    private func wordSpots(_ cue: CaptionCue, width: CGFloat, px: CGFloat) -> [CGFloat]? {
        var xs: [CGFloat] = []
        xs.reserveCapacity(cue.words.count)
        var end: CGFloat = 4
        for w in cue.words {
            let at: CGFloat = CGFloat(w.start - cue.start) * px
            let x: CGFloat = max(at, end)
            xs.append(x)
            end = x + LaneText.width(w.text) + 4
        }
        return end <= width ? xs : nil
    }

    private func timedWords(_ cue: CaptionCue, _ xs: [CGFloat], width: CGFloat, on: Bool, dark: Bool) -> some View {
        let t = model.currentTime
        let lit: Int? = on ? cue.words.lastIndex { $0.start <= t } : nil
        return ZStack(alignment: .leading) {
            ForEach(Array(cue.words.enumerated()), id: \.offset) { i, w in
                Text(verbatim: w.text)
                    .font(LaneText.font)
                    .foregroundStyle(wordColor(i, lit: lit, on: on, dark: dark))
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: xs[i])
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private func wordColor(_ i: Int, lit: Int?, on: Bool, dark: Bool) -> Color {
        if on { return Color.black.opacity(i == lit ? 1 : 0.4) }
        return dark ? .black : .white.opacity(0.85)
    }

    private func spoken(_ cue: CaptionCue, width: CGFloat, px: CGFloat) -> some View {
        let t = model.currentTime
        let ws = cue.words
        let k = ws.lastIndex { $0.start <= t } ?? 0
        let prev: String? = k > 0 ? ws[k - 1].text : nil
        let next: String? = k + 1 < ws.count ? ws[k + 1].text : nil
        let gap: CGFloat = 3
        let prevW: CGFloat = prev.map { LaneText.width($0) + gap } ?? 0
        let curW: CGFloat = LaneText.width(ws[k].text)
        let nextW: CGFloat = next.map { LaneText.width($0) + gap } ?? 0
        let total: CGFloat = prevW + curW + nextW
        let playX: CGFloat = CGFloat(t - cue.start) * px
        let wanted: CGFloat = playX - prevW - curW / 2
        let x: CGFloat = max(4, min(wanted, width - total - 4))
        return HStack(spacing: gap) {
            if let prev { Text(prev).opacity(0.4) }
            Text(ws[k].text)
            if let next { Text(next).opacity(0.4) }
        }
        .font(LaneText.font)
        .foregroundStyle(.black)
        .lineLimit(1)
        .fixedSize()
        .offset(x: x)
        .frame(width: width, alignment: .leading)
    }

    private func edge(_ cue: CaptionCue, leading: Bool, px: CGFloat) -> some View {
        LaneEdge(leading: leading, height: Self.height)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { v in
                        if dragStart == nil {
                            dragStart = (cue.id, cue.start, cue.end)
                            model.laneDragBegan(v.location.x)
                        }
                        active = (cue.id, leading ? .head : .tail, v.translation.width)
                        model.laneDragMoved(v.location.x)
                        apply()
                    }
                    .onEnded { _ in finish() }
            )
    }

    private func apply() {
        guard let a = active, let d = dragStart else { return }
        let dt = Double(a.dx / model.pxPerSec) + model.laneAuto
        switch a.mode {
        case .move:
            let s = lifted ? d.start + dt : model.snapMove(start: d.start + dt, length: d.end - d.start, .caption, id: d.id)
            // pulled up into the layers: the line itself stays where it was
            if lifted { model.cueTiming(track: track, d.id, start: d.start, end: d.end, done: false); return }
            model.cueTiming(track: track, d.id, start: s, end: s + (d.end - d.start), done: false)
        case .head:
            model.cueTiming(track: track, d.id, start: model.snapEdge(d.start + dt, .caption, id: d.id), end: d.end, done: false)
        case .tail:
            model.cueTiming(track: track, d.id, start: d.start, end: model.snapEdge(d.end + dt, .caption, id: d.id), done: false)
        }
    }

    private func finish() {
        guard let d = dragStart else { return }
        let toText = active?.mode == .move && lifted
        let at = d.start + Double((active?.dx ?? 0) / model.pxPerSec) + model.laneAuto
        if let cur = captions?.cues.first(where: { $0.id == d.id }) {
            model.cueTiming(track: track, d.id, start: toText ? d.start : cur.start, end: toText ? d.end : cur.end, done: true)
        }
        let textAt = toText ? model.snapMove(start: at, length: d.end - d.start, .overlay, id: d.id) : 0
        dragStart = nil
        active = nil
        lift = 0
        model.laneDragEnded()
        if toText { model.cueToText(track: track, d.id, at: textAt) }
    }
}

/// A trim handle on the end of a block in a lane: outside the block, lime, rounded on its outer side.
/// A touch area wider than the view on both sides (the trim edges that sit just outside a block).
struct OutsetX: Shape {
    var dx: CGFloat
    func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -dx, dy: 0)) }
}

struct LaneEdge: View {
    static let width: CGFloat = 11
    let leading: Bool
    let height: CGFloat

    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: leading ? 5 : 0, bottomLeadingRadius: leading ? 5 : 0,
                               bottomTrailingRadius: leading ? 0 : 5, topTrailingRadius: leading ? 0 : 5)
            .fill(Theme.accent)
            .frame(width: Self.width, height: height)
            .overlay(Capsule().fill(.black.opacity(0.7)).frame(width: 2, height: max(6, height * 0.42)))
            .contentShape(OutsetX(dx: 8))
            .macPointer(.resizeLeftRight)
    }
}

/// An animated GIF's loop ends: faint lines across the clip or layer (its edges snap to them).
struct LoopMarks: View {
    /// Where its footage's first frame would be, from the block's start (timeline seconds, usually <= 0).
    let origin: Double
    let loop: Double
    let rate: Double
    let length: Double
    let pxPerSec: CGFloat
    let height: CGFloat

    var body: some View {
        let step = CGFloat(loop / max(rate, 0.01)) * pxPerSec
        // zoomed far out the lines would only blur into each other
        let ends = step < 5 ? [] : GifLoop.ends(origin: origin, loop: loop, rate: rate, from: 0, to: length)
        ZStack(alignment: .leading) {
            ForEach(Array(ends.enumerated()), id: \.offset) { _, t in
                Rectangle()
                    .fill(.white.opacity(0.55))
                    .frame(width: 1, height: height)
                    .shadow(color: .black.opacity(0.5), radius: 0.5)
                    .offset(x: CGFloat(t) * pxPerSec - 0.5)
            }
        }
        .frame(height: height, alignment: .leading)
        .allowsHitTesting(false)
    }
}

/// What a finger does to a block in a lane.
enum LaneDragMode {
    case move, head, tail

    /// Mac: what a drag from `x` points into a block `width` wide does (iPhone and iPad: a held block moves).
    static func at(_ x: CGFloat, width: CGFloat) -> LaneDragMode {
        guard Device.mac else { return .move }
        let e = min(MacTimeline.edge, width / 4)
        return x < e ? .head : x > width - e ? .tail : .move
    }
}

/// Where in a block the mouse was pressed (a box: read right after it is set).
final class GrabPoint { var x: CGFloat = 0 }

/// The edge a dragged block snapped to: a soft lime line down the whole timeline.
struct SnapLine: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0), Theme.accent.opacity(0.28), Theme.accent.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
            Rectangle().fill(Theme.accent.opacity(0.9)).frame(width: 2)
        }
        .frame(maxHeight: .infinity)
    }
}

/// Long press that keeps reporting the finger after it fires (UIKit, so it plays nicely with scrolling).
struct HoldToDrag: UIGestureRecognizerRepresentable {
    var onBegan: (CGFloat) -> Void
    var onChanged: (_ dx: CGFloat, _ x: CGFloat) -> Void
    var onEnded: () -> Void
    /// Vertical movement too (overlay blocks change rows).
    var onVertical: ((_ dy: CGFloat) -> Void)? = nil
    /// Off while picking what to apply settings to (nothing moves meanwhile).
    var enabled = true
    /// Mac: where in the block the mouse was pressed, just before `onBegan` (near an end: a trim).
    var pressedAt: ((_ x: CGFloat) -> Void)? = nil

    final class Coordinator {
        var startX: CGFloat = 0
        var startY: CGFloat = 0
        var pressLocal: CGFloat = 0
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    /// iPhone and iPad: hold first, so a swipe still scrolls. Mac: the drag starts as soon as the mouse moves.
    func makeUIGestureRecognizer(context: Context) -> UIGestureRecognizer {
        let g: UIGestureRecognizer
        if Device.mac {
            g = MouseDragRecognizer()
        } else {
            let p = UILongPressGestureRecognizer()
            p.minimumPressDuration = 0.18
            p.allowableMovement = 10
            g = p
        }
        g.cancelsTouchesInView = false
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: UIGestureRecognizer, context: Context) {
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: UIGestureRecognizer, context: Context) {
        let mouse = g as? MouseDragRecognizer
        // Mac: across the timeline, not the window (its edges are where the strip slides on)
        let left = mouse == nil ? 0 : TimelineZoom.shared.viewLeft
        let at = mouse?.here ?? g.location(in: g.view?.window)
        let loc = CGPoint(x: at.x - left, y: at.y)
        let x = loc.x
        switch g.state {
        case .began:
            context.coordinator.startX = mouse.map { $0.press.x - left } ?? x
            context.coordinator.startY = mouse?.press.y ?? loc.y
            context.coordinator.pressLocal = context.converter.localLocation.x - (mouse?.moved.width ?? 0)
            pressedAt?(context.coordinator.pressLocal)
            onBegan(x)
        case .changed:
            onChanged(x - context.coordinator.startX, x)
            onVertical?(loc.y - context.coordinator.startY)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }
}

/// Texts, pictures and videos above the clips, in rows (the higher row is drawn on top): tap to select (again to
/// deselect), hold and slide to move (up / down to another row), drag the ends to trim. Edges snap, and at the
/// screen edge the strip keeps scrolling.
struct OverlayLane: View {
    @ObservedObject var model: EditorModel
    /// Mac: redrawn when the timeline zooms (block 28, `EditorModel.pxPerSec`).
    @ObservedObject private var zoom = TimelineZoom.shared
    /// Layer thumbnails: a video's frame from the filmstrip frames, a picture shrunk (1.5).
    @ObservedObject private var thumbs = ThumbnailCache.shared
    @ObservedObject private var pictures = LayerThumbs.shared
    /// Video layers' own sound (iOS 1.5 26).
    @ObservedObject private var waves = WaveformCache.shared
    @State private var dragStart: (start: Double, duration: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?
    /// Held block moving up / down: how far, and which row it would land in.
    @State private var lift: (id: UUID, dy: CGFloat)?
    @State private var grab = GrabPoint()
    /// A finger on an edge handle. Resets by itself when the system cancels the touch (onEnded doesn't run then),
    /// so the trim ends and the editor's touch lock lets go.
    @GestureState private var edgeDown = false
    /// The precise trim popup took over the held edge: it does nothing until the finger lifts.
    @State private var handedOver: UUID?
    /// Mac: the layer something is dragged over.
    @State private var dropLayer: UUID?

    /// Mac: 44 points on the screen (taller with the rows' zoom), so a text reads like a row of its own.
    static var rowHeight: CGFloat { Device.mac ? TimelineRows.row(44) : 22 }
    static var rowStep: CGFloat { rowHeight + 3 }

    /// Rows times their height, with the 3 pt gaps between them (one row per track).
    static func height(_ list: [Overlay]) -> CGFloat {
        let n = CGFloat(max(1, Set(list.map { $0.track ?? 0 }).count))
        return list.isEmpty ? 0 : n * rowHeight + (n - 1) * 3
    }

    var body: some View {
        let _ = ZoomBench.count("layers")
        let px = model.pxPerSec
        let rows = model.project.overlayRows()
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                let key = Project.layerKey(row: r, of: rows.count)
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: CGFloat(model.duration) * px, height: Self.rowHeight)
                    ForEach(row) { o in block(o, px: px, row: r, rows: rows.count) }
                }
                // track headers: a hidden row fades, a locked one takes no clicks or drags
                .opacity(model.project.trackState(key).isHidden ? 0.35 : 1)
                .allowsHitTesting(!model.trackLocked(key))
                .overlay { LockedRowCatcher(model: model, key: key) }
                .zIndex(lift.map { l in row.contains { $0.id == l.id } ? 1 : 0 } ?? 0)
            }
        }
        .overlay(alignment: .topLeading) { landingMark(rows.count, px: px) }
        .onChange(of: model.laneAuto) { apply() }
        .onDisappear { if let a = active { finish(a.id) } }
        // the block let go mid-drag (its trim edge went away with the selection): end the drag so the timeline scrolls
        .onChange(of: model.selectedOverlayID) { _, id in if let a = active, a.id != id { finish(a.id) } }
        .onChange(of: edgeDown) { _, down in
            guard !down else { return }
            handedOver = nil
            if let a = active, a.mode != .move { finish(a.id) }
        }
        // a second tap opened the precise popup: the drag is over here (the popup has the values)
        .onChange(of: model.preciseTrim?.id) { _, id in
            if let id, let a = active, a.id == id, a.mode != .move {
                handedOver = id
                dragStart = nil
                active = nil
                model.laneDragEnded()
            }
        }
    }

    /// Where a block held and moved up / down lands: a new row between the others, or below / above them all.
    private func target(_ dy: CGFloat, from row: Int, rows: Int) -> Int {
        min(max(row + Int((dy / Self.rowStep).rounded()), -1), rows)
    }

    /// Mac (block 28): pulled down from `row` by `dy` past the lowest layer row and into the clips' row below.
    static func intoMain(_ dy: CGFloat, from row: Int, rows: Int) -> Bool {
        // the bottom of the lowest row, then the gap, then a quarter into the clips
        let toClips = CGFloat(rows - row) * rowStep - rowHeight / 2 + LaneLayout.gap + LaneLayout.strip * 0.25
        return dy > toClips
    }

    @ViewBuilder
    private func landingMark(_ rows: Int, px: CGFloat) -> some View {
        if let l = lift, let o = model.project.overlays.first(where: { $0.id == l.id }) {
            let row = model.project.overlayRows().firstIndex { $0.contains { $0.id == l.id } } ?? 0
            let t = target(l.dy, from: row, rows: rows)
            if t != row {
                // a lime line where it will land (a new row when it sits between rows, or past either end)
                let y = t < 0 ? -2 : t >= rows ? CGFloat(rows) * Self.rowStep - 2 : CGFloat(t) * Self.rowStep + Self.rowHeight / 2
                Capsule().fill(Theme.accent)
                    .frame(width: max(10, CGFloat(o.duration) * px), height: 3)
                    .offset(x: CGFloat(o.start) * px, y: y)
                    .allowsHitTesting(false)
            }
        }
    }

    private static let textTint = Color(red: 0.55, green: 0.35, blue: 1)
    private static let mediaTint = Color(red: 0.3, green: 0.52, blue: 1)

    /// Adjustment layers: grey with diagonal stripes, so they never read as a picture or a text.
    private static let adjustTint = Color(white: 0.3)

    /// Mac (block 28): videos and pictures show their frames in every row, like the clips in V1.
    static func showsFrames(_ o: Overlay) -> Bool {
        guard Device.mac else { return false }
        switch o.kind {
        case .video, .image: return true
        default: return false
        }
    }

    /// `tint` (Mac, block 33): the layer's color (its own, else its row's).
    @ViewBuilder
    private func blockFill(_ o: Overlay, selected: Bool, tint: TrackColor? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        if Self.showsFrames(o) {
            LayerFilmstrip(overlay: o, px: model.pxPerSec, height: Self.rowHeight)
                .background(tint.map { $0.color.opacity(0.85) } ?? ClipTile.tint(o.kind.mediaFile ?? ""))
                .overlay { if let tint { tint.color.opacity(0.3) } }
                .overlay(alignment: .bottom) { if let tint { Rectangle().fill(tint.color).frame(height: 3) } }
                .clipShape(shape)
                .overlay { shape.strokeBorder(selected ? Theme.accent : .white.opacity(0.22), lineWidth: selected ? 3 : 1) }
        } else if o.isAdjustment {
            let ink: Color = selected ? .black.opacity(0.16) : .white.opacity(0.1)
            shape.fill(selected ? Theme.accent : tint.map { $0.color.opacity(0.5) } ?? Self.adjustTint)
                .overlay { DiagonalStripes(gap: 7).stroke(ink, lineWidth: 2.5).clipShape(shape) }
        } else if let tint, !selected {
            shape.fill(tint.color.opacity(0.85))
                .overlay { shape.strokeBorder(tint.color, lineWidth: 1) }
        } else {
            shape.fill(selected ? Theme.accent : (o.isText ? Self.textTint : Self.mediaTint).opacity(0.45))
        }
    }

    private func block(_ o: Overlay, px: CGFloat, row: Int, rows: Int) -> some View {
        // picking what to apply settings to: nothing can be trimmed or moved meanwhile
        let slipping = model.slip?.id == o.id
        let selected = o.id == model.selectedOverlayID && model.pick == nil && model.slip == nil
        let w = max(10, CGFloat(o.duration) * px)
        // in a closed Stack: it moves with the Stack, not on its own
        let owner = model.layerStack(o.id)
        let locked = owner.map { !$0.open } ?? false
        let tint = Device.mac ? model.project.color(ofLayer: o, row: Project.layerKey(row: row, of: rows)) : nil
        let thumb = w > 26 ? layerThumb(o) : nil
        return HStack(spacing: 4) {
            if let thumb {
                // what the layer shows, so you see what you are editing (1.5)
                Image(uiImage: thumb).resizable().scaledToFill()
                    .frame(width: min(34, max(14, (Self.rowHeight - 4) * CGFloat(o.aspect ?? 1))), height: Self.rowHeight - 4)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(.leading, -3)
            }
            if owner != nil { Image(systemName: "square.stack.3d.up.fill").font(.system(size: TimelineRows.label(8), weight: .bold)) }
            Image(systemName: o.icon).font(.system(size: TimelineRows.label(9), weight: .bold))
            // a text shows its words; the others their kind, in the app's language
            Text(o.isText ? o.title.replacingOccurrences(of: "\n", with: " ") : loc(o.title))
                .font(.system(size: TimelineRows.label(9), weight: .bold)).lineLimit(1)
        }
        .foregroundStyle((selected || slipping) && !Self.showsFrames(o) ? .black
                         : (tint.map { !$0.dark } == true && !Self.showsFrames(o) && !o.isAdjustment ? .black : .white))
        // over frames (Mac): the name on a dark tag so it reads on any picture
        .padding(.horizontal, Self.showsFrames(o) ? 4 : 0).padding(.vertical, Self.showsFrames(o) ? 1 : 0)
        .background { if Self.showsFrames(o) { RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.6)) } }
        .padding(.horizontal, Self.showsFrames(o) ? 3 : 5)
        .frame(width: w, height: Self.rowHeight, alignment: Self.showsFrames(o) ? .topLeading : .leading)
        .padding(.top, Self.showsFrames(o) ? 3 : 0)
        .frame(width: w, height: Self.rowHeight, alignment: .topLeading)
        .background { blockFill(o, selected: selected || slipping, tint: tint) }
        .overlay {
            // slipping: the file slides under the block (red at either end of the file)
            if slipping {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(model.slip?.atLimit == true ? Color.red : Color.white, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) { layerWave(o, width: w, px: px, dark: selected || slipping) }
        .clipped()
        .overlay(alignment: .leading) {
            // keyframes
            ZStack(alignment: .leading) {
                ForEach(o.keys) { k in
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(selected ? .black : Theme.accent)
                        .offset(x: CGFloat(k.t) * px - 4)
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            if let l = o.gifLoop {
                LoopMarks(origin: o.footageOrigin - o.start, loop: l, rate: o.speed, length: o.duration,
                          pxPerSec: px, height: Self.rowHeight)
            }
        }
        .overlay(alignment: .leading) { trimGhost(o, px: px) }
        .overlay(alignment: .leading) {
            // (Mac: the ends are grabbed inside the block)
            if selected && !Device.mac {
                HStack(spacing: 0) {
                    edge(o, leading: true)
                    Color.clear.frame(width: w).allowsHitTesting(false)
                    edge(o, leading: false)
                }
                .offset(x: -LaneEdge.width)
            }
        }
        .overlay { if let pk = model.pick, pk.kind.picksLayers, !pk.kind.textsOnly || o.isText { PickMark(source: pk.source == o.id, picked: pk.picked.contains(o.id)) } }
        .overlay {
            // a layer of a Stack: framed like the Stack's clips (lime with the Stack selected, dashed when open)
            if model.pick == nil, let st = owner {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(model.selectedStackID == st.id ? Theme.accent : Color.white.opacity(0.9),
                                  style: StrokeStyle(lineWidth: 2, dash: st.open ? [5, 4] : []))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            // a clip being swiped up: its copy, dashed until the finger lets go
            if model.clipLift?.overlayID == o.id {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
        }
        // the edges sit outside the block: its touch area reaches out to them, or they would be cut off
        .contentShape(OutsetX(dx: selected && !Device.mac ? LaneEdge.width + 8 : 0))
        .modifier(EdgePointer(width: w))
        .overlay(alignment: .topLeading) {
            // a Stack of layers only (iOS 1.5 24): its open / close chip on its first layer
            if model.pick == nil, let st = owner, st.isLayersOnly, model.firstLayer(of: st) == o.id {
                Button { model.toggleStackOpen(st.id) } label: {
                    HStack(spacing: 2) {
                        Image(systemName: st.open ? "square.stack.3d.up" : "square.stack.3d.up.fill")
                        Image(systemName: st.open ? "lock.open.fill" : "lock.fill").font(.system(size: 7, weight: .heavy))
                    }
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(st.open ? .white : .black)
                    .padding(.horizontal, 4).frame(height: 15)
                    .background(st.open ? Color.black.opacity(0.65) : Color.white, in: RoundedRectangle(cornerRadius: 4))
                    .padding(2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc(st.open ? "Close stack" : "Open stack"))
            }
        }
        .macMenu { OverlayContextMenu(model: model, id: o.id) }
        // Mac: an effect or filter dragged from the workspace goes on the layer it is dropped on (1.4.1)
        .modifier(LayerDrop(model: model, id: o.id, px: px, target: $dropLayer))
        .overlay { if dropLayer == o.id { DropMark(inset: 0) } }
        .onTapGesture {
            if model.pick != nil { model.togglePick(o.id); return }
            // a closed Stack of layers only: a tap on any of its layers selects the Stack (like its clips would)
            if let st = owner, st.isLayersOnly, !st.open {
                model.selectInPlace { model.selectStack(model.selectedStackID == st.id && !Device.mac ? nil : st.id) }
                return
            }
            // tap 1 selects, tap 2 deselects (Mac: a click only ever selects)
            if selected { if !Device.mac { model.selectOverlay(nil) } } else { model.selectInPlace { model.selectOverlay(o.id) } }
        }
        .gesture(HoldToDrag(
            onBegan: { x in
                model.selectInPlace { model.selectOverlay(o.id) }
                dragStart = (o.start, o.duration)
                let mode = LaneDragMode.at(grab.x, width: w)
                active = (o.id, mode, 0)
                model.laneDragBegan(x)
                if mode != .move { model.laneTrimBegan(o.id, leading: mode == .head) }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            },
            onChanged: { dx, x in
                guard active?.id == o.id else { return }
                active?.dx = dx
                model.laneDragMoved(x)
                apply()
            },
            onEnded: {
                finish(o.id)
                let toMain = model.mainDropID == o.id
                model.mainDropID = nil
                if let l = lift, l.id == o.id {
                    let t = target(l.dy, from: row, rows: rows)
                    lift = nil
                    if toMain {
                        // Mac (block 28): down into V1, at the cut nearest to where it starts
                        model.selectInPlace { model.selectOverlay(o.id) }
                        model.moveOverlayToMainTrack(over: Device.mac)
                    } else if t != row {
                        model.moveOverlayRow(o.id, to: t)
                    }
                }
            },
            onVertical: { dy in
                guard active?.id == o.id, active?.mode == .move else { return }
                let was = lift.map { target($0.dy, from: row, rows: rows) }
                lift = (o.id, dy)
                if was != nil, was != target(dy, from: row, rows: rows) { UISelectionFeedbackGenerator().selectionChanged() }
                // Mac (block 28): a video pulled down past the lowest row goes into the clips' row (V1)
                let main = Device.mac && Self.intoMain(dy, from: row, rows: rows) && model.canGoToMainTrack(o.id)
                if main != (model.mainDropID == o.id) {
                    model.mainDropID = main ? o.id : nil
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            },
            enabled: model.pick == nil && !locked,
            pressedAt: { grab.x = $0 }))
        .disabledLook(o.isOff)
        .offset(x: CGFloat(o.start) * px, y: lift?.id == o.id ? lift!.dy : 0)
        .shadow(color: .black.opacity(lift?.id == o.id ? 0.5 : 0), radius: 6, y: 3)
        .zIndex(selected ? 1 : 0)
    }

    /// A picture layer's picture, or a frame of a video or GIF layer's footage near its start (nil while not made).
    /// A video layer's own sound as a thin waveform along its bottom edge (iOS 1.5 26), like a clip's but smaller:
    /// only when its file really has sound, dim when the layer is muted. It follows the in point and the speed
    /// (curves too). A looping GIF shows none. Equatable, so scrolling and playing don't redraw it.
    @ViewBuilder
    private func layerWave(_ o: Overlay, width w: CGFloat, px: CGFloat, dark: Bool) -> some View {
        if case .video(let file, _, let inPoint) = o.kind, o.gifLoop == nil, w > 18,
           let peaks = waves.peaks(file), !peaks.isEmpty {
            let rt = o.curveRetime
            LayerWave(peaks: peaks, file: file, from: inPoint, length: o.duration * o.speed, retime: rt, curve: rt == nil ? nil : o.speedCurve,
                      retimeFrom: rt.map { $0.local(atSource: inPoint) } ?? 0, retimeLength: o.duration,
                      width: w, muted: o.volume < 0.01, dark: dark)
                .equatable()
                .frame(width: w, height: LayerWave.height)
                .allowsHitTesting(false)
        }
    }

    private func layerThumb(_ o: Overlay) -> UIImage? {
        switch o.kind {
        case .image(let file): return pictures.picture(file)
        case .video(let file, _, _): return thumbs.image(file: file, at: o.sourceTime(at: o.start + min(0.3, o.duration / 2)))
        case .sticker: return pictures.sticker(o)
        case .text, .adjustment: return nil
        }
    }

    /// Trimming: the part being cut away (red, like the clips), and for a video how far its footage reaches.
    @ViewBuilder
    private func trimGhost(_ o: Overlay, px: CGFloat) -> some View {
        if let a = active, a.id == o.id, a.mode != .move, let d = dragStart {
            let s0 = d.start, e0 = d.start + d.duration
            ZStack(alignment: .leading) {
                if let reach = footage(o) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Self.mediaTint.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .frame(width: max(0, CGFloat(reach.end - reach.start) * px), height: Self.rowHeight)
                        .offset(x: CGFloat(reach.start - o.start) * px)
                }
                if o.start > s0 + 0.001 { cutBand(from: s0, to: o.start, o, px: px) }
                if o.end < e0 - 0.001 { cutBand(from: o.end, to: e0, o, px: px) }
            }
            .allowsHitTesting(false)
        }
    }

    /// A video overlay's whole footage on the timeline (where trimming its edges can reach).
    private func footage(_ o: Overlay) -> (start: Double, end: Double)? {
        guard case .video(_, _, let inPoint) = o.kind, let maxD = o.maxDuration else { return nil }
        let speed = max(o.speed, 0.05)
        let start = o.curveRetime.map { o.start - $0.local(atSource: inPoint) } ?? (o.start - inPoint / speed)
        return (start, o.start + maxD)
    }

    private func cutBand(from a: Double, to b: Double, _ o: Overlay, px: CGFloat) -> some View {
        Rectangle()
            .fill(Color.red.opacity(0.3))
            .overlay(Rectangle().strokeBorder(Color.red, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .frame(width: max(1, CGFloat(b - a) * px), height: Self.rowHeight)
            .offset(x: CGFloat(a - o.start) * px)
    }

    private func edge(_ o: Overlay, leading: Bool) -> some View {
        LaneEdge(leading: leading, height: Self.rowHeight)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($edgeDown) { _, down, _ in down = true }
                    .onChanged { v in
                        guard handedOver != o.id else { return }
                        if dragStart == nil {
                            dragStart = (o.start, o.duration)
                            model.laneDragBegan(v.location.x)
                            model.laneTrimBegan(o.id, leading: leading)
                        }
                        active = (o.id, leading ? .head : .tail, v.translation.width)
                        model.laneDragMoved(v.location.x)
                        apply()
                    }
                    .onEnded { _ in
                        if handedOver == o.id { handedOver = nil } else { finish(o.id) }
                    }
            )
    }

    /// The finger's movement (plus what the strip scrolled by itself) applied to the block, with snapping.
    private func apply() {
        guard let a = active, let d = dragStart else { return }
        let dt = Double(a.dx / model.pxPerSec) + model.laneAuto
        switch a.mode {
        case .move:
            var s = d.start + dt
            // moving it between rows: the time stays put unless the finger clearly goes sideways too
            if let l = lift, l.id == a.id, abs(l.dy) > Self.rowStep * 0.6, abs(a.dx) < 16, abs(model.laneAuto) < 1e-6 {
                s = d.start
            } else {
                s = model.snapMove(start: s, length: d.duration, .overlay, id: a.id)
            }
            model.overlayTiming(a.id, start: s, duration: d.duration, done: false)
        case .head:
            let ns = min(max(0, model.snapEdge(d.start + dt, .overlay, id: a.id)), d.start + d.duration - 0.2)
            model.overlayTiming(a.id, start: ns, duration: d.start + d.duration - ns, done: false)
        case .tail:
            let ne = model.snapEdge(d.start + d.duration + dt, .overlay, id: a.id)
            model.overlayTiming(a.id, start: d.start, duration: ne - d.start, done: false)
        }
    }

    private func finish(_ id: UUID) {
        // a trim: the playhead goes to the trimmed edge first (a video layer's rebuild then keeps it there)
        model.laneTrimEnded()
        if let cur = model.project.overlays.first(where: { $0.id == id }) {
            model.overlayTiming(id, start: cur.start, duration: cur.duration, done: true)
        }
        dragStart = nil
        active = nil
        model.laneDragEnded()
    }
}

/// Mac (block 28): a video layer's frames along its block (from the same filmstrip frames as the clips), or a
/// picture layer's picture, side by side.
struct LayerFilmstrip: View {
    let overlay: Overlay
    let px: CGFloat
    let height: CGFloat
    @ObservedObject private var thumbs = ThumbnailCache.shared
    @ObservedObject private var stills = StillThumbs.shared

    var body: some View {
        let w = max(10, CGFloat(overlay.duration) * px)
        // a frame about as wide as a 16:9 picture of the row's height, fewer on very long blocks
        let slot = max(height * 1.6, w / 150)
        let n = max(1, Int((w / slot).rounded(.up)))
        HStack(spacing: 0) {
            ForEach(0..<n, id: \.self) { k in
                Group {
                    if let img = image(at: overlay.start + (Double(k) + 0.5) * Double(slot / max(px, 0.001))) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: slot, height: height)
                .clipped()
            }
        }
        .frame(width: w, height: height, alignment: .leading)
        .clipped()
        .allowsHitTesting(false)
    }

    private func image(at t: Double) -> UIImage? {
        switch overlay.kind {
        case .video(let file, _, _): return thumbs.image(file: file, at: overlay.sourceTime(at: t))
        case .image(let file): return stills.image(file)
        default: return nil
        }
    }
}

/// Mac (block 28): small copies of the pictures used as layers, for their timeline blocks. Made in the background.
@MainActor
final class StillThumbs: ObservableObject {
    static let shared = StillThumbs()
    @Published private var images: [String: UIImage] = [:]
    private var asked: Set<String> = []

    func image(_ file: String) -> UIImage? {
        if let i = images[file] { return i }
        guard !asked.contains(file) else { return nil }
        asked.insert(file)
        Task.detached(priority: .utility) {
            let url = Paths.mediaURL(file)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary) else { return }
            let img = UIImage(cgImage: cg)
            await MainActor.run { self.images[file] = img }
        }
        return nil
    }
}

/// Mac (block 28): the videos' own sound as blocks on sound rows of their own, right under the clips (A1 = V1's
/// sound, then the layer rows' videos), linked to their video (`Project.linkedSoundRows`): they move and trim with
/// it. A click selects the video, right click: Detach sound (it becomes a sound of its own, the video goes silent).
extension Project {
    /// Mac (block 28): the linked sound rows the timeline shows: a row whose videos have no sound at all (known once
    /// their sound was read) or were all detached is left out.
    @MainActor
    func shownLinkedRows() -> [LinkedSoundRow] {
        LinkedRowsMemo.rows(self)
            .filter { row in row.items.contains { WaveformCache.shared.peaks($0.file)?.isEmpty != true } }
    }
}

/// Mac (1.4.1 02): `linkedSoundRows` worked out once per change of the project, not several times on every frame
/// (the timeline's layout, the track headers and the sound rows each asked again; over 300 clips that was a good
/// part of every zoom step). Arrays that weren't changed compare in no time (the same storage).
@MainActor
private enum LinkedRowsMemo {
    private static var clips: [Clip]?
    private static var overlays: [Overlay]?
    private static var states: [String: TrackState]?
    private static var last: [LinkedSoundRow] = []

    static func rows(_ p: Project) -> [LinkedSoundRow] {
        if let c = clips, let o = overlays, c == p.clips, o == p.overlays, states == p.trackStates { return last }
        last = p.linkedSoundRows()
        clips = p.clips
        overlays = p.overlays
        states = p.trackStates
        return last
    }
}

struct LinkedSoundLane: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var zoom = TimelineZoom.shared
    @ObservedObject private var waves = WaveformCache.shared
    /// The timeline seconds in view (and a bit around): only those blocks draw their waveform.
    var visible: ClosedRange<Double>? = nil
    /// The block under the pointer, for the right-click menu (a box: moving the pointer redraws nothing).
    @State private var hover = HoverBox()
    /// Counts zooms that settled: while the zoom changes the blocks are drawn without their waveform (zooming
    /// stayed smooth), a moment after it stops they get it (block 28).
    @State private var settled = 0

    final class HoverBox { var item: LinkedSound? }

    private struct DrawKey: Hashable {
        let px: CGFloat
        let items: [String]
        let selected: UUID?
        let peaks: [Int]
        let visible: [Double]?
        let settled: Int
    }

    static var rowHeight: CGFloat { AudioLane.rowHeight }
    /// A calmer green than the free sounds (lime): it belongs to its video.
    static let fill = Color(red: 0.42, green: 0.70, blue: 0.47)
    static let ink = Color(red: 0.07, green: 0.22, blue: 0.11)

    static func height(_ rows: Int) -> CGFloat {
        rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * 3
    }

    var body: some View {
        let px = model.pxPerSec
        let rows = model.project.shownLinkedRows()
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                // one drawing per row (dozens of block views made zooming stutter, block 28)
                let items = row.items.filter { waves.peaks($0.file)?.isEmpty != true }   // no sound at all: no block
                // 1.4.1 02: the drawing covers only the part in view (and around it), not the whole project: over a
                // 90 minute podcast it was 300 000 points wide and every scroll and zoom step drew all 300 blocks
                let full = max(1, CGFloat(model.duration) * px)
                let span = visible ?? 0...max(0, model.duration)
                let x0 = min(full, max(0, CGFloat(span.lowerBound) * px)), x1 = min(full, max(x0 + 1, CGFloat(span.upperBound) * px))
                let shown = items.filter { $0.start <= span.upperBound && $0.start + $0.duration >= span.lowerBound }
                Color.clear
                    .frame(width: full, height: Self.rowHeight)
                    .overlay(alignment: .topLeading) {
                        SwiftUI.Canvas { ctx, size in
                            ctx.translateBy(x: -x0, y: 0)
                            draw(shown, px: px, in: &ctx, height: size.height, window: x0...x1)
                        }
                        // a new drawing when the zoom, the blocks or the selection change (a Canvas can keep its old one)
                        .id(DrawKey(px: px, items: shown.map { "\($0.id)\($0.start)\($0.duration)\($0.volume)\($0.off)\($0.color?.rawValue ?? "")" },
                                    selected: model.selectedClipID ?? model.selectedOverlayID, peaks: shown.map { waves.peaks($0.file)?.count ?? -1 },
                                    visible: [Double(x0), Double(x1)], settled: settled))
                        .frame(width: x1 - x0, height: Self.rowHeight)
                        .offset(x: x0)
                        .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        if case .active(let p) = phase { hover.item = item(at: p.x, in: items, px: px) } else { hover.item = nil }
                    }
                    .onTapGesture(coordinateSpace: .local) { p in
                        if let s = item(at: p.x, in: items, px: px) { select(s) } else { model.selectedClipID = nil; model.selectedOverlayID = nil }
                    }
                    .contextMenu {
                        Button { if let s = hover.item { select(s); model.pause(); Task { await model.extractClipAudio() } } } label: {
                            Label(loc("Detach sound"), systemImage: "link.badge.plus")
                        }
                        Button { if let s = hover.item { select(s); model.setLinkedSoundMuted(s.volume > 0.001) } } label: {
                            Label(loc("Mute / unmute"), systemImage: "speaker.slash")
                        }
                    }
                    .help(loc("Sound of the video, moves with it. Right click: Detach sound"))
                    // the video's row hidden or locked: its sound row too
                    .opacity(model.project.trackState(row.video).isHidden ? 0.35 : 1)
                    .allowsHitTesting(!model.trackLocked(row.video))
            }
        }
        .task(id: px) {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { settled &+= 1 }
        }
    }

    private func item(at x: CGFloat, in items: [LinkedSound], px: CGFloat) -> LinkedSound? {
        let t = Double(x / max(px, 0.001))
        return items.last { t >= $0.start && t <= $0.start + $0.duration }
    }

    private func draw(_ items: [LinkedSound], px: CGFloat, in ctx: inout GraphicsContext, height h: CGFloat,
                      window: ClosedRange<CGFloat>) {
        let link = ctx.resolve(Image(systemName: "link"))
        let slash = ctx.resolve(Image(systemName: "speaker.slash.fill"))
        for s in items {
            let r = CGRect(x: CGFloat(s.start) * px, y: 0, width: max(1, CGFloat(s.duration) * px - 2), height: h)
            let shape = Path(roundedRect: r, cornerRadius: min(5, r.width / 2))
            let muted = s.volume < 0.001
            let dim: Double = s.off ? 0.4 : 1
            // block 33: the video's color, when it has one
            ctx.fill(shape, with: .color((s.color?.color ?? Self.fill).opacity((muted ? 0.3 : 0.85) * dim)))
            let inView = visible.map { s.start <= $0.upperBound && s.start + s.duration >= $0.lowerBound } ?? true
            let zooming = CACurrentMediaTime() - TimelineZoom.shared.changedAt < 0.25
            if inView, !zooming, let peaks = waves.peaks(s.file), !peaks.isEmpty {
                let len = max(s.duration, 0.01)
                let wave = WaveformShape(peaks: peaks, from: s.from, length: s.length, fadeIn: s.fadeIn / len,
                                         fadeOut: s.fadeOut / len, retime: s.retime, window: window).path(in: r)
                let ink: Color = s.color.map { $0.dark ? .white.opacity(0.55) : .black.opacity(0.5) } ?? Self.ink
                ctx.fill(wave, with: .color(ink.opacity((muted ? 0.4 : 1) * dim)))
            }
            let selected = s.isClip ? model.selectedClipID == s.id : model.selectedOverlayID == s.id
            ctx.stroke(Path(roundedRect: r.insetBy(dx: selected ? 1.5 : 0.5, dy: selected ? 1.5 : 0.5), cornerRadius: 5),
                       with: .color(selected ? Theme.accent : .white.opacity(0.15)), lineWidth: selected ? 3 : 1)
            if r.width > 26 {
                let tag = CGRect(x: r.minX + 3, y: 3, width: 16, height: 16)
                ctx.fill(Path(roundedRect: tag, cornerRadius: 3), with: .color(.black.opacity(0.45)))
                var img = muted ? slash : link
                img.shading = .color(.white)
                ctx.draw(img, in: tag.insetBy(dx: 3, dy: 3))
            }
        }
    }

    private func select(_ s: LinkedSound) {
        if s.isClip {
            if model.selectedClipID != s.id { if Device.mac { model.macClick(s.id) } else { model.tapClip(s.id) } }
        } else if model.selectedOverlayID != s.id {
            model.selectInPlace { model.selectOverlay(s.id) }
        }
    }
}

/// Sound below the clips: tap to select, hold and slide to move, drag the edges to trim. Edges snap to the
/// playhead, the clips and the other sounds; at the screen edge the strip keeps scrolling.
/// The thin waveform strip of a video layer (`OverlayLane.layerWave`).
struct LayerWave: View, Equatable {
    static let height: CGFloat = 7
    let peaks: [Float]
    let file: String
    let from: Double
    let length: Double
    let retime: Retime?
    let curve: [SpeedPoint]?
    let retimeFrom: Double
    let retimeLength: Double
    let width: CGFloat
    let muted: Bool
    let dark: Bool

    // the peaks belong to the file (read once): comparing their count is enough
    static func == (a: LayerWave, b: LayerWave) -> Bool {
        a.file == b.file && a.peaks.count == b.peaks.count && a.from == b.from && a.length == b.length
            && a.curve == b.curve && (a.retime == nil) == (b.retime == nil) && a.retimeFrom == b.retimeFrom && a.retimeLength == b.retimeLength
            && a.width == b.width && a.muted == b.muted && a.dark == b.dark
    }

    var body: some View {
        WaveformShape(peaks: peaks, from: from, length: length, retime: retime, retimeFrom: retimeFrom,
                      retimeLength: retime == nil ? nil : retimeLength)
            .fill((dark ? Color.black : Color.white).opacity(muted ? 0.25 : 0.7))
    }
}

struct AudioLane: View {
    @ObservedObject var model: EditorModel
    /// Mac: redrawn when the timeline zooms (block 28, `EditorModel.pxPerSec`).
    @ObservedObject private var zoom = TimelineZoom.shared
    @ObservedObject private var waves = WaveformCache.shared
    @ObservedObject private var beatCache = BeatCache.shared
    @State private var dragStart: (start: Double, duration: Double, inPoint: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?
    @State private var grab = GrabPoint()

    static var rowHeight: CGFloat { Device.mac ? TimelineRows.row(44) : 30 }
    static let maxRows = Project.audioMaxRows
    /// Sound blocks: lime (a little dimmer until selected), the waveform dark green.
    static let ink = Color(red: 0.16, green: 0.30, blue: 0.04)

    static func rows(_ list: [AudioItem]) -> [[AudioItem]] { Project.audioRows(list) }

    static func height(_ list: [AudioItem]) -> CGFloat {
        let n = CGFloat(rows(list).count)
        return list.isEmpty ? 0 : n * rowHeight + (n - 1) * 3
    }

    var body: some View {
        let _ = ZoomBench.count("sound")
        let px = model.pxPerSec
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(Self.rows(model.project.audio).enumerated()), id: \.offset) { r, row in
                let key = TrackKey.audio(r + 1)
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: CGFloat(model.duration) * px, height: Self.rowHeight)
                    ForEach(row) { a in block(a, px: px, row: key) }
                }
                // track headers: a row that isn't heard (muted, or another row is solo) fades, a locked one takes
                // no clicks or drags
                .opacity(model.project.audioRowGain(r) > 0.001 ? 1 : 0.4)
                .allowsHitTesting(!model.trackLocked(key))
                .overlay { LockedRowCatcher(model: model, key: key) }
            }
            if let v = model.voiceover, v.recording {
                PlayheadReader(clock: model.clock) { now in
                    VoiceoverLiveRow(from: v.from, now: now, levels: model.voiceLevels, px: px,
                                     totalWidth: CGFloat(model.duration) * px)
                }
            }
        }
        .onChange(of: model.laneAuto) { apply() }
        .onDisappear { if let a = active { finish(a.id) } }
        .onChange(of: model.selectedAudioID) { _, id in if let a = active, a.id != id { finish(a.id) } }
    }

    private func block(_ a: AudioItem, px: CGFloat, row key: String) -> some View {
        let slipping = model.slip?.id == a.id
        let selected = a.id == model.selectedAudioID && model.pick == nil && !slipping
        let w = max(10, CGFloat(a.duration) * px)
        // Mac (block 33): its color (its own, else its row's)
        let tint = Device.mac ? model.project.color(ofSound: a, row: key) : nil
        return HStack(spacing: 4) {
            Image(systemName: a.volume < 0.01 ? "speaker.slash.fill" : "waveform").font(.system(size: TimelineRows.label(10), weight: .bold))
            if a.reverse != nil { Image(systemName: "backward.fill").font(.system(size: TimelineRows.label(8), weight: .bold)) }
            if a.speech != nil { Image(systemName: "person.wave.2.fill").font(.system(size: TimelineRows.label(8), weight: .bold)) }
            Text(a.name).font(.system(size: TimelineRows.label(9), weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(tint?.dark == true ? .white : .black)
        .padding(.horizontal, 5)
        .frame(width: w, height: Self.rowHeight, alignment: .leading)
        .background { soundBlock(a, selected: selected || slipping, width: w, px: px, tint: tint) }
        .clipped()
        .overlay {
            // slipping: the file slides under the block (red at either end of the file)
            if slipping {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(model.slip?.atLimit == true ? Color.red : Color.white, lineWidth: 2.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            // (Mac: the ends are grabbed inside the block)
            if selected && !Device.mac {
                HStack(spacing: 0) {
                    edge(a, leading: true, px: px)
                    Color.clear.frame(width: w).allowsHitTesting(false)
                    edge(a, leading: false, px: px)
                }
                .offset(x: -LaneEdge.width)
            }
        }
        .overlay { if let pk = model.pick, pk.kind.forSounds { PickMark(source: pk.source == a.id, picked: pk.picked.contains(a.id)) } }
        .contentShape(OutsetX(dx: selected && !Device.mac ? LaneEdge.width + 8 : 0))
        .modifier(EdgePointer(width: w))
        .macMenu { AudioContextMenu(model: model, id: a.id) }
        .onTapGesture {
            if model.pick != nil { model.togglePick(a.id); return }
            // tap 1 selects, tap 2 deselects (Mac: a click only ever selects)
            if selected { if !Device.mac { model.selectAudio(nil) } } else { model.selectInPlace { model.selectAudio(a.id) } }
        }
        .gesture(HoldToDrag(
            onBegan: { x in
                model.selectInPlace { model.selectAudio(a.id) }
                dragStart = (a.start, a.duration, a.inPoint)
                active = (a.id, LaneDragMode.at(grab.x, width: w), 0)
                model.laneDragBegan(x)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            },
            onChanged: { dx, x in
                guard active?.id == a.id else { return }
                active?.dx = dx
                model.laneDragMoved(x)
                apply()
            },
            onEnded: { finish(a.id) },
            enabled: model.pick == nil,
            pressedAt: { grab.x = $0 }))
        .disabledLook(a.isOff)
        .offset(x: CGFloat(a.start) * px)
        .zIndex(selected ? 1 : 0)
    }

    /// The block: its color, the waveform rising from the bottom, the fades as ramps at the ends.
    private func soundBlock(_ a: AudioItem, selected: Bool, width w: CGFloat, px: CGFloat, tint: TrackColor? = nil) -> some View {
        let f = a.fades
        let len: Double = max(a.duration, 0.01)
        // block 33: a colored sound keeps its color when selected (a lime frame says it is), the wave in a darker ink
        let ink: Color = tint.map { $0.dark ? .white.opacity(0.55) : .black.opacity(0.5) } ?? Self.ink
        return ZStack {
            if let tint { tint.color.opacity(selected ? 1 : 0.85) } else { Theme.accent.opacity(selected ? 1 : 0.78) }
            if let peaks = waves.peaks(a.file), !peaks.isEmpty {
                WaveformShape(peaks: peaks, from: a.inPoint, length: a.duration * a.speed,
                              fadeIn: f.in / len, fadeOut: f.out / len)
                    .fill(ink)
            } else {
                Wave(seed: a.file.hashValue).fill(ink.opacity(0.4))
            }
            FadeRamp(fadeIn: CGFloat(f.in) * px, fadeOut: CGFloat(f.out) * px)
            if a.beatsOn == true, let b = beatCache.beats(a.file) {
                BeatTicks(beats: b, note: a.beatNote ?? 4, from: a.inPoint, speed: a.speed, length: a.duration, px: px)
                    .fill(ink)
            }
            if let map = a.robo { RoboSections(map: map, item: a, px: px) }
        }
        .overlay {
            if tint != nil && selected { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.accent, lineWidth: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    private func edge(_ a: AudioItem, leading: Bool, px: CGFloat) -> some View {
        LaneEdge(leading: leading, height: Self.rowHeight)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { v in
                        if dragStart == nil {
                            dragStart = (a.start, a.duration, a.inPoint)
                            model.laneDragBegan(v.location.x)
                        }
                        active = (a.id, leading ? .head : .tail, v.translation.width)
                        model.laneDragMoved(v.location.x)
                        apply()
                    }
                    .onEnded { _ in finish(a.id) }
            )
    }

    /// The finger's movement (plus what the strip scrolled by itself) applied to the sound, with snapping.
    private func apply() {
        guard let act = active, let d = dragStart, let a = model.project.audio.first(where: { $0.id == act.id }) else { return }
        let dt = Double(act.dx / model.pxPerSec) + model.laneAuto
        switch act.mode {
        case .move:
            let s = model.snapMove(start: d.start + dt, length: d.duration, .audio, id: a.id)
            model.audioTiming(a.id, start: s, duration: d.duration, done: false)
        case .head:
            // trimming the head moves into the file too, so the sound stays in sync
            let want = model.snapEdge(d.start + dt, .audio, id: a.id) - d.start
            let shift = max(-d.inPoint / a.speed, min(want, d.duration - 0.2))
            model.audioTiming(a.id, start: d.start + shift, duration: d.duration - shift,
                              inPoint: d.inPoint + shift * a.speed, done: false)
        case .tail:
            let ne = model.snapEdge(d.start + d.duration + dt, .audio, id: a.id)
            model.audioTiming(a.id, start: d.start, duration: ne - d.start, done: false)
        }
    }

    private func finish(_ id: UUID) {
        if let cur = model.project.audio.first(where: { $0.id == id }) {
            model.audioTiming(id, start: cur.start, duration: cur.duration, done: true)
        }
        dragStart = nil
        active = nil
        model.laneDragEnded()
    }
}

/// A made-up waveform so a block reads as sound at a glance (cheap, the same every time).
private struct Wave: Shape {
    let seed: Int

    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = max(4, Int(r.width / 3))
        var x = UInt64(bitPattern: Int64(seed))
        for i in 0..<n {
            x = x &* 6364136223846793005 &+ 1442695040888963407
            let v = 0.25 + Double((x >> 33) % 1000) / 1000 * 0.7
            let h = r.height * CGFloat(v) * 0.6
            p.addRect(CGRect(x: CGFloat(i) * 3, y: r.maxY - h, width: 2, height: h))
        }
        return p
    }
}

/// Where two clips overlap in a transition: the clip coming in is shaded, with a line rising across it.
struct TransitionMark: View {
    var selected = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                Rectangle().fill(.black.opacity(0.35))
                Path { p in
                    p.move(to: CGPoint(x: 0, y: g.size.height))
                    p.addLine(to: CGPoint(x: g.size.width, y: 0))
                }
                .stroke(selected ? Theme.accent : .white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .shadow(color: .black.opacity(0.5), radius: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// The round button on a cut: a circle half filled, half empty (a crossfade). Grey for a plain cut,
/// white when the cut has a transition. On the video's start or end only half of it shows, its flat side on the
/// edge of the video (the other half would be the black before / after it).
/// Only a clean tap works (`CleanTap`): a touch that scrubs, pinches, stops a fling or comes right after one does
/// nothing, so moving around the timeline never opens a transition by accident.
struct CutTransitionButton: View {
    enum Half { case start, end }
    var filled: Bool
    var half: Half? = nil
    /// How far the tap area reaches left and right of the button's center, and its height (iOS 1.5.2: the whole
    /// strip, `CutButtons.reaches`). The circle itself stays `CutButtons.size`.
    var left: Double
    var right: Double
    var height: CGFloat
    /// Bombo's tours point at the circle, not at the whole tap area: the first cut on screen, the video's start.
    enum Anchor { case cut, fadeIn }
    var anchor: Anchor? = nil
    let model: EditorModel
    var action: () -> Void
    /// Mac: a plain cut shows its button only under the pointer, so the cuts stay clean.
    @State private var over = false

    var body: some View {
        let s = CGFloat(CutButtons.size)
        Group {
            CutBallFace(filled: filled)
                .opacity(Device.mac && !filled && !over ? 0 : 1)
                .frame(width: s, height: s)
                // a half: its flat side on the video's edge (the button's center)
                .mask(alignment: half == .end ? .leading : .trailing) {
                    Rectangle().frame(width: half == nil ? s : s / 2, height: s)
                }
                .shadow(color: .black.opacity(0.5), radius: 2)
                .helperAnchor(HelperAnchor.editorCut, if: anchor == .cut)
                .helperAnchor(HelperAnchor.editorFadeIn, if: anchor == .fadeIn)
                .position(x: CGFloat(left), y: height / 2)
                .frame(width: CGFloat(left + right), height: height)
                .contentShape(Device.mac ? Path(CGRect(x: 0, y: (height - s) / 2, width: CGFloat(left + right), height: s))
                              : Path(CGRect(x: 0, y: 0, width: CGFloat(left + right), height: height)))
        }
        .onHover { over = $0 }
        .gesture(CleanTapGesture(settled: { model.timelineMovedAt }, busy: { model.timelineMoving }, action: action))
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .accessibilityLabel(half == .start ? (filled ? "Edit the way in" : "Add a fade from black")
                            : half == .end ? (filled ? "Edit the way out" : "Add a fade to black")
                            : filled ? "Edit transition" : "Add transition")
    }
}

/// A tap that only counts when it is clean (`CleanTap.accepts`): one finger, short, barely moving, the timeline
/// still before and during it. Works alongside the timeline's scrolling and zoom (never blocks them).
struct CleanTapGesture: UIGestureRecognizerRepresentable {
    let settled: () -> Date?
    let busy: () -> Bool
    let action: () -> Void

    final class Recognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var settled: () -> Date? = { nil }
        var busy: () -> Bool = { false }
        private var down: Date?
        private var start: CGPoint = .zero
        private var touches = 0
        private var moved: CGFloat = 0

        override func touchesBegan(_ t: Set<UITouch>, with event: UIEvent) {
            touches += t.count
            if touches > 1 || busy() { state = .failed; return }
            down = Date()
            start = t.first?.location(in: nil) ?? .zero
        }

        override func touchesMoved(_ t: Set<UITouch>, with event: UIEvent) {
            guard let p = t.first?.location(in: nil) else { return }
            moved = max(moved, hypot(p.x - start.x, p.y - start.y))
            if moved > CleanTap.maxMovement { state = .failed }
        }

        override func touchesEnded(_ t: Set<UITouch>, with event: UIEvent) {
            guard let down else { state = .failed; return }
            let ok = CleanTap.accepts(down: down, up: Date(), moved: Double(moved), touches: touches,
                                      settled: settled(), busy: busy())
            state = ok ? .ended : .failed
        }

        override func touchesCancelled(_ t: Set<UITouch>, with event: UIEvent) { state = .failed }

        override func reset() {
            down = nil; touches = 0; moved = 0
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let g = Recognizer()
        g.cancelsTouchesInView = false
        g.delaysTouchesEnded = false
        g.delegate = g
        return g
    }

    func updateUIGestureRecognizer(_ g: Recognizer, context: Context) {
        g.settled = settled
        g.busy = busy
    }

    func handleUIGestureRecognizerAction(_ g: Recognizer, context: Context) {
        if g.state == .ended { action() }
    }
}

/// The face of the transition button: the disc and its picture.
struct CutBallFace: View {
    var filled: Bool

    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            let ink: Color = filled ? .black : .white.opacity(0.85)
            ZStack {
                Circle().fill(filled ? Color.white : Color(white: 0.32))
                Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1)
                Circle().stroke(ink, lineWidth: 1.6).padding(6)
                // the left half filled, the right half empty: one picture giving way to the other
                Path { p in
                    let r = (s - 12) / 2, c = s / 2
                    p.addArc(center: CGPoint(x: c, y: c), radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
                    p.closeSubpath()
                }
                .fill(ink)
            }
        }
    }
}

/// Heights of the timeline's lanes, top to bottom: clips, layers (texts, pictures, videos), sound, captions.
/// Shared by the timeline and the add island on its left, so each + sits on its own lane.
struct LaneLayout {
    // Mac (block 19b): the sizes from the table in docs/mac.md, the rows grow with their zoom
    static var top: CGFloat { Device.mac ? TimelineRows.fixed(24) : 26 }       // ruler
    static var strip: CGFloat { Device.mac ? TimelineRows.row(72) : 60 }       // clips
    static let gap: CGFloat = 4
    static var empty: CGFloat { Device.mac ? TimelineRows.row(30) : 20 }       // a lane with nothing in it yet
    static let bottom: CGFloat = 10
    /// Between the captions and the other rows. Mac: a band of its own with a line, captions are not a video row.
    static var captionGap: CGFloat { Device.mac ? TimelineRows.fixed(14) : gap }

    let layers: CGFloat
    let music: CGFloat
    let captions: CGFloat
    /// Mac (block 22): the Animation band under the clips, 0 when it is closed.
    let anim: CGFloat
    /// Mac (block 28): the videos' own sound rows under the clips (`LinkedSoundLane`), 0 elsewhere.
    let linked: CGFloat
    let linkedRows: Int
    /// Basic mode has no picture / video overlays (unless the project already has some): no + for them.
    let showOverlay: Bool

    /// `liveTake`: a voiceover is recording, its block gets a sound row of its own.
    /// `newCaption`: a dashed lane for a captions track about to be made (picking where captions go).
    init(_ p: Project, pro: Bool, liveTake: Bool = false, newCaption: Bool = false, anim: CGFloat = 0) {
        self.anim = anim
        linkedRows = Device.mac ? MainActor.assumeIsolated { p.shownLinkedRows().count } : 0   // laid out by views, on the main thread
        linked = LinkedSoundLane.height(linkedRows)
        showOverlay = pro || p.overlays.contains { !$0.isText }
        // room for the island's two + (text, picture) next to the layers
        // (Mac: no island, its + buttons are in the track headers)
        let least = showOverlay && !Device.mac ? Self.empty * 2 + Self.gap : Self.empty
        layers = max(least, OverlayLane.height(p.overlays))
        let rows: CGFloat = p.audio.isEmpty ? 0 : AudioLane.height(p.audio)
        let gap: CGFloat = rows > 0 ? 3 : 0
        let live: CGFloat = rows + gap + AudioLane.rowHeight
        music = liveTake ? live : (p.audio.isEmpty ? Self.empty : rows)
        let n = CGFloat(p.captionTracks.count + (newCaption && !p.captionTracks.isEmpty ? 1 : 0))
        captions = n == 0 ? 0 : n * CaptionLane.height + (n - 1) * 3
    }

    var total: CGFloat {
        Self.top + Self.strip + Self.gap + layers + Self.gap + music + (captions > 0 ? Self.captionGap + captions : 0)
            + (anim > 0 ? anim + Self.gap : 0) + (linked > 0 ? linked + Self.gap : 0) + Self.bottom
    }

    /// Captions and layers sit above the clip strip: how far down (below the ruler) the strip starts.
    var aboveStrip: CGFloat { (captions > 0 ? captions + Self.captionGap : 0) + layers + Self.gap }

    /// From the top of caption track k down to the layers lane (a line pulled down past this becomes a text).
    func captionToLayers(_ k: Int) -> CGFloat {
        let n = captions > 0 ? Int(((captions + 3) / (CaptionLane.height + 3)).rounded()) : 0
        return CGFloat(max(0, n - k)) * (CaptionLane.height + 3) + Self.captionGap
    }
}

/// Tap the selected clip again: its most used tools float above it.
extension TimelineView {
    /// The quick menu of a selected Stack (its second tap): the things only a Stack does, plus Duplicate and Delete.
    func stackQuickItems(_ st: ClipStack) -> [QuickMenu.Item] {
        func run(_ f: @escaping () -> Void) -> () -> Void { { model.quickMenuStackID = nil; f() } }
        return [
            .init(icon: "square.stack.3d.up", label: "Open stack", action: run { model.toggleStackOpen(st.id) }),
            .init(icon: "scissors", label: "Split", action: run { model.splitStack() }),
            .init(icon: "square.3.layers.3d", label: "Layers", tint: st.layerIDs.isEmpty ? .white : Theme.accent,
                  action: run { model.startStackLayersPick() }),
            .init(icon: "plus.square.on.square", label: "Duplicate", action: run { model.duplicateStack() }),
            .init(icon: "square.stack.3d.up.slash", label: "Unstack", action: run { model.unstackSelected() }),
            .init(icon: "trash", label: "Delete", tint: Color(red: 1, green: 0.38, blue: 0.36),
                  action: run { model.deleteSelectedStack() }),
        ]
    }
}

struct QuickMenu: View {
    /// A button of its own (a Stack's menu), shown after the actions.
    struct Item: Identifiable {
        let id = UUID()
        let icon: String
        let label: String
        var tint: Color = .white
        let action: () -> Void
    }
    /// Where the clip is, relative to the menu's middle (the little pointer aims there).
    let pointer: CGFloat
    /// The actions picked in Settings > Quick menu that fit this clip.
    let actions: [QuickAction]
    /// A Stack: its own Unstack button.
    var unstack: (() -> Void)? = nil
    let perform: (QuickAction) -> Void
    /// Shown but dimmed (Slip on a clip that already plays all its footage: nothing to slide).
    var off: (QuickAction) -> Bool = { _ in false }
    /// The clip is disabled: Disable reads Enable, lit.
    var clipOff = false
    var items: [Item] = []

    static let height: CGFloat = 54
    private static func item(_ n: Int) -> CGFloat { n > 5 ? 58 : 64 }
    static func width(count n: Int) -> CGFloat { CGFloat(max(n, 1)) * item(n) + 12 }
    private var n: Int { actions.count + (unstack == nil ? 0 : 1) + items.count }
    private var w: CGFloat { Self.width(count: n) }

    var body: some View {
        HStack(spacing: 0) {
            if let unstack { button("square.stack.3d.up.slash", "Unstack", action: unstack) }
            ForEach(actions) { a in
                if a == .disable && clipOff {
                    button("eye", "Enable", tint: Theme.accent) { perform(a) }
                } else {
                    button(a.icon, a.title, tint: a == .delete ? Color(red: 1, green: 0.38, blue: 0.36) : .white.opacity(off(a) ? 0.35 : 1)) { perform(a) }
                }
            }
            ForEach(items) { it in button(it.icon, it.label, tint: it.tint, action: it.action) }
        }
        .padding(.horizontal, 6)
        .frame(width: w, height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 17)
                .fill(Color(white: 0.17))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.55), radius: 12, y: 4)
        }
        .overlay(alignment: .bottom) {
            Pointer()
                .fill(Color(white: 0.17))
                .frame(width: 16, height: 8)
                .offset(x: min(max(pointer, -w / 2 + 22), w / 2 - 22), y: 7.5)
        }
    }

    private func button(_ icon: String, _ label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(loc(label)).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(tint)
            .frame(width: Self.item(n), height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private struct Pointer: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }
}


/// Scroll events from a mouse wheel or trackpad over the timeline (no touches). Reports the movement since the
/// last event (both ways), the keys held, and where the pointer is across the view.
/// iPhone and iPad: only the vertical part (sideways trackpad scrolling stays with the strip itself), ⌘ or ⌥ zooms.
/// Mac (block 28): every scroll comes here, sideways too (the strip itself doesn't scroll by the wheel there),
/// and `WheelAction.mac` decides what it does.
struct WheelScrub: UIGestureRecognizerRepresentable {
    var enabled = true
    /// Mac: take sideways scrolls too and report both directions (`dx`).
    var both = false
    let changed: (_ dx: CGFloat, _ dy: CGFloat, _ mods: UIKeyModifierFlags, _ x: CGFloat) -> Void

    static let keys: UIKeyModifierFlags = [.command, .alternate, .shift, .control]

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var last: CGPoint = .zero
        var vertical: Bool?          // decided by the first movement of each scroll
        var both = false

        /// A scroll that starts clearly sideways is left to the strip (it scrolls it itself); a held key
        /// zooms or pans whichever way the scroll goes. Mac: every scroll.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, !both else { return true }
            if !p.modifierFlags.intersection([.command, .alternate]).isEmpty { return true }
            let v = p.velocity(in: p.view)
            return !(abs(v.x) > abs(v.y) * 1.5)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.allowedScrollTypesMask = .all
        g.allowedTouchTypes = []          // fingers keep the strip's own scrolling
        g.cancelsTouchesInView = false
        g.delegate = context.coordinator
        context.coordinator.both = both
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        g.isEnabled = enabled
        context.coordinator.both = both
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        let t = g.translation(in: g.view)
        switch g.state {
        case .began, .changed:
            if g.state == .began { c.last = .zero; c.vertical = nil }
            let mods = g.modifierFlags.intersection(Self.keys)
            let x = context.converter.localLocation.x
            if both {
                let d = CGPoint(x: t.x - c.last.x, y: t.y - c.last.y)
                c.last = t
                if d.x != 0 || d.y != 0 { changed(d.x, d.y, mods, x) }
                return
            }
            let zoom = !g.modifierFlags.intersection([.command, .alternate]).isEmpty
            if c.vertical == nil && (t.x != 0 || t.y != 0) { c.vertical = abs(t.y) >= abs(t.x) }
            // zooming: a sideways scroll counts too (some mice only scroll sideways with a modifier held)
            guard c.vertical == true || zoom else { return }
            let along: CGFloat = c.vertical == true ? t.y : t.x
            let dy: CGFloat = along - c.last.y
            c.last.y = along
            if dy != 0 { changed(0, dy, mods.intersection([.command, .alternate]), x) }
        default:
            c.last = .zero
            c.vertical = nil
        }
    }
}

/// Mac (block 28, Krystof 2026-12-02): what a scroll over the timeline does, by the keys held.
/// Shift: the rows' height. Option (or ⌘): zoom in time around the pointer. Control, or a sideways scroll (side wheel
/// of a mouse, trackpad to the side): moves along the timeline. Nothing held: the rows up and down.
/// macOS turns Shift + a mouse wheel into a sideways scroll by itself, so with a key held both directions count.
enum WheelAction: Equatable {
    case rowHeight(CGFloat)
    case zoom(CGFloat)
    case pan(CGFloat)
    case rows(CGFloat)

    static func mac(dx: CGFloat, dy: CGFloat, mods: UIKeyModifierFlags) -> WheelAction? {
        // with a key held: whichever way the wheel went (the bigger part)
        let any: CGFloat = abs(dy) >= abs(dx) ? dy : dx
        if mods.contains(.shift) { return any == 0 ? nil : .rowHeight(any) }
        if !mods.intersection([.alternate, .command]).isEmpty { return any == 0 ? nil : .zoom(any) }
        if mods.contains(.control) { return any == 0 ? nil : .pan(any) }
        if abs(dx) > abs(dy) { return .pan(dx) }
        return dy == 0 ? nil : .rows(dy)
    }
}

/// Mac: a click-and-drag with the mouse (or a pressed trackpad) over the timeline: along the ruler it moves the
/// playhead, from an empty spot it draws a box. Works alongside the timeline's own gestures (tap, a clip or a layer
/// being dragged), which win by being already busy when this would start. Reports where the drag started (in the view)
/// and how far it went.
struct MouseScrub: UIGestureRecognizerRepresentable {
    var enabled = true
    let canStart: () -> Bool
    let changed: (_ phase: ClipTile.TrimPhase, _ start: CGPoint, _ moved: CGSize) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canStart: () -> Bool = { true }
        var start = CGPoint.zero

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            canStart()
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        // Mac only (off elsewhere): mouse clicks come in as pointer touches, plain touches allowed too to be safe
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue),
                               NSNumber(value: UITouch.TouchType.direct.rawValue)]
        g.allowedScrollTypesMask = []
        g.cancelsTouchesInView = false
        g.delegate = context.coordinator
        context.coordinator.canStart = canStart
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        context.coordinator.canStart = canStart
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        let t = g.translation(in: g.view)
        let moved = CGSize(width: t.x, height: t.y)
        switch g.state {
        case .began:
            let here = context.converter.localLocation
            c.start = CGPoint(x: here.x - t.x, y: here.y - t.y)
            changed(.began, c.start, moved)
        case .changed:
            changed(.changed, c.start, moved)
        default:
            changed(.ended, c.start, moved)
        }
    }
}

/// A straight swipe up (no more than about 18 degrees off vertical): anything sideways or slanted is left
/// to the scrolling and the other gestures, so navigating never turns a clip into an overlay by accident.
struct SwipeUp: UIGestureRecognizerRepresentable {
    /// Off on the Mac: a drag on the clips' row does it (`MacRowDrag`).
    var enabled = true
    /// Where it started (in the view, to see what it started on) and how far it went (on screen: the view
    /// itself can move while the lanes change).
    let changed: (_ phase: ClipTile.TrimPhase, _ start: CGPoint, _ moved: CGSize) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start = CGPoint.zero

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return false }
            let v = p.velocity(in: p.view)
            let t = p.translation(in: p.view)
            let up = v.y < 0 && abs(v.y) > abs(v.x) * 3
            let straight = t.y < 0 && abs(t.y) > abs(t.x) * 2.5
            return up && straight
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        g.isEnabled = enabled
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let here = context.converter.localLocation
        let t = g.translation(in: nil)
        let moved = CGSize(width: t.x, height: t.y)
        switch g.state {
        case .began:
            context.coordinator.start = CGPoint(x: here.x - t.x, y: here.y - t.y)
            changed(.began, context.coordinator.start, moved)
        case .changed:
            changed(.changed, context.coordinator.start, moved)
        case .ended:
            changed(.ended, context.coordinator.start, moved)
        default:
            // cancelled: as if it went back down
            changed(.changed, context.coordinator.start, .zero)
            changed(.ended, context.coordinator.start, .zero)
        }
    }
}

/// Diagonal lines across a rect (the adjustment layer's timeline block).
struct DiagonalStripes: Shape {
    var gap: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let h = rect.height
        var x = rect.minX - h
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + h, y: rect.minY))
            x += gap
        }
        return p
    }
}

/// Caption lane text: one font, widths measured once per string.
@MainActor
enum LaneText {
    /// Mac: about 12 points on the screen, so a caption's words read in the timeline.
    static var size: CGFloat { TimelineRows.label(10) * (Device.mac ? 1 : 0.9) }
    static var font: Font { Font.system(size: size, weight: .bold) }
    private static var uiFont: UIFont { UIFont.systemFont(ofSize: size, weight: .bold) }
    private static var cache: [String: CGFloat] = [:]
    private static var cachedSize: CGFloat = 0

    static func width(_ s: String) -> CGFloat {
        if cachedSize != size { cache.removeAll(); cachedSize = size }
        if let w = cache[s] { return w }
        let w = ceil((s as NSString).size(withAttributes: [.font: uiFont]).width)
        if cache.count > 4000 { cache.removeAll() }
        cache[s] = w
        return w
    }
}

/// Beat markers on a sound block: a notch hanging from the top at every mark of the picked note value, biggest
/// on bars, smaller between beats.
/// A robo song's parts on its block: a line and a name where each starts (Chorus 2, Drop...), thicker for the
/// big moments, so cuts can go right on them.
struct RoboSections: View {
    let map: SongMap
    let item: AudioItem
    let px: CGFloat

    var body: some View {
        let sp = max(item.speed, 0.01)
        let shown = map.labelledSections.compactMap { s -> (x: CGFloat, title: String, big: Bool)? in
            let t = (s.start - item.inPoint) / sp
            guard t >= -0.01, t <= item.duration else { return nil }
            let name = s.kind == .intro || s.kind == .outro ? s.kind.title : "\(s.kind.title) \(s.number)"
            return (CGFloat(t) * px, name, s.kind == .chorus || s.kind == .drop)
        }
        ZStack(alignment: .topLeading) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, s in
                Rectangle().fill(Color.black.opacity(0.85)).frame(width: s.big ? 3 : 1.5)
                    .offset(x: s.x - (s.big ? 1.5 : 0.75))
                Text(verbatim: s.title)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 3)
                    .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                    .offset(x: s.x + 3, y: 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct BeatTicks: Shape {
    let beats: [Double]
    var note = 4
    let from: Double
    let speed: Double
    let length: Double
    let px: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let sp = max(speed, 0.01)
        // too dense to read when zoomed far out: every 4th beat only
        let gap = beats.count > 1 ? (beats[beats.count - 1] - beats[0]) / Double(beats.count - 1) : 0.5
        let beatPx = CGFloat(gap / sp) * px
        // too dense to read when zoomed far out: fewer marks (beats only, then bars only)
        let per = CGFloat(max(1, note / 4))
        let least = beatPx / per >= 5 ? 0 : beatPx >= 5 ? 1 : 2
        for m in BeatGrid.marks(beats, note: note) where m.level >= least {
            let t = (m.s - from) / sp
            guard t >= 0, t <= length else { continue }
            let x = CGFloat(t) * px
            let w: CGFloat = m.level == 2 ? 2.5 : m.level == 1 ? 1.5 : 1
            let h: CGFloat = m.level == 2 ? 9 : m.level == 1 ? 6 : 4
            p.addRoundedRect(in: CGRect(x: x - w / 2, y: rect.minY, width: w, height: h), cornerSize: CGSize(width: w / 2, height: w / 2))
        }
        return p
    }
}

/// A disabled clip, layer or sound on the timeline: faded, with a crossed-out eye, still in its place.
private struct DisabledLook: ViewModifier {
    let off: Bool
    func body(content: Content) -> some View {
        content
            .opacity(off ? 0.35 : 1)
            .overlay(alignment: .topTrailing) {
                if off {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .padding(3)
                        .background(.black.opacity(0.7), in: Circle())
                        .padding(2)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func disabledLook(_ off: Bool) -> some View { modifier(DisabledLook(off: off)) }
}
