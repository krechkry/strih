import SwiftUI
@testable import Bombocut

/// Pauses out of the clips: how loud they are is measured once, then the settings only count with it.
@MainActor @Observable
final class Quiet {
    static let shared = Quiet()
    /// What was measured, by the piece of the footage.
    private(set) var levels: [String: [Float]] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    static func key(_ c: Clip) -> String { "\(c.mediaFile)|\(c.inPoint)|\(c.outPoint)|\(c.speech?.renders == true)" }

    func read(_ clips: [Clip]) {
        let new = clips.filter { asked.insert(Self.key($0)).inserted }
        guard !new.isEmpty else { return }
        Task { for c in new { levels[Self.key(c)] = await Silence.levels(c) ?? [] } }
    }

    /// What goes, in seconds from the start of the clip's footage. nil: not measured yet.
    func cuts(_ c: Clip, _ o: Silence.Settings) -> [ClosedRange<Double>]? {
        guard let l = levels[Self.key(c)] else { return nil }
        guard !l.isEmpty else { return [] }
        return Silence.cuts(Silence.quiet(l, threshold: o.threshold ?? Silence.autoThreshold(l), minSilence: o.minSilence), length: c.outPoint - c.inPoint, settings: o)
    }
    func line(_ c: Clip, _ o: Silence.Settings) -> Double { o.threshold ?? levels[Self.key(c)].map { Silence.autoThreshold($0) } ?? -40 }
}

struct QuietPart: View {
    let s: Session, clips: [Clip]
    @State private var o = Silence.Settings.saved

    var body: some View {
        Fold(tool: .silence, open: false) { Inside(s: s, clips: clips, o: $o) }
    }

    /// (made only when the section is open: that is when the sound is measured)
    private struct Inside: View {
        let s: Session, clips: [Clip]
        @Binding var o: Silence.Settings
        var body: some View {
            let q = Quiet.shared, all = clips.map { ($0, q.cuts($0, o)) }, ready = all.allSatisfy { $0.1 != nil }
            let count = all.reduce(0) { $0 + ($1.1?.count ?? 0) }
            let gone = all.reduce(0.0) { sum, x in sum + (x.1 ?? []).reduce(0) { $0 + x.0.retime.local(atSource: x.0.inPoint + $1.upperBound) - x.0.retime.local(atSource: x.0.inPoint + $1.lowerBound) } }
            VStack(alignment: .leading, spacing: 6) {
                if let c = clips.first { Loudness(levels: q.levels[Quiet.key(c)] ?? [], cuts: all[0].1 ?? [], line: q.line(c, o)) }
                HStack {
                    if !ready { ProgressView().controlSize(.mini) }
                    Text(!ready ? L("Listening for pauses…", "Hledám pauzy…") : count == 0 ? L("There are no pauses like that.", "Žádné takové pauzy tu nejsou.")
                         : Tongue.czech ? "\(count) \(count == 1 ? "pauza" : count < 5 ? "pauzy" : "pauz"), o \(gone.secs) kratší" : "\(count) pause\(count == 1 ? "" : "s"), \(gone.secs) shorter")
                        .font(.system(size: 12.5)).foregroundStyle(Ink.text)
                    Spacer(minLength: 0)
                }
                Dial(title: L("Shortest", "Nejkratší"), value: o.minSilence, range: 0.2...2, zero: 0.5, times: 1, unit: "s", digits: 1, live: { o.minSilence = $0 }, done: {})
                Dial(title: L("Quieter than", "Tišší než"), value: clips.first.map { q.line($0, o) } ?? -40, range: -60 ... -20, times: 1, unit: "dB", live: { o.threshold = $0 }, done: {})
                Dial(title: L("Before speech", "Před řečí"), value: o.before, range: 0...0.5, zero: 0.1, times: 1, unit: "s", digits: 2, live: { o.before = $0 }, done: {})
                Dial(title: L("After speech", "Za řečí"), value: o.after, range: 0...0.5, zero: 0.15, times: 1, unit: "s", digits: 2, live: { o.after = $0 }, done: {})
                Button { s.cutQuiet(clips, o) } label: { Text(L("Cut the pauses out", "Vystřihnout pauzy")).frame(maxWidth: .infinity) }.buttonStyle(Main()).disabled(count == 0).padding(.top, 2)
            }
            .onAppear { q.read(clips) }
            .onChange(of: clips.map { Quiet.key($0) }) { q.read(clips) }
        }
    }
}

/// How loud the clip is along its length. What goes is orange, the dashed line is where silence starts.
private struct Loudness: View {
    let levels: [Float], cuts: [ClosedRange<Double>], line: Double
    var body: some View {
        SwiftUI.Canvas { x, size in
            let n = levels.count, w = Double(size.width), h = Double(size.height)
            guard n > 0 else { return }
            let long = Double(n) / Silence.rate, wide = Int(w / 2)
            func high(_ db: Double) -> Double { h * min(1, max(0.03, (db + 70) / 65)) }
            for k in 0..<wide {
                let a = k * n / wide, b = max(a + 1, (k + 1) * n / wide), top = Double(levels[a..<min(b, n)].max() ?? -100), t = (Double(k) + 0.5) / Double(wide) * long
                let y = high(top), out = cuts.contains { $0.contains(t) }
                x.fill(Path(CGRect(x: Double(k) * 2, y: h - y, width: 1.5, height: y)), with: .color(out ? Ink.warn : Color(nsColor: Ink.nsWave)))
            }
            for c in cuts { x.fill(Path(CGRect(x: c.lowerBound / long * w, y: 0, width: max(1, (c.upperBound - c.lowerBound) / long * w), height: h)), with: .color(Ink.warn.opacity(0.16))) }
            let y = h - high(line)
            x.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: w, y: y)) }, with: .color(Ink.text.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .frame(height: 48).background(RoundedRectangle(cornerRadius: 6).fill(Ink.control)).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
    }
}

extension Session {
    func cutQuiet(_ clips: [Clip], _ o: Silence.Settings) {
        var plan: [UUID: [Clip]] = [:], count = 0, gone = 0.0
        for c in clips {
            guard let cuts = Quiet.shared.cuts(c, o), !cuts.isEmpty, let parts = Silence.pieces(c, cutting: cuts, fade: o.fade) else { continue }
            plan[c.id] = parts
            count += cuts.count
            gone += c.duration - parts.reduce(0) { $0 + $1.duration }
        }
        guard !plan.isEmpty else { return }
        Silence.Settings.saved = o
        guard arrange(Tool.silence.name, { q in
            let was = q
            for (id, parts) in plan { try q.fall(id, into: parts) }
            q.musicToEnd(from: was, all: true)
        }) else { return }
        Desk.shared.say(Tongue.czech ? "Vystřiženo, video je o \(gone.secs) kratší." : "Cut out, the video is \(gone.secs) shorter.")
    }
}
