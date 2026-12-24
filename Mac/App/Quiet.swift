import SwiftUI
@testable import Bombocut

/// Pauses out of the clips: how loud they are is measured once, then the settings only count with it.
@MainActor @Observable
final class Quiet {
    static let shared = Quiet()
    /// What was measured, by the piece of the footage.
    private(set) var levels: [String: [Float]] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    /// (with the cleaned sound it was measured from: until that is made, it is the noisy one)
    static func key(_ c: Clip) -> String { "\(c.mediaFile)|\(c.inPoint)|\(c.outPoint)|\(SpeechCleanup.readyURL(c.speechSource)?.lastPathComponent ?? "")" }

    func read(_ clips: [Clip]) {
        let new = clips.filter { asked.insert(Self.key($0)).inserted }
        guard !new.isEmpty else { return }
        Task {
            for c in new {
                let k = Self.key(c), l = await Silence.levels(c)
                levels[k] = l ?? []
                // (what couldn't be read now may be there the next time)
                if l == nil { asked.remove(k) }
            }
        }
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
    /// Only pauses inside the marked stretch.
    var part: ClosedRange<Double>?
    @State private var o = Silence.Settings.saved

    var body: some View {
        Fold(tool: .silence, open: false) { Inside(s: s, clips: clips, part: part, o: $o) }
    }

    /// (made only when the section is open: that is when the sound is measured)
    private struct Inside: View {
        let s: Session, clips: [Clip], part: ClosedRange<Double>?
        @Binding var o: Silence.Settings
        /// The pieces of each clip become one Stack (the iPhone's setting, on from the start).
        @AppStorage("silenceMergeStack") private var together = true
        var body: some View {
            let q = Quiet.shared, all = clips.map { ($0, s.pauses(of: $0, o, in: part)) }, ready = all.allSatisfy { $0.1 != nil }
            let count = all.reduce(0) { $0 + ($1.1?.count ?? 0) }
            let gone = all.reduce(0.0) { sum, x in sum + (x.1 ?? []).reduce(0) { $0 + x.0.retime.local(atSource: x.0.inPoint + $1.upperBound) - x.0.retime.local(atSource: x.0.inPoint + $1.lowerBound) } }
            VStack(alignment: .leading, spacing: 6) {
                if let part { Text(L("Only in the marked part, ", "Jen v označeném úseku, ") + part.long.length).font(.small).foregroundStyle(Ink.pick) }
                if let c = clips.first {
                    Loudness(levels: q.levels[Quiet.key(c)] ?? [], cuts: all[0].1 ?? [], line: q.line(c, o))
                    if clips.count > 1 { Text(L("The first clip, \(Files.name(c.mediaFile))", "První klip, \(Files.name(c.mediaFile))")).font(.small).foregroundStyle(Ink.faint).lineLimit(1) }
                }
                HStack {
                    if !ready { ProgressView().controlSize(.mini) }
                    Text(!ready ? L("Listening for pauses…", "Hledám pauzy…") : count == 0 ? L("There are no pauses like that.", "Žádné takové pauzy tu nejsou.")
                         : Tongue.czech ? "\(count) \(count == 1 ? "pauza" : count < 5 ? "pauzy" : "pauz"), o \(gone.secs) kratší" : "\(count) pause\(count == 1 ? "" : "s"), \(gone.secs) shorter")
                        .font(.system(size: 12.5)).foregroundStyle(Ink.text)
                    Spacer(minLength: 0)
                }
                Dial(title: L("Shortest", "Nejkratší"), value: o.minSilence, range: 0.2...2, zero: 0.5, times: 1, unit: "s", digits: 1, live: { o.minSilence = $0 }, done: {})
                VStack(alignment: .leading, spacing: 2) {
                    Dial(title: L("Quieter than", "Tišší než"), value: clips.first.map { q.line($0, o) } ?? -40, range: -70 ... -10, times: 1, unit: "dB", live: { o.threshold = $0.rounded() }, done: {})
                    // (every clip has its own line then, between its noise and its voice)
                    Button(L("Auto, by the noise", "Auto podle šumu")) { o.threshold = o.threshold == nil ? (clips.first.map { q.line($0, o) } ?? -40).rounded() : nil }.buttonStyle(Plain(on: o.threshold == nil)).padding(.leading, 92).accessibilityAddTraits(o.threshold == nil ? .isSelected : [])
                        .help(L("Finds the line by itself, between the noise and the voice of every clip", "Najde hranici sama, mezi šumem a hlasem každého klipu"))
                }
                Dial(title: L("Before speech", "Před řečí"), value: o.before, range: 0...0.5, zero: 0.1, times: 1, unit: "s", digits: 2, live: { o.before = $0 }, done: {})
                Dial(title: L("After speech", "Za řečí"), value: o.after, range: 0...0.5, zero: 0.15, times: 1, unit: "s", digits: 2, live: { o.after = $0 }, done: {})
                Dial(title: L("Soft cuts", "Měkké střihy"), value: o.fade, range: 0...0.2, zero: 0.03, times: 1, unit: "s", digits: 2, live: { o.fade = $0 }, done: {})
                SwitchRow(title: L("Merge into a Stack", "Sloučit do skupiny"), on: together, note: loc("The pieces of each clip stay together as one")) { together = $0 }
                Button { s.cutQuiet(clips, o, in: part, stack: together) } label: { Text(L("Cut the pauses out", "Vystřihnout pauzy") + (part.map { Scope.part($0).ending } ?? "")).frame(maxWidth: .infinity) }.buttonStyle(Main()).disabled(count == 0 || !ready).padding(.top, 2)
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
    /// Clips of the first track with a sound of their own, for pauses out of the whole video or of the marked part.
    var talking: [Clip] {
        let some = part.map { p.things(in: $0) }
        return p.clips.filter { !$0.isGap && !$0.isOff && !$0.still && $0.gifLoop == nil && $0.volume > 0.001 && !p.locked.contains($0.id) && some?.contains($0.id) ?? true }
    }

    /// The pauses of a clip, in seconds from the start of its footage. In a part of the timeline only what lies inside.
    func pauses(of c: Clip, _ o: Silence.Settings, in r: ClosedRange<Double>?) -> [ClosedRange<Double>]? {
        guard let all = Quiet.shared.cuts(c, o), let r else { return Quiet.shared.cuts(c, o) }
        guard let start = p.clipStart(c.id), r.lowerBound < start + c.duration, r.upperBound > start else { return [] }
        let rt = c.retime, a = rt.source(atLocal: max(0, r.lowerBound - start)) - c.inPoint, b = rt.source(atLocal: min(c.duration, r.upperBound - start)) - c.inPoint
        guard b > a else { return [] }
        return all.flatMap { $0.within([a...b]) }.filter { $0.long >= 0.1 }
    }

    func cutQuiet(_ clips: [Clip], _ o: Silence.Settings, in r: ClosedRange<Double>? = nil, stack: Bool = false) {
        var plan: [UUID: [Clip]] = [:], count = 0, gone = 0.0, holes: [ClosedRange<Double>] = []
        for c in clips {
            guard let cuts = pauses(of: c, o, in: r), !cuts.isEmpty, let parts = Silence.pieces(c, cutting: cuts, fade: o.fade) else { continue }
            plan[c.id] = parts
            count += cuts.count
            let start = p.clipStart(c.id) ?? 0, rt = c.retime
            holes += cuts.map { start + rt.local(atSource: c.inPoint + $0.lowerBound)...start + rt.local(atSource: c.inPoint + $0.upperBound) }
            gone += c.duration - parts.reduce(0) { $0 + $1.duration }
        }
        guard !plan.isEmpty else { return }
        Silence.Settings.saved = o
        let left = range.flatMap { $0.without(holes) }, shut = p.locked
        guard shortening(to: left, {
            arrange(Tool.silence.name) { q in
                let was = q
                for k in q.captionTracks.indices { q.captionTracks[k].startAfter(holes) }
                for (id, parts) in plan { try q.fall(id, into: parts, stack: stack) }
                q.keepLooks(since: was, but: shut)
                q.musicToEnd(from: was, all: true)
            }
        }) else { return }
        let place = r.map { Scope.part($0).ending } ?? ""
        Desk.shared.say(Tongue.czech ? "Pauzy\(place) jsou vystřižené, video je o \(gone.secs) kratší." : "The pauses\(place) are cut out, the video is \(gone.secs) shorter.")
    }
}
