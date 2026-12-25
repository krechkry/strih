import AVFoundation
@testable import Bombocut

// Command line tool around the audio effects: samples to listen to, speed, loudness (see run.sh).

let rate = 48_000.0
typealias Sound = (l: [Float], r: [Float])

func read(_ path: String) throws -> Sound {
    let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let want = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    let src = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: src)
    let conv = AVAudioConverter(from: f.processingFormat, to: want)!
    let out = AVAudioPCMBuffer(pcmFormat: want, frameCapacity: AVAudioFrameCount(Double(f.length) * rate / f.processingFormat.sampleRate + 4096))!
    var given = false
    var err: NSError?
    conv.convert(to: out, error: &err) { _, status in
        if given { status.pointee = .endOfStream; return nil }
        given = true; status.pointee = .haveData; return src
    }
    if let err { throw err }
    let n = Int(out.frameLength)
    return (Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: n)),
            Array(UnsafeBufferPointer(start: out.floatChannelData![1], count: n)))
}

func write(_ s: Sound, _ path: String) throws {
    let m4a = path.hasSuffix(".m4a")
    let settings: [String: Any] = m4a
        ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        : [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
           AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
    let f = try AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let n = s.l.count
    var at = 0
    while at < n {
        let c = min(48_000, n - at)
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(c))!
        b.frameLength = AVAudioFrameCount(c)
        for i in 0..<c { b.floatChannelData![0][i] = s.l[at + i]; b.floatChannelData![1][i] = s.r[at + i] }
        try f.write(from: b)
        at += c
    }
}

func db(_ v: Double) -> String { String(format: "%.1f", v) }

/// The samples to listen to: file name, the name said out loud, the effect. 02 was a mosquito that wasn't picked; the
/// others keep the numbers Krystof heard them under.
let samples: [(file: String, say: String, fx: AudioFXItem)] = [
    ("01-komar", "Komár", AudioFXItem(.mosquito)),
    ("03-bzucak", "Bzučák", AudioFXItem(.buzzer)),
    ("04-fried", "Fried", AudioFXItem(.fried)),
    ("05-fried-naplno", "Fried naplno", AudioFXItem(.fried, amount: 1, second: 0.8)),
    ("06-echo", "Echo", AudioFXItem(.echo)),
    ("07-reverb-pokoj", "Reverb, pokoj", AudioFXItem(.reverb, second: 0)),
    ("08-reverb-hala", "Reverb, hala", AudioFXItem(.reverb, second: 0.5)),
    ("09-reverb-kostel", "Reverb, kostel", AudioFXItem(.reverb, amount: 0.6, second: 1)),
    ("10-vyska-nahoru", "Výška hlasu nahoru", AudioFXItem(.pitch, amount: 0.5 + 6.0 / 24)),
    ("11-vyska-dolu", "Výška hlasu dolů", AudioFXItem(.pitch, amount: 0.5 - 6.0 / 24)),
    ("12-telefon", "Telefon", AudioFXItem(.phone)),
    ("13-megafon", "Megafon", AudioFXItem(.megaphone)),
    ("14-pod-vodou", "Pod vodou", AudioFXItem(.underwater)),
    ("15-za-zdi", "Za zdí", AudioFXItem(.wall)),
    ("16-robot", "Robot", AudioFXItem(.robot)),
    ("17-stara-kazeta", "Stará kazeta", AudioFXItem(.tape)),
    ("18-8d", "Osm dé, poslouchej ve sluchátkách", AudioFXItem(.orbit, amount: 1, second: 0.7)),
    ("19-vetrak", "Větrák", AudioFXItem(.fan)),
    ("20-koktani", "Koktání", AudioFXItem(.stutter)),
    ("21-vypadek-proudu", "Výpadek proudu", AudioFXItem(.brake, amount: 0.65)),
    ("22-vypadek-nabeh", "Výpadek proudu, náběh", AudioFXItem(.brake, amount: 0.65, second: Brake.Place.start.rawValue)),
    ("23-panning", "Panning", AudioFXItem(.pan)),
]

func said(_ text: String, voice: String = "Zuzana") throws -> Sound {
    let tmp = NSTemporaryDirectory() + UUID().uuidString + ".aiff"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-v", voice, "-o", tmp, text]
    try p.run(); p.waitUntilExit()
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    return try read(tmp)
}

func level(_ s: Sound, to lufs: Double) -> Sound {
    guard let now = Loudness.of(s.l, s.r) else { return s }
    var f = FXSound(l: s.l, r: s.r, body: s.l.count)
    f.gain(pow(10, (lufs - now) / 20))
    let t = FXTape(f, rate: rate)
    guard let out = try? AudioFX.limit(t), let y = try? out.sound(0..<out.count) else { return (f.l, f.r) }
    return (y.l, y.r)
}

/// Without the silence at the end: what rings on is heard past the last word.
func ended(_ s: Sound) -> Sound {
    var n = s.l.count
    while n > 1, abs(s.l[n - 1]) < 0.006, abs(s.r[n - 1]) < 0.006 { n -= 1 }
    n = min(s.l.count, n + Int(0.03 * rate))
    return (Array(s.l[0..<n]), Array(s.r[0..<n]))
}

func join(_ parts: [Sound], gap: Double) -> Sound {
    var out: Sound = ([], [])
    let g = [Float](repeating: 0, count: Int(gap * rate))
    for p in parts { out.l += p.l + g; out.r += p.r + g }
    return out
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "demo":
    let voices = try FileManager.default.contentsOfDirectory(atPath: args[2]).filter { $0.hasSuffix(".wav") }.sorted()
        .map { level(ended(try read(args[2] + "/" + $0)), to: -16) }
    try FileManager.default.createDirectory(atPath: args[3], withIntermediateDirectories: true)
    let only = args.count > 4 ? Set(args[4...]) : nil
    var all: [Sound] = []
    for s in samples where only?.contains(s.file) ?? true {
        var parts: [Sound] = [], made: [Sound] = []
        for v in voices {
            let y = AudioFX.render(v.l, v.r, rate: rate, chain: [s.fx])
            parts += [v, (y.l, y.r)]
            made.append((y.l, y.r))
        }
        try write(join(parts, gap: 0.6), args[3] + "/" + s.file + ".m4a")
        all += [level(try said(s.say), to: -16), voices[0]] + [made[0], made[made.count - 1]]
        print(s.file)
    }
    if only == nil { try write(join(all, gap: 0.55), args[3] + "/00-vsechny-za-sebou.m4a") }

case "table":
    // loudness, peak and tail of every sample, default and full strength
    let v = try read(args[2])
    let before = Loudness.of(v.l, v.r) ?? -70
    print("before: \(db(before)) LUFS")
    for s in samples {
        for full in [false, true] {
            var fx = s.fx
            if full { fx.amount = 1 }
            let y = AudioFX.render(v.l, v.r, rate: rate, chain: [fx])
            let now = Loudness.of(y) ?? -70
            print("\(s.file.padding(toLength: 20, withPad: " ", startingAt: 0)) \(full ? "full" : "    ")  \(String(format: "%+.2f", now - before)) LU  peak \(db(20 * log10(max(y.peak, 1e-9)))) dB  tail \(String(format: "%.2f", Double(y.count - y.body) / rate)) s")
        }
    }

case "speed":
    // a minute of voice (or of the file given)
    var v: Sound = args.count > 2 ? try read(args[2]) : try said("One two three, this is a voice to measure with, it goes on and on.", voice: "Samantha")
    while v.l.count < Int(60 * rate) { v.l += v.l; v.r += v.r }
    v = (Array(v.l[0..<Int(60 * rate)]), Array(v.r[0..<Int(60 * rate)]))
    // a real stereo sound: both sides have to be made
    for i in v.r.indices { v.r[i] = v.r[i] * 0.9 + (i > 40 ? v.l[i - 40] * 0.1 : 0) }
    // a clip that plays only 10 s of that minute: `speed FILE part`
    let part = args.last == "part" ? Int(25 * rate)..<Int(35 * rate) : nil
    var sum = 0.0
    for s in samples {
        let t = Date()
        _ = AudioFX.render(v.l, v.r, rate: rate, chain: [s.fx], range: part)
        let d = Date().timeIntervalSince(t)
        sum += d
        print("\(s.file.padding(toLength: 20, withPad: " ", startingAt: 0)) \(String(format: "%.2f", d)) s")
    }
    print("all: \(String(format: "%.2f", sum)) s")

case "long":
    // a long sound out of a file played over and over, piece by piece: file minutes [kind]. Time and memory (run one
    // kind at a time: the highest memory is the whole run's)
    let v = try read(args[2])
    let minutes = Double(args[3])!
    for s in samples where args.count < 5 || s.fx.name == args[4] {
        let n = Int(minutes * 60 * rate)
        let tape = try FXTape(rate: rate, room: n, body: n)
        while tape.count < n {
            let m = min(v.l.count, n - tape.count)
            try tape.append(v.l[0..<m], v.r[0..<m].map { $0 * 0.9 }[...])
        }
        let t = Date()
        let out = try AudioFX.run(tape, chain: [s.fx])
        let d = Date().timeIntervalSince(t)
        var info = rusage()
        getrusage(RUSAGE_SELF, &info)
        print("\(s.file.padding(toLength: 20, withPad: " ", startingAt: 0)) \(String(format: "%.2f", d)) s  \(info.ru_maxrss / 1_048_576) MB  \(String(format: "%.2f", Double(out.count) / rate)) s long")
    }

case "diff":
    // how far two files are apart (dB, the first one's level and the level of what is different)
    let a = try read(args[2]), b = try read(args[3])
    let n = min(a.l.count, b.l.count)
    var own = 0.0, off = 0.0
    for i in 0..<n {
        own += pow(Double(a.l[i]), 2) + pow(Double(a.r[i]), 2)
        off += pow(Double(a.l[i] - b.l[i]), 2) + pow(Double(a.r[i] - b.r[i]), 2)
    }
    func level(_ e: Double) -> String { db(10 * log10(max(e / Double(2 * max(n, 1)), 1e-15))) }
    print("\(a.l.count) / \(b.l.count) samples, sound \(level(own)) dB, difference \(level(off)) dB")

case "fx":
    // one effect on one file: in out kind amount second
    let v = try read(args[2])
    let y = AudioFX.render(v.l, v.r, rate: rate, chain: [AudioFXItem(AudioFXKind(rawValue: args[4])!, amount: Double(args[5]), second: Double(args[6]))])
    try write((y.l, y.r), args[3])

case "pitch":
    // the voice's pitch: how much of it has one, the middle, how far off the notes of its key
    for f in args[2...] {
        let v = try read(f)
        let t = Autotune.pitch(FXMath.mono(FXSound(l: v.l, r: v.r, body: v.l.count)), rate: rate)
        let p = t.f0.filter { $0 > 0 }.sorted()
        let key = KeyDetect.key(fromPitch: t) ?? MusicKey(tonic: 0, minor: false)
        let off = p.map { f -> Double in let m = 69 + 12 * log2(f / 440); return abs(m - Autotune.snap(m, notes: key.notes, last: nil)) * 100 }.sorted()
        guard !p.isEmpty else { print("\(f): no pitch"); continue }
        print("\((f as NSString).lastPathComponent): \(100 * p.count / t.f0.count) % pitched, \(Int(p[p.count / 10])) / \(Int(p[p.count / 2])) / \(Int(p[p.count * 9 / 10])) Hz, \(Int(off[off.count / 2])) cents off")
    }

case "cut":
    // a piece of a file with soft ends: in out from seconds
    let v = try read(args[2])
    let a = Int(Double(args[4])! * rate), n = Int(Double(args[5])! * rate)
    var p: Sound = (Array(v.l[a..<(a + n)]), Array(v.r[a..<(a + n)]))
    for i in 0..<n {
        let g = Float(min(1, Double(i) / (0.01 * rate), Double(n - 1 - i) / (0.03 * rate)))
        p.l[i] *= g; p.r[i] *= g
    }
    try write(p, args[3])

default:
    print("test | speed [FILE [part]] | long FILE MINUTES [KIND] | table FILE | demo VOICES OUT [NAMES] | fx IN OUT KIND AMOUNT SECOND | diff A B | cut IN OUT FROM SECONDS")
}
