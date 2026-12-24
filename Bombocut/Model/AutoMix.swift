import Foundation

// Auto Mix (AUD-05): one tap balances the whole project's sound, like DaVinci Resolve's AI Audio Assistant.
// It listens to every clip sound and sound item on the device (Apple's SoundAnalysis, no cloud), sorts each into
// dialogue / music / effects / ambience, measures its loudness (ITU-R BS.1770, the meter platforms use), sets the
// volumes so dialogue sits level and on top, ducks music and ambience under speech, and at export a master stage
// brings the whole mix to the platform's loudness with a peak limiter. Best run when the edit is finished.

enum MixCategory: String, Codable, CaseIterable, Equatable {
    case dialogue, music, effects, ambience

    var title: String {
        switch self {
        case .dialogue: return "Dialogue"
        case .music: return "Music"
        case .effects: return "Effects"
        case .ambience: return "Ambience"
        }
    }

    var icon: String {
        switch self {
        case .dialogue: return "waveform.and.person.filled"
        case .music: return "music.note"
        case .effects: return "burst.fill"
        case .ambience: return "wind"
        }
    }
}

/// Where the video goes: the loudness the master stage aims for at export.
enum LoudnessTarget: String, Codable, CaseIterable, Equatable {
    case instagram, tiktok, youtube, facebook, podcast, tv, none

    var title: String {
        switch self {
        case .instagram: return "Instagram"
        case .tiktok: return "TikTok"
        case .youtube: return "YouTube"
        case .facebook: return "Facebook"
        case .podcast: return "Podcast"
        case .tv: return "TV"
        case .none: return "Balance only"
        }
    }

    /// Integrated loudness (LUFS). Short-form apps take a louder master (they only ever turn it down, and a
    /// quiet one loses against the next swipe); YouTube / Facebook normalize to about -14; podcasts (Apple,
    /// Spotify) -16; TV is EBU R128 -23 (Czech TV too).
    var lufs: Double? {
        switch self {
        case .instagram, .tiktok: return -12
        case .youtube, .facebook: return -14
        case .podcast: return -16
        case .tv: return -23
        case .none: return nil
        }
    }

    /// Highest peak allowed (dBFS; the limiter keeps sample peaks half a dB under it as a true peak margin).
    var ceiling: Double { -1 }
}

struct AutoMixSettings: Codable, Hashable {
    var extra = Extra()
    var target: LoudnessTarget = .instagram
    var levelDialogue = true
    var duckMusic = true
    /// How far music / ambience go down under speech (dB).
    var duckDB = 10.0
    var balanceEffects = true
}

struct TimeSpan: Codable, Hashable {
    var extra = Extra()
    var start: Double
    var end: Double
}

/// A sound item turned down under speech (timeline seconds).
struct AutoMixDuck: Codable, Hashable {
    var extra = Extra()
    var audioID: UUID
    var spans: [TimeSpan]
    var depthDB: Double
}

/// One sound Auto Mix found: a clip's own sound or a sound item.
struct AutoMixSource: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id: UUID
    var isClip: Bool
    var name: String
    /// What it was heard as.
    var guessed: MixCategory
    /// What it's mixed as (the user can change it).
    var category: MixCategory
    /// Gated integrated loudness of its used part at volume 100 % (nil: silent).
    var lufs: Double?
    /// Loudness of just its speech (dialogue levels by this).
    var speechLUFS: Double?
    /// Its loudest moment (momentary loudness, 400 ms): what sticks out of the mix. nil in mixes from before.
    var peakLUFS: Double?
    /// Where it is on the timeline.
    var span: TimeSpan
    /// Where it has speech (timeline seconds).
    var speech: [TimeSpan]
    /// The volume it had before Auto Mix (Remove puts it back).
    var before: Double
}

/// A piece of a file the mix was asked for (seconds in the file, so it goes with the footage when it moves).
struct AutoMixPart: Codable, Hashable {
    var extra = Extra()
    var file: String
    var start: Double
    var end: Double
}

/// What the project keeps after Auto Mix ran.
struct AutoMixState: Codable, Hashable {
    var extra = Extra()
    var settings = AutoMixSettings()
    var sources: [AutoMixSource] = []
    var ducks: [AutoMixDuck] = []
    /// The Mac mixes also only a marked part: what of the footage was in it. nil: the mix is for everything.
    var part: [AutoMixPart]?
    /// It was for everything until it was turned off in a stretch: the finished file still gets its loudness.
    var whole: Bool?
    var setsLoudness: Bool { part == nil || whole == true }
    /// Only these get their volume from it now, the others keep what they have (it isn't kept).
    var only: Set<UUID>?

    func duck(for audio: UUID) -> AutoMixDuck? { ducks.first { $0.audioID == audio } }
}

// MARK: The plan (pure)

enum AutoMixPlan {
    /// Relative levels (LUFS) the mix aims for before the master stage.
    static let dialogue = -16.0
    static let musicUnder = -20.0     // music with dialogue in the project (4 dB under the voice, ducked more under speech)
    static let musicAlone = -16.0     // music is the main thing
    static let effects = -20.0
    static let ambience = -26.0

    /// How loud the loudest moment of each kind may get (momentary LUFS, before the master stage). Krystof
    /// (inbox 2026-11-29): a few moments jumped out of the mix, the platform then turned the whole video down and
    /// the voiceover got lost; effects came out louder than before instead of under the voice.
    static let dialoguePeak = dialogue + 6      // a shout stays at most 6 LU over the voice
    static let effectsPeak = dialogue - 2       // an effect's loudest moment sits just under the voice
    static let musicPeakUnder = dialogue - 1
    static let musicPeakAlone = dialogue + 6
    static let ambiencePeak = ambience + 4
    /// Effects are never pushed up more than this (a quiet whoosh stays a whoosh).
    static let effectsMaxBoost = 3.0

    /// Volume per source (0...1). Volumes can only turn things down, so the loudest wish is 100 % and everything
    /// else is relative to it; the master stage at export brings the whole mix up (or down) to the platform.
    static func volumes(_ sources: [AutoMixSource], _ s: AutoMixSettings) -> [UUID: Double] {
        let hasDialogue = sources.contains { $0.category == .dialogue && $0.lufs != nil }
        var gain: [UUID: Double] = [:]
        for src in sources {
            guard let measured = src.category == .dialogue ? (src.speechLUFS ?? src.lufs) : src.lufs else { continue }
            var g: Double
            var peakCap: Double?
            switch src.category {
            case .dialogue:
                g = s.levelDialogue ? dialogue - measured : 20 * log10(max(src.before, 0.001))
                peakCap = s.levelDialogue ? dialoguePeak : nil
            case .music:
                g = (hasDialogue ? musicUnder : musicAlone) - measured
                peakCap = hasDialogue ? musicPeakUnder : musicPeakAlone
            case .effects:
                if s.balanceEffects {
                    // by its loudest moment (an effect is short: its average says little), never pushed up much
                    g = min((src.peakLUFS.map { effectsPeak - $0 }) ?? (effects - measured), effectsMaxBoost)
                    peakCap = effectsPeak
                } else {
                    g = 20 * log10(max(src.before, 0.001))
                }
            case .ambience:
                g = ambience - measured
                peakCap = ambiencePeak
            }
            // its loudest moment stays under the cap
            if let cap = peakCap, let peak = src.peakLUFS { g = min(g, cap - peak) }
            gain[src.id] = g
        }
        guard let top = gain.values.max() else { return [:] }
        let shift = max(0, top)
        return gain.mapValues { g in max(0.005, min(1, pow(10, (g - shift) / 20))) }
    }

    /// How much the mix was turned down to keep every volume at most 100 % (dB, ≤ 0). The master stage measures
    /// the real mix at export, so this is only for showing.
    static func headroom(_ sources: [AutoMixSource], _ s: AutoMixSettings) -> Double {
        let v = volumes(sources, s)
        guard let d = sources.first(where: { $0.category == .dialogue }), let dv = v[d.id] else { return 0 }
        return 20 * log10(dv)
    }

    /// Music and ambience sound items go down under everyone else's speech.
    static func ducks(_ sources: [AutoMixSource], _ s: AutoMixSettings) -> [AutoMixDuck] {
        guard s.duckMusic else { return [] }
        var out: [AutoMixDuck] = []
        for src in sources where !src.isClip && (src.category == .music || src.category == .ambience) {
            let speech = sources.filter { $0.id != src.id && $0.category == .dialogue }.flatMap(\.speech)
            let inside = speech.compactMap { sp -> TimeSpan? in
                let a = max(sp.start, src.span.start), b = min(sp.end, src.span.end)
                return b - a > 0.05 ? TimeSpan(start: a, end: b) : nil
            }
            let spans = merge(inside, gap: 0.8)
            if !spans.isEmpty { out.append(AutoMixDuck(audioID: src.id, spans: spans, depthDB: s.duckDB)) }
        }
        return out
    }

    /// Sorted, overlapping or close (under `gap`) spans joined.
    static func merge(_ spans: [TimeSpan], gap: Double) -> [TimeSpan] {
        var out: [TimeSpan] = []
        for sp in spans.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, sp.start - last.end < gap {
                out[out.count - 1].end = max(last.end, sp.end)
            } else {
                out.append(sp)
            }
        }
        return out
    }

    /// Heard as: from the share of ~1 s windows that SoundAnalysis called speech / music.
    static func guess(speech: Double, music: Double, length: Double, voiceover: Bool) -> MixCategory {
        if voiceover { return .dialogue }
        if speech >= 0.3 && speech >= music { return .dialogue }
        if music >= 0.35 { return .music }
        if speech >= 0.15 { return .dialogue }
        return length <= 8 ? .effects : .ambience
    }
}

// MARK: Ducking envelope (pure)

enum VolumeEnvelope {
    static let attack = 0.25    // music goes down this long before the words
    static let release = 0.6    // and comes back up this long after them

    /// Breakpoints (time, volume) for a sound from `start` to `end` at `volume`, with its fades and ducks.
    /// Linear between points; the composition turns them into volume ramps.
    static func points(start: Double, end: Double, volume: Double, fadeIn: Double, fadeOut: Double,
                       ducks: [TimeSpan], depthDB: Double) -> [(t: Double, v: Double)] {
        guard end > start else { return [] }
        let low = pow(10, -abs(depthDB) / 20)
        var times: [Double] = [start, end]
        if fadeIn > 0.01 { times.append(min(end, start + fadeIn)) }
        if fadeOut > 0.01 { times.append(max(start, end - fadeOut)) }
        for d in ducks {
            times += [d.start - attack, d.start, d.end, d.end + release]
        }
        let ts = Array(Set(times.map { min(end, max(start, $0)) })).sorted()
        func fade(_ t: Double) -> Double {
            var f = 1.0
            if fadeIn > 0.01 { f = min(f, (t - start) / fadeIn) }
            if fadeOut > 0.01 { f = min(f, (end - t) / fadeOut) }
            return max(0, min(1, f))
        }
        func duck(_ t: Double) -> Double {
            var g = 1.0
            for d in ducks {
                let k: Double
                if t >= d.start && t <= d.end { k = 1 }
                else if t < d.start && t > d.start - attack { k = (t - (d.start - attack)) / attack }
                else if t > d.end && t < d.end + release { k = 1 - (t - d.end) / release }
                else { k = 0 }
                g = min(g, 1 - (1 - low) * k)
            }
            return g
        }
        return ts.map { ($0, volume * fade($0) * duck($0)) }
    }
}

// MARK: Loudness (ITU-R BS.1770-4, 48 kHz)

/// Integrated loudness with the K-weighting filter and the -70 LUFS / -10 LU gates. Feed it interleaved float
/// samples at 48 kHz; `integrated(where:)` can measure only some moments (the speech of a dialogue track).
struct LoudnessMeter {
    private struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    let channels: Int
    private var shelf: [Biquad]
    private var high: [Biquad]
    private var sum = 0.0          // weighted energy of the current 100 ms step
    private var count = 0
    private let step = 4800        // 100 ms at 48 kHz
    /// Mean square of each 100 ms step (channels summed).
    private(set) var steps: [Double] = []

    init(channels: Int) {
        self.channels = max(1, channels)
        shelf = Array(repeating: Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
                                        a1: -1.69065929318241, a2: 0.73248077421585), count: self.channels)
        high = Array(repeating: Biquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621),
                     count: self.channels)
    }

    mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        for f in 0..<frames {
            var e = 0.0
            for c in 0..<channels {
                let y = high[c].run(shelf[c].run(Double(samples[f * channels + c])))
                e += y * y
            }
            sum += e
            count += 1
            if count == step {
                steps.append(sum / Double(step))
                sum = 0
                count = 0
            }
        }
    }

    mutating func add(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { add($0) }
    }

    /// The loudest 400 ms (momentary loudness, LUFS; a shorter sound: all of it). nil when silent.
    func momentaryMax() -> Double? {
        guard !steps.isEmpty else { return nil }
        let w = min(4, steps.count)
        var top = 0.0
        for i in 0...(steps.count - w) { top = max(top, steps[i..<(i + w)].reduce(0, +) / Double(w)) }
        let l = -0.691 + 10 * log10(max(top, 1e-12))
        return l > -70 ? l : nil
    }

    /// LUFS of the 400 ms blocks (every 100 ms) whose middle passes `include` (seconds from the first sample).
    /// nil when nothing is louder than the -70 LUFS gate.
    func integrated(where include: (Double) -> Bool = { _ in true }) -> Double? {
        guard steps.count >= 4 else { return nil }
        var blocks: [Double] = []
        for i in 0...(steps.count - 4) {
            let mid = Double(i) * 0.1 + 0.2
            guard include(mid) else { continue }
            blocks.append((steps[i] + steps[i + 1] + steps[i + 2] + steps[i + 3]) / 4)
        }
        func lufs(_ ms: Double) -> Double { -0.691 + 10 * log10(max(ms, 1e-12)) }
        let loud = blocks.filter { lufs($0) > -70 }
        guard !loud.isEmpty else { return nil }
        let rel = lufs(loud.reduce(0, +) / Double(loud.count)) - 10
        let kept = loud.filter { lufs($0) > rel }
        guard !kept.isEmpty else { return nil }
        return lufs(kept.reduce(0, +) / Double(kept.count))
    }
}

// MARK: Master stage (export)

/// Gain to the platform's loudness plus a look-ahead peak limiter, for interleaved float stereo at 48 kHz.
/// Delays the sound by `lookahead` frames (1.3 ms: nothing anyone can see against the picture).
final class MasterLimiter {
    let gain: Float
    let ceiling: Float
    let channels: Int
    let lookahead = 64
    private var ring: [Float]
    private var need: [Float]
    private var pos = 0
    private var env: Float = 1
    private let releaseCoef: Float
    private let attackCoef: Float

    init(gainDB: Double, ceilingDB: Double, channels: Int = 2, sampleRate: Double = 48_000) {
        gain = Float(pow(10, gainDB / 20))
        ceiling = Float(pow(10, ceilingDB / 20))
        self.channels = channels
        ring = Array(repeating: 0, count: lookahead * channels)
        need = Array(repeating: 1, count: lookahead)
        releaseCoef = Float(1 - exp(-1 / (0.08 * sampleRate)))        // 80 ms back up
        attackCoef = Float(1 - exp(-5 / Double(64)))                    // most of the way down within the look-ahead
    }

    /// In place: every frame comes out `lookahead` frames later, turned up and kept under the ceiling.
    func process(_ x: inout [Float]) {
        let frames = x.count / channels
        for f in 0..<frames {
            // the new frame, after gain: what it will need when it comes out
            var peak: Float = 0
            for c in 0..<channels {
                let v = x[f * channels + c] * gain
                x[f * channels + c] = v
                peak = max(peak, abs(v))
            }
            // what every frame in the delay line needs (the one leaving now too), and the new one
            let fresh: Float = peak > ceiling ? ceiling / peak : 1
            var target = fresh
            for n in need where n < target { target = n }
            if target < env { env += (target - env) * attackCoef } else { env += (target - env) * releaseCoef }
            // swap the new frame into the delay line, the oldest one out
            for c in 0..<channels {
                let i = pos * channels + c
                let old = ring[i]
                ring[i] = x[f * channels + c]
                x[f * channels + c] = max(-ceiling, min(ceiling, old * env))
            }
            need[pos] = fresh
            pos = (pos + 1) % lookahead
        }
    }
}
