import AVFoundation
import CoreAudio
import Foundation

// MARK: Robo songs: the BOMBOCUT robo sound, the whole song
//
// One fixed 8-bit palette for every song, like an old game console: triangle kick and bass (in 16 steps, as the
// old chips had them), pulse waves for the arpeggio and the robot beeps, a noise channel for the drums, laser
// zaps on the big moments, a giant "blat" and a robot shouting "BOMBO" right before a drop, a power-up jingle at
// the end. Only what the song map says changes: length, tempo, bar lines, parts, big moments and key.
// All notes come from BOMBOCUT's own generic patterns in the song's key: generic chord loops and robot tunes
// made from the song's ID (the same tune in every chorus, so a chorus sounds like a chorus). Nothing follows the
// original melody or lyrics. The same map always makes the same track (no AI, no clock, no random).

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
    /// Old consoles didn't go higher either, and a 4 minute song stays small in memory.
    static let sampleRate = 22050.0
    /// Longest robo track (a 12 minute extended mix gets its first 10 minutes).
    static let maxLength = 600.0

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
    // Generic robot rhythms over 2 bars (1 = a beep).
    private static let rhythms: [[Int]] = [
        [1,0,1,0, 1,0,0,1, 0,0,1,0, 1,0,0,0,  1,0,1,0, 1,0,0,1, 0,1,0,1, 1,0,0,0],
        [1,0,0,1, 0,0,1,0, 1,0,1,0, 0,0,0,0,  1,0,0,1, 0,0,1,0, 1,1,1,0, 1,0,0,0],
        [1,1,0,1, 1,0,1,0, 0,0,0,0, 1,0,1,0,  1,1,0,1, 1,0,1,0, 0,0,1,1, 1,0,0,0],
        [1,0,1,1, 0,1,0,0, 1,0,1,1, 0,1,0,0,  1,0,1,1, 0,1,0,0, 1,0,0,0, 1,0,0,0],
        [1,0,0,0, 1,0,1,0, 1,0,0,0, 1,1,0,0,  1,0,0,0, 1,0,1,0, 0,0,1,0, 1,0,0,0],
        [0,0,1,0, 1,0,1,0, 0,0,1,0, 1,0,0,1,  0,0,1,0, 1,0,1,0, 1,0,1,0, 1,0,0,0],
    ]

    /// The robot's tune for one kind of part: 32 steps (2 bars) of scale steps or rests, the same every time
    /// this kind of part comes back. A random walk on the scale, chord tones on the strong steps.
    static func tune(_ map: SongMap, _ kind: SongMap.Kind) -> [Int?] {
        var rng = RoboRandom(seed: RoboRandom.seed(map.id + "/" + kind.rawValue))
        let rhythm = rhythms[Int(rng.next() % UInt64(rhythms.count))]
        var out: [Int?] = []
        var degree = Int(rng.next() % 5)
        for (i, hit) in rhythm.enumerated() {
            guard hit == 1 else { out.append(nil); continue }
            if i % 8 == 0 {
                degree = [0, 2, 4][Int(rng.next() % 3)]
            } else {
                let jump = [-2, -1, 1, 1, 2, 3, -3][Int(rng.next() % 7)]
                degree = min(9, max(-2, degree + jump))
            }
            out.append(degree)
        }
        return out
    }

    /// The chord loop for one kind of part (4 bars): semitones above the key and minor or not.
    static func chords(_ map: SongMap, _ kind: SongMap.Kind) -> [(root: Int, minor: Bool)] {
        var rng = RoboRandom(seed: RoboRandom.seed(map.id + "/chords/" + kind.rawValue))
        let loops = map.minor ? minorLoops : majorLoops
        return loops[Int(rng.next() % UInt64(loops.count))].map { (root: $0.0, minor: $0.1) }
    }

    /// Beat times in the robo track (seconds), every beat; the timeline marks and the snapping use these.
    static func beats(_ map: SongMap) -> [Double] {
        map.beatTimes.filter { $0 <= min(map.duration, maxLength) }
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
        var x: [Float]
        let sr = RoboSynth.sampleRate

        init(seconds: Double) { x = [Float](repeating: 0, count: Int(seconds * RoboSynth.sampleRate) + 1) }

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
                x[i] += Float((phase < duty ? 1 : -1) * gain * env)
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
                x[i] += Float(stepped * gain * env)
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
                x[i] += Float(((reg & 1) == 0 ? 1 : -1) * gain * env)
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
                x[i] += Float(v * gain * attack * release)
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

    /// The robo track as mono samples at `sampleRate`, as long as the song, peaks at about -1 dB.
    static func render(_ map: SongMap) -> [Float] {
        let length = min(map.duration, maxLength)
        var m = Mixer(seconds: length + 0.05)
        let step = map.bar / 16
        let bassRoot = 36.0 + Double(map.key)       // C2 ... B2
        let arpRoot = 60.0 + Double(map.key)
        let leadRoot = 72.0 + Double(map.key)
        var rng = RoboRandom(seed: RoboRandom.seed(map.id) ^ 0xB0B0)
        var tunes: [SongMap.Kind: [Int?]] = [:]
        var loops: [SongMap.Kind: [(root: Int, minor: Bool)]] = [:]
        for k in SongMap.Kind.allCases {
            tunes[k] = tune(map, k)
            loops[k] = chords(map, k)
        }

        // a few hats in the pickup before the first bar line
        var pick = map.firstBeat - map.beat / 2
        while pick > 0.05 { hat(&m, pick, gain: 0.08); pick -= map.beat / 2 }

        let lastBar = Int(((length - map.firstBeat) / map.bar).rounded(.up))
        for bar in 0..<max(0, min(map.bars, lastBar)) {
            guard let sec = map.section(at: bar) else { continue }
            let part = sec.kind
            let inPart = bar - sec.startBar
            let t0 = map.time(bar: Double(bar))
            let next = map.section(at: bar + 1)
            let lastOfPart = next.map { $0.startBar == bar + 1 } ?? true
            let intoBig = lastOfPart && (next?.kind == .chorus || next?.kind == .drop) && next?.kind != part
            let intoDrop = intoBig && next?.kind == .drop
            let finalBar = bar == map.bars - 1
            let loop = loops[part]!
            let chord = loop[inPart % loop.count]
            let tones = triad(chord.minor)

            func at(_ s: Int) -> Double { t0 + Double(s) * step }

            // Drums
            if intoBig {
                // a snare roll speeding up into it; before a drop it stops half way for the robot's BOMBO
                let until = intoDrop ? 8 : 16
                for s in stride(from: 0, to: until, by: 1) where s < 8 ? s % 2 == 0 : true {
                    snare(&m, at(s), gain: 0.2 + 0.3 * Double(s) / 16)
                }
                if !intoDrop { kick(&m, at(0)) }
                m.pulse(at: t0, length: intoDrop ? map.bar / 2 : map.bar, f0: hz(arpRoot), f1: hz(arpRoot + 12),
                        duty: 0.125, gain: 0.08)
            } else if finalBar {
                kick(&m, at(0), gain: 1)
                snare(&m, at(0), gain: 0.4)
            } else {
                switch part {
                case .intro:
                    for s in [0, 8] { kick(&m, at(s)) }
                    if inPart >= 2 { for s in [4, 12] { snare(&m, at(s), gain: 0.3) } }
                    for s in stride(from: 0, to: 16, by: 2) { hat(&m, at(s), gain: s % 4 == 2 ? 0.14 : 0.08) }
                case .verse, .instrumental:
                    for s in [0, 8, 10] { kick(&m, at(s)) }
                    for s in [4, 12] { snare(&m, at(s), gain: 0.42) }
                    for s in stride(from: 0, to: 16, by: 2) { hat(&m, at(s), gain: s % 4 == 2 ? 0.16 : 0.1) }
                case .chorus, .drop:
                    for s in [0, 4, 8, 12] { kick(&m, at(s), gain: 1) }
                    for s in [4, 12] { snare(&m, at(s), gain: 0.5) }
                    for s in 0..<16 { hat(&m, at(s), gain: s % 2 == 1 ? 0.16 : 0.08) }
                case .bridge:
                    // half time: the song breathes
                    kick(&m, at(0))
                    snare(&m, at(8), gain: 0.4)
                    for s in stride(from: 0, to: 16, by: 4) { hat(&m, at(s), gain: 0.1) }
                case .outro:
                    for s in [0, 8] { kick(&m, at(s)) }
                    for s in stride(from: 0, to: 16, by: 4) { hat(&m, at(s), gain: 0.1) }
                }
            }

            // Bass: ping pong, ping pong, pong (root low, root high); long notes in the bridge
            let root = Double(chord.root)
            if !finalBar && !(intoDrop) {
                switch part {
                case .verse, .chorus, .drop, .instrumental:
                    for s in stride(from: 0, to: 16, by: 2) {
                        let up = (s / 2) % 2 == 1 && !(part == .drop && s == 14)
                        m.triangle(at: at(s), length: step * 1.8, f0: hz(bassRoot + root + (up ? 12 : 0)), gain: 0.42, decay: 0.25)
                    }
                case .bridge, .outro:
                    m.triangle(at: at(0), length: step * 15, f0: hz(bassRoot + root), gain: 0.36, decay: 1.2)
                case .intro:
                    if inPart >= 2 {
                        for s in [0, 6, 8, 14] { m.triangle(at: at(s), length: step * 1.6, f0: hz(bassRoot + root), gain: 0.36, decay: 0.2) }
                    }
                }
            }

            // Arpeggio: chord tones on every sixteenth (eighths in the bridge), like a game's menu music
            if !finalBar && !intoDrop && part != .outro && !(part == .intro && inPart == 0) {
                let every = part == .bridge ? 2 : 1
                for s in stride(from: 0, to: 16, by: every) {
                    let tone = Double(tones[(s / every) % (part == .chorus || part == .drop ? 4 : 3)])
                    m.pulse(at: at(s), length: step * 0.9 * Double(every), f0: hz(arpRoot + root + tone), duty: 0.125,
                            gain: part == .intro ? 0.05 : 0.07, decay: step * 1.2 * Double(every))
                }
            }

            // The robot's tune: verses quietly, choruses loud, drops an octave up (same tune every time it comes back)
            if !finalBar && !intoBig, [.verse, .chorus, .drop, .bridge].contains(part), let tune = tunes[part] {
                let loud: Double = part == .verse ? 0.08 : part == .bridge ? 0.07 : 0.13
                let octave: Double = part == .drop ? 12 : 0
                for s in 0..<16 {
                    let k = (inPart % 2) * 16 + s
                    guard let d = tune[k] else { continue }
                    let len = (k + 1 < tune.count && tune[k + 1] == nil) ? step * 1.8 : step * 0.9
                    let midi = leadRoot + Double(scale(d, minor: map.minor)) + octave
                    m.pulse(at: at(s), length: len, f0: hz(midi), duty: part == .chorus ? 0.5 : 0.25, gain: loud,
                            decay: 0.3, vibrato: 0.012)
                }
            }

            // "beep boop" at the end of every 4 bar phrase in quiet parts
            if [.intro, .verse, .instrumental].contains(part) && inPart % 4 == 3 && !lastOfPart {
                let hi = arpRoot + 12 + root
                m.pulse(at: at(12), length: step * 1.5, f0: hz(hi + 7), duty: 0.5, gain: 0.1)
                m.pulse(at: at(14), length: step * 1.8, f0: hz(hi - 5), f1: hz(hi + 12), duty: 0.5, gain: 0.1)
            }

            // BOMBO: the robot shouts in the last half bar before a drop, everything else holds its breath
            if intoDrop {
                let pitch = 125 + Double(rng.next() % 20)
                m.robotVowel(at: at(8), length: step * 3.2, f0: pitch, f1: pitch * 0.95, formants: (480, 820),
                             gain: 0.55, closeTo: true)       // "BOM"
                m.robotVowel(at: at(12), length: step * 3.6, f0: pitch * 1.05, f1: pitch * 0.6, formants: (450, 780),
                             gain: 0.6)                        // "BOOO" (dropping, very dumb)
            }

            // Big moments on their first beat: a drop gets the blat, a crash and a zap, a chorus a crash and a zap
            if inPart == 0 && bar > 0 {
                let bassNote = bassRoot + root
                if part == .drop {
                    for detune in [-0.12, 0.0, 0.15] {
                        m.pulse(at: t0, length: map.beat * 2, f0: hz(bassNote + 12 + detune), f1: hz(bassNote + 10 + detune),
                                duty: 0.5, gain: 0.16, decay: 0.7)
                        m.pulse(at: t0, length: map.beat * 2, f0: hz(bassNote + detune), f1: hz(bassNote - 2 + detune),
                                duty: 0.25, gain: 0.14, decay: 0.7)
                    }
                }
                if part == .drop || part == .chorus {
                    m.noise(at: t0, length: 0.9, rate: 18000, gain: part == .drop ? 0.22 : 0.16, decay: 0.35, seed: 0x55)
                    zap(&m, t0, from: 2600, to: 160)
                } else if part == .bridge || part == .instrumental {
                    zap(&m, t0, from: 400, to: 1800)
                }
            }
            if part == .drop && inPart > 0 && inPart % 2 == 0 { zap(&m, t0, from: 2600, to: 160) }

            // Power-up at the very end: up the chord over two octaves, then one long happy note
            if finalBar {
                let up = [0, 4, 7, 12, 16, 19, 24, 28].map { $0 + (map.minor && $0 % 12 == 4 ? -1 : 0) }
                for (k, iv) in up.enumerated() {
                    m.pulse(at: at(k), length: step * 0.9, f0: hz(arpRoot + Double(iv)), duty: 0.25, gain: 0.12)
                }
                m.pulse(at: at(8), length: step * 7.5, f0: hz(arpRoot + 24), duty: 0.5, gain: 0.12, decay: 0.6, vibrato: 0.02)
                m.triangle(at: at(8), length: step * 7.5, f0: hz(bassRoot), gain: 0.4, decay: 0.6)
            }
        }

        // a gentle top cut (the naive waves are bright), soft clip, peaks at -1 dB
        var y: Float = 0
        let a = Float(exp(-2 * .pi * 8000 / sampleRate))
        var peak: Float = 0
        for i in 0..<m.x.count {
            y = (1 - a) * m.x[i] + a * y
            let v = tanhf(y * 1.1)
            m.x[i] = v
            peak = max(peak, abs(v))
        }
        if peak > 1e-6 {
            let g = 0.89 / peak
            for i in 0..<m.x.count { m.x[i] *= g }
        }
        return m.x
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

    /// Renders the map through AVAudioEngine (offline, faster than real time) into an AAC .m4a.
    static func write(_ map: SongMap, to url: URL) throws {
        let samples = render(map)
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
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".writing-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: tmp)
        do {
            let file = try AVAudioFile(forWriting: tmp, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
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
        // whole or nothing: a half written file never sits under the final name
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
