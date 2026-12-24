import AppKit
import AVFoundation
import SwiftUI
import Vision
@testable import Bombocut

/// A passage of an interview that becomes a video of its own.
struct Pick: Codable, Hashable, Identifiable {
    var id = UUID()
    /// Seconds on the timeline as it is now.
    var from: Double
    var to: Double
    /// The footage it is made of: when something is cut in the video, the mark stays on its words.
    var at: [Heard]?
    var name: String
    /// The project made from it.
    var made: UUID?
    /// The model that suggested it, until the person changes something on it.
    var by: String?
    var why: String?
    var length: Double { to - from }
}

extension Pick {
    /// Nobody has touched it since Claude suggested it.
    var isIdea: Bool { by != nil && made == nil }
}

/// An interview as text: a selected passage becomes a vertical video with captions.
struct TalkView: View {
    let s: Session
    @State private var find = ""
    @State private var finding = false
    @State private var style = Styles.last.id
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            top
            TroubleBar(s: s)
            HStack(spacing: 0) {
                left.frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.panel, ignoresSafeAreaEdges: [])
                Rectangle().fill(Ink.line).frame(width: 1)
                right.frame(width: 440).background(Ink.back, ignoresSafeAreaEdges: [])
            }
        }
        .background(Ink.panel, ignoresSafeAreaEdges: [])
        .overlay { if s.fullPicture { FullPicture(s: s) } }
    }

    private var top: some View {
        ZStack {
            DragStrip()
            HStack(spacing: 10) {
                Button { Desk.shared.goHome() } label: { Label(L("Projects", "Projekty"), systemImage: "chevron.left") }.buttonStyle(Plain(bare: true)).help(Act.projects.hint())
                Text(s.p.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer().allowsHitTesting(false)
                ClaudeButton(s: s)
                Button(s.p.isPodcast ? L("Back to the episode", "Zpět k dílu") : L("Cut it on the timeline", "Stříhat na timeline")) { Desk.shared.editInstead() }.buttonStyle(Plain()).help(s.p.isPodcast ? L("The whole podcast in the editor", "Celý podcast ve střižně") : L("The whole interview in the editor", "Celý rozhovor ve střižně"))
            }.padding(.leading, 86).padding(.trailing, 14)
        }.frame(height: 52).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    // MARK: The text

    @ViewBuilder private var left: some View {
        let words = s.spokenWords
        if words.isEmpty || s.words.state != .none {
            VStack {
                Spacer()
                Group {
                    switch s.words.state {
                    case .asks: ModelAsk(s: s)
                    case .runs(let what, let part):
                        VStack(alignment: .leading, spacing: 12) {
                            Text(what).font(.system(size: 20, weight: .semibold))
                            Bar(part: part)
                            Text(L("An hour of talking takes a few minutes. Then you pick by reading.", "Hodina povídání trvá pár minut. Pak už vybíráš čtením.")).font(.body13).foregroundStyle(Ink.soft)
                            Button(L("Stop", "Zastavit")) { s.words.cancel() }.buttonStyle(Plain())
                        }
                    default:
                        VStack(alignment: .leading, spacing: 14) {
                            if case .failed(let why) = s.words.state { Label(why, systemImage: "exclamationmark.triangle.fill").font(.body13).foregroundStyle(Ink.warn) }
                            Text(L("First, the interview gets transcribed", "Nejdřív se rozhovor přepíše")).font(.system(size: 20, weight: .semibold))
                            LanguageRow(s: s)
                            Button(L("Transcribe", "Přepsat")) { s.words.begin(s) }.buttonStyle(Main(big: true))
                        }
                    }
                }.frame(width: 420)
                Spacer()
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Mark what should be a clip", "Označ, co má být klip")).font(.system(size: 24, weight: .bold))
                        Text(L("Drag over the text. Every marked part becomes a vertical video with captions.", "Táhni myší přes text. Z každého označení bude samostatné video na výšku s titulky.")).font(.body13).foregroundStyle(Ink.soft)
                    }
                    Spacer()
                    if finding {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint)
                            TextField(L("Find", "Hledat"), text: $find).textFieldStyle(.plain).focused($typing).frame(width: 150).onExitCommand { finding = false; find = "" }
                            Button { finding = false; find = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Ink.faint).accessibilityLabel(L("Close", "Zavřít"))
                        }.font(.body13).padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
                    } else { Button { finding = true; typing = true } label: { Label(L("Find in the text", "Hledat v přepisu"), systemImage: "magnifyingglass") }.buttonStyle(Plain()) }
                }.padding(.horizontal, 40).padding(.top, 28).padding(.bottom, 14)
                SpokenText(s: s, text: Transcript(words: words, stage: s.stage, size: 17, marks: marks(words), find: find, marksOnSelect: true, onSelect: { if let r = $0 { s.pick(words, r) } }))
                    .frame(maxWidth: 860, alignment: .leading).padding(.leading, 26)
            }
        }
    }
    private func marks(_ w: [CaptionWord]) -> [ClosedRange<Int>] {
        s.picks.compactMap { k in
            let some = w.indices.filter { let m = (w[$0].start + w[$0].end) / 2; return m > k.from && m < k.to }
            guard let a = some.first, let b = some.last else { return nil }
            return a...b
        }
    }

    // MARK: The clips

    private var right: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                Picture(s: s).frame(height: 252).overlay { Crop(s: s) }
                PlayBar(s: s)
            }.overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            HStack(spacing: 6) {
                Text(L("Clips", "Klipy")).font(.system(size: 17, weight: .bold))
                Text("\(s.picks.count)").font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.faint)
                Spacer()
                if s.picks.contains(where: \.isIdea) { Button(L("Drop the suggested", "Zahodit návrhy")) { s.dropIdeas() }.buttonStyle(Plain(bare: true)).help(L("What you marked or changed stays", "Co máš označené nebo upravené, zůstane")) }
            }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 10)
            if s.picks.isEmpty {
                Text(L("Nothing marked yet. Good clips have one thought and 15 to 60 seconds.", "Zatím nic označeného. Dobrý klip má jednu myšlenku a 15 až 60 sekund.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18)
                if ClaudeLink.shared.isKnown, s.claudeMay, !s.spokenWords.isEmpty {
                    Button { ClaudeLink.shared.hand(L("Read the whole interview and suggest clips from it, mark them in the text.", "Přečti celý rozhovor a navrhni z něj klipy, označ je v textu."), s.p.name) } label: { Label(L("Let Claude suggest some", "Ať je navrhne Claude"), systemImage: "sparkles") }
                        .buttonStyle(Plain()).help(L("Copies the request and opens Claude", "Zkopíruje prosbu a otevře Claude")).padding(.horizontal, 18).padding(.top, 12)
                }
                Spacer()
            } else {
                ScrollView { LazyVStack(spacing: 10) { ForEach(s.picks) { PickCard(s: s, k: $0) } }.padding(.horizontal, 18).padding(.bottom, 12) }
            }
            if !s.aside.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text(L("Cut out of the video: ", "Vystřižené z videa: ") + s.aside.map(\.name).joined(separator: ", ") + L(". Marked again when the words come back.", ". Až se slova vrátí, označí se znovu."))
                        .font(.small).foregroundStyle(Ink.soft).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { s.dropAside() } label: { Image(systemName: "xmark").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).help(L("Forget them", "Zapomenout")).accessibilityLabel(L("Forget the marks cut out", "Zapomenout vystřižená označení"))
                }.padding(.horizontal, 18).padding(.vertical, 10)
            }
            VStack(spacing: 10) {
                HStack {
                    Text(L("Caption style", "Styl titulků")).font(.body13).foregroundStyle(Ink.soft)
                    Spacer()
                    Menu {
                        ForEach(Styles.shared.all) { t in Button(t.name) { style = t.id; Styles.use(t) } }
                    } label: { Pull(text: Styles.shared.named(style)?.name ?? "Clean") }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
                }
                let n = s.picks.filter { $0.made == nil }.count
                Button(n == 0 ? L("Make vertical videos", "Vytvořit videa na výšku") : L("Make \(Tongue.count(n, ("vertical video", "vertical videos"), ("", "", "")))", "Vytvořit \(Tongue.count(n, ("", ""), ("video", "videa", "videí"))) na výšku")) {
                    if let t = Styles.shared.named(style) { s.makePicks(t) }
                }.buttonStyle(Main(big: true, wide: true)).disabled(n == 0 || s.making)
                Text(s.p.isPodcast ? L("You'll find them in Projects, the podcast stays whole.", "Najdeš je v Projektech, podcast zůstane celý.") : L("You'll find them in Projects, the interview stays whole.", "Najdeš je v Projektech, rozhovor zůstane celý.")).font(.small).foregroundStyle(Ink.soft)
            }.padding(18).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
    }
}

/// What a vertical video keeps of the wide picture, while the playhead is in a marked clip.
private struct Crop: View {
    let s: Session
    @State private var middles: [String: Double] = [:]
    private var here: Pick? { let t = s.stage.time; return s.picks.first { t >= $0.from - 0.05 && t <= $0.to } }
    private func key(_ k: Pick) -> String { String(format: "%.1f %.1f", k.from, k.to) }
    var body: some View {
        let k = s.p.canvas.aspect > 0.6 ? here : nil
        GeometryReader { g in
            if let k {
                let r = Picture.place(s.p, in: g.size), w = r.height * 9 / 16
                let x = r.minX + min(max(0, (middles[key(k)] ?? 0.5) * r.width - w / 2), r.width - w), keep = CGRect(x: x, y: r.minY, width: w, height: r.height)
                Path { $0.addRect(r); $0.addRect(keep) }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                Rectangle().stroke(Ink.lime, lineWidth: 1.5).frame(width: w, height: r.height).offset(x: x, y: r.minY)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: k.map(key)) {
            guard let k, middles[key(k)] == nil, let (c, start) = s.p.clip(at: k.from + 0.01), !c.isGap else { return }
            let from = c.retime.source(atLocal: k.from - start), to = c.retime.source(atLocal: min(c.duration, k.to - start))
            if let m = await Face.middle(Paths.mediaURL(c.mediaFile), from: from, to: to) { middles[key(k)] = m }
        }
    }
}

private struct PickCard: View {
    let s: Session, k: Pick
    @State private var name = ""
    @FocusState private var typing: Bool
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).focused($typing)
                    .onSubmit { typing = false }.onChange(of: typing) { _, on in if !on { s.update(k.id) { if !name.trimmingCharacters(in: .whitespaces).isEmpty, $0.name != name { $0.name = name; $0.by = nil } } } }
                    .accessibilityLabel(L("Name of the clip", "Jméno klipu"))
                Button { s.stage.play(from: k.from, to: k.to) } label: { Image(systemName: "play.fill").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).help(L("Play the clip", "Přehrát klip")).accessibilityLabel(L("Play the clip", "Přehrát klip"))
                Button { s.drop(k.id) } label: { Image(systemName: "xmark").font(.system(size: 11)) }.buttonStyle(Plain(bare: true)).help(L("Not this one", "Tenhle ne")).accessibilityLabel(L("Remove the clip", "Zrušit klip"))
            }
            if let w = k.why { Text(w).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
            PickWave(s: s, k: k)
            HStack {
                Text("\(k.from.clock) \(L("to", "až")) \(k.to.clock), \(k.length.secs)").font(.small.monospacedDigit()).foregroundStyle(k.length > 90 ? Ink.warn : Ink.soft)
                if k.length > 90 { Text(L("long for a reel", "na reelsko dlouhé")).font(.small).foregroundStyle(Ink.warn) }
                Spacer()
                if k.isIdea { Label(L("Suggested by Claude", "Navrhl Claude"), systemImage: "sparkles").font(.small).foregroundStyle(Ink.soft) }
                if let m = k.made { Button(L("Open", "Otevřít")) { Desk.shared.swap(to: m) }.buttonStyle(Plain(bare: true)); Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.pick) }
            }
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 11).fill(Ink.panel)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Ink.line))
        .onAppear { name = k.name }.onChange(of: k.name) { _, n in if !typing { name = n } }
    }
}

/// The sound around a clip, its edges can be dragged.
private struct PickWave: View {
    let s: Session, k: Pick
    @State private var held: (leading: Bool, value: Double, span: ClosedRange<Double>)?
    @ObservedObject private var waves = WaveformCache.shared

    var body: some View {
        let around = held?.span ?? max(0, k.from - max(2, k.length * 0.2))...min(s.p.duration, k.to + max(2, k.length * 0.2))
        let from = held?.leading == true ? held!.value : k.from, to = held?.leading == false ? held!.value : k.to
        GeometryReader { g in
            let w = g.size.width, all = max(0.1, around.upperBound - around.lowerBound)
            let x = { (t: Double) in CGFloat((t - around.lowerBound) / all) * w }
            ZStack(alignment: .topLeading) {
                SwiftUI.Canvas { c, size in
                    var at: CGFloat = 0
                    while at < size.width {
                        let t = around.lowerBound + Double(at / size.width) * all, h = max(2, CGFloat(s.p.loud(at: t, step: all / Double(size.width) * 3)) * (size.height - 8))
                        c.fill(Path(CGRect(x: at, y: (size.height - h) / 2, width: 2, height: h)), with: .color(t >= from && t <= to ? Ink.text.opacity(0.75) : Ink.faint.opacity(0.6)))
                        at += 3.5
                    }
                }
                RoundedRectangle(cornerRadius: 5).stroke(Ink.pick, lineWidth: 2).frame(width: max(4, x(to) - x(from)), height: g.size.height).offset(x: x(from)).allowsHitTesting(false)
                handle(true, x(from), g.size.height, around, w)
                handle(false, x(to), g.size.height, around, w)
                Playhead(s: s, x: x, span: around).frame(height: g.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave")).onChanged { d in
                let t = around.lowerBound + Double(d.location.x / w) * all
                s.stage.pause()
                s.stage.seek(around.clamp(t))
            }, including: held == nil ? .all : .subviews)
            .coordinateSpace(.named("wave"))
        }
        .frame(height: 44).background(RoundedRectangle(cornerRadius: 5).fill(Ink.back))
    }
    private func handle(_ leading: Bool, _ x: CGFloat, _ h: CGFloat, _ span: ClosedRange<Double>, _ w: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Ink.pick).frame(width: 7, height: h).frame(width: 17).contentShape(Rectangle())
            .offset(x: x - 8.5)
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave")).onChanged { d in
                let area = held?.span ?? span, all = area.upperBound - area.lowerBound
                var t = area.lowerBound + Double(min(max(0, d.location.x), w) / w) * all
                // it catches the edges of words
                if let near = s.spokenWords.map({ leading ? max(0, $0.start - 0.08) : $0.end + 0.12 }).min(by: { abs($0 - t) < abs($1 - t) }), abs(near - t) / all * w < 5 { t = near }
                t = leading ? min(t, k.to - 1) : max(t, k.from + 1)
                held = (leading, area.clamp(t), area)
                s.stage.pause()
                s.stage.seek(leading ? t : max(0, t - 0.04))
            }.onEnded { _ in
                if let q = held { s.update(k.id) { if q.leading { $0.from = q.value } else { $0.to = q.value }; $0.made = nil; $0.by = nil } }
                held = nil
            })
            .accessibilityElement().accessibilityLabel(leading ? L("Start of the clip", "Začátek klipu") : L("End of the clip", "Konec klipu"))
    }
}

private struct Playhead: View {
    let s: Session, x: (Double) -> CGFloat, span: ClosedRange<Double>
    var body: some View { if span.contains(s.stage.time) { Rectangle().fill(Ink.text).frame(width: 1.5).offset(x: x(s.stage.time)).allowsHitTesting(false) } }
}

extension Project {
    /// How loud the video is at a moment (0 to 1).
    @MainActor
    func loud(at t: Double, step: Double) -> Double {
        guard let (c, start) = clip(at: t), !c.isGap, let peaks = WaveformCache.shared.peaks(c.mediaFile), !peaks.isEmpty else { return 0 }
        let a = Int(c.retime.source(atLocal: t - start) * WaveformCache.rate), b = max(a + 1, a + Int(step * WaveformCache.rate))
        guard peaks.indices.contains(a) else { return 0 }
        return Double(peaks[a..<min(b, peaks.count)].max() ?? 0)
    }
}

extension Session {
    func pick(_ w: [CaptionWord], _ r: ClosedRange<Int>) {
        let span = Self.stretch(w, r, end: p.duration)
        // over another one: they become one
        let touch = picks.filter { $0.from < span.upperBound - 0.05 && $0.to > span.lowerBound + 0.05 }
        let from = min(span.lowerBound, touch.map(\.from).min() ?? .infinity), to = max(span.upperBound, touch.map(\.to).max() ?? 0)
        picks.removeAll { touch.contains($0) }
        let words = w.filter { $0.start >= from - 0.01 && $0.end <= to + 0.01 }
        let some = words.prefix(5).map(\.text).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-"))
        picks.append(Pick(from: from, to: to, at: Heard.under(from...to, p), name: touch.first?.name ?? some.prefix(1).uppercased() + some.dropFirst()))
        picks.sort { $0.from < $1.from }
        keepShots()
        stage.pause()
        stage.seek(from)
    }
    func update(_ id: UUID, _ change: (inout Pick) -> Void) {
        guard let k = picks.firstIndex(where: { $0.id == id }) else { return }
        let was = picks[k]
        change(&picks[k])
        if picks[k].from != was.from || picks[k].to != was.to { picks[k].at = Heard.under(min(picks[k].from, picks[k].to)...max(picks[k].from, picks[k].to), p) }
        keepShots()
    }
    func drop(_ id: UUID) { picks.removeAll { $0.id == id }; keepShots() }
    func dropIdeas() { picks.removeAll(where: \.isIdea); aside.removeAll(where: \.isIdea); keepShots() }

    /// The timeline has changed: every mark goes where its words are now. One whose words are all cut out waits aside, a step
    /// back brings it back.
    func movePicks() {
        guard !picks.isEmpty || !aside.isEmpty else { return }
        placePicks()
        keepShots()
    }
    func placePicks() {
        let all = picks + aside, now = doc.project
        (picks, aside) = ([], [])
        for var k in all {
            guard let at = k.at else { picks.append(k); continue }
            guard let r = Heard.place(at, now, off: true), r.upperBound - r.lowerBound > 0.3 else { aside.append(k); continue }
            (k.from, k.to) = (r.lowerBound, r.upperBound)
            picks.append(k)
        }
        picks.sort { $0.from < $1.from }
    }
    func dropAside() { aside = []; keepShots() }

    /// What Claude suggested since the last time. Where the person has a mark already, theirs stays.
    func takeIdeas() {
        let list = ClipIdea.take(id, store), w = spokenWords
        guard !list.isEmpty else { return }
        var n = 0
        for i in list {
            // (cut out of the video before the window got to it)
            guard var r = Heard.place([i.at], doc.project) else { aside.append(Pick(from: 0, to: 0, at: [i.at], name: i.name, by: i.who, why: i.why)); continue }
            let some = w.indices.filter { let m = (w[$0].start + w[$0].end) / 2; return m > r.lowerBound && m < r.upperBound }
            if let a = some.first, let b = some.last { r = Self.stretch(w, a...b, end: p.duration) }
            let same = picks.filter { min($0.to, r.upperBound) - max($0.from, r.lowerBound) > 0.5 * min($0.length, r.upperBound - r.lowerBound) }
            guard same.allSatisfy({ $0.isIdea && $0.by == i.who }) else { continue }
            picks.removeAll { same.contains($0) }
            picks.append(Pick(from: r.lowerBound, to: r.upperBound, at: Heard.under(r, doc.project), name: i.name, by: i.who, why: i.why))
            n += 1
        }
        picks.sort { $0.from < $1.from }
        keepShots()
        guard n > 0 else { return }
        let some = Tongue.count(n, ("clip", "clips"), ("klip", "klipy", "klipů"))
        Desk.shared.say(talk ? L("Claude suggested \(some), marked in the text.", "Claude navrhl \(some). V textu \(n == 1 ? "je označený" : "jsou označené").")
                        : L("Claude suggested \(some) from the interview. The Claude button shows them.", "Claude navrhl \(some) z rozhovoru. \(n == 1 ? "Najdeš ho" : "Najdeš je") pod tlačítkem Claude."))
    }

    /// A project of its own from every picked passage: vertical, the speaker in the middle, captions on.
    func makePicks(_ t: CaptionTemplate) {
        guard !making else { return }
        making = true
        stage.pause()
        let was = p, todo = picks.filter { $0.made == nil }
        Task {
            var made: [UUID: UUID] = [:]
            for k in todo {
                var q = was
                q.id = UUID()
                q.name = k.name
                q.created = Date()
                q.modified = Date()
                do {
                    try q.edit(settled: was.isRigged) { p in
                        p.canvas = Canvas(ratioW: 9, ratioH: 16)
                        if p.isRigged { p.leaveRig(only: k.from...k.to); p.flattenRig() } else { p.leave(only: k.from...k.to) }
                    }
                    q.rig = nil   // a short clip is no podcast any more
                    try q.edit(still: true) { p in
                        for i in p.captionTracks.indices { p.captionTracks[i].disabled = nil; p.captionTracks[i].dress(t, tall: true) }
                    }
                    for i in q.clips.indices where !q.clips[i].isGap { q.clips[i] = await Face.centered(q.clips[i], canvas: q.canvas.aspect) }
                    try store.add(ProjectDoc(q))
                    ShotList(shots: shots.filter { q.mediaFiles.contains($0.file) }).save(q.id)
                    made[k.id] = q.id
                } catch { Desk.shared.say(inWords(error), bad: true) }
            }
            for (k, id) in made { update(k) { $0.made = id } }
            making = false
            guard !made.isEmpty else { return }
            if made.count == 1, let id = made.values.first { Desk.shared.swap(to: id) } else { Desk.shared.goHome() }
            let en = Tongue.count(made.count, ("video", "videos"), ("", "", "")), cs = Tongue.count(made.count, ("", ""), ("video", "videa", "videí"))
            Desk.shared.say(was.isPodcast ? L("Done: \(en). The podcast stays as it was.", "Hotovo: \(cs). Podcast zůstal, jak byl.") : L("Done: \(en). The interview stays as it was.", "Hotovo: \(cs). Rozhovor zůstal, jak byl."))
        }
    }
}

/// Where a person is in the picture, so a wide shot can be cropped to a tall one.
enum Face {
    /// 0 left, 1 right: the middle of the biggest face, over a few frames. Nil: nobody there.
    nonisolated static func middle(_ file: URL, from: Double, to: Double) async -> Double? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 960, height: 960)
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (CMTime(seconds: 0.5, preferredTimescale: 600), CMTime(seconds: 0.5, preferredTimescale: 600))
        var xs: [Double] = []
        for k in 0..<5 {
            guard let i = try? await g.image(at: CMTime(seconds: from + (to - from) * (Double(k) + 0.5) / 5, preferredTimescale: 600)).image else { continue }
            let r = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: i).perform([r])
            if let f = r.results?.filter({ $0.confidence > 0.5 }).max(by: { $0.boundingBox.width < $1.boundingBox.width }) { xs.append(f.boundingBox.midX) }
        }
        return xs.isEmpty ? nil : xs.sorted()[xs.count / 2]
    }
    static func centered(_ c: Clip, canvas: Double) async -> Clip {
        guard c.transform.isIdentity, c.keyframes.isEmpty, let a = c.aspect, a > canvas * 1.05 else { return c }
        var n = c
        n.fill = true
        let wide = Double(n.baseFraction(canvasAspect: canvas).width)
        guard let x = await middle(Paths.mediaURL(c.mediaFile), from: c.inPoint, to: c.outPoint) else { return n }
        // never past the edge of the picture
        let most = (wide - 1) / 2
        n.transform.x = min(most, max(-most, (0.5 - x) * wide))
        return n
    }
}
