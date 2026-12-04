import AVFoundation
import Foundation

// MARK: Listen: the real song through the microphone (or a screen recording / song file), read on the device
//
// Quick listen: the user plays the real song out loud (another phone, a speaker, or Spotify / Apple Music on this
// iPhone) and BOMBOCUT listens for about 10 seconds. ShazamKit says where in the song that was (or, without it, the
// song is started after Start), Beat This! finds the beats and the bar line in those seconds, and the rest of the
// song comes from the map (tempo from the preview, parts from the lyrics). When the map's grid was already heard
// somewhere else in the song (the preview), the whole number of beats between the two places pins the tempo.
// A screen recording or a song file is read whole, faster than it plays (a few seconds), with the big moments
// too. The sound stays in memory only (never saved, never sent) and is dropped right after it's read.

/// What was heard and what it changed.
struct ListenReport: Equatable {
    /// Seconds of the song heard.
    var heard: Double
    /// Share of the heard beats on the grid (0 to 1).
    var hits: Double
    var bpm: Double
    /// The bar line was clear.
    var barSure: Bool
    /// Where in the song the listening started came from ShazamKit (else: the song started after Listen).
    var placedByShazam: Bool
    /// Big moments found in the loudness (drops and hits).
    var bigMoments: Int
    /// The tempo was pinned between two places heard in the song (the preview and this one).
    var tempoPinned = false
}

enum ListenAnalysis {
    enum Failure: Error, Equatable { case tooShort, noBeat, noStart }

    /// Where the music starts in a recording: the first moment the sound rises 15 dB over the quiet before it and
    /// stays up for 0.3 s. Nil: it was already playing when listening began (no quiet start).
    static func musicStart(_ x: [Float], sampleRate: Double) -> Double? {
        let step = Int(sampleRate * 0.02)
        guard x.count > step * 40 else { return nil }
        var db: [Double] = []
        var i = 0
        while i + step <= x.count {
            var s: Float = 0
            for k in i..<(i + step) { s += x[k] * x[k] }
            db.append(10 * log10(Double(s / Float(step)) + 1e-12))
            i += step
        }
        // the quiet: the first 0.4 s
        let quiet = db.prefix(20).sorted()[10]
        let hold = 15
        for f in 0..<(db.count - hold) where db[f] > quiet + 15 {
            if db[f..<(f + hold)].allSatisfy({ $0 > quiet + 10 }) {
                return f < 10 ? nil : Double(f) * 0.02
            }
        }
        return nil
    }

    /// Loudness of each bar (dB), bars from `barLine` (seconds into the recording) at `bpm`.
    static func barLoudness(_ x: [Float], sampleRate: Double, barLine: Double, bpm: Double, beatsPerBar: Int = 4) -> [(start: Double, db: Double)] {
        let bar = 60 / bpm * Double(beatsPerBar)
        var t = barLine - (barLine / bar).rounded(.down) * bar
        var out: [(Double, Double)] = []
        while t + bar <= Double(x.count) / sampleRate {
            let a = Int(t * sampleRate), b = Int((t + bar) * sampleRate)
            var s: Float = 0
            for k in a..<b { s += x[k] * x[k] }
            out.append((t, 10 * log10(Double(s / Float(max(1, b - a))) + 1e-12)))
            t += bar
        }
        return out
    }

    /// Bars where the song gets much louder all at once (6 dB over the 2 bars before, and staying there): drops
    /// and choruses coming in. Times in the recording.
    static func bigMoments(_ bars: [(start: Double, db: Double)]) -> [(start: Double, jump: Double)] {
        guard bars.count > 4 else { return [] }
        var out: [(Double, Double)] = []
        for i in 2..<(bars.count - 1) {
            let before = (bars[i - 1].db + bars[i - 2].db) / 2
            let jump = bars[i].db - before
            // the next bar stays up too (one loud bar is a hit, not a new part)
            guard jump >= 6, bars[i + 1].db - before >= 4 else { continue }
            if out.last.map({ bars[i].start - $0.0 > 3.6 }) ?? true { out.append((bars[i].start, (jump + bars[i + 1].db - before) / 2)) }
        }
        return out
    }

    /// The map on the heard song. `songTimeAtStart`: where in the song the recording started (ShazamKit), else
    /// the song is taken to start where the music starts in the recording.
    static func apply(_ x: [Float], sampleRate: Double, to map: SongMap, songTimeAtStart: Double?,
                      activations: BeatThis.Activations) throws -> (SongMap, ListenReport) {
        guard Double(x.count) / sampleRate >= 20 else { throw Failure.tooShort }
        let offset: Double
        if let s = songTimeAtStart { offset = s } else if let m = musicStart(x, sampleRate: sampleRate) { offset = -m } else {
            throw Failure.noStart
        }
        guard let g = BeatFit.grid(activations, bpm: map.guesses.tempo ? nil : map.bpm, beatsPerBar: map.beatsPerBar,
                                   refineTempo: true), g.hits >= 0.5 else { throw Failure.noBeat }
        let heard = Double(x.count) / sampleRate - max(0, -offset)
        // a whole song heard gives the tempo better than Deezer; a short piece keeps Deezer's
        var bpm = map.bpm
        if heard >= 90 || map.guesses.tempo {
            bpm = abs(g.bpm - g.bpm.rounded()) < 0.05 ? g.bpm.rounded() : (g.bpm * 100).rounded() / 100
        }
        let sure = g.hits >= 0.75 && g.barSure >= 0.25
        var out = SongMapSource.withGrid(map, bpm: bpm, barLine: g.barLine + offset, sure: sure, from: "listen",
                                         at: offset + (max(0, -offset) + Double(x.count) / sampleRate) / 2)

        // big moments in the loudness, on the heard bars
        let loud = barLoudness(x, sampleRate: sampleRate, barLine: g.barLine, bpm: bpm, beatsPerBar: map.beatsPerBar)
        let moments = bigMoments(loud)
        var marked = 0
        for m in moments {
            let bar = Int(((m.start + offset - out.firstBeat) / out.bar).rounded())
            guard bar > 0, bar < out.bars else { continue }
            marked += 1
            // a part already starts here (or a bar away): it is a big one; a pause in the singing there is a drop
            if let i = out.sections.firstIndex(where: { abs($0.startBar - bar) <= 1 }) {
                if out.sections[i].kind == .instrumental, m.jump >= 9 { out.sections[i].kind = .drop }
                continue
            }
            out.accents.append(.init(kind: .hit, bar: Double(bar), strength: min(1, 0.5 + m.jump / 20)))
        }
        out.accents = SongStructure.accents(out.sections) + out.accents.filter { a in
            !SongStructure.accents(out.sections).contains { $0.bar == a.bar }
        }
        out.accents.sort { $0.bar < $1.bar }
        if !out.source.hasSuffix("+listen") { out.source += "+listen" }
        heardKey(&out, x, sampleRate: sampleRate)
        return (out, ListenReport(heard: heard, hits: g.hits, bpm: bpm, barSure: sure,
                                  placedByShazam: songTimeAtStart != nil, bigMoments: marked))
    }

    /// The key heard in the song when the map only guessed it (no preview is read: the song's details only).
    static func heardKey(_ m: inout SongMap, _ x: [Float], sampleRate: Double) {
        guard m.guesses.key, let k = KeyDetector.key(x, sampleRate: sampleRate) else { return }
        m.key = k.root
        m.minor = k.minor
        m.guesses.key = false
    }

    /// Seconds of the song a quick listen takes (about 16 beats at 120 BPM).
    static let quickSeconds = 8.0

    /// A few seconds of the song, the rest from the map. `songTimeAtStart`: where in the song the recording
    /// started (ShazamKit), else the song is taken to start where the music starts in the recording. The beats
    /// heard place the grid; when the map's grid was heard somewhere else in the song (`gridAt`, the preview) and
    /// 20 s or more away, the beats between the two places must be a whole number, which pins the tempo.
    static func applyQuick(_ x: [Float], sampleRate: Double, to map: SongMap, songTimeAtStart: Double?,
                           activations: BeatThis.Activations) throws -> (SongMap, ListenReport) {
        let length = Double(x.count) / sampleRate
        let offset: Double, from: Double
        if let s = songTimeAtStart { offset = s; from = 0 } else if let m = musicStart(x, sampleRate: sampleRate) {
            offset = -m; from = m
        } else { throw Failure.noStart }
        let heard = length - from
        guard heard >= 5 else { throw Failure.tooShort }
        // the tempo unknown (no BPM from Deezer): measured from the beats heard, a line through them
        guard let g = BeatFit.grid(activations, bpm: map.guesses.tempo ? nil : map.bpm, beatsPerBar: map.beatsPerBar,
                                   refineTempo: map.guesses.tempo), g.hits >= 0.5 else { throw Failure.noBeat }
        var bpm = map.guesses.tempo ? RoboTempo.tidy(g.bpm) : map.bpm
        var barLine = g.barLine + offset
        var sure = g.hits >= 0.75 && g.barSure >= 0.25
        var at = offset + (from + length) / 2
        var pinned = false
        if let a = map.gridAt, map.gridFrom != nil, !map.guesses.tempo {
            let p = 60 / bpm
            // a beat of the map's grid where it was heard, and one of the beats heard now, near the middle (the
            // map's tempo has to be close enough that the count between them is clear: under a third of a beat off)
            let tA = map.firstBeat + ((a - map.firstBeat) / p).rounded() * p
            let tB = barLine + ((at - barLine) / p).rounded() * p
            let beats = (tB - tA) / p
            let n = beats.rounded()
            if abs(tB - tA) >= 20, abs(beats - n) < 0.35, n != 0, abs((tB - tA) / n / p - 1) < 0.01 {
                let q = (tB - tA) / n
                bpm = (60 / q * 100).rounded() / 100
                pinned = true
                // the bar line: the map's when it was sure, else the one heard now (both moved onto the new grid)
                let barA = map.time(bar: ((tA - map.firstBeat) / map.bar).rounded())
                if !map.guesses.grid {
                    barLine = tA + ((barA - tA) / p).rounded() * q
                    sure = true
                } else {
                    barLine = tB + ((barLine - tB) / p).rounded() * q
                }
                at = (tA + tB) / 2
            }
        }
        var out = SongMapSource.withGrid(map, bpm: bpm, barLine: barLine, sure: sure, from: "listen", at: at)
        heardKey(&out, x, sampleRate: sampleRate)
        return (out, ListenReport(heard: heard, hits: g.hits, bpm: bpm, barSure: sure,
                                  placedByShazam: songTimeAtStart != nil, bigMoments: 0, tempoPinned: pinned))
    }
}

// MARK: The microphone (memory only)

/// Records the microphone into memory as mono 22 050 Hz samples. Nothing touches the disk.
final class MicRecorder: @unchecked Sendable {
    static let sampleRate = BeatThis.sampleRate
    /// 8 minutes at most (about 42 MB).
    static let maxSeconds = 480.0
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var lastLevel: Float = 0
    /// Called with each new piece at the microphone's own rate (for ShazamKit), on the audio thread.
    var onBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    /// The audio session for listening: record while other apps (Spotify, Apple Music) keep playing, no voice
    /// processing (it would remove the music), the speaker stays the loud one.
    static func activateSession() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        VoiceoverSession.useBuiltInMic()
    }

    func start() throws {
        // Music off (MusicFeature): the microphone is only for the voiceover
        guard MusicFeature.robo else { throw ListenError.noMic }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono) else { throw ListenError.noMic }
        lock.lock(); samples = []; samples.reserveCapacity(Int(Self.sampleRate * 240)); lock.unlock()
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buf, when in
            guard let self else { return }
            self.onBuffer?(buf, when)
            let cap = AVAudioFrameCount(Double(buf.frameLength) * Self.sampleRate / format.sampleRate + 64)
            guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: cap) else { return }
            var given = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buf
            }
            guard let p = out.floatChannelData?[0], out.frameLength > 0 else { return }
            let piece = UnsafeBufferPointer(start: p, count: Int(out.frameLength))
            var peak: Float = 0
            for v in piece { peak = max(peak, abs(v)) }
            self.lock.lock()
            if Double(self.samples.count) < Self.maxSeconds * Self.sampleRate { self.samples.append(contentsOf: piece) }
            self.lastLevel = peak
            self.lock.unlock()
        }
        engine.prepare()
        try engine.start()
    }

    /// Seconds recorded so far and the last loudness (0 to 1).
    var progress: (seconds: Double, level: Float) {
        lock.lock(); defer { lock.unlock() }
        return (Double(samples.count) / Self.sampleRate, lastLevel)
    }

    /// A copy of what was heard so far (for ShazamKit and the song's start while listening).
    func snapshot() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    /// Stops and hands over the samples (the recorder keeps none).
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock(); defer { lock.unlock() }
        let out = samples
        samples = []
        return out
    }
}

enum ListenError: LocalizedError {
    case noMic, denied, noSound
    var errorDescription: String? {
        switch self {
        case .noSound: return loc("This file has no sound.")
        case .noMic: return loc("The microphone isn't available right now.")
        case .denied: return loc("BOMBOCUT can't use the microphone. Allow it in Settings, BOMBOCUT, Microphone.")
        }
    }
}
