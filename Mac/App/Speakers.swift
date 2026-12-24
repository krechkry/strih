import SwiftUI
@testable import Bombocut

/// Who speaks, beside the text of what is said: voice 1, voice 2, or what the person calls them. Only when there are more
/// of them.
struct Speakers: Equatable {
    struct Start: Equatable { var word: Int, name: String, person: Int? }
    var cast = Cast()
    /// The words where somebody else starts to speak.
    var starts: [Start] = []
    /// Who is in this text, with how long.
    var here: [(person: Int, seconds: Double)] = []

    static func == (a: Self, b: Self) -> Bool { a.starts == b.starts && a.cast == b.cast }

    init() {}
    /// Words lie on the timeline, voices belong to footage.
    @MainActor init(_ words: [CaptionWord], _ p: Project, _ files: [Spoken]) {
        cast = Footage.cast(files)
        guard cast.isMore else { return }
        let keys = Dictionary(files.compactMap { f in Footage.key(f).map { (f.media, $0) } }, uniquingKeysWith: { a, _ in a })
        let known = words.map { w -> (from: Double, to: Double, who: FileVoices.Who) in (w.start, w.end, Self.who(w, p, keys, cast) ?? .unsure(nil)) }
        var time: [Int: Double] = [:]
        for r in cast.joined(FileVoices.runs(known)) {
            let first = r.words.lowerBound
            var person: Int?
            if case .one(let k) = r.who { person = k; time[k, default: 0] += words[r.words.upperBound - 1].end - words[first].start }
            starts.append(Start(word: first, name: cast.label(r.who, czech: Tongue.czech), person: person))
        }
        here = time.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        if !starts.contains(where: { $0.person != nil }) { starts = [] }
    }

    /// In a podcast where everybody has a microphone the microphones say it, no voices have to be told apart.
    init(_ words: [CaptionWord], _ p: Project, _ talk: RigTalk) {
        let spans = p.rigSpans, names = Dictionary(talk.voices.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        guard names.count > 1, !words.isEmpty else { return }
        var runs: [(who: String, words: ClosedRange<Int>)] = [], span = 0
        for (k, w) in words.enumerated() {
            let t = (w.start + w.end) / 2
            while span < spans.count - 1, spans[span].to <= t { span += 1 }
            guard span < spans.count, let who = talk.who(at: spans[span].clock + t - spans[span].from) else { continue }
            if let l = runs.last, l.who == who { runs[runs.count - 1].words = l.words.lowerBound...k } else { runs.append((who, k...k)) }
        }
        // (one word over somebody else's sentence is still in that sentence)
        for r in runs where r.words.count > 1 || words[r.words.upperBound].end - words[r.words.lowerBound].start > 0.6 {
            if starts.last?.name != names[r.who] { starts.append(Start(word: r.words.lowerBound, name: names[r.who] ?? r.who, person: nil)) }
        }
        if Set(starts.map(\.name)).count < 2 { starts = [] }
    }

    private static func who(_ w: CaptionWord, _ p: Project, _ keys: [String: String], _ cast: Cast) -> FileVoices.Who? {
        let t = (w.start + w.end) / 2, half = (w.end - w.start) / 2
        if let x = p.locate(t), let k = keys[x.media], let who = cast.who(k, x.src - half, x.src + half) { return who }
        // (the sound was recorded apart)
        for a in p.audio where t >= a.start && t < a.start + a.duration {
            let src = a.inPoint + (t - a.start) * a.speed
            if let k = keys[a.file], let who = cast.who(k, src - half, src + half) { return who }
        }
        return nil
    }
}

/// The text of what is said with who says it. The app asks here before it downloads what it needs for that.
struct SpokenText: View {
    let s: Session, text: Transcript
    var side: CGFloat = 14
    @ObservedObject private var model = VoicesModel.shared
    @State private var who = Speakers()
    @State private var naming: Int?
    @State private var name = ""
    @State private var later = UserDefaults.standard.bool(forKey: "macVoicesLater")
    @FocusState private var typing: Bool

    private struct Now: Equatable { var words: [CaptionWord], timing: Int, ready: Bool }

    var body: some View {
        var t = text
        t.voices = who.starts
        t.onVoice = { rename($0) }
        return VStack(alignment: .leading, spacing: 0) {
            top.padding(.horizontal, side)
            t
        }
        .task(id: Now(words: text.words, timing: s.p.timingKey.hashValue, ready: model.state == .ready)) { await follow() }
    }

    /// Voices come while the text is open, and Claude may name them.
    private func follow() async {
        var seen: [Date?]?
        if miked, let rig = s.p.rig {
            guard let t = try? await RigTalk.byMics(of: rig), !Task.isCancelled else { return }
            let new = Speakers(text.words, s.p, t)
            if new != who { who = new }
            return
        }
        while !Task.isCancelled {
            let files = Assistant.offered(s.doc), stamp = Footage.voicesStamp(files.compactMap { Footage.key($0) })
            if stamp != seen {
                seen = stamp
                let new = Speakers(text.words, s.p, files)
                if new != who { who = new }
            }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    @ViewBuilder private var top: some View {
        if who.here.count > 0, !who.starts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(who.here, id: \.person) { x in chip(x.person, x.seconds) } }
            }.padding(.vertical, 8)
            // (a vlog is one person talking, the offer would only take the room of the text)
        } else if who.cast.people.isEmpty, WordsJob.isReady, !s.p.isVlog {
            switch model.state {
            // (a podcast with a microphone for everybody knows it from them)
            case .missing where !later && !miked, .failed where !later && !miked: ask
            case .downloading(let f), .paused(let f): HStack(spacing: 8) { Text(L("Downloading", "Stahuju")).font(.small).foregroundStyle(Ink.soft); Bar(part: f) }.padding(.vertical, 10)
            case .ready where Ready.shared.works: Text(L("Finding out who speaks…", "Zjišťuju, kdo mluví…")).font(.small).foregroundStyle(Ink.soft).padding(.vertical, 10)
            default: EmptyView()
            }
        }
    }

    private var miked: Bool { Set((s.p.isRigged ? s.p.rig!.parts : []).filter { $0.isMic && $0.heard && $0.at != nil }.map(\.number)).count > 1 }

    private var ask: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.state == .failed ? L("The download didn't work. Are you on the internet?", "Stažení se nepovedlo. Jde ti internet?")
                 : L("Do more people speak here? The app can tell their voices apart. It needs one download, \(VoicesModel.size), then it works without the internet.",
                     "Mluví tu víc lidí? Appka umí jejich hlasy rozlišit. Potřebuje k tomu jedno stažení, \(VoicesModel.size), pak to jde i bez internetu."))
                .font(.system(size: 12)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Download (\(VoicesModel.size))", "Stáhnout (\(VoicesModel.size))")) { model.download() }.buttonStyle(Plain())
                Button(L("Not now", "Teď ne")) { later = true; UserDefaults.standard.set(true, forKey: "macVoicesLater") }.buttonStyle(Plain(bare: true)).help(L("You find it in Settings later", "Později to najdeš v Nastavení"))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Ink.raised)).padding(.vertical, 10)
    }

    @ViewBuilder private func chip(_ k: Int, _ seconds: Double) -> some View {
        let now = who.cast.label(.one(k), czech: Tongue.czech)
        if naming == k {
            TextField(now, text: $name).textFieldStyle(.plain).font(.system(size: 12, weight: .medium)).focused($typing).frame(width: 120)
                .padding(.horizontal, 8).frame(height: 24).background(RoundedRectangle(cornerRadius: 6).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.lime))
                .onSubmit { keep(k) }.onExitCommand { naming = nil }.onChange(of: typing) { _, on in if !on { keep(k) } }
        } else {
            Button { rename(k) } label: {
                HStack(spacing: 6) {
                    Text(now).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.text)
                    Text(seconds.clock).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
                }.padding(.horizontal, 8).frame(height: 24).background(RoundedRectangle(cornerRadius: 6).fill(Ink.raised)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(L("Click to name this voice. A question mark in the text: the app isn't sure who speaks.", "Kliknutím hlas pojmenuješ. Otazník v textu: appka si není jistá, kdo mluví."))
        }
    }

    private func rename(_ k: Int) {
        name = who.cast.people[k].name ?? ""
        naming = k
        DispatchQueue.main.async { typing = true }
    }
    private func keep(_ k: Int) {
        guard naming == k else { return }
        naming = nil
        let files = Assistant.offered(s.doc)
        do { try Footage.call(k, name, in: who.cast) } catch { Desk.shared.say(inWords(error), bad: true) }
        who = Speakers(text.words, s.p, files)
    }
}
