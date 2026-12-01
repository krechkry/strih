import SwiftUI

// MARK: Row switches (lock, hide, mute, solo, row volume)

extension EditorModel {
    /// Turns one switch of row `key` on or off (one undo step). Locking a row lets go of what's selected in it.
    func toggleTrack(_ key: String, _ field: WritableKeyPath<TrackState, Bool?>) {
        mutate { p in p.setTrackState(key) { s in s[keyPath: field] = s[keyPath: field] == true ? nil : true } }
        if project.trackState(key).isLocked { dropSelection(inRow: key) }
    }

    /// The row's volume. `live`: while dragging (shown, not yet heard); the end is one undo step from where it began.
    func setTrackVolume(_ key: String, _ v: Double, live: Bool, from start: Double? = nil) {
        let v = min(max(v, 0), 1)
        if live {
            project.setTrackState(key) { $0.volume = v }
            return
        }
        if let start { project.setTrackState(key) { $0.volume = start } }
        mutate { p in p.setTrackState(key) { $0.volume = abs(v - 1) < 0.005 ? nil : v } }
    }

    func trackLocked(_ key: String) -> Bool { project.trackState(key).isLocked }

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

// MARK: The Mac's track headers

/// Left of the Mac timeline: one header per row, lined up with the rows. Captions on top, then the layer rows
/// (V2, V3... counted from the clips up), the clips (V1), the sound rows (A1, A2...). Video rows and captions get
/// a lock and an eye, sound rows a lock, M (mute), S (solo) and a little volume bar.
struct TrackHeaders: View {
    @ObservedObject var model: EditorModel
    let lanes: LaneLayout
    /// The + buttons (the iPhone's add island; on the Mac time 0 sits where the island was).
    var add: ((AddSpot) -> AnyView)? = nil

    enum AddSpot { case clips, text, overlay, sound }

    /// Sizes from the table in docs/mac.md (column 150, text 13, buttons about 20 points on the screen).
    static var width: CGFloat { TimelineRows.fixed(150) }
    static var font: CGFloat { TimelineRows.fixed(13) }
    static var button: CGFloat { TimelineRows.fixed(20) }
    static var glyph: CGFloat { TimelineRows.fixed(11) }
    static var labelWidth: CGFloat { TimelineRows.fixed(30) }

    var body: some View {
        let p = model.project
        VStack(alignment: .leading, spacing: LaneLayout.gap) {
            if !p.captionTracks.isEmpty {
                VStack(spacing: 3) {
                    ForEach(Array(p.captionTracks.indices), id: \.self) { k in
                        header(TrackKey.captions(k + 1), height: CaptionLane.height, icon: "captions.bubble", sound: false)
                    }
                }
                .frame(height: model.trackPick ? 0 : lanes.captions, alignment: .top)
                .clipped()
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
            let sounds = Project.audioRows(p.audio).count
            VStack(spacing: 3) {
                ForEach(0..<sounds, id: \.self) { r in
                    header(TrackKey.audio(r + 1), height: AudioLane.rowHeight, icon: nil, sound: true)
                }
                if sounds == 0, let a = add?(.sound) { placeholder("A1", height: lanes.music, a) }
            }
            .frame(height: lanes.music, alignment: .top)
        }
        .padding(.top, LaneLayout.top)
        .padding(.horizontal, 6)
        .frame(width: Self.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.line).frame(width: 1) }
        .opacity(model.pick == nil ? 1 : 0.3)
        .allowsHitTesting(model.pick == nil && !model.edgeEditing)
    }

    /// The + for the layer rows: a text, and (Pro, or a project that has them) a picture or video.
    private var layerAdds: AnyView? {
        guard let add else { return nil }
        return AnyView(HStack(spacing: 3) {
            add(.text)
            if lanes.showOverlay { add(.overlay) }
        })
    }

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

    private func header(_ key: String, height: CGFloat, icon: String?, sound: Bool, extra: AnyView? = nil) -> some View {
        let s = model.project.trackState(key)
        let big = height >= 40
        let heard = !sound || model.project.audioRowGain((Int(key.dropFirst()) ?? 1) - 1) > 0.001
        return HStack(spacing: 3) {
            HStack(spacing: 3) {
                if big, let icon { Image(systemName: icon).font(.system(size: Self.glyph, weight: .bold)) }
                Text(TrackKey.label(key)).font(.system(size: Self.font, weight: .heavy, design: .rounded)).monospacedDigit()
            }
            .foregroundStyle(s.isHidden || !heard ? Theme.muted : .white)
            .frame(width: big && icon != nil ? Self.labelWidth + Self.glyph + 3 : Self.labelWidth, alignment: .leading)
            if let extra { extra }
            Spacer(minLength: 0)
            if sound {
                if height >= Self.button + 6 { TrackVolumeBar(model: model, key: key, value: s.gain, dim: !heard) }
                letter("M", on: s.isMuted, tint: Color(red: 1, green: 0.42, blue: 0.38), help: "Mute") {
                    model.toggleTrack(key, \.muted)
                }
                letter("S", on: s.isSolo, tint: Theme.accent, help: "Solo") { model.toggleTrack(key, \.solo) }
            } else {
                symbol(s.isHidden ? "eye.slash.fill" : "eye.fill", on: s.isHidden, tint: Color(red: 0.6, green: 0.78, blue: 1),
                       help: s.isHidden ? "Show track" : "Hide track") { model.toggleTrack(key, \.hidden) }
            }
            symbol(s.isLocked ? "lock.fill" : "lock.open.fill", on: s.isLocked, tint: Color(red: 1, green: 0.74, blue: 0.3),
                   help: s.isLocked ? "Unlock track" : "Lock track") { model.toggleTrack(key, \.locked) }
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel2))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.06), lineWidth: 1))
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

/// A sound row's volume: a little bar, drag sideways to change it (double click: back to 100 %).
struct TrackVolumeBar: View {
    @ObservedObject var model: EditorModel
    let key: String
    let value: Double
    var dim = false
    @State private var start: Double?

    static var width: CGFloat { TimelineRows.fixed(26) }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.1))
            Capsule().fill(dim ? Theme.muted : Theme.accent)
                .frame(width: max(3, Self.width * value))
        }
        .frame(width: Self.width, height: TimelineRows.fixed(5))
        .overlay(alignment: .top) {
            if start != nil {
                Text("\(Int((value * 100).rounded())) %")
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
                    let v = (start ?? value) + Double(g.translation.width / (Self.width * 2.5))
                    model.setTrackVolume(key, v, live: true)
                }
                .onEnded { g in
                    let from = start ?? value
                    let v = from + Double(g.translation.width / (Self.width * 2.5))
                    start = nil
                    if abs(v - from) > 0.001 { model.setTrackVolume(key, v, live: false, from: from) }
                }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.setTrackVolume(key, 1, live: false) })
        .macPointer(.resizeLeftRight)
        .accessibilityLabel(loc("Track volume"))
        .accessibilityValue("\(Int((value * 100).rounded())) %")
        .help(loc("Track volume"))
    }
}
