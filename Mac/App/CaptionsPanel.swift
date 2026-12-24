import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

struct CaptionsPanel: View {
    let s: Session
    enum Way { case fix, cut }
    private var way: Way { s.byText ? .cut : .fix }
    @State private var now: UUID?
    @State private var finding = false
    @State private var again = false
    @State private var selected: ClosedRange<Int>?

    var body: some View {
        VStack(spacing: 0) {
            switch s.words.state {
            case .asks: ModelAsk(s: s)
            case .runs(let what, let part): running(what, part)
            case .failed(let why): failed(why)
            case .none: if let c = s.captions, !(c.cues.isEmpty && c.words.isEmpty) { list(c) } else { empty }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { NowLine(s: s, now: $now) }
    }

    // MARK: Nothing yet

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Captions from what is said", "Titulky z toho, co kdo říká")).font(.head)
            Text(L("Your Mac listens and writes them. Nothing leaves it.", "Tvůj Mac to poslechne a napíše. Nic nikam neodesílá.")).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            MakeCaptions(s: s)
            HStack(spacing: 8) {
                Button(L("Write a line", "Napsat vlastní")) { s.writeLine() }.buttonStyle(Plain()).disabled(s.p.duration < 0.1)
                Button(L("Load SRT…", "Nahrát SRT…")) { s.loadSRT() }.buttonStyle(Plain())
            }
        }.padding(16)
    }

    private func running(_ what: String, _ part: Double?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(what).font(.head)
            if let t = s.words.scope.told { Text(t).font(.body13).foregroundStyle(Ink.text) }
            Bar(part: part)
            Text(L("You can keep cutting meanwhile.", "Můžeš mezitím dál stříhat.")).font(.body13).foregroundStyle(Ink.soft)
            Button(L("Stop", "Zastavit")) { s.words.cancel() }.buttonStyle(Plain())
        }.padding(16)
    }
    private func failed(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("The captions didn't work out", "Titulky se nepovedly"), systemImage: "exclamationmark.triangle.fill").font(.head).foregroundStyle(Ink.warn)
            Text(why).font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            LanguageRow(s: s)
            HStack {
                Button(L("Try again", "Zkusit znovu")) { s.words.begin(s, s.words.scope, fresh: s.words.fresh) }.buttonStyle(Main())
                Button(L("Close", "Zavřít")) { s.words.later() }.buttonStyle(Plain())
            }
        }.padding(16)
    }

    // MARK: The lines

    private func list(_ c: Captions) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Choice(pick: Binding { way } set: { s.byText = $0 == .cut }, all: [(.fix, L("Edit text", "Upravit text")), (.cut, L("Cut by text", "Stříhat podle textu"))], wide: true)
                if way == .fix { about(c) } else {
                    Text(L("Select words and press Delete. They leave the video too.", "Označ slova a zmáčkni Delete. Zmizí i z videa.")).font(.small).foregroundStyle(Ink.soft)
                }
                if way == .fix { CaptionTracksRow(s: s) } else if s.p.captionTracks.count > 1 {
                    Text(L("Cut by what is spoken: \(s.p.captionName(s.p.spokenTrack(s.track))).", "Stříhá se podle toho, co se říká: \(s.p.captionName(s.p.spokenTrack(s.track))).")).font(.small).foregroundStyle(Ink.soft)
                }
                TranslateLine(s: s)
                if finding, way == .fix { FindBar(s: s) { finding = false } }
            }.padding(.horizontal, 12).padding(.bottom, 8)
            if way == .fix { lines(c) } else { cut }
            bottom(c)
        }
    }

    private func about(_ c: Captions) -> some View {
        let n = c.cues.reduce(0) { $0 + $1.words.filter(CaptionCue.isUnsure).count }
        return VStack(alignment: .leading, spacing: 1) {
            Text(L("Fixing a word doesn't cut anything from the video.", "Opravíš slovo a ve videu se nic nestřihne.")).foregroundStyle(Ink.soft)
            if n > 0 {
                Button { toUnsure(c) } label: {
                    (Text(Tongue.count(n, ("word", "words"), ("slovo", "slova", "slov"))).foregroundStyle(Ink.warn) + Text(L(" to check. I wasn't sure there.", " zkontroluj, tam si nejsem jistý.")).foregroundStyle(Ink.soft))
                }.buttonStyle(.plain).help(L("Go to the next one", "Skočit na další"))
            }
        }.font(.small)
    }
    private func toUnsure(_ c: Captions) {
        let some = c.cues.filter { $0.words.contains(where: CaptionCue.isUnsure) }
        guard let q = some.first(where: { $0.start > s.stage.time + 0.01 }) ?? some.first else { return }
        s.pickLine(q)
    }

    private func lines(_ c: Captions) -> some View {
        ScrollViewReader { r in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(c.cues) { q in LineRow(s: s, q: q, picked: s.picked.contains(q.id), now: now == q.id).id(q.id) }
                }.padding(.horizontal, 8).padding(.bottom, 10)
            }
            .onChange(of: s.picked) { _, p in if p.count == 1, let id = p.first, c.cues.contains(where: { $0.id == id }) { withAnimation(.easeOut(duration: 0.15)) { r.scrollTo(id) } } }
            .onChange(of: now) { _, id in if s.stage.playing, let id { withAnimation(.easeOut(duration: 0.2)) { r.scrollTo(id, anchor: .center) } } }
        }
    }

    // MARK: Cutting by the text

    private var cut: some View {
        let words = s.spokenWords, x = s.talkScope, loose = s.loose(s.longPause), gaps = loose.pauses, long = Cleaning.length(gaps).secs
        return VStack(spacing: 0) {
            SpokenText(s: s, text: Transcript(words: words, stage: s.stage, size: 14, find: "", only: x == .all ? nil : s.p.stretches(x), breaks: s.p.isVlog ? s.p.shotStarts : [], onSelect: { selected = $0 }, onDelete: { s.cutWords($0); selected = nil }))
            VStack(alignment: .leading, spacing: 8) {
                if let r = selected, r.upperBound < words.count {
                    Button(L("Cut \(Tongue.count(r.count, ("word", "words"), ("slovo", "slova", "slov"))) out of the video", "Vystřihnout \(Tongue.count(r.count, ("word", "words"), ("slovo", "slova", "slov"))) z videa")) { s.cutWords(r); selected = nil }.buttonStyle(Main(wide: true))
                } else {
                    let um = loose.fillers
                    if let told = x.told { Text(told).font(.small).foregroundStyle(Ink.pick) }
                    Dial(title: L("Pauses over", "Pauzy nad"), value: s.longPause, range: 0.4...3, zero: 1, times: 1, unit: "s", digits: 1, live: { s.longPause = ($0 * 10).rounded() / 10 }, done: {})
                    // (long names need a row of their own)
                    let both = Group {
                        Button(gaps.isEmpty ? L("No pauses", "Žádné pauzy") + x.ending : L("Cut \(gaps.count) pauses\(x.ending), \(long)", "Vystřihnout pauzy\(x.ending) (\(gaps.count)), \(long)")) { s.cutOut(gaps, L("Cut pauses", "Vystřihnout pauzy")) }
                            .buttonStyle(Plain()).disabled(gaps.isEmpty)
                        if !um.isEmpty { Button(L("Cut \"um\"\(x.ending) (\(um.count))", "Vystřihnout ehm\(x.ending) (\(um.count))")) { s.cutOut(um, L("Cut \"um\"", "Vystřihnout ehm")) }.buttonStyle(Plain()) }
                    }.fixedSize()
                    ViewThatFits(in: .horizontal) { HStack { both }; VStack(alignment: .leading, spacing: 6) { both } }
                }
            }.padding(12).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        }
    }

    // MARK: Under the lines

    private func bottom(_ c: Captions) -> some View {
        HStack(spacing: 6) {
            if way == .fix { Button(L("Replace…", "Nahradit…")) { finding.toggle() }.buttonStyle(Plain(on: finding)) }
            Button(loc("Regenerate") + "…") { again = true }.buttonStyle(Plain())
                .popover(isPresented: $again, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("New captions from the sound", "Nové titulky ze zvuku")).font(.head)
                        MakeCaptions(s: s, again: true) { again = false }
                    }.padding(16).frame(width: 320)
                }
            Spacer(minLength: 0)
            Menu {
                Button(L("Add a line at the playhead", "Přidat titulek na playhead")) { s.writeLine() }
                Button(c.disabled == true ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky")) { let off = c.disabled == true; s.words(off ? L("Show the captions", "Zapnout titulky") : L("Hide the captions", "Vypnout titulky")) { $0.disabled = off ? nil : true } }
                Divider()
                let r = s.part
                Section(r == nil ? "" : L("Only the marked part, \(r!.long.length)", "Jen označený úsek, \(r!.long.length)")) {
                    Button(L("Save as SRT…", "Uložit jako SRT…")) { s.saveCaptions(srt: true) }
                    Button(L("Save as text…", "Uložit jako text…")) { s.saveCaptions(srt: false) }
                    Button(L("Copy the text", "Kopírovat text")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(s.plainCaptions, forType: .string)
                        Desk.shared.say(r == nil ? L("The text is copied.", "Text je zkopírovaný.") : L("The text of the marked part is copied.", "Text z označeného úseku je zkopírovaný."))
                    }
                }
                Divider()
                Menu(L("Load SRT", "Nahrát SRT")) { LoadSRTItems(s: s) }
                Divider()
                Button(L("Pick clips from the interview…", "Vybrat klipy z rozhovoru…")) { Desk.shared.talkInstead() }
                Divider()
                if s.part != nil { Button(L("Delete captions in the marked part", "Smazat titulky v označeném úseku")) { s.dropCaptions() } }
                else { Button(s.dropName) { s.dropCaptions() } }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("More", "Další"))
        }.padding(10).overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// Knows which line is on without the whole panel being drawn for every frame.
private struct NowLine: View {
    let s: Session
    @Binding var now: UUID?
    var body: some View { Color.clear.onChange(of: s.captions?.cue(at: s.stage.time)?.id, initial: true) { _, n in now = n } }
}

struct LanguageRow: View {
    let s: Session
    @State private var names = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Spoken language", "Mluví se")).font(.body13).foregroundStyle(Ink.soft)
                Spacer()
                Menu {
                    ForEach(CaptionLanguage.all, id: \.code) { l in Button(l.name) { s.words.language = l.code } }
                } label: { Pull(text: CaptionLanguage.item(s.words.language)?.name ?? s.words.language) }.menuStyle(.button).buttonStyle(Plain()).fixedSize()
            }
            if names || !s.words.names.isEmpty {
                TextField(L("Names it should know: Bombocut, Žižkov", "Jména, která má znát: Bombocut, Žižkov"), text: Binding { s.words.names } set: { s.words.names = $0 }).textFieldStyle(.plain).font(.body13)
                    .padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
            } else { Button(L("Add names and special words", "Přidat jména a zvláštní slova")) { names = true }.buttonStyle(.plain).font(.small).foregroundStyle(Ink.faint) }
        }
    }
}

/// The one download of the app: asked before, with its size.
struct ModelAsk: View {
    let s: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("One download first", "Nejdřív jedno stažení")).font(.head)
            Text(L("So that your Mac can write captions by itself, it needs speech recognition, 650 MB. Only once. Then it works without the internet.", "Aby tvůj Mac uměl psát titulky sám, potřebuje rozpoznávání řeči, 650 MB. Jen jednou. Pak to funguje i bez internetu."))
                .font(.body13).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Download", "Stáhnout")) { s.words.listen(s) }.buttonStyle(Main())
                Button(L("Later", "Později")) { s.words.later() }.buttonStyle(Plain())
            }
        }.padding(16)
    }
}

private struct FindBar: View {
    let s: Session, close: () -> Void
    @State private var a = ""
    @State private var b = ""
    @FocusState private var first: Bool
    private var n: Int { s.lines(with: a).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let r = s.part { Text(L("Only in the marked part, ", "Jen v označeném úseku, ") + r.long.length).font(.small).foregroundStyle(Ink.pick) }
            field(L("Find", "Najít"), $a).focused($first)
            HStack(spacing: 6) {
                field(L("Replace with", "Nahradit za"), $b)
                Button(n == 0 ? L("Replace", "Nahradit") : L("Replace \(n)", "Nahradit \(n)")) { let k = s.replaceAll(a, b); if k > 0 { Desk.shared.say(L("Replaced in \(k) lines.", "Nahrazeno v \(Tongue.count(k, ("line", "lines"), ("titulku", "titulcích", "titulcích"))).")) } }.buttonStyle(Main()).disabled(n == 0)
            }
        }.onAppear { first = true }.onExitCommand { close() }
    }
    private func field(_ t: String, _ v: Binding<String>) -> some View {
        TextField(t, text: v).textFieldStyle(.plain).font(.body13).padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 7).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
    }
}

// MARK: One line

private struct LineRow: View {
    let s: Session, q: CaptionCue, picked: Bool, now: Bool
    @State private var over = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(q.start.clock).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(now ? Ink.pick : Ink.faint).frame(width: 34, alignment: .trailing)
            VStack(alignment: .leading, spacing: 5) {
                LineText(q: q, off: q.disabled == true, does: { act($0) })
                if picked, s.captions?.style.stacked == true, !q.words.isEmpty { BigWords(s: s, q: q) }
            }.alignmentGuide(.firstTextBaseline) { _ in 13 }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        // the click beside the text; one over all of it would take the text its mouse
        .background(RoundedRectangle(cornerRadius: 7).fill(over || picked ? Ink.control : Ink.control.opacity(0.001)).onTapGesture { s.pickLine(q) })
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(picked ? Ink.pick : .clear, lineWidth: 1.5).allowsHitTesting(false))
        .onHover { over = $0 }
        .contextMenu {
            Button(L("Break it at the playhead", "Rozdělit na playheadu")) { s.words(L("Break a line", "Rozdělit titulek")) { [t = s.stage.time] in $0.splitCue(q.id, at: t) } }.disabled(!(s.stage.time > q.start && s.stage.time < q.end))
            Button(L("Join with the line before", "Spojit s předchozím")) { _ = s.joinLine(q.id) }
            Button(q.disabled == true ? L("Show the line", "Zapnout titulek") : L("Hide the line", "Vypnout titulek")) { let off = q.disabled == true; s.words(L("Hide a line", "Vypnout titulek")) { c in if let k = c.cues.firstIndex(where: { $0.id == q.id }) { c.cues[k].disabled = off ? nil : true } } }
            Button(L("Listen to it again", "Poslechnout znovu")) { s.words.again(s, q) }.disabled(!WordsJob.isReady || s.words.runs || s.work != nil)
            Divider()
            Button(L("Delete the line", "Smazat titulek")) { s.dropLine(q.id) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(q.text)
    }

    private func act(_ a: LineText.Does) {
        switch a {
        case .focus: s.stage.pause(); s.pickLine(q)
        case .typed(let t): s.typing(q.id, t)
        case .done(let t): s.rewrite(q.id, t)
        case .cancel: s.dropPreview()
        case .enter(let t, let word):
            s.rewrite(q.id, t)
            if let n = s.breakLine(q.id, before: word) { s.write(n) } else { s.nextLine(q.id, 1) }
        case .back(let t):
            s.rewrite(q.id, t)
            let at = s.captions?.previous(before: q.id)?.text.count ?? 0
            if let n = s.joinLine(q.id) { s.write(n, at: at) }
        case .move(let d): s.nextLine(q.id, d)
        }
    }
}

/// The text of a line, written straight in the list. Enter breaks the line, Backspace at its start joins it with the
/// one before, the arrows go on to the next one.
struct LineText: NSViewRepresentable {
    enum Does { case focus, typed(String), done(String), cancel, enter(String, Int), back(String), move(Int) }
    let q: CaptionCue, off: Bool
    let does: (Does) -> Void

    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) { v.does = does; v.show(q, off) }
    func sizeThatFits(_ p: ProposedViewSize, nsView v: Field, context: Context) -> CGSize? {
        let w = p.width ?? 200
        guard w > 10, w < 10_000 else { return nil }
        return CGSize(width: w, height: v.height(w))
    }

    final class Field: NSTextView {
        var does: ((Does) -> Void)?
        private(set) var line: UUID?
        private var shown = "", off = false, marks: [String] = [], dark: Bool?
        private static var here: [UUID: Field] { get { all.allObjects.reduce(into: [:]) { d, f in if let l = f.line, f.window != nil { d[l] = f } } } }
        private static let all = NSHashTable<Field>.weakObjects()

        convenience init() {
            self.init(frame: .zero)
            isRichText = false
            drawsBackground = false
            textContainerInset = .zero
            textContainer?.lineFragmentPadding = 0
            textContainer?.widthTracksTextView = true
            isVerticallyResizable = true
            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
            isAutomaticTextReplacementEnabled = false
            isContinuousSpellCheckingEnabled = false
            allowsUndo = true
            insertionPointColor = Ink.nsPick
            Self.all.add(self)
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { SelfDrive.on }
        var writes: Bool { window?.firstResponder === self }

        func show(_ q: CaptionCue, _ o: Bool) {
            let m = q.words.filter(CaptionCue.isUnsure).map(\.text)
            if line == q.id, writes { shown = q.text; return }
            guard line != q.id || string != q.text || off != o || marks != m else { return }
            (line, shown, off, marks) = (q.id, q.text, o, m)
            string = q.text
            paint()
            if let w = Self.wanted, w.id == q.id { DispatchQueue.main.async { Self.write(w.id, w.at, all: w.all) } }
        }
        private func paint() {
            guard let s = textStorage else { return }
            let all = NSRange(location: 0, length: s.length)
            s.setAttributes([.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: off ? Ink.nsFaint : Ink.nsText], range: all)
            if off { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: all) }
            for m in marks {
                let r = (s.string as NSString).range(of: m)
                if r.location != NSNotFound { s.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, .underlineColor: Ink.nsWarn], range: r) }
            }
            typingAttributes = [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: Ink.nsText]
        }
        func height(_ w: CGFloat) -> CGFloat {
            let r = (string.isEmpty ? " " : string as NSString).boundingRect(with: CGSize(width: w, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 13.5)])
            return max(17, ceil(r.height))
        }

        // The line to write in, also when its row isn't made yet.
        private static var wanted: (id: UUID, at: Int, all: Bool)?
        static func write(_ id: UUID, _ at: Int, all: Bool = false) {
            guard let f = here[id] else { wanted = (id, at, all); return }
            wanted = nil
            f.window?.makeFirstResponder(f)
            let long = (f.string as NSString).length
            f.setSelectedRange(all ? NSRange(location: 0, length: long) : NSRange(location: min(at, long), length: 0))
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            let at = selectedRange()
            does?(.focus)
            setSelectedRange(at)
            return true
        }
        override func resignFirstResponder() -> Bool {
            let t = string
            guard super.resignFirstResponder() else { return false }
            if !leaving { does?(.done(t)) }
            leaving = false
            setSelectedRange(NSRange(location: 0, length: 0))
            return true
        }
        private var leaving = false
        /// Ends writing without another save.
        private func leave(_ d: Does) { leaving = true; window?.makeFirstResponder(nil); does?(d) }

        override func didChangeText() { super.didChangeText(); shown = string; does?(.typed(string)); invalidateIntrinsicContentSize() }
        private var word: Int {
            let head = (string as NSString).substring(to: selectedRange().location)
            let n = head.split(whereSeparator: \.isWhitespace).count
            // in the middle of a word: the whole word goes to the next line
            let next = (string as NSString).substring(from: selectedRange().location)
            return n > 0 && head.last?.isWhitespace == false && next.first?.isWhitespace == false && !next.isEmpty ? n - 1 : n
        }
        override func doCommand(by a: Selector) {
            let r = selectedRange(), n = (string as NSString).length
            switch a {
            case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)): let w = word; leave(.enter(string, w))
            case #selector(deleteBackward(_:)) where r.location == 0 && r.length == 0: leave(.back(string))
            case #selector(insertTab(_:)): leave(.done(string)); does?(.move(1))
            case #selector(insertBacktab(_:)): leave(.done(string)); does?(.move(-1))
            case #selector(moveDown(_:)) where r.location == n || height(bounds.width) < 25: leave(.done(string)); does?(.move(1))
            case #selector(moveUp(_:)) where r.location == 0 || height(bounds.width) < 25: leave(.done(string)); does?(.move(-1))
            case #selector(cancelOperation(_:)): leave(.cancel)
            default: super.doCommand(by: a)
            }
        }
        /// A pasted text stays one line.
        override func paste(_ sender: Any?) {
            guard let t = NSPasteboard.general.string(forType: .string) else { return }
            insertText(t.split(whereSeparator: \.isNewline).joined(separator: " "), replacementRange: selectedRange())
        }
    }
}

extension Session {
    func pickLine(_ q: CaptionCue) {
        picked = [q.id]
        // where the whole line is seen: its movement is over, and words that come one by one are all there
        let slow: Set<CaptionAnim> = [.words, .popWords, .wordRise, .typewriter], last = q.words.last?.start ?? q.start
        let t = min(q.end - 0.02, max(q.start, slow.contains(captions?.style.anim ?? .none) ? last + 0.25 : min(q.start + 0.4, (q.start + q.end) / 2)))
        if !(stage.time >= t - 0.01 && stage.time < q.end - 0.01) { stage.pause(); stage.seek(t) }
    }
    /// While a line is written, the video shows it.
    func typing(_ id: UUID, _ t: String) {
        let k = min(track, max(0, p.captionTracks.count - 1)), w = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        preview(still: true) { p in if let i = p.captionTracks[k].cues.firstIndex(where: { $0.id == id }) { p.captionTracks[k].cues[i].correct(w) } }
    }
    /// Writing goes on in this line.
    func write(_ id: UUID, at: Int = 0, all: Bool = false) {
        picked = [id]
        DispatchQueue.main.async { LineText.Field.write(id, at, all: all) }
    }
    func nextLine(_ id: UUID, _ d: Int) {
        guard let c = captions, let k = c.cues.firstIndex(where: { $0.id == id }), c.cues.indices.contains(k + d) else { return }
        write(c.cues[k + d].id)
    }

    /// Everything that was said, with the person's corrections in it.
    var spokenWords: [CaptionWord] {
        guard !p.captionTracks.isEmpty else { return [] }
        var c = p.captionTracks[p.spokenTrack(track)]
        c.absorbEdits()
        return c.words
    }

    // MARK: Files

    /// Of the marked part when there is one: then the times start at 0, as in the exported part.
    func saveCaptions(srt: Bool) {
        guard let c = captions else { return }
        let o = NSSavePanel(), r = part.map { ExportRange(start: $0.lowerBound, end: $0.upperBound) }
        if part != nil { o.message = L("Only the marked part. Times start at zero, as in the exported part.", "Jen označený úsek. Časy začínají od nuly, stejně jako vyexportovaný úsek.") }
        // (of more tracks each has its language in the name)
        let k = min(track, max(0, p.captionTracks.count - 1)), lang = p.captionTracks.count > 1 ? p.captionName(k) : nil
        o.nameFieldStringValue = srt ? CaptionExport.fileName(project: p.name, language: lang) : p.name + (lang.map { " " + $0 } ?? "") + ".txt"
        o.allowedContentTypes = srt ? [UTType(filenameExtension: "srt") ?? .plainText] : [.plainText]
        guard o.runModal() == .OK, let u = o.url else { return }
        do {
            try (srt ? CaptionExport.srt(c, duration: p.duration, part: r) : plainCaptions).write(to: u, atomically: true, encoding: .utf8)
            Desk.shared.say(L("Saved: \(u.lastPathComponent)", "Uloženo: \(u.lastPathComponent)"))
        } catch { Desk.shared.say(inWords(error), bad: true) }
    }
    /// Where the lines of a file go when there are captions already.
    enum Loads { case instead, more, fresh }

    func loadSRT(_ how: Loads = .instead) {
        let o = NSOpenPanel()
        o.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) } + [.plainText]
        guard o.runModal() == .OK, let u = o.url else { return }
        loadSRT(u, how)
    }
    func loadSRT(_ u: URL, _ how: Loads = .instead) {
        guard p.duration > 0.1 else { return Desk.shared.say(L("Put the footage into the video first, then the captions.", "Nejdřív dej do videa záběr, potom titulky."), bad: true) }
        do {
            let lines = try CaptionImport.read(u), t = how == .fresh ? WordsJob.other(than: p) : Styles.last, seed = UUID(), had = p.captionTracks.count
            let k = how == .fresh ? Int.max : min(track, max(0, had - 1)), language = CaptionImport.guessLanguage(lines) ?? (how == .fresh ? nil : captions?.language) ?? words.language
            let ok = change(L("Captions from a file", "Titulky ze souboru"), still: true) { p in
                let old = p.captionTracks.indices.contains(k) ? p.captionTracks[k] : nil
                if how == .more, let old {
                    var c = old
                    c.keepingIDs { c in if let n = try? CaptionImport.adding(lines, to: c, duration: max(p.duration, 0.1)) { c = n } }
                    p.captionTracks[k] = c
                    return
                }
                var style = old?.style ?? CaptionPrefs.forNewTrack(t.style, canvas: p.canvas)
                if old == nil { style.y = p.freeHeight(style.y) }
                var c = try CaptionImport.captions(lines, language: language, style: style, templateID: old?.templateID ?? t.id, duration: max(p.duration, 0.1))
                c.disabled = old?.disabled
                for n in c.cues.indices { c.cues[n].id = .made(from: seed.uuidString, "line", String(n)) }
                p.lay(c, at: old == nil ? nil : k)
            }
            guard ok else { return }
            tab = .captions
            if how == .fresh { track = p.captionTracks.count - 1 }
            let n = Tongue.count(lines.count, ("line", "lines"), ("titulek", "titulky", "titulků"))
            let what = switch how {
            case .instead: had > 0 ? L(" The old ones are gone, one step back returns them.", " Ty původní nahradily, krok zpět je vrátí.") : ""
            case .more: L(" Added to the ones that were there.", " Přibyly k těm, co tu byly.")
            case .fresh: had > 0 ? L(" They have a track of their own.", " Mají vlastní stopu.") : ""
            }
            Desk.shared.say(L("Loaded: \(n).", "Nahráno: \(n).") + what)
        } catch { Desk.shared.say(inWords(error), bad: true) }
    }
}
