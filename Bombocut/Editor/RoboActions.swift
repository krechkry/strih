import SwiftUI

// MARK: Robo songs in the editor: placing the whole song, where the real song starts, lining up the beat

/// Tap to sync: the user starts the real song somewhere else, presses Start with it, then taps along with the
/// beat. The taps say where the beats really are (the bar lines from the lyrics are only a guess).
enum TapSync {
    /// The first bar line that fits the taps (seconds since the song started), at the map's tempo; the one nearest
    /// the map's own bar line, so the bars keep their numbers. Nil: fewer than 4 taps or no steady beat in them.
    static func firstBeat(taps: [Double], map: SongMap) -> Double? {
        guard taps.count >= 4 else { return nil }
        let beat = map.beat
        let gaps = zip(taps.dropFirst(), taps).map { $0 - $1 }.sorted()
        let typical = gaps[gaps.count / 2]
        // taps on every beat, every other one or every bar all fit; anything else is not the beat
        let per = [1.0, 2, 4].min { abs(typical - $0 * beat) < abs(typical - $1 * beat) }!
        guard abs(typical - per * beat) < 0.25 * beat else { return nil }
        // where each tap sits on the beat (circular mean, so 0.98 and 0.02 of a beat average to 0)
        let angles = taps.map { 2 * Double.pi * $0.truncatingRemainder(dividingBy: beat) / beat }
        let a = atan2(angles.map(sin).reduce(0, +), angles.map(cos).reduce(0, +))
        let phase = (a < 0 ? a + 2 * .pi : a) / (2 * .pi) * beat
        // of all beats with this phase, the one nearest the map's bar line
        let k = ((map.firstBeat - phase) / beat).rounded()
        return phase + k * beat
    }
}

/// Making a robo track takes a moment; the panel shows it.
@MainActor
final class RoboWork: ObservableObject {
    static let shared = RoboWork()
    @Published var busy = false
    @Published var error: String?
}

extension EditorModel {
    /// The file for a map: the same map always gives the same name, so it's made once and then reused (offline too).
    nonisolated static func roboFileName(_ map: SongMap) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let data = (try? enc.encode(map)) ?? Data()
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in data { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        let safe = map.id.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return "robo2-\(safe)-\(String(h, radix: 16)).m4a"
    }

    /// Makes the robo track for the map in the Media folder (unless it's there already).
    nonisolated static func makeRoboFile(_ map: SongMap) async throws -> String {
        let name = roboFileName(map)
        let url = Paths.mediaURL(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            Paths.ensure()
            try await Task.detached(priority: .userInitiated) { try RoboSynth.write(map, to: url) }.value
        }
        return name
    }

    /// The whole robo song at the playhead, from the song's start, its beats marked and the project BPM set to it.
    func addRoboSong(_ map: SongMap) async throws {
        let name = try await Self.makeRoboFile(map)
        BeatCache.shared.seed(RoboSynth.beats(map), file: name)
        let length = min(map.duration, RoboSynth.maxLength)
        let start = min(max(0, currentTime), max(0, duration - 0.2))
        var a = AudioItem(file: name, name: String(format: loc("Robo: %@"), map.title), sourceDuration: length,
                          start: start, duration: min(length, max(0.2, duration - start)))
        a.robo = map
        a.beatsOn = true
        mutate { p in
            p.audio.append(a)
            Self.syncGrid(&p, to: a)
        }
        selectedAudioID = a.id
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// The project BPM grid on the robo song's bar lines (4/4, its tempo).
    static func syncGrid(_ p: inout Project, to a: AudioItem) {
        guard let map = a.robo else { return }
        var t = p.tempo ?? ProjectTempo(bpm: map.bpm)
        t.bpm = ProjectTempo.clamped(map.bpm)
        t.beatsPerBar = map.beatsPerBar
        t.on = true
        let sp = max(a.speed, 0.01)
        t.offset = ProjectTempo.tidyOffset(a.start + (map.firstBeat - a.inPoint) / sp, bpm: t.bpm, beatsPerBar: t.beatsPerBar)
        p.tempo = t
    }

    /// Where the real song starts under the video (seconds into the song): the robo song plays from there.
    func setRoboSongStart(_ id: UUID, _ songTime: Double) {
        guard let i = project.audio.firstIndex(where: { $0.id == id }) else { return }
        let a = project.audio[i]
        let inPoint = min(max(0, songTime), max(0, a.sourceDuration - 0.2))
        guard abs(inPoint - a.inPoint) > 1e-4 else { return }
        mutate { p in
            guard let j = p.audio.firstIndex(where: { $0.id == id }) else { return }
            p.audio[j].inPoint = inPoint
            let room = (p.audio[j].sourceDuration - inPoint) / max(p.audio[j].speed, 0.01)
            p.audio[j].duration = max(0.2, min(room, p.duration - p.audio[j].start))
            Self.syncGrid(&p, to: p.audio[j])
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// A changed map (beat moved, tapped in): a new robo track, the same place on the timeline.
    func replaceRoboMap(_ id: UUID, with map: SongMap) async {
        let work = RoboWork.shared
        work.busy = true
        defer { work.busy = false }
        do {
            let name = try await Self.makeRoboFile(map)
            BeatCache.shared.seed(RoboSynth.beats(map), file: name)
            mutate { p in
                guard let j = p.audio.firstIndex(where: { $0.id == id }) else { return }
                p.audio[j].file = name
                p.audio[j].robo = map
                Self.syncGrid(&p, to: p.audio[j])
            }
        } catch {
            work.error = error.localizedDescription
        }
    }

    /// The beat a little earlier or later (seconds; the bar lines and the parts move with it).
    func nudgeRoboBeat(_ id: UUID, by dt: Double) async {
        guard let a = project.audio.first(where: { $0.id == id }), var map = a.robo else { return }
        map.firstBeat = min(map.firstBeat + dt, map.duration - map.bar)
        map.guesses.grid = true
        await replaceRoboMap(id, with: map)
    }

    /// The bar lines from tap to sync.
    func tapSyncRobo(_ id: UUID, taps: [Double]) async -> Bool {
        guard let a = project.audio.first(where: { $0.id == id }), var map = a.robo,
              let fb = TapSync.firstBeat(taps: taps, map: map) else { return false }
        map.firstBeat = fb
        map.guesses.grid = false
        await replaceRoboMap(id, with: map)
        return true
    }
}

extension AudioItem {
    /// Where the real song should start in Instagram or TikTok (seconds into the song) so it lines up with the cut:
    /// the song's time at the start of the video. Negative: start it from 0:00, it comes in that much later.
    var roboSongStartAtVideoStart: Double { inPoint - start * max(speed, 0.01) }
}

enum RoboText {
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s).rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    /// "Start "Song" at 0:47 in Instagram or TikTok." (or from 0:00, coming in later).
    static func startHint(_ a: AudioItem) -> String? {
        guard let map = a.robo else { return nil }
        let at = a.roboSongStartAtVideoStart
        if at >= -0.05 {
            return String(format: loc("Pick \"%@\" by %@ in Instagram or TikTok and start it at %@."), map.title, map.artist, clock(at))
        }
        return String(format: loc("Pick \"%@\" by %@ in Instagram or TikTok, start it at 0:00 and let it come in at %@ of your video."),
                      map.title, map.artist, clock(-at))
    }
}
