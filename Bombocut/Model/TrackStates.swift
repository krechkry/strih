import Foundation

/// The switches of one timeline row (the Mac's track headers): locked, hidden, muted, solo, row volume, and
/// (block 33) its color and name.
/// Saved in the project, so the iPhone plays and exports the same, even without the headers.
struct TrackState: Codable, Hashable {
    /// Clicks and drags on the row do nothing (the blocks can't be moved, trimmed or selected).
    var locked: Bool?
    /// Video rows and captions: nothing of the row is drawn, in the preview and the export. Its sound still plays.
    var hidden: Bool?
    /// Sound rows: silent.
    var muted: Bool?
    /// Sound rows: when any row is solo, only the solo rows are heard (no clip sound, no sound of layer videos).
    var solo: Bool?
    /// Sound rows: the whole row louder or quieter, on top of each sound's own volume. A plain gain like the
    /// sounds' own (1 = 0 dB, up to `Gain.max` = +32 dB since block 33; louder than 0 dB goes through GainTap).
    /// nil: 1.
    var volume: Double?
    /// Block 33: the row's color (a `TrackColor` name). Its blocks take it on the Mac timeline. nil: none.
    var color: String?
    /// Block 33: the row's own name in its header. nil or empty: V1, A1... as before.
    var name: String?

    var isLocked: Bool { locked == true }
    var isHidden: Bool { hidden == true }
    var isMuted: Bool { muted == true }
    var isSolo: Bool { solo == true }
    var gain: Double {
        let v = volume ?? 1
        return v.isFinite ? min(max(v, 0), Gain.max) : 1
    }

    /// Nothing switched: not worth saving.
    var isDefault: Bool {
        !isLocked && !isHidden && !isMuted && !isSolo && abs(gain - 1) < 0.0005 && color == nil
            && (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Names of the rows in `Project.trackStates`: "v1" the clips (main track), "v2", "v3"... the layer rows from the
/// bottom up, "a1", "a2"... the sound rows from the top down, "c1", "c2"... the caption tracks.
enum TrackKey {
    static let main = "v1"
    static func video(_ n: Int) -> String { "v\(n)" }
    static func audio(_ n: Int) -> String { "a\(n)" }
    static func captions(_ n: Int) -> String { "c\(n)" }

    /// What the header shows: "V2", "A1", "C1".
    static func label(_ key: String) -> String { key.uppercased() }
}

extension Project {
    /// The switches of row `key` (all off when it has none).
    func trackState(_ key: String) -> TrackState { trackStates?[key] ?? TrackState() }

    /// Changes one row's switches; a row with nothing switched is dropped (nil when no row has any).
    mutating func setTrackState(_ key: String, _ change: (inout TrackState) -> Void) {
        var s = trackState(key)
        change(&s)
        var all = trackStates ?? [:]
        all[key] = s.isDefault ? nil : s
        trackStates = all.isEmpty ? nil : all
    }

    // MARK: Rows

    /// The key of layer row `r` (0 = the top one) when there are `count` layer rows: the bottom row is V2.
    static func layerKey(row r: Int, of count: Int) -> String { TrackKey.video(count - r + 1) }

    /// The sound rows, top to bottom, as the timeline lays them out (at most `audioMaxRows`, the last one takes
    /// what doesn't fit). The order of the list decides: each sound goes into the first row where it fits.
    static let audioMaxRows = 3
    static func audioRows(_ list: [AudioItem]) -> [[AudioItem]] {
        var rows: [[AudioItem]] = []
        for a in list {
            if let i = rows.firstIndex(where: { r in r.allSatisfy { $0.end <= a.start + 0.001 || $0.start >= a.end - 0.001 } }),
               i < audioMaxRows {
                rows[i].append(a)
            } else if rows.count < audioMaxRows {
                rows.append([a])
            } else {
                rows[audioMaxRows - 1].append(a)
            }
        }
        return rows
    }

    /// Which row each layer and each sound is in ("v2", "a1"...).
    func rowOfItems() -> [UUID: String] {
        var out: [UUID: String] = [:]
        let rows = overlayRows()
        for (r, row) in rows.enumerated() {
            let key = Self.layerKey(row: r, of: rows.count)
            for o in row { out[o.id] = key }
        }
        for (r, row) in Self.audioRows(audio).enumerated() {
            for a in row { out[a.id] = TrackKey.audio(r + 1) }
        }
        return out
    }

    // MARK: What plays

    /// Layers in hidden rows (not drawn).
    var hiddenLayerIDs: Set<UUID> {
        guard let states = trackStates, states.values.contains(where: \.isHidden) else { return [] }
        let rows = overlayRows()
        var out = Set<UUID>()
        for (r, row) in rows.enumerated() where trackState(Self.layerKey(row: r, of: rows.count)).isHidden {
            out.formUnion(row.map(\.id))
        }
        return out
    }

    /// The clips' row (V1) is hidden: the clips show as the background (their sound still plays).
    var mainHidden: Bool { trackState(TrackKey.main).isHidden }

    /// Some sound row is solo.
    var anySolo: Bool { trackStates?.contains { $0.key.hasPrefix("a") && $0.value.isSolo } ?? false }

    /// How loud sound row `r` (0 = top) plays: 0 when muted or when another row is solo, else its row volume.
    func audioRowGain(_ r: Int) -> Double {
        let s = trackState(TrackKey.audio(r + 1))
        if s.isMuted { return 0 }
        if anySolo && !s.isSolo { return 0 }
        return s.gain
    }

    /// Clip sound and the sound of layer videos (they have no sound row): silent while a sound row is solo.
    var otherSoundGain: Double { anySolo ? 0 : 1 }

    /// The caption tracks as they're drawn: a hidden track is switched off.
    var shownCaptionTracks: [Captions] {
        guard trackStates != nil else { return captionTracks }
        return captionTracks.enumerated().map { k, c in
            var c = c
            if trackState(TrackKey.captions(k + 1)).isHidden { c.disabled = true }
            return c
        }
    }

    /// The project as the player and the export hear it: each sound at its row's volume (0 when muted or not
    /// solo), clip and layer video sound silent while a row is solo. Nothing changes when no row is switched.
    func withTrackSound() -> Project {
        guard let states = trackStates, states.contains(where: { $0.key.hasPrefix("a") }) else { return self }
        var p = self
        var gain: [UUID: Double] = [:]
        for (r, row) in Self.audioRows(audio).enumerated() {
            let g = audioRowGain(r)
            for a in row { gain[a.id] = g }
        }
        for k in p.audio.indices { p.audio[k].volume *= gain[p.audio[k].id] ?? 1 }
        if anySolo {
            for k in p.clips.indices { p.clips[k].volume = 0 }
            for k in p.overlays.indices { p.overlays[k].volume = 0 }
        }
        return p
    }

    // MARK: Keeping the switches on their rows

    /// Rows are numbered by where they are, so after an edit that adds, removes or reorders rows (a layer row
    /// closing up, sounds packing into other rows) the switches go with the row's blocks: each row now takes the
    /// switches of the row most of its blocks came from, if that's where most of that row's blocks went.
    /// `before` is the project as it was before the edit (its switches are the ones carried).
    mutating func carryTrackStates(from before: Project) {
        let old = before.trackStates ?? [:]
        guard old.contains(where: { Self.isMovableRow($0.key) }) else { return }
        let was = before.rowOfItems(), now = rowOfItems()
        guard was != now else { return }
        var kept = (trackStates ?? [:]).filter { !Self.isMovableRow($0.key) }
        // where most of each old row's blocks went
        var went: [String: [String: Int]] = [:]
        // where most of each new row's blocks came from
        var came: [String: [String: Int]] = [:]
        for (id, newKey) in now {
            guard let oldKey = was[id] else { continue }
            went[oldKey, default: [:]][newKey, default: 0] += 1
            came[newKey, default: [:]][oldKey, default: 0] += 1
        }
        // the most blocks wins; on a tie the row with the same name, then the lower name
        func top(_ tally: [String: Int], prefer: String) -> String? {
            tally.sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                if (a.key == prefer) != (b.key == prefer) { return a.key == prefer }
                return a.key < b.key
            }.first?.key
        }
        for (newKey, sources) in came {
            guard let from = top(sources, prefer: newKey), let s = old[from],
                  let to = went[from].flatMap({ top($0, prefer: from) }), to == newKey else { continue }
            kept[newKey] = s
        }
        trackStates = kept.isEmpty ? nil : kept
    }

    /// Layer rows and sound rows move with their blocks; the clips' row and caption tracks don't.
    private static func isMovableRow(_ key: String) -> Bool {
        (key.hasPrefix("v") && key != TrackKey.main) || key.hasPrefix("a")
    }

    /// Caption track `k` (0-based) went: the tracks after it move up, and so do their switches.
    mutating func captionTrackRemoved(_ k: Int) {
        guard let states = trackStates else { return }
        var out: [String: TrackState] = [:]
        for (key, s) in states {
            guard key.hasPrefix("c"), let n = Int(key.dropFirst()) else { out[key] = s; continue }
            if n - 1 < k { out[key] = s } else if n - 1 > k { out[TrackKey.captions(n - 1)] = s }
        }
        trackStates = out.isEmpty ? nil : out
    }

    /// The row of a layer, a sound or a caption track is locked (nothing there reacts to clicks or drags).
    func isLayerLocked(_ id: UUID) -> Bool {
        guard trackStates != nil else { return false }
        let rows = overlayRows()
        for (r, row) in rows.enumerated() where row.contains(where: { $0.id == id }) {
            return trackState(Self.layerKey(row: r, of: rows.count)).isLocked
        }
        return false
    }
}
