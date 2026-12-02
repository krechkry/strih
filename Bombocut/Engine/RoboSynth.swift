import AVFoundation
import Foundation

// MARK: Robo songs: the BOMBOCUT robo sound
//
// One fixed 8-bit palette for every song, like an old game console: triangle kick and bass (in 16 steps, as the
// old chips had them), pulse waves for the arpeggio and the robot beeps, a noise channel for the drums, laser
// zaps, a giant "blat" and a robot shouting "BOMBO" right before the drop. Only tempo, key and the song's seed
// change. All notes come from BOMBOCUT's own generic patterns in the song's key; nothing follows the original
// melody or lyrics. The same song always makes the same robo track (seed = the song's ID, no AI, no clock).
//
// Phase 1: a 30 s loop (rounded to whole 4 bar phrases): intro, verse, build, BOMBO, drop, power-up outro.

/// SplitMix64: a small random generator that gives the same numbers on every device for the same seed.
struct RoboRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// FNV-1a of the text (Swift's own hashing changes every launch, this never does).
    static func seed(_ text: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        return h
    }
}

enum RoboSynth {
    static let sampleRate = 44100.0
    /// Sixteenth notes in a bar (4/4).
    static let steps = 16

    enum Part: String { case intro, verse, build, drop, outro }

    struct Plan: Equatable {
        var bpm: Double
        var key: Int
        var minor: Bool
        var bars: Int
        /// One per bar.
        var parts: [Part]
        /// Semitones above the key of each bar's chord root, and whether that chord is minor (4 bar cycle).
        var chords: [(root: Int, minor: Bool)]
        /// The robot's tune: per 2 bars, 32 steps of (scale step or nil for a rest).
        var lead: [Int?]
        var seed: UInt64

        var beat: Double { 60 / bpm }
        var bar: Double { beat * 4 }
        var step: Double { beat / 4 }
        var length: Double { bar * Double(bars) }

        static func == (a: Plan, b: Plan) -> Bool {
            a.bpm == b.bpm && a.key == b.key && a.minor == b.minor && a.bars == b.bars && a.parts == b.parts
                && a.chords.map(\.root) == b.chords.map(\.root) && a.chords.map(\.minor) == b.chords.map(\.minor)
                && a.lead == b.lead && a.seed == b.seed
        }
    }

    // Generic chord loops (everyone's, nobody's): semitones above the key, minor or not.
    private static let majorLoops: [[(Int, Bool)]] = [
        [(0, false), (7, false), (9, true), (5, false)],     // I V vi IV
        [(0, false), (9, true), (5, false), (7, false)],     // I vi IV V
        [(5, false), (7, false), (0, false), (0, false)],    // IV V I I
        [(0, false), (5, false), (0, false), (7, false)],    // I IV I V
    ]
    private static let minorLoops: [[(Int, Bool)]] = [
        [(0, true), (8, false), (3, false), (10, false)],    // i VI III VII
        [(0, true), (5, true), (8, false), (7, false)],      // i iv VI V
        [(0, true), (10, false), (8, false), (10, false)],   // i VII VI VII
        [(0, true), (0, true), (5, true), (7, false)],       // i i iv V
    ]
    // Generic robot rhythms over 2 bars (1 = a beep), picked by the seed.
    private static let rhythms: [[Int]] = [
        [1,0,1,0, 1,0,0,1, 0,0,1,0, 1,0,0,0,  1,0,1,0, 1,0,0,1, 0,1,0,1, 1,0,0,0],
        [1,0,0,1, 0,0,1,0, 1,0,1,0, 0,0,0,0,  1,0,0,1, 0,0,1,0, 1,1,1,0, 1,0,0,0],
        [1,1,0,1, 1,0,1,0, 0,0,0,0, 1,0,1,0,  1,1,0,1, 1,0,1,0, 0,0,1,1, 1,0,0,0],
        [1,0,1,1, 0,1,0,0, 1,0,1,1, 0,1,0,0,  1,0,1,1, 0,1,0,0, 1,0,0,0, 1,0,0,0],
    ]

    /// About `seconds` long, in whole 4 bar phrases.
    static func plan(_ song: RoboSong, seconds: Double = 30) -> Plan {
        let bpm = ProjectTempo.clamped(song.bpm)
        let bar = 240 / bpm
        let bars = max(4, Int((seconds / bar / 4).rounded()) * 4)
        let seed = RoboRandom.seed(song.id)
        var rng = RoboRandom(seed: seed)

        let intro = bars / 4, verse = bars / 4, build = bars / 8, outro = 1
        let drop = bars - intro - verse - build - outro
        let parts = Array(repeating: Part.intro, count: intro) + Array(repeating: .verse, count: verse)
            + Array(repeating: .build, count: build) + Array(repeating: .drop, count: drop) + [.outro]

        let loops = song.minor ? minorLoops : majorLoops
        let chords = loops[Int(rng.next() % UInt64(loops.count))].map { (root: $0.0, minor: $0.1) }

        // the tune: a random walk on the scale, chord tones on the strong steps, the same 2 bars repeated
        // (robots repeat themselves), always ending on the chord
        let rhythm = rhythms[Int(rng.next() % UInt64(rhythms.count))]
        var lead: [Int?] = []
        var degree = Int(rng.next() % 5)
        for (i, hit) in rhythm.enumerated() {
            guard hit == 1 else { lead.append(nil); continue }
            if i % 8 == 0 {
                degree = [0, 2, 4][Int(rng.next() % 3)]
            } else {
                let jump = [-2, -1, 1, 1, 2, 3, -3][Int(rng.next() % 7)]
                degree = min(9, max(-2, degree + jump))
            }
            lead.append(degree)
        }
        return Plan(bpm: bpm, key: ((song.key % 12) + 12) % 12, minor: song.minor, bars: bars, parts: parts,
                    chords: chords, lead: lead, seed: seed)
    }

    /// Beat times from the start (seconds), every beat; the timeline marks and the snapping use these.
    static func beats(_ p: Plan) -> [Double] {
        (0..<(p.bars * 4)).map { Double($0) * p.beat }
    }

    // MARK: Notes and sounds

    private static func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    /// Scale step to semitones above the key (steps past 7 go up an octave, below 0 down).
    private static func scale(_ degree: Int, minor: Bool) -> Int {
        let s = minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        let o = Int(floor(Double(degree) / 7))
        return s[((degree % 7) + 7) % 7] + 12 * o
    }

    /// The chord tones (root, third, fifth, octave) in semitones above its root.
    private static func triad(_ minor: Bool) -> [Int] { [0, minor ? 3 : 4, 7, 12] }

    /// Old chips had 16 volume levels.
    @inline(__always) private static func q16(_ v: Double) -> Double { (v * 15).rounded(.down) / 15 }

    /// Writes sounds into one buffer.
    private struct Mixer {
        var x: [Double]
        let sr = RoboSynth.sampleRate

        init(seconds: Double) { x = [Double](repeating: 0, count: Int(seconds * RoboSynth.sampleRate) + 1) }

        /// A pulse wave (duty 0.5 = square) from `at` for `length` s, its pitch going from `f0` to `f1` (exponential),
        /// with a decay (0: none) and an optional fast vibrato.
        mutating func pulse(at: Double, length: Double, f0: Double, f1: Double? = nil, duty: Double, gain: Double,
                            decay: Double = 0, vibrato: Double = 0) {
            let s0 = Int(at * sr), n = Int(length * sr)
            var phase = 0.0
            for j in 0..<n {
                let i = s0 + j
                guard i >= 0 else { continue }
                guard i < x.count else { break }
                let t = Double(j) / sr
                var f = f1.map { f0 * pow($0 / f0, t / length) } ?? f0
                if vibrato > 0 && t > 0.08 { f *= 1 + vibrato * sin(2 * .pi * 7 * t) }
                phase += f / sr
                phase -= floor(phase)
                let env = q16((decay > 0 ? exp(-t / decay) : 1) * min(1, Double(n - j) / (0.004 * sr)))
                x[i] += (phase < duty ? 1 : -1) * gain * env
            }
        }

        /// The 4-bit stepped triangle of the old chips (kick and bass).
        mutating func triangle(at: Double, length: Double, f0: Double, f1: Double? = nil, gain: Double, decay: Double = 0) {
            let s0 = Int(at * sr), n = Int(length * sr)
            var phase = 0.0
            for j in 0..<n {
                let i = s0 + j
                guard i >= 0 else { continue }
                guard i < x.count else { break }
                let t = Double(j) / sr
                let f = f1.map { f0 * pow($0 / f0, min(1, t / max(length * 0.6, 0.001))) } ?? f0
                phase += f / sr
                phase -= floor(phase)
                let tri = phase < 0.5 ? 4 * phase - 1 : 3 - 4 * phase
                let stepped = (tri * 7.5).rounded() / 7.5
                let env = (decay > 0 ? exp(-t / decay) : 1) * min(1, Double(n - j) / (0.004 * sr))
                x[i] += stepped * gain * env
            }
        }

        /// The noise channel: a 15-bit shift register clocked at `rate` (short: metallic, for hi-hats).
        mutating func noise(at: Double, length: Double, rate: Double, short: Bool = false, gain: Double, decay: Double,
                            seed: UInt16 = 1) {
            let s0 = Int(at * sr), n = Int(length * sr)
            var reg: UInt16 = seed == 0 ? 1 : seed
            var acc = 0.0
            let tap: UInt16 = short ? 6 : 1
            for j in 0..<n {
                let i = s0 + j
                guard i >= 0 else { continue }
                guard i < x.count else { break }
                acc += rate / sr
                while acc >= 1 {
                    acc -= 1
                    let bit = (reg & 1) ^ ((reg >> tap) & 1)
                    reg = (reg >> 1) | (bit << 14)
                }
                let t = Double(j) / sr
                let env = q16(exp(-t / decay))
                x[i] += ((reg & 1) == 0 ? 1 : -1) * gain * env
            }
        }

        /// A robot saying a vowel: a buzz at `f0` (sliding to `f1`) through two formant filters.
        mutating func robotVowel(at: Double, length: Double, f0: Double, f1: Double, formants: (Double, Double),
                                 gain: Double, closeTo nasal: Bool = false) {
            let s0 = Int(at * sr), n = Int(length * sr)
            var phase = 0.0
            var bp = [Biquad(bandpass: formants.0, q: 6, sr: sr), Biquad(bandpass: formants.1, q: 8, sr: sr)]
            var nasalBP = Biquad(bandpass: 260, q: 4, sr: sr)
            for j in 0..<n {
                let i = s0 + j
                guard i >= 0 else { continue }
                guard i < x.count else { break }
                let t = Double(j) / sr, u = t / length
                let f = f0 * pow(f1 / f0, u)
                phase += f / sr
                phase -= floor(phase)
                let buzz = 2 * phase - 1
                // "B": a fast attack from nothing; the end closes to "M" when asked
                let attack = min(1, t / 0.025)
                let release = min(1, Double(n - j) / (0.03 * sr))
                var v = 1.6 * bp[0].run(buzz) + 1.0 * bp[1].run(buzz)
                if nasal && u > 0.62 { v = 0.4 * v + 1.8 * nasalBP.run(buzz) } else { _ = nasalBP.run(buzz) }
                // robots speak in few bits
                v = (v * 12).rounded() / 12
                x[i] += v * gain * attack * release
            }
        }
    }

    private struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        init(bandpass f: Double, q: Double, sr: Double) {
            let w = 2 * .pi * f / sr, alpha = sin(w) / (2 * q), a0 = 1 + alpha
            b0 = alpha / a0; b1 = 0; b2 = -alpha / a0
            a1 = -2 * cos(w) / a0; a2 = (1 - alpha) / a0
        }
        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    // MARK: The song

    /// The robo track as mono samples at `sampleRate`, peaks at about -1 dB.
    static func render(_ p: Plan) -> [Float] {
        var m = Mixer(seconds: p.length + 0.05)
        let step = p.step
        let bassRoot = 36.0 + Double(p.key)       // C2 ... B2
        let arpRoot = 60.0 + Double(p.key)
        let leadRoot = 72.0 + Double(p.key)
        var rng = RoboRandom(seed: p.seed ^ 0xB0B0)

        for bar in 0..<p.bars {
            let part = p.parts[bar]
            let t0 = Double(bar) * p.bar
            let chord = p.chords[bar % p.chords.count]
            let tones = triad(chord.minor)
            let lastBuild = part == .build && (bar + 1 < p.bars && p.parts[bar + 1] == .drop)
            let firstDrop = part == .drop && bar > 0 && p.parts[bar - 1] != .drop

            func at(_ s: Int) -> Double { t0 + Double(s) * step }

            // Drums
            switch part {
            case .intro, .verse:
                for s in [0, 8] + (part == .verse ? [10] : []) { kick(&m, at(s)) }
                for s in [4, 12] { snare(&m, at(s), gain: part == .intro ? 0.3 : 0.42) }
                for s in stride(from: 0, to: 16, by: 2) { hat(&m, at(s), gain: s % 4 == 2 ? 0.16 : 0.1) }
            case .build:
                // a snare roll that speeds up into the drop, the kick drops out in the last bar
                let every = lastBuild ? 1 : 2
                for s in stride(from: 0, to: lastBuild ? 8 : 16, by: every) {
                    snare(&m, at(s), gain: 0.2 + 0.3 * Double(s) / 16)
                }
                if !lastBuild { for s in [0, 4, 8, 12] { kick(&m, at(s)) } }
                // a rising beep
                m.pulse(at: t0, length: lastBuild ? p.bar / 2 : p.bar, f0: hz(arpRoot), f1: hz(arpRoot + 12),
                        duty: 0.125, gain: 0.08)
            case .drop:
                for s in [0, 4, 8, 12] { kick(&m, at(s), gain: 1) }
                for s in [4, 12] { snare(&m, at(s), gain: 0.5) }
                for s in 0..<16 { hat(&m, at(s), gain: s % 2 == 1 ? 0.16 : 0.08) }
            case .outro:
                kick(&m, at(0), gain: 1)
                snare(&m, at(0), gain: 0.4)
            }

            // Bass: ping pong, ping pong, pong (root low, root high)
            if part == .verse || part == .drop || (part == .build && !lastBuild) {
                let root = bassRoot + Double(chord.root)
                for s in stride(from: 0, to: 16, by: 2) {
                    let up = (s / 2) % 2 == 1 && !(part == .drop && s == 14)
                    m.triangle(at: at(s), length: step * 1.8, f0: hz(root + (up ? 12 : 0)), gain: 0.42, decay: 0.25)
                }
            }

            // Arpeggio: chord tones on every sixteenth, like a game's menu music
            if part == .verse || part == .drop || (part == .intro && bar >= p.parts.firstIndex(of: .intro)! + 1) {
                let root = arpRoot + Double(chord.root)
                for s in 0..<16 {
                    let tone = Double(tones[s % (part == .drop ? 4 : 3)])
                    m.pulse(at: at(s), length: step * 0.9, f0: hz(root + tone), duty: 0.125,
                            gain: part == .intro ? 0.05 : 0.07, decay: step * 1.2)
                }
            }

            // The robot's beeps (verse quietly, drop an octave up and louder)
            if part == .verse || part == .drop {
                for s in 0..<16 {
                    let k = (bar % 2) * 16 + s
                    guard let d = p.lead[k] else { continue }
                    let len = (k + 1 < p.lead.count && p.lead[k + 1] == nil) ? step * 1.8 : step * 0.9
                    let midi = leadRoot + Double(scale(d, minor: p.minor)) + (part == .drop ? 12 : 0)
                    m.pulse(at: at(s), length: len, f0: hz(midi), duty: 0.25, gain: part == .drop ? 0.13 : 0.09,
                            decay: 0.3, vibrato: 0.012)
                }
            }

            // "beep boop" at the end of every 4 bar phrase in the intro and verse
            if (part == .intro || part == .verse) && bar % 4 == 3 {
                let hi = arpRoot + 12 + Double(chord.root)
                m.pulse(at: at(12), length: step * 1.5, f0: hz(hi + 7), duty: 0.5, gain: 0.1)
                m.pulse(at: at(14), length: step * 1.8, f0: hz(hi - 5), f1: hz(hi + 12), duty: 0.5, gain: 0.1)
            }

            // BOMBO: the robot shouts in the last half bar before the drop, everything else holds its breath
            if lastBuild {
                let pitch = 125 + Double(rng.next() % 20)
                m.robotVowel(at: at(8), length: step * 3.2, f0: pitch, f1: pitch * 0.95, formants: (480, 820),
                             gain: 0.55, closeTo: true)       // "BOM"
                m.robotVowel(at: at(12), length: step * 3.6, f0: pitch * 1.05, f1: pitch * 0.6, formants: (450, 780),
                             gain: 0.6)                        // "BOOO" (dropping, very dumb)
            }

            // The drop: a giant blat and a laser zap on the first beat; zaps every other bar after
            if firstDrop {
                let root = bassRoot + Double(chord.root)
                for detune in [-0.12, 0.0, 0.15] {
                    m.pulse(at: t0, length: p.beat * 2, f0: hz(root + 12 + detune), f1: hz(root + 10 + detune),
                            duty: 0.5, gain: 0.16, decay: 0.7)
                    m.pulse(at: t0, length: p.beat * 2, f0: hz(root + detune), f1: hz(root - 2 + detune),
                            duty: 0.25, gain: 0.14, decay: 0.7)
                }
                m.noise(at: t0, length: 0.9, rate: 18000, gain: 0.22, decay: 0.35, seed: 0x55)
            }
            if part == .drop && (bar % 2 == 0 || firstDrop) {
                zap(&m, at(0), from: 2600, to: 160)
            }

            // Power-up: up the chord over two octaves, then one long happy note
            if part == .outro {
                let root = arpRoot + Double(chord.root)
                let up = [0, 4, 7, 12, 16, 19, 24, 28].map { $0 + (p.minor && $0 % 12 == 4 ? -1 : 0) }
                for (k, iv) in up.enumerated() {
                    m.pulse(at: at(k), length: step * 0.9, f0: hz(root + Double(iv)), duty: 0.25, gain: 0.12)
                }
                m.pulse(at: at(8), length: step * 7.5, f0: hz(root + 24), duty: 0.5, gain: 0.12, decay: 0.6,
                        vibrato: 0.02)
                m.triangle(at: at(8), length: step * 7.5, f0: hz(bassRoot + Double(chord.root)), gain: 0.4, decay: 0.6)
            }
        }

        // a gentle top cut (the naive waves are bright), soft clip, peaks at -1 dB
        var y = 0.0
        let a = exp(-2 * .pi * 9000 / sampleRate)
        var out = [Float](repeating: 0, count: m.x.count)
        var peak = 0.0
        for i in 0..<m.x.count {
            y = (1 - a) * m.x[i] + a * y
            let v = tanh(y * 1.1)
            out[i] = Float(v)
            peak = max(peak, abs(v))
        }
        if peak > 1e-6 {
            let g = Float(0.89 / peak)
            for i in 0..<out.count { out[i] *= g }
        }
        return out
    }

    private static func kick(_ m: inout Mixer, _ t: Double, gain: Double = 0.9) {
        m.triangle(at: t, length: 0.16, f0: 190, f1: 48, gain: gain, decay: 0.09)
    }

    private static func snare(_ m: inout Mixer, _ t: Double, gain: Double) {
        m.noise(at: t, length: 0.14, rate: 14000, gain: gain, decay: 0.05)
        m.triangle(at: t, length: 0.06, f0: 240, f1: 140, gain: gain * 0.6, decay: 0.03)
    }

    private static func hat(_ m: inout Mixer, _ t: Double, gain: Double) {
        m.noise(at: t, length: 0.04, rate: 44000, short: true, gain: gain, decay: 0.012)
    }

    private static func zap(_ m: inout Mixer, _ t: Double, from: Double, to: Double) {
        m.pulse(at: t, length: 0.28, f0: from, f1: to, duty: 0.5, gain: 0.11, decay: 0.15)
    }

    // MARK: Into a file

    /// Renders the plan through AVAudioEngine (offline, faster than real time) into an AAC .m4a.
    static func write(_ p: Plan, to url: URL) throws {
        let samples = render(p)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw AudioExtract.err("The robo song could not be made.")
        }
        var cursor = 0
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(bufferList)
            guard let dst = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let n = Int(frameCount)
            for k in 0..<n {
                dst[k] = cursor + k < samples.count ? samples[cursor + k] : 0
            }
            cursor += n
            return noErr
        }
        let engine = AVAudioEngine()
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        defer { engine.stop() }

        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: engine.manualRenderingMaximumFrameCount) else {
            throw AudioExtract.err("The robo song could not be made.")
        }
        let total = AVAudioFramePosition(samples.count)
        while engine.manualRenderingSampleTime < total {
            let left = AVAudioFrameCount(total - engine.manualRenderingSampleTime)
            let status = try engine.renderOffline(min(buffer.frameCapacity, left), to: buffer)
            guard status == .success else { throw AudioExtract.err("The robo song could not be made.") }
            try file.write(from: buffer)
        }
    }
}
