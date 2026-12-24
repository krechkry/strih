import Foundation

// The project's own BPM and the beats of music on the Mac's timeline. The numbers and the grid are the iPhone's
// (Model/Tempo.swift, Engine/Beats.swift), so a project looks the same on both.

/// How fast the music goes and where one of its bars begins on the timeline.
struct SongTempo: Equatable { var name: String, bpm: Double, first: Double }

extension Project {
    /// The tempo of the music as it plays here, once its beats are known: of these sounds first, then of those with their
    /// marks on, then of the longest song.
    @MainActor func songTempo(_ first: Set<UUID> = []) -> SongTempo? {
        for a in songs(first) { if let b = BeatCache.shared.known(a.file), b.count >= 4 { return Self.tempo(of: a, b, bar: Self.bar(of: a.file)) } }
        return nil
    }
    /// The sounds that can give the tempo, the likeliest one first.
    @MainActor func songs(_ first: Set<UUID> = []) -> [AudioItem] {
        let on = audio.filter { !$0.isOff && $0.reverse == nil }
        func rank(_ a: AudioItem) -> Int { first.contains(a.id) ? 0 : a.beatsOn == true ? 1 : 2 }
        return on.filter { rank($0) < 2 || $0.said == .music || $0.said == nil && !$0.file.hasPrefix("voiceover-") && (TrackKind.heard($0.file) ?? ($0.sourceDuration > AudioItem.songLength ? .music : .sounds)) == .music }
            .sorted { (rank($0), -$0.duration) < (rank($1), -$1.duration) }
    }
    /// Where a bar of the song begins (seconds in the file), when the footage was listened to: the finer listening that
    /// looks for bars, not only for beats.
    @MainActor static func bar(of file: String) -> Double? {
        Footage.known(Spoken(name: "", media: file, words: []))?.song.flatMap { $0.sure > 0.3 ? $0.bar : nil }
    }
    static func tempo(of a: AudioItem, _ b: [Double], bar: Double? = nil) -> SongTempo {
        let sp = max(a.speed, 0.01), bpm = 60 * Double(b.count - 1) / max(b.last! - b.first!, 0.01) * sp
        // (which of every four beats a bar begins with: the first one, unless somebody heard it better)
        let one = bar.flatMap { x in b.indices.min { abs(b[$0] - x) < abs(b[$1] - x) } }.map { $0 % 4 } ?? 0
        let at = b.indices.filter { $0 % 4 == one }.map { a.start + (b[$0] - a.inPoint) / sp }
        return SongTempo(name: a.name, bpm: bpm, first: at.first { $0 >= a.start - 1e-6 } ?? at.last ?? a.start)
    }

    /// What things on the timeline catch at: the grid of the project when it is on, it goes before the beats of music
    /// (decisions, 2026-12-02), else the marks of every song that has them. A song that is just being moved doesn't catch
    /// at its own.
    @MainActor func beatLines(but moved: Set<UUID> = []) -> [Double] {
        if let g = tempo, g.on { return g.times(from: 0, to: contentEnd + g.beat * Double(g.beatsPerBar)) }
        return audio.filter { !moved.contains($0.id) }.flatMap(\.timelineBeats)
    }
}

extension ProjectTempo {
    /// As a person writes it: 120, 92.5.
    static func written(_ bpm: Double) -> String {
        let r = (bpm * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(format: "%.2f", r).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }
    /// The grid that lies on this music. (A tempo that was measured is never exact, the whole number near it is what was
    /// meant.)
    static func on(_ s: SongTempo, like old: ProjectTempo? = nil) -> ProjectTempo {
        var t = old ?? ProjectTempo(bpm: 120)
        t.bpm = clamped(s.bpm.rounded())
        t.offset = tidyOffset(s.first, bpm: t.bpm, beatsPerBar: t.beatsPerBar)
        t.on = true
        return t
    }
    /// How strong a mark has to be to be drawn when a second is `px` wide (2 bars, 1 beats, 0 all of them, 3 none).
    func least(px: Double, gap: Double = 6) -> Int {
        let n = note ?? 4, one = beat * px, bar = one * Double(max(1, beatsPerBar))
        if n >= 8, one / Double(n / 4) >= gap { return 0 }
        if n == 2, one * 2 >= gap { return 1 }
        if n >= 4, one >= gap { return 1 }
        return bar >= gap ? 2 : 3
    }
}

extension BeatCache {
    /// The beats of a file once somebody has listened to it.
    func found(_ file: String) async -> [Double] {
        if let b = beats(file) { return b }
        for _ in 0..<600 where reading.contains(file) { try? await Task.sleep(for: .milliseconds(50)) }
        return known(file) ?? []
    }
}
