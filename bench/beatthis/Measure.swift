// Compares the old beat detector (BeatDetector) and Beat This! in the app (Core ML, small model) with the big
// Beat This! model (final0, PyTorch) on the 10 songs from bench/beatthis/reference.py.
// Build and run (from the repo):
//   swiftc -O -parse-as-library -o /tmp/measure bench/beatthis/Measure.swift Bombocut/Engine/BeatThis.swift \
//     Bombocut/Engine/Beats.swift bench/beatthis/Stubs.swift
//   /tmp/measure <temp dir from reference.py> Models/BeatThis/BeatThis.mlmodelc
import AVFoundation
import Foundation

struct Song: Decodable {
    var title: String
    var artist: String
    var bpm: Double
    var wav: String
    var mic: String
    var refBeats: [Double]
    var refDownbeats: [Double]
}

/// Tempo when Deezer has none (0): the known one.
let knownBPM = ["Another One Bites The Dust": 110.0, "Levitating": 103.0, "Happy": 160.0]

func read(_ url: URL) -> [Float] {
    let f = try! AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try! f.read(into: buf)
    return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
}

/// Circular mean of the times' position in a period (seconds, 0 ..< period).
func phase(_ ts: [Double], _ period: Double) -> Double {
    let a = ts.map { 2 * Double.pi * $0.truncatingRemainder(dividingBy: period) / period }
    let m = atan2(a.map(sin).reduce(0, +), a.map(cos).reduce(0, +))
    return (m < 0 ? m + 2 * .pi : m) / (2 * .pi) * period
}

/// Signed difference of two phases, wrapped into -period/2 ... period/2.
func wrap(_ d: Double, _ period: Double) -> Double {
    var x = d.truncatingRemainder(dividingBy: period)
    if x > period / 2 { x -= period }
    if x < -period / 2 { x += period }
    return x
}

/// Share of beats within 50 ms of a straight grid through them (the 2026-12-02 measure).
func onGrid(_ beats: [Double], _ period: Double) -> Double {
    guard !beats.isEmpty else { return 0 }
    let p = phase(beats, period)
    return Double(beats.filter { abs(wrap($0 - p, period)) < 0.05 }.count) / Double(beats.count)
}

@main
struct Measure {
    static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let modelURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let songs = try JSONDecoder().decode([Song].self, from: Data(contentsOf: dir.appendingPathComponent("songs.json")))
        let model = try BeatThis.model(modelURL)
        print("song | BPM | old: beat off (ms), on grid | Beat This! app: beat off (ms), bar off (beats), hits, ms | mic: old off, app off, app bar")
        var oldGood = 0, newGood = 0, newBar = 0, micOld = 0, micNew = 0, micBar = 0
        for s in songs {
            let bpm = s.bpm > 0 ? s.bpm : knownBPM[s.title] ?? 120
            let period = 60 / bpm, bar = 4 * period
            let refBeat = phase(s.refBeats, period)
            let refBar = s.refDownbeats.count >= 2 ? phase(s.refDownbeats, bar) : refBeat

            func run(_ file: String) -> (oldOff: Double, onGrid: Double, newOff: Double, barOff: Int, hits: Double, ms: Double, tempo: Double, sure: Double) {
                let x = read(dir.appendingPathComponent(file))
                let old = BeatDetector.beats(x)
                let oldOff = old.isEmpty ? period / 2 : wrap(phase(old, period) - refBeat, period)
                let t0 = Date()
                let spect = BeatThis.melSpectrogram(x)
                let a = try! BeatThis.activations(spectrogram: spect, model: model)
                let ms = Date().timeIntervalSince(t0) * 1000
                let tempo = BeatFit.grid(a, bpm: nil)?.bpm ?? 0
                guard let g = BeatFit.grid(a, bpm: bpm, refineTempo: false) else { return (oldOff, onGrid(old, period), period / 2, 9, 0, ms, tempo, 0) }
                let newOff = wrap(g.barLine - refBeat, period)
                let barOff = Int((wrap(g.barLine - refBar, bar) / period).rounded())
                return (oldOff, onGrid(old, period), newOff, barOff, g.hits, ms, tempo, g.barSure)
            }
            let clean = run(s.wav), mic = run(s.mic)
            func good(_ off: Double) -> Bool { abs(off) < 0.05 }
            if good(clean.oldOff) { oldGood += 1 }
            if good(clean.newOff) { newGood += 1 }
            if good(clean.newOff) && clean.barOff == 0 { newBar += 1 }
            if good(mic.oldOff) { micOld += 1 }
            if good(mic.newOff) { micNew += 1 }
            if good(mic.newOff) && mic.barOff == 0 { micBar += 1 }
            print(String(format: "%@ | %.1f | %+.0f, %.0f %% | %+.0f, %d, %.0f %%, %.0f | %+.0f, %+.0f, %d | tempo %.1f / mic %.1f | bar sure %.2f / mic %.2f",
                         s.title, bpm, clean.oldOff * 1000, clean.onGrid * 100, clean.newOff * 1000, clean.barOff,
                         clean.hits * 100, clean.ms, mic.oldOff * 1000, mic.newOff * 1000, mic.barOff, clean.tempo, mic.tempo,
                         clean.sure, mic.sure))
        }
        print("beat phase within 50 ms of the reference: old \(oldGood)/\(songs.count), app \(newGood)/\(songs.count); " +
              "with the bar line too: app \(newBar)/\(songs.count)")
        print("phone mic: old \(micOld)/\(songs.count), app \(micNew)/\(songs.count), with the bar line \(micBar)/\(songs.count)")
    }
}
