import SwiftUI

// MARK: Row switches (lock, hide, mute, solo, row volume)

extension EditorModel {
    /// Turns one switch of row `key` on or off (one undo step). Locking a row lets go of what's selected in it.
    func toggleTrack(_ key: String, _ field: WritableKeyPath<TrackState, Bool?>) {
        mutate { p in p.setTrackState(key) { s in s[keyPath: field] = s[keyPath: field] == true ? nil : true } }
        if project.trackState(key).isLocked { dropSelection(inRow: key) }
    }

    /// The row's volume, a gain from silence up to +32 dB (block 33). `live`: while dragging (shown, not yet heard);
    /// the end is one undo step from where it began.
    func setTrackVolume(_ key: String, _ v: Double, live: Bool, from start: Double? = nil) {
        let v = v.isFinite ? min(max(v, 0), Gain.max) : 1
        if live {
            project.setTrackState(key) { $0.volume = v }
            return
        }
        if let start { project.setTrackState(key) { $0.volume = start } }
        mutate { p in p.setTrackState(key) { $0.volume = abs(v - 1) < 0.005 ? nil : v } }
    }

    func trackLocked(_ key: String) -> Bool { project.trackState(key).isLocked }

    // MARK: Block 33: like DaVinci

    /// Option + click on M or S: only this sound row has it, the other sound rows lose it (one undo step).
    /// When it already was the only one: off.
    func toggleTrackOnly(_ key: String, _ field: WritableKeyPath<TrackState, Bool?>) {
        let rows = project.allTrackKeys.filter { $0.hasPrefix("a") }
        let alone = project.trackState(key)[keyPath: field] == true
            && !rows.contains { $0 != key && project.trackState($0)[keyPath: field] == true }
        mutate { p in
            for r in Set(rows + [key]) { p.setTrackState(r) { s in s[keyPath: field] = !alone && r == key ? true : nil } }
        }
    }

    /// Shift + click on a lock: every row locked, or all unlocked when they all were (one undo step).
    func toggleAllLocks() {
        let keys = project.allTrackKeys
        let all = !keys.isEmpty && keys.allSatisfy { project.trackState($0).isLocked }
        mutate { p in for k in keys { p.setTrackState(k) { $0.locked = all ? nil : true } } }
        if !all { for k in keys { dropSelection(inRow: k) } }
    }

    /// The row's color (nil: none). Only the timeline changes: nothing to rebuild.
    func setTrackColor(_ key: String, _ c: TrackColor?) {
        guard project.trackState(key).color != c?.rawValue else { return }
        mutateLook { p in p.setTrackState(key) { $0.color = c?.rawValue } }
    }

    /// The row's own name in its header; empty: back to V1, A1...
    func renameTrack(_ key: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let new: String? = n.isEmpty ? nil : String(n.prefix(40))
        if renamingTrack == key { renamingTrack = nil }
        guard project.trackState(key).name != new else { return }
        mutateLook { p in p.setTrackState(key) { $0.name = new } }
    }

    /// Clips, layers, sounds and caption lines get their own color (nil: their track's again), one undo step.
    func setItemColor(_ c: TrackColor?, ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        mutateLook { $0.setItemColor(c, ids: ids) }
    }

    /// What Clip color goes on after a right click on clip `id`: every selected clip when it is one of them, the
    /// whole Stack when it is in a closed one, else just that clip.
    func colorTargets(clip id: UUID) -> Set<UUID> {
        var ids: Set<UUID> = finderClipIDs.contains(id) ? Set(finderClipIDs) : [id]
        for st in project.stacks where !st.open && !ids.isDisjoint(with: st.clipIDs) { ids.formUnion(st.clipIDs) }
        return ids
    }

    /// Nothing in a locked row stays selected.
    private func dropSelection(inRow key: String) {
        if key == TrackKey.main {
            if selectedClipID != nil { selectedClipID = nil }
            if selectedStackID != nil { selectedStackID = nil }
            return
        }
        if key.hasPrefix("c") {
            if captionsSelected, TrackKey.captions(project.activeCaption + 1) == key { captionsSelected = false }
            return
        }
        let rows = project.rowOfItems()
        if let id = selectedOverlayID, rows[id] == key { selectedOverlayID = nil }
        if let id = selectedAudioID, rows[id] == key { selectedAudioID = nil }
    }

    /// A click on a locked row. On the Mac the lock in the row's header opens it; without headers (iPhone, iPad)
    /// a second tap right after the note unlocks the row.
    func lockedRowTapped(_ key: String) {
        let now = Date()
        if !Device.mac, let last = lockedTap, last.key == key, now.timeIntervalSince(last.at) < 2.5 {
            lockedTap = nil
            toggleTrack(key, \.locked)
            showToast(String(format: loc("%@ unlocked"), TrackKey.label(key)))
            return
        }
        lockedTap = (key, now)
        showToast(String(format: loc(Device.mac ? "%@ is locked" : "%@ is locked. Tap again to unlock"), TrackKey.label(key)),
                  seconds: 2.2)
    }
}

/// Over a locked row: catches clicks (the blocks under it don't get them) and says the row is locked.
struct LockedRowCatcher: View {
    @ObservedObject var model: EditorModel
    let key: String

    var body: some View {
        if model.trackLocked(key) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { model.lockedRowTapped(key) }
        }
    }
}

// MARK: The Mac timeline's rows: vertical zoom and scroll (block 19b)

/// Mac: how far the timeline's rows (and their headers) are scrolled up. Its own object, so a scroll only draws the
/// rows' offset again, not the whole editor.
final class RowScroll: ObservableObject {
    @Published var y: CGFloat = 0
}

/// Mac: moves the timeline's rows (or their headers) up by the scroll, never past what doesn't fit.
struct RowOffset: ViewModifier {
    @ObservedObject var scroll: RowScroll
    let limit: CGFloat

    func body(content: Content) -> some View {
        content.offset(y: -min(max(0, scroll.y), limit))
    }
}

extension EditorModel {
    /// Mac, a plain wheel over the timeline or its headers: the rows that don't fit move up and down.
    /// False when they all fit (nothing to scroll).
    func wheelRows(_ dy: CGFloat, limit: CGFloat) -> Bool {
        guard limit > 0 else { return false }
        let y = min(max(0, min(rowScroll.y, limit) - dy), limit)
        if y != rowScroll.y { rowScroll.y = y }
        return true
    }

    /// Mac, Shift + wheel (block 28): the rows get taller or shorter. Over the Animation band its values zoom instead.
    func wheelRowHeight(_ d: CGFloat) {
        if animOpen && animUI.hover { animWheel(d); return }
        setRowZoom(rowZoom * exp(-d / 200))
    }

    func setRowZoom(_ z: CGFloat) {
        let r = TimelineRows.zoomRange
        let v = min(max(z, r.lowerBound), r.upperBound)
        if abs(v - rowZoom) > 0.001 { rowZoom = v }
    }
}

/// Mac, above the track headers (next to the ruler): how tall the rows are. Drag the knob, double click for the
/// usual height. Shift + wheel over the timeline does the same.
struct RowZoomSlider: View {
    @ObservedObject var model: EditorModel
    @State private var start: CGFloat?

    var body: some View {
        let r = TimelineRows.zoomRange
        let f = (model.rowZoom - r.lowerBound) / (r.upperBound - r.lowerBound)
        HStack(spacing: TimelineRows.fixed(5)) {
            Image(systemName: "arrow.up.and.down")
                .font(.system(size: TrackHeaders.glyph * 0.9, weight: .bold))
                .foregroundStyle(Theme.muted)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12)).frame(height: 3)
                    Capsule().fill(.white.opacity(0.45)).frame(width: max(3, w * f), height: 3)
                    Circle().fill(.white)
                        .frame(width: TimelineRows.fixed(10), height: TimelineRows.fixed(10))
                        .offset(x: w * f - TimelineRows.fixed(5))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let s = start ?? model.rowZoom
                            start = s
                            let s0 = (s - r.lowerBound) / (r.upperBound - r.lowerBound)
                            let nf = min(max(s0 + v.translation.width / max(w, 1), 0), 1)
                            model.setRowZoom(r.lowerBound + nf * (r.upperBound - r.lowerBound))
                        }
                        .onEnded { _ in start = nil }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.setRowZoom(1) })
            }
        }
        .macPointer(.resizeLeftRight)
        .help(loc("Track height"))
        .accessibilityElement()
        .accessibilityLabel(loc("Track height"))
        .accessibilityValue("\(Int((model.rowZoom * 72).rounded()))")
        .accessibilityAdjustableAction { d in model.setRowZoom(model.rowZoom + (d == .increment ? 0.1 : -0.1)) }
    }
}

// MARK: The Mac's track headers

/// Left of the Mac timeline: one header per row, lined up with the rows. Captions on top, then the layer rows
/// (V2, V3... counted from the clips up), the clips (V1), the sound rows (A1, A2...). Video rows and captions get
/// a lock and an eye, sound rows a lock, M (mute), S (solo) and a little volume bar.
struct TrackHeaders: View {
    @ObservedObject var model: EditorModel
    let lanes: LaneLayout
    /// The + buttons (the iPhone's add island; on the Mac time 0 sits where the island was).
    var add: ((AddSpot) -> AnyView)? = nil

    /// The timeline's height on screen (its rows scroll when they don't fit). 0: as tall as the rows.
    var height: CGFloat = 0

    /// `layers`: a text, or (Pro) a picture or video, both land in the layer rows.
    enum AddSpot { case clips, layers, sound }

    /// The captions' band (headers and rows): a faint violet, so captions read apart from the video rows.
    static let captionTint = Color(red: 0.62, green: 0.5, blue: 1).opacity(0.07)

    /// Sizes from the table in docs/mac.md (column 150, text 13, buttons about 20 points on the screen).
    static var width: CGFloat { TimelineRows.fixed(150) }
    static var font: CGFloat { TimelineRows.fixed(13) }
    static var button: CGFloat { TimelineRows.fixed(20) }
    static var glyph: CGFloat { TimelineRows.fixed(11) }
    static var labelWidth: CGFloat { TimelineRows.fixed(30) }

    var body: some View {
        let limit = height > 0 ? max(0, lanes.total - height) : 0
        ZStack(alignment: .top) {
            rows
                .padding(.top, LaneLayout.top)
                .modifier(RowOffset(scroll: model.rowScroll, limit: limit))
                .frame(maxHeight: .infinity, alignment: .top)
            // next to the ruler: how tall the rows are (covers the headers scrolled up under it)
            RowZoomSlider(model: model)
                .padding(.horizontal, TimelineRows.fixed(8))
                .frame(height: LaneLayout.top)
                .background(Theme.panel)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                .opacity(model.pick == nil ? 1 : 0.3)
        }
        // as tall as the timeline (the rows inside may be taller: they scroll)
        .frame(width: Self.width, height: height > 0 ? height : nil, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .background(Theme.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
        .allowsHitTesting(!model.edgeEditing)
        // the wheel over the headers scrolls the rows too (Shift: their height)
        .gesture(WheelScrub(both: true) { dx, dy, mods, _ in
            switch WheelAction.mac(dx: dx, dy: dy, mods: mods) {
            case .rowHeight(let d)?: model.wheelRowHeight(d)
            case .rows(let d)?: _ = model.wheelRows(d, limit: limit)
            default: break
            }
        })
    }

    private var rows: some View {
        let p = model.project
        return VStack(alignment: .leading, spacing: LaneLayout.gap) {
            if !p.captionTracks.isEmpty {
                VStack(spacing: 3) {
                    ForEach(Array(p.captionTracks.indices), id: \.self) { k in
                        header(TrackKey.captions(k + 1), height: CaptionLane.height, icon: "captions.bubble", sound: false)
                    }
                }
                .frame(height: model.trackPick ? 0 : lanes.captions, alignment: .top)
                .clipped()
                // the captions' own band: a tint behind them and a line under it, like in the timeline
                .padding(.bottom, model.trackPick ? 0 : LaneLayout.captionGap - LaneLayout.gap)
                .background(alignment: .top) {
                    if !model.trackPick {
                        VStack(spacing: 0) {
                            Rectangle().fill(Self.captionTint).frame(height: lanes.captions + LaneLayout.captionGap / 2 + 4)
                            Rectangle().fill(Theme.line).frame(height: 1)
                        }
                        .padding(.horizontal, -4)
                        .padding(.top, -4)
                    }
                }
            }
            // layer rows, top row first: the top one has the highest number
            let rows = p.overlayRows().count
            VStack(spacing: 3) {
                ForEach(0..<rows, id: \.self) { r in
                    header(Project.layerKey(row: r, of: rows), height: OverlayLane.rowHeight, icon: nil, sound: false,
                           extra: r == 0 ? layerAdds : nil)
                }
                if rows == 0, let adds = layerAdds { placeholder("V2", height: lanes.layers, adds) }
            }
            .frame(height: model.trackPick ? 0 : lanes.layers, alignment: .bottom)
            .clipped()
            header(TrackKey.main, height: LaneLayout.strip, icon: "film", sound: false, extra: add?(.clips))
            // Mac (block 22): the Animation band's values, next to the band itself
            if lanes.anim > 0 { AnimHeader(model: model, ui: model.animUI, height: lanes.anim) }
            // Mac (block 28): the videos' own sound rows first (A1 = V1's sound), then the sounds
            let linked = lanes.linkedRows
            if linked > 0 {
                VStack(spacing: 3) {
                    ForEach(Array(p.shownLinkedRows().enumerated()), id: \.offset) { k, row in
                        linkedHeader(k + 1, video: row.video)
                    }
                }
                .frame(height: lanes.linked, alignment: .top)
            }
            let sounds = Project.audioRows(p.audio).count
            VStack(spacing: 3) {
                ForEach(0..<sounds, id: \.self) { r in
                    header(TrackKey.audio(r + 1), height: AudioLane.rowHeight, icon: nil, sound: true, name: "A\(linked + r + 1)")
                }
                if sounds == 0, let a = add?(.sound) { placeholder("A\(linked + 1)", height: lanes.music, a) }
            }
            .frame(height: lanes.music, alignment: .top)
        }
        .padding(.horizontal, 4)
        .opacity(model.pick == nil ? 1 : 0.3)
        .allowsHitTesting(model.pick == nil)
    }

    /// The + for the layer rows: a text, and (Pro, or a project that has them) a picture or video.
    private var layerAdds: AnyView? { add?(.layers) }

    /// A row with nothing in it yet: its name, dim, and its +.
    private func placeholder(_ name: String, height: CGFloat, _ adds: AnyView) -> some View {
        HStack(spacing: 3) {
            Text(name).font(.system(size: Self.font, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.muted)
                .frame(width: Self.labelWidth, alignment: .leading)
            Spacer(minLength: 0)
            adds
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }

    /// Mac (block 28): a linked sound row: its number and the video row it belongs to. Its switches are the video
    /// row's (hide, lock); the sound itself has Mute and Detach on its block (right click).
    private func linkedHeader(_ n: Int, video: String) -> some View {
        HStack(spacing: 3) {
            Text(verbatim: "A\(n)").font(.system(size: Self.font, weight: .heavy, design: .rounded)).monospacedDigit()
                .frame(width: Self.labelWidth, alignment: .leading)
            Image(systemName: "link").font(.system(size: Self.glyph, weight: .bold))
            Text(TrackKey.label(video)).font(.system(size: Self.font * 0.9, weight: .bold, design: .rounded))
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.muted)
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: LinkedSoundLane.rowHeight)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel2.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        .help(String(format: loc("Sound of %@, linked to its videos"), TrackKey.label(video)))
    }

    private func header(_ key: String, height: CGFloat, icon: String?, sound: Bool, extra: AnyView? = nil,
                        name: String? = nil) -> some View {
        let s = model.project.trackState(key)
        let big = height >= 40
        let heard = !sound || model.project.audioRowGain((Int(key.dropFirst()) ?? 1) - 1) > 0.001
        let fallback = name ?? TrackKey.label(key)
        let title = model.project.trackName(key, fallback: fallback)
        return HStack(spacing: 3) {
            if model.renamingTrack == key {
                // block 33: typing the row's name (Return keeps it, Esc leaves it, empty: back to V1, A1...)
                TrackNameField(model: model, key: key, placeholder: fallback)
            } else {
                HStack(spacing: 3) {
                    if big, let icon { Image(systemName: icon).font(.system(size: Self.glyph, weight: .bold)) }
                    Text(verbatim: title).font(.system(size: Self.font, weight: .heavy, design: .rounded)).monospacedDigit()
                        .lineLimit(1).truncationMode(.tail)
                }
                .foregroundStyle(s.isHidden || !heard ? Theme.muted : .white)
                // a name of its own may be longer than V1: it takes what's free, cut short with ... when it must
                .frame(minWidth: big && icon != nil ? Self.labelWidth + Self.glyph + 3 : Self.labelWidth, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.renamingTrack = key }
                .help(title == fallback ? loc("Double click to rename") : "\(title) (\(fallback))")
            }
            if let extra { extra }
            Spacer(minLength: 0)
            if sound {
                if height >= Self.button + 6 { TrackVolumeBar(model: model, key: key, value: s.gain, dim: !heard) }
                // Option + click (block 33, like DaVinci): only this row muted / solo
                letter("M", on: s.isMuted, tint: Color(red: 1, green: 0.42, blue: 0.38), help: "Mute (Option-click: only this track)") {
                    if MacKeys.held.contains(.alternate) { model.toggleTrackOnly(key, \.muted) } else { model.toggleTrack(key, \.muted) }
                }
                letter("S", on: s.isSolo, tint: Theme.accent, help: "Solo (Option-click: only this track)") {
                    if MacKeys.held.contains(.alternate) { model.toggleTrackOnly(key, \.solo) } else { model.toggleTrack(key, \.solo) }
                }
            } else {
                symbol(s.isHidden ? "eye.slash.fill" : "eye.fill", on: s.isHidden, tint: Color(red: 0.6, green: 0.78, blue: 1),
                       help: s.isHidden ? "Show track" : "Hide track") { model.toggleTrack(key, \.hidden) }
            }
            // Shift + click (block 33): every row locked, or all unlocked
            symbol(s.isLocked ? "lock.fill" : "lock.open.fill", on: s.isLocked, tint: Color(red: 1, green: 0.74, blue: 0.3),
                   help: s.isLocked ? "Unlock track (Shift-click: all tracks)" : "Lock track (Shift-click: all tracks)") {
                if MacKeys.held.contains(.shift) { model.toggleAllLocks() } else { model.toggleTrack(key, \.locked) }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel2))
        .overlay(alignment: .leading) {
            // block 33: the row's color, a strip down its left edge
            if let c = TrackColor.named(s.color) {
                UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 5).fill(c.color).frame(width: 4)
                    .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        .macMenu { TrackContextMenu(model: model, key: key, sound: sound) }   // block 29
        // block 33: the row's volume in dB (right click > Track volume)
        .popover(isPresented: Binding(get: { model.trackVolumeKey == key },
                                      set: { if !$0 && model.trackVolumeKey == key { model.trackVolumeKey = nil } })) {
            TrackVolumePopover(model: model, key: key, name: title)
        }
    }

    /// M or S: a letter in a small square, filled with its color when on.
    private func letter(_ t: String, on: Bool, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t)
                .font(.system(size: Self.glyph * 1.05, weight: .black, design: .rounded))
                .foregroundStyle(on ? .black : Theme.muted)
                .frame(width: Self.button, height: Self.button)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? tint : .white.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointer(.pointingHand)
        .accessibilityLabel(loc(help))
        .help(loc(help))
    }

    /// The eye or the lock: a symbol that takes its color when on.
    private func symbol(_ name: String, on: Bool, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: Self.glyph, weight: .bold))
                .foregroundStyle(on ? .black : Theme.muted)
                .frame(width: Self.button, height: Self.button)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? tint : .white.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointer(.pointingHand)
        .accessibilityLabel(loc(help))
        .help(loc(help))
    }
}

/// A sound row's volume: a little bar, drag sideways to change it (double click: back to 0 dB). Since block 33 it
/// is the dB slider's scale (the mark in the middle is 0 dB, the right end +32 dB), shown in dB while dragging.
struct TrackVolumeBar: View {
    @ObservedObject var model: EditorModel
    let key: String
    let value: Double
    var dim = false
    @State private var start: Double?

    static var width: CGFloat { TimelineRows.fixed(26) }

    var body: some View {
        let zero = Gain.position(1)
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.1))
            Capsule().fill(dim ? Theme.muted : (value > 1.001 ? Color(red: 1, green: 0.62, blue: 0.25) : Theme.accent))
                .frame(width: max(3, Self.width * Gain.position(value)))
            // 0 dB
            Rectangle().fill(.white.opacity(0.55)).frame(width: 1, height: TimelineRows.fixed(8))
                .offset(x: Self.width * zero - 0.5)
        }
        .frame(width: Self.width, height: TimelineRows.fixed(5))
        .overlay(alignment: .top) {
            if start != nil {
                Text(verbatim: MacTyped.local(Gain.label(value)))
                    .font(.system(size: 9, weight: .bold)).monospacedDigit()
                    .foregroundStyle(.black)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Capsule().fill(.white))
                    .fixedSize()
                    .offset(y: -16)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: TrackHeaders.button)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start == nil { start = value }
                    model.setTrackVolume(key, gain(from: start ?? value, dx: g.translation.width), live: true)
                }
                .onEnded { g in
                    let from = start ?? value
                    let v = gain(from: from, dx: g.translation.width)
                    start = nil
                    if abs(v - from) > 0.0001 { model.setTrackVolume(key, v, live: false, from: from) }
                }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.setTrackVolume(key, 1, live: false) })
        .macPointer(.resizeLeftRight)
        .accessibilityLabel(loc("Track volume"))
        .accessibilityValue(Gain.label(value))
        .help(loc("Track volume") + " " + MacTyped.local(Gain.label(value)))
    }

    /// The gain after a drag of `dx` points from `from`, on the dB slider's scale and steps.
    private func gain(from: Double, dx: CGFloat) -> Double {
        Gain.gain(position: Gain.position(from) + Double(dx / (Self.width * 2.5)))
    }
}

/// Block 33: a row's name being typed, right in its header.
struct TrackNameField: View {
    @ObservedObject var model: EditorModel
    let key: String
    let placeholder: String
    @State private var text = ""
    @State private var cancelled = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: TrackHeaders.font, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.accent, lineWidth: 1))
            .frame(maxWidth: .infinity)
            .focused($focused)
            .onAppear {
                text = model.project.trackState(key).name ?? ""
                focused = true
            }
            .onSubmit { model.renameTrack(key, text) }
            .onKeyPress(.escape) {
                cancelled = true
                model.renamingTrack = nil
                return .handled
            }
            .onChange(of: focused) { _, on in
                // clicked somewhere else: the name typed so far is kept
                if !on && !cancelled && model.renamingTrack == key { model.renameTrack(key, text) }
            }
    }
}

/// Block 33: a row's volume in dB, from silence to +32 dB (right click on a sound row's header > Track volume).
struct TrackVolumePopover: View {
    @ObservedObject var model: EditorModel
    let key: String
    let name: String
    @State private var start: Double?

    var body: some View {
        let g = model.project.trackState(key).gain
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: name).font(.system(size: 13, weight: .heavy, design: .rounded))
            MacGainRow(title: "Track volume", gain: g,
                       set: { model.setTrackVolume(key, $0, live: true) },
                       onEditingChanged: { on in
                           if on {
                               if start == nil { start = model.project.trackState(key).gain }
                           } else if let s = start {
                               start = nil
                               let v = model.project.trackState(key).gain
                               if abs(v - s) > 0.0001 { model.setTrackVolume(key, v, live: false, from: s) }
                           }
                       },
                       reset: { model.setTrackVolume(key, 1, live: false) })
        }
        .padding(14)
        .frame(width: 320)
    }
}
