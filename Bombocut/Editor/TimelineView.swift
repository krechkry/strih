import SwiftUI

/// Timeline: fixed playhead in the middle, the strip scrolls under it.
/// Swipe to scrub, pinch to zoom, tap a clip to select, drag its edges to ripple-trim.
struct TimelineView: View {
    @ObservedObject var model: EditorModel
    @State private var scrollPos = ScrollPosition(edge: .leading)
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

    private let stripHeight: CGFloat = 60
    private let gap: CGFloat = 2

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
        guard let tr = model.trim, tr.leading, let c = model.project.clips.first(where: { $0.id == tr.id }) else { return 0 }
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

    private func width(_ c: Clip) -> CGFloat { max(6, CGFloat(c.duration) * model.pxPerSec) }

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
    private func clipsOnScreen(_ shown: [Clip], half: CGFloat) -> [Bool]? {
        let clips = model.project.clips
        guard shown.count == clips.count, zip(shown, clips).allSatisfy({ $0.id == $1.id }) else { return nil }
        let starts = model.project.clipStarts
        let reach = Double(half * 3 / max(model.pxPerSec, 0.001))
        let t = zoomAnchor ?? model.currentTime
        return clips.indices.map { k in
            let s = starts[k]
            return s + clips[k].duration >= t - reach && s <= t + reach
        }
    }

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let shift = headShift
            let shown = shownClips
            let xs = slotXs(shown)
            let vis = visibleRow(half: half, shift: shift)
            ZStack(alignment: .top) {
                // Project BPM: beats and bars as faint lines behind the lanes (a lime notch per bar in the ruler)
                if let g = model.project.tempo, g.on {
                    TempoGridView(tempo: g, offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width,
                                  half: half, end: max(model.duration, model.project.contentEnd))
                        .allowsHitTesting(false)
                }
                RulerView(offsetX: offsetX - shift, pxPerSec: model.pxPerSec, width: geo.size.width, half: half)
                    .frame(height: 20)
                    .allowsHitTesting(false)

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: LaneLayout.gap) {
                    let lanes = LaneLayout(model.project, pro: UIMode.isPro, liveTake: model.voiceover?.recording == true, newCaption: model.captionGhostLane)
                    // desktop order, top to bottom: captions, layers (texts, pictures, videos), clips, sound.
                    // While clips are reordered the other lanes only fade, so the strip stays where it is.
                    if !model.project.captionTracks.isEmpty {
                        // one lane per caption track (a second language, a second style…)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(model.project.captionTracks.indices), id: \.self) { k in
                                CaptionLane(model: model, track: k, layersHeight: lanes.captionToLayers(k))
                                    .frame(height: CaptionLane.height, alignment: .top)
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
                    // (cut off at the video's ends, except for a layer just being dragged out over them)
                    .clipShape(OutsetX(dx: model.openingGaps.isEmpty ? 0 : 5000))
                    .opacity(reorder == nil ? (model.mergePick == nil && !model.trackPick ? 1 : (model.trackPick ? 0 : 0.3)) : 0)
                    .allowsHitTesting(reorder == nil && !model.trackPick)
                    let overlaps = overlapsPx(shown)
                    let onScreen = clipsOnScreen(shown, half: half)
                    HStack(spacing: gap) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { k, clip in
                            let dragged = reorder?.ids.contains(clip.id) == true
                            let slipping = model.slip?.id == clip.id
                            let edges = stackEdges(clip.id)
                            if clip.isGap {
                                GapTile(width: max(6, width(clip) - gap), height: stripHeight, length: clip.duration,
                                        selected: clip.id == model.selectedClipID && reorder == nil && model.pick == nil)
                                    .onTapGesture { if model.pick == nil && !model.trackPick { model.tapClip(clip.id) } }
                                    .opacity(reorder != nil && !dragged ? 0.6 : 1)
                                    .offset(x: dragged ? draggedOffset(shown) : 0)
                            } else {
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
                                         // picking cuts for a transition: the cuts are tapped, not the clips
                                         if let pk = model.pick { if pk.kind != .cut { model.togglePick(clip.id) } } else { model.tapClip(clip.id) }
                                     },
                                     keyGroup: model.keyGroup,
                                     onKeyframe: { kf in model.jump(toKeyframe: kf, in: clip.id) },
                                     onTrim: { leading, phase, delta, x in trim(clip.id, leading, phase, delta, x) },
                                     rollLead: k > 0 && !shown[k - 1].isGap, rollTrail: k < shown.count - 1 && !shown[k + 1].isGap,
                                     rollEdge: rollEdge(clip.id),
                                     rollAtLimit: model.roll?.atLimit == true,
                                     rollDelta: model.roll?.delta ?? 0,
                                     onRoll: { leading, phase, delta, x in roll(clip.id, leading, phase, delta, x) },
                                     onReorder: { phase, x, fx in reorderEvent(clip.id, phase, x, fx) },
                                     showFrames: onScreen.map { k < $0.count && $0[k] } ?? true)
                                .equatable()   // skipped on playback ticks unless the clip itself changed (1.4.1)
                                .overlay {
                                    if let pk = model.pick, pk.kind.picksClips {
                                        // picking cuts: every clip only steps back, the cuts carry the marks
                                        if pk.kind == .cut { PickMark(source: false, picked: false, plain: true) }
                                        else { PickMark(source: pk.source == clip.id, picked: pk.picked.contains(clip.id)) }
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
                    .opacity(model.mergePick == nil ? 1 : 0.3)   // merging caption lines: the rest of the timeline steps back
                    .gesture(SwipeUp(changed: swipeUp))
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
                                    if k < overlaps.count, span > 0.5 {
                                        let busy = model.edgeEditing || shown[k].id == model.selectedClipID
                                            || shown[k - 1].id == model.selectedClipID
                                        TransitionMark(selected: model.transitionCut == k - 1)
                                            .frame(width: max(span, 8), height: stripHeight)
                                            .contentShape(Rectangle())
                                            .onTapGesture { model.openTransition(cut: k - 1) }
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
                    .overlay(alignment: .leading) { openingGaps }
                    .overlay(alignment: .leading) { cutButtons(shown, xs, visible: vis) }
                    .overlay(alignment: .leading) { cutPickMarks(shown, xs, visible: vis) }
                    .animation(reorder == nil ? nil : .easeOut(duration: 0.18), value: reorder?.to)
                    .paintSelect(enabled: model.pick?.kind.picksClips == true, ids: shown.map(\.id),
                                 selection: Binding(get: { model.pick?.picked ?? [] }, set: { model.setPicked($0) }),
                                 painting: $paintingPick, axis: .horizontal,
                                 scrollX: offsetX, finger: $pickFinger, onHoldEnd: { model.mutePickTaps() },
                                 canSelect: { id in
                                     model.pick.map { $0.kind.picksClips && $0.source != id } ?? false
                                         && model.project.clips.first { $0.id == id }?.isGap != true
                                 }) { pt in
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
                    lane(lanes.music, empty: model.project.audio.isEmpty && model.voiceover?.recording != true) {
                        AudioLane(model: model)
                            .helperAnchor(HelperAnchor.editorSounds)
                    }
                    .opacity(reorder == nil ? (model.mergePick == nil && !model.trackPick ? 1 : 0.3) : 0)
                    .allowsHitTesting(reorder == nil && !model.trackPick)
                    }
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
                    .padding(.leading, max(0, half + shift))
                    // the + after the last clip sits inside the trailing room, so the strip stops with the
                    // playhead on the end of the last clip instead of scrolling past it
                    .padding(.trailing, half)
                    .padding(.top, LaneLayout.top)
                    .frame(height: geo.size.height, alignment: .top)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if model.trackPick { return }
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
                .scrollDisabled(model.edgeEditing || reorder != nil || paintingPick || zoomAnchor != nil || model.laneFinger != nil
                                || model.slip != nil)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, x in
                    offsetX = x
                    if reorder == nil && zoomAnchor == nil && (phase == .interacting || phase == .decelerating) {
                        model.scrubFrame(to: Double(max(0, x) / model.pxPerSec))
                    }
                }
                .onScrollPhaseChange { old, new in
                    phase = new
                    // a finger only resting on the strip (.tracking) is not a move: every tap on a cut button starts one
                    if CleanTap.moves(old) || CleanTap.moves(new) { model.timelineMovedAt = Date() }
                    model.timelineMoving = CleanTap.moves(new) || zoomAnchor != nil
                    let user = new == .interacting || new == .decelerating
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
                    let x0 = half + shift + xs[k] - offsetX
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
                        .position(x: cx, y: LaneLayout.top + LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane).aboveStrip - 8 - QuickMenu.height / 2)
                        .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                        .zIndex(5)
                }

                if let sid = model.quickMenuStackID, reorder == nil, !model.edgeEditing, model.pick == nil,
                   let st = model.project.stacks.first(where: { $0.id == sid }),
                   let k0 = shown.firstIndex(where: { st.clipIDs.contains($0.id) }),
                   let k1 = shown.lastIndex(where: { st.clipIDs.contains($0.id) }) {
                    // the Stack's own quick menu, over the visible part of the Stack
                    let x0 = half + shift + xs[k0] - offsetX
                    let x1 = half + shift + xs[k1] + width(shown[k1]) - offsetX
                    let mid = (max(x0, 0) + min(x1, geo.size.width)) / 2
                    let items = stackQuickItems(st)
                    let w = QuickMenu.width(count: items.count)
                    let cx = min(max(mid, w / 2 + 8), geo.size.width - w / 2 - 8)
                    QuickMenu(pointer: mid - cx, actions: [], perform: { _ in }, items: items)
                        .position(x: cx, y: LaneLayout.top + LaneLayout(model.project, pro: UIMode.isPro, newCaption: model.captionGhostLane).aboveStrip - 8 - QuickMenu.height / 2)
                        .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                        .zIndex(5)
                }

                // Playhead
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
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in
                        guard reorder == nil else { return }
                        model.timelineMovedAt = Date()
                        model.timelineMoving = true
                        if zoomAnchor == nil {
                            // freeze the strip where it is (stops a fling) and zoom around that spot
                            let t = min(max(0, Double(offsetX / model.pxPerSec)), model.duration)
                            zoomAnchor = t
                            zoomBase = model.pxPerSec
                            model.scrubFrame(to: t)
                        }
                        model.pxPerSec = min(max(zoomBase * v.magnification, 6), 800)
                    }
                    .onEnded { _ in
                        zoomBase = model.pxPerSec
                        if let t = zoomAnchor { model.scrubFrame(to: t) }
                        zoomAnchor = nil
                        model.timelineMovedAt = Date()
                        model.timelineMoving = CleanTap.moves(phase)
                    }
            )
            // mouse wheel / trackpad (iPad): scrolling up and down scrubs, with ⌘ it zooms
            .gesture(WheelScrub(enabled: reorder == nil && !model.edgeEditing && model.slip == nil) { dy, zoom in wheel(dy, zoom: zoom) })
            .onAppear { screenW = geo.size.width }
            .onChange(of: geo.size.width) { _, w in screenW = w }
        }
        .animation(.spring(duration: 0.22, bounce: 0.15), value: model.quickMenuClipID)
        .animation(.spring(duration: 0.22, bounce: 0.15), value: model.quickMenuStackID)
        .onAppear { zoomBase = model.pxPerSec; follow() }
        .onPlayheadChange(model.clock) { _, _ in follow() }
        .onChange(of: model.pxPerSec) {
            if reorder == nil { scrollPos.scrollTo(x: CGFloat(zoomAnchor ?? model.currentTime) * model.pxPerSec) }
        }
        .onChange(of: model.project.clips) { if !model.edgeEditing { follow() } }
        .task(id: reorder != nil) { await autoScroll() }
        .task(id: model.edgeEditing) { await trimScroll() }
        // the precise trim popup closed: the strip goes to the trimmed edge, like letting go of a handle
        .onChange(of: model.preciseTrim == nil) { _, closed in
            if closed { withAnimation(.easeOut(duration: 0.25)) { follow() } }
        }
        .task(id: model.laneFinger != nil) { await laneScroll() }
        .task(id: pickFinger != nil) { await pickScroll() }
        .onChange(of: model.laneFinger == nil) { _, ended in
            // the strip scrolled along with a dragged block: the playhead stays where the view is now
            if ended && abs(model.laneAuto) > 1e-6 {
                model.laneAuto = 0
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
                let reach = CutButtons.reaches((centers + edgeXs).map(Double.init))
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

    /// A layer being dragged out in front of the first clip or past the last one: the empty place it is about to open.
    @ViewBuilder
    private var openingGaps: some View {
        let px = model.pxPerSec
        ForEach(model.openingGaps, id: \.lowerBound) { r in
            GapTile(width: max(2, CGFloat(r.upperBound - r.lowerBound) * px - gap), height: stripHeight,
                    length: r.upperBound - r.lowerBound, opening: true)
                .offset(x: CGFloat(r.lowerBound) * px)
                .allowsHitTesting(false)
        }
    }

    /// Picking where a transition goes (Transition panel > Apply to > Pick): a dashed box on every cut between two
    /// clips, tap it to pick that cut. The cut the panel is on carries a star. Only the cuts near the screen.
    @ViewBuilder
    private func cutPickMarks(_ shown: [Clip], _ xs: [CGFloat], visible: ClosedRange<CGFloat>) -> some View {
        if let pk = model.pick, pk.kind == .cut, shown.count > 1, shown.map(\.id) == model.project.clips.map(\.id) {
            ZStack(alignment: .leading) {
                ForEach(Array((1..<shown.count).filter { visible.contains(xs[$0]) && model.project.isCut($0 - 1) }), id: \.self) { k in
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
            ForEach(KeyMark.all(st.keyframes, editing: model.keyGroup, side: 8, x: { CGFloat($0.t) * model.pxPerSec })) { m in
                Image(systemName: "diamond.fill")
                    .font(.system(size: m.full ? 11 : 8, weight: .bold))
                    .foregroundStyle(.white.opacity(m.full ? 1 : 0.5))
                    .shadow(color: .black.opacity(0.8), radius: 1.5)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .offset(x: x0 + m.x - 11, y: stripHeight - 20)
                    .onTapGesture { model.jump(toStackKey: m.key, in: st.id) }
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
                Text("A group")     // the thing: "Group" is the button that makes one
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
        .accessibilityLabel(loc(st.open ? "Close group" : "Open group"))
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

    /// A mouse wheel or trackpad scroll over the timeline: down moves forward in time, ⌘ zooms around the playhead.
    private func wheel(_ dy: CGFloat, zoom: Bool) {
        if zoom {
            let k: CGFloat = exp(-dy / 200)
            let px: CGFloat = model.pxPerSec * k
            model.pxPerSec = min(max(px, 6), 800)
            zoomBase = model.pxPerSec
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
            model.trimBegan(id, leading: leading)
        case .changed:
            trimFinger = (id, leading, delta, x)
            model.trimChanged(id, leading: leading, delta: delta + trimAuto)
        case .ended:
            trimFinger = nil
            trimAuto = 0
            model.trimEnded(id, leading: leading)
            withAnimation(.easeOut(duration: 0.25)) { follow() }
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

    // MARK: Reorder

    /// Where the dragged tile is drawn relative to its current slot, so it stays under the finger.
    private func draggedOffset(_ shown: [Clip]) -> CGFloat {
        guard let r = reorder else { return 0 }
        let original = model.project.clips
        return slotX(original, r.from) + r.dragX + r.scrolled - slotX(shown, r.to)
    }

    /// A straight swipe up on the selected clip copies it as an overlay (see `EditorModel.liftBegin`): up a
    /// little and the copy is there, sideways moves it, back down takes it away, let go keeps it.
    private func swipeUp(_ phase: ClipTile.TrimPhase, start: CGPoint, moved: CGSize) {
        switch phase {
        case .began:
            swipeFrom = nil
            guard reorder == nil, model.slip == nil, model.trim == nil, model.pick == nil,
                  let id = model.selectedClipID,
                  let i = model.project.clips.firstIndex(where: { $0.id == id }) else { return }
            let clips = model.project.clips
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
        if model.clipLift != nil { model.liftMove(by: Double(dx / max(model.pxPerSec, 0.001))) }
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
            let target = slotX(clips, i) + blockWidth(clips, ids) / 2
            scrollPos.scrollTo(x: target)
            reorder = Reorder(id: id, ids: ids, from: i, to: i, savedPx: saved, fingerX: fingerX, scrollX: target)
        case .changed:
            guard var r = reorder, r.id == id else { return }
            r.dragX = dx
            r.fingerX = fingerX
            // a closed Stack is one unit here: the block goes before or after it, never between its clips
            let others = clips.filter { !r.ids.contains($0.id) }
            let to = ClipMove.slot(left: slotX(clips, r.from) + r.dragX + r.scrolled,
                                   units: reorderUnits(others).map { u in (u.count, u.reduce(0) { $0 + width($1) }) })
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
        var side = EdgePush()
        while !Task.isCancelled, model.edgeEditing {
            let limit = model.roll?.atLimit ?? model.trim?.atLimit ?? false
            if let f = trimFinger, !limit {
                let push = side.push(f.x, width: screenW)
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
        var side = EdgePush()
        while !Task.isCancelled, let x = model.laneFinger {
            let push = side.push(x, width: screenW)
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
        var side = EdgePush(), slid = false
        // the finger is up: the playhead is where its line stands now, like after sliding the strip by hand (Split or
        // a new text landed where it had been before the picking)
        defer { if slid { model.scrubFrame(to: Double(max(0, offsetX) / model.pxPerSec)) } }
        while !Task.isCancelled, let x = pickFinger {
            let push = side.push(x, width: screenW)
            if push != 0 {
                let maxX = max(0, CGFloat(model.duration) * model.pxPerSec)
                let next = min(max(offsetX + push * 9, 0), maxX)
                if abs(next - offsetX) > 0.01 {
                    slid = true
                    scrollPos.scrollTo(x: next)
                    offsetX = next
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// Finger near the left or right edge while dragging a clip: slide the strip that way.
    private func autoScroll() async {
        var side = EdgePush()
        while !Task.isCancelled, reorder != nil {
            if var r = reorder {
                let push = side.push(r.fingerX, width: screenW, zone: 56)
                let edge: CGFloat = push < 0 ? -1 : push > 0 ? 1 : 0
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
                ctx.fill(Path(CGRect(x: x - 0.5, y: 20, width: 1, height: size.height - 20)), with: .color(.white.opacity(a)))
                if m.level == 2 {
                    ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: 7)), with: .color(Theme.accent.opacity(0.8)))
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
            let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300]
            let step = steps.first { CGFloat($0) * pxPerSec >= 70 } ?? 600
            let t0 = Double((offsetX - half) / pxPerSec)
            let t1 = Double((offsetX - half + width) / pxPerSec)
            var t = (max(0, t0) / step).rounded(.down) * step
            while t <= t1 {
                let x = CGFloat(t) * pxPerSec - offsetX + half
                ctx.fill(Path(CGRect(x: x, y: size.height - 6, width: 1, height: 6)), with: .color(.white.opacity(0.35)))
                let label = step < 1 ? String(format: "%.1f", t) : Fmt.duration(t).replacingOccurrences(of: ".0s", with: "s")
                ctx.draw(Text(label).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.5)),
                         at: CGPoint(x: x + 3, y: size.height - 12), anchor: .leading)
                let hx = x + CGFloat(step / 2) * pxPerSec
                ctx.fill(Path(ellipseIn: CGRect(x: hx - 1, y: size.height - 4, width: 2, height: 2)), with: .color(.white.opacity(0.25)))
                t += step
            }
        }
    }
}

/// An empty place on the main track (iOS 1.6 05): barely there, the background shows and only the layers over it. A tap
/// picks it (lime), then it can be closed. `opening`: a layer is just being dragged out there.
struct GapTile: View {
    let width: CGFloat
    let height: CGFloat
    let length: Double
    var selected = false
    var opening = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        shape.fill(.white.opacity(selected ? 0.1 : 0.045))
            .overlay {
                shape.strokeBorder(selected || opening ? Theme.accent : .white.opacity(0.22),
                                   style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected ? [] : [4, 4]))
            }
            .overlay(alignment: .topLeading) {
                if width > 44 {
                    Text(Fmt.duration(length))
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(selected || opening ? Theme.accent : .white.opacity(0.5))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .padding(4)
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .accessibilityLabel(loc("Empty place"))
    }
}

/// One clip on the strip: filmstrip thumbnails, duration and speed labels, trim handles when selected.
/// Equatable on what it draws (not its callbacks, which only name the clip): the timeline is drawn again on every
/// playback tick, and without this every tile, its filmstrip and its waveform were too (1.4.1).
struct ClipTile: View, Equatable {
    static func == (a: ClipTile, b: ClipTile) -> Bool {
        guard a.keyGroup == b.keyGroup else { return false }
        return a.clip == b.clip && a.pxPerSec == b.pxPerSec && a.height == b.height && a.inset == b.inset
            && a.selected == b.selected && a.trim == b.trim && a.lifted == b.lifted && a.lead == b.lead
            && a.trail == b.trail && a.rollLead == b.rollLead && a.rollTrail == b.rollTrail && a.rollEdge == b.rollEdge
            && a.rollAtLimit == b.rollAtLimit && a.rollDelta == b.rollDelta && a.showFrames == b.showFrames
    }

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
    /// The function whose keyframes are being edited (their diamonds are full).
    var keyGroup = KeyGroup.move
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

    var body: some View {
        let w = max(6, CGFloat(clip.duration) * pxPerSec - inset)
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
        .background(Self.tint(clip.mediaFile))
        .clipped()
        .overlay(alignment: .topLeading) {
            if w > 44 {
                HStack(spacing: 4) {
                    Text(Fmt.duration(clip.duration))
                    if let s = clip.speedLabel {
                        if clip.hasCurve {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 9, weight: .bold))
                        } else {
                            Text(s)
                        }
                    }
                }
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                .padding(4)
            }
        }
        .overlay(alignment: .bottomLeading) { clipWave(w) }
        .overlay(alignment: .bottomLeading) {
            if clip.volume < 0.999 && w > 30 {
                Image(systemName: clip.volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.1.fill")
                    .font(.system(size: 9))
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
            ForEach(KeyMark.all(clip.keyframes, editing: keyGroup, side: 8, x: { CGFloat(rt.local(atSource: $0.t)) * pxPerSec })) { m in
                Image(systemName: "diamond.fill")
                    .font(.system(size: m.full ? 11 : 8, weight: .bold))
                    .foregroundStyle(Theme.accent.opacity(m.full ? 1 : 0.5))
                    .shadow(color: .black.opacity(0.8), radius: 1.5)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .offset(x: m.x - 11, y: -2)
                    .onTapGesture { onKeyframe(m.key) }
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
            if selected || rollEdge != nil {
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
            enabled: selected || holding)
    }

    /// The clip's own sound as a waveform along its bottom edge (AUD-03), like the sound rows draw theirs: it
    /// follows trims, speed (curves too) and fades; dim when the clip is muted. Nothing for a clip without sound.
    @ViewBuilder
    private func clipWave(_ w: CGFloat) -> some View {
        if showFrames, !clip.still, w > 12, let peaks = waves.peaks(clip.mediaFile), !peaks.isEmpty {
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
    @ObservedObject var model: EditorModel
    let track: Int
    /// How far down the layer rows are (a line pulled down past this becomes a text).
    var layersHeight: CGFloat = 30
    @State private var dragStart: (id: UUID, start: Double, end: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?
    @State private var lift: CGFloat = 0

    static let height: CGFloat = 18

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
            // selected for editing: every line of a long video was built again on every playback tick (1.4.1)
            let reach = Double(2000 / max(px, 0.001))
            let now = model.currentTime
            ForEach(selected || dragStart != nil ? cues : cues.filter { $0.end >= now - reach && $0.start <= now + reach }) { cue in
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
        let fill: Color = role == .target ? Theme.accent.opacity(0.45) : lit ? Theme.accent : Theme.accent.opacity(selected ? 0.4 : 0.22)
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
                if tapped && model.mergePick == nil {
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
            .contentShape(OutsetX(dx: tapped && model.mergePick == nil ? LaneEdge.width + 8 : 0))
            .onTapGesture {
                switch role {
                case .none: model.tapCaption(cue, track: track)
                case .target: model.finishMerge(with: cue.id)
                case .source, .dim: model.mergePick = nil
                }
            }
            .gesture(HoldToDrag(
                onBegan: { x in
                    guard selected, model.mergePick == nil else { return }
                    if model.tappedCue != cue.id { model.tapCaption(cue, track: track) }
                    dragStart = (cue.id, cue.start, cue.end)
                    active = (cue.id, .move, 0)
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
                    guard active?.id == cue.id else { return }
                    let was = lifted
                    lift = max(0, dy)
                    if was != lifted { UISelectionFeedbackGenerator().selectionChanged() }
                }))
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
enum LaneDragMode { case move, head, tail }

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

    final class Coordinator {
        var startX: CGFloat = 0
        var startY: CGFloat = 0
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.18
        g.allowableMovement = 10
        g.cancelsTouchesInView = false
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: UILongPressGestureRecognizer, context: Context) {
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let loc = g.location(in: g.view?.window)
        let x = loc.x
        switch g.state {
        case .began:
            context.coordinator.startX = x
            context.coordinator.startY = loc.y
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
    /// Layer thumbnails: a video's frame from the filmstrip frames, a picture shrunk (1.5).
    @ObservedObject private var thumbs = ThumbnailCache.shared
    @ObservedObject private var pictures = LayerThumbs.shared
    /// Video layers' own sound (iOS 1.5 26).
    @ObservedObject private var waves = WaveformCache.shared
    @State private var dragStart: (start: Double, duration: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?
    /// Held block moving up / down: how far, and which row it would land in.
    @State private var lift: (id: UUID, dy: CGFloat)?
    /// A finger on an edge handle. Resets by itself when the system cancels the touch (onEnded doesn't run then),
    /// so the trim ends and the editor's touch lock lets go.
    @GestureState private var edgeDown = false
    /// The precise trim popup took over the held edge: it does nothing until the finger lifts.
    @State private var handedOver: UUID?

    static let rowHeight: CGFloat = 22
    static let rowStep: CGFloat = rowHeight + 3

    /// Rows times their height, with the 3 pt gaps between them (one row per track).
    static func height(_ list: [Overlay]) -> CGFloat {
        let n = CGFloat(max(1, Set(list.map { $0.track ?? 0 }).count))
        return list.isEmpty ? 0 : n * rowHeight + (n - 1) * 3
    }

    var body: some View {
        let px = model.pxPerSec
        let rows = model.project.overlayRows()
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: CGFloat(model.duration) * px, height: Self.rowHeight)
                    ForEach(row) { o in block(o, px: px, row: r, rows: rows.count) }
                }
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

    @ViewBuilder
    private func blockFill(_ o: Overlay, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        if o.isAdjustment {
            let ink: Color = selected ? .black.opacity(0.16) : .white.opacity(0.1)
            shape.fill(selected ? Theme.accent : Self.adjustTint)
                .overlay { DiagonalStripes(gap: 7).stroke(ink, lineWidth: 2.5).clipShape(shape) }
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
        let thumb = w > 26 ? layerThumb(o) : nil
        return HStack(spacing: 4) {
            if let thumb {
                // what the layer shows, so you see what you are editing (1.5)
                Image(uiImage: thumb).resizable().scaledToFill()
                    .frame(width: min(34, max(14, (Self.rowHeight - 4) * CGFloat(o.aspect ?? 1))), height: Self.rowHeight - 4)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(.leading, -3)
            }
            if owner != nil { Image(systemName: "square.stack.3d.up.fill").font(.system(size: 8, weight: .bold)) }
            Image(systemName: o.icon).font(.system(size: 9, weight: .bold))
            // a text shows its words; the others their kind, in the app's language
            Text(o.isText ? o.title.replacingOccurrences(of: "\n", with: " ") : loc(o.title))
                .font(.system(size: 9, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(selected || slipping ? .black : .white)
        .padding(.horizontal, 5)
        .frame(width: w, height: Self.rowHeight, alignment: .leading)
        .background { blockFill(o, selected: selected || slipping) }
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
                ForEach(KeyMark.all(o.keyframes, editing: o.canKey(model.keyGroup) ? model.keyGroup : o.restGroup, side: 6,
                                    x: { CGFloat($0.t) * px })) { m in
                    Image(systemName: "diamond.fill")
                        .font(.system(size: m.full ? 8 : 6, weight: .bold))
                        .foregroundStyle((selected ? Color.black : Theme.accent).opacity(m.full ? 1 : 0.5))
                        .frame(width: 8)
                        .offset(x: m.x - 4)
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
            if selected {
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
        .contentShape(OutsetX(dx: selected ? LaneEdge.width + 8 : 0))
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
                .accessibilityLabel(loc(st.open ? "Close group" : "Open group"))
            }
        }
        .onTapGesture {
            if model.pick != nil { model.togglePick(o.id); return }
            // a closed Stack of layers only: a tap on any of its layers selects the Stack (like its clips would)
            if let st = owner, st.isLayersOnly, !st.open {
                model.selectStack(model.selectedStackID == st.id ? nil : st.id)
                return
            }
            // tap 1 selects, tap 2 deselects
            if selected { model.selectOverlay(nil) } else { model.selectOverlay(o.id) }
        }
        .gesture(HoldToDrag(
            onBegan: { x in
                model.selectOverlay(o.id)
                dragStart = (o.start, o.duration)
                active = (o.id, .move, 0)
                model.laneDragBegan(x)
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
                if let l = lift, l.id == o.id {
                    let t = target(l.dy, from: row, rows: rows)
                    lift = nil
                    if t != row { model.moveOverlayRow(o.id, to: t) }
                }
            },
            onVertical: { dy in
                let was = lift.map { target($0.dy, from: row, rows: rows) }
                lift = (o.id, dy)
                if was != nil, was != target(dy, from: row, rows: rows) { UISelectionFeedbackGenerator().selectionChanged() }
            },
            enabled: model.pick == nil && !locked))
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
        // past the ends of the video: held there first (an adjustment layer stays inside)
        let free = model.project.overlays.first { $0.id == a.id }?.holdsVideo ?? false
        func edge(_ t: Double) -> Double { model.snapEdge(free ? model.pastEnds(t) : t, .overlay, id: a.id) }
        switch a.mode {
        case .move:
            var s = d.start + dt
            // moving it between rows: the time stays put unless the finger clearly goes sideways too
            if let l = lift, l.id == a.id, abs(l.dy) > Self.rowStep * 0.6, abs(a.dx) < 16, abs(model.laneAuto) < 1e-6 {
                s = d.start
            } else {
                if free { s = model.pastEnds(start: s, length: d.duration) }
                s = model.snapMove(start: s, length: d.duration, .overlay, id: a.id)
            }
            model.overlayTiming(a.id, start: s, duration: d.duration, done: false)
        case .head:
            let ns = min(max(free ? -Clip.gapLength : 0, edge(d.start + dt)), d.start + d.duration - 0.2)
            model.overlayTiming(a.id, start: ns, duration: d.start + d.duration - ns, done: false)
        case .tail:
            let ne = edge(d.start + d.duration + dt)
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
    @ObservedObject private var waves = WaveformCache.shared
    @ObservedObject private var beatCache = BeatCache.shared
    @State private var dragStart: (start: Double, duration: Double, inPoint: Double)?
    @State private var active: (id: UUID, mode: LaneDragMode, dx: CGFloat)?

    static let rowHeight: CGFloat = 30
    static let maxRows = 3
    /// Sound blocks: lime (a little dimmer until selected), the waveform dark green.
    static let ink = Color(red: 0.16, green: 0.30, blue: 0.04)

    static func rows(_ list: [AudioItem]) -> [[AudioItem]] {
        var rows: [[AudioItem]] = []
        for a in list {
            if let i = rows.firstIndex(where: { r in r.allSatisfy { $0.end <= a.start + 0.001 || $0.start >= a.end - 0.001 } }),
               i < maxRows {
                rows[i].append(a)
            } else if rows.count < maxRows {
                rows.append([a])
            } else {
                rows[maxRows - 1].append(a)
            }
        }
        return rows
    }

    static func height(_ list: [AudioItem]) -> CGFloat {
        let n = CGFloat(rows(list).count)
        return list.isEmpty ? 0 : n * rowHeight + (n - 1) * 3
    }

    var body: some View {
        let px = model.pxPerSec
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(Self.rows(model.project.audio).enumerated()), id: \.offset) { _, row in
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: CGFloat(model.duration) * px, height: Self.rowHeight)
                    ForEach(row) { a in block(a, px: px) }
                }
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

    private func block(_ a: AudioItem, px: CGFloat) -> some View {
        let slipping = model.slip?.id == a.id
        let selected = a.id == model.selectedAudioID && model.pick == nil && !slipping
        let w = max(10, CGFloat(a.duration) * px)
        return HStack(spacing: 4) {
            Image(systemName: a.volume < 0.01 ? "speaker.slash.fill" : "waveform").font(.system(size: 10, weight: .bold))
            if a.reverse != nil { Image(systemName: "backward.fill").font(.system(size: 8, weight: .bold)) }
            if a.speech != nil { Image(systemName: "person.wave.2.fill").font(.system(size: 8, weight: .bold)) }
            if a.audioFX?.known.isEmpty == false { Image(systemName: "waveform.path.ecg").font(.system(size: 8, weight: .bold)) }
            Text(a.name).font(.system(size: 9, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 5)
        .frame(width: w, height: Self.rowHeight, alignment: .leading)
        .background { soundBlock(a, selected: selected || slipping, width: w, px: px) }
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
            if selected {
                HStack(spacing: 0) {
                    edge(a, leading: true, px: px)
                    Color.clear.frame(width: w).allowsHitTesting(false)
                    edge(a, leading: false, px: px)
                }
                .offset(x: -LaneEdge.width)
            }
        }
        .overlay { if let pk = model.pick, pk.kind.forSounds { PickMark(source: pk.source == a.id, picked: pk.picked.contains(a.id)) } }
        .contentShape(OutsetX(dx: selected ? LaneEdge.width + 8 : 0))
        .onTapGesture {
            if model.pick != nil { model.togglePick(a.id); return }
            // tap 1 selects, tap 2 deselects
            if selected { model.selectAudio(nil) } else { model.selectAudio(a.id) }
        }
        .gesture(HoldToDrag(
            onBegan: { x in
                model.selectAudio(a.id)
                dragStart = (a.start, a.duration, a.inPoint)
                active = (a.id, .move, 0)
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
            enabled: model.pick == nil))
        .disabledLook(a.isOff)
        .offset(x: CGFloat(a.start) * px)
        .zIndex(selected ? 1 : 0)
    }

    /// The block: its color, the waveform rising from the bottom, the fades as ramps at the ends.
    private func soundBlock(_ a: AudioItem, selected: Bool, width w: CGFloat, px: CGFloat) -> some View {
        let f = a.fades
        let len: Double = max(a.duration, 0.01)
        return ZStack {
            Theme.accent.opacity(selected ? 1 : 0.78)
            if let peaks = waves.peaks(a.file), !peaks.isEmpty {
                WaveformShape(peaks: peaks, from: a.inPoint, length: a.duration * a.speed,
                              fadeIn: f.in / len, fadeOut: f.out / len)
                    .fill(Self.ink)
            } else {
                Wave(seed: a.file.hashValue).fill(Self.ink.opacity(0.4))
            }
            FadeRamp(fadeIn: CGFloat(f.in) * px, fadeOut: CGFloat(f.out) * px)
            if a.beatsOn == true, let b = beatCache.beats(a.file) {
                BeatTicks(beats: b, note: a.beatNote ?? 4, from: a.inPoint, speed: a.speed, length: a.duration, px: px)
                    .fill(Self.ink)
            }
            if let map = a.robo { RoboSections(map: map, item: a, px: px) }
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

    var body: some View {
        let s = CGFloat(CutButtons.size)
        Group {
            CutBallFace(filled: filled)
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
                .contentShape(Rectangle())
        }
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
    static let top: CGFloat = 26       // ruler
    static let strip: CGFloat = 60     // clips
    static let gap: CGFloat = 4
    static let empty: CGFloat = 20     // a lane with nothing in it yet
    static let bottom: CGFloat = 10

    let layers: CGFloat
    let music: CGFloat
    let captions: CGFloat
    /// Basic mode has no picture / video overlays (unless the project already has some): no + for them.
    let showOverlay: Bool

    /// `liveTake`: a voiceover is recording, its block gets a sound row of its own.
    /// `newCaption`: a dashed lane for a captions track about to be made (picking where captions go).
    init(_ p: Project, pro: Bool, liveTake: Bool = false, newCaption: Bool = false) {
        showOverlay = pro || p.overlays.contains { !$0.isText }
        // room for the island's two + (text, picture) next to the layers
        let least = showOverlay ? Self.empty * 2 + Self.gap : Self.empty
        layers = max(least, OverlayLane.height(p.overlays))
        let rows: CGFloat = p.audio.isEmpty ? 0 : AudioLane.height(p.audio)
        let gap: CGFloat = rows > 0 ? 3 : 0
        let live: CGFloat = rows + gap + AudioLane.rowHeight
        music = liveTake ? live : (p.audio.isEmpty ? Self.empty : rows)
        let n = CGFloat(p.captionTracks.count + (newCaption && !p.captionTracks.isEmpty ? 1 : 0))
        captions = n == 0 ? 0 : n * CaptionLane.height + (n - 1) * 3
    }

    var total: CGFloat {
        Self.top + Self.strip + Self.gap + layers + Self.gap + music + (captions > 0 ? Self.gap + captions : 0) + Self.bottom
    }

    /// Captions and layers sit above the clip strip: how far down (below the ruler) the strip starts.
    var aboveStrip: CGFloat { (captions > 0 ? captions + Self.gap : 0) + layers + Self.gap }

    /// From the top of caption track k down to the layers lane (a line pulled down past this becomes a text).
    func captionToLayers(_ k: Int) -> CGFloat {
        let n = captions > 0 ? Int(((captions + 3) / (CaptionLane.height + 3)).rounded()) : 0
        return CGFloat(max(0, n - k)) * (CaptionLane.height + 3) + Self.gap
    }
}

/// Tap the selected clip again: its most used tools float above it.
extension TimelineView {
    /// The quick menu of a selected Stack (its second tap): the things only a Stack does, plus Duplicate and Delete.
    func stackQuickItems(_ st: ClipStack) -> [QuickMenu.Item] {
        func run(_ f: @escaping () -> Void) -> () -> Void { { model.quickMenuStackID = nil; f() } }
        return [
            .init(icon: ToolLabel.openStack, label: "Open group", action: run { model.toggleStackOpen(st.id) }),
            .init(icon: "scissors", label: "Split", action: run { model.splitStack() }),
            .init(icon: ToolLabel.stackLayers, label: "Layers", tint: st.layerIDs.isEmpty ? .white : Theme.accent,
                  action: run { model.startStackLayersPick() }),
            .init(icon: "plus.square.on.square", label: "Duplicate", action: run { model.duplicateStack() }),
            .init(icon: "square.stack.3d.up.slash", label: "Ungroup", action: run { model.unstackSelected() }),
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
            if let unstack { button("square.stack.3d.up.slash", "Ungroup", action: unstack) }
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
                Group {
                    // the same drawn icons as in the tool bar
                    if icon == ToolLabel.openStack {
                        OpenStackIcon(size: 17, weight: .semibold)
                    } else if icon == ToolLabel.stackLayers {
                        LayersPlusIcon(size: 17, weight: .semibold)
                    } else {
                        Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                    }
                }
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


/// Scroll events from a mouse wheel or trackpad over the timeline (no touches). Reports the vertical
/// movement since the last event, and whether ⌘ is held. Sideways trackpad scrolling stays with the strip itself.
struct WheelScrub: UIGestureRecognizerRepresentable {
    var enabled = true
    let changed: (CGFloat, Bool) -> Void

    final class Coordinator {
        var last: CGFloat = 0
        var vertical: Bool?          // decided by the first movement of each scroll
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.allowedScrollTypesMask = .all
        g.allowedTouchTypes = []          // fingers keep the strip's own scrolling
        g.cancelsTouchesInView = false
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        g.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        let t = g.translation(in: g.view)
        switch g.state {
        case .began, .changed:
            if g.state == .began { c.last = 0; c.vertical = nil }
            if c.vertical == nil && (t.x != 0 || t.y != 0) { c.vertical = abs(t.y) >= abs(t.x) }
            guard c.vertical == true else { return }
            let dy: CGFloat = t.y - c.last
            c.last = t.y
            if dy != 0 { changed(dy, g.modifierFlags.contains(.command)) }
        default:
            c.last = 0
            c.vertical = nil
        }
    }
}


/// A straight swipe up (no more than about 18 degrees off vertical): anything sideways or slanted is left
/// to the scrolling and the other gestures, so navigating never turns a clip into an overlay by accident.
struct SwipeUp: UIGestureRecognizerRepresentable {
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
    static let font = Font.system(size: 9, weight: .bold)
    private static let uiFont = UIFont.systemFont(ofSize: 9, weight: .bold)
    private static var cache: [String: CGFloat] = [:]

    static func width(_ s: String) -> CGFloat {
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
