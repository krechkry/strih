import SwiftUI
@testable import Bombocut

/// What a podcast or a vlog needs, one thing after another. Nothing happens by itself: every step says what it would do
/// and waits for a click, and one step back takes it back. What is done has a tick.
struct GuidePanel: View {
    let s: Session
    @State private var films: [Vlog.Film] = []

    var body: some View {
        Rows {
            if s.p.isPodcast {
                let more = (s.p.rig?.cameras.count ?? 0) > 1 ? 1 : 0
                CamerasStep(s: s, n: 1)
                // (there is nothing to cut until they lie on each other)
                if !s.waitsForCameras {
                    TalkStep(s: s, n: 2)
                    CleanStep(s: s, n: 3)
                    if more == 1 { SwitchStep(s: s, n: 4) }
                    LevelStep(s: s, n: 4 + more, target: .podcast)
                    ChaptersStep(s: s, n: 5 + more)
                    ClipsStep(s: s, n: 6 + more)
                }
            } else {
                BoneStep(s: s, n: 1, films: films)
                // (nobody says anything in it: what is about the talk would only wait for nothing)
                let mute = s.captions == nil && !films.isEmpty && !films.contains(where: Vlog.talks) && s.isListenedTo
                if !mute {
                    CleanStep(s: s, n: 2)
                    CoverStep(s: s, n: 3, films: films)
                }
                LevelStep(s: s, n: mute ? 2 : 4, target: .youtube)
                if !mute { ShowWordsStep(s: s, n: 5) }
            }
        }
        .task(id: key) { if s.p.isVlog { films = s.films() } }
    }
    /// The footage is read again when some more of it is known.
    private var key: String { "\(Ready.shared.done) \(s.shots.count) \(s.doc.rev)" }
}

/// One step: a number or a tick, what it is, what it does.
struct GuideStep<Content: View>: View {
    let n: Int, title: String
    var done = false
    var note: String?
    @ViewBuilder let content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle().fill(done ? Ink.lime : Ink.raised)
                if done { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Ink.onLime) } else { Text("\(n)").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.text) }
            }.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).frame(minHeight: 22)
                    if let note { Text(note).font(.system(size: 12)).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true) }
                }
                content
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        .accessibilityElement(children: .contain).accessibilityLabel(title + (done ? L(", done", ", hotovo") : ""))
    }
}

// MARK: What is said

/// The transcript of a podcast, and the way to cutting by it.
private struct TalkStep: View {
    let s: Session, n: Int
    var body: some View {
        let c = s.captions, count = c.map { $0.words.isEmpty ? $0.cues.reduce(0) { $0 + $1.words.count } : $0.words.count } ?? 0
        GuideStep(n: n, title: L("Cut by reading", "Stříhej čtením"), done: count > 0,
                  note: count > 0 ? L("Here is everything that was said. What you delete in the text leaves the video.", "Tady je všechno, co padlo. Co v textu smažeš, zmizí i z videa.") : nil) {
            switch s.words.state {
            case .asks: ModelAsk(s: s).padding(-16)
            case .runs(let what, let part):
                Text(what).font(.body13).foregroundStyle(Ink.text)
                Bar(part: part)
                Button(L("Stop", "Zastavit")) { s.words.cancel() }.buttonStyle(Plain())
            case .failed(let why):
                Text(why).font(.body13).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true)
                LanguageRow(s: s)
                Button(L("Try again", "Zkusit znovu")) { s.words.begin(s) }.buttonStyle(Main())
            case .none:
                if count == 0 {
                    LanguageRow(s: s)
                    Button(L("Write down what is said", "Přepsat, co se říká")) { s.words.begin(s) }.buttonStyle(Main())
                } else {
                    HStack(spacing: 10) {
                        Button(L("Read and cut", "Číst a stříhat")) { s.readAndCut() }.buttonStyle(Main())
                        Text(Tongue.count(count, ("word", "words"), ("slovo", "slova", "slov"))).font(.small).foregroundStyle(Ink.soft)
                    }
                }
            }
        }
    }
}

/// The talk of a vlog as what holds it together.
private struct BoneStep: View {
    let s: Session, n: Int, films: [Vlog.Film]
    @ObservedObject private var speech = SpeechModels.shared
    var body: some View {
        let ready = Ready.shared, files = Preparing.files(s.shots.filter { $0.kind == .video })
        let deaf = files.filter { !Ready.isHeard($0) && ready.trouble[$0.media] == nil }.count
        let mute = !speech.isReady(.parakeet) && files.contains(where: Footage.isMute)
        let talks = Set(films.filter(Vlog.talks).map(\.media)), extra = s.p.clips.filter { !$0.isGap && !talks.contains($0.mediaFile) }.count
        let built = !talks.isEmpty && (extra == 0 || s.captions != nil) && !s.p.clips.isEmpty
        let late = built && s.captions != nil ? s.p.wordless(s.spokenWords) { m in films.first { $0.media == m } }.filter(\.untold).map(\.id) : []
        GuideStep(n: n, title: L("What you say", "Co říkáš"), done: built && late.isEmpty && deaf == 0,
                  note: !built ? nil : (extra == 0 ? L("Only the talk is on the timeline.", "Na timeline je jen řeč.") + " " : "") + L("What you delete in the text leaves the video.", "Co v textu smažeš, zmizí i z videa.")) {
            if mute {
                Text(L("Somebody speaks in the footage. Your Mac needs speech recognition to write it down, 650 MB, only once.", "V záběrech někdo mluví. Aby to tvůj Mac přepsal, potřebuje rozpoznávání řeči, 650 MB, jen jednou."))
                    .font(.system(size: 12.5)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                if case .downloading(let d) = speech.state(.parakeet) { Bar(part: d) } else { Button(L("Download", "Stáhnout")) { speech.startDownload(.parakeet) }.buttonStyle(Main()) }
            } else if deaf > 0 {
                Text(L("Listening to footage, \(files.count - deaf) of \(files.count)", "Poslouchám záběry, \(files.count - deaf) z \(files.count)")).font(.body13).foregroundStyle(Ink.text).monospacedDigit()
                Bar(part: Double(files.count - deaf) / Double(max(1, files.count)))
                if s.waitsForTalk {
                    HStack {
                        Text(L("Then only the talk stays on the timeline.", "Pak na timeline nechám jen řeč.")).font(.small).foregroundStyle(Ink.soft)
                        Spacer(minLength: 0)
                        Button(L("Don't", "Nechat vše")) { s.waitsForTalk = false }.buttonStyle(Plain())
                    }
                }
            } else if talks.isEmpty {
                Text(L("I can't hear anyone tell anything in this footage. You can put it together by hand.", "V těchhle záběrech neslyším nikoho nic vyprávět. Můžeš to poskládat ručně.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            } else if built {
                if !late.isEmpty {
                    Text(L("Somebody talks in \(late.count == 1 ? "a clip that isn't" : "\(late.count) clips that aren't") in the text yet.",
                           late.count == 1 ? "Přibyl klip, ve kterém se mluví, a v textu ještě není." : "Přibyly klipy, ve kterých se mluví (\(late.count)), a v textu ještě nejsou."))
                        .font(.system(size: 12.5)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                    Button(L("Add to the text", "Dopsat do textu")) { s.tell(Set(late)) }.buttonStyle(Main())
                    Button(L("Read and cut", "Číst a stříhat")) { s.readAndCut() }.buttonStyle(Plain())
                } else {
                    Button(L("Read and cut", "Číst a stříhat")) { s.readAndCut() }.buttonStyle(Main()).disabled(s.captions == nil)
                }
            } else {
                Text(L("Somebody talks in \(talks.count) of \(Tongue.count(s.shots.filter { $0.kind != .sound }.count, ("shot", "shots"), ("", "", ""))).",
                       "Mluví se v \(talks.count) z \(s.shots.filter { $0.kind != .sound }.count) záběrů.")).font(.body13).foregroundStyle(Ink.text)
                if s.part != nil { AllOfIt() }
                Button(L("Keep only the talk", "Nechat jen řeč")) { s.keepTalk(films) }.buttonStyle(Main())
                Text(L("The other shots wait in Footage and I offer them in step 3.", "Ostatní záběry počkají v Záběrech a nabídnu je v kroku 3.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Cleaning

/// Pauses, "um" and repeated sentences, counted first. One button takes out what is ticked.
struct CleanStep: View {
    let s: Session, n: Int
    @State private var found: Cleaning?
    @State private var use = (pauses: true, fillers: true, again: true)
    @State private var keep: Set<Double> = []
    private struct Key: Equatable { var rev: Int, words: Int, pause: Double }
    var body: some View {
        let w = s.captions == nil ? 0 : s.p.captionTracks.reduce(0) { $0 + $1.words.count + $1.cues.count }
        let pause = s.longPause, x = s.talkScope, c = (found ?? Cleaning()).inside(x == .all ? nil : s.p.stretches(x)), goes = c.all(pauses: use.pauses, fillers: use.fillers, again: use.again, except: keep)
        let nothing = c.pauses.isEmpty && c.fillers.isEmpty && c.again.isEmpty
        // (one clip is picked by the way: that the rest still waits has to be said)
        let rest = nothing && x != .all ? found?.all(pauses: use.pauses, fillers: use.fillers, again: use.again, except: keep) ?? [] : []
        GuideStep(n: n, title: L("Clean up the talk", "Vyčisti řeč"), done: found.map { $0.pauses.isEmpty && $0.fillers.isEmpty && ($0.again.isEmpty || !use.again) } ?? false,
                  note: w == 0 ? L("Once what is said is written down, I count the pauses and the ums.", "Až bude přepis, spočítám pauzy a ehm.") : nil) {
            if w > 0 {
                if found == nil { ProgressView().controlSize(.small) } else {
                    VStack(alignment: .leading, spacing: 8) {
                        if let told = x.told { Text(told).font(.small).foregroundStyle(Ink.pick) }
                        if nothing { Text(L("There is nothing to clean", "Není co čistit") + (x == .all ? "." : L(" here.", " tady."))).font(.body13).foregroundStyle(Ink.soft) }
                        if !rest.isEmpty {
                            let more = Cleaning.length(rest).secs
                            Text(L("In the rest of the video there is \(more) to go.", "Ve zbytku videa může pryč ještě \(more).")).font(.small).foregroundStyle(Ink.soft)
                            Button(L("Look at the whole video", "Vzít celé video")) { s.picked = []; s.range = nil }.buttonStyle(Plain())
                        }
                        if !c.pauses.isEmpty {
                            Tick(title: count(c.pauses.count, L("Pauses", "Pauzy")), on: Binding { use.pauses } set: { use.pauses = $0 }, note: c.pauses.isEmpty ? nil : L("\(Cleaning.length(c.pauses).secs) of silence", "\(Cleaning.length(c.pauses).secs) ticha"))
                        }
                        Dial(title: c.pauses.isEmpty ? L("Pauses over", "Pauzy nad") : L("Longer than", "Delší než"), value: pause, range: 0.4...3, zero: 1, times: 1, unit: "s", digits: 1, live: { s.longPause = ($0 * 10).rounded() / 10 }, done: {})
                        if !c.fillers.isEmpty { Tick(title: count(c.fillers.count, L("Um and the like", "Ehm a podobné")), on: Binding { use.fillers } set: { use.fillers = $0 }) }
                        if !c.again.isEmpty {
                            Tick(title: count(c.again.count, L("Said more than once", "Řečeno víckrát")), on: Binding { use.again } set: { use.again = $0 }, note: L("The last whole try stays", "Zůstane poslední celý pokus"))
                            if use.again { ForEach(c.again.prefix(30)) { a in Again(s: s, a: a, on: !keep.contains(a.id)) { keep.formSymmetricDifference([a.id]) } } }
                        }
                        if !goes.isEmpty || !c.pauses.isEmpty || !c.fillers.isEmpty {
                            // (said where, there is no room for how much on the button)
                            let less = Cleaning.length(goes).secs, some = x.told != nil
                            if some, !goes.isEmpty { Text(L("The video will be \(less) shorter.", "Video bude o \(less) kratší.")).font(.small).foregroundStyle(Ink.soft) }
                            Button(goes.isEmpty || some ? L("Clean up", "Vyčistit") + x.ending : L("Clean up, \(less) shorter", "Vyčistit, o \(less) kratší")) { s.clean(goes) }
                                .buttonStyle(Main()).disabled(goes.isEmpty)
                        }
                    }
                }
            }
        }
        .task(id: Key(rev: s.doc.rev, words: w, pause: pause)) {
            guard w > 0 else { found = nil; return }
            // (a slider that is held asks many times a second)
            if found != nil { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let words = s.spokenWords, end = s.p.duration, pause = s.longPause, cuts = s.p.clipStarts, shots = s.p.wordless(words, film: s.film).map(\.at)
            let new = await Task.detached(priority: .userInitiated) { Cleaning.find(words, end: end, cuts: cuts, shots: shots, pause: pause) }.value
            guard !Task.isCancelled else { return }
            // in a conversation the same words are often an answer: there the person ticks them
            if found == nil, s.p.isPodcast { use.again = false }
            found = new
        }
    }
    private func count(_ n: Int, _ name: String) -> String { "\(name) (\(n))" }

    private struct Again: View {
        let s: Session, a: Cleaning.Again, on: Bool
        let flip: () -> Void
        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                Button(action: flip) {
                    Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 13)).foregroundStyle(on ? Ink.pick : Ink.faint)
                }.buttonStyle(.plain).accessibilityLabel(on ? L("Leave all tries", "Nechat všechny pokusy") : L("Keep one try", "Nechat jeden pokus"))
                Button { s.stage.pause(); s.stage.seek(max(0, (a.goes.map(\.lowerBound).min() ?? a.stays.lowerBound))) } label: {
                    Text("\(a.goes.count + 1)×  \(a.text)").font(.system(size: 12)).foregroundStyle(on ? Ink.text : Ink.faint).lineLimit(2).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).help(L("Go there", "Skočit tam"))
            }.padding(.leading, 24)
        }
    }
}

// MARK: Shots over the talk

private struct CoverStep: View {
    let s: Session, n: Int, films: [Vlog.Film]
    @State private var offers: [Vlog.Offer] = []
    private struct Key: Equatable { var rev: Int, films: [Vlog.Film] }
    var body: some View {
        let over = s.p.overlays.filter { $0.kind.isVideo }.count, left = Vlog.free(films, in: s.p).count - offers.count
        let r = s.part, offers = offers.filter { o in r.map { Project.lies(o.at, o.at + o.length, in: $0) } ?? true }
        GuideStep(n: n, title: L("Shots over the talk", "Záběry přes řeč"), done: self.offers.isEmpty && over > 0, note: note(over, left)) {
            if !offers.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    if let r { Text(L("Only the marked part, ", "Jen označený úsek, ") + r.long.length).font(.small).foregroundStyle(Ink.pick) }
                    ForEach(offers.prefix(40)) { o in Row(s: s, o: o) }
                    Button(offers.count == 1 ? L("Add it", "Přidat") : L("Add all (\(offers.count))", "Přidat všechny (\(offers.count))")) { s.cover(offers) }.buttonStyle(Main()).padding(.top, 2)
                }
            }
        }
        .task(id: Key(rev: s.doc.rev, films: films)) {
            let p = s.p, words = s.spokenWords, films = films
            let new = await Task.detached(priority: .userInitiated) { Vlog.offers(films, in: p, words: words) }.value
            if !Task.isCancelled { self.offers = new }
        }
    }
    private func note(_ over: Int, _ left: Int) -> String {
        let more = left <= 0 ? "" : " " + noRoom(left)
        if !offers.isEmpty {
            let near = offers.allSatisfy(\.near)
            return L("They cover the picture, the voice goes on.", "Zakryjí obraz a hlas jde dál.") + " "
                + (near ? L("Each is next to what was said around the time it was shot.", "Každý je u toho, co se říkalo kolem doby, kdy vznikl.") : L("When some of them were shot isn't known, so look at where they are.", "U některých není znát, kdy vznikly, tak mrkni, jestli sedí.")) + more
        }
        if over > 0 {
            let some = Tongue.czech ? "Přes řeč \(over > 1 && over < 5 ? "jdou" : "jde") \(Tongue.count(over, ("", ""), ("záběr", "záběry", "záběrů")))." : "\(Tongue.count(over, ("shot goes", "shots go"), ("", "", ""))) over the talk."
            return some + more
        }
        return L("Shots without speech show up here, once only the talk is on the timeline.", "Až bude na timeline jen řeč, nabídnu tu záběry beze slov.")
    }
    private func noRoom(_ n: Int) -> String {
        if n == 1 { return L("One more found no room next to the talk of its time, it waits in Footage.", "Ještě jeden se k řeči ze své doby nevešel, čeká v Záběrech.") }
        return L("\(n) more found no room next to the talk of their time, they wait in Footage.", n < 5 ? "Ještě \(n) se k řeči ze své doby nevešly, čekají v Záběrech." : "Ještě \(n) se k řeči ze své doby nevešlo, čeká v Záběrech.")
    }
    private struct Row: View {
        let s: Session, o: Vlog.Offer
        @State private var over = false
        var body: some View {
            HStack(spacing: 9) {
                Button { s.stage.pause(); s.stage.seek(o.at) } label: {
                    HStack(spacing: 9) {
                        if let x = s.shots.first(where: { $0.file == o.media }) { ShotPicture(shot: x, at: (o.from + o.to) / 2).frame(width: 58, height: 34).clipShape(RoundedRectangle(cornerRadius: 5)) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(o.at.clock).font(.system(size: 11).monospacedDigit()).foregroundStyle(Ink.faint)
                            Text(o.words.isEmpty ? L("no words here", "beze slov") : o.words).font(.system(size: 12)).foregroundStyle(Ink.text).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(L("Go there", "Skočit tam"))
                Button { s.cover([o]) } label: { Image(systemName: "plus") }.buttonStyle(Plain()).help(L("Put it over the talk", "Dát přes řeč")).accessibilityLabel(L("Put it over the talk", "Dát přes řeč"))
            }
            .padding(4).background(RoundedRectangle(cornerRadius: 7).fill(over ? Ink.control : .clear)).onHover { over = $0 }
        }
    }
}

// MARK: Sound, captions, clips

private struct LevelStep: View {
    let s: Session, n: Int, target: LoudnessTarget
    var body: some View {
        let vlog = s.p.isVlog, songs = s.p.audio.filter { !$0.isOff && $0.duration > 8 && !$0.isRobo }, music = !songs.isEmpty
        let mixed = Set(s.p.autoMix?.sources.map(\.id) ?? []), known = Set(songs.filter { mixed.contains($0.id) }.map(\.file))
        // everybody has a microphone, so each of them can be made as loud as the others
        let own = Set((s.p.isRigged ? s.p.rig!.parts : []).filter { $0.isMic && $0.heard && $0.at != nil }.map(\.number)).count > 1
        // (music that came after it was evened out)
        let new = vlog && songs.contains { !known.contains($0.file) }
        let done = s.p.autoMix?.settings.target == target && s.p.autoMix?.part == nil && !new
        let quiet = L("Voices are level. There is no music in the video.", "Hlasy jsou vyrovnané. Hudba ve videu není.")
        GuideStep(n: n, title: vlog ? L("Music and loudness", "Hudba a hlasitost") : L("Level the loudness", "Srovnej hlasitost"), done: done,
                  note: done ? vlog ? !music ? quiet : L("Voices are level and the music goes down under them.", "Hlasy jsou vyrovnané a hudba se pod nimi ztiší.") : own ? L("Everybody is equally loud, at the loudness podcasts have.", "Všichni jsou stejně nahlas a tak hlasitě, jak podcasty mají být.")
                          : L("The loudness is right for podcasts. Everybody is in one recording, so whoever speaks quieter stays quieter.", "Hlasitost sedí na podcasty. Všichni jsou v jedné nahrávce, takže kdo mluví tišeji, zůstane tišší.")
                      : vlog ? L("Every voice equally loud, the music goes down by itself under them.", "Hlasy budou stejně nahlas a hudba se pod nimi sama ztiší.") : own ? L("Everybody equally loud, at the loudness Spotify and Apple ask for.", "Všichni stejně nahlas a tak hlasitě, jak chce Spotify a Apple.")
                          : L("As loud as Spotify and Apple ask for.", "Tak hlasitě, jak chce Spotify a Apple.")) {
            if s.part != nil { AllOfIt() }
            let song = vlog && !music ? s.waitingSong : nil
            if let x = song {
                Text(L("“\(x.name)” waits in Footage.", "V Záběrech čeká „\(x.name)“.")).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(2)
                Button(L("Put it under the video", "Dát pod video")) { s.playUnder(x) }.buttonStyle(Main())
            }
            HStack(spacing: 8) {
                if vlog, !music { Button(L("Pick music", "Vybrat hudbu")) { s.tab = .music }.buttonStyle(Plain()) }
                if s.leveling { ProgressView().controlSize(.small) } else {
                    let go = { var m = s.p.autoMix?.settings ?? AutoMixSettings(); m.target = target; s.level(m, whole: true) }
                    if done { Button(L("Again", "Znovu"), action: go).buttonStyle(Plain()) } else if song == nil {
                        Button(L("Even out", "Vyrovnat"), action: go).buttonStyle(Main()).disabled(s.p.footage.isEmpty)
                    } else { Button(L("Even out", "Vyrovnat"), action: go).buttonStyle(Plain()).disabled(s.p.footage.isEmpty) }
                }
            }
        }
    }
}

private struct ShowWordsStep: View {
    let s: Session, n: Int
    var body: some View {
        let c = s.captions, on = c != nil && c?.disabled != true
        GuideStep(n: n, title: L("Captions", "Titulky"), done: on, note: c == nil ? L("They are made from the same words, once the talk is on the timeline.", "Udělají se ze stejných slov, až bude řeč na timeline.") : on ? nil : L("The words are written already, you can show them in the picture.", "Slova už jsou přepsaná, stačí je ukázat v obraze.")) {
            if c != nil {
                HStack(spacing: 8) {
                    if on { Button(L("Styles and corrections", "Styly a opravy")) { s.byText = false; s.tab = .captions }.buttonStyle(Plain()) }
                    let name = on ? L("Hide the captions", "Vypnout titulky") : L("Show the captions", "Zapnout titulky")
                    if on { Button(name) { s.words(name) { $0.disabled = true } }.buttonStyle(Plain(bare: true)) } else { Button(name) { s.words(name) { $0.disabled = nil } }.buttonStyle(Plain()) }
                }
            }
        }
    }
}

/// What the talk is about where: the app can't tell topics apart, so the person says it, or Claude reads it.
private struct ChaptersStep: View {
    let s: Session, n: Int
    var body: some View {
        let parts = s.p.parts ?? []
        GuideStep(n: n, title: L("Chapters", "Kapitoly"), done: parts.count > 2,
                  note: parts.isEmpty ? L("Listeners jump to what interests them. Put the playhead where a topic begins and add a chapter.", "Posluchač pak skočí na to, co ho zajímá. Dej playhead tam, kde začíná nové téma, a přidej kapitolu.")
                      : L("Chapters: \(parts.count). They are the colored strip over the tracks, a double click renames one.", "Kapitol: \(parts.count). Jsou v barevném pruhu nad stopami, dvojklikem je přejmenuješ.")) {
            VStack(alignment: .leading, spacing: 8) {
                let both = Group {
                    Button(L("New chapter here", "Nová kapitola tady")) { s.addPart() }.buttonStyle(Plain())
                    if !parts.isEmpty { Button(L("Copy for YouTube", "Kopírovat na YouTube")) { s.copyChapters() }.buttonStyle(Plain()) }
                }.fixedSize()
                ViewThatFits(in: .horizontal) { HStack(spacing: 8) { both }; VStack(alignment: .leading, spacing: 8) { both } }
                if parts.isEmpty, ClaudeLink.shared.isKnown, s.claudeMay, s.captions != nil {
                    Button {
                        ClaudeLink.shared.hand(L("Read the whole podcast and make chapters in it by topics.", "Přečti celý podcast a udělej v něm kapitoly podle témat."), s.p.name)
                    } label: { Label(L("Let Claude make them", "Ať je udělá Claude"), systemImage: "sparkles") }
                        .buttonStyle(Plain()).help(L("Copies the request and opens Claude", "Zkopíruje prosbu a otevře Claude"))
                }
            }
        }
    }
}

private struct ClipsStep: View {
    let s: Session, n: Int
    var body: some View {
        GuideStep(n: n, title: L("Short clips from it", "Krátké klipy z dílu"), note: L("Pick the best passages in the text and each becomes a vertical video of its own. The episode stays as it is.", "V textu vybereš nejlepší místa a z každého bude vlastní video na výšku. Díl zůstane, jak je.")) {
            Button(L("Pick clips", "Vybrat klipy")) { Desk.shared.talkInstead() }.buttonStyle(Plain()).disabled(s.captions == nil)
        }
    }
}

/// A step that can't be done for a part says so when one is marked.
private struct AllOfIt: View {
    var body: some View {
        Text(L("This is for the whole video, also outside the marked part.", "Tohle platí pro celé video, i mimo označený úsek.")).font(.small).foregroundStyle(Ink.pick).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: What the steps do

extension Cleaning {
    fileprivate func inside(_ some: [ClosedRange<Double>]?) -> Cleaning { some.map { only(in: $0) } ?? self }
}

extension Session {
    func readAndCut() { byText = true; tab = .captions }

    /// What is known about every shot, for the talk and the shots over it.
    func films() -> [Vlog.Film] { shots.filter { $0.kind != .sound }.map(film) }
    private func film(_ x: Shot) -> Vlog.Film {
        let f = Footage.known(Spoken(name: "", media: x.file, words: [], still: x.clip?.still, taken: x.taken))
        let own = doc.spoken.first { $0.media == x.file }?.words ?? []
        return Vlog.Film(media: x.file, length: x.length, taken: x.taken ?? f?.shot, words: own.isEmpty ? f?.words ?? [] : own, talk: f?.talk ?? [], good: f?.good ?? [], still: x.kind == .photo)
    }
    func film(_ file: String) -> Vlog.Film? { shots.first { $0.file == file && $0.kind != .sound }.map(film) }

    /// Nothing waits for being listened to.
    var isListenedTo: Bool { Preparing.files(shots.filter { $0.kind == .video }).allSatisfy { (Ready.isHeard($0) && !Footage.isMute($0)) || Ready.shared.trouble[$0.media] != nil } }

    /// What is said in clips that came later is written down too, the other lines stay.
    func tell(_ ids: Set<UUID>) {
        let files = Set(p.clips.filter { ids.contains($0.id) }.map(\.mediaFile)), t = Styles.last, language = words.language, seed = UUID()
        let said = Dictionary(films().filter { files.contains($0.media) }.map { ($0.media, $0.words) }, uniquingKeysWith: { a, _ in a })
        change(L("Add to the text", "Dopsat do textu"), still: true) { q in
            try q.apply(.captions(.init(language: language, style: CaptionPrefs.forNewTrack(t.style, canvas: q.canvas), template: t.id, words: said, clips: ids, seed: seed)))
        }
    }

    /// Music that was brought in and isn't in the video.
    var waitingSong: Shot? {
        let used = Set(p.audio.map(\.file))
        return shots.first { $0.kind == .sound && $0.length > AudioItem.songLength && !used.contains($0.file) && TrackKind.heard($0.file) != .voice }
    }
    /// It goes under the whole video, quieter from the start: under words "Even out" does the rest.
    func playUnder(_ x: Shot) {
        let end = p.duration
        guard end > 1 else { return }
        var a = AudioItem(file: x.file, name: x.name, sourceDuration: x.length, start: 0, duration: min(x.length, end))
        if x.length > end { a.fadeOut = min(2, a.duration / 4) }
        (a.said, a.volume) = (.music, 0.35)
        let new = a
        change(L("Add music", "Přidat hudbu")) { $0.bringSounds([new]) }
    }

    /// A vlog that starts with its talk: as soon as everything was listened to, unless the person has begun with it by hand.
    func waitForTalk() {
        waitsForTalk = true
        let files = Preparing.files(shots.filter { $0.kind == .video }), key = p.timingKey
        talkTask = Task {
            while waitsForTalk, !files.allSatisfy({ (Ready.isHeard($0) && !Footage.isMute($0)) || Ready.shared.trouble[$0.media] != nil }) {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
            defer { waitsForTalk = false }
            guard waitsForTalk, p.timingKey == key, p.overlays.isEmpty, !Task.isCancelled else { return }
            let films = films()
            if films.contains(where: Vlog.talks) { keepTalk(films) }
        }
    }

    /// Only the talk stays on the main track, from the first word of a shot to the last one, and what is said is written
    /// down for cutting by the text.
    func keepTalk(_ films: [Vlog.Film]) {
        let by = Dictionary(films.filter(Vlog.talks).map { ($0.media, $0) }, uniquingKeysWith: { a, _ in a })
        var plan: [UUID: [Clip]] = [:]
        for c in p.clips where !c.isGap {
            guard let f = by[c.mediaFile] else { plan[c.id] = []; continue }
            let stay = Vlog.spans(f), len = c.outPoint - c.inPoint
            var cuts: [ClosedRange<Double>] = [], at = 0.0
            for r in stay {
                let a = r.lowerBound - c.inPoint, b = r.upperBound - c.inPoint
                if a > at + 0.05 { cuts.append(at...min(a, len)) }
                at = max(at, b)
            }
            if at < len - 0.05 { cuts.append(max(0, at)...len) }
            // (nothing is said in the part that is on the timeline)
            if cuts.count == 1, cuts[0].lowerBound < 0.01, cuts[0].upperBound > len - 0.01 { plan[c.id] = []; continue }
            if let parts = Silence.pieces(c, cutting: cuts, fade: 0.03) { plan[c.id] = parts }
        }
        let t = Styles.last, language = words.language, said = by.mapValues(\.words), seed = UUID()
        let ok = change(L("Only the talk", "Jen řeč"), at: 0, settled: true) { q in
            let hidden = q.captionTracks.first.map { $0.disabled == true } ?? true
            var r = q
            try r.edit { p in p.clips = p.clips.flatMap { c in c.isGap ? [] : plan[c.id] ?? [c] } }
            guard !r.clips.isEmpty else { throw EditError(L("Nobody speaks in what is on the timeline.", "V tom, co je na timeline, nikdo nemluví.")) }
            let words = said.filter { m, _ in r.clips.contains { $0.mediaFile == m } }
            let plan = EditCommand.CaptionPlan(language: language, style: CaptionPrefs.forNewTrack(t.style, canvas: r.canvas), template: t.id, words: words, clips: nil, seed: seed)
            try r.apply(.captions(plan))
            if hidden { r.captionTracks[0].disabled = true }
            q = r
        }
        if ok { stage.seek(0); Desk.shared.say(L("Only the talk is on the timeline. One step back returns everything.", "Na timeline zůstala jen řeč. Krok zpět vrátí všechno.")) }
    }

    /// Pauses, "um" and tries that didn't work out, all at once.
    func clean(_ list: [ClosedRange<Double>]) {
        guard !list.isEmpty else { return }
        let was = p.duration, lost = cutOut(list, L("Clean up the talk", "Vyčistit řeč")), less = was - p.duration
        if less > 0.05 { Desk.shared.say(L("Clean, the video is \(less.secs) shorter. One step back returns it.", "Vyčištěno, video je o \(less.secs) kratší. Krok zpět to vrátí.") + (lost > 0 ? " " + Self.alone(lost) : "")) }
    }

    /// Shots over the talk, silent: the voice goes on under them.
    func cover(_ offers: [Vlog.Offer]) {
        let new = offers.compactMap { o -> (Clip, Double)? in
            guard let x = shots.first(where: { $0.file == o.media }) else { return nil }
            var c = x.made()
            if x.kind == .photo { c.outPoint = min(c.sourceDuration, c.inPoint + o.length) } else { (c.inPoint, c.outPoint) = (o.from, min(o.to, x.length)) }
            c.volume = 0
            return (c, stage.grid(o.at))
        }
        guard !new.isEmpty else { return }
        let ok = arrange(L("Shots over the talk", "Záběry přes řeč")) { q in
            for (c, at) in new { q.bring([c], at: at, lane: q.freeLane(at...(at + c.duration)), insert: false); q.sortIn([c.id]) }
        }
        if ok, let first = new.first { stage.seek(first.1 + min(0.5, first.0.duration / 2)) }
    }
}
